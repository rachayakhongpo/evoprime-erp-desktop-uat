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

  insert into public.profiles (id, full_name, nickname, phone, position_code, must_change_password, created_by)
  values (
    new.id, coalesce(nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''), new.email, 'ผู้ใช้ใหม่'),
    nullif(left(btrim(new.raw_user_meta_data ->> 'nickname'), 80), ''),
    case when new.raw_app_meta_data ->> 'erp_onboarding_version' = '3'
      then nullif(left(btrim(new.raw_user_meta_data ->> 'erp_phone'),40),'') end,
    initial_position, initial_position is not null, creator
  )
  on conflict (id) do nothing;
  if new.raw_app_meta_data ->> 'erp_onboarding_version' in ('2','3') and not exists (
    select 1 from public.profiles p where p.id = new.id
      and p.created_by = creator and p.position_code = initial_position
      and p.must_change_password and p.is_active
      and (new.raw_app_meta_data ->> 'erp_onboarding_version' <> '3' or (
        p.full_name is not distinct from nullif(btrim(new.raw_user_meta_data ->> 'full_name'),'')
        and p.nickname is not distinct from nullif(btrim(new.raw_user_meta_data ->> 'nickname'),'')
        and p.phone is not distinct from nullif(btrim(new.raw_user_meta_data ->> 'erp_phone'),'')
      ))
  ) then
    raise exception 'Employee onboarding profile was not initialized';
  end if;
  return new;
end;
$$;

create function public.employee_onboarding_v3_ready()
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from pg_catalog.pg_trigger
    where tgrelid = 'auth.users'::regclass
      and tgname = 'on_auth_user_created'
      and tgfoid = 'public.create_profile_for_new_user()'::regprocedure
      and tgenabled in ('O', 'A')
  );
$$;
revoke all on function public.employee_onboarding_v3_ready() from public, anon, authenticated;
grant execute on function public.employee_onboarding_v3_ready() to service_role;

create function public.recover_pending_employee_profile(
  actor_id uuid, employee_email text, employee_name text, employee_nickname text,
  employee_phone text, employee_position text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  pending_id uuid;
begin
  if not exists (
    select 1 from public.profiles where id = actor_id and is_active
      and position_code = 'developer' and not must_change_password for share
  ) then
    raise exception 'เฉพาะผู้พัฒนาระบบจึงจะบันทึกโปรไฟล์พนักงานได้' using errcode = 'insufficient_privilege';
  end if;

  if nullif(btrim(employee_name),'') is null or length(btrim(employee_name)) > 150
     or length(btrim(employee_nickname)) > 80 or length(btrim(employee_phone)) > 40
     or employee_position is null or employee_position in ('developer','executive') then
    raise exception 'ข้อมูลโปรไฟล์ไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;

  select u.id into strict pending_id
  from auth.users u
  where lower(u.email) = lower(btrim(employee_email))
    and u.email_confirmed_at is not null and u.last_sign_in_at is null
    and u.raw_app_meta_data ->> 'provider' = 'email'
  for update of u;

  perform set_config('erp.employee_access_change', 'on', true);
  insert into public.profiles as p (id, full_name, nickname, phone, position_code, must_change_password, created_by)
  values (pending_id, btrim(employee_name), nullif(btrim(employee_nickname),''),
    nullif(btrim(employee_phone),''), employee_position, true, actor_id)
  on conflict (id) do update set
    full_name = excluded.full_name, nickname = excluded.nickname,
    phone = excluded.phone, position_code = excluded.position_code,
    must_change_password = true, created_by = coalesce(p.created_by, actor_id)
  where p.position_code is null and p.is_active;
  if not found then
    raise exception 'ไม่พบบัญชีที่กู้โปรไฟล์ได้' using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.employee_access_change', 'off', true);
  return pending_id;
exception when no_data_found or too_many_rows then
  raise exception 'ไม่พบบัญชีที่กู้โปรไฟล์ได้' using errcode = 'invalid_parameter_value';
end;
$$;
revoke all on function public.recover_pending_employee_profile(uuid,text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.recover_pending_employee_profile(uuid,text,text,text,text,text) to service_role;

notify pgrst, 'reload schema';
