create or replace function public.people_assessment_details(report_month date)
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

drop function public.save_employee_assessment_360(uuid,jsonb,jsonb);
alter table public.employee_assessment_responses drop column details_360;
