-- =====================================================================
-- MIGRATIONS-35 — เพิ่มสาร RM พร้อม Supplier และราคาต่อหน่วย
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบสร้างสาร RM พร้อม Supplier และราคาต่อหน่วยใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612291000_rm_supplier_price.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000')) <> 47 then
    raise exception 'ต้องรัน MIGRATIONS-34-quotation-approval-workflow.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612291000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612291000_rm_supplier_price.sql
-- #####################################################################

create function public.create_rm_with_supplier_price(
  material_name text,
  unit text,
  group_id uuid,
  secret_notes text,
  reorder_point numeric,
  supplier_id uuid,
  unit_price numeric
)
returns public.materials
language plpgsql
security invoker
set search_path = ''
as $$
declare
  saved public.materials;
begin
  if unit_price is null or unit_price < 0 or unit_price::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'กรุณาระบุราคาต่อหน่วยตั้งแต่ 0 บาท' using errcode = 'check_violation';
  end if;

  if not exists (
    select 1 from public.suppliers s
    where s.id = create_rm_with_supplier_price.supplier_id and s.is_active
  ) then
    raise exception 'กรุณาเลือก Supplier ที่ใช้งานอยู่' using errcode = 'check_violation';
  end if;

  saved := public.create_material(material_name, 'raw_material', unit, group_id, secret_notes);
  if reorder_point is not null then
    update public.materials m
    set reorder_point = create_rm_with_supplier_price.reorder_point
    where m.id = saved.id
    returning m.* into saved;
    if not found then
      raise exception 'ไม่มีสิทธิ์บันทึกจุดสั่งซื้อ' using errcode = 'insufficient_privilege';
    end if;
  end if;

  insert into public.material_suppliers (material_id, supplier_id, is_preferred)
  values (saved.id, supplier_id, true);

  insert into public.material_prices (material_id, supplier_id, price_type, unit_price)
  values (saved.id, supplier_id, 'standard', unit_price);
  return saved;
end;
$$;

revoke all on function public.create_rm_with_supplier_price(text, text, uuid, text, numeric, uuid, numeric)
from public, anon;
grant execute on function public.create_rm_with_supplier_price(text, text, uuid, text, numeric, uuid, numeric)
to authenticated;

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
  ('202612291000', 'rm_supplier_price')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612291000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
