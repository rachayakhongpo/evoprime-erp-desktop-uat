-- =====================================================================
-- MIGRATIONS-38 — ตำแหน่งเสริมรายบุคคล
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบกำหนดและสลับตำแหน่งเสริมใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701011000_staff_secondary_positions.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000')) <> 50 then
    raise exception 'ต้องรัน MIGRATIONS-37-rd-requirements-trials.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701011000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701011000_staff_secondary_positions.sql
-- #####################################################################

create table public.staff_secondary_positions (
  employee_id uuid not null references public.profiles(id) on delete cascade,
  position_code text not null references public.positions(code)
    check (position_code not in ('executive','developer')),
  primary key (employee_id, position_code)
);
create table public.staff_active_position (
  employee_id uuid primary key references public.profiles(id) on delete cascade,
  position_code text not null,
  foreign key (employee_id, position_code)
    references public.staff_secondary_positions(employee_id, position_code) on delete cascade
);
alter table public.staff_secondary_positions enable row level security;
alter table public.staff_active_position enable row level security;
revoke all on public.staff_secondary_positions, public.staff_active_position from public, anon, authenticated;
grant select on public.staff_secondary_positions, public.staff_active_position to authenticated;
create policy staff_secondary_positions_read on public.staff_secondary_positions for select to authenticated
using (employee_id = auth.uid() or public.real_position_code() = 'developer');
create policy staff_active_position_read on public.staff_active_position for select to authenticated
using (employee_id = auth.uid());

create or replace function public.current_position_code()
returns text language sql stable security definer set search_path = ''
as $$
  select case when base_role.code = 'developer' then 'executive'
    when base_role.code is null then null
    else coalesce(
      (select p.position_code from public.staff_active_position p where p.employee_id = auth.uid()),
      base_role.code)
    end
  from (select public.real_position_code() as code) as base_role
$$;

create function public.save_staff_secondary_positions(target_employee uuid, positions text[])
returns void language plpgsql security definer set search_path = '' as $$
declare
  employee public.profiles;
begin
  if public.real_position_code() is distinct from 'developer' then
    raise exception 'เฉพาะผู้พัฒนาระบบที่ตั้งสิทธิ์รายบุคคลได้' using errcode = 'insufficient_privilege';
  end if;
  select * into employee from public.profiles where id = target_employee for update;
  if employee.position_code is null or employee.position_code = 'developer' or not employee.is_active then
    raise exception 'เลือกบัญชีพนักงานที่เปิดใช้งานและมีตำแหน่งหลัก';
  end if;
  if positions is null or exists (
    select 1 from unnest(positions) as code(value)
    where code.value is null or code.value in ('developer','executive',employee.position_code)
      or not exists (select 1 from public.positions p where p.code = code.value)
  ) then raise exception 'ตำแหน่งเสริมไม่ถูกต้อง'; end if;
  delete from public.staff_secondary_positions p
    where p.employee_id = target_employee and not (p.position_code = any(positions));
  insert into public.staff_secondary_positions(employee_id, position_code)
    select target_employee, code.value from unnest(positions) as code(value)
    on conflict do nothing;
end;
$$;

create function public.switch_staff_position(target_position text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  employee uuid := auth.uid();
  primary_position text;
begin
  perform 1 from public.profiles where id = employee for update;
  primary_position := public.real_position_code();
  if primary_position is null or primary_position = 'developer' or target_position is null then
    raise exception 'บัญชีนี้สลับตำแหน่งไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if target_position = primary_position then
    delete from public.staff_active_position p where p.employee_id = employee;
  else
    perform 1 from public.staff_secondary_positions p
      where p.employee_id = employee and p.position_code = target_position for key share;
    if not found then
      raise exception 'บัญชีนี้ไม่ได้รับตำแหน่งที่เลือก' using errcode = 'insufficient_privilege';
    end if;
    insert into public.staff_active_position(employee_id, position_code)
    values(employee, target_position)
    on conflict(employee_id) do update set position_code = excluded.position_code;
  end if;
end;
$$;
revoke all on function public.save_staff_secondary_positions(uuid,text[]), public.switch_staff_position(text) from public, anon;
grant execute on function public.save_staff_secondary_positions(uuid,text[]), public.switch_staff_position(text) to authenticated;

create function public.clear_staff_roles_on_position_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.position_code is distinct from old.position_code or (old.is_active and not new.is_active) then
    delete from public.staff_secondary_positions where employee_id = new.id;
  end if;
  return new;
end;
$$;
revoke all on function public.clear_staff_roles_on_position_change() from public, anon, authenticated;
create trigger staff_position_changes_clear_grants after update of position_code, is_active on public.profiles
for each row execute function public.clear_staff_roles_on_position_change();

do $$
begin
  if to_regclass('public.uat_role_menu_settings') is not null then
    execute 'create policy read_effective_role_menu_settings on public.uat_role_menu_settings for select to authenticated using (position_code = public.current_position_code())';
  end if;
  if to_regprocedure('public.uat_master_permission(text,text)') is not null then
    execute replace(pg_get_functiondef('public.uat_master_permission(text,text)'::regprocedure),
      'rule.position_code = public.real_position_code()', 'rule.position_code = public.current_position_code()');
  end if;
end;
$$;

create or replace function public.check_rd_action_permission(action_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  allowed boolean;
begin
  if public.real_position_code() is distinct from 'developer'
     and to_regclass('public.uat_role_menu_settings') is not null then
    execute 'select (rules -> ''/rd-actions'' ->> $1)::boolean from public.uat_role_menu_settings where position_code = $2'
    into allowed using action_key, public.current_position_code();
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
    case when public.real_position_code() <> 'developer'
      and public.current_position_code() is distinct from public.real_position_code()
      then public.current_position_code() end
  );
  return coalesce(new, old);
end;
$$;
create trigger staff_secondary_positions_audit after insert or delete on public.staff_secondary_positions
for each row execute function public.write_audit_log();

-- #####################################################################
-- บันทึกว่ารัน migration ไหนไปแล้ว (รูปแบบเดียวกับ Supabase CLI)
-- #####################################################################

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);
insert into supabase_migrations.schema_migrations (version, name) values
  ('202701011000', 'staff_secondary_positions')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701011000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
