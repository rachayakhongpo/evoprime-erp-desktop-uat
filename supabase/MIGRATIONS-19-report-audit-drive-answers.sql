-- =====================================================================
-- MIGRATIONS-19 — ชุดที่ 19: คำตอบ PR #24 · Google Drive แบบ Gmail · ส่งตรงเวลาตามวันออกรถ · เกณฑ์ใช้สารตั้งค่าได้ · audit เก็บ 5 ปี + ไฟล์เก็บถาวร
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ตั้งค่า Google Drive ตาม docs/DEPLOY-GOOGLE-DRIVE.md (แบบ Gmail) และ Edge Function audit-archive
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612131000_report_audit_drive_answers.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000')) <> 31 then
    raise exception 'ต้องรัน MIGRATIONS-18-reports-audit-drive.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612131000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612131000_report_audit_drive_answers.sql
-- #####################################################################

-- =====================================================================
-- Migration 32 (ชุด 19): คำตอบ PR #24 — เฟส 4
--   1) Google Drive แบบ Gmail ธรรมดา (ไม่มี Workspace): โฟลเดอร์หลักที่ระบบสร้างเอง → จำไว้ใน accounting_settings
--   3) ส่งตรงเวลาวัดจาก "วันออกรถ" (เดิม: วันส่งถึง)
--   4) เกณฑ์เตือนใช้สารจริง vs สูตร ตั้งค่าได้ (inventory_settings.usage_variance_alert_percent เริ่มต้น 2%)
--   5) audit log เก็บ 5 ปี (ตั้งค่าได้ 3-10 ปี) → เก่ากว่านั้นส่งออกเป็นไฟล์เก็บถาวร (Storage audit-archives) แล้วจึงลบ
--      ลบได้ทางเดียว: purge_audit_month() (service role) ต้องมีไฟล์เก็บถาวรที่จำนวนแถวตรงกันก่อน
-- ถอยกลับ: supabase/rollbacks/202612131000_report_audit_drive_answers.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Google Drive: โฟลเดอร์หลักที่ระบบสร้าง (สิทธิ์ drive.file เห็นเฉพาะไฟล์ที่ระบบสร้าง)
-- ---------------------------------------------------------------------
alter table public.accounting_settings add column drive_root_folder_id text;
alter table public.accounting_settings add column drive_root_folder_url text;
comment on column public.accounting_settings.drive_root_folder_url is 'โฟลเดอร์หลักใน Google Drive ที่ระบบสร้าง (แชร์โฟลเดอร์นี้ให้สำนักงานบัญชีครั้งเดียว)';

-- ---------------------------------------------------------------------
-- 4) เกณฑ์เตือนใช้สารจริง vs สูตร
-- ---------------------------------------------------------------------
alter table public.inventory_settings
  add column usage_variance_alert_percent numeric(5, 2) not null default 2
  check (usage_variance_alert_percent > 0 and usage_variance_alert_percent <= 50);
comment on column public.inventory_settings.usage_variance_alert_percent is 'รายงานใช้สารจริง vs สูตร: ต่างเกิน ± (%) นี้ขึ้นสีแดง · ตัวอย่าง: 2 → เป้า 100 kg ใช้ 102.5 kg = เตือน';

-- ---------------------------------------------------------------------
-- 3) ส่งตรงเวลา = วันออกรถ ≤ วันนัดส่ง
--    ตัวอย่าง: ลูกค้าขอส่ง 10 ธ.ค. ออกรถ 11 ธ.ค. → ช้า 1 วัน (แม้ถึงวันเดียวกัน)
-- ---------------------------------------------------------------------
drop function public.report_deliveries(date, date);
create function public.report_deliveries(period_start date, period_end date)
returns table (
  delivery_note_id uuid, document_number text, customer_id uuid, customer_name text, customer_po_number text,
  promised_date date, dispatched_date date, delivered_date date, late_days integer
)
language sql
stable
set search_path = ''
as $$
  select note.id, note.document_number, customer.id, customer.name, customer_po.document_number,
         coalesce(customer_po.requested_delivery_date, note.planned_ship_date),
         (note.dispatched_at at time zone 'Asia/Bangkok')::date,
         (note.delivered_at at time zone 'Asia/Bangkok')::date,
         greatest((note.dispatched_at at time zone 'Asia/Bangkok')::date
                  - coalesce(customer_po.requested_delivery_date, note.planned_ship_date), 0)
  from public.delivery_notes as note
  join public.customers as customer on customer.id = note.customer_id
  left join public.customer_purchase_orders as customer_po on customer_po.id = note.customer_po_id
  where note.status in ('in_transit', 'delivered') and note.dispatched_at is not null
    and (note.dispatched_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  order by note.dispatched_at
$$;
revoke all on function public.report_deliveries(date, date) from public, anon;
grant execute on function public.report_deliveries(date, date) to authenticated;

-- ---------------------------------------------------------------------
-- 5) อายุเก็บ audit log + ไฟล์เก็บถาวร
-- ---------------------------------------------------------------------
create table public.system_settings (
  id uuid primary key default gen_random_uuid(),
  singleton boolean not null default true unique check (singleton),
  -- เก็บในฐานข้อมูลกี่ปี (พ.ร.บ.การบัญชี 2543 ม.14 + ประมวลรัษฎากร: เอกสารบัญชีอย่างน้อย 5 ปี)
  audit_retention_years integer not null default 5 check (audit_retention_years between 3 and 10),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.system_settings is 'ตั้งค่าระบบ 1 แถว (ผู้บริหาร): อายุเก็บ audit log';
insert into public.system_settings default values;

create table public.audit_log_archives (
  id uuid primary key default gen_random_uuid(),
  archive_month date not null unique check (extract(day from archive_month) = 1),
  storage_path text not null,
  row_count integer not null check (row_count >= 0),
  sha256 text not null,
  purged_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.audit_log_archives is 'ไฟล์เก็บถาวรของ audit log รายเดือน (JSON Lines gzip ใน Storage audit-archives) — ลบจากตารางหลักได้หลังมีไฟล์นี้';

do $$
declare
  table_name text;
begin
  foreach table_name in array array['system_settings', 'audit_log_archives'] loop
    execute format(
      'create trigger %I before insert or update on public.%I for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
  end loop;
end;
$$;
create policy system_settings_select on public.system_settings for select to authenticated using (public.is_active_staff());
create policy system_settings_update on public.system_settings for update to authenticated
  using (public.has_position('executive')) with check (public.has_position('executive'));
create policy audit_log_archives_select on public.audit_log_archives for select to authenticated using (public.has_position('executive'));

-- Storage: ไฟล์เก็บถาวร (ผู้บริหารดาวน์โหลด · เขียนได้เฉพาะ service role ของ Edge Function)
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('audit-archives', 'audit-archives', false, 104857600, array['application/gzip'])
    on conflict (id) do nothing;
    execute $policy$
      create policy audit_archives_select on storage.objects for select to authenticated
      using (bucket_id = 'audit-archives' and public.has_position('executive'))
    $policy$;
  end if;
end;
$$;

-- ป้องกันการลบ: อนุญาตเฉพาะเมื่อ purge_audit_month() เปิดสวิตช์ในธุรกรรมเดียวกัน (แก้ไข/ล้างยังห้ามเสมอ)
create or replace function public.protect_audit_log()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' and current_setting('erp.audit_purge', true) = 'on' then
    return old;
  end if;
  raise exception 'ประวัติการแก้ไข (audit log) เก็บถาวร แก้/ลบไม่ได้' using errcode = 'insufficient_privilege';
end;
$$;

-- เดือนที่เก่ากว่าอายุเก็บ และยังไม่ได้ลบ · ตัวอย่าง: วันนี้ 15 ธ.ค. 2031 เก็บ 5 ปี → เดือนก่อน ธ.ค. 2026
create function public.audit_archive_candidates(as_of timestamptz default now())
returns table (archive_month date, row_count bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select date_trunc('month', log.changed_at at time zone 'Asia/Bangkok')::date, count(*)
  from public.audit_log as log
  where log.changed_at < (date_trunc('month', as_of at time zone 'Asia/Bangkok')
                          - make_interval(years => (select audit_retention_years from public.system_settings limit 1)))
                         at time zone 'Asia/Bangkok'
  group by 1
  order by 1
$$;
revoke all on function public.audit_archive_candidates(timestamptz) from public, anon, authenticated;
grant execute on function public.audit_archive_candidates(timestamptz) to service_role;

-- ลบ audit ของเดือนที่เก็บถาวรแล้ว · ต้องมีไฟล์เก็บถาวรที่จำนวนแถวตรงกับในตาราง (กันลบก่อนส่งออกครบ)
create function public.purge_audit_month(target_month date)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  month_start timestamptz := (date_trunc('month', target_month)::timestamp at time zone 'Asia/Bangkok');
  month_end timestamptz := ((date_trunc('month', target_month) + interval '1 month')::timestamp at time zone 'Asia/Bangkok');
  archive public.audit_log_archives;
  current_count integer;
  deleted integer;
begin
  select * into archive from public.audit_log_archives where archive_month = date_trunc('month', target_month)::date;
  if archive.id is null then
    raise exception 'ยังไม่มีไฟล์เก็บถาวรของเดือนนี้' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.audit_archive_candidates() as candidate where candidate.archive_month = archive.archive_month) then
    raise exception 'เดือนนี้ยังไม่เกินอายุเก็บ' using errcode = 'check_violation';
  end if;
  select count(*) into current_count from public.audit_log where changed_at >= month_start and changed_at < month_end;
  if current_count <> archive.row_count then
    raise exception 'จำนวนแถวในไฟล์เก็บถาวร (%) ไม่ตรงกับในตาราง (%) — ส่งออกใหม่ก่อน', archive.row_count, current_count
      using errcode = 'check_violation';
  end if;
  perform set_config('erp.audit_purge', 'on', true);
  delete from public.audit_log where changed_at >= month_start and changed_at < month_end;
  get diagnostics deleted = row_count;
  perform set_config('erp.audit_purge', 'off', true);
  update public.audit_log_archives set purged_at = now() where id = archive.id;
  return deleted;
end;
$$;
revoke all on function public.purge_audit_month(date) from public, anon, authenticated;
grant execute on function public.purge_audit_month(date) to service_role;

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
  ('202612131000', 'report_audit_drive_answers')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612131000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
