-- =====================================================================
-- MIGRATIONS-18 — ชุดที่ 18: เฟส 4 · รายงาน (ผลิต/ตรงเวลา/สต็อก/ใช้สารจริง/QC) · audit log ถาวร + อุปกรณ์ · สถานะ Google Drive
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ติดตั้ง Edge Function drive-sync ตาม docs/DEPLOY-GOOGLE-DRIVE.md
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612121000_reports_audit_drive.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000')) <> 30 then
    raise exception 'ต้องรัน MIGRATIONS-17-search-tags-trace.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612121000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612121000_reports_audit_drive.sql
-- #####################################################################

-- =====================================================================
-- Migration 31 (ชุด 18): รายงาน · audit log · Google Drive — เฟส 4 PR #24
--   1) audit_log: บันทึกอุปกรณ์ (User-Agent) + IP ทุกการเปลี่ยนแปลง · ครอบคลุมทุกตาราง · แก้/ลบ/ล้างไม่ได้ (เก็บถาวร)
--      v_audit_log สำหรับหน้า audit (ผู้บริหารเท่านั้น — RLS เดิมของ audit_log)
--   2) รายงาน (security invoker = เห็นตามสิทธิ์ผู้ดู):
--      report_production_batches · report_waste · report_deliveries (ตรงเวลา) · v_stock_movement_report
--      · report_material_usage (ใช้สารจริง vs สูตร) · report_qc_failures (QC ไม่ผ่านตามสาเหตุ)
--   3) Google Drive: สถานะอัปโหลดไฟล์ปิดเดือน (โฟลเดอร์/ไฟล์/เวลา/ข้อผิดพลาด) — Edge Function drive-sync เขียน
-- ถอยกลับ: supabase/rollbacks/202612121000_reports_audit_drive.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) audit log
-- ---------------------------------------------------------------------
alter table public.audit_log add column device text;
alter table public.audit_log add column ip_address text;
alter table public.audit_log add column record_key text;   -- คีย์ที่ไม่ใช่ uuid เช่น event_type, line_group_ref
comment on column public.audit_log.device is 'อุปกรณ์/เบราว์เซอร์ (User-Agent จาก request) — ว่าง = ระบบ/ฐานข้อมูลทำเอง';
create index audit_log_changed_at_idx on public.audit_log (changed_at desc);
create index audit_log_changed_by_idx on public.audit_log (changed_by, changed_at desc);

-- header ของ request ปัจจุบัน (PostgREST ใส่ไว้ใน request.headers) · ไม่มี = null
create function public.request_header(header_name text)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  headers text := current_setting('request.headers', true);
begin
  if headers is null or headers = '' then
    return null;
  end if;
  return left(headers::jsonb ->> lower(header_name), 300);
exception when others then
  return null;
end;
$$;

-- เขียนประวัติ: ค่าก่อน/หลัง · ผู้ทำ · เวลา · อุปกรณ์ · IP
--   ตัวอย่าง: แก้ราคาใน PO ผ่านมือถือ → device 'Mozilla/5.0 (Linux; Android 14 …)' ip '203.0.113.7'
create or replace function public.write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  record_row jsonb := to_jsonb(coalesce(new, old));
  raw_id text := record_row ->> 'id';
begin
  insert into public.audit_log (table_name, record_id, record_key, action, old_data, new_data, changed_by, device, ip_address)
  values (
    tg_table_name,
    case when raw_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raw_id::uuid end,
    case when raw_id is null or raw_id !~* '^[0-9a-f]{8}-' then
      coalesce(raw_id, record_row ->> 'event_type', record_row ->> 'line_group_ref', record_row ->> 'code') end,
    lower(tg_op),
    case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
    case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end,
    auth.uid(),
    public.request_header('user-agent'),
    split_part(coalesce(public.request_header('x-forwarded-for'), public.request_header('x-real-ip'), ''), ',', 1)
  );
  return coalesce(new, old);
end;
$$;

-- เก็บถาวร: แก้/ลบ/ล้าง audit_log ไม่ได้ (ทุกคน รวม service role)
create function public.protect_audit_log()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'ประวัติการแก้ไข (audit log) เก็บถาวร แก้/ลบไม่ได้' using errcode = 'insufficient_privilege';
end;
$$;
create trigger audit_log_protect_rows before update or delete on public.audit_log
  for each row execute function public.protect_audit_log();
create trigger audit_log_protect_truncate before truncate on public.audit_log
  for each statement execute function public.protect_audit_log();
revoke update, delete, truncate on public.audit_log from public, anon, authenticated;

-- ทุกตารางใน public ที่ยังไม่มี trigger audit → เพิ่ม ("ทุกตาราง") · จดไว้ให้ rollback ถอดเฉพาะที่เพิ่ม
create table public.audit_trigger_additions (
  table_name text primary key,
  created_at timestamptz not null default now()
);
comment on table public.audit_trigger_additions is 'ตารางที่ migration ชุด 18 เพิ่ม trigger audit ให้ (ใช้ตอน rollback)';
alter table public.audit_trigger_additions enable row level security;
revoke all on public.audit_trigger_additions from anon, authenticated;
do $$
declare
  table_record record;
begin
  for table_record in
    select table_row.table_name
    from information_schema.tables as table_row
    where table_row.table_schema = 'public' and table_row.table_type = 'BASE TABLE'
      and table_row.table_name not in ('audit_log', 'audit_trigger_additions')
      and not exists (
        select 1 from pg_trigger as trigger_row
        join pg_class as class_row on class_row.oid = trigger_row.tgrelid
        join pg_namespace as namespace_row on namespace_row.oid = class_row.relnamespace
        join pg_proc as proc_row on proc_row.oid = trigger_row.tgfoid
        where namespace_row.nspname = 'public' and class_row.relname = table_row.table_name
          and proc_row.proname = 'write_audit_log' and not trigger_row.tgisinternal)
  loop
    execute format(
      'create trigger %I after insert or update or delete on public.%I for each row execute function public.write_audit_log()',
      table_record.table_name || '_write_audit_log', table_record.table_name);
    insert into public.audit_trigger_additions (table_name) values (table_record.table_name);
  end loop;
end;
$$;

-- หน้า audit (ผู้บริหารเท่านั้น — ตาม RLS ของ audit_log) · ชื่อ/ตำแหน่งผู้ทำ · ข้อความค้นหา
create view public.v_audit_log
with (security_invoker = true)
as
select
  log.id, log.table_name, log.record_id, log.record_key, log.action, log.old_data, log.new_data,
  log.changed_by, log.changed_at, log.device, log.ip_address,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as changed_by_name,
  actor.position_code as changed_by_position,
  coalesce(log.new_data, log.old_data) ->> 'document_number' as document_number,
  concat_ws(' ', log.record_id::text, log.record_key, coalesce(log.new_data, log.old_data)::text) as search_text
from public.audit_log as log
left join public.profiles as actor on actor.id = log.changed_by;

-- รายชื่อตารางที่มีประวัติ (ตัวกรอง)
create view public.v_audit_tables
with (security_invoker = true)
as
select table_name, count(*) as change_count, max(changed_at) as last_changed_at
from public.audit_log
group by table_name;

-- ---------------------------------------------------------------------
-- 2) รายงาน
-- ---------------------------------------------------------------------
-- Batch ที่ปิดในช่วง (ผลิตต่อเดือน) · ตัวอย่าง: เป้า 15,000 ผลิตได้ 14,775 → Yield 98.5%
create function public.report_production_batches(period_start date, period_end date)
returns table (
  batch_id uuid, batch_number text, production_order_number text, sku_code text, sku_name text,
  closed_at timestamptz, target_units numeric, produced_units numeric, yield_percent numeric,
  waste_status text, waste_line_count bigint
)
language sql
stable
set search_path = ''
as $$
  select batch.id, batch.batch_number, production_order.document_number, sku.code, sku.name,
         closure.closed_at, closure.target_units, closure.produced_units, closure.yield_percent,
         closure.waste_status,
         (select count(*) from public.batch_waste_items as waste where waste.batch_closure_id = closure.id)
  from public.batch_closures as closure
  join public.production_batches as batch on batch.id = closure.batch_id
  join public.production_orders as production_order on production_order.id = batch.production_order_id
  left join public.skus as sku on sku.id = production_order.sku_id
  where closure.closed_at is not null
    and (closure.closed_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  order by closure.closed_at
$$;

-- ของเสียจากการปิด Batch ในช่วง ตามชนิด/สาเหตุ/รหัส (ไม่มีชื่อสาร ไม่มีมูลค่า)
create function public.report_waste(period_start date, period_end date)
returns table (waste_type text, cause text, item_code text, unit text, total_quantity numeric, line_count bigint)
language sql
stable
set search_path = ''
as $$
  select waste.waste_type, coalesce(nullif(btrim(waste.cause), ''), 'ไม่ระบุ'), coalesce(material.code, '-'), waste.unit,
         sum(waste.quantity), count(*)
  from public.batch_waste_items as waste
  join public.batch_closures as closure on closure.id = waste.batch_closure_id
  left join public.materials as material on material.id = waste.material_id
  where closure.closed_at is not null
    and (closure.closed_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  group by 1, 2, 3, 4
  order by 5 desc
$$;

-- ใบส่งของที่ส่งถึงในช่วง + วันนัดส่ง (วันที่ลูกค้าขอใน PO ลูกค้า ถ้าไม่มี = วันที่วางแผนส่ง)
--   ตรงเวลา = ส่งถึง ≤ วันนัด · ตัวอย่าง: นัด 10 ธ.ค. ส่งถึง 12 ธ.ค. → ช้า 2 วัน
create function public.report_deliveries(period_start date, period_end date)
returns table (
  delivery_note_id uuid, document_number text, customer_id uuid, customer_name text, customer_po_number text,
  promised_date date, delivered_date date, late_days integer
)
language sql
stable
set search_path = ''
as $$
  select note.id, note.document_number, customer.id, customer.name, customer_po.document_number,
         coalesce(customer_po.requested_delivery_date, note.planned_ship_date),
         (note.delivered_at at time zone 'Asia/Bangkok')::date,
         greatest((note.delivered_at at time zone 'Asia/Bangkok')::date
                  - coalesce(customer_po.requested_delivery_date, note.planned_ship_date), 0)
  from public.delivery_notes as note
  join public.customers as customer on customer.id = note.customer_id
  left join public.customer_purchase_orders as customer_po on customer_po.id = note.customer_po_id
  where note.status = 'delivered' and note.delivered_at is not null
    and (note.delivered_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  order by note.delivered_at
$$;

-- สต็อกเคลื่อนไหว + รหัส/ชื่อ (ชื่อสารตามสิทธิ์) + หน่วย
create view public.v_stock_movement_report
with (security_invoker = true)
as
select
  movement.id, movement.created_at, movement.movement_type, movement.quantity, movement.reason,
  movement.lot_id, lot.lot_number, lot.lot_kind,
  coalesce(material.code, sku.code) as item_code,
  coalesce(secret.name, sku.name) as item_name,
  coalesce(material.stock_unit, 'ซอง') as unit,
  from_location.code as from_location_code, to_location.code as to_location_code,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as created_by_name
from public.stock_movements as movement
join public.lots as lot on lot.id = movement.lot_id
left join public.materials as material on material.id = lot.material_id
left join public.material_secrets as secret on secret.material_id = lot.material_id
left join public.skus as sku on sku.id = lot.sku_id
left join public.storage_locations as from_location on from_location.id = movement.from_location_id
left join public.storage_locations as to_location on to_location.id = movement.to_location_id
left join public.profiles as actor on actor.id = movement.created_by;

-- ใช้สารจริง vs สูตร ต่อ Batch ที่ปิดในช่วง (เป้า = สูตร × 1 Batch จากใบชั่ง) · ชื่อสารตามสิทธิ์
--   ตัวอย่าง: M-0001 เป้า 122.4 kg ชั่งจริง 122.9 kg → +0.5 (+0.41%)
create function public.report_material_usage(period_start date, period_end date)
returns table (
  batch_number text, closed_at timestamptz, material_code text, material_name text, unit text,
  target_quantity numeric, actual_quantity numeric, difference numeric, difference_percent numeric
)
language sql
stable
set search_path = ''
as $$
  select batch.batch_number, closure.closed_at, target.material_code, secret.name, target.stock_unit,
         sum(target.target_quantity), sum(target.weighed_quantity),
         sum(target.weighed_quantity) - sum(target.target_quantity),
         round((sum(target.weighed_quantity) - sum(target.target_quantity)) / nullif(sum(target.target_quantity), 0) * 100, 2)
  from public.v_batch_weighing_targets as target
  join public.production_batches as batch on batch.id = target.batch_id
  join public.batch_closures as closure on closure.batch_id = batch.id
  left join public.material_secrets as secret on secret.material_id = target.material_id
  where closure.closed_at is not null
    and (closure.closed_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  group by batch.batch_number, closure.closed_at, target.material_code, secret.name, target.stock_unit
  order by closure.closed_at, target.material_code
$$;

-- QC ไม่ผ่านในช่วง + หัวข้อที่ไม่ผ่าน (ผ่าน/ไม่ผ่าน = "ไม่ผ่าน" · ตัวเลขนอกช่วงต่ำสุด-สูงสุด) = สาเหตุ
create function public.report_qc_failures(period_start date, period_end date)
returns table (
  inspection_id uuid, inspected_at timestamptz, checkpoint text, reference text, item_code text,
  failed_items text[], note text, inspector_name text
)
language sql
stable
set search_path = ''
as $$
  select inspection.id, inspection.created_at, template.checkpoint,
         coalesce(lot.lot_number, batch.batch_number),
         coalesce(material.code, sku.code),
         coalesce((
           select array_agg(value_row.label order by value_row.label)
           from public.qc_inspection_values as value_row
           left join public.qc_form_fields as field on field.id = value_row.field_id
           where value_row.inspection_id = inspection.id
             and (value_row.value_text = 'ไม่ผ่าน'
                  or (field.field_type = 'number' and value_row.value_number is not null
                      and (value_row.value_number < field.min_value or value_row.value_number > field.max_value)))
         ), '{}'),
         inspection.note,
         coalesce(nullif(inspector.nickname, ''), inspector.full_name)
  from public.qc_inspections as inspection
  left join public.qc_form_templates as template on template.id = inspection.template_id
  left join public.lots as lot on lot.id = inspection.lot_id
  left join public.materials as material on material.id = lot.material_id
  left join public.skus as sku on sku.id = lot.sku_id
  left join public.batch_steps as step on step.id = inspection.batch_step_id
  left join public.production_batches as batch on batch.id = step.batch_id
  left join public.profiles as inspector on inspector.id = inspection.created_by
  where inspection.result = 'failed'
    and (inspection.created_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  order by inspection.created_at
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.report_production_batches(date, date)',
    'public.report_waste(date, date)',
    'public.report_deliveries(date, date)',
    'public.report_material_usage(date, date)',
    'public.report_qc_failures(date, date)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;
revoke all on function public.request_header(text) from public, anon;
revoke all on function public.protect_audit_log() from public, anon, authenticated;
revoke all on public.v_audit_log, public.v_audit_tables, public.v_stock_movement_report from anon, public;
grant select on public.v_audit_log, public.v_audit_tables, public.v_stock_movement_report to authenticated;

-- ---------------------------------------------------------------------
-- 3) Google Drive (Edge Function drive-sync ใช้ service role เขียน)
-- ---------------------------------------------------------------------
alter table public.accounting_periods add column drive_folder_id text;
alter table public.accounting_periods add column drive_folder_url text;
alter table public.accounting_periods add column drive_synced_at timestamptz;
alter table public.accounting_periods add column drive_error text;
alter table public.accounting_period_files add column drive_file_id text;
alter table public.accounting_period_files add column drive_file_url text;
comment on column public.accounting_periods.drive_folder_url is 'โฟลเดอร์ใน Google Drive ที่แชร์กับสำนักงานบัญชี (ว่าง = ยังไม่อัปโหลด)';

-- view เดิมใช้ period.* → สร้างใหม่ให้มีคอลัมน์ Drive
drop view public.v_accounting_periods;
create view public.v_accounting_periods
with (security_invoker = true)
as
select
  period.*,
  coalesce(nullif(closer.nickname, ''), closer.full_name) as closed_by_name,
  coalesce(nullif(opener.nickname, ''), opener.full_name) as reopened_by_name
from public.accounting_periods as period
left join public.profiles as closer on closer.id = period.closed_by
left join public.profiles as opener on opener.id = period.reopened_by;
revoke all on public.v_accounting_periods from anon, public;
grant select on public.v_accounting_periods to authenticated;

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
  ('202612121000', 'reports_audit_drive')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612121000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
