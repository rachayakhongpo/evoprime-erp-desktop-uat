alter table public.profiles add column must_change_password boolean not null default false;

create or replace function public.real_position_code()
returns text
language sql stable security definer set search_path = ''
as $$
  select profile.position_code
  from public.profiles as profile
  where profile.id = auth.uid()
    and profile.is_active
    and not profile.must_change_password
$$;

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
    if initial_position in ('executive', 'developer') or not exists (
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
    initial_position, initial_position is not null, creator
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create function public.finish_employee_password_setup()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.profiles set must_change_password = false
  where id = new.id and must_change_password;
  return new;
end;
$$;

revoke all on function public.finish_employee_password_setup() from public, anon, authenticated;

create trigger employee_password_changed
after update of encrypted_password on auth.users
for each row
when (new.encrypted_password is not null and new.encrypted_password is distinct from old.encrypted_password)
execute function public.finish_employee_password_setup();

create function public.update_my_full_name(new_full_name text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  cleaned text := btrim(new_full_name);
begin
  if not public.is_active_staff() then
    raise exception 'บัญชียังไม่พร้อมใช้งาน' using errcode = 'insufficient_privilege';
  end if;
  if cleaned is null or char_length(cleaned) not between 1 and 150 then
    raise exception 'กรุณากรอกชื่อ–นามสกุลไม่เกิน 150 ตัวอักษร' using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.employee_access_change', 'on', true);
  update public.profiles set full_name = cleaned
  where id = auth.uid() and is_active and not must_change_password
  returning full_name into cleaned;
  perform set_config('erp.employee_access_change', 'off', true);
  return cleaned;
end;
$$;

revoke all on function public.update_my_full_name(text) from public, anon, authenticated;
grant execute on function public.update_my_full_name(text) to authenticated;
