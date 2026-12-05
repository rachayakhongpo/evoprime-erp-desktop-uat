-- ถอย migration 38 (ชุด 25): R&D + คำตอบ PR #31 (ใบเสนอราคา)
-- คำเตือน:
--   - ข้อมูล R&D ทั้งหมด (งาน · รอบทดลอง · สูตรทดลอง) หาย — สำรองจาก Drive ก่อน (ไฟล์สำรองรายเดือนมีทุกตาราง)
--   - SKU/BOM ร่างที่สร้างจาก R&D ยังอยู่ครบ (ไม่ลบ)
--   - ใบตัดสต็อคเบิกสารทดลอง (SD) ยังอยู่ พร้อม movement ที่ตัดแล้ว · คอลัมน์ rd_trial_id หาย
--     กติกา "ต้องมี SKU/BOM" กลับมาแบบ NOT VALID (ไม่ลบใบเก่าที่ไม่มี SKU)
--   - แถวรูปแนบรอบทดลอง (entity_type rd_trial) ถูกลบตามตาราง R&D (ไฟล์รูปยังอยู่ใน Storage restricted/rd_trial/)
--   - วางแผนกลับมาไม่เห็นใบเสนอราคา · ใบที่วางแผนทำไว้ยังอยู่
--   - กฎแจ้งเตือน LINE 2 รายการ: ปิดไว้ (ไม่ลบ ถ้ามีประวัติแจ้งเตือนแล้ว)
begin;
drop function if exists public.request_rd_trial_deduction(uuid, integer, text, uuid, text);
drop function if exists public.approve_rd_project(uuid, uuid, uuid, text, text, numeric, text);
drop function if exists public.require_rd_trial_materials(uuid);
drop function if exists public.save_rd_trial(uuid, uuid, jsonb, jsonb, text[]);
drop function if exists public.set_rd_project_status(uuid, text, text);
drop function if exists public.save_rd_project(uuid, uuid, text, text, text, date);
drop function if exists public.rd_default_price_per_kg(uuid);
drop function if exists public.rd_kilograms_to_stock_unit(numeric, uuid);

drop view if exists public.v_bom_stock_deductions;
drop function if exists public.rd_trial_reference(uuid);
alter table public.bom_stock_deductions drop constraint if exists bom_stock_deductions_source_check;
alter table public.bom_stock_deductions drop column if exists rd_trial_id;
alter table public.bom_stock_deductions add constraint bom_stock_deductions_requires_sku_bom
  check (sku_id is not null and bom_id is not null) not valid;
create view public.v_bom_stock_deductions
with (security_invoker = true)
as
select
  deduction.*,
  sku.code as sku_code,
  sku.name as sku_name,
  bom.version as bom_version,
  bom.loss_allowance_percent,
  bom.output_base_units_per_batch,
  round(deduction.batch_factor * bom.output_base_units_per_batch) as base_units,
  location.code as destination_code,
  (select count(*) from public.bom_stock_deduction_lines as line where line.deduction_id = deduction.id) as line_count,
  coalesce(nullif(requester.nickname, ''), requester.full_name) as created_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as decided_by_name
from public.bom_stock_deductions as deduction
join public.skus as sku on sku.id = deduction.sku_id
join public.boms as bom on bom.id = deduction.bom_id
left join public.storage_locations as location on location.id = deduction.destination_location_id
left join public.profiles as requester on requester.id = deduction.created_by
left join public.profiles as decider on decider.id = deduction.decided_by;
revoke all on public.v_bom_stock_deductions from anon, public;
grant select on public.v_bom_stock_deductions to authenticated;

drop policy attachments_select on public.attachments;
create policy attachments_select on public.attachments for select to authenticated
  using (public.is_active_staff() and (not is_restricted or public.can_see_material_names()));
delete from public.attachments where entity_type = 'rd_trial';
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue', 'batch_waste',
  'delivery_dispatch', 'delivery_arrival', 'expense'
));
do $$
begin
  if to_regclass('storage.objects') is not null then
    drop policy if exists erp_attachments_select on storage.objects;
    execute $policy$
      create policy erp_attachments_select on storage.objects for select to authenticated
      using (bucket_id = 'erp-attachments' and public.is_active_staff()
             and ((storage.foldername(name))[1] = 'general' or public.can_see_material_names()))
    $policy$;
  end if;
end;
$$;

drop view if exists public.v_rd_projects;
drop view if exists public.v_rd_trials;
drop view if exists public.v_rd_trial_items;
alter table public.rd_projects drop constraint if exists rd_projects_approved_trial_id_fkey;
drop table if exists public.rd_trial_items;
drop table if exists public.rd_trials;
drop table if exists public.rd_projects;
drop function if exists public.require_rd_position();
drop function if exists public.can_see_rd();
delete from public.document_number_counters where document_type_code = 'rd_project';
delete from public.document_types where code = 'rd_project';

-- ใบเสนอราคา: กลับเป็นแบบชุด 24
drop function if exists public.apply_quotation_prices_to_skus(uuid);
drop function if exists public.copy_quotation(uuid);
delete from public.notification_rule_groups where event_type in ('quotation_price_approval', 'quotation_confirmed');
update public.notification_rules set is_enabled = false where event_type in ('quotation_price_approval', 'quotation_confirmed');
delete from public.notification_rules as rule
where rule.event_type in ('quotation_price_approval', 'quotation_confirmed')
  and not exists (select 1 from public.notifications as notification where notification.event_type = rule.event_type);
drop policy quotations_select on public.quotations;
drop policy quotation_items_select on public.quotation_items;
create policy quotations_select on public.quotations for select to authenticated using (public.can_see_billing());
create policy quotation_items_select on public.quotation_items for select to authenticated using (public.can_see_billing());

create or replace function public.save_quotation(
  target_quotation_id uuid,
  customer_id uuid,
  valid_until date,
  items jsonb,
  requested_delivery_date date default null,
  vat_percent numeric default 7,
  payment_terms text default null,
  notes text default null
)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  item jsonb;
  position_number integer := 0;
  units_per_level numeric;
  sku_customer uuid;
begin
  perform public.require_quotation_position();
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มรายการอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.customers where id = save_quotation.customer_id and is_active) then
    raise exception 'เลือกลูกค้า' using errcode = 'check_violation';
  end if;
  if valid_until is null or valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'วันยืนราคาต้องไม่ก่อนวันนี้' using errcode = 'check_violation';
  end if;
  if target_quotation_id is null then
    insert into public.quotations (customer_id, valid_until, requested_delivery_date, vat_percent, payment_terms, notes)
    values (save_quotation.customer_id, save_quotation.valid_until, save_quotation.requested_delivery_date,
            coalesce(save_quotation.vat_percent, 7), nullif(btrim(save_quotation.payment_terms), ''),
            nullif(btrim(save_quotation.notes), ''))
    returning * into saved;
  else
    select * into saved from public.quotations where id = target_quotation_id for update;
    if saved.id is null or saved.status <> 'draft' then
      raise exception 'แก้ได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
    end if;
    update public.quotations
    set customer_id = save_quotation.customer_id, valid_until = save_quotation.valid_until,
        requested_delivery_date = save_quotation.requested_delivery_date,
        vat_percent = coalesce(save_quotation.vat_percent, 7),
        payment_terms = nullif(btrim(save_quotation.payment_terms), ''), notes = nullif(btrim(save_quotation.notes), ''),
        -- แก้ราคาหลังอนุมัติ = ต้องอนุมัติใหม่
        price_approval_status = 'not_required', price_decided_at = null, price_decided_by = null,
        price_decision_device = null, price_decision_note = null
    where id = saved.id
    returning * into saved;
    delete from public.quotation_items where quotation_id = saved.id;
  end if;

  for item in select value from jsonb_array_elements(items) loop
    position_number := position_number + 1;
    select sku.customer_id into sku_customer from public.skus as sku where sku.id = (item ->> 'sku_id')::uuid and sku.is_active;
    if not found then
      raise exception 'รายการที่ %: เลือก SKU', position_number using errcode = 'check_violation';
    end if;
    if coalesce((item ->> 'quantity')::numeric, 0) <= 0 or (item ->> 'quantity')::numeric <> trunc((item ->> 'quantity')::numeric) then
      raise exception 'รายการที่ %: จำนวนต้องเป็นจำนวนเต็มมากกว่า 0', position_number using errcode = 'check_violation';
    end if;
    if nullif(item ->> 'unit_price', '') is null or (item ->> 'unit_price')::numeric < 0 then
      raise exception 'รายการที่ %: กรอกราคาต่อซอง', position_number using errcode = 'check_violation';
    end if;
    units_per_level := public.sku_base_units_per_level((item ->> 'sku_id')::uuid, coalesce((item ->> 'packaging_level')::smallint, 1::smallint));
    if units_per_level is null then
      raise exception 'รายการที่ %: SKU ยังตั้งหน่วยบรรจุไม่ครบชั้นที่เลือก', position_number using errcode = 'check_violation';
    end if;
    insert into public.quotation_items (quotation_id, sku_id, quantity, packaging_level, base_units, unit_price,
                                        agreed_unit_price, requested_delivery_date, sort_order, notes)
    values (saved.id, (item ->> 'sku_id')::uuid, (item ->> 'quantity')::integer,
            coalesce((item ->> 'packaging_level')::smallint, 1::smallint),
            (item ->> 'quantity')::integer * units_per_level, round((item ->> 'unit_price')::numeric, 4),
            public.sku_agreed_price_per_base_unit((item ->> 'sku_id')::uuid),
            nullif(item ->> 'requested_delivery_date', '')::date, position_number * 10, nullif(btrim(item ->> 'notes'), ''));
  end loop;
  return saved;
end;
$$;

create or replace function public.send_quotation(target_quotation_id uuid, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  needs_approval boolean;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' then
    raise exception 'ส่งได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'เลยวันยืนราคาแล้ว — แก้วันยืนราคาก่อนส่ง' using errcode = 'check_violation';
  end if;
  select exists (
    select 1 from public.quotation_items as item
    where item.quotation_id = saved.id and (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price)
  ) into needs_approval;
  if needs_approval and saved.price_approval_status <> 'approved' then
    if public.has_position('executive') then
      update public.quotations
      set price_approval_status = 'approved', price_decided_at = now(), price_decided_by = auth.uid(),
          price_decision_device = left(nullif(btrim(device), ''), 300), price_decision_note = 'ผู้บริหารส่งเอง'
      where id = saved.id;
    else
      update public.quotations set price_approval_status = 'pending' where id = saved.id returning * into saved;
      return saved;   -- รอผู้บริหารอนุมัติราคา (ยังเป็นร่าง)
    end if;
  end if;
  update public.quotations
  set status = 'sent', sent_at = now(), sent_by = auth.uid(),
      price_approval_status = case when needs_approval then 'approved' else 'not_required' end
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

create or replace function public.confirm_quotation(target_quotation_id uuid, customer_reference text default null, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  created_po public.customer_purchase_orders;
  item public.quotation_items;
  created_item_id uuid;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'sent' then
    raise exception 'ยืนยันได้เฉพาะใบเสนอราคาที่ส่งแล้ว' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'ใบเสนอราคาหมดอายุแล้ว (ยืนราคาถึง %) — ทำใบใหม่', to_char(saved.valid_until, 'DD/MM/YYYY')
      using errcode = 'check_violation';
  end if;
  insert into public.customer_purchase_orders (customer_id, customer_reference, requested_delivery_date, notes, created_by)
  values (saved.customer_id, nullif(btrim(customer_reference), ''), saved.requested_delivery_date,
          concat_ws(' · ', 'จาก ' || saved.document_number, saved.notes), auth.uid())
  returning * into created_po;
  for item in select * from public.quotation_items where quotation_id = saved.id order by sort_order loop
    insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units,
                                          requested_delivery_date, sort_order, notes, created_by)
    values (created_po.id, item.sku_id, item.quantity, item.packaging_level, item.base_units,
            coalesce(item.requested_delivery_date, saved.requested_delivery_date), item.sort_order, item.notes, auth.uid())
    returning id into created_item_id;
    insert into public.customer_po_item_prices (customer_po_item_id, unit_price, created_by)
    values (created_item_id, item.unit_price, auth.uid());
  end loop;
  update public.quotations
  set status = 'confirmed', confirmed_at = now(), confirmed_by = auth.uid(), confirm_device = left(nullif(btrim(device), ''), 300),
      customer_reference = nullif(btrim(confirm_quotation.customer_reference), ''), customer_po_id = created_po.id
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

create or replace function public.quotation_sku_prices()
returns table (sku_id uuid, agreed_unit_price numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.require_quotation_position();
  return query
  select sku.id, public.sku_agreed_price_per_base_unit(sku.id) from public.skus as sku where sku.is_active;
end;
$$;

drop function if exists public.require_quotation_draft_position();
delete from supabase_migrations.schema_migrations where version = '202612191000';
commit;
