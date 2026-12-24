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

drop function public.save_employee_assessment_response(uuid,jsonb,text,text);
drop table public.employee_assessment_responses;

notify pgrst, 'reload schema';
