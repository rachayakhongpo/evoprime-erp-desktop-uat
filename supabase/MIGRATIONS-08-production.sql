-- =====================================================================
-- MIGRATIONS-08 — ชุดที่ 8: ผลิต 3 ขั้น ชั่ง → ผสม → บรรจุ + QC ระหว่างผลิต (เฟส 3 ชุด A)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → เสร็จ ไม่ต้องทำอะไรต่อ
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612021000_production_batches.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010')) <> 20 then
    raise exception 'ต้องรัน MIGRATIONS-07-requisition-rounds.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612021000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612021000_production_batches.sql
-- #####################################################################

-- =====================================================================
-- Migration 21: ผลิต 3 ขั้น ชั่ง → ผสม → บรรจุ (เฟส 3 ชุด A · mockup 07 · Blueprint 4.8)
-- ทำอะไร:
--   production_batches       Batch ของใบสั่งผลิต B-2026-0004-1..N (ห้องผลิตจากข้อมูลหลัก)
--   batch_steps              3 ขั้นต่อ Batch: weighing ชั่ง · mixing ผสม · filling บรรจุ
--                            pending รอ → in_progress กำลังทำ → qc_pending รอ QC → passed ผ่าน / failed ไม่ผ่าน (หยุดงาน)
--   batch_weighings          ชั่ง: น้ำหนักจริงต่อสาร + Lot จาก WIP + รูปตาชั่ง → movement "ใช้ในการผลิต" (consume) ตัด WIP
--   batch_step_parameters    ค่าที่บันทึกเอง (เวลาผสม รอบ/นาที อุณหภูมิ ฯลฯ)
--   batch_tastings           บันทึกการชิม หลายคนต่อ Batch (ใคร เวลา ผล ผ่าน/ไม่ผ่าน หมายเหตุ)
--   batch_fill_rounds        บรรจุนับเป็นรอบ (ซองที่ได้ · ของเสียซอง · ของเสียผง)
--   batch_packaging_uses     ตัดบรรจุภัณฑ์จาก WIP (movement consume)
--   production_issues        รายงานปัญหาระหว่างผลิต → การ์ดผู้จัดการ
--   QC ระหว่างผลิต           ใช้ฟอร์ม QC ปรับได้ตัวเดียวกับรับเข้า (จุดตรวจใหม่ weighing/mixing/filling) + ช่องหน้างาน
--   ตั้งค่า weighing_tolerance_percent (ค่าเริ่มต้น 1%) — ชั่งเกินเกณฑ์ ± ต้องมีเหตุผล
-- กติกาสำคัญ:
--   - เริ่ม Batch แรกได้เมื่อฝ่ายผลิตกด "รับของ" จากใบเบิกของใบสั่งผลิตนั้นแล้วอย่างน้อย 1 รอบ
--   - ขั้นถัดไปเริ่มได้เมื่อขั้นก่อนหน้า QC ผ่าน (Blueprint 4.8 จุด QC ก่อนขั้นถัดไป) · QC ไม่ผ่าน = หยุดงาน ผู้จัดการเปิดให้ทำซ้ำ
--   - ปริมาณเป้าชั่ง = สูตร × 1 Batch (ไม่รวม Loss — Loss คือส่วนที่เบิกเผื่อ) · ตัวอย่าง: เป้า 122.4 kg ชั่ง 123.9 (+1.23%) > 1% → ต้องเหตุผล
--   - ฝ่ายผลิตเห็น Code + ปริมาณเท่านั้น (view ไม่มีชื่อสาร/% สูตร — Blueprint 11.2)
--   - เริ่มขั้นแรก → ใบสั่งผลิตเป็น "กำลังผลิต" · สถานะการ์ดในตารางงานรวมอัปเดตตามหน้างาน (ตามแผน → กำลังทำ → เสร็จ)
-- Rollback: supabase/rollbacks/202612021000_production_batches.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ตั้งค่า · ชนิด movement · รูปแนบ · จุดตรวจ QC
-- ---------------------------------------------------------------------
alter table public.inventory_settings
  add column weighing_tolerance_percent numeric(5, 2) not null default 1 check (weighing_tolerance_percent between 0 and 20);
comment on column public.inventory_settings.weighing_tolerance_percent is 'ชั่งต่างจากเป้าเกิน ± % นี้ต้องใส่เหตุผล (ค่าเริ่มต้น 1%)';

alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch', 'receive_non_po', 'non_po_rejected', 'consume'
));

alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue'
));

alter table public.qc_form_templates drop constraint qc_form_templates_checkpoint_check;
alter table public.qc_form_templates add constraint qc_form_templates_checkpoint_check
  check (checkpoint in ('receiving', 'fg_release', 'weighing', 'mixing', 'filling'));

-- ค่าเริ่มต้น (Blueprint 4.8): ชั่ง = น้ำหนักเทียบสูตร · ผสม = ความชื้น สี กลิ่น · บรรจุ = น้ำหนักซองสุ่ม ซีล ฉลาก
with template as (
  insert into public.qc_form_templates (checkpoint, name, version) values ('weighing', 'QC ชั่ง', 1) returning id
)
insert into public.qc_form_fields (template_id, label, field_type, is_required, sort_order)
select template.id, 'น้ำหนักตรงตามใบชั่ง', 'pass_fail', true, 1 from template;

with template as (
  insert into public.qc_form_templates (checkpoint, name, version) values ('mixing', 'QC ผสม', 1) returning id
)
insert into public.qc_form_fields (template_id, label, field_type, unit, options, is_required, sort_order)
select template.id, field.label, field.field_type, field.unit, field.options, field.is_required, field.sort_order
from template, (values
  ('ความชื้น', 'number', '%', null::text[], true, 1),
  ('สี', 'choice', null, array['ปกติ', 'คล้ำ', 'ซีด'], true, 2),
  ('กลิ่น', 'choice', null, array['ปกติ', 'ผิดปกติ'], true, 3),
  ('ความสม่ำเสมอ', 'choice', null, array['สม่ำเสมอ', 'จับก้อน'], false, 4)
) as field (label, field_type, unit, options, is_required, sort_order);

with template as (
  insert into public.qc_form_templates (checkpoint, name, version) values ('filling', 'QC บรรจุ', 1) returning id
)
insert into public.qc_form_fields (template_id, label, field_type, unit, options, is_required, sort_order)
select template.id, field.label, field.field_type, field.unit, field.options, field.is_required, field.sort_order
from template, (values
  ('จำนวนซองที่สุ่ม', 'number', 'ซอง', null::text[], true, 1),
  ('น้ำหนักซองสุ่มเฉลี่ย', 'number', 'g', null, true, 2),
  ('ซีล', 'choice', null, array['ปกติ', 'รั่ว/ไม่สนิท'], true, 3),
  ('ฉลาก/วันผลิต', 'choice', null, array['ถูกต้อง', 'ผิด'], true, 4)
) as field (label, field_type, unit, options, is_required, sort_order);

-- ---------------------------------------------------------------------
-- 2) Batch + ขั้นตอน
-- ---------------------------------------------------------------------
create table public.production_batches (
  id uuid primary key default gen_random_uuid(),
  batch_number text not null unique,
  production_order_id uuid not null references public.production_orders (id),
  batch_index smallint not null check (batch_index >= 1),
  production_room_id uuid references public.production_rooms (id),
  -- waiting รอเริ่ม · weighing ชั่ง · mixing ผสม · filling บรรจุ · awaiting_close รอปิด · closed ปิดแล้ว (ชุด B) · cancelled
  status text not null default 'waiting' check (status in (
    'waiting', 'weighing', 'mixing', 'filling', 'awaiting_close', 'closed', 'cancelled'
  )),
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (production_order_id, batch_index)
);
comment on table public.production_batches is 'Batch ของใบสั่งผลิต (B-2026-0004-1) — สถานะคำนวณจากขั้นตอน';

create table public.batch_steps (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.production_batches (id),
  step_type text not null check (step_type in ('weighing', 'mixing', 'filling')),
  step_order smallint not null check (step_order between 1 and 3),
  status text not null default 'pending' check (status in ('pending', 'in_progress', 'qc_pending', 'passed', 'failed')),
  responsible_id uuid references public.profiles (id),
  production_room_id uuid references public.production_rooms (id),
  machine text,
  started_at timestamptz,
  started_by uuid,
  finished_at timestamptz,
  finished_by uuid,
  qc_inspection_id uuid,
  failure_note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (batch_id, step_type)
);
comment on table public.batch_steps is 'ขั้นตอนผลิตต่อ Batch: ชั่ง ผสม บรรจุ (ผู้ทำ เวลา เครื่อง/ห้อง ผล QC)';

alter table public.qc_inspections alter column lot_id drop not null;
alter table public.qc_inspections add column batch_step_id uuid references public.batch_steps (id);
alter table public.qc_inspections add constraint qc_inspections_subject_check check (lot_id is not null or batch_step_id is not null);
alter table public.batch_steps add constraint batch_steps_qc_inspection_fk
  foreign key (qc_inspection_id) references public.qc_inspections (id);

create table public.batch_weighings (
  id uuid primary key default gen_random_uuid(),
  batch_step_id uuid not null references public.batch_steps (id),
  material_id uuid not null references public.materials (id),
  lot_id uuid not null references public.lots (id),
  weighed_quantity numeric(14, 4) not null check (weighed_quantity > 0),
  deviation_reason text,
  stock_movement_id uuid references public.stock_movements (id),
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.batch_weighings is 'ใบชั่ง: น้ำหนักจริงต่อสาร/Lot (ตัด WIP เป็น movement consume)';
create index batch_weighings_step_idx on public.batch_weighings (batch_step_id, material_id);

-- เหตุผลชั่งต่างจากเป้าเกินเกณฑ์ (ระบุตอนจบขั้นชั่ง)
create table public.batch_weighing_deviations (
  id uuid primary key default gen_random_uuid(),
  batch_step_id uuid not null references public.batch_steps (id),
  material_id uuid not null references public.materials (id),
  target_quantity numeric(14, 4) not null,
  weighed_quantity numeric(14, 4) not null,
  deviation_percent numeric(7, 2) not null,
  reason text not null check (btrim(reason) <> ''),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (batch_step_id, material_id)
);

create table public.batch_step_parameters (
  id uuid primary key default gen_random_uuid(),
  batch_step_id uuid not null references public.batch_steps (id),
  label text not null check (btrim(label) <> ''),
  value_text text,
  value_number numeric,
  unit text,
  sort_order smallint not null default 100,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index batch_step_parameters_step_idx on public.batch_step_parameters (batch_step_id);

create table public.batch_tastings (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.production_batches (id),
  result text not null check (result in ('normal', 'too_sweet', 'bland', 'odd_smell', 'other')),
  passed boolean not null,
  note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (result <> 'other' or nullif(btrim(note), '') is not null)
);
comment on table public.batch_tastings is 'บันทึกการชิม (ข้อกำหนด 24 พ.ย.): ใครชิม เวลา ผล หมายเหตุ — หลายคนต่อ Batch';
create index batch_tastings_batch_idx on public.batch_tastings (batch_id);

create table public.batch_fill_rounds (
  id uuid primary key default gen_random_uuid(),
  batch_step_id uuid not null references public.batch_steps (id),
  round_number smallint not null check (round_number >= 1),
  filled_units integer not null check (filled_units >= 0),           -- ซอง/หน่วยเล็กสุดที่บรรจุได้
  waste_units integer not null default 0 check (waste_units >= 0),  -- ซองเสีย
  waste_powder_quantity numeric(14, 4) not null default 0 check (waste_powder_quantity >= 0),  -- ผงเสีย (kg)
  note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (batch_step_id, round_number)
);
comment on table public.batch_fill_rounds is 'บรรจุนับเป็นรอบ — ตัวอย่าง รอบ 1 ได้ 6,000 ซอง เสีย 12 ซอง ผงเสีย 0.3 kg';

create table public.batch_packaging_uses (
  id uuid primary key default gen_random_uuid(),
  batch_step_id uuid not null references public.batch_steps (id),
  material_id uuid not null references public.materials (id),
  lot_id uuid not null references public.lots (id),
  quantity numeric(14, 4) not null check (quantity > 0),
  stock_movement_id uuid references public.stock_movements (id),
  note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index batch_packaging_uses_step_idx on public.batch_packaging_uses (batch_step_id);

create table public.production_issues (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  batch_id uuid references public.production_batches (id),
  issue_type text not null check (issue_type in ('machine_down', 'material_shortage', 'waste', 'quality', 'waiting', 'other')),
  description text not null check (btrim(description) <> ''),
  status text not null default 'open' check (status in ('open', 'resolved')),
  resolved_at timestamptz,
  resolved_by uuid,
  resolution_note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.production_issues is 'รายงานปัญหาระหว่างผลิต (เครื่องเสีย สารไม่พอ ของเสีย ฯลฯ) → การ์ดผู้จัดการ';
create index production_issues_status_idx on public.production_issues (status, created_at);

do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'production_batches', 'batch_steps', 'batch_weighings', 'batch_weighing_deviations', 'batch_step_parameters',
    'batch_tastings', 'batch_fill_rounds', 'batch_packaging_uses', 'production_issues'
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
-- 3) ตัวช่วยภายใน
-- ---------------------------------------------------------------------

-- ปริมาณเป้าต่อ Batch ของสารในขั้นชั่ง (รายการ per_batch ของ BOM · ไม่รวม Loss)
create function public.batch_weighing_target(target_batch_id uuid, target_material_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select sum(quantity.quantity_per_batch)
  from public.production_batches as batch
  join public.production_orders as production_order on production_order.id = batch.production_order_id
  join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
  join public.bom_items as item on item.id = quantity.bom_item_id and item.usage_basis = 'per_batch'
  where batch.id = target_batch_id and quantity.material_id = target_material_id
$$;
revoke all on function public.batch_weighing_target(uuid, uuid) from public, anon, authenticated;

-- สถานะ Batch จากขั้นตอน (ขั้นแรกที่ยังไม่ผ่านบอกว่าอยู่ขั้นไหน)
create function public.refresh_batch_status(target_batch_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_status text;
  next_status text;
  open_step public.batch_steps;
begin
  select status into current_status from public.production_batches where id = target_batch_id;
  if current_status in ('closed', 'cancelled') then
    return current_status;
  end if;
  select * into open_step from public.batch_steps
  where batch_id = target_batch_id and status <> 'passed' order by step_order limit 1;
  next_status := case
    when open_step.id is null then 'awaiting_close'
    when open_step.step_order = 1 and open_step.status = 'pending' then 'waiting'
    else open_step.step_type
  end;
  update public.production_batches set status = next_status where id = target_batch_id and status is distinct from next_status;
  return next_status;
end;
$$;
revoke all on function public.refresh_batch_status(uuid) from public, anon, authenticated;

-- การ์ดตารางงานรวมตามหน้างาน: ทุก Batch ผ่านขั้นนี้ → เสร็จ · เริ่มแล้วบางส่วน → กำลังทำ
-- ชั่ง = กิจกรรม "เบิก-ชั่ง" · ผสม = "ผสม" · บรรจุ = "บรรจุ"
create function public.sync_plan_activity_status(target_order_id uuid, target_step_type text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  activity_type_name text := case target_step_type when 'weighing' then 'dispense_weigh' else target_step_type end;
  total_steps integer;
  passed_steps integer;
  started_steps integer;
begin
  select count(*), count(*) filter (where step.status = 'passed'), count(*) filter (where step.status <> 'pending')
  into total_steps, passed_steps, started_steps
  from public.batch_steps as step
  join public.production_batches as batch on batch.id = step.batch_id and batch.status <> 'cancelled'
  where batch.production_order_id = target_order_id and step.step_type = target_step_type;
  update public.plan_activities
  set status = case when total_steps > 0 and passed_steps = total_steps then 'done' else 'in_progress' end
  where production_order_id = target_order_id and activity_type = activity_type_name
    and status <> 'cancelled' and started_steps > 0
    and status is distinct from case when total_steps > 0 and passed_steps = total_steps then 'done' else 'in_progress' end;
end;
$$;
revoke all on function public.sync_plan_activity_status(uuid, text) from public, anon, authenticated;

-- ขั้นที่ "กำลังทำ" เท่านั้นที่บันทึกค่าได้ (ใช้ภายใน)
create function public.require_step_in_progress(target_step_id uuid, expected_type text)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
begin
  select * into step from public.batch_steps where id = target_step_id for update;
  if step.id is null or step.step_type <> expected_type then
    raise exception 'ไม่พบขั้นตอนนี้' using errcode = 'no_data_found';
  end if;
  if step.status <> 'in_progress' then
    raise exception 'ขั้นนี้ไม่ได้อยู่ระหว่างทำ (เริ่มขั้นก่อน หรือส่ง QC แล้ว)' using errcode = 'check_violation';
  end if;
  return step;
end;
$$;
revoke all on function public.require_step_in_progress(uuid, text) from public, anon, authenticated;

-- ใช้สารจาก WIP ของใบสั่งผลิต → movement consume (ใช้ภายใน)
create function public.consume_from_wip(
  target_order_id uuid,
  target_lot_id uuid,
  target_material_id uuid,
  used_quantity numeric,
  movement_reason text,
  device text
)
returns public.stock_movements
language plpgsql
security definer
set search_path = ''
as $$
declare
  lot_row public.lots;
  wip_id uuid := public.ensure_wip_location(target_order_id);
begin
  select * into lot_row from public.lots where id = target_lot_id;
  if lot_row.id is null or lot_row.material_id is distinct from target_material_id then
    raise exception 'Lot นี้ไม่ใช่สารที่เลือก' using errcode = 'check_violation';
  end if;
  if public.lot_location_balance(target_lot_id, wip_id) < used_quantity then
    raise exception using errcode = 'check_violation',
      message = 'ยอดใน WIP ของใบสั่งผลิตไม่พอ (มี ' || trim(to_char(public.lot_location_balance(target_lot_id, wip_id), 'FM999999990.####'))
        || ') — ขอเบิกเสริม';
  end if;
  return public.record_stock_movement(target_lot_id, 'consume', wip_id, null, used_quantity, movement_reason, null,
    device, target_order_id);
end;
$$;
revoke all on function public.consume_from_wip(uuid, uuid, uuid, numeric, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) ฟังก์ชันที่หน้าเว็บเรียก
-- ---------------------------------------------------------------------

-- สร้าง Batch ที่ยังขาดให้ครบตามจำนวน Batch ของใบสั่งผลิต (ทำซ้ำได้) · ห้องเริ่มต้น = ห้องของการ์ด "ผสม" ในตารางงาน
-- ตัวอย่าง: MO-2026-0004 3 Batch → B-2026-0004-1, -2, -3 (แต่ละ Batch มี 3 ขั้น)
create function public.create_production_batches(target_order_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  production_order public.production_orders;
  default_room uuid;
  batch_row public.production_batches;
  next_index integer;
  created integer := 0;
begin
  if not public.has_position('executive', 'factory_manager', 'planner', 'production') then
    raise exception 'สร้าง Batch ได้เฉพาะผลิต วางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into production_order from public.production_orders where id = target_order_id for update;
  if production_order.id is null or production_order.status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตปิด/ยกเลิกแล้ว หรือไม่พบ' using errcode = 'check_violation';
  end if;
  select production_room_id into default_room from public.plan_activities
  where production_order_id = target_order_id and activity_type = 'mixing' and status <> 'cancelled' and production_room_id is not null
  order by planned_start limit 1;
  for next_index in 1 .. production_order.planned_batch_count loop
    if not exists (select 1 from public.production_batches where production_order_id = target_order_id and batch_index = next_index) then
      insert into public.production_batches (batch_number, production_order_id, batch_index, production_room_id, created_by)
      values ('B-' || regexp_replace(production_order.document_number, '^[A-Z]+-', '') || '-' || next_index,
              target_order_id, next_index, default_room, auth.uid())
      returning * into batch_row;
      insert into public.batch_steps (batch_id, step_type, step_order, production_room_id, created_by)
      values (batch_row.id, 'weighing', 1, default_room, auth.uid()),
             (batch_row.id, 'mixing', 2, default_room, auth.uid()),
             (batch_row.id, 'filling', 3, default_room, auth.uid());
      created := created + 1;
    end if;
  end loop;
  return created;
end;
$$;

-- ผู้รับผิดชอบต่อขั้น / ห้องผลิตของ Batch
create function public.assign_batch_step(target_step_id uuid, responsible uuid, room uuid default null)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_step public.batch_steps;
begin
  if not public.has_position('executive', 'factory_manager', 'planner', 'production') then
    raise exception 'มอบหมายงานได้เฉพาะผลิต วางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  update public.batch_steps
  set responsible_id = coalesce(responsible, responsible_id), production_room_id = coalesce(room, production_room_id)
  where id = target_step_id and status in ('pending', 'in_progress')
  returning * into saved_step;
  if saved_step.id is null then
    raise exception 'ขั้นนี้ทำเสร็จแล้ว มอบหมายใหม่ไม่ได้' using errcode = 'check_violation';
  end if;
  return saved_step;
end;
$$;

-- เริ่มขั้น · ขั้นแรก: ผลิตต้องรับของจากใบเบิกแล้ว · ขั้นถัดไป: ขั้นก่อนต้อง QC ผ่าน
create function public.start_batch_step(
  target_step_id uuid,
  machine text default null,
  room uuid default null,
  device text default null
)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  batch public.production_batches;
  production_order public.production_orders;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'เริ่มขั้นผลิตได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into step from public.batch_steps where id = target_step_id for update;
  select * into batch from public.production_batches where id = step.batch_id for update;
  if step.id is null or batch.status in ('closed', 'cancelled') then
    raise exception 'ไม่พบขั้นตอน หรือ Batch ปิดแล้ว' using errcode = 'no_data_found';
  end if;
  if step.status <> 'pending' then
    raise exception 'ขั้นนี้เริ่มไปแล้ว' using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.batch_steps where batch_id = step.batch_id and step_order < step.step_order and status <> 'passed') then
    raise exception 'ขั้นก่อนหน้ายังไม่ผ่าน QC — เริ่มขั้นนี้ไม่ได้' using errcode = 'check_violation';
  end if;
  if step.step_order = 1 and not exists (
    select 1 from public.material_requisition_deliveries as delivery
    join public.material_requisitions as requisition on requisition.id = delivery.requisition_id
    where requisition.production_order_id = batch.production_order_id and delivery.status = 'received'
  ) then
    raise exception 'ฝ่ายผลิตยังไม่ได้กด "รับของ" จากใบเบิกของใบสั่งผลิตนี้' using errcode = 'check_violation';
  end if;
  update public.batch_steps
  set status = 'in_progress', started_at = now(), started_by = auth.uid(),
      responsible_id = coalesce(responsible_id, auth.uid()),
      machine = coalesce(nullif(btrim(start_batch_step.machine), ''), batch_steps.machine),
      production_room_id = coalesce(room, batch_steps.production_room_id),
      device = left(nullif(btrim(start_batch_step.device), ''), 300)
  where id = target_step_id
  returning * into step;
  perform public.refresh_batch_status(step.batch_id);

  -- เริ่มผลิตครั้งแรก → ใบสั่งผลิต "กำลังผลิต" + ไทม์ไลน์
  select * into production_order from public.production_orders where id = batch.production_order_id for update;
  if production_order.status in ('draft', 'waiting_materials', 'ready_to_produce') then
    update public.production_orders set status = 'in_production' where id = production_order.id;
    insert into public.production_order_events (production_order_id, event_type, from_status, to_status, note, created_by)
    values (production_order.id, 'status_changed', production_order.status, 'in_production',
            'เริ่มผลิต ' || batch.batch_number || ' (ขั้นชั่ง)', auth.uid());
  end if;
  perform public.sync_plan_activity_status(batch.production_order_id, step.step_type);
  return step;
end;
$$;

-- ชั่ง 1 ครั้ง: สาร + Lot (จาก WIP) + น้ำหนักจริง + รูปตาชั่ง → ตัด WIP
-- ชั่งสะสมเกินเป้า + เกณฑ์ → ต้องมีเหตุผล (ชั่งขาดตรวจตอนจบขั้น)
create function public.record_batch_weighing(
  target_step_id uuid,
  target_material_id uuid,
  target_lot_id uuid,
  weighed_quantity numeric,
  deviation_reason text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.batch_weighings
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  order_id uuid;
  target numeric;
  tolerance numeric;
  weighed_before numeric;
  movement public.stock_movements;
  saved_row public.batch_weighings;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'บันทึกการชั่งได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  step := public.require_step_in_progress(target_step_id, 'weighing');
  select production_order_id into order_id from public.production_batches where id = step.batch_id;
  target := public.batch_weighing_target(step.batch_id, target_material_id);
  if target is null then
    raise exception 'สารนี้ไม่อยู่ในใบชั่งของ Batch นี้' using errcode = 'check_violation';
  end if;
  if weighed_quantity is null or weighed_quantity <= 0 then
    raise exception 'กรอกน้ำหนักชั่งจริง' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปตาชั่งอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  select weighing_tolerance_percent into tolerance from public.inventory_settings limit 1;
  select coalesce(sum(weighing.weighed_quantity), 0) into weighed_before
  from public.batch_weighings as weighing where weighing.batch_step_id = target_step_id and weighing.material_id = target_material_id;
  if weighed_before + weighed_quantity > target * (1 + coalesce(tolerance, 1) / 100)
     and nullif(btrim(deviation_reason), '') is null then
    raise exception using errcode = 'check_violation',
      message = 'ชั่งเกินเป้าเกิน ' || trim(to_char(coalesce(tolerance, 1), 'FM990.##')) || '% (เป้า '
        || trim(to_char(target, 'FM999999990.####')) || ') — ใส่เหตุผล';
  end if;
  movement := public.consume_from_wip(order_id, target_lot_id, target_material_id, weighed_quantity,
    'ใช้ในการผลิต (ชั่ง)', device);
  insert into public.batch_weighings (batch_step_id, material_id, lot_id, weighed_quantity, deviation_reason, stock_movement_id, device, created_by)
  values (target_step_id, target_material_id, target_lot_id, record_batch_weighing.weighed_quantity,
          nullif(btrim(deviation_reason), ''), movement.id, left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  perform public.attach_files('batch_weighing', saved_row.id, photo_paths, false, 'รูปตาชั่ง');
  return saved_row;
end;
$$;

-- ค่าที่บันทึกเองต่อขั้น (เวลา รอบ อุณหภูมิ ฯลฯ) — บันทึกทั้งชุดแทนชุดเดิม
-- parameters = [{ "label": "เวลาผสม", "value_number": 45, "unit": "นาที" }, { "label": "หมายเหตุเครื่อง", "value_text": "เสียงดัง" }]
create function public.save_batch_step_parameters(target_step_id uuid, parameters jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  step_status text;
  saved integer := 0;
  parameter jsonb;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'บันทึกค่าได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select status into step_status from public.batch_steps where id = target_step_id for update;
  if step_status is distinct from 'in_progress' then
    raise exception 'บันทึกค่าได้เฉพาะขั้นที่กำลังทำ' using errcode = 'check_violation';
  end if;
  delete from public.batch_step_parameters where batch_step_id = target_step_id;
  for parameter in select value from jsonb_array_elements(coalesce(parameters, '[]'::jsonb)) loop
    if nullif(btrim(parameter ->> 'label'), '') is not null then
      saved := saved + 1;
      insert into public.batch_step_parameters (batch_step_id, label, value_text, value_number, unit, sort_order, created_by)
      values (target_step_id, btrim(parameter ->> 'label'), nullif(btrim(parameter ->> 'value_text'), ''),
              (parameter ->> 'value_number')::numeric, nullif(btrim(parameter ->> 'unit'), ''), saved, auth.uid());
    end if;
  end loop;
  return saved;
end;
$$;

-- บันทึกการชิม (ผลิต QC R&D ผู้จัดการ ผู้บริหาร) — คนละครั้งต่อ Batch ได้หลายคน
create function public.record_batch_tasting(target_batch_id uuid, result text, passed boolean, note text default null)
returns public.batch_tastings
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.batch_tastings;
begin
  if not public.has_position('executive', 'factory_manager', 'production', 'qc', 'rd') then
    raise exception 'บันทึกการชิมได้เฉพาะผลิต QC R&D ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not exists (select 1 from public.batch_steps where batch_id = target_batch_id and step_type = 'mixing' and status <> 'pending') then
    raise exception 'ชิมได้เมื่อเริ่มขั้นผสมแล้ว' using errcode = 'check_violation';
  end if;
  insert into public.batch_tastings (batch_id, result, passed, note, created_by)
  values (target_batch_id, record_batch_tasting.result, record_batch_tasting.passed, nullif(btrim(note), ''), auth.uid())
  returning * into saved_row;
  return saved_row;
end;
$$;

-- บรรจุ 1 รอบ · ตัวอย่าง: รอบ 1 ได้ 6,000 ซอง เสีย 12 ซอง ผงเสีย 0.3 kg
create function public.record_fill_round(
  target_step_id uuid,
  filled_units integer,
  waste_units integer default 0,
  waste_powder_quantity numeric default 0,
  note text default null,
  device text default null
)
returns public.batch_fill_rounds
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  saved_row public.batch_fill_rounds;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'บันทึกการบรรจุได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  step := public.require_step_in_progress(target_step_id, 'filling');
  if coalesce(filled_units, 0) <= 0 and coalesce(waste_units, 0) <= 0 then
    raise exception 'กรอกจำนวนที่บรรจุได้' using errcode = 'check_violation';
  end if;
  insert into public.batch_fill_rounds (batch_step_id, round_number, filled_units, waste_units, waste_powder_quantity, note, device, created_by)
  values (target_step_id,
          coalesce((select max(round_number) from public.batch_fill_rounds where batch_step_id = target_step_id), 0) + 1,
          coalesce(record_fill_round.filled_units, 0), coalesce(record_fill_round.waste_units, 0),
          coalesce(record_fill_round.waste_powder_quantity, 0), nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  return saved_row;
end;
$$;

-- ตัดบรรจุภัณฑ์ (ซองฟอยล์ กล่อง ฉลาก ฯลฯ) จาก WIP ระหว่างบรรจุ
create function public.record_packaging_use(
  target_step_id uuid,
  target_material_id uuid,
  target_lot_id uuid,
  used_quantity numeric,
  note text default null,
  device text default null
)
returns public.batch_packaging_uses
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  order_id uuid;
  movement public.stock_movements;
  saved_row public.batch_packaging_uses;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'ตัดบรรจุภัณฑ์ได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  step := public.require_step_in_progress(target_step_id, 'filling');
  select production_order_id into order_id from public.production_batches where id = step.batch_id;
  if used_quantity is null or used_quantity <= 0 then
    raise exception 'กรอกจำนวนที่ใช้' using errcode = 'check_violation';
  end if;
  movement := public.consume_from_wip(order_id, target_lot_id, target_material_id, used_quantity, 'ใช้ในการผลิต (บรรจุ)', device);
  insert into public.batch_packaging_uses (batch_step_id, material_id, lot_id, quantity, stock_movement_id, note, created_by)
  values (target_step_id, target_material_id, target_lot_id, used_quantity, movement.id, nullif(btrim(note), ''), auth.uid())
  returning * into saved_row;
  return saved_row;
end;
$$;

-- จบขั้น → รอ QC · ชั่ง: ทุกสารต้องชั่งแล้ว และต่างจากเป้าเกินเกณฑ์ต้องมีเหตุผล (deviation_reasons = { material_id: เหตุผล })
-- บรรจุ: ต้องมีอย่างน้อย 1 รอบ
create function public.finish_batch_step(target_step_id uuid, deviation_reasons jsonb default '{}'::jsonb, device text default null)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  tolerance numeric;
  target_row record;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'จบขั้นได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into step from public.batch_steps where id = target_step_id for update;
  if step.id is null or step.status <> 'in_progress' then
    raise exception 'ขั้นนี้ไม่ได้อยู่ระหว่างทำ' using errcode = 'check_violation';
  end if;
  if step.step_type = 'weighing' then
    select weighing_tolerance_percent into tolerance from public.inventory_settings limit 1;
    for target_row in
      select quantity.material_id, material.code, sum(quantity.quantity_per_batch) as target_quantity,
             coalesce((select sum(weighing.weighed_quantity) from public.batch_weighings as weighing
                       where weighing.batch_step_id = target_step_id and weighing.material_id = quantity.material_id), 0) as weighed
      from public.production_batches as batch
      join public.production_orders as production_order on production_order.id = batch.production_order_id
      join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
      join public.bom_items as item on item.id = quantity.bom_item_id and item.usage_basis = 'per_batch'
      join public.materials as material on material.id = quantity.material_id
      where batch.id = step.batch_id
      group by quantity.material_id, material.code
    loop
      if target_row.weighed = 0 then
        raise exception using errcode = 'check_violation', message = 'ยังไม่ได้ชั่ง ' || target_row.code;
      end if;
      if abs(target_row.weighed - target_row.target_quantity) > target_row.target_quantity * coalesce(tolerance, 1) / 100 then
        if nullif(btrim(coalesce(deviation_reasons ->> target_row.material_id::text,
               (select string_agg(weighing.deviation_reason, ' · ') from public.batch_weighings as weighing
                where weighing.batch_step_id = target_step_id and weighing.material_id = target_row.material_id))), '') is null then
          raise exception using errcode = 'check_violation',
            message = target_row.code || ' ชั่งต่างจากเป้าเกิน ' || trim(to_char(coalesce(tolerance, 1), 'FM990.##')) || '% — ใส่เหตุผล';
        end if;
        insert into public.batch_weighing_deviations (batch_step_id, material_id, target_quantity, weighed_quantity, deviation_percent, reason, created_by)
        values (target_step_id, target_row.material_id, target_row.target_quantity, target_row.weighed,
                round((target_row.weighed - target_row.target_quantity) / target_row.target_quantity * 100, 2),
                coalesce(nullif(btrim(deviation_reasons ->> target_row.material_id::text), ''),
                  (select string_agg(weighing.deviation_reason, ' · ') from public.batch_weighings as weighing
                   where weighing.batch_step_id = target_step_id and weighing.material_id = target_row.material_id)),
                auth.uid())
        on conflict (batch_step_id, material_id) do nothing;
      end if;
    end loop;
  elsif step.step_type = 'filling' and not exists (select 1 from public.batch_fill_rounds where batch_step_id = target_step_id) then
    raise exception 'ยังไม่ได้บันทึกรอบบรรจุ' using errcode = 'check_violation';
  end if;
  update public.batch_steps
  set status = 'qc_pending', finished_at = now(), finished_by = auth.uid(), device = left(nullif(btrim(finish_batch_step.device), ''), 300)
  where id = target_step_id
  returning * into step;
  return step;
end;
$$;

-- QC ระหว่างผลิต (ฟอร์มปรับได้ตัวเดียวกับรับเข้า + ช่องหน้างาน) — ผ่าน = ไปขั้นถัดไป · ไม่ผ่าน = หยุดงาน (ต้องมีเหตุผล)
create function public.record_step_qc(
  target_step_id uuid,
  passed boolean,
  template_id uuid,
  field_values jsonb default '[]'::jsonb,
  extra_values jsonb default '[]'::jsonb,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  order_id uuid;
  inspection_id uuid;
  form_field public.qc_form_fields;
  given jsonb;
  extra jsonb;
  clean_note text := nullif(btrim(note), '');
begin
  if not public.has_position('executive', 'qc') then
    raise exception 'บันทึกผล QC ได้เฉพาะ QC หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into step from public.batch_steps where id = target_step_id for update;
  if step.id is null or step.status <> 'qc_pending' then
    raise exception 'ขั้นนี้ไม่ได้รอ QC' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.qc_form_templates as template
                 where template.id = record_step_qc.template_id and template.checkpoint = step.step_type) then
    raise exception 'แบบฟอร์ม QC ไม่ตรงกับขั้นนี้' using errcode = 'check_violation';
  end if;
  if not passed and clean_note is null then
    raise exception 'ไม่ผ่านต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  for form_field in select * from public.qc_form_fields where qc_form_fields.template_id = record_step_qc.template_id loop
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
      raise exception using errcode = 'check_violation', message = form_field.label || ' นอกเกณฑ์ — เลือก "ไม่ผ่าน" หรือแก้ค่า';
    end if;
    if passed and form_field.field_type = 'pass_fail' and given ->> 'value_text' = 'ไม่ผ่าน' then
      raise exception using errcode = 'check_violation', message = form_field.label || ' ไม่ผ่าน — เลือก "ไม่ผ่าน"';
    end if;
  end loop;

  insert into public.qc_inspections (batch_step_id, template_id, result, note, device, created_by)
  values (target_step_id, record_step_qc.template_id, case when passed then 'passed' else 'failed' end, clean_note,
          left(nullif(btrim(device), ''), 300), auth.uid())
  returning id into inspection_id;
  insert into public.qc_inspection_values (inspection_id, field_id, label, value_text, value_number, created_by)
  select inspection_id, form_field_row.id, form_field_row.label, nullif(btrim(value ->> 'value_text'), ''),
         (value ->> 'value_number')::numeric, auth.uid()
  from jsonb_array_elements(coalesce(field_values, '[]'::jsonb)) as value
  join public.qc_form_fields as form_field_row on form_field_row.id = (value ->> 'field_id')::uuid
  where form_field_row.template_id = record_step_qc.template_id;
  for extra in select value from jsonb_array_elements(coalesce(extra_values, '[]'::jsonb)) loop
    if nullif(btrim(extra ->> 'label'), '') is not null then
      insert into public.qc_inspection_values (inspection_id, label, value_text, value_number, created_by)
      values (inspection_id, btrim(extra ->> 'label'), nullif(btrim(extra ->> 'value_text'), ''), (extra ->> 'value_number')::numeric, auth.uid());
    end if;
  end loop;
  perform public.attach_files('qc_inspection', inspection_id, photo_paths, false, 'รูป QC ระหว่างผลิต');

  update public.batch_steps
  set status = case when passed then 'passed' else 'failed' end, qc_inspection_id = inspection_id,
      failure_note = case when passed then null else clean_note end
  where id = target_step_id
  returning * into step;
  perform public.refresh_batch_status(step.batch_id);
  select production_order_id into order_id from public.production_batches where id = step.batch_id;
  perform public.sync_plan_activity_status(order_id, step.step_type);
  return step;
end;
$$;

-- QC ไม่ผ่าน → ผู้จัดการแก้ไขแล้วเปิดให้ทำขั้นนั้นใหม่ (บันทึกเหตุผล)
create function public.reopen_batch_step(target_step_id uuid, note text)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'เปิดขั้นให้ทำใหม่ได้เฉพาะผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(note), '') is null then
    raise exception 'ใส่วิธีแก้ไข/เหตุผลที่ให้ทำใหม่' using errcode = 'check_violation';
  end if;
  update public.batch_steps
  set status = 'in_progress', finished_at = null, finished_by = null,
      failure_note = coalesce(failure_note, '') || ' → ทำใหม่: ' || btrim(note)
  where id = target_step_id and status = 'failed'
  returning * into step;
  if step.id is null then
    raise exception 'เปิดทำใหม่ได้เฉพาะขั้นที่ QC ไม่ผ่าน' using errcode = 'check_violation';
  end if;
  perform public.refresh_batch_status(step.batch_id);
  return step;
end;
$$;

create function public.report_production_issue(
  target_order_id uuid,
  issue_type text,
  description text,
  target_batch_id uuid default null,
  photo_paths text[] default null,
  device text default null
)
returns public.production_issues
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.production_issues;
begin
  if not public.has_position('executive', 'factory_manager', 'production', 'qc', 'planner', 'warehouse') then
    raise exception 'ตำแหน่งนี้รายงานปัญหาการผลิตไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  insert into public.production_issues (production_order_id, batch_id, issue_type, description, device, created_by)
  values (target_order_id, target_batch_id, report_production_issue.issue_type, btrim(report_production_issue.description),
          left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  perform public.attach_files('production_issue', saved_row.id, photo_paths, false, 'รูปปัญหาระหว่างผลิต');
  return saved_row;
end;
$$;

create function public.resolve_production_issue(target_issue_id uuid, note text)
returns public.production_issues
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.production_issues;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'ปิดเรื่องปัญหาได้เฉพาะผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(note), '') is null then
    raise exception 'บันทึกวิธีแก้ไข' using errcode = 'check_violation';
  end if;
  update public.production_issues
  set status = 'resolved', resolved_at = now(), resolved_by = auth.uid(), resolution_note = btrim(note)
  where id = target_issue_id and status = 'open'
  returning * into saved_row;
  if saved_row.id is null then
    raise exception 'ปัญหานี้ปิดไปแล้วหรือไม่พบ' using errcode = 'check_violation';
  end if;
  return saved_row;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.create_production_batches(uuid)',
    'public.assign_batch_step(uuid, uuid, uuid)',
    'public.start_batch_step(uuid, text, uuid, text)',
    'public.record_batch_weighing(uuid, uuid, uuid, numeric, text, text[], text)',
    'public.save_batch_step_parameters(uuid, jsonb)',
    'public.record_batch_tasting(uuid, text, boolean, text)',
    'public.record_fill_round(uuid, integer, integer, numeric, text, text)',
    'public.record_packaging_use(uuid, uuid, uuid, numeric, text, text)',
    'public.finish_batch_step(uuid, jsonb, text)',
    'public.record_step_qc(uuid, boolean, uuid, jsonb, jsonb, text, text[], text)',
    'public.reopen_batch_step(uuid, text)',
    'public.report_production_issue(uuid, text, text, uuid, text[], text)',
    'public.resolve_production_issue(uuid, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) Views (Code + ปริมาณเท่านั้น — ไม่มีชื่อสาร/% สูตร)
-- ---------------------------------------------------------------------
create view public.v_production_batches
with (security_invoker = true)
as
select
  batch.*,
  production_order.document_number as production_order_number,
  production_order.planned_batch_count,
  production_order.status as production_order_status,
  sku.id as sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  customer.name as customer_name,
  room.code as room_code,
  (select step.status from public.batch_steps as step where step.batch_id = batch.id and step.step_type = 'weighing') as weighing_status,
  (select step.status from public.batch_steps as step where step.batch_id = batch.id and step.step_type = 'mixing') as mixing_status,
  (select step.status from public.batch_steps as step where step.batch_id = batch.id and step.step_type = 'filling') as filling_status,
  coalesce((select sum(fill.filled_units) from public.batch_fill_rounds as fill
            join public.batch_steps as step on step.id = fill.batch_step_id where step.batch_id = batch.id), 0) as filled_units,
  exists (
    select 1 from public.material_requisition_deliveries as delivery
    join public.material_requisitions as requisition on requisition.id = delivery.requisition_id
    where requisition.production_order_id = batch.production_order_id and delivery.status = 'received'
  ) as materials_received,
  (select count(*) from public.production_issues as issue where issue.batch_id = batch.id and issue.status = 'open') as open_issue_count
from public.production_batches as batch
join public.production_orders as production_order on production_order.id = batch.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.customers as customer on customer.id = production_order.customer_id
left join public.production_rooms as room on room.id = batch.production_room_id;
comment on view public.v_production_batches is 'Batch + ใบสั่งผลิต SKU ห้อง สถานะแต่ละขั้น จำนวนที่บรรจุได้ รับของจากใบเบิกแล้วหรือยัง';

create view public.v_batch_steps
with (security_invoker = true)
as
select
  step.*,
  batch.batch_number,
  batch.production_order_id,
  room.code as room_code,
  coalesce(nullif(responsible.nickname, ''), responsible.full_name) as responsible_name,
  coalesce(nullif(starter.nickname, ''), starter.full_name) as started_by_name,
  coalesce(nullif(finisher.nickname, ''), finisher.full_name) as finished_by_name
from public.batch_steps as step
join public.production_batches as batch on batch.id = step.batch_id
left join public.production_rooms as room on room.id = step.production_room_id
left join public.profiles as responsible on responsible.id = step.responsible_id
left join public.profiles as starter on starter.id = step.started_by
left join public.profiles as finisher on finisher.id = step.finished_by;

-- ใบชั่ง: เป้าต่อ Batch (สูตร ไม่รวม Loss) vs ชั่งแล้ว · Code เท่านั้น
create view public.v_batch_weighing_targets
with (security_invoker = true)
as
select
  step.id as batch_step_id,
  step.batch_id,
  quantity.material_id,
  material.code as material_code,
  material.stock_unit,
  sum(quantity.quantity_per_batch) as target_quantity,
  coalesce((select sum(weighing.weighed_quantity) from public.batch_weighings as weighing
            where weighing.batch_step_id = step.id and weighing.material_id = quantity.material_id), 0) as weighed_quantity
from public.batch_steps as step
join public.production_batches as batch on batch.id = step.batch_id
join public.production_orders as production_order on production_order.id = batch.production_order_id
join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
join public.bom_items as item on item.id = quantity.bom_item_id and item.usage_basis = 'per_batch'
join public.materials as material on material.id = quantity.material_id
where step.step_type = 'weighing'
group by step.id, step.batch_id, quantity.material_id, material.code, material.stock_unit;
comment on view public.v_batch_weighing_targets is 'ใบชั่งต่อ Batch: Code · เป้า (สูตร × 1 Batch) · ชั่งแล้ว — ไม่มีชื่อสาร/% สูตร';

-- บรรจุภัณฑ์ต่อหน่วยที่บรรจุ (เช่น ซองฟอยล์ 1 ใบ/ซอง) vs ใช้แล้ว
create view public.v_batch_packaging_targets
with (security_invoker = true)
as
select
  step.id as batch_step_id,
  step.batch_id,
  quantity.material_id,
  material.code as material_code,
  material.stock_unit,
  sum(quantity.quantity_per_batch) / nullif(bom.output_base_units_per_batch, 0) as quantity_per_unit,
  coalesce((select sum(use_row.quantity) from public.batch_packaging_uses as use_row
            where use_row.batch_step_id = step.id and use_row.material_id = quantity.material_id), 0) as used_quantity
from public.batch_steps as step
join public.production_batches as batch on batch.id = step.batch_id
join public.production_orders as production_order on production_order.id = batch.production_order_id
join public.boms as bom on bom.id = production_order.bom_id
join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
join public.bom_items as item on item.id = quantity.bom_item_id and item.usage_basis = 'per_packaging_level'
join public.materials as material on material.id = quantity.material_id
where step.step_type = 'filling'
group by step.id, step.batch_id, quantity.material_id, material.code, material.stock_unit, bom.output_base_units_per_batch;

create view public.v_batch_weighings
with (security_invoker = true)
as
select
  weighing.*,
  lot.lot_number,
  material.code as material_code,
  material.stock_unit,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as created_by_name
from public.batch_weighings as weighing
join public.lots as lot on lot.id = weighing.lot_id
join public.materials as material on material.id = weighing.material_id
left join public.profiles as actor on actor.id = weighing.created_by;

create view public.v_batch_tastings
with (security_invoker = true)
as
select
  tasting.*,
  coalesce(nullif(taster.nickname, ''), taster.full_name) as taster_name,
  taster.position_code as taster_position_code
from public.batch_tastings as tasting
left join public.profiles as taster on taster.id = tasting.created_by;

create view public.v_production_issues
with (security_invoker = true)
as
select
  issue.*,
  production_order.document_number as production_order_number,
  batch.batch_number,
  coalesce(nullif(reporter.nickname, ''), reporter.full_name) as reported_by_name,
  coalesce(nullif(resolver.nickname, ''), resolver.full_name) as resolved_by_name
from public.production_issues as issue
join public.production_orders as production_order on production_order.id = issue.production_order_id
left join public.production_batches as batch on batch.id = issue.batch_id
left join public.profiles as reporter on reporter.id = issue.created_by
left join public.profiles as resolver on resolver.id = issue.resolved_by;

revoke all on public.v_production_batches, public.v_batch_steps, public.v_batch_weighing_targets,
  public.v_batch_packaging_targets, public.v_batch_weighings, public.v_batch_tastings, public.v_production_issues
  from anon, public;
grant select on public.v_production_batches, public.v_batch_steps, public.v_batch_weighing_targets,
  public.v_batch_packaging_targets, public.v_batch_weighings, public.v_batch_tastings, public.v_production_issues
  to authenticated;

-- #####################################################################
-- บันทึกว่ารัน migration ไหนไปแล้ว (รูปแบบเดียวกับ Supabase CLI)
-- #####################################################################

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);
insert into supabase_migrations.schema_migrations (version, name) values
  ('202612021000', 'production_batches')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612021000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
