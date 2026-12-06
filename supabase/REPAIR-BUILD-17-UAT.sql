-- Run once in the EVO PRIME Sandbox SQL editor.
begin;

-- Restore the singleton without overwriting existing company settings.
insert into public.company_profile (singleton, name)
values (true, '')
on conflict (singleton) do nothing;

drop policy if exists company_profile_select on public.company_profile;
create policy company_profile_select on public.company_profile
  for select to authenticated using (public.is_active_staff());

drop policy if exists company_profile_update on public.company_profile;
create policy company_profile_update on public.company_profile
  for update to authenticated
  using (public.is_active_staff() and public.has_position('executive'))
  with check (public.is_active_staff() and public.has_position('executive'));

-- Only the CAPTCHA-protected Edge Function can call this lookup.
create or replace function public.recovery_account_exists(candidate_email text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from auth.users as account
    join public.profiles as profile on profile.id = account.id
    where lower(account.email) = lower(btrim(candidate_email))
  )
$$;
revoke all on function public.recovery_account_exists(text) from public, anon, authenticated;
grant execute on function public.recovery_account_exists(text) to service_role;

commit;
