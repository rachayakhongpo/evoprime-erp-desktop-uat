-- =====================================================================
-- MIGRATIONS-46 — บันทึกโปรไฟล์พร้อมสร้างบัญชีพนักงาน
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql → MIGRATIONS-38-staff-secondary-positions.sql → MIGRATIONS-39-combined-staff-access.sql → MIGRATIONS-40-session-profile.sql → MIGRATIONS-41-rd-tasting-people-assessments.sql → MIGRATIONS-42-people-checklists-onboarding.sql → MIGRATIONS-43-people-assessment-forms.sql → MIGRATIONS-44-assessment-rating-scale.sql → MIGRATIONS-45-assessment-submission-lock.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → Deploy create-employee จาก Build 53 แล้วทดสอบสร้างบัญชี
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701091000_employee_profile_integrity.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000', '202701011000', '202701021000', '202701031000', '202701041000', '202701051000', '202701061000', '202701071000', '202701081000')) <> 58 then
    raise exception 'ต้องรัน MIGRATIONS-45-assessment-submission-lock.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701091000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701091000_employee_profile_integrity.sql
-- #####################################################################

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
    if not exists (
      select 1 from public.profiles
      where id = creator and is_active and position_code = 'developer' and not must_change_password
      for share
    ) then
      raise exception 'บัญชีผู้สร้างไม่มีสิทธิ์กำหนดตำแหน่งนี้' using errcode = 'insufficient_privilege';
    end if;
  end if;

  insert into public.profiles (id, full_name, nickname, phone, position_code, must_change_password, created_by)
  values (
    new.id, coalesce(nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''), new.email, 'ผู้ใช้ใหม่'),
    nullif(left(btrim(new.raw_user_meta_data ->> 'nickname'), 80), ''),
    case when new.raw_app_meta_data ->> 'erp_onboarding_version' = '3'
      then nullif(left(btrim(new.raw_user_meta_data ->> 'erp_phone'),40),'') end,
    initial_position, initial_position is not null, creator
  )
  on conflict (id) do nothing;
  if new.raw_app_meta_data ->> 'erp_onboarding_version' in ('2','3') and not exists (
    select 1 from public.profiles p where p.id = new.id
      and p.created_by = creator and p.position_code = initial_position
      and p.must_change_password and p.is_active
      and (new.raw_app_meta_data ->> 'erp_onboarding_version' <> '3' or (
        p.full_name is not distinct from nullif(btrim(new.raw_user_meta_data ->> 'full_name'),'')
        and p.nickname is not distinct from nullif(btrim(new.raw_user_meta_data ->> 'nickname'),'')
        and p.phone is not distinct from nullif(btrim(new.raw_user_meta_data ->> 'erp_phone'),'')
      ))
  ) then
    raise exception 'Employee onboarding profile was not initialized';
  end if;
  return new;
end;
$$;

create function public.employee_onboarding_v3_ready()
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from pg_catalog.pg_trigger
    where tgrelid = 'auth.users'::regclass
      and tgname = 'on_auth_user_created'
      and tgfoid = 'public.create_profile_for_new_user()'::regprocedure
      and tgenabled in ('O', 'A')
  );
$$;
revoke all on function public.employee_onboarding_v3_ready() from public, anon, authenticated;
grant execute on function public.employee_onboarding_v3_ready() to service_role;

create function public.recover_pending_employee_profile(
  actor_id uuid, employee_email text, employee_name text, employee_nickname text,
  employee_phone text, employee_position text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  pending_id uuid;
begin
  if not exists (
    select 1 from public.profiles where id = actor_id and is_active
      and position_code = 'developer' and not must_change_password for share
  ) then
    raise exception 'เฉพาะผู้พัฒนาระบบจึงจะบันทึกโปรไฟล์พนักงานได้' using errcode = 'insufficient_privilege';
  end if;

  if nullif(btrim(employee_name),'') is null or length(btrim(employee_name)) > 150
     or length(btrim(employee_nickname)) > 80 or length(btrim(employee_phone)) > 40
     or employee_position is null or employee_position in ('developer','executive') then
    raise exception 'ข้อมูลโปรไฟล์ไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;

  select u.id into strict pending_id
  from auth.users u
  where lower(u.email) = lower(btrim(employee_email))
    and u.email_confirmed_at is not null and u.last_sign_in_at is null
    and u.raw_app_meta_data ->> 'provider' = 'email'
  for update of u;

  perform set_config('erp.employee_access_change', 'on', true);
  insert into public.profiles as p (id, full_name, nickname, phone, position_code, must_change_password, created_by)
  values (pending_id, btrim(employee_name), nullif(btrim(employee_nickname),''),
    nullif(btrim(employee_phone),''), employee_position, true, actor_id)
  on conflict (id) do update set
    full_name = excluded.full_name, nickname = excluded.nickname,
    phone = excluded.phone, position_code = excluded.position_code,
    must_change_password = true, created_by = coalesce(p.created_by, actor_id)
  where p.position_code is null and p.is_active;
  if not found then
    raise exception 'ไม่พบบัญชีที่กู้โปรไฟล์ได้' using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.employee_access_change', 'off', true);
  return pending_id;
exception when no_data_found or too_many_rows then
  raise exception 'ไม่พบบัญชีที่กู้โปรไฟล์ได้' using errcode = 'invalid_parameter_value';
end;
$$;
revoke all on function public.recover_pending_employee_profile(uuid,text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.recover_pending_employee_profile(uuid,text,text,text,text,text) to service_role;

notify pgrst, 'reload schema';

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
  ('202701091000', 'employee_profile_integrity')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701091000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
