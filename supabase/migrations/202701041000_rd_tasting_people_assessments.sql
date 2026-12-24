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
