-- =====================================================================
-- MIGRATIONS-43 — แบบประเมินบุคลากร 5 เกณฑ์
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql → MIGRATIONS-38-staff-secondary-positions.sql → MIGRATIONS-39-combined-staff-access.sql → MIGRATIONS-40-session-profile.sql → MIGRATIONS-41-rd-tasting-people-assessments.sql → MIGRATIONS-42-people-checklists-onboarding.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบแบบประเมินและสรุปผลใน Supabase Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701061000_people_assessment_forms.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000', '202701011000', '202701021000', '202701031000', '202701041000', '202701051000')) <> 55 then
    raise exception 'ต้องรัน MIGRATIONS-42-people-checklists-onboarding.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701061000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701061000_people_assessment_forms.sql
-- #####################################################################

create table public.employee_assessment_responses (
  reviewer_id uuid not null references public.profiles(id),
  subject_id uuid not null references public.profiles(id),
  period_start date not null check (extract(day from period_start) = 1),
  criteria jsonb not null,
  strengths text check (char_length(strengths) <= 2000),
  support_needed text check (char_length(support_needed) <= 2000),
  updated_at timestamptz not null default now(),
  primary key (reviewer_id, subject_id, period_start)
);
alter table public.employee_assessment_responses enable row level security;
revoke all on public.employee_assessment_responses from public, anon, authenticated;
grant select on public.employee_assessment_responses to authenticated;
create policy assessment_responses_own_read on public.employee_assessment_responses
for select to authenticated using (reviewer_id = (select auth.uid()) and public.is_active_staff());

create function public.save_employee_assessment_response(
  target_employee uuid, answers jsonb, strengths_note text, support_note text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  is_self boolean := actor = target_employee;
  keys text[] := case when is_self
    then array['accuracy','deadline','discipline','confidentiality','problem_solving']
    else array['clarity','handoff','cooperation','ownership','attitude'] end;
  period date := date_trunc('month', now() at time zone 'Asia/Bangkok')::date;
begin
  if actor is null or not public.is_active_staff() then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ส่งแบบประเมิน' using errcode = 'insufficient_privilege';
  end if;
  if target_employee is null or (not is_self and not exists (
    select 1 from public.profiles p where p.id = target_employee
      and p.is_active and p.position_code <> 'developer'
  )) then
    raise exception 'เลือกบัญชีพนักงานที่เปิดใช้งาน';
  end if;
  if jsonb_typeof(answers) is distinct from 'object' then
    raise exception 'รูปแบบข้อมูลการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if not (answers ?& keys) or answers - keys <> '{}'::jsonb or exists (
    select 1 from jsonb_each(answers) as item
    where case when is_self then jsonb_typeof(item.value) <> 'boolean'
       else item.value not in ('1'::jsonb, '2'::jsonb, '3'::jsonb, '4'::jsonb, '5'::jsonb) end
  ) then
    raise exception 'กรุณาตรวจคำตอบให้ครบทุกเกณฑ์' using errcode = 'invalid_parameter_value';
  end if;
  insert into public.employee_assessment_responses
    (reviewer_id, subject_id, period_start, criteria, strengths, support_needed)
  values
    (actor, target_employee, period, answers, nullif(btrim(strengths_note), ''), nullif(btrim(support_note), ''))
  on conflict (reviewer_id, subject_id, period_start) do update
  set criteria = excluded.criteria, strengths = excluded.strengths,
      support_needed = excluded.support_needed, updated_at = now();
end;
$$;
revoke all on function public.save_employee_assessment_response(uuid,jsonb,text,text) from public, anon;
grant execute on function public.save_employee_assessment_response(uuid,jsonb,text,text) to authenticated;

create or replace function public.people_assessment_summary(report_month date)
returns table (active_employees bigint, self_submitted bigint, peer_submitted bigint, peer_reviewers bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_active_staff()
     or coalesce(public.real_position_code(), '') not in ('developer', 'executive') then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ดูรายงานการประเมิน' using errcode = 'insufficient_privilege';
  end if;
  return query
  with eligible as (
    select id from public.profiles where is_active and position_code is not null
  ), self_reviews as (
    select reviewer_id from public.employee_self_checklists where period_start = report_month
    union
    select reviewer_id from public.employee_assessment_responses
      where period_start = report_month and reviewer_id = subject_id
    union
    select reviewer_id from public.employee_assessments
      where period_start = report_month and reviewer_id = subject_id
  ), peer_reviews as (
    select reviewer_id, subject_id from public.employee_assessments
      where period_start = report_month and reviewer_id <> subject_id
    union
    select reviewer_id, subject_id from public.employee_assessment_responses
      where period_start = report_month and reviewer_id <> subject_id
  )
  select (select count(*) from eligible),
         (select count(*) from self_reviews s join eligible e on e.id = s.reviewer_id),
         count(*), count(distinct peer_reviews.reviewer_id)
  from peer_reviews join eligible e on e.id = peer_reviews.reviewer_id;
end;
$$;
revoke all on function public.people_assessment_summary(date) from public, anon;
grant execute on function public.people_assessment_summary(date) to authenticated;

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
  ('202701061000', 'people_assessment_forms')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701061000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
