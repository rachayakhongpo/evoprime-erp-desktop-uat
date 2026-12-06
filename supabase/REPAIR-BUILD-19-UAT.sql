begin;
create or replace function public.recovery_account_exists(candidate_email text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from auth.users as account
    where lower(account.email) = lower(btrim(candidate_email))
  )
$$;
revoke all on function public.recovery_account_exists(text) from public, anon, authenticated;
grant execute on function public.recovery_account_exists(text) to service_role;
commit;
