-- ถอย migration 33: สลับมุมมองตำแหน่ง + Dashboard ต่อฝ่าย
-- คำเตือน: สิทธิ์สลับมุมมองของทุกบัญชีหาย (ทุกคนกลับเป็นตำแหน่งจริง) · คอลัมน์ "ในฐานะ" ใน audit log หาย
--          (แถว audit ยังอยู่ครบ ผู้ทำจริงยังอยู่ใน changed_by)
begin;
drop function if exists public.department_dashboard(text, date, date);
drop function if exists public.dashboard_overview(date, date);
drop function if exists public.dashboard_rd(date, date);
drop function if exists public.dashboard_finance(date, date);
drop function if exists public.dashboard_packing(date, date);
drop function if exists public.dashboard_production(date, date);
drop function if exists public.dashboard_qc(date, date);
drop function if exists public.dashboard_warehouse(date, date);
drop function if exists public.dashboard_purchasing(date, date);
drop function if exists public.dashboard_planning(date, date);
drop function if exists public.dashboard_rows(jsonb);
drop function if exists public.thai_today();

-- หน้า audit แบบเดิม (ชุด 18)
drop view if exists public.v_audit_log;
create view public.v_audit_log
with (security_invoker = true)
as
select
  log.id, log.table_name, log.record_id, log.record_key, log.action, log.old_data, log.new_data,
  log.changed_by, log.changed_at, log.device, log.ip_address,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as changed_by_name,
  actor.position_code as changed_by_position,
  coalesce(log.new_data, log.old_data) ->> 'document_number' as document_number,
  concat_ws(' ', log.record_id::text, log.record_key, coalesce(log.new_data, log.old_data)::text) as search_text
from public.audit_log as log
left join public.profiles as actor on actor.id = log.changed_by;

-- เขียน audit แบบเดิม (ชุด 18)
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
  insert into public.audit_log (table_name, record_id, record_key, action, old_data, new_data, changed_by, device, ip_address)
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
    split_part(coalesce(public.request_header('x-forwarded-for'), public.request_header('x-real-ip'), ''), ',', 1)
  );
  return coalesce(new, old);
end;
$$;
-- ถอดคอลัมน์ไม่ทำให้ trigger ป้องกันแถวทำงาน (ไม่ใช่การ update แถว)
alter table public.audit_log drop column if exists acting_as_position;

-- ตำแหน่งแบบเดิม (ชุด 1): ไม่มีการสลับมุมมอง
create or replace function public.current_position_code()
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
comment on function public.current_position_code() is 'ตำแหน่งของผู้ใช้ที่ login อยู่ (null ถ้าไม่มีสิทธิ์)';
drop function if exists public.set_view_as_position(text);
drop trigger if exists profiles_guard_view_as_position on public.profiles;
drop function if exists public.guard_view_as_position();
drop function if exists public.real_position_code();
alter table public.profiles drop column if exists view_as_position;
alter table public.profiles drop column if exists can_switch_role;
delete from supabase_migrations.schema_migrations where version = '202612141000';
commit;
