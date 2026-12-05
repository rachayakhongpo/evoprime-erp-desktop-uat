-- =====================================================================
-- MIGRATIONS-27 — ชุดที่ 27: ตำแหน่งบัญชี 3 ระดับ (พนักงานบัญชี · หัวหน้าบัญชี · ผู้บริหาร) · อนุมัติจ่ายตามวงเงิน · ล็อกเริ่มผลิตจนกว่ามัดจำเข้า · ยกเลิกใบเสร็จเปิด PO กลับ + LINE · ค้นหา IV/RC
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ผู้บริหาร: ตั้งค่า → ผู้ใช้ เปลี่ยนตำแหน่งหัวหน้าบัญชี · ตั้งค่า → บัญชี (วงเงินอนุมัติจ่าย · ล็อกเริ่มผลิต)
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612211000_accounting_levels_payment_approval.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000')) <> 39 then
    raise exception 'ต้องรัน MIGRATIONS-26-invoices-receipts.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612211000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612211000_accounting_levels_payment_approval.sql
-- #####################################################################

-- =====================================================================
-- Migration 40 (ชุด 27): ตำแหน่งบัญชี 3 ระดับ + ผู้อนุมัติจ่าย + คำตอบ PR #33
--   ก) ตำแหน่งบัญชี 3 ระดับ (เดิม "การเงิน/บัญชี" ตำแหน่งเดียว)
--        - พนักงานบัญชี (code เดิม 'finance' → บัญชีเดิมย้ายเป็นพนักงานบัญชีอัตโนมัติ ไม่ต้องแก้ข้อมูลพนักงาน)
--            บันทึก · ออกเอกสาร (IV/RC/BN) · ส่งออกไฟล์ · ไม่อนุมัติจ่าย · ไม่ปิดเดือน · ไม่แก้ตั้งค่าบัญชี
--        - หัวหน้าบัญชี (ใหม่ 'chief_accountant') ทำได้ทุกอย่างของพนักงานบัญชี +
--            อนุมัติจ่ายในวงเงิน (accounting_settings.payment_approval_limit) · ปิดเดือน · ตั้งค่าบัญชี
--        - ผู้บริหาร: ทุกอย่าง + เห็นต้นทุน/กำไร (เหมือนเดิม) + อนุมัติจ่ายเกินวงเงิน
--   ข) อนุมัติจ่าย (ต่อบิลค่าใช้จ่าย/บิลซื้อ) — บันทึกชื่อ เวลา อุปกรณ์ · บันทึกจ่ายได้หลังอนุมัติจ่ายแล้วเท่านั้น
--        ตัวอย่าง วงเงิน 50,000: บิล 32,100 → หัวหน้าบัญชีอนุมัติได้ · บิล 85,600 → ผู้บริหารเท่านั้น
--        (ขั้น "อนุมัติค่าใช้จ่าย" เดิมของผู้จัดการโรงงาน/ผู้บริหาร เกินวงเงิน 5,000 ยังอยู่เหมือนเดิม — คนละขั้นกัน)
--   ค) คำตอบ PR #33 ข้อ 1: สวิตช์ "ล็อกเริ่มผลิตจนกว่ามัดจำเข้า" (ค่าเริ่มต้นปิด = แค่เตือน)
--   ง) คำตอบ PR #33 ข้อ 3: ยกเลิกใบเสร็จ → PO ลูกค้าที่ปิดแล้วเปิดกลับอัตโนมัติ + LINE กลุ่มผู้บริหาร
--   จ) ค้นหากลาง/แท็ก: เพิ่มใบแจ้งหนี้ IV และใบเสร็จ RC (เห็นเฉพาะผู้บริหาร/บัญชี ตาม RLS ของตาราง)
--   ฉ) ไม่อนุมัติจ่าย (ต้องมีเหตุผล) + ส่งขออนุมัติใหม่
--   ช) LINE: กลุ่มใหม่ "ERP-บัญชี" + แจ้งรออนุมัติจ่าย (ในวงเงิน → บัญชี · เกินวงเงิน → ผู้บริหาร) + แจ้งไม่อนุมัติจ่าย
--   ซ) ใบเสนอราคา: ทำ/ส่ง = หัวหน้าบัญชี/ผู้บริหาร (วางแผนทำร่างได้) · พนักงานบัญชีดูอย่างเดียว
-- ถอยกลับ: supabase/rollbacks/202612211000_accounting_levels_payment_approval.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ก) ตำแหน่ง
-- ---------------------------------------------------------------------
update public.positions set name_th = 'พนักงานบัญชี' where code = 'finance';
insert into public.positions (code, name_th, sort_order) values ('chief_accountant', 'หัวหน้าบัญชี', 12)
on conflict (code) do nothing;

-- เห็นเอกสารการเงิน (ราคา ใบแจ้งหนี้ ใบเสร็จ ค่าใช้จ่าย) = ผู้บริหาร + บัญชีทั้ง 2 ระดับ
-- (ต้นทุน/กำไร ยังเป็น can_see_sales_and_finance() = ผู้บริหารเท่านั้น ไม่เปลี่ยน)
create or replace function public.can_see_billing()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'finance', 'chief_accountant')
$$;

-- หัวหน้าบัญชีขึ้นไป: ปิดเดือน · ตั้งค่าบัญชี · อนุมัติจ่ายในวงเงิน
create function public.is_accounting_lead()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'chief_accountant')
$$;
comment on function public.is_accounting_lead() is 'ผู้บริหาร หรือ หัวหน้าบัญชี (ปิดเดือน · ตั้งค่าบัญชี · อนุมัติจ่ายในวงเงิน)';

create function public.require_accounting_lead()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_accounting_lead() then
    raise exception 'เฉพาะหัวหน้าบัญชีหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
end;
$$;

-- ลูกค้า/Supplier: สิทธิ์เดิมของ "การเงิน" ให้หัวหน้าบัญชีด้วย
drop policy customers_insert on public.customers;
drop policy customers_update on public.customers;
create policy customers_insert on public.customers for insert to authenticated
  with check (public.has_position('executive', 'planner', 'finance', 'chief_accountant'));
create policy customers_update on public.customers for update to authenticated
  using (public.has_position('executive', 'planner', 'finance', 'chief_accountant'))
  with check (public.has_position('executive', 'planner', 'finance', 'chief_accountant'));

drop policy suppliers_select on public.suppliers;
drop policy suppliers_insert on public.suppliers;
drop policy suppliers_update on public.suppliers;
create policy suppliers_select on public.suppliers for select to authenticated
  using (public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'planner', 'factory_manager',
                             'finance', 'chief_accountant'));
create policy suppliers_insert on public.suppliers for insert to authenticated
  with check (public.has_position('executive', 'purchasing', 'finance', 'chief_accountant')
              or (public.has_position('factory_manager') and supplier_kind = 'general_payee'));
create policy suppliers_update on public.suppliers for update to authenticated
  using (public.has_position('executive', 'purchasing', 'finance', 'chief_accountant')
         or (public.has_position('factory_manager') and supplier_kind = 'general_payee'))
  with check (public.has_position('executive', 'purchasing', 'finance', 'chief_accountant')
              or (public.has_position('factory_manager') and supplier_kind = 'general_payee'));

-- ตั้งค่าบัญชี: แก้ได้เฉพาะหัวหน้าบัญชี/ผู้บริหาร (เดิม การเงินทุกคน)
drop policy accounting_settings_update on public.accounting_settings;
create policy accounting_settings_update on public.accounting_settings for update to authenticated
  using (public.is_accounting_lead()) with check (public.is_accounting_lead());

-- ---------------------------------------------------------------------
-- ข) อนุมัติจ่าย
-- ---------------------------------------------------------------------
alter table public.accounting_settings
  add column payment_approval_limit numeric(14,2) not null default 50000
    check (payment_approval_limit >= 0),
  add column deposit_production_lock_enabled boolean not null default false;
comment on column public.accounting_settings.payment_approval_limit is
  'วงเงินที่หัวหน้าบัญชีอนุมัติจ่ายได้ต่อบิล (ยอดจ่ายสุทธิ) · เกินนี้ผู้บริหารเท่านั้น · ตัวอย่าง 50,000';
comment on column public.accounting_settings.deposit_production_lock_enabled is
  'เปิด = เริ่มผลิตไม่ได้จนกว่ามัดจำเข้า (ต้องเปิด deposit_hold_enabled ด้วย) · ปิด (ค่าเริ่มต้น) = แค่เตือน';

alter table public.expenses
  add column payment_approved_at timestamptz,
  add column payment_approved_by uuid references public.profiles (id),
  add column payment_approval_device text check (payment_approval_device is null or length(payment_approval_device) <= 300),
  add column payment_approval_note text check (payment_approval_note is null or length(payment_approval_note) <= 500),
  -- ไม่อนุมัติจ่าย (ต้องใส่เหตุผล) · พนักงานบัญชีแก้แล้ว "ส่งขออนุมัติใหม่" = ล้าง 4 ช่องนี้
  add column payment_rejected_at timestamptz,
  add column payment_rejected_by uuid references public.profiles (id),
  add column payment_rejection_reason text check (payment_rejection_reason is null or length(payment_rejection_reason) <= 500),
  add column payment_rejection_device text check (payment_rejection_device is null or length(payment_rejection_device) <= 300);
comment on column public.expenses.payment_approved_at is 'อนุมัติจ่ายเมื่อ (null = ยังไม่อนุมัติจ่าย → บันทึกจ่ายไม่ได้)';
comment on column public.expenses.payment_rejected_at is 'ไม่อนุมัติจ่ายเมื่อ (มีค่า = บันทึกจ่ายไม่ได้จนกว่าส่งขออนุมัติใหม่)';

-- ย้อนหลัง: บิลที่จ่ายไปแล้ว (บางส่วน/ครบ) ก่อนมีขั้นนี้ = ถือว่าอนุมัติจ่ายแล้ว โดยคนที่บันทึกจ่ายครั้งแรก
-- บิลที่ยังไม่เคยจ่ายเลย → ต้องอนุมัติจ่ายก่อน (ขึ้นการ์ด "รออนุมัติจ่าย")
update public.expenses as expense
set payment_approved_at = first_payment.created_at,
    payment_approved_by = first_payment.created_by,
    payment_approval_note = 'ย้อนหลัง: จ่ายก่อนมีขั้นอนุมัติจ่าย (ชุด 27)'
from (
  select distinct on (payment.expense_id) payment.expense_id, payment.created_at, payment.created_by
  from public.expense_payments as payment
  order by payment.expense_id, payment.created_at
) as first_payment
where first_payment.expense_id = expense.id
  and expense.payment_approved_at is null;

-- ใครอนุมัติจ่ายยอดนี้ได้ · ตัวอย่าง วงเงิน 50,000: 50,000 → หัวหน้าบัญชีได้ (ไม่เกิน) · 50,000.01 → ผู้บริหารเท่านั้น
create function public.can_approve_payment(amount numeric)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive')
      or (public.has_position('chief_accountant')
          and coalesce(amount, 0) <= coalesce((select payment_approval_limit from public.accounting_settings limit 1), 50000))
$$;
comment on function public.can_approve_payment(numeric) is 'ผู้บริหาร = ทุกยอด · หัวหน้าบัญชี = ไม่เกิน payment_approval_limit';

-- ตรวจสิทธิ์อนุมัติจ่ายบิลนี้ (ใช้ร่วมกันระหว่างอนุมัติตรง ๆ กับบันทึกจ่าย) · คืนข้อความผิด หรือ null = ผ่าน
-- หัวหน้าบัญชีอนุมัติจ่ายบิลที่ตัวเองบันทึกไม่ได้ (แยกหน้าที่) · ผู้บริหารได้ทุกบิล
create function public.payment_approval_error(target public.expenses)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  approval_limit numeric := coalesce((select payment_approval_limit from public.accounting_settings limit 1), 50000);
begin
  if public.has_position('executive') then
    return null;
  end if;
  if not public.has_position('chief_accountant') then
    return 'บิลนี้ยังไม่ได้อนุมัติจ่าย — รอหัวหน้าบัญชีหรือผู้บริหารอนุมัติ';
  end if;
  if target.net_payable > approval_limit then
    return 'ยอดเกินวงเงินหัวหน้าบัญชี ' || trim(to_char(approval_limit, 'FM999,999,990.00')) || ' บาท — ผู้บริหารอนุมัติจ่ายเท่านั้น';
  end if;
  if target.created_by = auth.uid() and target.source = 'manual' then
    return 'อนุมัติจ่ายบิลที่ตัวเองบันทึกไม่ได้ — ให้หัวหน้าบัญชีคนอื่นหรือผู้บริหารอนุมัติ';
  end if;
  return null;
end;
$$;

create function public.approve_expense_payment(target_expense_id uuid, note text default null, device text default null)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
  problem text;
begin
  perform public.require_accounting_lead();
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.id is null or saved_row.status not in ('approved', 'partially_paid') then
    raise exception 'บิลนี้ไม่ได้รอจ่าย' using errcode = 'check_violation';
  end if;
  if saved_row.payment_approved_at is not null then
    raise exception 'บิลนี้อนุมัติจ่ายไปแล้ว' using errcode = 'check_violation';
  end if;
  problem := public.payment_approval_error(saved_row);
  if problem is not null then
    raise exception '%', problem using errcode = 'insufficient_privilege';
  end if;
  update public.expenses
  set payment_approved_at = now(), payment_approved_by = auth.uid(),
      payment_approval_device = left(nullif(btrim(approve_expense_payment.device), ''), 300),
      payment_approval_note = left(nullif(btrim(approve_expense_payment.note), ''), 500),
      -- ผู้อนุมัติเปลี่ยนใจหลังไม่อนุมัติ → อนุมัติได้เลย (ประวัติการไม่อนุมัติอยู่ใน audit_log)
      payment_rejected_at = null, payment_rejected_by = null,
      payment_rejection_reason = null, payment_rejection_device = null
  where id = target_expense_id
  returning * into saved_row;
  return saved_row;
end;
$$;
comment on function public.approve_expense_payment(uuid, text, text) is
  'อนุมัติจ่ายบิล (หัวหน้าบัญชีในวงเงิน · ผู้บริหารทุกยอด) — บันทึกชื่อ เวลา อุปกรณ์';
revoke all on function public.approve_expense_payment(uuid, text, text) from public;
grant execute on function public.approve_expense_payment(uuid, text, text) to authenticated;
revoke all on function public.payment_approval_error(public.expenses) from public;

-- รายการค่าใช้จ่าย: เพิ่มข้อมูลอนุมัติจ่าย (ต่อท้ายคอลัมน์เดิม) · payment_approval_level = ใครอนุมัติได้
create or replace view public.v_expenses with (security_invoker = true) as
 WITH paid AS (
         SELECT expense_payments.expense_id,
            sum(expense_payments.amount) AS paid_amount,
            max(expense_payments.paid_on) AS last_paid_on,
            count(*) AS payment_count
           FROM expense_payments
          WHERE (expense_payments.voided_at IS NULL)
          GROUP BY expense_payments.expense_id
        )
 SELECT expense.id,
    expense.document_number,
    expense.source,
    expense.purchase_order_id,
    expense.goods_receipt_id,
    expense.expense_date,
    expense.supplier_id,
    expense.description,
    expense.credit_days,
    expense.due_date,
    expense.subtotal,
    expense.vat_amount,
    expense.total_amount,
    expense.withholding_amount,
    expense.net_payable,
    expense.status,
    expense.notes,
    expense.internal_note,
    expense.decided_at,
    expense.decided_by,
    expense.decision_device,
    expense.decision_note,
    expense.cancel_reason,
    expense.flowaccount_export_id,
    expense.device,
    expense.created_at,
    expense.created_by,
    expense.updated_at,
    expense.updated_by,
    supplier.name AS supplier_name,
    contact.contact_code AS flowaccount_contact_code,
    contact.contact_name AS flowaccount_contact_name,
    purchase_order.document_number AS purchase_order_number,
    receipt.document_number AS goods_receipt_number,
    COALESCE(paid.paid_amount, (0)::numeric) AS paid_amount,
        CASE
            WHEN (expense.status = ANY (ARRAY['rejected'::text, 'cancelled'::text])) THEN (0)::numeric
            ELSE (expense.net_payable - COALESCE(paid.paid_amount, (0)::numeric))
        END AS outstanding_amount,
    paid.last_paid_on,
    COALESCE(paid.payment_count, (0)::bigint) AS payment_count,
    (expense.due_date - ((now() AT TIME ZONE 'Asia/Bangkok'::text))::date) AS days_until_due,
        CASE
            WHEN (expense.status = ANY (ARRAY['paid'::text, 'rejected'::text, 'cancelled'::text, 'pending_approval'::text])) THEN expense.status
            WHEN (expense.due_date < ((now() AT TIME ZONE 'Asia/Bangkok'::text))::date) THEN 'overdue'::text
            WHEN (expense.due_date <= (((now() AT TIME ZONE 'Asia/Bangkok'::text))::date + 7)) THEN 'due_soon'::text
            ELSE 'open'::text
        END AS payable_state,
    ( SELECT string_agg(DISTINCT category.name, ', '::text) AS string_agg
           FROM (expense_lines line
             JOIN expense_categories category ON ((category.id = line.category_id)))
          WHERE (line.expense_id = expense.id)) AS category_names,
    ( SELECT count(*) AS count
           FROM attachments
          WHERE ((attachments.entity_type = 'expense'::text) AND (attachments.entity_id = expense.id))) AS photo_count,
    COALESCE(NULLIF(creator.nickname, ''::text), creator.full_name) AS created_by_name,
    COALESCE(NULLIF(decider.nickname, ''::text), decider.full_name) AS decided_by_name,
    export_row.created_at AS exported_at,
    expense.payment_approved_at,
    expense.payment_approved_by,
    expense.payment_approval_device,
    expense.payment_approval_note,
    COALESCE(NULLIF(payment_approver.nickname, ''::text), payment_approver.full_name) AS payment_approved_by_name,
        CASE
            WHEN (expense.net_payable > COALESCE(( SELECT accounting_settings.payment_approval_limit
               FROM accounting_settings
             LIMIT 1), (50000)::numeric)) THEN 'executive'::text
            ELSE 'chief_accountant'::text
        END AS payment_approval_level,
    expense.payment_rejected_at,
    expense.payment_rejected_by,
    expense.payment_rejection_reason,
    expense.payment_rejection_device,
    COALESCE(NULLIF(payment_rejecter.nickname, ''::text), payment_rejecter.full_name) AS payment_rejected_by_name
   FROM ((((((((((expenses expense
     JOIN suppliers supplier ON ((supplier.id = expense.supplier_id)))
     JOIN v_supplier_flowaccount_contacts contact ON ((contact.supplier_id = expense.supplier_id)))
     LEFT JOIN purchase_orders purchase_order ON ((purchase_order.id = expense.purchase_order_id)))
     LEFT JOIN goods_receipts receipt ON ((receipt.id = expense.goods_receipt_id)))
     LEFT JOIN paid ON ((paid.expense_id = expense.id)))
     LEFT JOIN profiles creator ON ((creator.id = expense.created_by)))
     LEFT JOIN profiles decider ON ((decider.id = expense.decided_by)))
     LEFT JOIN flowaccount_exports export_row ON ((export_row.id = expense.flowaccount_export_id)))
     LEFT JOIN profiles payment_approver ON ((payment_approver.id = expense.payment_approved_by)))
     LEFT JOIN profiles payment_rejecter ON ((payment_rejecter.id = expense.payment_rejected_by)));

-- บันทึกค่าใช้จ่าย: เพิ่มหัวหน้าบัญชี · จ่ายแล้วตอนบันทึก = เก็บผู้อนุมัติจ่าย
CREATE OR REPLACE FUNCTION public.record_expense(target_supplier_id uuid, expense_date date, lines jsonb, photo_paths text[], credit_days integer DEFAULT 0, due_date date DEFAULT NULL::date, description text DEFAULT NULL::text, notes text DEFAULT NULL::text, internal_note text DEFAULT NULL::text, paid_on date DEFAULT NULL::date, payment_method text DEFAULT NULL::text, device text DEFAULT NULL::text)
 RETURNS public.expenses
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  saved_row public.expenses;
  approval_limit numeric;
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  if not public.has_position('executive', 'finance', 'chief_accountant', 'factory_manager') then
    raise exception 'บันทึกค่าใช้จ่ายได้เฉพาะผู้บริหาร บัญชี หรือผู้จัดการโรงงาน' using errcode = 'insufficient_privilege';
  end if;
  if not exists (select 1 from public.suppliers where id = target_supplier_id) then
    raise exception 'เลือกผู้จำหน่าย/ผู้รับเงิน' using errcode = 'check_violation';
  end if;
  if expense_date is null then
    raise exception 'ใส่วันที่เอกสาร' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปใบเสร็จ/ใบกำกับอย่างน้อย 1 รูป (บังคับ)' using errcode = 'check_violation';
  end if;
  if coalesce(credit_days, 0) < 0 or credit_days > 999 then
    raise exception 'เครดิต (วัน) ต้องอยู่ระหว่าง 0-999' using errcode = 'check_violation';
  end if;
  if (paid_on is null) <> (nullif(payment_method, '') is null) then
    raise exception 'จ่ายแล้วต้องใส่ทั้งวันที่จ่ายและวิธีจ่าย' using errcode = 'check_violation';
  end if;
  insert into public.expenses (source, expense_date, supplier_id, description, credit_days, due_date,
                               subtotal, vat_amount, total_amount, net_payable, status, notes, internal_note, device, created_by)
  values ('manual', record_expense.expense_date, target_supplier_id, nullif(btrim(record_expense.description), ''),
          coalesce(record_expense.credit_days, 0),
          coalesce(record_expense.due_date, record_expense.expense_date + coalesce(record_expense.credit_days, 0)),
          0, 0, 0, 0, 'approved', nullif(btrim(notes), ''), nullif(btrim(internal_note), ''), clean_device, auth.uid())
  returning * into saved_row;
  if saved_row.due_date < saved_row.expense_date then
    raise exception 'วันครบกำหนดต้องไม่ก่อนวันที่เอกสาร' using errcode = 'check_violation';
  end if;
  -- เครดิตกับวันครบกำหนดต้องสัมพันธ์กัน (กติกา FlowAccount) → เก็บเครดิต = วันครบกำหนด − วันที่เอกสาร
  update public.expenses set credit_days = saved_row.due_date - saved_row.expense_date where id = saved_row.id;
  saved_row := public.save_expense_lines(saved_row.id, lines);
  select expense_approval_limit into approval_limit from public.accounting_settings limit 1;
  if saved_row.total_amount > coalesce(approval_limit, 5000) then
    if paid_on is not null then
      raise exception 'ยอดเกินวงเงิน % บาท ต้องรออนุมัติก่อนบันทึกจ่าย', coalesce(approval_limit, 5000) using errcode = 'check_violation';
    end if;
    update public.expenses set status = 'pending_approval' where id = saved_row.id returning * into saved_row;
  end if;
  perform public.attach_files('expense', saved_row.id, photo_paths, false, 'ใบเสร็จ/ใบกำกับ ' || saved_row.document_number);
  if paid_on is not null then
    -- จ่ายแล้วตอนบันทึก (ชุด 27): ผู้มีสิทธิ์อนุมัติจ่ายยอดนี้ = อนุมัติจ่ายพร้อมบันทึก
    -- คนอื่น = เงินสดย่อยที่จ่ายไปแล้วจริง (ยอดไม่เกินวงเงินอนุมัติค่าใช้จ่าย เช่น 5,000 — ตรวจด้านบนแล้ว) → บันทึกไว้ให้ตรวจย้อนได้
    update public.expenses
    set payment_approved_at = now(), payment_approved_by = auth.uid(), payment_approval_device = clean_device,
        payment_approval_note = case when public.payment_approval_error(saved_row) is null then 'อนุมัติพร้อมบันทึกจ่าย'
                                     else 'เงินสดย่อย จ่ายแล้วตอนบันทึก' end
    where id = saved_row.id returning * into saved_row;
    insert into public.expense_payments (expense_id, paid_on, amount, payment_method, note, device, created_by)
    values (saved_row.id, paid_on, saved_row.net_payable, payment_method, 'จ่ายตอนบันทึก', clean_device, auth.uid());
    saved_row := public.refresh_expense_status(saved_row.id);
  end if;
  return saved_row;
end;
$$;

-- บันทึกจ่าย Supplier: ต้องอนุมัติจ่ายแล้ว
CREATE OR REPLACE FUNCTION public.record_expense_payment(target_expense_id uuid, paid_on date, amount numeric, payment_method text, note text DEFAULT NULL::text, device text DEFAULT NULL::text)
 RETURNS public.expenses
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  saved_row public.expenses;
  outstanding numeric;
  problem text;
begin
  perform public.require_billing_position();
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.id is null or saved_row.status not in ('approved', 'partially_paid') then
    raise exception 'รายการนี้ไม่ได้รอจ่าย' using errcode = 'check_violation';
  end if;
  -- ชุด 27: ไม่อนุมัติจ่าย → บันทึกจ่ายไม่ได้ (แม้คนบันทึกมีสิทธิ์อนุมัติ ต้องกด "อนุมัติจ่าย" ให้เห็นชัดก่อน)
  if saved_row.payment_rejected_at is not null then
    raise exception 'บิลนี้ไม่อนุมัติจ่าย: % — แก้แล้วส่งขออนุมัติใหม่ก่อน', saved_row.payment_rejection_reason
      using errcode = 'check_violation';
  end if;
  -- ชุด 27: ต้องอนุมัติจ่ายก่อน · ผู้มีสิทธิ์อนุมัติยอดนี้ที่บันทึกจ่ายเอง = อนุมัติจ่ายพร้อมกัน (บันทึกชื่อ เวลา อุปกรณ์)
  if saved_row.payment_approved_at is null then
    problem := public.payment_approval_error(saved_row);
    if problem is not null then
      raise exception '%', problem using errcode = 'check_violation';
    end if;
    update public.expenses
    set payment_approved_at = now(), payment_approved_by = auth.uid(),
        payment_approval_device = left(nullif(btrim(record_expense_payment.device), ''), 300),
        payment_approval_note = 'อนุมัติพร้อมบันทึกจ่าย'
    where id = target_expense_id returning * into saved_row;
  end if;
  if paid_on is null or amount is null or amount <= 0 then
    raise exception 'กรอกวันที่และยอดจ่าย' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีจ่าย' using errcode = 'check_violation';
  end if;
  select saved_row.net_payable - coalesce(sum(payment.amount), 0) into outstanding
  from public.expense_payments as payment where payment.expense_id = target_expense_id and payment.voided_at is null;
  if amount > outstanding then
    raise exception using errcode = 'check_violation',
      message = 'ยอดเกินยอดค้างจ่าย (' || trim(to_char(outstanding, 'FM999999990.00')) || ')';
  end if;
  insert into public.expense_payments (expense_id, paid_on, amount, payment_method, note, device, created_by)
  values (target_expense_id, record_expense_payment.paid_on, record_expense_payment.amount,
          record_expense_payment.payment_method, nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid());
  return public.refresh_expense_status(target_expense_id);
end;
$$;

-- ---------------------------------------------------------------------
-- ปิดเดือน: หัวหน้าบัญชี/ผู้บริหารเท่านั้น (เปิดกลับ = ผู้บริหารเหมือนเดิม)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.close_accounting_period(target_month date, files jsonb, expense_ids uuid[] DEFAULT '{}'::uuid[], billing_note_ids uuid[] DEFAULT '{}'::uuid[], device text DEFAULT NULL::text)
 RETURNS public.accounting_periods
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  month_start date := date_trunc('month', target_month)::date;
  month_end date := (date_trunc('month', target_month) + interval '1 month - 1 day')::date;
  folder text := 'FlowAccount/' || to_char(date_trunc('month', target_month), 'YYYY-MM') || '/';
  saved_period public.accounting_periods;
  file_row jsonb;
  clean_device text := left(nullif(btrim(device), ''), 300);
  document_ids uuid[] := array_remove(coalesce(billing_note_ids, '{}'), null);
begin
  perform public.require_accounting_lead();  -- ชุด 27: หัวหน้าบัญชี/ผู้บริหาร (พนักงานบัญชีเตรียมไฟล์ได้ แต่ปิดไม่ได้)
  if month_start is null or month_start >= date_trunc('month', (now() at time zone 'Asia/Bangkok'))::date then
    raise exception 'ปิดได้เฉพาะเดือนที่ผ่านไปแล้ว' using errcode = 'check_violation';
  end if;
  if public.is_month_locked(month_start) then
    raise exception 'เดือน % ปิดไปแล้ว', to_char(month_start, 'MM/YYYY') using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.expenses where status = 'pending_approval' and expense_date between month_start and month_end) then
    raise exception 'มีค่าใช้จ่ายรออนุมัติในเดือนนี้ — อนุมัติ/ไม่อนุมัติให้ครบก่อนปิดเดือน' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(files) is distinct from 'array' or jsonb_array_length(files) = 0 then
    raise exception 'ไม่มีไฟล์ของเดือนนี้' using errcode = 'check_violation';
  end if;
  for file_row in select * from jsonb_array_elements(files) loop
    if coalesce(file_row ->> 'storage_path', '') not like folder || '%' then
      raise exception 'ไฟล์ต้องอยู่ในโฟลเดอร์ %', folder using errcode = 'check_violation';
    end if;
  end loop;
  if coalesce(array_length(expense_ids, 1), 0) > 0 then
    perform public.record_expense_export(expense_ids, 'FlowAccount-Expenses-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.expense_lines where expense_id = any (expense_ids)), month_start, month_end, clean_device);
  end if;
  if coalesce(array_length(document_ids, 1), 0) > 0 then
    perform public.record_sales_export_documents(document_ids, 'FlowAccount-Sales-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.billing_note_items where billing_note_id = any (document_ids))
        + (select count(*)::integer from public.invoice_items where invoice_id = any (document_ids)),
      month_start, month_end, clean_device);
  end if;
  insert into public.accounting_periods (period_month, status, close_count, closed_at, closed_by, close_device, created_by)
  values (month_start, 'closed', 1, now(), auth.uid(), clean_device, auth.uid())
  on conflict (period_month) do update
    set status = 'closed', close_count = public.accounting_periods.close_count + 1, closed_at = now(),
        closed_by = auth.uid(), close_device = clean_device
  returning * into saved_period;
  insert into public.accounting_period_files (accounting_period_id, close_round, file_kind, file_name, storage_path, row_count, created_by)
  select saved_period.id, saved_period.close_count, item ->> 'file_kind', item ->> 'file_name', item ->> 'storage_path',
         coalesce((item ->> 'row_count')::integer, 0), auth.uid()
  from jsonb_array_elements(files) as item;
  return saved_period;
end;
$$;

-- ยอดบิลเพิ่มขึ้นหลังอนุมัติจ่าย (เช่น แก้รายการเพิ่ม) → ต้องอนุมัติจ่ายใหม่ · ยอดลดลง (คืนของ/ปรับบิล) ไม่ต้อง
-- ตัวอย่าง: อนุมัติจ่าย 30,000 แล้วแก้เป็น 32,000 → ล้างการอนุมัติ ขึ้นการ์ด "รออนุมัติจ่าย" อีกครั้ง
create function public.reset_payment_approval_on_increase()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.payment_approved_at is not null and old.payment_approved_at is not null
     and new.net_payable > old.net_payable then
    new.payment_approved_at := null;
    new.payment_approved_by := null;
    new.payment_approval_device := null;
    new.payment_approval_note := 'ยอดเพิ่มจาก ' || trim(to_char(old.net_payable, 'FM999,999,990.00'))
                                 || ' → ต้องอนุมัติจ่ายใหม่';
  end if;
  return new;
end;
$$;
create trigger expenses_reset_payment_approval
before update of net_payable on public.expenses
for each row execute function public.reset_payment_approval_on_increase();

-- ---------------------------------------------------------------------
-- ค) คำตอบ PR #33 ข้อ 1: ล็อกเริ่มผลิตจนกว่ามัดจำเข้า (สวิตช์ · ค่าเริ่มต้นปิด = แค่เตือนเหมือนชุด 26)
--     เปิดสวิตช์ + PO ลูกค้ามีมัดจำแต่ยังไม่ออกใบ/ยังไม่จ่าย → ใบสั่งผลิตเปลี่ยนเป็น "กำลังผลิต" ไม่ได้
--     ตัวอย่าง: PO-0040 มัดจำ 30% ยังไม่เข้า → MO-0101 กดเริ่มผลิต/เปิด Batch แรก → ถูกปฏิเสธ
--     ใบสั่งผลิตที่ไม่ผูก PO ลูกค้า (ผลิตเข้าสต็อก) ไม่ติดล็อก
-- ---------------------------------------------------------------------
create function public.guard_production_deposit_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  settings_row public.accounting_settings;
  po_id uuid;
  po_number text;
  state text;
begin
  if new.status <> 'in_production' or old.status = 'in_production' or new.customer_po_item_id is null then
    return new;
  end if;
  select * into settings_row from public.accounting_settings limit 1;
  if not coalesce(settings_row.deposit_production_lock_enabled, false)
     or not coalesce(settings_row.deposit_hold_enabled, true) then
    return new;
  end if;
  select customer_po.id, customer_po.document_number into po_id, po_number
  from public.customer_po_items as item
  join public.customer_purchase_orders as customer_po on customer_po.id = item.customer_po_id
  where item.id = new.customer_po_item_id;
  state := case
    when coalesce((select deposit_percent from public.customer_po_payment_terms where customer_po_id = po_id), 0) = 0
      then 'not_required'
    when exists (select 1 from public.invoices where customer_po_id = po_id and invoice_type = 'deposit' and status = 'paid')
      then 'paid'
    else 'waiting' end;
  if state = 'waiting' then
    raise exception 'ยังเริ่มผลิตไม่ได้: มัดจำของ % ยังไม่เข้า (ตั้งค่า → บัญชี: ล็อกเริ่มผลิตจนกว่ามัดจำเข้า)', po_number
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
create trigger production_orders_deposit_lock
before update of status on public.production_orders
for each row execute function public.guard_production_deposit_lock();

-- ---------------------------------------------------------------------
-- ง) คำตอบ PR #33 ข้อ 3: ยกเลิกใบเสร็จ → เปิด PO กลับ + LINE ผู้บริหาร
-- ---------------------------------------------------------------------
insert into public.notification_rules (event_type, description, kind, sort_order) values
  ('customer_po_reopened_receipt_void', 'ยกเลิกใบเสร็จ → PO ลูกค้าเปิดกลับอัตโนมัติ', 'instant', 39)
on conflict (event_type) do nothing;
insert into public.notification_rule_groups (event_type, line_group_id)
select 'customer_po_reopened_receipt_void', id from public.line_groups where code = 'executive'
on conflict do nothing;

CREATE OR REPLACE FUNCTION public.void_receipt(target_receipt_id uuid, reason text)
 RETURNS public.receipts
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  saved public.receipts;
  po_row record;
begin
  perform public.require_billing_position();
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิกใบเสร็จ' using errcode = 'check_violation';
  end if;
  select * into saved from public.receipts where id = target_receipt_id for update;
  if saved.id is null or saved.voided_at is not null then
    raise exception 'ไม่พบใบเสร็จ หรือยกเลิกไปแล้ว' using errcode = 'check_violation';
  end if;
  update public.receipts set voided_at = now(), voided_by = auth.uid(), void_reason = btrim(reason)
  where id = target_receipt_id returning * into saved;
  perform public.refresh_invoice_status(allocation_row.invoice_id)
  from public.receipt_allocations as allocation_row where allocation_row.receipt_id = saved.id;
  -- ชุด 27 (คำตอบ PR #33 ข้อ 3): PO ลูกค้าที่ปิดไปแล้ว (ส่งครบ+รับเงินครบ) แต่ตอนนี้ใบแจ้งหนี้กลับเป็นค้างรับ
  --   → เปิด PO กลับอัตโนมัติ (บันทึกเหตุการณ์ 'reopened' พร้อมเลข RC + เหตุผล) + LINE กลุ่มผู้บริหาร
  --   ตัวอย่าง: RC-2026-0005 รับ IV-2026-0012 ครบ → PO-0040 ปิด · ยกเลิก RC-2026-0005 → IV ค้างรับ → PO-0040 เปิดกลับ
  for po_row in
    select distinct customer_po.id, customer_po.document_number, customer.name as customer_name
    from public.receipt_allocations as allocation_row
    join public.invoices as invoice on invoice.id = allocation_row.invoice_id
    left join public.invoice_items as item on item.invoice_id = invoice.id
    join public.customer_purchase_orders as customer_po
      on customer_po.id = coalesce(invoice.customer_po_id, item.customer_po_id)
    join public.customers as customer on customer.id = customer_po.customer_id
    where allocation_row.receipt_id = saved.id
      and invoice.status in ('issued', 'partially_paid')
      and customer_po.status = 'completed'
  loop
    perform set_config('erp.customer_po_transition', 'reopen', true);
    update public.customer_purchase_orders set status = 'open' where id = po_row.id;
    perform set_config('erp.customer_po_transition', '', true);
    insert into public.customer_po_events (customer_po_id, event_type, from_status, to_status, note, created_by)
    values (po_row.id, 'reopened', 'completed', 'open',
            left('เปิดกลับอัตโนมัติ: ยกเลิกใบเสร็จ ' || saved.document_number || ' — ' || saved.void_reason, 500), auth.uid());
    perform public.enqueue_notification('customer_po_reopened_receipt_void', po_row.document_number,
      '#/customer-pos/' || po_row.id,
      'ยกเลิกใบเสร็จ ' || saved.document_number || ' → เปิด PO กลับ · ' || po_row.customer_name || ' · เหตุผล: ' || saved.void_reason);
  end loop;
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- จ) ค้นหากลาง + แท็ก: ใบแจ้งหนี้ IV · ใบเสร็จ RC
--     ฟังก์ชันเป็นสิทธิ์ผู้เรียก (invoker) → ตำแหน่งที่ไม่เห็นเอกสารการเงิน (RLS) ค้นไม่เจอ
-- ---------------------------------------------------------------------
create or replace function public.entity_table(entity_type text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case entity_type
    when 'production_order' then 'production_orders'
    when 'customer_po' then 'customer_purchase_orders'
    when 'purchase_request' then 'purchase_requests'
    when 'purchase_order' then 'purchase_orders'
    when 'requisition' then 'material_requisitions'
    when 'batch' then 'production_batches'
    when 'goods_receipt' then 'goods_receipts'
    when 'non_po_receipt' then 'non_po_receipts'
    when 'delivery_note' then 'delivery_notes'
    when 'billing_note' then 'billing_notes'
    when 'invoice' then 'invoices'
    when 'receipt' then 'receipts'
    when 'expense' then 'expenses'
    when 'lot' then 'lots'
    when 'customer' then 'customers'
    when 'sku' then 'skus'
    when 'material' then 'materials'
    when 'supplier' then 'suppliers'
  end
$$;

CREATE OR REPLACE FUNCTION public.describe_entity(entity_type text, entity_id uuid)
 RETURNS TABLE(title text, subtitle text, link text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $$
begin
  case entity_type
    when 'production_order' then
      return query select record.document_number, concat_ws(' · ', 'ใบสั่งผลิต', sku.code || ' ' || sku.name, record.status),
                          '#/production-orders/' || record.id
        from public.production_orders as record left join public.skus as sku on sku.id = record.sku_id where record.id = entity_id;
    when 'customer_po' then
      return query select record.document_number, concat_ws(' · ', 'PO ลูกค้า', customer.name, record.customer_reference),
                          '#/customer-pos/' || record.id
        from public.customer_purchase_orders as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'purchase_request' then
      return query select record.document_number, concat_ws(' · ', 'ใบขอซื้อ', record.status), '#/purchasing/requests/' || record.id
        from public.purchase_requests as record where record.id = entity_id;
    when 'purchase_order' then
      return query select record.document_number, concat_ws(' · ', 'PO ซื้อ', supplier.name, record.status), '#/purchasing/orders/' || record.id
        from public.purchase_orders as record left join public.suppliers as supplier on supplier.id = record.supplier_id
        where record.id = entity_id;
    when 'requisition' then
      return query select record.document_number, concat_ws(' · ', 'ใบเบิก', record.status), '#/requisitions/' || record.id
        from public.material_requisitions as record where record.id = entity_id;
    when 'batch' then
      return query select record.batch_number, concat_ws(' · ', 'Batch', record.status), '#/batches/' || record.id
        from public.production_batches as record where record.id = entity_id;
    when 'goods_receipt' then
      return query select record.document_number, concat_ws(' · ', 'ใบรับของ', purchase_order.document_number, record.status),
                          '#/purchasing/orders/' || record.purchase_order_id
        from public.goods_receipts as record left join public.purchase_orders as purchase_order on purchase_order.id = record.purchase_order_id
        where record.id = entity_id;
    when 'non_po_receipt' then
      return query select record.document_number, concat_ws(' · ', 'รับเข้าไม่มี PO', record.status), '#/warehouse/non-po/' || record.id
        from public.non_po_receipts as record where record.id = entity_id;
    when 'delivery_note' then
      return query select record.document_number, concat_ws(' · ', 'ใบส่งของ', customer.name, record.status), '#/shipping/' || record.id
        from public.delivery_notes as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'billing_note' then
      return query select record.document_number, concat_ws(' · ', 'ใบวางบิล', customer.name, record.status), '#/billing/' || record.id
        from public.billing_notes as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'invoice' then
      return query select record.document_number,
                          concat_ws(' · ', 'ใบแจ้งหนี้', customer.name,
                                    case record.invoice_type when 'deposit' then 'มัดจำ' when 'pre_delivery' then 'งวดก่อนส่ง' end,
                                    record.status),
                          '#/invoices/' || record.id
        from public.invoices as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'receipt' then
      return query select record.document_number,
                          concat_ws(' · ', 'ใบเสร็จรับเงิน', customer.name, case when record.voided_at is not null then 'ยกเลิก' end),
                          '#/receipts/' || record.id
        from public.receipts as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'expense' then
      return query select record.document_number, concat_ws(' · ', 'ค่าใช้จ่าย', supplier.name, record.status), '#/expenses/' || record.id
        from public.expenses as record left join public.suppliers as supplier on supplier.id = record.supplier_id
        where record.id = entity_id;
    when 'lot' then
      return query select record.lot_number,
                          concat_ws(' · ', case record.lot_kind when 'fg' then 'Lot FG' else 'Lot วัตถุดิบ' end,
                                    coalesce(material.code || coalesce(' ' || secret.name, ''), sku.code || ' ' || sku.name), record.status),
                          '#/stock/lots/' || record.id
        from public.lots as record
        left join public.materials as material on material.id = record.material_id
        left join public.material_secrets as secret on secret.material_id = record.material_id
        left join public.skus as sku on sku.id = record.sku_id
        where record.id = entity_id;
    when 'customer' then
      return query select record.name, concat_ws(' · ', 'ลูกค้า', record.contact_code), '#/settings/data/customers/' || record.id
        from public.customers as record where record.id = entity_id;
    when 'sku' then
      return query select record.code || ' ' || record.name, 'SKU', '#/settings/data/skus/' || record.id
        from public.skus as record where record.id = entity_id;
    when 'material' then
      return query select record.code || coalesce(' ' || secret.name, ''), 'สาร/วัสดุ', '#/settings/data/materials/' || record.id
        from public.materials as record left join public.material_secrets as secret on secret.material_id = record.id
        where record.id = entity_id;
    when 'supplier' then
      return query select record.name, concat_ws(' · ', 'Supplier', record.contact_code), '#/settings/data/suppliers/' || record.id
        from public.suppliers as record where record.id = entity_id;
    else
      return;
  end case;
end;
$$;

CREATE OR REPLACE FUNCTION public.global_search(search_text text)
 RETURNS TABLE(entity_type text, entity_id uuid, title text, subtitle text, link text, match_rank integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $$
declare
  query text := btrim(coalesce(search_text, ''));
  pattern text;
begin
  if length(query) < 2 then
    return;
  end if;
  if left(query, 1) = '#' then
    return query
      select tag_row.entity_type, tag_row.entity_id, described.title, described.subtitle, described.link, 0
      from public.document_tags as tag_row
      cross join lateral public.describe_entity(tag_row.entity_type, tag_row.entity_id) as described
      where lower(tag_row.tag) = lower(btrim(substr(query, 2)))
      order by tag_row.created_at desc
      limit 50;
    return;
  end if;
  pattern := '%' || replace(replace(replace(query, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  return query
  with candidates (entity_type, entity_id, matched) as (
    (select 'production_order', id, document_number from public.production_orders where document_number ilike pattern limit 8)
    union all (select 'customer_po', id, coalesce(document_number || ' ' || customer_reference, document_number) from public.customer_purchase_orders
               where document_number ilike pattern or customer_reference ilike pattern limit 8)
    union all (select 'purchase_request', id, document_number from public.purchase_requests where document_number ilike pattern limit 8)
    union all (select 'purchase_order', id, document_number from public.purchase_orders where document_number ilike pattern limit 8)
    union all (select 'requisition', id, document_number from public.material_requisitions where document_number ilike pattern limit 8)
    union all (select 'batch', id, batch_number from public.production_batches where batch_number ilike pattern limit 8)
    union all (select 'goods_receipt', id, document_number from public.goods_receipts where document_number ilike pattern limit 8)
    union all (select 'non_po_receipt', id, document_number from public.non_po_receipts where document_number ilike pattern limit 8)
    union all (select 'delivery_note', id, document_number from public.delivery_notes where document_number ilike pattern limit 8)
    union all (select 'billing_note', id, document_number from public.billing_notes where document_number ilike pattern limit 8)
    union all (select 'invoice', id, document_number from public.invoices where document_number ilike pattern limit 8)
    union all (select 'receipt', id, document_number from public.receipts where document_number ilike pattern limit 8)
    union all (select 'expense', id, document_number from public.expenses where document_number ilike pattern limit 8)
    union all (select 'lot', id, lot_number from public.lots where lot_number ilike pattern or supplier_lot_number ilike pattern limit 8)
    union all (select 'customer', id, name from public.customers where name ilike pattern or contact_code ilike pattern limit 8)
    union all (select 'sku', id, code from public.skus where code ilike pattern or name ilike pattern limit 8)
    union all (select 'material', material.id, material.code from public.materials as material
               left join public.material_secrets as secret on secret.material_id = material.id
               where material.code ilike pattern or secret.name ilike pattern limit 8)
    union all (select 'supplier', id, name from public.suppliers where name ilike pattern or contact_code ilike pattern limit 8)
  )
  select candidate.entity_type, candidate.entity_id, described.title, described.subtitle, described.link,
         case when lower(candidate.matched) = lower(query) then 0
              when candidate.matched ilike replace(replace(replace(query, '\', '\\'), '%', '\%'), '_', '\_') || '%' then 1
              else 2 end as match_rank
  from candidates as candidate
  cross join lateral public.describe_entity(candidate.entity_type, candidate.entity_id) as described
  order by 6, 3
  limit 50;
end;
$$;

-- ---------------------------------------------------------------------
-- ฉ) ไม่อนุมัติจ่าย (ต้องมีเหตุผล) + ส่งขออนุมัติใหม่
--     ตัวอย่าง: EXP-2026-0010 ขนส่งตัวอย่าง 3,210 บาท → หัวหน้าบัญชีกด "ไม่อนุมัติ" เหตุผล "ยอดไม่ตรงใบกำกับ"
--     → พนักงานบัญชีเห็นเหตุผลบนบิล แก้รายการแล้วกด "ส่งขออนุมัติใหม่" → กลับขึ้นการ์ดรออนุมัติจ่าย
-- ---------------------------------------------------------------------
create function public.reject_expense_payment(target_expense_id uuid, reason text, device text default null)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
  problem text;
  clean_reason text := left(nullif(btrim(reason), ''), 500);
begin
  perform public.require_accounting_lead();
  if clean_reason is null then
    raise exception 'ใส่เหตุผลที่ไม่อนุมัติจ่าย' using errcode = 'check_violation';
  end if;
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.id is null or saved_row.status not in ('approved', 'partially_paid') or saved_row.payment_approved_at is not null then
    raise exception 'บิลนี้ไม่ได้รออนุมัติจ่าย' using errcode = 'check_violation';
  end if;
  if saved_row.payment_rejected_at is not null then
    raise exception 'บิลนี้ไม่อนุมัติจ่ายไปแล้ว' using errcode = 'check_violation';
  end if;
  -- กติกาเดียวกับอนุมัติ: เกินวงเงิน = ผู้บริหารตัดสิน · บิลที่ตัวเองบันทึก = ตัดสินเองไม่ได้
  problem := public.payment_approval_error(saved_row);
  if problem is not null then
    raise exception '%', replace(problem, 'อนุมัติ', 'ตัดสิน') using errcode = 'insufficient_privilege';
  end if;
  update public.expenses
  set payment_rejected_at = now(), payment_rejected_by = auth.uid(), payment_rejection_reason = clean_reason,
      payment_rejection_device = left(nullif(btrim(reject_expense_payment.device), ''), 300)
  where id = target_expense_id
  returning * into saved_row;
  perform public.enqueue_notification('expense_payment_rejected', saved_row.document_number,
    '#/expenses/' || saved_row.id,
    'ไม่อนุมัติจ่าย ' || (select name from public.suppliers where id = saved_row.supplier_id) || ' '
      || trim(to_char(saved_row.net_payable, 'FM999,999,990.00')) || ' บาท: ' || clean_reason);
  return saved_row;
end;
$$;
comment on function public.reject_expense_payment(uuid, text, text) is
  'ไม่อนุมัติจ่ายบิล (ต้องมีเหตุผล) — บันทึกชื่อ เวลา อุปกรณ์ · บันทึกจ่ายไม่ได้จนกว่าส่งขออนุมัติใหม่';
revoke all on function public.reject_expense_payment(uuid, text, text) from public;
grant execute on function public.reject_expense_payment(uuid, text, text) to authenticated;

-- ส่งขออนุมัติใหม่: คนในบัญชี (พนักงาน/หัวหน้า/ผู้บริหาร) หลังแก้บิลตามเหตุผล · ไม่อยากจ่ายแล้ว = ยกเลิกบิลตามเดิม
create function public.resubmit_expense_payment(target_expense_id uuid, note text default null)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
begin
  perform public.require_billing_position();
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.id is null or saved_row.payment_rejected_at is null then
    raise exception 'บิลนี้ไม่ได้ถูกไม่อนุมัติจ่าย' using errcode = 'check_violation';
  end if;
  update public.expenses
  set payment_rejected_at = null, payment_rejected_by = null, payment_rejection_reason = null, payment_rejection_device = null,
      payment_approval_note = left('ส่งขออนุมัติจ่ายใหม่' || coalesce(': ' || nullif(btrim(note), ''), ''), 500)
  where id = target_expense_id
  returning * into saved_row;
  return saved_row;
end;
$$;
comment on function public.resubmit_expense_payment(uuid, text) is 'ส่งบิลที่ไม่อนุมัติจ่ายกลับไปรออนุมัติใหม่ (ล้างเหตุผลเดิม · ประวัติอยู่ใน audit_log)';
revoke all on function public.resubmit_expense_payment(uuid, text) from public;
grant execute on function public.resubmit_expense_payment(uuid, text) to authenticated;

-- ---------------------------------------------------------------------
-- ช) LINE: กลุ่ม "ERP-บัญชี" + แจ้งรออนุมัติจ่าย
--     ในวงเงินหัวหน้าบัญชี → กลุ่มบัญชี · เกินวงเงิน → กลุ่มผู้บริหาร · ไม่อนุมัติจ่าย → กลุ่มบัญชี
--     ตัวอย่างข้อความ: "รออนุมัติจ่าย ขนส่งตัวอย่าง · ค่าขนส่ง 3,210.00 บาท ครบ 10/12/2026"
--     กลุ่มใหม่ยังไม่มี LINE group id → ผู้บริหารผูกกลุ่มจริงที่ ตั้งค่า → แจ้งเตือน LINE (ยังไม่ผูก = ไม่ส่ง)
-- ---------------------------------------------------------------------
insert into public.line_groups (code, name, sort_order) values ('accounting', 'ERP-บัญชี', 6)
on conflict do nothing;
insert into public.notification_rules (event_type, description, kind, sort_order) values
  ('expense_payment_approval', 'บิลรออนุมัติจ่าย (ในวงเงินหัวหน้าบัญชี)', 'instant', 40),
  ('expense_payment_approval_executive', 'บิลรออนุมัติจ่าย เกินวงเงิน (ผู้บริหารอนุมัติ)', 'instant', 41),
  ('expense_payment_rejected', 'ไม่อนุมัติจ่ายบิล (พร้อมเหตุผล)', 'instant', 42)
on conflict (event_type) do nothing;
insert into public.notification_rule_groups (event_type, line_group_id)
select rule.event_type, line_group.id
from (values ('expense_payment_approval', 'accounting'),
             ('expense_payment_approval_executive', 'executive'),
             ('expense_payment_rejected', 'accounting')) as rule (event_type, group_code)
join public.line_groups as line_group on line_group.code = rule.group_code
on conflict do nothing;

-- แจ้งตอนบิล "เริ่มรออนุมัติจ่าย" (บันทึกเอง · ผ่านอนุมัติค่าใช้จ่าย · บิลซื้อจาก PO · ยอดเพิ่ม · ส่งใหม่)
-- ทำงานตอน commit (deferred) แล้วอ่านแถวล่าสุด → บันทึกพร้อมจ่ายในรายการเดียวกัน (เงินสดย่อย) ไม่แจ้ง
create function public.notify_expense_payment_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_row public.expenses;
  approval_limit numeric := coalesce((select payment_approval_limit from public.accounting_settings limit 1), 50000);
  supplier_name text;
  what text;
begin
  if not public.is_active_staff() then
    return null;
  end if;
  select * into current_row from public.expenses where id = new.id;
  if current_row.id is null or current_row.status not in ('approved', 'partially_paid')
     or current_row.payment_approved_at is not null or current_row.payment_rejected_at is not null
     or current_row.net_payable <= 0 then
    return null;
  end if;
  select name into supplier_name from public.suppliers where id = current_row.supplier_id;
  what := coalesce(nullif(btrim(current_row.description), ''),
                   (select string_agg(distinct category.name, ', ') from public.expense_lines as line
                    join public.expense_categories as category on category.id = line.category_id
                    where line.expense_id = current_row.id));
  perform public.enqueue_notification(
    case when current_row.net_payable > approval_limit then 'expense_payment_approval_executive' else 'expense_payment_approval' end,
    current_row.document_number,
    '#/expenses/' || current_row.id,
    case when current_row.payment_approval_note like 'ส่งขออนุมัติจ่ายใหม่%' then 'ส่งขออนุมัติจ่ายใหม่ ' else 'รออนุมัติจ่าย ' end
      || coalesce(supplier_name, '') || coalesce(' · ' || what, '') || ' '
      || trim(to_char(current_row.net_payable, 'FM999,999,990.00')) || ' บาท ครบ '
      || to_char(current_row.due_date, 'DD/MM/YYYY'));
  return null;
end;
$$;
create constraint trigger expenses_notify_payment_approval_insert
after insert on public.expenses
deferrable initially deferred
for each row
when (new.status in ('approved', 'partially_paid') and new.payment_approved_at is null and new.payment_rejected_at is null)
execute function public.notify_expense_payment_approval();
create constraint trigger expenses_notify_payment_approval_update
after update of status, net_payable, payment_approved_at, payment_rejected_at on public.expenses
deferrable initially deferred
for each row
when (new.status in ('approved', 'partially_paid') and new.payment_approved_at is null and new.payment_rejected_at is null
      and (old.status not in ('approved', 'partially_paid') or old.payment_approved_at is not null
           or old.payment_rejected_at is not null or new.net_payable > old.net_payable))
execute function public.notify_expense_payment_approval();

-- ---------------------------------------------------------------------
-- ซ) ใบเสนอราคา: ทำ/ส่ง = หัวหน้าบัญชี/ผู้บริหาร · วางแผนทำร่างได้เหมือนเดิม · พนักงานบัญชีดูอย่างเดียว
--     ตัวอย่าง: พนักงานบัญชีเปิด QT-2026-0005 ดูราคา/พิมพ์ได้ · กด save/send/confirm/cancel/copy → ถูกปฏิเสธ
-- ---------------------------------------------------------------------
create or replace function public.require_quotation_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'chief_accountant') then
    raise exception 'ส่ง/ยืนยัน/ยกเลิกใบเสนอราคาได้เฉพาะผู้บริหารหรือหัวหน้าบัญชี' using errcode = 'insufficient_privilege';
  end if;
end;
$$;

create or replace function public.require_quotation_draft_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'chief_accountant', 'planner') then
    raise exception 'ทำร่างใบเสนอราคาได้เฉพาะผู้บริหาร หัวหน้าบัญชี หรือวางแผน' using errcode = 'insufficient_privilege';
  end if;
end;
$$;

-- อ่านรายการในใบ: แยกจากสิทธิ์ทำร่าง (เดิมใช้ require_quotation_draft_position)
CREATE OR REPLACE FUNCTION public.quotation_item_lines(target_quotation_id uuid)
 RETURNS TABLE(id uuid, quotation_id uuid, sku_id uuid, sku_code text, sku_name text, quantity integer, packaging_level smallint, packaging_unit_name text, base_units integer, requested_delivery_date date, sort_order smallint, notes text, price_missing boolean, unit_price numeric, agreed_unit_price numeric, line_amount numeric, unit_price_per_level numeric, needs_price_approval boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  show_price boolean := public.can_see_billing();
begin
  -- ชุด 27: อ่านรายการได้ทุกคนที่เปิดใบเสนอราคาได้ (รวมพนักงานบัญชี = ดูอย่างเดียว) · ราคายังซ่อนตาม can_see_billing
  if not (public.can_see_billing() or public.has_position('planner')) then
    raise exception 'ดูใบเสนอราคาได้เฉพาะผู้บริหาร บัญชี หรือวางแผน' using errcode = 'insufficient_privilege';
  end if;
  return query
  select item.id, item.quotation_id, item.sku_id, sku.code, sku.name, item.quantity, item.packaging_level,
         level.unit_name, item.base_units, item.requested_delivery_date, item.sort_order, item.notes,
         item.unit_price is null,
         case when show_price then item.unit_price end,
         case when show_price then item.agreed_unit_price end,
         case when show_price then round(item.base_units * item.unit_price, 2) end,
         case when show_price then round(item.unit_price * item.base_units / item.quantity, 4) end,
         case when show_price then (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) end
  from public.quotation_items as item
  join public.skus as sku on sku.id = item.sku_id
  left join public.sku_packaging_levels as level on level.sku_id = item.sku_id and level.level = item.packaging_level
  where item.quotation_id = target_quotation_id
  order by item.sort_order;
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
  ('202612211000', 'accounting_levels_payment_approval')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612211000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
