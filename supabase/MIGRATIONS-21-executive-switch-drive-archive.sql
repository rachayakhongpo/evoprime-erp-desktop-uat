-- =====================================================================
-- MIGRATIONS-21 — ชุดที่ 21: คำตอบ PR #26 · สลับมุมมองตำแหน่งเฉพาะผู้บริหาร · โฟลเดอร์เก็บถาวร Google Drive (audit)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → อัปเดต Edge Function drive-sync และ audit-archive ตาม docs/DEPLOY-GOOGLE-DRIVE.md (หัวข้อโฟลเดอร์เก็บถาวร)
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612151000_executive_switch_drive_archive.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000')) <> 33 then
    raise exception 'ต้องรัน MIGRATIONS-20-role-switch-dashboards.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612151000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612151000_executive_switch_drive_archive.sql
-- #####################################################################

-- =====================================================================
-- Migration 34 (ชุด 21): คำตอบ PR #26
--   1) สลับมุมมองตำแหน่งได้เฉพาะ "บัญชีผู้บริหาร" (ข้อ 1)
--      - can_switch_role = true ได้เฉพาะ position_code = 'executive' (ฐานข้อมูลบังคับ)
--      - เปลี่ยนตำแหน่งออกจากผู้บริหาร → ปิดสิทธิ์สลับ + ล้างมุมมองที่ค้างอัตโนมัติ
--      - set_view_as_position() ต้องเป็นผู้บริหารจริง
--   5) Google Drive โฟลเดอร์เก็บถาวร (Gmail บริษัทเดียวกับไฟล์บัญชี):
--      "ERP Evoprime – เก็บถาวร" (ระบบสร้างเอง · ไม่แชร์ให้สำนักงานบัญชี — มีข้อมูลลับ)
--        └ audit-log/  ไฟล์เก็บถาวรประวัติการแก้ไข (.jsonl.gz) — Edge Function drive-sync (action archive) อัปโหลด
--      จำโฟลเดอร์ไว้ที่ system_settings · สถานะอัปโหลดต่อไฟล์ที่ audit_log_archives
-- ถอยกลับ: supabase/rollbacks/202612151000_executive_switch_drive_archive.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) สลับมุมมองเฉพาะผู้บริหาร
-- ---------------------------------------------------------------------
-- บัญชีที่ไม่ใช่ผู้บริหารแต่เคยเปิดสิทธิ์ไว้ (PR #26) → ปิด (ตัวอย่าง: ผู้จัดการโรงงานที่เปิดไว้ = ปิด + กลับตำแหน่งจริง)
update public.profiles
set can_switch_role = false
where can_switch_role and position_code is distinct from 'executive';

-- ตรวจก่อนบันทึก: ไม่ใช่ผู้บริหาร = ปิดสิทธิ์สลับเสมอ · ปิดสิทธิ์ = ล้างมุมมอง · มุมมองเปลี่ยนผ่าน set_view_as_position() เท่านั้น
create or replace function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.position_code is distinct from 'executive' then
    new.can_switch_role := false;
  end if;
  if not new.can_switch_role then
    new.view_as_position := null;
  elsif new.view_as_position is distinct from old.view_as_position
        and coalesce(current_setting('erp.view_as_change', true), '') <> 'on' then
    raise exception 'เปลี่ยนมุมมองตำแหน่งผ่านเมนู "ดูในฐานะ…" เท่านั้น' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

alter table public.profiles
  add constraint profiles_switch_role_executive_only
  check (not can_switch_role or position_code = 'executive');
comment on column public.profiles.can_switch_role is 'สลับมุมมองตำแหน่งได้ — เฉพาะบัญชีผู้บริหาร (คำตอบ PR #26 ข้อ 1)';

create or replace function public.set_view_as_position(target_position text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_row public.profiles%rowtype;
  wanted text := nullif(btrim(coalesce(target_position, '')), '');
begin
  select * into profile_row from public.profiles where id = auth.uid() and is_active;
  if profile_row.id is null or profile_row.position_code is distinct from 'executive' then
    raise exception 'สลับมุมมองตำแหน่งได้เฉพาะบัญชีผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not profile_row.can_switch_role then
    raise exception 'บัญชีนี้ยังไม่ได้เปิดสิทธิ์สลับมุมมอง (ตั้งค่า → ผู้ใช้และตำแหน่ง)' using errcode = 'insufficient_privilege';
  end if;
  if wanted = profile_row.position_code then
    wanted := null;
  end if;
  if wanted is not null and not exists (select 1 from public.positions where code = wanted) then
    raise exception 'ไม่พบตำแหน่ง %', wanted using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.view_as_change', 'on', true);
  update public.profiles set view_as_position = wanted where id = profile_row.id;
  perform set_config('erp.view_as_change', 'off', true);
  return coalesce(wanted, profile_row.position_code);
end;
$$;

-- ---------------------------------------------------------------------
-- 5) โฟลเดอร์เก็บถาวรใน Google Drive
-- ---------------------------------------------------------------------
alter table public.system_settings add column drive_archive_folder_id text;
alter table public.system_settings add column drive_archive_folder_url text;
comment on column public.system_settings.drive_archive_folder_url is
  'โฟลเดอร์ "ERP Evoprime – เก็บถาวร" ใน Google Drive ที่ระบบสร้าง (ไม่แชร์ให้สำนักงานบัญชี)';

alter table public.audit_log_archives add column drive_file_id text;
alter table public.audit_log_archives add column drive_file_url text;
alter table public.audit_log_archives add column drive_synced_at timestamptz;
alter table public.audit_log_archives add column drive_error text;
comment on column public.audit_log_archives.drive_file_url is 'ไฟล์เดียวกันใน Google Drive › ERP Evoprime – เก็บถาวร › audit-log';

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
  ('202612151000', 'executive_switch_drive_archive')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612151000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
