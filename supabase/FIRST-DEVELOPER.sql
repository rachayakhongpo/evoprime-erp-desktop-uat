-- Run manually in the EVO Prime Sandbox SQL Editor after creating the Auth user.
-- Replace the email below with the exact email from Authentication > Users.
do $$
declare
  developer_email constant text := 'your-developer-email@example.com';
  account_id uuid;
begin
  select u.id into strict account_id
  from auth.users as u
  where lower(u.email) = lower(developer_email)
    and u.email_confirmed_at is not null;

  insert into public.profiles (id, full_name, position_code, is_active)
  values (account_id, developer_email, 'developer', true)
  on conflict (id) do update
    set position_code = 'developer', is_active = true;

  raise notice 'กำหนดบทบาทผู้พัฒนาระบบให้ % แล้ว', developer_email;
exception
  when no_data_found then
    raise exception 'ไม่พบบัญชีที่ยืนยันอีเมลแล้ว กรุณาตรวจ Authentication > Users';
end;
$$;
