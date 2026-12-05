drop function public.update_employee_access(uuid, text, text, text, text, boolean);

grant update on public.profiles to authenticated;

create policy profiles_update_by_executive on public.profiles
  for update to authenticated
  using (public.has_position('executive'))
  with check (public.has_position('executive'));

grant execute on function public.set_view_as_position(text) to authenticated;

create or replace function public.can_see_material_names()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'factory_manager')
     and not public.is_read_only_user()
$$;

create or replace function public.can_see_formula_percentages()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd') and not public.is_read_only_user()
$$;

create or replace function public.can_see_costs()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing') and not public.is_read_only_user()
$$;

create or replace function public.can_see_rd()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd') and not public.is_read_only_user()
$$;

create or replace function public.can_see_billing()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'finance', 'chief_accountant') and not public.is_read_only_user()
$$;

create or replace function public.can_see_sales_and_finance()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive') and not public.is_read_only_user()
$$;

create or replace function public.can_see_expense(target_source text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (public.can_see_billing() or (target_source = 'manual' and public.has_position('factory_manager')))
     and not public.is_read_only_user()
$$;

create or replace function public.guard_read_only_write()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not public.is_read_only_user() then
    return null;
  end if;
  if coalesce(current_setting('erp.view_as_change', true), '') = 'on'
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

create or replace function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.position_code = 'developer' then
    new.can_switch_role := true;
  elsif new.position_code is distinct from 'executive' then
    new.can_switch_role := false;
  end if;
  if not new.can_switch_role then
    new.view_as_position := null;
  elsif new.position_code is distinct from old.position_code then
    -- เปลี่ยนตำแหน่ง (เช่น ผู้บริหาร → ผู้พัฒนาระบบ) = เริ่มที่มุมมองตัวเองใหม่
    new.view_as_position := null;
  elsif new.view_as_position is distinct from old.view_as_position
        and coalesce(current_setting('erp.view_as_change', true), '') <> 'on' then
    raise exception 'เปลี่ยนมุมมองตำแหน่งผ่านเมนู "ดูในฐานะ…" เท่านั้น' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

create or replace function public.current_position_code()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
           when profile.position_code is null then null
           when profile.can_switch_role and profile.view_as_position is not null then profile.view_as_position
           else profile.position_code
         end
  from public.profiles as profile
  where profile.id = auth.uid()
    and profile.is_active
$$;

create or replace function public.assert_not_read_only_secret_report()
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if public.is_read_only_user() then
    raise exception 'รายงานนี้มีต้นทุนจริงหรือชื่อสารจริง — บัญชีผู้พัฒนาระบบดูไม่ได้'
      using errcode = 'insufficient_privilege', hint = 'read_only_user';
  end if;
end;
$$;

create or replace function public.assert_not_read_only_finance()
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if public.is_read_only_user() then
    raise exception 'ข้อมูลการเงินเป็นความลับ — ไม่แสดงสำหรับบัญชีผู้พัฒนาระบบ'
      using errcode = 'insufficient_privilege', hint = 'read_only_user';
  end if;
end;
$$;

create policy audit_log_hide_secrets_from_developer on public.audit_log as restrictive
  for select to authenticated
  using (not public.is_read_only_user() or table_name not in (select unnest(public.secret_audit_tables())));
create policy audit_log_archives_read_only on public.audit_log_archives as restrictive
  for select to authenticated
  using (not public.is_read_only_user());
create policy notifications_hide_finance_from_developer on public.notifications as restrictive
  for select to authenticated
  using (not public.is_read_only_user() or not public.is_finance_notification(event_type));
create policy notification_deliveries_hide_finance_from_developer on public.notification_deliveries as restrictive
  for select to authenticated
  using (not public.is_read_only_user()
         or exists (select 1 from public.notifications as notification
                    where notification.id = notification_deliveries.notification_id
                      and not public.is_finance_notification(notification.event_type)));
create policy storage_read_only_select on storage.objects as restrictive for select to authenticated
        using (not public.is_read_only_user() or bucket_id = 'erp-attachments')
    $policy$;

create or replace function public.write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  record_row jsonb := to_jsonb(coalesce(new, old));
  raw_id text := record_row ->> 'id';
  effective_position text := public.current_position_code();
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
    case when effective_position is distinct from public.real_position_code() then effective_position end
  );
  return coalesce(new, old);
end;
$$;
