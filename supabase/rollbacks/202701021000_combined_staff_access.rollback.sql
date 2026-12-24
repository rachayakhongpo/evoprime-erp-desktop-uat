create or replace function public.current_position_code()
returns text language sql stable security definer set search_path = ''
as $$
  select case when base_role.code = 'developer' then 'executive'
    when base_role.code is null then null
    else coalesce(
      (select p.position_code from public.staff_active_position p where p.employee_id = auth.uid()),
      base_role.code)
    end
  from (select public.real_position_code() as code) as base_role
$$;
create or replace function public.has_position(variadic allowed_position_codes text[])
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(public.current_position_code() = any (allowed_position_codes), false)
      or (coalesce(array_length(allowed_position_codes, 1), 0) > 0
          and coalesce(public.real_position_code() = 'developer', false))
$$;
create or replace function public.check_rd_action_permission(action_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  allowed boolean;
begin
  if public.real_position_code() is distinct from 'developer'
     and to_regclass('public.uat_role_menu_settings') is not null then
    execute 'select (rules -> ''/rd-actions'' ->> $1)::boolean from public.uat_role_menu_settings where position_code = $2'
    into allowed using action_key, public.current_position_code();
    if allowed is false then
      raise exception 'บัญชีนี้ไม่มีสิทธิ์ทำรายการ R&D นี้' using errcode = 'insufficient_privilege';
    end if;
  end if;
end;
$$;
create or replace function public.advance_rd_handoff_core(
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
grant execute on function public.switch_staff_position(text) to authenticated;
do $rollback$
begin
  if to_regclass('public.uat_role_menu_settings') is not null then
    execute 'alter policy read_effective_role_menu_settings on public.uat_role_menu_settings using (position_code = public.current_position_code())';
  end if;
  if to_regprocedure('public.uat_master_permission(text,text)') is not null then
    execute $restore$
create or replace function public.uat_master_permission(resource_name text, operation text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select case
    when public.real_position_code() = 'developer' then true
    when public.real_position_code() is null then false
    else coalesce((
      select case operation when 'view' then rule.can_view
        when 'add' then rule.can_view and rule.can_add
        when 'edit' then rule.can_view and rule.can_edit
        else false end
      from public.uat_role_master_permissions rule
      where rule.position_code = public.current_position_code() and rule.resource = resource_name
    ), true)
  end;
$$;
    $restore$;
  end if;
end;
$rollback$;
drop function public.rd_handoff_actor(text,text);
drop function public.staff_business_positions();
