-- =====================================================================
-- MIGRATIONS-32 — ใบเสนอราคา / PI และเลขประจำตัวผู้เสียภาษี 13 หลัก
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบสร้าง QT และ PI และตรวจเลขผู้เสียภาษีจากหน้าลูกค้า
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612261000_commercial_documents_tax_id.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000')) <> 44 then
    raise exception 'ต้องรัน MIGRATIONS-31-employee-credentials.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612261000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612261000_commercial_documents_tax_id.sql
-- #####################################################################

-- Validate changes without rewriting historical identification numbers.
create function public.check_tax_id_13()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.tax_id is not distinct from old.tax_id then
    return new;
  end if;
  if new.tax_id is not null and new.tax_id !~ '^[0-9]{13}$' then
    raise exception 'เลขประจำตัวผู้เสียภาษีต้องเป็นตัวเลข 13 หลัก'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger customers_tax_id_13 before insert or update of tax_id on public.customers
  for each row execute function public.check_tax_id_13();
create trigger suppliers_tax_id_13 before insert or update of tax_id on public.suppliers
  for each row execute function public.check_tax_id_13();
create trigger company_profile_tax_id_13 before insert or update of tax_id on public.company_profile
  for each row execute function public.check_tax_id_13();

insert into public.document_types (code, name_th, prefix)
values ('proforma_invoice', 'Pro Forma Invoice', 'PI') on conflict (code) do nothing;

create function public.assign_quotation_document_number()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.document_number := public.next_document_number(
      case when current_setting('erp.sales_document_kind', true) = 'pi'
           then 'proforma_invoice' else 'quotation' end
    );
  elsif new.document_number is distinct from old.document_number then
    raise exception 'ห้ามแก้เลขเอกสาร' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

revoke all on function public.assign_quotation_document_number() from public, anon, authenticated;
drop trigger quotations_assign_number on public.quotations;
create trigger quotations_assign_number before insert or update on public.quotations
  for each row execute function public.assign_quotation_document_number();

-- Delegate pricing, draft locking, line validation and auditing to the existing save RPC.
create function public.save_sales_document(
  document_kind text,
  target_quotation_id uuid,
  customer_id uuid,
  valid_until date,
  items jsonb,
  requested_delivery_date date,
  vat_percent numeric,
  payment_terms text,
  notes text
)
returns public.quotations
language plpgsql
set search_path = ''
as $$
declare
  saved public.quotations;
  previous_kind text := current_setting('erp.sales_document_kind', true);
begin
  if document_kind is null or document_kind not in ('qt', 'pi') then
    raise exception 'เลือกประเภทเอกสาร QT หรือ PI' using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.sales_document_kind', document_kind, true);
  saved := public.save_quotation(
    target_quotation_id, customer_id, valid_until, items, requested_delivery_date,
    case when public.can_see_billing() then vat_percent else 7 end,
    case when public.can_see_billing() then payment_terms end, notes
  );
  perform set_config('erp.sales_document_kind', coalesce(previous_kind, ''), true);
  return saved;
end;
$$;

revoke all on function public.save_sales_document(text, uuid, uuid, date, jsonb, date, numeric, text, text)
  from public, anon;
grant execute on function public.save_sales_document(text, uuid, uuid, date, jsonb, date, numeric, text, text)
  to authenticated;

create or replace function public.copy_quotation(target_quotation_id uuid)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  source public.quotations;
begin
  perform public.require_quotation_draft_position();
  select * into source from public.quotations where id = target_quotation_id;
  if source.id is null then
    raise exception 'ไม่พบใบเสนอราคา' using errcode = 'no_data_found';
  end if;
  return public.save_sales_document(
    case when source.document_number like 'PI-%' then 'pi' else 'qt' end,
    null, source.customer_id, (now() at time zone 'Asia/Bangkok')::date + 30,
    (select jsonb_agg(jsonb_build_object('sku_id', item.sku_id, 'quantity', item.quantity, 'packaging_level', item.packaging_level,
                                         'unit_price', item.unit_price, 'notes', item.notes) order by item.sort_order)
     from public.quotation_items as item where item.quotation_id = source.id),
    case when source.requested_delivery_date >= (now() at time zone 'Asia/Bangkok')::date then source.requested_delivery_date end,
    source.vat_percent, source.payment_terms,
    concat_ws(' · ', 'คัดลอกจาก ' || source.document_number, source.notes));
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
  ('202612261000', 'commercial_documents_tax_id')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612261000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
