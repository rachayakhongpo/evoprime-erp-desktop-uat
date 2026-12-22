-- =====================================================================
-- MIGRATIONS-39 — ใช้สิทธิ์ทุกฝ่ายที่บัญชีได้รับพร้อมกัน
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql → MIGRATIONS-38-staff-secondary-positions.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบบัญชีฝ่ายขายและจัดซื้อร่วมกันใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701021000_combined_staff_access.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000', '202701011000')) <> 51 then
    raise exception 'ต้องรัน MIGRATIONS-38-staff-secondary-positions.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701021000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701021000_combined_staff_access.sql
-- #####################################################################

-- Retain the primary identity and grant business access through all assigned positions.
create function public.staff_business_positions()
returns table(position_code text)
language sql stable security definer set search_path = ''
as $$
  select case when root.code = 'developer' then 'executive' else root.code end
  from (select public.real_position_code() as code) root where root.code is not null
  union
  select grant_row.position_code from public.staff_secondary_positions grant_row
  where grant_row.employee_id = auth.uid()
    and public.real_position_code() not in ('developer')
$$;
revoke all on function public.staff_business_positions() from public,anon,authenticated;

create or replace function public.current_position_code()
returns text language sql stable security definer set search_path = ''
as $$
  select case public.real_position_code()
    when 'developer' then 'executive'
    else public.real_position_code()
  end
$$;

create or replace function public.has_position(variadic allowed_position_codes text[])
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from public.staff_business_positions() business
                where business.position_code = any(allowed_position_codes))
    or (coalesce(array_length(allowed_position_codes, 1), 0) > 0
        and coalesce(public.real_position_code() = 'developer', false))
$$;

revoke execute on function public.switch_staff_position(text) from public,anon,authenticated;
do $$
begin
  if to_regclass('public.uat_role_menu_settings') is not null then
    execute 'alter policy read_effective_role_menu_settings on public.uat_role_menu_settings using (public.has_position(position_code))';
  end if;
  if to_regprocedure('public.uat_master_permission(text,text)') is not null then
    execute $policy$
      create or replace function public.uat_master_permission(resource_name text, operation text)
      returns boolean language sql stable security definer set search_path = ''
      as $access$
        select case when public.real_position_code() = 'developer' then true else exists (
          select 1 from public.staff_business_positions() as pos
          left join public.uat_role_master_permissions as rule
            on rule.position_code = pos.position_code and rule.resource = resource_name
          where (operation <> 'view' or resource_name <> 'suppliers'
            or pos.position_code in ('executive','rd','purchasing','warehouse','qc','planner',
                                     'factory_manager','finance','chief_accountant'))
            and (operation = 'view' or pos.position_code = any(case resource_name
            when 'customers' then array['executive','sales','planner','finance','chief_accountant']
            when 'suppliers' then array['executive','purchasing','finance','chief_accountant','factory_manager']
            when 'skus' then array['executive','sales','planner']
            when 'company_profile' then array['executive']
            else array[pos.position_code] end))
            and coalesce(rule.can_view,true)
            and case operation when 'view' then true
              when 'add' then coalesce(rule.can_add,true)
              when 'edit' then coalesce(rule.can_edit,true) else false end
        ) end
      $access$
    $policy$;
  end if;
end;
$$;

-- A multi-department employee can perform each eligible R&D step.
-- A signature on a given production plan still requires a distinct employee.
create function public.rd_handoff_actor(action text, stage text default null)
returns text language sql stable security definer set search_path = ''
as $$
  select p.position_code from public.staff_business_positions() p
  where p.position_code = any(case
    when action in ('executive_approve','requirement_decide') or
      (action = 'revise' and stage = 'executive_review') then array['executive']
    when action in ('plan','start') then array['production','planner','factory_manager']
    when action in ('plan_approve','plan_revise') then array['production','planner','factory_manager','rd','executive']
    when action in ('stock_ready','shortage','received') then array['warehouse']
    when action = 'ordered' then array['purchasing']
    else array['rd','executive'] end)
  order by (p.position_code = public.real_position_code()) desc,
    p.position_code limit 1
$$;
revoke all on function public.rd_handoff_actor(text,text) from public,anon,authenticated;

do $$
declare body text;
begin
  body := pg_get_functiondef('public.advance_rd_handoff_core(uuid,text,text,uuid,date,integer,text)'::regprocedure);
  body := replace(body, 'actor text := public.current_position_code();', 'actor text;');
  body := replace(body, 'if flow.project_id is null or project.status = ''closed'' then',
    'actor := case when public.real_position_code() = ''developer'' then ''developer'' else public.rd_handoff_actor(operation, flow.stage) end;
     if flow.project_id is null or project.status = ''closed'' then');
  body := replace(body, 'and e.actor_role = actor) then',
    'and (e.actor_role = actor or e.actor_id = auth.uid())) then');
  execute body;
end;
$$;

create or replace function public.check_rd_action_permission(action_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare allowed boolean;
begin
  if public.real_position_code() is distinct from 'developer'
     and to_regclass('public.uat_role_menu_settings') is not null then
    execute 'select (rules -> ''/rd-actions'' ->> $1)::boolean from public.uat_role_menu_settings where position_code = $2'
    into allowed using action_key, public.rd_handoff_actor(action_key);
    if allowed is false then
      raise exception 'บัญชีนี้ไม่มีสิทธิ์ทำรายการ R&D นี้' using errcode = 'insufficient_privilege';
    end if;
  end if;
end;
$$;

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
  ('202701021000', 'combined_staff_access')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701021000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
