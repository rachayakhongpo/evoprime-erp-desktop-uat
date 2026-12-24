create or replace function public.create_profile_for_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  initial_position text := new.raw_app_meta_data ->> 'erp_initial_position';
  creator uuid;
begin
  if initial_position is not null then
    creator := (new.raw_app_meta_data ->> 'erp_created_by')::uuid;
    if not exists (
      select 1 from public.profiles
      where id = creator and is_active and position_code = 'developer' and not must_change_password
      for share
    ) then
      raise exception 'บัญชีผู้สร้างไม่มีสิทธิ์กำหนดตำแหน่งนี้' using errcode = 'insufficient_privilege';
    end if;
  end if;

  insert into public.profiles (id, full_name, nickname, position_code, must_change_password, created_by)
  values (
    new.id, coalesce(nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''), new.email, 'ผู้ใช้ใหม่'),
    nullif(left(btrim(new.raw_user_meta_data ->> 'nickname'), 80), ''),
    initial_position, initial_position is not null, creator
  )
  on conflict (id) do nothing;
  if new.raw_app_meta_data ->> 'erp_onboarding_version' = '2' and not exists (
    select 1 from public.profiles p where p.id = new.id
      and p.created_by = creator and p.position_code = initial_position
      and p.must_change_password and p.is_active
  ) then
    raise exception 'Employee onboarding profile was not initialized';
  end if;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.create_profile_for_new_user();

create function public.employee_onboarding_ready()
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from pg_catalog.pg_trigger
    where tgrelid = 'auth.users'::regclass
      and tgname = 'on_auth_user_created'
      and tgfoid = 'public.create_profile_for_new_user()'::regprocedure
      and tgenabled in ('O', 'A')
  );
$$;
revoke all on function public.employee_onboarding_ready() from public, anon, authenticated;
grant execute on function public.employee_onboarding_ready() to service_role;

create table public.employee_self_checklists (
  reviewer_id uuid not null references public.profiles(id),
  period_start date not null check (extract(day from period_start) = 1),
  self_checklist jsonb not null,
  comments text check (char_length(comments) <= 2000),
  updated_at timestamptz not null default now(),
  primary key (reviewer_id, period_start),
  check (
    (jsonb_typeof(self_checklist -> 'responsibility') = 'boolean'
     and jsonb_typeof(self_checklist -> 'collaboration') = 'boolean'
     and jsonb_typeof(self_checklist -> 'work_quality') = 'boolean'
     and self_checklist - array['responsibility', 'collaboration', 'work_quality'] = '{}'::jsonb) is true
  )
);
alter table public.employee_self_checklists enable row level security;
revoke all on public.employee_self_checklists from public, anon, authenticated;
grant select on public.employee_self_checklists to authenticated;
create policy own_checklists on public.employee_self_checklists for select to authenticated
using (reviewer_id = (select auth.uid()) and public.is_active_staff());

create function public.save_self_assessment(checklist jsonb, feedback text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_active_staff() or public.real_position_code() is null
     or public.real_position_code() = 'developer' then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ส่งแบบประเมิน' using errcode = 'insufficient_privilege';
  end if;
  insert into public.employee_self_checklists(reviewer_id, period_start, self_checklist, comments)
  values (auth.uid(), date_trunc('month', now() at time zone 'Asia/Bangkok')::date,
          checklist, nullif(btrim(feedback), ''))
  on conflict (reviewer_id, period_start) do update
    set self_checklist = excluded.self_checklist, comments = excluded.comments, updated_at = now();
end;
$$;
revoke all on function public.save_self_assessment(jsonb,text) from public, anon;
grant execute on function public.save_self_assessment(jsonb,text) to authenticated;

create function public.people_assessment_summary(report_month date)
returns table (active_employees bigint, self_submitted bigint, peer_submitted bigint, peer_reviewers bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_active_staff()
     or coalesce(public.real_position_code(), '') not in ('developer', 'executive') then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ดูรายงานการประเมิน' using errcode = 'insufficient_privilege';
  end if;
  return query
  with eligible as (
    select id from public.profiles where is_active and position_code <> 'developer'
  ), self_reviews as (
    select reviewer_id from public.employee_self_checklists where period_start = report_month
    union
    select reviewer_id from public.employee_assessments
      where period_start = report_month and reviewer_id = subject_id
  ), peer_reviews as (
    select a.reviewer_id from public.employee_assessments a
    join eligible e on e.id = a.reviewer_id
    where a.period_start = report_month and a.reviewer_id <> a.subject_id
  )
  select (select count(*) from eligible),
         (select count(*) from self_reviews s join eligible e on e.id = s.reviewer_id),
         count(*), count(distinct peer_reviews.reviewer_id)
  from peer_reviews;
end;
$$;
revoke all on function public.people_assessment_summary(date) from public, anon;
grant execute on function public.people_assessment_summary(date) to authenticated;

notify pgrst, 'reload schema';
