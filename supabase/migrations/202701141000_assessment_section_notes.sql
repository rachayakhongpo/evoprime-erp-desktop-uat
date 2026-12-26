create or replace function public.save_employee_assessment_360(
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
      and n.key not in ('section_common_1', 'section_common_6', 'section_common_11', 'section_common_16', 'section_common_21', 'section_common_26', 'section_common_30', 'section_common_34')
      and not (n.key = 'section_role_1' and 'role_1' = any(keys))
      and not (n.key = 'section_peer_1' and not is_self)
      and n.key not in (
        select k || suffix from unnest(keys) k
        cross join (values ('_example'), ('_suggestion')) s(suffix)
      ))
      or jsonb_typeof(n.value) <> 'string'
      or length(n.value #>> '{}') > 2000
  ) then
    raise exception 'รูปแบบข้อความประกอบการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if exists (
    select 1 from generate_series(1, case when is_self then 12 else 18 end) i
    where coalesce(notes ->> ('open_' || i), '') !~ '[^[:space:]]'
  ) then
    raise exception 'กรุณาตอบคำถามปลายเปิดทุกข้อ หากไม่มีความคิดเห็นให้พิมพ์ N/A หรือ ไม่มี'
      using errcode = 'invalid_parameter_value';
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
notify pgrst, 'reload schema';
