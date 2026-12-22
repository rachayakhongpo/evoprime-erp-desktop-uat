do $$
begin
  if to_regclass('public.uat_role_menu_settings') is not null then
    execute 'drop policy if exists read_effective_role_menu_settings on public.uat_role_menu_settings';
  end if;
  if to_regprocedure('public.uat_master_permission(text,text)') is not null then
    execute replace(pg_get_functiondef('public.uat_master_permission(text,text)'::regprocedure),
      'rule.position_code = public.current_position_code()', 'rule.position_code = public.real_position_code()');
  end if;
end;
$$;
drop trigger staff_position_changes_clear_grants on public.profiles;
drop function public.clear_staff_roles_on_position_change();
drop function public.save_staff_secondary_positions(uuid,text[]);
drop function public.switch_staff_position(text);
-- Suite 30. Keep real identities and give developers the executive read scope.
create or replace function public.current_position_code()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case public.real_position_code()
    when 'developer' then 'executive'
    else public.real_position_code()
  end
$$;

comment on function public.current_position_code() is
  'Effective business access. Developer reads use executive scope. Real role is available through real_position_code().';

create or replace function public.check_rd_action_permission(action_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  allowed boolean;
begin
  if public.real_position_code() is distinct from 'developer'
     and to_regclass('public.uat_role_menu_settings') is not null then
    execute 'select (rules -> ''/rd-actions'' ->> $1)::boolean from public.uat_role_menu_settings where position_code = $2'
    into allowed using action_key, public.real_position_code();
    if allowed is false then
      raise exception 'บัญชีนี้ไม่มีสิทธิ์ทำรายการ R&D นี้' using errcode = 'insufficient_privilege';
    end if;
  end if;
end;
$$;
create or replace function public.write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  record_row jsonb := to_jsonb(coalesce(new, old));
  raw_id text := record_row ->> 'id';
begin
  insert into public.audit_log (
    table_name, record_id, record_key, action, old_data, new_data, changed_by, device, ip_address, acting_as_position
  )
  values (
    tg_table_name,
    case when raw_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raw_id::uuid end,
    case when raw_id is null or raw_id !~* '^[0-9a-f]{8}-' then
      coalesce(raw_id, record_row ->> 'event_type', record_row ->> 'line_group_ref', record_row ->> 'code') end,
    lower(tg_op),
    case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
    case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end,
    auth.uid(),
    public.request_header('user-agent'),
    split_part(coalesce(public.request_header('x-forwarded-for'), public.request_header('x-real-ip'), ''), ',', 1),
    null
  );
  return coalesce(new, old);
end;
$$;
drop table public.staff_active_position;
drop table public.staff_secondary_positions;
