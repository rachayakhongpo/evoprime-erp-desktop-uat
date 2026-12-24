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
