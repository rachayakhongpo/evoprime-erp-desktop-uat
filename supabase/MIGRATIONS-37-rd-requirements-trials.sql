-- =====================================================================
-- MIGRATIONS-37 — Requirement และประเมินรอบทดลอง R&D
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบรับ Requirement ขอปรับและประเมินรอบทดลองใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612311000_rd_requirements_trials.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000')) <> 49 then
    raise exception 'ต้องรัน MIGRATIONS-36-rd-handoffs.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612311000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612311000_rd_requirements_trials.sql
-- #####################################################################

create table public.rd_requirements (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.rd_projects(id),
  formula text not null,
  packaging text not null,
  reason text,
  status text not null check (status in ('pending','approved','rejected')),
  requested_by uuid not null,
  requested_at timestamptz not null default now(),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text
);
create unique index rd_requirements_one_pending on public.rd_requirements(project_id) where status = 'pending';
create index rd_requirements_by_project on public.rd_requirements(project_id, decided_at desc);

create table public.rd_trial_reviews (
  trial_id uuid primary key references public.rd_trials(id),
  project_id uuid not null references public.rd_projects(id),
  passed boolean not null,
  comment text,
  reviewed_by uuid not null,
  reviewed_at timestamptz not null default now()
);
create index rd_trial_reviews_by_project on public.rd_trial_reviews(project_id);
alter table public.rd_requirements enable row level security;
alter table public.rd_trial_reviews enable row level security;
create policy rd_requirements_read on public.rd_requirements for select to authenticated using (public.can_see_rd());
create policy rd_trial_reviews_read on public.rd_trial_reviews for select to authenticated using (public.can_see_rd());
revoke all on public.rd_requirements, public.rd_trial_reviews from public, anon, authenticated;
grant select on public.rd_requirements, public.rd_trial_reviews to authenticated;

create function public.check_rd_action_permission(action_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  allowed boolean;
begin
  if public.real_position_code() is distinct from 'developer'
     and to_regclass('public.uat_role_menu_settings') is not null then
    execute 'select (rules -> ''/rd-actions'' ->> $1)::boolean from public.uat_role_menu_settings where position_code = $2'
    into allowed using action_key, public.real_position_code();
    if allowed is false then
      raise exception 'บัญชีนี้ไม่มีสิทธิ์ทำรายการ R&D นี้' using errcode = 'insufficient_privilege';
    end if;
  end if;
end;
$$;
revoke all on function public.check_rd_action_permission(text) from public, anon, authenticated;

alter function public.advance_rd_handoff(uuid,text,text,uuid,date,integer,text) rename to advance_rd_handoff_core;
revoke all on function public.advance_rd_handoff_core(uuid,text,text,uuid,date,integer,text) from public, anon, authenticated;
create function public.advance_rd_handoff(
  target_project uuid, operation text, note text default null, selected_trial uuid default null,
  planned_on date default null, batches integer default null, document_number text default null
)
returns public.rd_handoffs language plpgsql security definer set search_path = '' as $$
begin
  if operation in ('intake','submit_trial') then
    raise exception 'ใช้แบบฟอร์มรับ Requirement หรือประเมินรอบทดลอง';
  end if;
  perform public.check_rd_action_permission(operation);
  return public.advance_rd_handoff_core(target_project,operation,note,selected_trial,planned_on,batches,document_number);
end;
$$;
revoke all on function public.advance_rd_handoff(uuid,text,text,uuid,date,integer,text) from public, anon;
grant execute on function public.advance_rd_handoff(uuid,text,text,uuid,date,integer,text) to authenticated;

create function public.record_rd_requirement(
  target_project uuid, formula_text text, packaging_text text, change_reason text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  flow public.rd_handoffs;
begin
  perform public.require_rd_position();
  perform 1 from public.rd_projects where id = target_project for update;
  select * into flow from public.rd_handoffs where project_id = target_project for update;
  if flow.stage is null or flow.stage not in ('intake','trial','internal_tasting','executive_review','send_sample','customer_tasting') then
    raise exception 'โครงการนี้ยืนยันสูตรแล้วหรือไม่สามารถแก้ Requirement ได้';
  end if;
  if nullif(btrim(formula_text),'') is null or nullif(btrim(packaging_text),'') is null
     or length(formula_text) > 4000 or length(packaging_text) > 4000 then
    raise exception 'ระบุโจทย์สูตรและแพ็คเกจ อย่างละไม่เกิน 4000 ตัวอักษร';
  end if;
  if flow.stage = 'intake' then
    perform public.check_rd_action_permission('intake');
    perform public.advance_rd_handoff_core(target_project,'intake','รับ Requirement สูตรและแพ็คเกจแล้ว');
    insert into public.rd_requirements(project_id,formula,packaging,status,requested_by,decided_at)
    values(target_project,btrim(formula_text),btrim(packaging_text),'approved',auth.uid(),now());
  else
    perform public.check_rd_action_permission('requirement_request');
    if nullif(btrim(change_reason),'') is null or length(change_reason) > 2500 then
      raise exception 'ระบุเหตุผลคำขอ ไม่เกิน 2500 ตัวอักษร';
    end if;
    insert into public.rd_requirements(project_id,formula,packaging,reason,status,requested_by)
    values(target_project,btrim(formula_text),btrim(packaging_text),btrim(change_reason),'pending',auth.uid());
  end if;
end;
$$;

create function public.decide_rd_requirement(target_request uuid, approve boolean, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  req public.rd_requirements;
  current_stage text;
begin
  if auth.uid() is null or public.current_position_code() is distinct from 'executive' then
    raise exception 'เฉพาะผู้บริหารเท่านั้นที่ตัดสินคำขอ' using errcode = 'insufficient_privilege';
  end if;
  perform public.check_rd_action_permission('requirement_decide');
  select * into req from public.rd_requirements where id = target_request;
  perform 1 from public.rd_projects where id = req.project_id for update;
  select stage into current_stage from public.rd_handoffs where project_id = req.project_id for update;
  if current_stage is null or current_stage not in ('trial','internal_tasting','executive_review','send_sample','customer_tasting') then
    raise exception 'โครงการนี้ยืนยันสูตรแล้วหรือปิดไปแล้ว';
  end if;
  if approve is null or length(note) > 2500 then raise exception 'ผลพิจารณาไม่ถูกต้อง'; end if;
  update public.rd_requirements set
    status = case when approve then 'approved' else 'rejected' end,
    decided_by = auth.uid(), decided_at = now(), decision_note = nullif(btrim(note),'')
  where id = target_request and status = 'pending';
  if not found then raise exception 'คำขอนี้ได้รับการพิจารณาแล้ว'; end if;
  if approve then
    update public.rd_handoffs set stage = 'trial', trial_id = null, trial_updated_at = null, updated_at = now()
    where project_id = req.project_id;
    update public.rd_projects set status = 'trial' where id = req.project_id;
  end if;
end;
$$;

create function public.review_rd_trial(target_project uuid, selected_trial uuid, passed boolean, comment_text text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  flow public.rd_handoffs;
begin
  perform public.require_rd_position();
  perform public.check_rd_action_permission(case when passed then 'submit_trial' else 'trial_fail' end);
  perform 1 from public.rd_projects where id = target_project for update;
  select * into flow from public.rd_handoffs where project_id = target_project for update;
  if flow.stage is distinct from 'trial' or passed is null or not exists (
    select 1 from public.rd_trials where id = selected_trial and project_id = target_project
  ) then raise exception 'กรุณาเลือกรอบที่อยู่ในขั้นทดลอง'; end if;
  if (not passed and nullif(btrim(comment_text),'') is null) or length(comment_text) > 2500 then
    raise exception 'ระบุสิ่งที่ต้องแก้ไข ไม่เกิน 2500 ตัวอักษร';
  end if;
  if passed then
    perform public.advance_rd_handoff_core(target_project,'submit_trial',comment_text,selected_trial);
  end if;
  insert into public.rd_trial_reviews(trial_id,project_id,passed,comment,reviewed_by)
  values(selected_trial,target_project,passed,nullif(btrim(comment_text),''),auth.uid());
end;
$$;
revoke all on function public.record_rd_requirement(uuid,text,text,text), public.decide_rd_requirement(uuid,boolean,text), public.review_rd_trial(uuid,uuid,boolean,text) from public, anon;
grant execute on function public.record_rd_requirement(uuid,text,text,text), public.decide_rd_requirement(uuid,boolean,text), public.review_rd_trial(uuid,uuid,boolean,text) to authenticated;

create function public.guard_rd_project_requirements()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.target_notes is distinct from old.target_notes and exists (
    select 1 from public.rd_handoffs where project_id = old.id and stage <> 'intake'
  ) then raise exception 'Requirement ถูกล็อก กรุณายื่นคำขอปรับ Requirement'; end if;
  if new.status = 'customer_approved' and old.status not in ('customer_approved','closed') then
    perform public.check_rd_action_permission('customer_confirm');
    if exists(select 1 from public.rd_requirements where project_id = old.id and status = 'pending') then
      raise exception 'ยังมีคำขอปรับ Requirement รอผู้บริหารพิจารณา';
    end if;
  end if;
  return new;
end;
$$;
create trigger rd_requirements_guard before update on public.rd_projects
for each row execute function public.guard_rd_project_requirements();

create function public.guard_rd_reviewed_trial()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.check_rd_action_permission('trial_write');
  if not exists(select 1 from public.rd_handoffs where project_id = new.project_id and stage = 'trial') then
    raise exception 'เพิ่มหรือแก้สูตรได้เฉพาะขั้นทดลอง';
  end if;
  if tg_op = 'UPDATE' and exists(select 1 from public.rd_trial_reviews where trial_id = old.id) then
    raise exception 'รอบนี้ประเมินแล้ว กรุณาคัดลอกเป็นรอบใหม่';
  end if;
  return new;
end;
$$;
create trigger rd_reviewed_trial_guard before insert or update on public.rd_trials
for each row execute function public.guard_rd_reviewed_trial();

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
  ('202612311000', 'rd_requirements_trials')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612311000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
