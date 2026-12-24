drop function public.recover_pending_employee_profile(uuid,text,text,text,text,text);
drop function public.employee_onboarding_v3_ready();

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

notify pgrst, 'reload schema';
