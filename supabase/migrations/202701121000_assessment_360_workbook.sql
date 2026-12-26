alter table public.employee_assessment_responses add column details_360 jsonb;

create function public.save_employee_assessment_360(
  target_employee uuid, answers jsonb, notes jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  is_self boolean := actor = target_employee;
  keys text[];
  target_position text;
  period date := date_trunc('month', now() at time zone 'Asia/Bangkok')::date;
begin
  if actor is null or not public.is_active_staff() then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ส่งแบบประเมิน' using errcode = 'insufficient_privilege';
  end if;
  if target_employee is null or (not is_self and not exists (
    select 1 from public.profiles p where p.id = target_employee
      and p.is_active and p.position_code not in ('developer', 'executive')
  )) then
    raise exception 'เลือกเพื่อนร่วมงานที่เปิดใช้งานและมีสิทธิ์รับการประเมิน';
  end if;
  select p.position_code into target_position from public.profiles p
    where p.id = target_employee and p.is_active;
  keys := array(select 'common_' || n from generate_series(1,37) n);
  if target_position in ('factory_manager','purchasing','qc','rd','customer_service','packing','warehouse','technician','driver','graphic_design') then
    keys := keys || array(select 'role_' || n from generate_series(1,6) n);
  end if;
  if not is_self then
    keys := keys || array(select 'peer_' || n from generate_series(1,8) n);
  end if;
  if jsonb_typeof(notes) is distinct from 'object' or exists (
    select 1 from jsonb_each(notes) n
    where (n.key not in (select 'open_' || i from generate_series(1, case when is_self then 12 else 18 end) i)
      and n.key not in (
        select k || suffix from unnest(keys) k
        cross join (values ('_example'), ('_suggestion')) s(suffix)
      ))
      or jsonb_typeof(n.value) <> 'string'
      or length(n.value #>> '{}') > 2000
  ) then
    raise exception 'รูปแบบข้อความประกอบการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if jsonb_typeof(answers) is distinct from 'object' then
    raise exception 'รูปแบบข้อมูลการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if not (answers ?& keys) or answers - keys <> '{}'::jsonb or exists (
    select 1 from jsonb_each(answers) as item
    where item.value not in ('1'::jsonb, '2'::jsonb, '3'::jsonb, '4'::jsonb, '5'::jsonb, 'null'::jsonb)
  ) then
    raise exception 'กรุณาตรวจคำตอบให้ครบทุกเกณฑ์' using errcode = 'invalid_parameter_value';
  end if;
  if exists (
    select 1 from public.employee_assessments a
      where a.reviewer_id = actor and a.subject_id = target_employee and a.period_start = period
  ) or (is_self and exists (
    select 1 from public.employee_self_checklists a
      where a.reviewer_id = actor and a.period_start = period
  )) then
    raise exception 'ส่งแบบประเมินสำหรับรอบเดือนนี้แล้ว' using errcode = 'unique_violation';
  end if;
  insert into public.employee_assessment_responses
    (reviewer_id, subject_id, period_start, criteria, strengths, support_needed, details_360)
  values
    (actor, target_employee, period, answers, nullif(btrim(notes ->> 'open_1'), ''), nullif(btrim(notes ->> 'open_2'), ''), notes)
  on conflict (reviewer_id, subject_id, period_start) do nothing;
  if not found then
    raise exception 'ส่งแบบประเมินสำหรับรอบเดือนนี้แล้ว' using errcode = 'unique_violation';
  end if;
end;
$$;
revoke all on function public.save_employee_assessment_360(uuid,jsonb,jsonb) from public, anon;
grant execute on function public.save_employee_assessment_360(uuid,jsonb,jsonb) to authenticated;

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
      null::text as legacy_note, r.details_360 as details_360, 1 as priority
    from public.employee_assessment_responses r
    cross join lateral (
      select avg(case when jsonb_typeof(v.value) = 'number' then (v.value #>> '{}')::numeric end) * 20 as percent
      from jsonb_each(r.criteria) v
    ) scores
    where r.period_start = report_month
    union all
    select r.reviewer_id, r.subject_id, r.reviewer_id = r.subject_id,
      (r.responsibility + r.collaboration + r.work_quality) * 100.0 / 15,
      null, null, r.comments, null::jsonb, 3
    from public.employee_assessments r where r.period_start = report_month
    union all
    select r.reviewer_id, r.reviewer_id, true, null, null, null, r.comments, null::jsonb, 2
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
        'improvement', r.improvement, 'legacy', r.legacy_note, 'details_360', r.details_360) order by r.is_self desc, r.positive, r.improvement, r.legacy_note)
        filter (where coalesce(r.positive, r.improvement, r.legacy_note) is not null or r.details_360 <> '{}'::jsonb) as notes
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
