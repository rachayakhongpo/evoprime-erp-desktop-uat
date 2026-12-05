-- =====================================================================
-- Migration 9: หน้าแก้สูตร BOM แบบระบบเดิม v1.11 (Loss Allowance · น้ำหนักต่อซอง · บันทึกทั้งสูตรครั้งเดียว)
-- ทำอะไร:
--   1) boms + คอลัมน์ unit_weight_grams (น้ำหนัก 1 หน่วยเล็กสุด เช่น ซองละ 10 g) และ loss_allowance_percent
--   2) is_bom_in_use(): BOM ถูกใช้แล้วหรือยัง (มีใบสั่งผลิตหรือการจองอ้างถึง)
--   3) เปลี่ยนกติกาแก้ BOM: เดิม "ไม่ใช่ร่าง = ห้ามแก้" → ใหม่ "เคยถูกใช้แล้ว = ห้ามแก้" (ยังไม่เคยใช้ แก้ทับได้)
--   4) save_bom_formula(): บันทึกทั้งสูตรในคำสั่งเดียว — ยังไม่เคยใช้ → แก้ทับเวอร์ชันเดิม · เคยใช้ → สร้างเวอร์ชันใหม่อัตโนมัติ
--      แล้วเปิดใช้ทันที (ใบสั่งผลิตเก่ายังชี้เวอร์ชันเดิม — ย้อนรอยได้)
--   5) v_bom_item_quantities + issue_quantity_per_batch (รวม Loss) · ยอดแผนจอง/ใบสั่งผลิตใช้ยอดรวม Loss (แบบ v1.11)
-- สูตร Loss (ใช้กับวัตถุดิบที่คิดต่อ Batch เท่านั้น ไม่รวมบรรจุภัณฑ์ — แบบ v1.11):
--   ตัวอย่าง: สูตร 100 kg + Loss 2% → เบิก 102 kg
-- ค่าเริ่มต้น Loss ในฐานข้อมูล = 0 (BOM เดิมที่มีอยู่ตัวเลขไม่เปลี่ยน) · หน้าแก้สูตรตั้งค่าเริ่มต้น 2% ให้ BOM ใหม่
-- ความลับสูตร/ต้นทุน/RLS: เหมือนเดิมทุกอย่าง (ฟังก์ชันใช้สิทธิ์ของผู้เรียก)
-- Rollback: supabase/rollbacks/202611271000_bom_formula_editor.rollback.sql
-- =====================================================================

alter table public.boms
  add column unit_weight_grams numeric(12, 4) check (unit_weight_grams > 0),
  add column loss_allowance_percent numeric(5, 2) not null default 0
    check (loss_allowance_percent between 0 and 50);
comment on column public.boms.unit_weight_grams is 'น้ำหนักสุทธิ 1 หน่วยเล็กสุด (กรัม) เช่น ซองละ 10 g · Batch 200 kg ÷ 10 g = 20,000 ซอง';
comment on column public.boms.loss_allowance_percent is 'เผื่อสูญเสีย (%) เพิ่มปริมาณเบิกวัตถุดิบ: สูตร 100 kg + 2% = เบิก 102 kg';

-- ---------------------------------------------------------------------
-- BOM ถูกใช้แล้วหรือยัง (security definer: ตรวจได้แม้ผู้เรียกมองไม่เห็นใบสั่งผลิตบางใบ)
-- ---------------------------------------------------------------------
create function public.is_bom_in_use(target_bom_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.production_orders where bom_id = target_bom_id)
      or exists (select 1 from public.material_reservations where bom_id = target_bom_id)
$$;
comment on function public.is_bom_in_use(uuid) is 'true = มีใบสั่งผลิตหรือการจองอ้างถึง BOM นี้แล้ว (แก้สูตรไม่ได้ ต้องสร้างเวอร์ชันใหม่)';

-- ---------------------------------------------------------------------
-- กติกาแก้ BOM ใหม่ (แทนที่ฟังก์ชันใน migration 3/4)
-- ---------------------------------------------------------------------
create or replace function public.protect_non_draft_bom()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.is_bom_in_use(old.id) and (
    new.sku_id is distinct from old.sku_id
    or new.version is distinct from old.version
    or new.batch_size is distinct from old.batch_size
    or new.batch_unit is distinct from old.batch_unit
    or new.output_base_units_per_batch is distinct from old.output_base_units_per_batch
    or new.unit_weight_grams is distinct from old.unit_weight_grams
    or new.loss_allowance_percent is distinct from old.loss_allowance_percent
  ) then
    raise exception 'BOM เวอร์ชัน % ถูกใช้ผลิต/จองแล้ว แก้สูตรไม่ได้ ให้บันทึกเป็นเวอร์ชันใหม่', old.version
      using errcode = 'check_violation';
  end if;
  -- ถอยสถานะกลับไม่ได้: archived → อื่น ห้าม, active → draft ห้าม
  if (old.status = 'archived' and new.status <> 'archived')
     or (old.status = 'active' and new.status = 'draft') then
    raise exception 'เปลี่ยนสถานะ BOM จาก % เป็น % ไม่ได้', old.status, new.status
      using errcode = 'check_violation';
  end if;
  if new.status = 'active' and old.status = 'draft' then
    new.activated_at := now();
    new.activated_by := auth.uid();
  end if;
  return new;
end;
$$;

create or replace function public.require_draft_bom_for_item()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_bom_id uuid;
  target_status text;
begin
  if tg_table_name = 'bom_items' then
    target_bom_id := coalesce(new.bom_id, old.bom_id);
  else
    select item.bom_id into target_bom_id
    from public.bom_items as item
    where item.id = coalesce(new.bom_item_id, old.bom_item_id);
  end if;

  select bom.status into target_status from public.boms as bom where bom.id = target_bom_id;
  -- เก็บแล้ว (archived) หรือถูกใช้แล้ว → ห้ามแก้รายการ
  if target_status = 'archived' or public.is_bom_in_use(target_bom_id) then
    raise exception 'BOM นี้ถูกใช้ผลิต/จองแล้ว หรือถูกเก็บแล้ว แก้รายการในสูตรไม่ได้ ให้บันทึกเป็นเวอร์ชันใหม่'
      using errcode = 'check_violation';
  end if;
  if tg_op = 'UPDATE' and tg_table_name = 'bom_items' then
    if new.bom_id is distinct from old.bom_id then
      raise exception 'ย้ายรายการไป BOM อื่นไม่ได้' using errcode = 'check_violation';
    end if;
  end if;
  return coalesce(new, old);
end;
$$;

-- ---------------------------------------------------------------------
-- ปริมาณต่อ Batch + ปริมาณเบิก (รวม Loss) — เพิ่มคอลัมน์ต่อท้าย (คอลัมน์เดิมไม่เปลี่ยน)
-- ---------------------------------------------------------------------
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
  -- ตัวอย่าง: 100 kg × (1 + 2/100) = 102 kg · บรรจุภัณฑ์ไม่บวก Loss
  case
    when item.usage_basis = 'per_batch' then item.quantity * (1 + bom.loss_allowance_percent / 100)
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
  end as issue_quantity_per_batch
from public.bom_items as item
join public.boms as bom on bom.id = item.bom_id
join public.materials as material on material.id = item.material_id;
comment on view public.v_bom_item_quantities is 'ปริมาณสารต่อ 1 Batch ตามสูตร + ปริมาณเบิกรวม Loss (Code + จำนวน ไม่มีชื่อจริง/ราคา)';

-- แผนจอง/ใบสั่งผลิตกันสารตามยอดเบิกจริง (รวม Loss) แบบ v1.11
create or replace view public.v_reservation_material_requirements
with (security_invoker = true)
as
select
  reservation.id as reservation_id,
  reservation.reservation_round,
  reservation.status,
  reservation.needed_by,
  quantity.material_id,
  quantity.material_code,
  quantity.stock_unit,
  quantity.issue_quantity_per_batch * reservation.planned_batch_count as required_quantity
from public.material_reservations as reservation
join public.v_bom_item_quantities as quantity on quantity.bom_id = reservation.bom_id;

create or replace view public.v_material_planning_requirements
with (security_invoker = true)
as
with committed_quantities as (
  select
    requirement.material_id,
    requirement.required_quantity as reserved_quantity,
    0::numeric as production_order_quantity,
    requirement.needed_by
  from public.v_reservation_material_requirements as requirement
  where requirement.status = 'reserved'
  union all
  select
    quantity.material_id,
    0,
    quantity.issue_quantity_per_batch * production_order.planned_batch_count,
    production_order.due_date
  from public.production_orders as production_order
  join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
  where production_order.status in ('draft', 'waiting_materials', 'ready_to_produce')
)
select
  material.id as material_id,
  material.code as material_code,
  material.stock_unit,
  sum(committed.reserved_quantity) as reserved_quantity,
  sum(committed.production_order_quantity) as production_order_quantity,
  sum(committed.reserved_quantity + committed.production_order_quantity) as total_committed_quantity,
  min(committed.needed_by) as earliest_needed_by
from committed_quantities as committed
join public.materials as material on material.id = committed.material_id
group by material.id;

-- ---------------------------------------------------------------------
-- บันทึกทั้งสูตรในคำสั่งเดียว (ล้มทั้งหมดถ้าส่วนใดผิด)
--   formula_items: [{ "material_id": uuid, "usage_basis": "per_batch"|"per_packaging_level",
--                     "packaging_level": 1-3|null, "quantity": >0, "percentage": 0-100|null }]
--   ขนาด Batch เป็น kg เสมอ · ได้ต่อ Batch = floor(Batch kg × 1000 ÷ น้ำหนักต่อหน่วย g)
--   ตัวอย่าง: 200 kg ÷ 10 g = 20,000 ซอง
--   % รวมของวัตถุดิบต้อง = 100 (แบบระบบเดิม ยืนยัน 27 พ.ย. 2569)
-- ใช้สิทธิ์ผู้เรียก: ต้องเป็นผู้บริหาร/R&D (RLS ของ boms, bom_items, % สูตร)
-- ---------------------------------------------------------------------
create function public.save_bom_formula(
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
    insert into public.bom_items (bom_id, material_id, usage_basis, packaging_level, quantity, sort_order)
    values (
      saved_bom.id,
      (formula_item ->> 'material_id')::uuid,
      formula_item ->> 'usage_basis',
      nullif(formula_item ->> 'packaging_level', '')::smallint,
      (formula_item ->> 'quantity')::numeric,
      coalesce((formula_item ->> 'sort_order')::smallint, 100)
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
revoke all on function public.save_bom_formula(uuid, uuid, numeric, numeric, numeric, jsonb) from public, anon;
grant execute on function public.save_bom_formula(uuid, uuid, numeric, numeric, numeric, jsonb) to authenticated;
revoke all on function public.is_bom_in_use(uuid) from public, anon;
grant execute on function public.is_bom_in_use(uuid) to authenticated;
