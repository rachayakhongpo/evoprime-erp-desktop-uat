drop trigger employee_password_changed on auth.users;
drop function public.finish_employee_password_setup();
drop function public.update_my_full_name(text);

create or replace function public.real_position_code()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select profile.position_code
  from public.profiles as profile
  where profile.id = auth.uid()
    and profile.is_active
$$;

create or replace function public.create_profile_for_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), new.email, 'ผู้ใช้ใหม่'))
  on conflict (id) do nothing;
  return new;
end;
$$;

alter table public.profiles drop column must_change_password;
