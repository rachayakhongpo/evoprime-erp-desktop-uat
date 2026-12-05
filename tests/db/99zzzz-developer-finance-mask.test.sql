-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 29: ผู้พัฒนาระบบไม่เห็นราคาขาย/ยอดเงิน/ใบแจ้งหนี้/รับเงิน/ค่าใช้จ่าย (คำตอบ PR #36 ข้อ 1)
-- รันผ่าน: npm run test:db (ต่อจาก 99zzz — ผู้พัฒนาระบบ ...0f สร้างไว้แล้ว) · ข้อมูลตัวอย่างเท่านั้น
-- ผู้ใช้: ...01 ผู้บริหาร · ...0f ผู้พัฒนาระบบ
-- ตรวจ: ดูในฐานะผู้บริหาร/หัวหน้าบัญชี/พนักงานบัญชี/ผู้จัดการโรงงาน → ตารางเงิน 0 แถว
--       quotation_sku_prices ถูกปฏิเสธ · LINE เหตุการณ์การเงินถูกซ่อน · audit ไม่มีแถวตารางเงิน
--       หน้าอื่นยังเห็นตามปกติ (ลูกค้า ใบสั่งผลิต) · ผู้บริหารตัวจริงยังเห็นครบ
-- =====================================================================
create schema test;
grant usage on schema test to authenticated, anon, service_role;
create function test.assert(condition boolean, message text) returns void language plpgsql as $$
begin
  if condition is not true then
    raise exception 'เทสต์ไม่ผ่าน: %', message;
  end if;
end;
$$;
create function test.expect_error(statement text, expected_state text, label text)
returns void language plpgsql as $$
begin
  execute statement;
  raise exception 'SHOULD_HAVE_FAILED';
exception when others then
  if sqlstate <> expected_state then
    raise exception 'เทสต์ไม่ผ่าน: % — ได้ % (%) แทน %', label, sqlstate, sqlerrm, expected_state;
  end if;
end;
$$;
create function test.as_user(suffix text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || suffix, false);
$$;
-- นับแถวที่มองเห็นในตารางเงินทุกตาราง (รวมกัน)
create function test.finance_row_count() returns bigint language sql as $$
  select (select count(*) from public.invoices) + (select count(*) from public.invoice_items)
       + (select count(*) from public.receipts) + (select count(*) from public.receipt_allocations)
       + (select count(*) from public.billing_notes) + (select count(*) from public.billing_note_items)
       + (select count(*) from public.billing_payments) + (select count(*) from public.quotation_items)
       + (select count(*) from public.customer_po_item_prices) + (select count(*) from public.customer_po_payment_terms)
       + (select count(*) from public.expenses) + (select count(*) from public.expense_lines)
       + (select count(*) from public.expense_payments) + (select count(*) from public.sku_prices)
       + (select count(*) from public.customer_finance_terms)
$$;
create function test.check_finance_hidden(label text) returns void language plpgsql as $$
begin
  perform test.assert(not public.can_see_billing(), label || ': ตัวตรวจใบแจ้งหนี้/รับเงิน = ไม่เห็น');
  perform test.assert(not public.can_see_sales_and_finance(), label || ': ตัวตรวจราคาขาย = ไม่เห็น');
  perform test.assert(not public.can_see_expense('manual'), label || ': ตัวตรวจค่าใช้จ่าย = ไม่เห็น');
  perform test.assert(test.finance_row_count() = 0, label || ': ตารางเงินทุกตาราง 0 แถว');
  perform test.expect_error('select * from public.quotation_sku_prices()', '42501', label || ': ราคาตกลงต่อ SKU');
  perform test.assert(not exists (select 1 from public.notifications where public.is_finance_notification(event_type)),
    label || ': ไม่เห็น LINE เหตุการณ์การเงิน');
  perform test.assert(not exists (select 1 from public.audit_log
                                  where table_name in ('invoices', 'receipts', 'billing_payments', 'expenses', 'sku_prices')),
    label || ': audit ไม่มีแถวตารางเงิน');
  -- หน้าอื่นยังเปิดได้ตามปกติ
  perform test.assert((select count(*) from public.production_orders) > 0, label || ': ยังเห็นใบสั่งผลิต');
end;
$$;
grant execute on function test.finance_row_count() to authenticated;
grant execute on function test.check_finance_hidden(text) to authenticated;

-- ข้อความ LINE ตัวอย่าง: การเงิน 1 + ทั่วไป 1 (ข้อมูลตัวอย่าง)
select test.as_user('01');
insert into public.notifications (event_type, document_number, message, dedupe_key)
values ('expense_payment_approval', 'EXP-TEST-0001', 'รออนุมัติจ่าย EXP-TEST-0001 · 32,100 บาท', 'test-29-finance'),
       ('qc_failed', 'LOT-TEST-0001', 'QC ไม่ผ่าน LOT-TEST-0001', 'test-29-general');

set role authenticated;

-- ผู้บริหารตัวจริง: เห็นเงินครบ
select test.as_user('01');
select test.assert(public.can_see_billing() and public.can_see_sales_and_finance(), 'ผู้บริหารเห็นการเงิน');
select test.assert(test.finance_row_count() > 0, 'ผู้บริหารเห็นแถวตารางเงิน');
select test.assert((select count(*) from public.notifications where dedupe_key like 'test-29-%') = 2,
  'ผู้บริหารเห็น LINE ทั้ง 2 ข้อความ');
select count(*) from public.quotation_sku_prices();

-- ผู้พัฒนาระบบ: มุมมองตัวเอง + ดูในฐานะตำแหน่งที่มีสิทธิ์เงิน
select test.as_user('0f');
select test.check_finance_hidden('มุมมองตัวเอง');
select public.set_view_as_position('executive');
select test.check_finance_hidden('ในฐานะผู้บริหาร');
select test.assert((select count(*) from public.notifications where dedupe_key = 'test-29-general') = 1,
  'ในฐานะผู้บริหาร: ยังเห็น LINE ทั่วไป');
select test.assert((select count(*) from public.customers) > 0, 'ในฐานะผู้บริหาร: ยังเห็นลูกค้า');
select public.set_view_as_position('chief_accountant');
select test.check_finance_hidden('ในฐานะหัวหน้าบัญชี');
select public.set_view_as_position('finance');
select test.check_finance_hidden('ในฐานะพนักงานบัญชี');
select public.set_view_as_position('factory_manager');
select test.check_finance_hidden('ในฐานะผู้จัดการโรงงาน');
select public.set_view_as_position(null);

-- ผู้บริหารยังเห็น audit ตารางเงิน
select test.as_user('01');
select test.assert(exists (select 1 from public.audit_log where table_name in ('invoices', 'receipts', 'billing_payments')),
  'ผู้บริหารเห็น audit ตารางเงิน');

reset role;
delete from public.notifications where dedupe_key like 'test-29-%';
set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
