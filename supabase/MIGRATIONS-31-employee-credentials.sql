-- =====================================================================
-- MIGRATIONS-31 — บัญชีพนักงานและการเปลี่ยนรหัสผ่านครั้งแรก
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → Deploy Edge Function create-employee และตั้งค่าอีเมลรีเซ็ตรหัสผ่านใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612251000_employee_credentials.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000')) <> 43 then
    raise exception 'ต้องรัน MIGRATIONS-30-direct-role-access.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612251000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612251000_employee_credentials.sql
-- #####################################################################

alter table public.profiles add column must_change_password boolean not null default false;

create or replace function public.real_position_code()
returns text
language sql stable security definer set search_path = ''
as $$
  select profile.position_code
  from public.profiles as profile
  where profile.id = auth.uid()
    and profile.is_active
    and not profile.must_change_password
$$;

create or replace function public.create_profile_for_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  initial_position text := new.raw_app_meta_data ->> 'erp_initial_position';
  creator uuid;
begin
  if initial_position is not null then
    creator := (new.raw_app_meta_data ->> 'erp_created_by')::uuid;
    if initial_position in ('executive', 'developer') or not exists (
      select 1 from public.profiles
      where id = creator and is_active and position_code = 'developer' and not must_change_password
      for share
    ) then
      raise exception 'บัญชีผู้สร้างไม่มีสิทธิ์กำหนดตำแหน่งนี้' using errcode = 'insufficient_privilege';
    end if;
  end if;

  insert into public.profiles (id, full_name, position_code, must_change_password, created_by)
  values (
    new.id, coalesce(nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''), new.email, 'ผู้ใช้ใหม่'),
    initial_position, initial_position is not null, creator
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create function public.finish_employee_password_setup()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.profiles set must_change_password = false
  where id = new.id and must_change_password;
  return new;
end;
$$;

revoke all on function public.finish_employee_password_setup() from public, anon, authenticated;

create trigger employee_password_changed
after update of encrypted_password on auth.users
for each row
when (new.encrypted_password is not null and new.encrypted_password is distinct from old.encrypted_password)
execute function public.finish_employee_password_setup();

create function public.update_my_full_name(new_full_name text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  cleaned text := btrim(new_full_name);
begin
  if not public.is_active_staff() then
    raise exception 'บัญชียังไม่พร้อมใช้งาน' using errcode = 'insufficient_privilege';
  end if;
  if cleaned is null or char_length(cleaned) not between 1 and 150 then
    raise exception 'กรุณากรอกชื่อ–นามสกุลไม่เกิน 150 ตัวอักษร' using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.employee_access_change', 'on', true);
  update public.profiles set full_name = cleaned
  where id = auth.uid() and is_active and not must_change_password
  returning full_name into cleaned;
  perform set_config('erp.employee_access_change', 'off', true);
  return cleaned;
end;
$$;

revoke all on function public.update_my_full_name(text) from public, anon, authenticated;
grant execute on function public.update_my_full_name(text) to authenticated;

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
  ('202612251000', 'employee_credentials')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612251000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
