-- =====================================================================
-- MIGRATIONS-44 — คะแนนประเมิน 1–5
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql → MIGRATIONS-34-quotation-approval-workflow.sql → MIGRATIONS-35-rm-supplier-price.sql → MIGRATIONS-36-rd-handoffs.sql → MIGRATIONS-37-rd-requirements-trials.sql → MIGRATIONS-38-staff-secondary-positions.sql → MIGRATIONS-39-combined-staff-access.sql → MIGRATIONS-40-session-profile.sql → MIGRATIONS-41-rd-tasting-people-assessments.sql → MIGRATIONS-42-people-checklists-onboarding.sql → MIGRATIONS-43-people-assessment-forms.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ทดสอบคะแนนประเมินตนเองและประเมินเพื่อนร่วมงานใน Sandbox
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202701071000_assessment_rating_scale.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000', '202612281000', '202612291000', '202612301000', '202612311000', '202701011000', '202701021000', '202701031000', '202701041000', '202701051000', '202701061000')) <> 56 then
    raise exception 'ต้องรัน MIGRATIONS-43-people-assessment-forms.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202701071000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202701071000_assessment_rating_scale.sql
-- #####################################################################

create or replace function public.save_employee_assessment_response(
  target_employee uuid, answers jsonb, strengths_note text, support_note text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  is_self boolean := actor = target_employee;
  keys text[] := case when is_self
    then array['accuracy','deadline','discipline','confidentiality','problem_solving']
    else array['clarity','handoff','cooperation','ownership','attitude'] end;
  period date := date_trunc('month', now() at time zone 'Asia/Bangkok')::date;
begin
  if actor is null or not public.is_active_staff() then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ส่งแบบประเมิน' using errcode = 'insufficient_privilege';
  end if;
  if target_employee is null or (not is_self and not exists (
    select 1 from public.profiles p where p.id = target_employee
      and p.is_active and p.position_code <> 'developer'
  )) then
    raise exception 'เลือกบัญชีพนักงานที่เปิดใช้งาน';
  end if;
  if jsonb_typeof(answers) is distinct from 'object' then
    raise exception 'รูปแบบข้อมูลการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if not (answers ?& keys) or answers - keys <> '{}'::jsonb or exists (
    select 1 from jsonb_each(answers) as item
    where item.value not in ('1'::jsonb, '2'::jsonb, '3'::jsonb, '4'::jsonb, '5'::jsonb)
  ) then
    raise exception 'กรุณาตรวจคำตอบให้ครบทุกเกณฑ์' using errcode = 'invalid_parameter_value';
  end if;
  insert into public.employee_assessment_responses
    (reviewer_id, subject_id, period_start, criteria, strengths, support_needed)
  values
    (actor, target_employee, period, answers, nullif(btrim(strengths_note), ''), nullif(btrim(support_note), ''))
  on conflict (reviewer_id, subject_id, period_start) do update
  set criteria = excluded.criteria, strengths = excluded.strengths,
      support_needed = excluded.support_needed, updated_at = now();
end;
$$;
revoke all on function public.save_employee_assessment_response(uuid,jsonb,text,text) from public, anon;
grant execute on function public.save_employee_assessment_response(uuid,jsonb,text,text) to authenticated;

-- Correct installment labels on databases that already ran suite 26.
create or replace function public.create_advance_invoice(
  target_po_id uuid,
  invoice_type text,
  vat_percent numeric default 7,
  invoiced_on date default null,
  due_date date default null,
  amount numeric default null,
  notes text default null
)
returns public.invoices
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.invoices;
  customer_po public.customer_purchase_orders;
  terms public.customer_po_payment_terms;
  order_subtotal numeric;
  percent numeric;
  goods numeric;
  balance record;
  invoice_date date := coalesce(invoiced_on, (now() at time zone 'Asia/Bangkok')::date);
  label text;
begin
  perform public.require_billing_position();
  if coalesce(invoice_type, '') not in ('deposit', 'pre_delivery') then
    raise exception 'ชนิดงวดไม่ถูกต้อง (มัดจำ / งวดก่อนส่ง)' using errcode = 'check_violation';
  end if;
  if coalesce(vat_percent, -1) not in (0, 7) then
    raise exception 'VAT ต้องเป็น 7%% หรือ 0%%' using errcode = 'check_violation';
  end if;
  select * into customer_po from public.customer_purchase_orders where id = target_po_id for update;
  if customer_po.id is null or customer_po.status <> 'open' then
    raise exception 'ออกใบแจ้งหนี้งวดได้เฉพาะ PO ลูกค้าที่ยังเปิดอยู่' using errcode = 'check_violation';
  end if;
  select * into terms from public.customer_po_payment_terms where customer_po_id = target_po_id;
  order_subtotal := public.customer_po_order_subtotal(target_po_id);
  if order_subtotal is null then
    raise exception 'ยังมีรายการใน PO ที่ไม่มีราคา — ใส่ราคาที่หน้า PO ลูกค้าก่อน' using errcode = 'check_violation';
  end if;
  percent := case when invoice_type = 'deposit' then coalesce(terms.deposit_percent, 0) else coalesce(terms.pre_delivery_percent, 0) end;
  goods := coalesce(round(amount, 2), round(order_subtotal * percent / 100, 2));
  if goods is null or goods <= 0 then
    raise exception 'PO นี้ไม่มี%ตามเงื่อนไข — ตั้งเงื่อนไขชำระ หรือใส่ยอดเอง',
      case when invoice_type = 'deposit' then 'มัดจำ' else 'งวดก่อนส่ง' end using errcode = 'check_violation';
  end if;
  select * into balance from public.customer_po_advance_balance(target_po_id);
  if balance.advance_invoiced + goods > order_subtotal then
    raise exception 'ยอดงวดรวมเกินยอด PO (%)', trim(to_char(order_subtotal, 'FM999,999,990.00')) using errcode = 'check_violation';
  end if;
  if due_date is not null and due_date < invoice_date then
    raise exception 'วันครบกำหนดต้องไม่ก่อนวันออกใบแจ้งหนี้' using errcode = 'check_violation';
  end if;
  label := case when invoice_type = 'deposit' then 'เงินมัดจำ' else 'งวดก่อนส่งสินค้า' end
    || case when amount is null then ' ' || trim_scale(percent)::text || '%' else '' end
    || ' ตาม ' || customer_po.document_number
    || coalesce(' (PO ลูกค้า ' || nullif(btrim(customer_po.customer_reference), '') || ')', '');
  insert into public.invoices (customer_id, customer_po_id, invoice_type, invoiced_on, credit_days, due_date, vat_percent,
                               goods_amount, advance_deduction, subtotal, vat_amount, total_amount, notes)
  values (customer_po.customer_id, target_po_id, create_advance_invoice.invoice_type, invoice_date,
          coalesce(create_advance_invoice.due_date, invoice_date) - invoice_date, coalesce(create_advance_invoice.due_date, invoice_date),
          create_advance_invoice.vat_percent, goods, 0, goods, round(goods * create_advance_invoice.vat_percent / 100, 2),
          goods + round(goods * create_advance_invoice.vat_percent / 100, 2), nullif(btrim(create_advance_invoice.notes), ''))
  returning * into saved;
  insert into public.invoice_items (invoice_id, line_type, description, customer_po_id, amount, sort_order)
  values (saved.id, 'installment', label, target_po_id, goods, 10);
  return saved;
end;
$$;

notify pgrst, 'reload schema';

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
  ('202701071000', 'assessment_rating_scale')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202701071000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
