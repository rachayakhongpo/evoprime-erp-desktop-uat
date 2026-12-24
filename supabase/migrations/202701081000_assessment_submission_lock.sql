revoke execute on function public.save_employee_assessment(uuid,smallint,smallint,smallint,text) from authenticated;
revoke execute on function public.save_self_assessment(jsonb,text) from authenticated;

create or replace function public.save_employee_assessment_response(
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
      and p.is_active and p.position_code not in ('developer', 'executive')
  )) then
    raise exception 'เลือกเพื่อนร่วมงานที่เปิดใช้งานและมีสิทธิ์รับการประเมิน';
  end if;
  if jsonb_typeof(answers) is distinct from 'object' then
    raise exception 'รูปแบบข้อมูลการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if not (answers ?& keys) or answers - keys <> '{}'::jsonb or exists (
    select 1 from jsonb_each(answers) as item
    where item.value not in ('1'::jsonb, '2'::jsonb, '3'::jsonb, '4'::jsonb, '5'::jsonb)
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
    (reviewer_id, subject_id, period_start, criteria, strengths, support_needed)
  values
    (actor, target_employee, period, answers, nullif(btrim(strengths_note), ''), nullif(btrim(support_note), ''))
  on conflict (reviewer_id, subject_id, period_start) do nothing;
  if not found then
    raise exception 'ส่งแบบประเมินสำหรับรอบเดือนนี้แล้ว' using errcode = 'unique_violation';
  end if;
end;
$$;
revoke all on function public.save_employee_assessment_response(uuid,jsonb,text,text) from public, anon;
grant execute on function public.save_employee_assessment_response(uuid,jsonb,text,text) to authenticated;

notify pgrst, 'reload schema';
