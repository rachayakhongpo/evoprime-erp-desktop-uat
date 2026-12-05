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

revoke execute on function public.set_view_as_position(text) from public, anon, authenticated;

create or replace function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.can_switch_role := false;
  new.view_as_position := null;
  return new;
end;
$$;

alter table public.profiles disable trigger profiles_read_only_guard;
update public.profiles
set can_switch_role = false, view_as_position = null
where can_switch_role or view_as_position is not null;
alter table public.profiles enable trigger profiles_read_only_guard;

drop policy profiles_update_by_executive on public.profiles;
revoke update on public.profiles from public, anon, authenticated;

create or replace function public.guard_read_only_write()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not public.is_read_only_user() then
    return null;
  end if;
  if coalesce(current_setting('erp.employee_access_change', true), '') = 'on'
     and tg_table_schema = 'public'
     and tg_table_name in ('profiles', 'audit_log') then
    return null;
  end if;
  if coalesce(current_setting('erp.read_only_log', true), '') = 'on'
     and tg_table_name in ('read_only_denials', 'audit_log') then
    return null;
  end if;
  -- จดลง log ของเซิร์ฟเวอร์ (แถวใน read_only_denials จะหายไปกับ transaction ที่ล้ม — หน้าเว็บจดแยกอีกครั้ง)
  raise log 'read-only denied: user=% table=% op=%', auth.uid(), tg_table_name, tg_op;
  raise exception '%', public.read_only_message()
    using errcode = 'insufficient_privilege', hint = 'read_only_user';
end;
$$;


create function public.update_employee_access(
  target_user_id uuid,
  employee_full_name text,
  employee_nickname text,
  employee_phone text,
  employee_position text,
  employee_active boolean
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  employee public.profiles%rowtype;
begin
  if public.real_position_code() is distinct from 'developer' then
    raise exception 'เฉพาะผู้พัฒนาระบบจึงจะจัดการสิทธิ์ได้' using errcode = 'insufficient_privilege';
  end if;

  if nullif(btrim(employee_full_name), '') is null or employee_active is null then
    raise exception 'กรุณากรอกชื่อพนักงานและระบุสถานะบัญชี' using errcode = 'invalid_parameter_value';
  end if;

  select * into strict employee
  from public.profiles
  where id = target_user_id
  for update;

  if (employee.id = auth.uid()
      or employee.position_code in ('executive', 'developer')
      or employee_position in ('executive', 'developer'))
     and (employee.position_code is distinct from employee_position
          or employee.is_active is distinct from employee_active) then
    raise exception 'เปลี่ยนสิทธิ์ของบัญชีผู้ดูแลระบบผ่าน Supabase' using errcode = 'insufficient_privilege';
  end if;

  perform set_config('erp.employee_access_change', 'on', true);
  update public.profiles
  set full_name = btrim(employee_full_name),
      nickname = nullif(btrim(employee_nickname), ''),
      phone = nullif(btrim(employee_phone), ''),
      position_code = employee_position,
      is_active = employee_active
  where id = employee.id;
  perform set_config('erp.employee_access_change', 'off', true);

  return employee.id;
end;
$$;

revoke all on function public.update_employee_access(uuid, text, text, text, text, boolean)
  from public, anon, authenticated;
grant execute on function public.update_employee_access(uuid, text, text, text, text, boolean)
  to authenticated;

create or replace function public.can_see_material_names()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'factory_manager')
$$;

create or replace function public.can_see_formula_percentages()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd')
$$;

create or replace function public.can_see_costs()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing')
$$;

create or replace function public.can_see_rd()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd')
$$;

create or replace function public.can_see_billing()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'finance', 'chief_accountant')
$$;

create or replace function public.can_see_sales_and_finance()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive')
$$;

create or replace function public.can_see_expense(target_source text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (public.can_see_billing() or (target_source = 'manual' and public.has_position('factory_manager')))
$$;

drop policy if exists audit_log_hide_secrets_from_developer on public.audit_log;
drop policy if exists audit_log_archives_read_only on public.audit_log_archives;
drop policy if exists notifications_hide_finance_from_developer on public.notifications;
drop policy if exists notification_deliveries_hide_finance_from_developer on public.notification_deliveries;
drop policy if exists storage_read_only_select on storage.objects;
-- Retained for the report RPCs created by the earlier migrations.
create or replace function public.assert_not_read_only_secret_report()
returns void
language sql
stable
set search_path = ''
as $$ select null::void $$;

-- Retained for the report RPCs created by the earlier migrations.
create or replace function public.assert_not_read_only_finance()
returns void
language sql
stable
set search_path = ''
as $$ select null::void $$;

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
