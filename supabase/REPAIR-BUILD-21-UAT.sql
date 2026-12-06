begin;

create table if not exists public.uat_role_menu_settings (
  position_code text primary key references public.positions(code),
  rules jsonb not null check (jsonb_typeof(rules) = 'object')
);
alter table public.uat_role_menu_settings enable row level security;
revoke all on public.uat_role_menu_settings from public, anon, authenticated;
grant select, insert, update on public.uat_role_menu_settings to authenticated;
drop policy if exists read_role_menu_settings on public.uat_role_menu_settings;
create policy read_role_menu_settings on public.uat_role_menu_settings for select to authenticated
  using (position_code = public.real_position_code() or public.real_position_code() = 'developer');
drop policy if exists developer_role_menu_settings on public.uat_role_menu_settings;
create policy developer_role_menu_settings on public.uat_role_menu_settings for all to authenticated
  using (public.real_position_code() = 'developer')
  with check (public.real_position_code() = 'developer' and position_code <> 'developer');

create or replace function public.save_uat_role_menu(target_position text, menu_rules jsonb, master_rules jsonb)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  perform public.save_uat_master_permissions(target_position, master_rules);
  insert into public.uat_role_menu_settings(position_code, rules)
    values (target_position, menu_rules)
    on conflict (position_code) do update set rules = excluded.rules;
end;
$$;
revoke all on function public.save_uat_role_menu(text,jsonb,jsonb) from public, anon;
grant execute on function public.save_uat_role_menu(text,jsonb,jsonb) to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('quote-signatures', 'quote-signatures', false, 2097152, array['image/png','image/webp'])
on conflict (id) do nothing;

create table if not exists public.employee_quote_signatures (
  employee_id uuid primary key references public.profiles(id) on delete cascade,
  object_path text not null,
  check (object_path like employee_id::text || '/%')
);
alter table public.employee_quote_signatures enable row level security;
revoke all on public.employee_quote_signatures from public, anon, authenticated;
grant select, insert, update on public.employee_quote_signatures to authenticated;
drop policy if exists read_quote_signatures on public.employee_quote_signatures;
create policy read_quote_signatures on public.employee_quote_signatures for select to authenticated
  using (public.is_active_staff() and (
    employee_id = auth.uid() or exists (
      select 1 from public.quotations q where q.created_by = employee_id
    )
  ));
drop policy if exists save_own_quote_signature on public.employee_quote_signatures;
create policy save_own_quote_signature on public.employee_quote_signatures for all to authenticated
  using (public.is_active_staff() and employee_id = auth.uid())
  with check (public.is_active_staff() and employee_id = auth.uid());
drop policy if exists upload_own_quote_signature on storage.objects;
create policy upload_own_quote_signature on storage.objects for insert to authenticated
  with check (bucket_id = 'quote-signatures' and public.is_active_staff()
    and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists read_used_quote_signature on storage.objects;
create policy read_used_quote_signature on storage.objects for select to authenticated
  using (bucket_id = 'quote-signatures' and exists (
    select 1 from public.employee_quote_signatures signature where signature.object_path = name
  ));

create or replace function public.save_my_quote_signature(path text)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  insert into public.employee_quote_signatures(employee_id, object_path)
  values(auth.uid(), path)
  on conflict (employee_id) do update set object_path = excluded.object_path;
end;
$$;
revoke all on function public.save_my_quote_signature(text) from public, anon;
grant execute on function public.save_my_quote_signature(text) to authenticated;

commit;
