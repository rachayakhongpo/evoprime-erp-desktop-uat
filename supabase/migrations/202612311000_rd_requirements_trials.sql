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
