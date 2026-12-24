-- =====================================================================
-- MIGRATIONS-41 — อนุมัติก่อนส่งทีมชิมและแบบประเมินพนักงาน
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql → MIGRATIONS-38-staff-secondary-positions.sql → MIGRATIONS-39-combined-staff-access.sql → MIGRATIONS-40-session-profile.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบอนุมัติรอบทดลองและบันทึกแบบประเมินใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701041000_rd_tasting_people_assessments.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000', '202701011000', '202701021000', '202701031000')) <> 53 then
    raise exception 'ต้องรัน MIGRATIONS-40-session-profile.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701041000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701041000_rd_tasting_people_assessments.sql
-- #####################################################################

-- Preserve the existing post-tasting approval and gate new tasting rounds.
create function public.queue_rd_tasting_approval()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.passed then
    update public.rd_handoffs set stage = 'tasting_approval', updated_at = now()
    where project_id = new.project_id and trial_id = new.trial_id and stage = 'internal_tasting';
  end if;
  return new;
end;
$$;
revoke all on function public.queue_rd_tasting_approval() from public,anon,authenticated;
create trigger rd_tasting_approval_queue after insert on public.rd_trial_reviews
for each row execute function public.queue_rd_tasting_approval();

create function public.decide_rd_tasting_gate(target_project uuid, approve boolean, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  flow public.rd_handoffs;
  reason text := nullif(btrim(note), '');
begin
  if public.real_position_code() is distinct from 'executive' then
    raise exception 'เฉพาะผู้บริหารที่อนุมัติส่งทีมชิมได้' using errcode = 'insufficient_privilege';
  end if;
  perform public.check_rd_action_permission('executive_approve');
  perform 1 from public.rd_projects where id = target_project and status <> 'closed' for update;
  if not found then raise exception 'ไม่พบโครงการที่ยังเปิดอยู่'; end if;
  select * into flow from public.rd_handoffs where project_id = target_project for update;
  if flow.stage is distinct from 'tasting_approval' or approve is null then
    raise exception 'รอบนี้ไม่ได้อยู่ในขั้นรออนุมัติส่งทีมชิม';
  end if;
  if flow.trial_id is null or flow.trial_updated_at is distinct from
    (select t.updated_at from public.rd_trials t where t.id = flow.trial_id) then
    raise exception 'ข้อมูลรอบทดลองเปลี่ยนแล้ว';
  end if;
  if (not approve and reason is null) or length(reason) > 2500 then
    raise exception 'กรุณาระบุเหตุผลที่ส่งกลับ ไม่เกิน 2500 ตัวอักษร';
  end if;
  insert into public.rd_handoff_events(project_id,action,actor_id,actor_role,detail)
  values(target_project,case when approve then 'tasting_gate_approve' else 'tasting_gate_reject' end,auth.uid(),'executive',reason);
  update public.rd_handoffs set
    stage = case when approve then 'internal_tasting' else 'trial' end,
    trial_id = case when approve then flow.trial_id else null end,
    trial_updated_at = case when approve then flow.trial_updated_at else null end,
    updated_at = now()
  where project_id = target_project;
end;
$$;
revoke all on function public.decide_rd_tasting_gate(uuid,boolean,text) from public,anon;
grant execute on function public.decide_rd_tasting_gate(uuid,boolean,text) to authenticated;

create table public.employee_assessments (
  reviewer_id uuid not null references public.profiles(id),
  subject_id uuid not null references public.profiles(id),
  period_start date not null check (extract(day from period_start) = 1),
  responsibility smallint not null check (responsibility between 1 and 5),
  collaboration smallint not null check (collaboration between 1 and 5),
  work_quality smallint not null check (work_quality between 1 and 5),
  comments text check (char_length(comments) <= 2000),
  updated_at timestamptz not null default now(),
  primary key (reviewer_id,subject_id,period_start)
);
alter table public.employee_assessments enable row level security;
revoke all on public.employee_assessments from public,anon,authenticated;
grant select on public.employee_assessments to authenticated;
create policy employee_assessments_own_read on public.employee_assessments for select to authenticated
using (reviewer_id = (select auth.uid()) and public.is_active_staff());

create function public.save_employee_assessment(
  target_employee uuid, responsibility_score smallint, collaboration_score smallint,
  work_quality_score smallint, feedback text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  current_period date := date_trunc('month', now() at time zone 'Asia/Bangkok')::date;
begin
  if actor is null or not public.is_active_staff() then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ส่งแบบประเมิน' using errcode = 'insufficient_privilege';
  end if;
  if not exists(select 1 from public.profiles p where p.id = target_employee
                 and p.is_active and p.position_code is not null and p.position_code <> 'developer') then
    raise exception 'เลือกบัญชีพนักงานที่เปิดใช้งาน';
  end if;
  insert into public.employee_assessments(reviewer_id,subject_id,period_start,responsibility,collaboration,work_quality,comments)
  values(actor,target_employee,current_period,responsibility_score,collaboration_score,work_quality_score,nullif(btrim(feedback),''))
  on conflict(reviewer_id,subject_id,period_start) do update set responsibility = excluded.responsibility,
    collaboration = excluded.collaboration, work_quality = excluded.work_quality, comments = excluded.comments,
    updated_at = now();
end;
$$;
revoke all on function public.save_employee_assessment(uuid,smallint,smallint,smallint,text) from public,anon;
grant execute on function public.save_employee_assessment(uuid,smallint,smallint,smallint,text) to authenticated;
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
  ('202701041000', 'rd_tasting_people_assessments')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701041000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
