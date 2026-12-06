-- =====================================================================
-- MIGRATIONS-33 — สิทธิ์นักพัฒนาและการลบข้อมูลหลัก
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบสิทธิ์นักพัฒนากับข้อมูล Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612271000_developer_workflow_access.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000')) <> 45 then
    raise exception 'ต้องรัน MIGRATIONS-32-commercial-documents-tax-id.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612271000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612271000_developer_workflow_access.sql
-- #####################################################################

-- Developers use the available application workflows with their own audit identity.
create or replace function public.is_read_only_user()
returns boolean
language sql stable security definer set search_path = ''
as $$ select false $$;

comment on function public.is_read_only_user() is 'Compatibility guard for the retired developer read-only mode.';

create or replace function public.has_position(variadic allowed_position_codes text[])
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(public.current_position_code() = any (allowed_position_codes), false)
      or (coalesce(array_length(allowed_position_codes, 1), 0) > 0
          and coalesce(public.real_position_code() = 'developer', false))
$$;

-- Keep the protected business tables behind their existing workflow RPCs.
create function public.delete_master_record(entity_key text, target_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  table_name text := case entity_key
    when 'customers' then 'customers'
    when 'suppliers' then 'suppliers'
    when 'materials' then 'materials'
    when 'material-groups' then 'material_groups'
    when 'skus' then 'skus'
    when 'production-rooms' then 'production_rooms'
    when 'storage-locations' then 'storage_locations'
  end;
  existing_id uuid;
  deleted integer;
begin
  if public.real_position_code() is distinct from 'developer' then
    raise exception 'เฉพาะผู้พัฒนาระบบจึงจะลบข้อมูลหลักได้' using errcode = 'insufficient_privilege';
  end if;
  if table_name is null or target_id is null then
    raise exception 'ไม่พบประเภทข้อมูลที่ลบได้' using errcode = 'invalid_parameter_value';
  end if;

  execute format('select id from public.%I where id = $1 for update', table_name)
    into existing_id using target_id;
  if existing_id is null then
    return false;
  end if;

  -- These records are part of the master record, rather than historical transactions.
  if entity_key = 'materials' then
    delete from public.material_secrets where material_id = target_id;
  elsif entity_key = 'customers' then
    delete from public.customer_finance_terms where customer_id = target_id;
  elsif entity_key = 'skus' then
    delete from public.sku_packaging_levels where sku_id = target_id;
  end if;

  execute format('delete from public.%I where id = $1', table_name) using target_id;
  get diagnostics deleted = row_count;
  return deleted = 1;
exception
  when foreign_key_violation then
    raise exception 'รายการนี้ถูกใช้งานอยู่ ให้ปิดใช้งานเพื่อเก็บประวัติ' using errcode = 'foreign_key_violation';
end;
$$;

revoke all on function public.delete_master_record(text, uuid) from public, anon;
grant execute on function public.delete_master_record(text, uuid) to authenticated;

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
  ('202612271000', 'developer_workflow_access')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612271000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
