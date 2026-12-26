-- =====================================================================
-- MIGRATIONS-51 — หลักฐานและข้อเสนอแนะรายหมวด
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql → MIGRATIONS-38-staff-secondary-positions.sql → MIGRATIONS-39-combined-staff-access.sql → MIGRATIONS-40-session-profile.sql → MIGRATIONS-41-rd-tasting-people-assessments.sql → MIGRATIONS-42-people-checklists-onboarding.sql → MIGRATIONS-43-people-assessment-forms.sql → MIGRATIONS-44-assessment-rating-scale.sql → MIGRATIONS-45-assessment-submission-lock.sql → MIGRATIONS-46-employee-profile-integrity.sql → MIGRATIONS-47-add-employee-positions.sql → MIGRATIONS-48-people-assessment-dashboard.sql → MIGRATIONS-49-assessment-360-workbook.sql → MIGRATIONS-50-require-assessment-open-answers.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → อัปเดตเว็บจาก Build 68
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701141000_assessment_section_notes.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000', '202701011000', '202701021000', '202701031000', '202701041000', '202701051000', '202701061000', '202701071000', '202701081000', '202701091000', '202701101000', '202701111000', '202701121000', '202701131000')) <> 63 then
    raise exception 'ต้องรัน MIGRATIONS-50-require-assessment-open-answers.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701141000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701141000_assessment_section_notes.sql
-- #####################################################################

create or replace function public.save_employee_assessment_360(
  target_employee uuid, answers jsonb, notes jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  is_self boolean := actor = target_employee;
  keys text[];
  target_position text;
  period date := date_trunc('month', now() at time zone 'Asia/Bangkok')::date;
begin
  if actor is null or not public.is_active_staff() then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ส่งแบบประเมิน' using errcode = 'insufficient_privilege';
  end if;
  if target_employee is null or (not is_self and not exists (
    select 1 from public.profiles p where p.id = target_employee
      and p.is_active and p.position_code not in ('developer', 'executive')
  )) then
    raise exception 'เลือกเพื่อนร่วมงานที่เปิดใช้งานและมีสิทธิ์รับการประเมิน';
  end if;
  select p.position_code into target_position from public.profiles p
    where p.id = target_employee and p.is_active;
  keys := array(select 'common_' || n from generate_series(1,37) n);
  if target_position in ('factory_manager','purchasing','qc','rd','customer_service','packing','warehouse','technician','driver','graphic_design') then
    keys := keys || array(select 'role_' || n from generate_series(1,6) n);
  end if;
  if not is_self then
    keys := keys || array(select 'peer_' || n from generate_series(1,8) n);
  end if;
  if jsonb_typeof(notes) is distinct from 'object' or exists (
    select 1 from jsonb_each(notes) n
    where (n.key not in (select 'open_' || i from generate_series(1, case when is_self then 12 else 18 end) i)
      and n.key not in ('section_common_1', 'section_common_6', 'section_common_11', 'section_common_16', 'section_common_21', 'section_common_26', 'section_common_30', 'section_common_34')
      and not (n.key = 'section_role_1' and 'role_1' = any(keys))
      and not (n.key = 'section_peer_1' and not is_self)
      and n.key not in (
        select k || suffix from unnest(keys) k
        cross join (values ('_example'), ('_suggestion')) s(suffix)
      ))
      or jsonb_typeof(n.value) <> 'string'
      or length(n.value #>> '{}') > 2000
  ) then
    raise exception 'รูปแบบข้อความประกอบการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if exists (
    select 1 from generate_series(1, case when is_self then 12 else 18 end) i
    where coalesce(notes ->> ('open_' || i), '') !~ '[^[:space:]]'
  ) then
    raise exception 'กรุณาตอบคำถามปลายเปิดทุกข้อ หากไม่มีความคิดเห็นให้พิมพ์ N/A หรือ ไม่มี'
      using errcode = 'invalid_parameter_value';
  end if;
  if jsonb_typeof(answers) is distinct from 'object' then
    raise exception 'รูปแบบข้อมูลการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if not (answers ?& keys) or answers - keys <> '{}'::jsonb or exists (
    select 1 from jsonb_each(answers) as item
    where item.value not in ('1'::jsonb, '2'::jsonb, '3'::jsonb, '4'::jsonb, '5'::jsonb, 'null'::jsonb)
  ) then
    raise exception 'กรุณาตรวจคำตอบให้ครบทุกเกณฑ์' using errcode = 'invalid_parameter_value';
  end if;
  if exists (
    select 1 from public.employee_assessments a
      where a.reviewer_id = actor and a.subject_id = target_employee and a.period_start = period
  ) or (is_self and exists (
    select 1 from public.employee_self_checklists a
      where a.reviewer_id = actor and a.period_start = period
  )) then
    raise exception 'ส่งแบบประเมินสำหรับรอบเดือนนี้แล้ว' using errcode = 'unique_violation';
  end if;
  insert into public.employee_assessment_responses
    (reviewer_id, subject_id, period_start, criteria, strengths, support_needed, details_360)
  values
    (actor, target_employee, period, answers, nullif(btrim(notes ->> 'open_1'), ''), nullif(btrim(notes ->> 'open_2'), ''), notes)
  on conflict (reviewer_id, subject_id, period_start) do nothing;
  if not found then
    raise exception 'ส่งแบบประเมินสำหรับรอบเดือนนี้แล้ว' using errcode = 'unique_violation';
  end if;
end;
$$;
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
  ('202701141000', 'assessment_section_notes')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701141000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
