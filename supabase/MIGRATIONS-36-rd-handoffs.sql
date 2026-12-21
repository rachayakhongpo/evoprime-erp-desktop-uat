-- =====================================================================
-- MIGRATIONS-36 — ขั้นตอน R&D และส่งต่อฝ่ายผลิต คลัง และจัดซื้อ
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบส่งต่องานและอนุมัติแผนด้วยบัญชีแต่ละฝ่ายใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612301000_rd_handoffs.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000')) <> 48 then
    raise exception 'ต้องรัน MIGRATIONS-35-rm-supplier-price.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612301000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612301000_rd_handoffs.sql
-- #####################################################################

create table public.rd_handoffs (
  project_id uuid primary key references public.rd_projects(id),
  project_number text not null,
  project_name text not null,
  stage text not null default 'intake',
  trial_id uuid references public.rd_trials(id),
  trial_updated_at timestamptz,
  plan_on date,
  plan_batches integer check (plan_batches > 0),
  plan_note text,
  purchase_request_id uuid references public.purchase_requests(id),
  production_order_id uuid references public.production_orders(id),
  updated_at timestamptz not null default now()
);

create table public.rd_handoff_events (
  id bigint generated always as identity primary key,
  project_id uuid not null references public.rd_handoffs(project_id),
  action text not null,
  actor_id uuid not null,
  actor_role text not null,
  detail text,
  created_at timestamptz not null default now()
);
create index rd_handoff_events_project_idx on public.rd_handoff_events(project_id, id);

alter table public.rd_handoffs enable row level security;
alter table public.rd_handoff_events enable row level security;
create policy rd_handoff_read on public.rd_handoffs for select to authenticated using (
  public.can_see_rd() or (
    stage in ('planning','plan_approval','stock_check','purchasing','receiving','ready','started')
    and public.has_position('production','planner','factory_manager','warehouse','purchasing')
  )
);
create policy rd_handoff_events_read on public.rd_handoff_events for select to authenticated using (
  public.can_see_rd() or (
    action in ('handoff','plan','plan_approve','plan_revise','stock_ready','shortage','ordered','received','start')
    and exists (select 1 from public.rd_handoffs h where h.project_id = rd_handoff_events.project_id)
  )
);
revoke all on public.rd_handoffs, public.rd_handoff_events from public, anon, authenticated;
grant select on public.rd_handoffs, public.rd_handoff_events to authenticated;

insert into public.rd_handoffs(project_id,project_number,project_name,stage,trial_id)
select id,document_number,project_name,
  case when status = 'customer_approved' then 'confirmed' when status = 'closed' then 'closed' else 'intake' end,
  approved_trial_id
from public.rd_projects;

create function public.sync_rd_handoff()
returns trigger language plpgsql security definer set search_path = '' as $$
declare flow public.rd_handoffs;
begin
  if tg_op = 'INSERT' then
    insert into public.rd_handoffs(project_id,project_number,project_name)
    values(new.id,new.document_number,new.project_name);
    return new;
  end if;
  select * into flow from public.rd_handoffs where project_id = new.id for update;
  if new.status = 'customer_approved' and old.status <> new.status
     and old.status <> 'closed' then
    if flow.stage is distinct from 'customer_tasting' or flow.trial_id is distinct from new.approved_trial_id
       or flow.trial_updated_at is distinct from
          (select t.updated_at from public.rd_trials t where t.id = new.approved_trial_id) then
      raise exception 'ต้องผ่านการชิมภายใน ผู้บริหารเห็นชอบ และส่งรอบนี้ให้ลูกค้าชิมก่อน';
    end if;
    insert into public.rd_handoff_events(project_id,action,actor_id,actor_role)
    values(new.id,'customer_confirm',auth.uid(),public.current_position_code());
    flow.stage := 'confirmed';
  elsif new.status = 'closed' and old.status <> 'closed' then
    if flow.stage in ('planning','plan_approval','stock_check','purchasing','receiving','ready') then
      raise exception 'งานยังอยู่ระหว่างส่งต่อผลิต';
    end if;
    flow.stage := 'closed';
  elsif old.status = 'closed' and new.status <> 'closed' then
    flow.stage := case
      when flow.production_order_id is not null then 'started'
      when new.status = 'customer_approved' then 'confirmed'
      else 'intake' end;
  end if;
  update public.rd_handoffs set stage = flow.stage, project_name = new.project_name
  where project_id = new.id;
  return new;
end;
$$;
revoke all on function public.sync_rd_handoff() from public, anon, authenticated;
create trigger rd_project_sync_handoff after insert or update on public.rd_projects
for each row execute function public.sync_rd_handoff();

create function public.advance_rd_handoff(
  target_project uuid, operation text, note text default null, selected_trial uuid default null,
  planned_on date default null, batches integer default null, document_number text default null
)
returns public.rd_handoffs language plpgsql security definer set search_path = '' as $$
declare
  flow public.rd_handoffs;
  project public.rd_projects;
  actor text := public.current_position_code();
  clean_note text := nullif(btrim(note),'');
  doc text := nullif(btrim(document_number),'');
  next_stage text;
  event_id bigint;
begin
  if auth.uid() is null or not public.is_active_staff() or actor is null then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ดำเนินการ' using errcode = 'insufficient_privilege';
  end if;
  select * into project from public.rd_projects where id = target_project for update;
  select * into flow from public.rd_handoffs where project_id = target_project for update;
  if flow.project_id is null or project.status = 'closed' then raise exception 'ไม่พบงานที่ดำเนินการได้'; end if;
  if length(clean_note) > 2500 then raise exception 'รายละเอียดต้องไม่เกิน 2500 ตัวอักษร'; end if;

  next_stage := case
    when actor in ('rd','executive','developer') and flow.stage = 'intake' and operation = 'intake' then 'trial'
    when actor in ('rd','executive','developer') and flow.stage = 'trial' and operation = 'submit_trial' then 'internal_tasting'
    when actor in ('rd','executive','developer') and flow.stage = 'internal_tasting' and operation = 'taste' then 'executive_review'
    when actor in ('executive','developer') and flow.stage = 'executive_review' and operation = 'executive_approve' then 'send_sample'
    when actor in ('executive','developer') and flow.stage = 'executive_review' and operation = 'revise' then 'trial'
    when actor in ('rd','executive','developer') and flow.stage = 'send_sample' and operation = 'send_sample' then 'customer_tasting'
    when actor in ('rd','executive','developer') and flow.stage in ('internal_tasting','send_sample','customer_tasting') and operation = 'revise' then 'trial'
    when actor in ('rd','executive','developer') and flow.stage = 'confirmed' and operation = 'handoff' then 'planning'
    when actor in ('production','planner','factory_manager','developer') and flow.stage = 'planning' and operation = 'plan' then 'plan_approval'
    when actor in ('production','planner','factory_manager','rd','executive','developer') and flow.stage = 'plan_approval' and operation in ('plan_approve','plan_revise') then
      case when operation = 'plan_revise' then 'planning' else 'plan_approval' end
    when actor in ('warehouse','developer') and flow.stage = 'stock_check' and operation = 'stock_ready' then 'ready'
    when actor in ('warehouse','developer') and flow.stage = 'stock_check' and operation = 'shortage' then 'purchasing'
    when actor in ('purchasing','developer') and flow.stage = 'purchasing' and operation = 'ordered' then 'receiving'
    when actor in ('warehouse','developer') and flow.stage = 'receiving' and operation = 'received' then 'ready'
    when actor in ('production','planner','factory_manager','developer') and flow.stage = 'ready' and operation = 'start' then 'started'
  end;
  if next_stage is null then raise exception 'ขั้นตอนเปลี่ยนแล้ว หรือบัญชีนี้ไม่มีสิทธิ์ทำรายการ' using errcode = 'insufficient_privilege'; end if;
  if operation in ('intake','taste','revise','plan','plan_revise','shortage','received') and clean_note is null then
    raise exception 'กรุณาระบุรายละเอียดก่อนบันทึก';
  end if;

  if operation = 'submit_trial' then
    select t.id,t.updated_at into flow.trial_id,flow.trial_updated_at from public.rd_trials t
    where t.id = selected_trial and t.project_id = target_project
      and abs(coalesce((select sum(i.grams_per_sachet) from public.rd_trial_items i where i.trial_id = t.id),0) / t.sachet_size_g * 100 - 100) <= 0.01;
    if flow.trial_id is null then raise exception 'เลือกรอบทดลองที่สูตรครบ 100%%'; end if;
    perform public.require_rd_trial_materials(flow.trial_id);
  elsif operation in ('taste','executive_approve','send_sample') and flow.trial_updated_at is distinct from
      (select t.updated_at from public.rd_trials t where t.id = flow.trial_id) then
    raise exception 'สูตรถูกแก้ไข กรุณาส่งกลับไปทดลองและยื่นรอบใหม่';
  elsif operation = 'revise' then
    flow.trial_id := null;
    flow.trial_updated_at := null;
  elsif operation = 'plan' then
    if planned_on is null or coalesce(batches,0) < 1 then raise exception 'ระบุวันผลิตและจำนวน Batch'; end if;
    flow.plan_on := planned_on;
    flow.plan_batches := batches;
    flow.plan_note := clean_note;
  elsif operation = 'plan_approve' then
    if actor in ('production','planner','factory_manager') then actor := 'production'; end if;
    if actor = 'developer' then raise exception 'ใช้บัญชีของฝ่ายที่อนุมัติจริง'; end if;
    select max(e.id) into event_id from public.rd_handoff_events e where e.project_id = target_project and e.action = 'plan';
    if exists(select 1 from public.rd_handoff_events e where e.project_id = target_project and e.id > event_id and e.action = 'plan_approve' and e.actor_role = actor) then
      raise exception 'ฝ่ายนี้อนุมัติแล้ว';
    end if;
    if (select count(*) from public.rd_handoff_events e where e.project_id = target_project and e.id > event_id and e.action = 'plan_approve') = 2 then
      next_stage := 'stock_check';
    end if;
  elsif operation = 'ordered' then
    select pr.id into flow.purchase_request_id from public.purchase_requests pr
      where pr.document_number = doc and pr.status = 'ordered'
        and exists(select 1 from public.purchase_orders po where po.purchase_request_id = pr.id and po.status = 'approved')
        and not exists(select 1 from public.purchase_orders po where po.purchase_request_id = pr.id and po.status in ('draft','pending_approval'));
    if flow.purchase_request_id is null then raise exception 'ระบุเลข PR ที่จัดซื้อแล้วและมี PO อนุมัติ'; end if;
    clean_note := concat_ws(' · ',doc,clean_note);
  elsif operation = 'start' then
    select mo.id into flow.production_order_id from public.production_orders mo
      where mo.document_number = doc and mo.bom_id = project.bom_id
        and mo.planned_batch_count = flow.plan_batches and mo.status in ('ready_to_produce','in_production');
    if flow.production_order_id is null then raise exception 'ระบุเลขใบสั่งผลิตที่พร้อมผลิตและตรง BOM กับจำนวน Batch ที่อนุมัติ'; end if;
    clean_note := concat_ws(' · ',doc,clean_note);
  end if;
  insert into public.rd_handoff_events(project_id,action,actor_id,actor_role,detail)
    values(target_project,operation,auth.uid(),actor,clean_note);
  update public.rd_handoffs set
    stage = next_stage, trial_id = flow.trial_id, trial_updated_at = flow.trial_updated_at,
    plan_on = flow.plan_on, plan_batches = flow.plan_batches, plan_note = flow.plan_note,
    purchase_request_id = flow.purchase_request_id, production_order_id = flow.production_order_id,
    updated_at = now()
  where project_id = target_project returning * into flow;
  if operation in ('intake','submit_trial','revise','send_sample') then
    update public.rd_projects set status = case operation
      when 'intake' then 'in_progress'
      when 'send_sample' then 'sample_sent'
      else 'trial' end
    where id = target_project;
  end if;
  return flow;
end;
$$;
revoke all on function public.advance_rd_handoff(uuid,text,text,uuid,date,integer,text) from public,anon;
grant execute on function public.advance_rd_handoff(uuid,text,text,uuid,date,integer,text) to authenticated;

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
  ('202612301000', 'rd_handoffs')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612301000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
