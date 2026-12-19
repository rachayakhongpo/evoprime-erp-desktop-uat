begin;

alter table public.materials add column packaging_owner_id uuid references public.customers(id);
alter table public.materials add constraint material_owner_only_packaging
check (packaging_owner_id is null or category_code in ('packaging','label','desiccant'));

create function public.create_material_with_owner(
  material_name text, category text, unit text, group_id uuid, secret_notes text,
  packaging_owner_id uuid, reorder_point numeric
)
returns public.materials language plpgsql set search_path=''
as $$
declare saved public.materials;
begin
  saved := public.create_material(material_name,category,unit,group_id,secret_notes);
  if packaging_owner_id is not null or reorder_point is not null then
    update public.materials m set
      packaging_owner_id=create_material_with_owner.packaging_owner_id,
      reorder_point=create_material_with_owner.reorder_point
      where m.id=saved.id returning m.* into saved;
    if not found then
      raise exception 'ไม่มีสิทธิ์บันทึกข้อมูลเจ้าของหรือจุดสั่งซื้อ' using errcode='insufficient_privilege';
    end if;
  end if;
  return saved;
end;
$$;
revoke all on function public.create_material_with_owner(text,text,text,uuid,text,uuid,numeric) from public,anon;
grant execute on function public.create_material_with_owner(text,text,text,uuid,text,uuid,numeric) to authenticated;

create or replace view public.v_stock_lots
with (security_invoker = true)
as
select
  lot.id as lot_id,
  lot.lot_number,
  lot.lot_kind,
  lot.status,
  lot.material_id,
  material.code as material_code,
  secret.name as material_name,
  material.category_code,
  material.stock_unit,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  balance.location_id,
  location.code as location_code,
  location.name as location_name,
  location.location_type,
  balance.quantity,
  lot.expiry_date,
  lot.received_at,
  lot.supplier_lot_number,
  lot.container_count,
  supplier.name as supplier_name,
  purchase_order.document_number as purchase_order_number,
  lot.production_order_id,
  production_order.document_number as production_order_number,
  lot.batch_reference,
  case when location.location_type = 'main' and lot.status = 'released' then
    row_number() over (
      partition by lot.material_id, location.location_type, lot.status
      order by lot.received_at, lot.expiry_date nulls last, lot.lot_number)
  end as fifo_rank,
  packaging_owner.name as packaging_owner_name,
  fg_customer.name as fg_customer_name,
  bom.version as production_bom_version
from public.v_lot_location_balances as balance
join public.lots as lot on lot.id = balance.lot_id
join public.storage_locations as location on location.id = balance.location_id
left join public.materials as material on material.id = lot.material_id
left join public.material_secrets as secret on secret.material_id = lot.material_id
left join public.skus as sku on sku.id = lot.sku_id
left join public.purchase_order_items as order_item on order_item.id = lot.purchase_order_item_id
left join public.purchase_orders as purchase_order on purchase_order.id = order_item.purchase_order_id
left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
left join public.production_orders as production_order on production_order.id = lot.production_order_id
left join public.customers as packaging_owner on packaging_owner.id=material.packaging_owner_id
left join public.customers as fg_customer on fg_customer.id=coalesce(production_order.customer_id, sku.customer_id)
left join public.boms as bom on bom.id=production_order.bom_id;

alter table public.bom_items add column scrap_percent numeric(5,2) not null default 0
check (scrap_percent between 0 and 100 and (usage_basis='per_packaging_level' or scrap_percent=0));

create or replace view public.v_bom_items
with (security_invoker = true)
as
select
  item.id,
  item.bom_id,
  item.material_id,
  material.code as material_code,
  material.category_code,
  material.stock_unit,
  secret.name as material_name,
  item.usage_basis,
  item.packaging_level,
  item.quantity,
  formula.percentage as formula_percentage,
  item.sort_order,
  item.notes,
  item.created_at,
  item.created_by,
  item.updated_at,
  item.updated_by, item.scrap_percent
from public.bom_items as item
join public.materials as material on material.id = item.material_id
left join public.material_secrets as secret on secret.material_id = item.material_id
left join public.bom_item_formula_percentages as formula on formula.bom_item_id = item.id;

create or replace view public.v_bom_item_quantities
with (security_invoker = true)
as
select
  item.id as bom_item_id,
  item.bom_id,
  item.material_id,
  material.code as material_code,
  material.stock_unit,
  case
    when item.usage_basis = 'per_batch' then item.quantity
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
  end as quantity_per_batch,
  -- Raw material uses formula loss; packaging uses line loss.
  case
    when item.usage_basis = 'per_batch' then item.quantity * (1 + bom.loss_allowance_percent / 100)
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
      * (1 + item.scrap_percent / 100)
  end as issue_quantity_per_batch
from public.bom_items as item
join public.boms as bom on bom.id = item.bom_id
join public.materials as material on material.id = item.material_id;

create or replace function public.save_bom_formula(
  target_sku_id uuid,
  editing_bom_id uuid,
  batch_size_kg numeric,
  unit_weight_grams numeric,
  loss_allowance_percent numeric,
  formula_items jsonb
)
returns public.boms
language plpgsql
set search_path = ''
as $$
declare
  saved_bom public.boms;
  editing_bom public.boms;
  output_per_batch integer;
  formula_item jsonb;
  new_item_id uuid;
  percent_total numeric;
begin
  if not public.has_position('executive', 'rd') then
    raise exception 'แก้สูตรได้เฉพาะผู้บริหารหรือ R&D' using errcode = 'insufficient_privilege';
  end if;
  if batch_size_kg is null or batch_size_kg <= 0 then
    raise exception 'กรอกขนาด Batch (kg)' using errcode = 'check_violation';
  end if;
  if unit_weight_grams is null or unit_weight_grams <= 0 then
    raise exception 'กรอกน้ำหนักต่อหน่วย (กรัม) เช่น ซองละ 10 g' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(formula_items) <> 'array'
     or not exists (select 1 from jsonb_array_elements(formula_items) as row_item where row_item ->> 'usage_basis' = 'per_batch') then
    raise exception 'สูตรต้องมีวัตถุดิบอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  -- แบบระบบเดิม v1.11: วัตถุดิบทุกแถวต้องมี % และรวมกัน = 100.00% (คลาดได้ < 0.005)
  -- ตัวอย่าง: 75 + 25 = 100 ✓ · 75 + 23 = 98 ✗
  if exists (select 1 from jsonb_array_elements(formula_items) as row_item
             where row_item ->> 'usage_basis' = 'per_batch' and nullif(row_item ->> 'percentage', '') is null) then
    raise exception 'วัตถุดิบทุกแถวต้องมี %%' using errcode = 'check_violation';
  end if;
  select coalesce(sum((row_item ->> 'percentage')::numeric), 0) into percent_total
  from jsonb_array_elements(formula_items) as row_item
  where row_item ->> 'usage_basis' = 'per_batch';
  if abs(percent_total - 100) >= 0.005 then
    raise exception using
      message = '% รวมของวัตถุดิบต้องเท่ากับ 100.00% (ตอนนี้ ' || round(percent_total, 4) || '%)',
      errcode = 'check_violation';
  end if;
  output_per_batch := floor(batch_size_kg * 1000 / unit_weight_grams);
  if output_per_batch < 1 then
    raise exception 'ขนาด Batch เล็กกว่าน้ำหนัก 1 หน่วย' using errcode = 'check_violation';
  end if;

  if editing_bom_id is not null then
    select * into editing_bom from public.boms where id = editing_bom_id and sku_id = target_sku_id for update;
    if editing_bom.id is null then
      raise exception 'ไม่พบ BOM ที่จะแก้ หรือไม่ใช่ของ SKU นี้' using errcode = 'no_data_found';
    end if;
  end if;

  if editing_bom.id is not null and editing_bom.status <> 'archived' and not public.is_bom_in_use(editing_bom.id) then
    -- ยังไม่เคยใช้ → แก้ทับเวอร์ชันเดิม (ล้างรายการเดิมแล้วใส่ใหม่)
    delete from public.bom_item_formula_percentages
    where bom_item_id in (select id from public.bom_items where bom_id = editing_bom.id);
    delete from public.bom_items where bom_id = editing_bom.id;
    update public.boms
    set batch_size = batch_size_kg,
        batch_unit = 'kg',
        output_base_units_per_batch = output_per_batch,
        unit_weight_grams = save_bom_formula.unit_weight_grams,
        loss_allowance_percent = save_bom_formula.loss_allowance_percent
    where id = editing_bom.id
    returning * into saved_bom;
  else
    -- ไม่มี BOM / เคยใช้แล้ว → สร้างเวอร์ชันใหม่ (ร่าง แล้วเปิดใช้ด้านล่าง)
    insert into public.boms (sku_id, version, batch_size, batch_unit, output_base_units_per_batch,
                             unit_weight_grams, loss_allowance_percent)
    values (
      target_sku_id,
      coalesce((select max(version) from public.boms where sku_id = target_sku_id), 0) + 1,
      batch_size_kg, 'kg', output_per_batch,
      save_bom_formula.unit_weight_grams, save_bom_formula.loss_allowance_percent
    )
    returning * into saved_bom;
  end if;

  for formula_item in select * from jsonb_array_elements(formula_items) loop
    insert into public.bom_items (bom_id, material_id, usage_basis, packaging_level, quantity, sort_order, scrap_percent)
    values (
      saved_bom.id,
      (formula_item ->> 'material_id')::uuid,
      formula_item ->> 'usage_basis',
      nullif(formula_item ->> 'packaging_level', '')::smallint,
      (formula_item ->> 'quantity')::numeric,
      coalesce((formula_item ->> 'sort_order')::smallint, 100),
      coalesce((formula_item ->> 'scrap_percent')::numeric,0)
    )
    returning id into new_item_id;
    if nullif(formula_item ->> 'percentage', '') is not null then
      insert into public.bom_item_formula_percentages (bom_item_id, percentage)
      values (new_item_id, (formula_item ->> 'percentage')::numeric);
    end if;
  end loop;

  -- เปิดใช้: เก็บเวอร์ชันอื่นที่ใช้อยู่ แล้วเปิดเวอร์ชันนี้
  if saved_bom.status <> 'active' then
    update public.boms set status = 'archived'
    where sku_id = target_sku_id and status = 'active' and id <> saved_bom.id;
    update public.boms set status = 'active' where id = saved_bom.id returning * into saved_bom;
  end if;
  return saved_bom;
end;
$$;

create or replace function public.request_bom_stock_deduction(
  target_sku_id uuid,
  quantity numeric,
  quantity_unit text,
  purpose text,
  reason text,
  destination_location_id uuid default null,
  device text default null
)
returns public.bom_stock_deductions
language plpgsql
security definer
set search_path = ''
as $$
declare
  active_bom public.boms;
  factor numeric;
  destination_type text;
  saved_row public.bom_stock_deductions;
begin
  if not public.has_position('executive', 'factory_manager', 'rd', 'planner', 'production', 'warehouse') then
    raise exception 'ขอตัดสต็อค BOM ได้เฉพาะคลัง ผลิต วางแผน R&D ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if quantity is null or quantity <= 0 then
    raise exception 'กรอกจำนวนมากกว่า 0' using errcode = 'check_violation';
  end if;
  if coalesce(quantity_unit, '') not in ('base_units', 'batches') then
    raise exception 'เลือกหน่วย (ซอง หรือ Batch)' using errcode = 'check_violation';
  end if;
  if coalesce(purpose, '') not in ('urgent', 'trial', 'rd', 'other') then
    raise exception 'เลือกประเภทงาน' using errcode = 'check_violation';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผล (บังคับ)' using errcode = 'check_violation';
  end if;
  select * into active_bom from public.boms where sku_id = target_sku_id and status = 'active' limit 1;
  if active_bom.id is null then
    raise exception 'SKU นี้ยังไม่มี BOM ที่ใช้งานอยู่' using errcode = 'check_violation';
  end if;
  if destination_location_id is not null then
    select location_type into destination_type from public.storage_locations where id = destination_location_id and is_active;
    if destination_type is distinct from 'wip' then
      raise exception 'ปลายทางต้องเป็นห้อง WIP (หรือ "ใช้ไปเลย")' using errcode = 'check_violation';
    end if;
  end if;
  factor := case when quantity_unit = 'batches' then quantity
                 else quantity / nullif(active_bom.output_base_units_per_batch, 0) end;
  if factor is null or factor <= 0 then
    raise exception 'BOM ยังไม่ได้ตั้งจำนวนซองต่อ Batch' using errcode = 'check_violation';
  end if;
  insert into public.bom_stock_deductions (sku_id, bom_id, quantity_unit, requested_quantity, batch_factor, purpose, reason,
                                           destination_location_id, request_device, created_by)
  values (target_sku_id, active_bom.id, quantity_unit, quantity, round(factor, 6), purpose, btrim(reason),
          destination_location_id, left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  insert into public.bom_stock_deduction_lines (deduction_id, material_id, required_quantity, created_by)
  select saved_row.id, line.material_id, round(sum(line.issue_quantity_per_batch * factor), 4), auth.uid()
  from public.v_bom_item_quantities as line
  where line.bom_id = active_bom.id
  group by line.material_id
  having sum(line.quantity_per_batch) > 0;
  return saved_row;
end;
$$;

commit;
