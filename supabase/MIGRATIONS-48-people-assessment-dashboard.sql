-- =====================================================================
-- MIGRATIONS-48 — แดชบอร์ดผลประเมินบุคลากร
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql → MIGRATIONS-38-staff-secondary-positions.sql → MIGRATIONS-39-combined-staff-access.sql → MIGRATIONS-40-session-profile.sql → MIGRATIONS-41-rd-tasting-people-assessments.sql → MIGRATIONS-42-people-checklists-onboarding.sql → MIGRATIONS-43-people-assessment-forms.sql → MIGRATIONS-44-assessment-rating-scale.sql → MIGRATIONS-45-assessment-submission-lock.sql → MIGRATIONS-46-employee-profile-integrity.sql → MIGRATIONS-47-add-employee-positions.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → อัปเดตเว็บจาก Build 57
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701111000_people_assessment_dashboard.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000', '202701011000', '202701021000', '202701031000', '202701041000', '202701051000', '202701061000', '202701071000', '202701081000', '202701091000', '202701101000')) <> 60 then
    raise exception 'ต้องรัน MIGRATIONS-47-add-employee-positions.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701111000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701111000_people_assessment_dashboard.sql
-- #####################################################################

create function public.people_assessment_details(report_month date)
returns table (
  employee_id uuid, employee_name text, self_pct numeric, peer_pct numeric,
  peer_count bigint, comments jsonb
)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_active_staff()
     or coalesce(public.real_position_code(), '') not in ('developer', 'executive') then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ดูรายงานการประเมิน' using errcode = 'insufficient_privilege';
  end if;

  return query
  with all_responses as (
    select r.reviewer_id, r.subject_id, r.reviewer_id = r.subject_id as is_self,
      scores.percent, r.strengths as positive, r.support_needed as improvement,
      null::text as legacy_note, 1 as priority
    from public.employee_assessment_responses r
    cross join lateral (
      select avg(case when jsonb_typeof(v.value) = 'number' then (v.value #>> '{}')::numeric end) * 20 as percent
      from jsonb_each(r.criteria) v
    ) scores
    where r.period_start = report_month
    union all
    select r.reviewer_id, r.subject_id, r.reviewer_id = r.subject_id,
      (r.responsibility + r.collaboration + r.work_quality) * 100.0 / 15,
      null, null, r.comments, 3
    from public.employee_assessments r where r.period_start = report_month
    union all
    select r.reviewer_id, r.reviewer_id, true, null, null, null, r.comments, 2
    from public.employee_self_checklists r where r.period_start = report_month
  ), responses as (
    select distinct on (r.reviewer_id, r.subject_id) r.*
    from all_responses r order by r.reviewer_id, r.subject_id, r.priority
  ), scores as (
    select r.subject_id,
      round(avg(r.percent) filter (where r.is_self), 1) as self_score,
      round(avg(r.percent) filter (where not r.is_self), 1) as peer_score,
      count(*) filter (where not r.is_self) as peers,
      jsonb_agg(jsonb_build_object('self', r.is_self, 'strengths', r.positive,
        'improvement', r.improvement, 'legacy', r.legacy_note) order by r.is_self desc, r.positive, r.improvement, r.legacy_note)
        filter (where coalesce(r.positive, r.improvement, r.legacy_note) is not null) as notes
    from responses r group by r.subject_id
  )
  select p.id, p.full_name, s.self_score, s.peer_score, coalesce(s.peers, 0), coalesce(s.notes, '[]'::jsonb)
  from public.profiles p left join scores s on s.subject_id = p.id
  where (p.is_active and p.position_code is not null) or s.subject_id is not null
  order by p.full_name, p.id;
end;
$$;
revoke all on function public.people_assessment_details(date) from public, anon, authenticated;
grant execute on function public.people_assessment_details(date) to authenticated;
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
  ('202701111000', 'people_assessment_dashboard')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701111000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
