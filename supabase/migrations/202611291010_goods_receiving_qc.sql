-- =====================================================================
-- Migration 14: รับของเข้า + QC รับเข้า (Blueprint 4.6 · mockup 10, 05)
-- ทำอะไร:
--   goods_receipts            ใบรับของ GR-2569-0001 ต่อนัดของเข้าของ PO (รับบางส่วนได้ · ปิดการรับ = ปิดนัด)
--   v_purchase_order_receipt_progress  สั่ง vs รับจริงต่อรายการ (ขาด/เกินเป็น %)
--   qc_form_templates/fields  ฟอร์ม QC ปรับได้ต่อจุดตรวจ มีเวอร์ชัน (Blueprint 6)
--   qc_inspections/values     ผลตรวจต่อ Lot + ค่าที่กรอก + ช่องที่ QC เพิ่มเองหน้างาน
--   ฟังก์ชัน:
--     start_goods_receipt()       คลัง: เริ่มรับจากนัดของเข้า
--     attach_receipt_documents()  คลัง: รูปใบส่งของ / COA
--     receive_purchase_lot()      คลัง: ต่อรายการ ถุง · น้ำหนักรับจริง · Lot Supplier · หมดอายุ · รูป
--                                 → ออก Lot M-0017-2611-004 เข้า "กักกัน QC" สถานะรอ QC (ยังเบิกไม่ได้)
--     close_goods_receipt()       คลัง: ปิดการรับ → นัดของเข้าเป็น "รับแล้ว" + ลงประวัติ PO
--     save_qc_form_template()     QC/ผู้บริหาร: บันทึกแม่แบบเป็นเวอร์ชันใหม่ (ผลตรวจเดิมอ้างเวอร์ชันเดิม)
--     record_qc_inspection()      QC: ผ่านหลาย Lot พร้อมกัน / ตรวจแยกด้วยฟอร์ม / ไม่ผ่านทีละ Lot
--                                 ผ่าน (วัตถุดิบ) = ย้ายกักกัน → คลังหลัก · ผ่าน (FG) = พร้อมส่ง · ไม่ผ่าน = ค้างกักกัน
--     return_lot_to_supplier()    จัดซื้อ/คลัง: Lot ไม่ผ่าน ส่งคืน Supplier = movement ออก
-- กติกาสำคัญ:
--   - ขาด/เกิน % = (รับ − สั่ง) ÷ สั่ง × 100 · ตัวอย่าง: สั่ง 600 รับ 598.5 → ขาด 1.5 kg (−0.25%)
--   - ตรวจแยกแล้วค่าตัวเลขนอกเกณฑ์ min-max → กด "ผ่าน" ไม่ได้ (ต้องเลือกไม่ผ่าน) · ตัวอย่าง: ความชื้น ≤ 6 กรอก 6.4 → ไม่ผ่าน
--   - ไม่ผ่านต้องมีเหตุผล และตัดสินทีละ Lot (Blueprint 4.6)
-- Rollback: supabase/rollbacks/202611291010_goods_receiving_qc.rollback.sql
-- =====================================================================

insert into public.document_types (code, name_th, prefix) values ('goods_receipt', 'ใบรับของ', 'GR')
on conflict (code) do nothing;

-- ประวัติ PO: เพิ่มเหตุการณ์ "รับของแล้ว"
alter table public.purchase_order_events drop constraint purchase_order_events_event_type_check;
alter table public.purchase_order_events add constraint purchase_order_events_event_type_check
  check (event_type in (
    'created', 'submitted', 'approved', 'returned', 'cancelled', 'delivery_scheduled', 'delivery_rescheduled',
    'delivery_received'
  ));

-- ---------------------------------------------------------------------
-- 1) ใบรับของ
-- ---------------------------------------------------------------------
create table public.goods_receipts (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,
  purchase_order_id uuid not null references public.purchase_orders (id),
  purchase_order_delivery_id uuid references public.purchase_order_deliveries (id),
  status text not null default 'receiving' check (status in ('receiving', 'closed')),
  closed_at timestamptz,
  closed_by uuid,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.goods_receipts is 'ใบรับของต่อนัดของเข้า — receiving = กำลังรับ · closed = ปิดการรับแล้ว';
create index goods_receipts_order_idx on public.goods_receipts (purchase_order_id);
create unique index goods_receipts_open_delivery_idx on public.goods_receipts (purchase_order_delivery_id)
  where status = 'receiving';
create trigger goods_receipts_assign_number
  before insert or update on public.goods_receipts
  for each row execute function public.assign_document_number('goods_receipt');

alter table public.lots
  add constraint lots_goods_receipt_fk foreign key (goods_receipt_id) references public.goods_receipts (id);

-- ---------------------------------------------------------------------
-- 2) ฟอร์ม QC ปรับได้ (แม่แบบต่อจุดตรวจ + เวอร์ชัน)
--   checkpoint: receiving = QC รับเข้า (วัตถุดิบ/บรรจุภัณฑ์) · fg_release = QC FG ก่อนพร้อมส่ง
--   field_type: pass_fail ผ่าน/ไม่ผ่าน · number ตัวเลข (min-max) · choice ตัวเลือก · text ข้อความ · photo รูป (บังคับ/ไม่)
-- ---------------------------------------------------------------------
create table public.qc_form_templates (
  id uuid primary key default gen_random_uuid(),
  checkpoint text not null check (checkpoint in ('receiving', 'fg_release')),
  name text not null check (btrim(name) <> ''),
  version integer not null check (version >= 1),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (checkpoint, version)
);
comment on table public.qc_form_templates is 'แม่แบบฟอร์ม QC ต่อจุดตรวจ — แก้ = เวอร์ชันใหม่ (ผลตรวจเดิมยังอ้างเวอร์ชันเดิม)';
create unique index qc_form_templates_active_idx on public.qc_form_templates (checkpoint) where is_active;

create table public.qc_form_fields (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references public.qc_form_templates (id),
  label text not null check (btrim(label) <> ''),
  field_type text not null check (field_type in ('pass_fail', 'number', 'choice', 'text', 'photo')),
  unit text,
  min_value numeric,
  max_value numeric,
  options text[],
  is_required boolean not null default false,
  sort_order smallint not null default 100,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (field_type <> 'choice' or coalesce(array_length(options, 1), 0) >= 2),
  check (min_value is null or max_value is null or min_value <= max_value)
);
create index qc_form_fields_template_idx on public.qc_form_fields (template_id, sort_order);

-- ค่าเริ่มต้น (Blueprint 6): รับเข้า = ผ่าน/ไม่ผ่าน + รูป + หมายเหตุ + ความชื้น
-- (ผ่าน/ไม่ผ่าน = ปุ่มตัดสิน · หมายเหตุ = ช่องหมายเหตุของผลตรวจ — ทุกฟอร์มมีอยู่แล้ว)
with receiving as (
  insert into public.qc_form_templates (checkpoint, name, version) values ('receiving', 'QC รับเข้า', 1)
  returning id
)
insert into public.qc_form_fields (template_id, label, field_type, unit, is_required, sort_order)
select receiving.id, field.label, field.field_type, field.unit, field.is_required, field.sort_order
from receiving, (values
  ('ความชื้น', 'number', '%', false, 1),
  ('รูปถ่าย', 'photo', null, true, 2)
) as field (label, field_type, unit, is_required, sort_order);

with fg as (
  insert into public.qc_form_templates (checkpoint, name, version) values ('fg_release', 'QC FG ก่อนส่ง', 1)
  returning id
)
insert into public.qc_form_fields (template_id, label, field_type, options, is_required, sort_order)
select fg.id, field.label, field.field_type, field.options, field.is_required, field.sort_order
from fg, (values
  ('สภาพลัง/ฉลาก', 'choice', array['ปกติ', 'ลังบุบ', 'ฉลากผิด'], true, 1),
  ('รูปถ่าย', 'photo', null::text[], true, 2)
) as field (label, field_type, options, is_required, sort_order);

-- ---------------------------------------------------------------------
-- 3) ผลตรวจ QC
-- ---------------------------------------------------------------------
create table public.qc_inspections (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null references public.lots (id),
  template_id uuid references public.qc_form_templates (id),   -- ว่าง = ผ่านแบบกดหลาย Lot พร้อมกัน
  result text not null check (result in ('passed', 'failed')),
  note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (result <> 'failed' or nullif(btrim(note), '') is not null)
);
comment on table public.qc_inspections is 'ผลตรวจ QC ต่อ Lot — บันทึกผู้ตรวจ เวลา อุปกรณ์';
create index qc_inspections_lot_idx on public.qc_inspections (lot_id);

create table public.qc_inspection_values (
  id uuid primary key default gen_random_uuid(),
  inspection_id uuid not null references public.qc_inspections (id),
  field_id uuid references public.qc_form_fields (id),       -- ว่าง = ช่องที่ QC เพิ่มเองหน้างาน
  label text not null,
  value_text text,
  value_number numeric,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index qc_inspection_values_inspection_idx on public.qc_inspection_values (inspection_id);

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'goods_receipts', 'qc_form_templates', 'qc_form_fields', 'qc_inspections', 'qc_inspection_values'
  ] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
    execute format(
      'create policy %I on public.%I for select to authenticated using (public.is_active_staff())',
      table_name || '_select', table_name);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 4) ฟังก์ชันรับของ (คลัง ผู้จัดการ ผู้บริหาร)
-- ---------------------------------------------------------------------
create function public.start_goods_receipt(target_delivery_id uuid)
returns public.goods_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  delivery public.purchase_order_deliveries;
  saved_receipt public.goods_receipts;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'รับของเข้าได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into delivery from public.purchase_order_deliveries where id = target_delivery_id for update;
  if delivery.id is null or delivery.status <> 'scheduled' then
    raise exception 'ไม่พบนัดของเข้าที่รออยู่' using errcode = 'no_data_found';
  end if;
  select * into saved_receipt from public.goods_receipts
  where purchase_order_delivery_id = target_delivery_id and status = 'receiving';
  if saved_receipt.id is null then
    insert into public.goods_receipts (purchase_order_id, purchase_order_delivery_id, created_by)
    values (delivery.purchase_order_id, target_delivery_id, auth.uid())
    returning * into saved_receipt;
  end if;
  return saved_receipt;
end;
$$;

-- รูปใบส่งของ / COA (อาจมีชื่อสารจริง → restricted/)
create function public.attach_receipt_documents(target_receipt_id uuid, paths text[], caption text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'แนบเอกสารรับของได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not exists (select 1 from public.goods_receipts where id = target_receipt_id) then
    raise exception 'ไม่พบใบรับของ' using errcode = 'no_data_found';
  end if;
  return public.attach_files('goods_receipt', target_receipt_id, paths, true, caption);
end;
$$;

-- รับ 1 รายการ → Lot ใหม่ในกักกัน QC
-- ตัวอย่าง: M-0017 · 24 ถุง · 598.5 kg · Lot Supplier TB2611A · หมดอายุ 2027-08-01 → M-0017-2611-004 (รอ QC)
create function public.receive_purchase_lot(
  target_receipt_id uuid,
  target_order_item_id uuid,
  received_quantity numeric,
  container_count integer default null,
  supplier_lot_number text default null,
  expiry_date date default null,
  notes text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.lots
language plpgsql
security definer
set search_path = ''
as $$
declare
  receipt public.goods_receipts;
  order_item public.purchase_order_items;
  material_code text;
  lot_prefix text;
  quarantine_id uuid := public.default_location('quarantine');
  saved_lot public.lots;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'รับของเข้าได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into receipt from public.goods_receipts where id = target_receipt_id for update;
  if receipt.id is null or receipt.status <> 'receiving' then
    raise exception 'ใบรับของนี้ปิดแล้วหรือไม่พบ' using errcode = 'check_violation';
  end if;
  select * into order_item from public.purchase_order_items
  where id = target_order_item_id and purchase_order_id = receipt.purchase_order_id;
  if order_item.id is null then
    raise exception 'รายการนี้ไม่อยู่ในใบสั่งซื้อของใบรับ' using errcode = 'check_violation';
  end if;
  if received_quantity is null or received_quantity <= 0 then
    raise exception 'กรอกน้ำหนัก/จำนวนรับจริงมากกว่า 0' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปถุง/ป้ายอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  if quarantine_id is null then
    raise exception 'ยังไม่มีห้องกักกัน QC — เพิ่มในตั้งค่า → ห้องคลัง' using errcode = 'check_violation';
  end if;

  select code into material_code from public.materials where id = order_item.material_id;
  lot_prefix := material_code || '-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM');
  insert into public.lots (
    lot_number, lot_kind, material_id, purchase_order_item_id, goods_receipt_id, supplier_lot_number,
    container_count, expiry_date, notes, created_by
  ) values (
    lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 3), 'material', order_item.material_id,
    order_item.id, receipt.id, nullif(btrim(supplier_lot_number), ''), receive_purchase_lot.container_count,
    receive_purchase_lot.expiry_date, nullif(btrim(notes), ''), auth.uid()
  )
  returning * into saved_lot;
  perform public.record_stock_movement(
    saved_lot.id, 'receive', null, quarantine_id, received_quantity, 'รับจาก PO', null, device);
  perform public.attach_files('lot', saved_lot.id, photo_paths, true, 'รูปตอนรับของ');
  return saved_lot;
end;
$$;

create function public.close_goods_receipt(target_receipt_id uuid, note text default null)
returns public.goods_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_receipt public.goods_receipts;
  lot_count integer;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ปิดการรับได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select count(*) into lot_count from public.lots where goods_receipt_id = target_receipt_id;
  if lot_count = 0 then
    raise exception 'ยังไม่ได้บันทึกรับรายการใด' using errcode = 'check_violation';
  end if;
  update public.goods_receipts
  set status = 'closed', closed_at = now(), closed_by = auth.uid(), notes = coalesce(nullif(btrim(note), ''), notes)
  where id = target_receipt_id and status = 'receiving'
  returning * into saved_receipt;
  if saved_receipt.id is null then
    raise exception 'ใบรับของนี้ปิดแล้วหรือไม่พบ' using errcode = 'check_violation';
  end if;
  update public.purchase_order_deliveries set status = 'received'
  where id = saved_receipt.purchase_order_delivery_id and status = 'scheduled';
  insert into public.purchase_order_events (purchase_order_id, event_type, note, created_by)
  values (saved_receipt.purchase_order_id, 'delivery_received',
          'รับของ ' || saved_receipt.document_number || ' · ' || lot_count || ' Lot → กักกัน QC', auth.uid());
  return saved_receipt;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) ฟังก์ชัน QC
-- ---------------------------------------------------------------------

-- fields = [{ "label": "ความชื้น", "field_type": "number", "unit": "%", "min_value": null, "max_value": 6,
--             "options": null, "is_required": true }]
create function public.save_qc_form_template(target_checkpoint text, template_name text, fields jsonb)
returns public.qc_form_templates
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_template public.qc_form_templates;
  next_version integer;
  field jsonb;
  position_number integer := 0;
begin
  if not public.has_position('executive', 'qc') then
    raise exception 'แก้ฟอร์ม QC ได้เฉพาะ QC หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if jsonb_typeof(fields) <> 'array' or jsonb_array_length(fields) = 0 then
    raise exception 'ฟอร์มต้องมีอย่างน้อย 1 ช่อง' using errcode = 'check_violation';
  end if;
  select coalesce(max(version), 0) + 1 into next_version from public.qc_form_templates where checkpoint = target_checkpoint;
  update public.qc_form_templates set is_active = false where checkpoint = target_checkpoint and is_active;
  insert into public.qc_form_templates (checkpoint, name, version, created_by)
  values (target_checkpoint, btrim(template_name), next_version, auth.uid())
  returning * into saved_template;
  for field in select value from jsonb_array_elements(fields) loop
    position_number := position_number + 1;
    insert into public.qc_form_fields (
      template_id, label, field_type, unit, min_value, max_value, options, is_required, sort_order, created_by
    ) values (
      saved_template.id, btrim(field ->> 'label'), field ->> 'field_type', nullif(btrim(field ->> 'unit'), ''),
      (field ->> 'min_value')::numeric, (field ->> 'max_value')::numeric,
      case when jsonb_typeof(field -> 'options') = 'array'
        then array(select jsonb_array_elements_text(field -> 'options')) end,
      coalesce((field ->> 'is_required')::boolean, false), position_number, auth.uid()
    );
  end loop;
  return saved_template;
end;
$$;

-- บันทึกผล QC
--   target_lot_ids: ผ่านหลาย Lot พร้อมกันได้ · ไม่ผ่าน = 1 Lot + เหตุผล
--   field_values = [{ "field_id": uuid, "value_text": "...", "value_number": 5.2 }]  (ตามแม่แบบ)
--   extra_values = [{ "label": "สีผง", "value_text": "ขาวนวล" }, { "label": "pH", "value_number": 6.8 }]  (QC เพิ่มเอง)
-- ตัวอย่าง: ผ่าน M-0017-2611-002 + M-0042-2611-001 พร้อมกัน → ทั้งสอง Lot ย้ายกักกัน → คลังหลัก ใช้ได้ทันที
create function public.record_qc_inspection(
  target_lot_ids uuid[],
  passed boolean,
  template_id uuid default null,
  field_values jsonb default '[]'::jsonb,
  extra_values jsonb default '[]'::jsonb,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  inspection_id uuid;
  form_field public.qc_form_fields;
  given jsonb;
  extra jsonb;
  main_id uuid := public.default_location('main');
  quarantine_balance record;
  inspected integer := 0;
  clean_note text := nullif(btrim(note), '');
begin
  if not public.has_position('executive', 'qc') then
    raise exception 'บันทึกผล QC ได้เฉพาะ QC หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if coalesce(array_length(target_lot_ids, 1), 0) = 0 then
    raise exception 'เลือก Lot อย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if not passed then
    if array_length(target_lot_ids, 1) > 1 then
      raise exception 'ไม่ผ่านต้องบันทึกทีละ Lot' using errcode = 'check_violation';
    end if;
    if clean_note is null then
      raise exception 'ไม่ผ่านต้องใส่เหตุผลในหมายเหตุ' using errcode = 'check_violation';
    end if;
  end if;

  -- ตรวจแยกด้วยฟอร์ม: ช่องบังคับต้องครบ · ตัวเลขนอกเกณฑ์ห้ามกดผ่าน
  if template_id is not null then
    for form_field in select * from public.qc_form_fields where qc_form_fields.template_id = record_qc_inspection.template_id loop
      given := null;
      select value into given from jsonb_array_elements(coalesce(field_values, '[]'::jsonb))
      where value ->> 'field_id' = form_field.id::text limit 1;
      if form_field.field_type = 'photo' then
        if form_field.is_required and coalesce(array_length(photo_paths, 1), 0) = 0 then
          raise exception using errcode = 'check_violation', message = 'ต้องถ่ายรูป: ' || form_field.label;
        end if;
      elsif form_field.is_required and nullif(btrim(coalesce(given ->> 'value_text', given ->> 'value_number')), '') is null then
        raise exception using errcode = 'check_violation', message = 'กรอกให้ครบ: ' || form_field.label;
      end if;
      if passed and form_field.field_type = 'number' and (given ->> 'value_number') is not null
         and ((form_field.min_value is not null and (given ->> 'value_number')::numeric < form_field.min_value)
           or (form_field.max_value is not null and (given ->> 'value_number')::numeric > form_field.max_value)) then
        raise exception using errcode = 'check_violation',
          message = form_field.label || ' นอกเกณฑ์ — เลือก "ไม่ผ่าน" หรือแก้ค่า';
      end if;
      if passed and form_field.field_type = 'pass_fail' and given ->> 'value_text' = 'ไม่ผ่าน' then
        raise exception using errcode = 'check_violation', message = form_field.label || ' ไม่ผ่าน — เลือก "ไม่ผ่าน" ทั้ง Lot';
      end if;
    end loop;
  end if;

  for target_lot in select * from public.lots where id = any (target_lot_ids) order by lot_number for update loop
    if target_lot.status <> 'hold' then
      raise exception using errcode = 'check_violation', message = 'Lot ' || target_lot.lot_number || ' ไม่ได้รอ QC แล้ว';
    end if;
    insert into public.qc_inspections (lot_id, template_id, result, note, device, created_by)
    values (target_lot.id, record_qc_inspection.template_id, case when passed then 'passed' else 'failed' end,
            clean_note, left(nullif(btrim(device), ''), 300), auth.uid())
    returning id into inspection_id;
    insert into public.qc_inspection_values (inspection_id, field_id, label, value_text, value_number, created_by)
    select inspection_id, form_field_row.id, form_field_row.label, nullif(btrim(value ->> 'value_text'), ''),
           (value ->> 'value_number')::numeric, auth.uid()
    from jsonb_array_elements(coalesce(field_values, '[]'::jsonb)) as value
    join public.qc_form_fields as form_field_row on form_field_row.id = (value ->> 'field_id')::uuid
    where record_qc_inspection.template_id is not null and form_field_row.template_id = record_qc_inspection.template_id;
    for extra in select value from jsonb_array_elements(coalesce(extra_values, '[]'::jsonb)) loop
      if nullif(btrim(extra ->> 'label'), '') is not null then
        insert into public.qc_inspection_values (inspection_id, label, value_text, value_number, created_by)
        values (inspection_id, btrim(extra ->> 'label'), nullif(btrim(extra ->> 'value_text'), ''),
                (extra ->> 'value_number')::numeric, auth.uid());
      end if;
    end loop;
    perform public.attach_files('qc_inspection', inspection_id, photo_paths, target_lot.lot_kind = 'material', 'รูป QC');

    update public.lots
    set status = case when passed then 'released' else 'rejected' end, status_changed_at = now(), status_changed_by = auth.uid()
    where id = target_lot.id;
    -- วัตถุดิบผ่าน: ย้ายยอดทั้งหมดในห้องกักกันเข้าคลังหลัก · FG ผ่าน: อยู่คลัง FG สถานะพร้อมส่ง
    if passed and target_lot.lot_kind = 'material' then
      if main_id is null then
        raise exception 'ยังไม่มีห้องคลังหลัก' using errcode = 'check_violation';
      end if;
      for quarantine_balance in
        select balance.location_id, balance.quantity
        from public.v_lot_location_balances as balance
        join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
        where balance.lot_id = target_lot.id and balance.quantity > 0
      loop
        perform public.record_stock_movement(target_lot.id, 'qc_release', quarantine_balance.location_id, main_id,
          quarantine_balance.quantity, 'QC ผ่าน', null, device);
      end loop;
    end if;
    inspected := inspected + 1;
  end loop;
  if inspected <> array_length(target_lot_ids, 1) then
    raise exception 'ไม่พบ Lot บางรายการ' using errcode = 'no_data_found';
  end if;
  return inspected;
end;
$$;

-- Lot ไม่ผ่าน → ส่งคืน Supplier (ยอดในกักกันออกจากโรงงาน)
create function public.return_lot_to_supplier(target_lot_id uuid, note text, device text default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  quarantine_balance record;
  moved integer := 0;
begin
  if not public.has_position('executive', 'purchasing', 'warehouse') then
    raise exception 'ส่งคืน Supplier ได้เฉพาะจัดซื้อ คลัง หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(note), '') is null then
    raise exception 'ใส่หมายเหตุการส่งคืน (เช่น เลขใบคืน/ผู้รับ)' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id;
  if target_lot.id is null or target_lot.status <> 'rejected' then
    raise exception 'ส่งคืนได้เฉพาะ Lot ที่ QC ไม่ผ่าน' using errcode = 'check_violation';
  end if;
  for quarantine_balance in
    select balance.location_id, balance.quantity
    from public.v_lot_location_balances as balance
    join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
    where balance.lot_id = target_lot_id and balance.quantity > 0
  loop
    perform public.record_stock_movement(target_lot_id, 'return_to_supplier', quarantine_balance.location_id, null,
      quarantine_balance.quantity, 'ส่งคืน Supplier (QC ไม่ผ่าน)', note, device);
    moved := moved + 1;
  end loop;
  if moved = 0 then
    raise exception 'Lot นี้ไม่มียอดค้างในกักกัน' using errcode = 'check_violation';
  end if;
  return moved;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.start_goods_receipt(uuid)',
    'public.attach_receipt_documents(uuid, text[], text)',
    'public.receive_purchase_lot(uuid, uuid, numeric, integer, text, date, text, text[], text)',
    'public.close_goods_receipt(uuid, text)',
    'public.save_qc_form_template(text, text, jsonb)',
    'public.record_qc_inspection(uuid[], boolean, uuid, jsonb, jsonb, text, text[], text)',
    'public.return_lot_to_supplier(uuid, text, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 6) Views
-- ---------------------------------------------------------------------

-- สั่ง vs รับจริงต่อรายการ PO · ตัวอย่าง: สั่ง 600 รับ 598.5 → difference −1.5 · −0.25%
create view public.v_purchase_order_receipt_progress
with (security_invoker = true)
as
with received as (
  select lot.purchase_order_item_id, sum(movement.quantity) as quantity, count(distinct lot.id) as lot_count
  from public.stock_movements as movement
  join public.lots as lot on lot.id = movement.lot_id
  where movement.movement_type = 'receive'
  group by lot.purchase_order_item_id
)
select
  item.id as purchase_order_item_id,
  item.purchase_order_id,
  item.material_id,
  material.code as material_code,
  secret.name as material_name,
  material.stock_unit,
  item.quantity as ordered_quantity,
  coalesce(received.quantity, 0) as received_quantity,
  coalesce(received.quantity, 0) - item.quantity as difference_quantity,
  round((coalesce(received.quantity, 0) - item.quantity) / item.quantity * 100, 2) as difference_percent,
  coalesce(received.lot_count, 0) as lot_count,
  item.sort_order
from public.purchase_order_items as item
join public.materials as material on material.id = item.material_id
left join public.material_secrets as secret on secret.material_id = item.material_id
left join received on received.purchase_order_item_id = item.id;
comment on view public.v_purchase_order_receipt_progress is 'สั่ง vs รับจริงต่อรายการ PO (ขาด/เกินเป็น %)';

-- คิว QC: Lot ที่รอตรวจ (วัตถุดิบในกักกัน + FG รอ QC FG)
create view public.v_qc_queue
with (security_invoker = true)
as
select
  lot.id as lot_id,
  lot.lot_number,
  lot.lot_kind,
  lot.material_id,
  material.code as material_code,
  secret.name as material_name,
  material.category_code,
  material.stock_unit,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  coalesce(sum(balance.quantity), 0) as quantity,
  supplier.name as supplier_name,
  receipt.document_number as goods_receipt_number,
  lot.production_order_id,
  lot.batch_reference,
  lot.expiry_date,
  lot.received_at,
  (select count(*) from public.attachments as attachment
    where attachment.entity_type = 'lot' and attachment.entity_id = lot.id) as photo_count
from public.lots as lot
left join public.v_lot_location_balances as balance on balance.lot_id = lot.id
left join public.materials as material on material.id = lot.material_id
left join public.material_secrets as secret on secret.material_id = lot.material_id
left join public.skus as sku on sku.id = lot.sku_id
left join public.goods_receipts as receipt on receipt.id = lot.goods_receipt_id
left join public.purchase_order_items as order_item on order_item.id = lot.purchase_order_item_id
left join public.purchase_orders as purchase_order on purchase_order.id = order_item.purchase_order_id
left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
where lot.status = 'hold'
group by lot.id, material.id, secret.name, sku.id, supplier.name, receipt.document_number;
comment on view public.v_qc_queue is 'Lot ที่รอ QC (รับเข้า + FG) พร้อมจำนวนรูปตอนรับ';

revoke all on public.v_purchase_order_receipt_progress, public.v_qc_queue from anon, public;
grant select on public.v_purchase_order_receipt_progress, public.v_qc_queue to authenticated;
