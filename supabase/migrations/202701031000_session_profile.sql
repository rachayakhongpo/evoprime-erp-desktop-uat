-- Read only the signed-in account, including its disabled and first-login flags.
create function public.get_session_profile()
returns table (
  id uuid,
  full_name text,
  nickname text,
  position_code text,
  is_active boolean,
  must_change_password boolean
)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.full_name, p.nickname, p.position_code, p.is_active, p.must_change_password
  from public.profiles as p
  where p.id = (select auth.uid())
$$;

revoke all on function public.get_session_profile() from public, anon, authenticated;
grant execute on function public.get_session_profile() to authenticated;
notify pgrst, 'reload schema';
