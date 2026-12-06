drop function public.delete_master_record(text, uuid);

create or replace function public.is_read_only_user()
returns boolean
language sql stable security definer set search_path = ''
as $$ select coalesce(public.real_position_code() = 'developer', false) $$;

comment on function public.is_read_only_user() is 'Returns true for active developers in read-only mode.';

create or replace function public.has_position(variadic allowed_position_codes text[])
returns boolean
language sql stable security definer set search_path = ''
as $$ select coalesce(public.current_position_code() = any (allowed_position_codes), false) $$;
