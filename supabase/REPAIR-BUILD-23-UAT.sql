begin;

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

  insert into public.profiles (id, full_name, position_code, must_change_password, created_by)
  values (
    new.id, coalesce(nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''), new.email, 'ผู้ใช้ใหม่'),
    initial_position, true, creator
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

-- Reconcile accounts created by ERP that have never signed in and whose role
-- was not copied to the profile. Only trust server-managed Auth metadata.
update public.profiles as profile
set position_code = position.code
from auth.users as account
join public.positions as position on position.code = account.raw_app_meta_data ->> 'erp_initial_position'
where profile.id = account.id
  and account.last_sign_in_at is null
  and profile.position_code is null
  and profile.is_active;

-- Require onboarding for existing employee accounts with no recorded sign-in.
update public.profiles as profile
set must_change_password = true
from auth.users as account
where profile.id = account.id
  and account.last_sign_in_at is null
  and profile.is_active
  and not profile.must_change_password;

commit;
