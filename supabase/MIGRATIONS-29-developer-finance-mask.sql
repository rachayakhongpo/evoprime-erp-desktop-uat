-- =====================================================================
-- MIGRATIONS-29 — ชุดที่ 29: ผู้พัฒนาระบบไม่เห็นราคาขาย ยอดเงิน ใบแจ้งหนี้ รับเงิน ค่าใช้จ่าย (แม้ดูในฐานะผู้บริหาร/บัญชี) · คำตอบ PR #36
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ไม่มีขั้นตอนเพิ่ม — ลองเข้าบัญชีผู้พัฒนาระบบ ดูในฐานะผู้บริหาร หน้าใบแจ้งหนี้ต้องว่าง
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612231000_developer_finance_mask.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000')) <> 41 then
    raise exception 'ต้องรัน MIGRATIONS-28-developer-readonly.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612231000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612231000_developer_finance_mask.sql
-- #####################################################################

-- =====================================================================
-- Migration 42 (ชุด 29): คำตอบ PR #36 — ผู้พัฒนาระบบไม่เห็นราคาขาย/ยอดเงิน/การเงิน
--   ข้อ 1) ปิดราคาขาย ยอดเงิน ใบแจ้งหนี้ ใบวางบิล รับเงิน ใบเสร็จ ค่าใช้จ่าย ใบเสนอราคา สำหรับผู้พัฒนาระบบ
--          ไม่ว่าจะสลับดูในฐานะผู้บริหาร/บัญชี/ผู้จัดการโรงงาน (ตำแหน่งจริงเป็นตัวตัดสิน — CLAUDE.md ข้อ 3)
--     วิธี: ตัวตรวจ can_see_billing / can_see_sales_and_finance / can_see_expense
--           = ตำแหน่งที่สลับมีสิทธิ์ AND ไม่ใช่ผู้พัฒนาระบบ (เหมือน can_see_costs ในชุด 28)
--           → ตารางเงินทุกตาราง (invoices, receipts, billing_notes, billing_payments, expenses, sku_prices,
--             customer_po_item_prices, quotation_items ...) ไม่ส่งแถวมาที่เครื่องเลย
--           → หน้าจอยังเปิดได้ (ดูว่าหน้าทำงาน) แต่รายการเงินว่าง + แถบแจ้ง + ตัวเลขเงินเป็น •••
--     + quotation_sku_prices (ราคาตกลงต่อ SKU · ข้าม RLS) ปฏิเสธผู้พัฒนาระบบ
--     + ประวัติ LINE: ซ่อนข้อความเหตุการณ์การเงิน (มียอดเงินในข้อความ เช่น "รออนุมัติจ่าย 32,100 บาท")
--     + audit log: ซ่อนแถวของตารางเงินด้วย (ต่อจากตารางลับสูตรในชุด 28)
--   ข้อ 2) R&D ว่างสำหรับผู้พัฒนาระบบอยู่แล้ว (ชุด 28) — หน้าเว็บขึ้นข้อความแทนหน้าเปล่า (ไม่มี SQL)
--   ข้อ 3-7) ยืนยันตามที่ทำในชุด 28 (ไม่มี SQL)
-- ถอยกลับ: supabase/rollbacks/202612231000_developer_finance_mask.rollback.sql
-- =====================================================================

-- ราคาขาย/ใบแจ้งหนี้/รับเงิน (ผู้บริหาร + บัญชี 2 ระดับ) — ผู้พัฒนาระบบไม่เห็น
--   ตัวอย่าง: ผู้พัฒนาระบบดูในฐานะหัวหน้าบัญชี → false · หัวหน้าบัญชีตัวจริง → true
create or replace function public.can_see_billing()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'finance', 'chief_accountant') and not public.is_read_only_user()
$$;

-- ต้นทุน/กำไร/เงื่อนไขการเงินลูกค้า (ผู้บริหาร) — ผู้พัฒนาระบบไม่เห็น
create or replace function public.can_see_sales_and_finance()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive') and not public.is_read_only_user()
$$;

-- ค่าใช้จ่าย: บัญชี/ผู้บริหาร ทุกแหล่ง · ผู้จัดการโรงงานเฉพาะที่บันทึกเอง — ผู้พัฒนาระบบไม่เห็นทุกแหล่ง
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

-- ข้อความที่ปฏิเสธรายงาน/ฟังก์ชันที่มียอดเงิน
create function public.assert_not_read_only_finance()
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
revoke all on function public.assert_not_read_only_finance() from public, anon;
grant execute on function public.assert_not_read_only_finance() to authenticated;

-- quotation_sku_prices ตรวจ has_position ตรง ๆ (ไม่ผ่าน can_see_billing) → เติมบรรทัดตรวจต้นฟังก์ชัน
do $$
declare
  definition text := pg_get_functiondef('public.quotation_sku_prices()'::regprocedure);
begin
  if position('assert_not_read_only_finance' in definition) = 0 then
    execute regexp_replace(definition, E'\r?\nbegin\r?\n',
      E'\nbegin\n  perform public.assert_not_read_only_finance(); -- ชุด 29\n');
  end if;
end;
$$;

-- ประวัติ LINE: เหตุการณ์การเงิน (ข้อความมียอดเงิน) ซ่อนจากผู้พัฒนาระบบ
--   ตัวอย่าง: expense_payment_approval "รออนุมัติจ่าย EXP-2026-0007 · 32,100 บาท" → ไม่เห็น · qc_failed → เห็น
create function public.is_finance_notification(target_event_type text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select target_event_type ~ '^(expense_|payment_|payable_|quotation_|accounting_month_|customer_deposit_|customer_po_reopened_receipt_void)'
$$;
comment on function public.is_finance_notification(text) is 'เหตุการณ์ LINE ที่ข้อความมียอดเงิน (ซ่อนจากผู้พัฒนาระบบ) — ชุด 29';
grant execute on function public.is_finance_notification(text) to authenticated;

create policy notifications_hide_finance_from_developer on public.notifications as restrictive
  for select to authenticated
  using (not public.is_read_only_user() or not public.is_finance_notification(event_type));
create policy notification_deliveries_hide_finance_from_developer on public.notification_deliveries as restrictive
  for select to authenticated
  using (not public.is_read_only_user()
         or exists (select 1 from public.notifications as notification
                    where notification.id = notification_deliveries.notification_id
                      and not public.is_finance_notification(notification.event_type)));

-- audit log: ซ่อนแถวของตารางเงินด้วย (ตารางที่ policy อ่านใช้ตัวตรวจการเงิน)
create or replace function public.secret_audit_tables()
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct policy.tablename::text), '{}')
  from pg_catalog.pg_policies as policy
  where policy.schemaname = 'public' and policy.cmd in ('SELECT', 'ALL')
    and policy.qual ~ 'can_see_(material_names|formula_percentages|costs|rd|billing|sales_and_finance|expense)\('
$$;
comment on function public.secret_audit_tables() is
  'ตารางที่มีข้อมูลลับสูตร/การเงิน (ซ่อนใน audit log จากผู้พัฒนาระบบ) — ชุด 28 + 29';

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
  ('202612231000', 'developer_finance_mask')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612231000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
