-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 27: ตำแหน่งบัญชี 3 ระดับ + อนุมัติ/ไม่อนุมัติจ่าย + LINE บัญชี + สิทธิ์ใบเสนอราคา + ล็อกเริ่มผลิต + ยกเลิกใบเสร็จเปิด PO กลับ + ค้นหา IV/RC
-- รันผ่าน: npm run test:db (ต่อจาก 99z — ใช้ PO มัดจำ/ใบเสร็จของ 99z) · ข้อมูลตัวอย่างเท่านั้น
-- ผู้ใช้: ...01 ผู้บริหาร · ...06 วางแผน · ...08 แพ็ค · ...0a ผู้จัดการโรงงาน · ...0c พนักงานบัญชี · ...0d หัวหน้าบัญชี (สร้างใน 99m)
-- ตัวอย่างหลัก: วงเงินหัวหน้าบัญชี 50,000 → บิล 3,210 หัวหน้าอนุมัติได้ · บิล 64,200 ผู้บริหารเท่านั้น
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
create function test.payee() returns uuid language sql stable as $$
  select id from public.suppliers where supplier_kind = 'general_payee' order by created_at limit 1
$$;
create function test.category() returns uuid language sql stable as $$
  select id from public.expense_categories order by created_at limit 1
$$;
create function test.expense(note text) returns uuid language sql stable as $$
  select id from public.expenses where internal_note = note
$$;
-- บันทึกค่าใช้จ่าย 1 บรรทัด (ยอดก่อน VAT) · ตัวอย่าง 3,000 + VAT 7% = 3,210
create function test.record(note text, amount numeric, paid boolean default false) returns uuid language sql as $$
  select (public.record_expense(test.payee(), current_date,
    jsonb_build_array(jsonb_build_object('category_id', test.category(), 'description', note, 'unit_price', amount, 'vat_type', '7%')),
    array['general/expense/2026-12/s27-' || md5(note) || '.jpg'], 30, null, null, null, note,
    case when paid then current_date end, case when paid then 'cash' end, 'มือถือทดสอบ')).id
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;

-- ---------------------------------------------------------------------
-- ก) ตำแหน่ง: การเงินเดิม = พนักงานบัญชี · เพิ่มหัวหน้าบัญชี
-- ---------------------------------------------------------------------
select test.assert((select name_th from public.positions where code = 'finance') = 'พนักงานบัญชี'
    and (select name_th from public.positions where code = 'chief_accountant') = 'หัวหน้าบัญชี',
  'ตำแหน่ง: finance = พนักงานบัญชี · chief_accountant = หัวหน้าบัญชี');
select test.assert((select position_code from public.profiles where id = '00000000-0000-0000-0000-00000000000c') = 'finance',
  'บัญชีเดิมตำแหน่งการเงิน = พนักงานบัญชี (code เดิม ไม่ต้องย้ายข้อมูล)');

set role authenticated;
select test.as_user('0d');
select test.assert(public.can_see_billing() and public.is_accounting_lead() and not public.can_see_sales_and_finance(),
  'หัวหน้าบัญชี: เห็นเอกสารการเงิน · เป็นหัวหน้า · ไม่เห็นต้นทุน/กำไร');
select test.assert((select count(*) from public.invoices) > 0, 'หัวหน้าบัญชีเห็นใบแจ้งหนี้');
insert into public.customers (name) values ('ลูกค้าเพิ่มโดยหัวหน้าบัญชี');
select test.as_user('0c');
select test.assert(public.can_see_billing() and not public.is_accounting_lead(), 'พนักงานบัญชี: เห็นเอกสาร แต่ไม่ใช่หัวหน้า');

-- ตั้งค่าบัญชี: พนักงานบัญชีแก้ไม่ได้ (RLS = ไม่มีแถวถูกแก้) · หัวหน้าบัญชีแก้ได้
update public.accounting_settings set payment_approval_limit = 1;
select test.assert((select payment_approval_limit from public.accounting_settings) = 50000, 'พนักงานบัญชีแก้วงเงินไม่ได้');
select test.as_user('0d');
update public.accounting_settings set payment_approval_limit = 50000, expense_approval_limit = 5000;
select test.assert((select updated_by from public.accounting_settings) = '00000000-0000-0000-0000-00000000000d',
  'หัวหน้าบัญชีแก้ตั้งค่าได้ (บันทึกผู้แก้)');

-- ---------------------------------------------------------------------
-- ข) อนุมัติจ่าย
-- ---------------------------------------------------------------------
-- 1) พนักงานบัญชีบันทึกบิล 3,210 (ไม่เกินวงเงินค่าใช้จ่าย 5,000 → ค้างจ่ายทันที) แต่ยังจ่ายไม่ได้จนกว่าอนุมัติจ่าย
select test.as_user('0c');
select test.record('ชุด27-เล็ก', 3000);
select test.assert((select status = 'approved' and payment_approved_at is null and payment_approval_level = 'chief_accountant'
                    from public.v_expenses where id = test.expense('ชุด27-เล็ก')),
  'บิล 3,210: ค้างจ่าย · ยังไม่อนุมัติจ่าย · ระดับหัวหน้าบัญชีอนุมัติได้');
select test.expect_error($$select public.record_expense_payment(test.expense('ชุด27-เล็ก'), current_date, 3210, 'transfer')$$,
  '23514', 'พนักงานบัญชีบันทึกจ่ายบิลที่ยังไม่อนุมัติจ่ายไม่ได้');
select test.expect_error($$select public.approve_expense_payment(test.expense('ชุด27-เล็ก'))$$, '42501',
  'พนักงานบัญชีอนุมัติจ่ายไม่ได้');
select test.as_user('0a');
select test.expect_error($$select public.approve_expense_payment(test.expense('ชุด27-เล็ก'))$$, '42501',
  'ผู้จัดการโรงงานอนุมัติจ่ายไม่ได้');
select test.as_user('0d');
select public.approve_expense_payment(test.expense('ชุด27-เล็ก'), 'ตรวจใบกำกับแล้ว', 'มือถือหัวหน้าบัญชี');
select test.assert((select payment_approved_by = '00000000-0000-0000-0000-00000000000d' and payment_approved_at is not null
                           and payment_approval_device = 'มือถือหัวหน้าบัญชี' and payment_approval_note = 'ตรวจใบกำกับแล้ว'
                           and payment_approved_by_name is not null
                    from public.v_expenses where id = test.expense('ชุด27-เล็ก')),
  'หัวหน้าบัญชีอนุมัติจ่าย: ชื่อ เวลา อุปกรณ์ หมายเหตุ');
select test.expect_error($$select public.approve_expense_payment(test.expense('ชุด27-เล็ก'))$$, '23514', 'อนุมัติจ่ายซ้ำไม่ได้');
select test.as_user('0c');
select public.record_expense_payment(test.expense('ชุด27-เล็ก'), current_date, 3210, 'transfer');
select test.assert((select status from public.expenses where id = test.expense('ชุด27-เล็ก')) = 'paid',
  'อนุมัติจ่ายแล้ว → พนักงานบัญชีบันทึกจ่ายได้');

-- 2) บิลเกินวงเงินหัวหน้าบัญชี: 60,000 + VAT = 64,200 → ผู้บริหารเท่านั้น
select test.as_user('0a');
select test.record('ชุด27-ใหญ่', 60000);
select test.as_user('01');
select public.decide_expense(test.expense('ชุด27-ใหญ่'), true, 'อนุมัติซื้อ', 'แท็บเล็ตผู้บริหาร');
select test.assert((select payment_approval_level from public.v_expenses where id = test.expense('ชุด27-ใหญ่')) = 'executive',
  'บิล 64,200 เกินวงเงิน → ระดับผู้บริหาร');
select test.as_user('0d');
select test.expect_error($$select public.approve_expense_payment(test.expense('ชุด27-ใหญ่'))$$, '42501',
  'หัวหน้าบัญชีอนุมัติจ่ายเกินวงเงินไม่ได้');
select test.expect_error($$select public.record_expense_payment(test.expense('ชุด27-ใหญ่'), current_date, 1000, 'transfer')$$, '23514',
  'หัวหน้าบัญชีบันทึกจ่ายบิลเกินวงเงินที่ยังไม่อนุมัติไม่ได้');
select test.as_user('01');
select public.approve_expense_payment(test.expense('ชุด27-ใหญ่'), null, 'แท็บเล็ตผู้บริหาร');
select test.assert((select payment_approved_by from public.expenses where id = test.expense('ชุด27-ใหญ่'))
                   = '00000000-0000-0000-0000-000000000001', 'ผู้บริหารอนุมัติจ่ายเกินวงเงินได้');

-- 3) ปรับวงเงิน (ตั้งค่าได้): 70,000 → หัวหน้าบัญชีอนุมัติ 64,200 ได้
select test.as_user('0d');
update public.accounting_settings set payment_approval_limit = 70000;
select test.assert(public.can_approve_payment(64200) and not public.can_approve_payment(70000.01), 'วงเงินใหม่ 70,000 มีผลทันที');
update public.accounting_settings set payment_approval_limit = 50000;

-- 4) แยกหน้าที่: หัวหน้าบัญชีอนุมัติจ่ายบิลที่ตัวเองบันทึกไม่ได้
select test.record('ชุด27-หัวหน้าบันทึก', 1000);
select test.expect_error($$select public.approve_expense_payment(test.expense('ชุด27-หัวหน้าบันทึก'))$$, '42501',
  'หัวหน้าบัญชีอนุมัติจ่ายบิลตัวเองไม่ได้');

-- 5) หัวหน้าบัญชีบันทึกจ่ายบิลคนอื่นในวงเงิน = อนุมัติจ่ายพร้อมกัน
select test.as_user('0c');
select test.record('ชุด27-จ่ายเลย', 2000);
select test.as_user('0d');
select public.record_expense_payment(test.expense('ชุด27-จ่ายเลย'), current_date, 2140, 'transfer', null, 'มือถือหัวหน้าบัญชี');
select test.assert((select status = 'paid' and payment_approval_note = 'อนุมัติพร้อมบันทึกจ่าย'
                           and payment_approved_by = '00000000-0000-0000-0000-00000000000d'
                    from public.expenses where id = test.expense('ชุด27-จ่ายเลย')), 'บันทึกจ่าย = อนุมัติจ่ายพร้อมกัน');

-- 6) เงินสดย่อยที่จ่ายไปแล้วตอนบันทึก (ไม่เกิน 5,000) — พนักงานบัญชีบันทึกได้ เก็บหมายเหตุให้ตรวจย้อน
select test.as_user('0c');
select test.record('ชุด27-เงินสดย่อย', 300, true);
select test.assert((select status = 'paid' and payment_approval_note = 'เงินสดย่อย จ่ายแล้วตอนบันทึก'
                           and payment_approved_by = '00000000-0000-0000-0000-00000000000c'
                    from public.expenses where id = test.expense('ชุด27-เงินสดย่อย')), 'เงินสดย่อยจ่ายแล้ว: เก็บผู้บันทึก + หมายเหตุ');

-- 7) ยอดเพิ่มหลังอนุมัติจ่าย → ต้องอนุมัติใหม่ · ยอดลด ไม่ต้อง
select test.record('ชุด27-แก้ยอด', 1000);
select test.as_user('0d');
select public.approve_expense_payment(test.expense('ชุด27-แก้ยอด'));
reset role;
update public.expenses set net_payable = net_payable - 70 where id = test.expense('ชุด27-แก้ยอด');
select test.assert((select payment_approved_at is not null from public.expenses where id = test.expense('ชุด27-แก้ยอด')),
  'ยอดลด (เช่น คืนของ) ยังอนุมัติอยู่');
update public.expenses set net_payable = net_payable + 500 where id = test.expense('ชุด27-แก้ยอด');
select test.assert((select payment_approved_at is null and payment_approval_note like 'ยอดเพิ่มจาก%'
                    from public.expenses where id = test.expense('ชุด27-แก้ยอด')), 'ยอดเพิ่ม → ล้างการอนุมัติจ่าย');
set role authenticated;

-- 8) ไม่อนุมัติจ่าย (ต้องมีเหตุผล) → บันทึกจ่ายไม่ได้ → พนักงานบัญชีส่งใหม่ → อนุมัติได้
select test.as_user('0c');
select test.record('ชุด27-ไม่อนุมัติ', 1500);
select test.expect_error($$select public.reject_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'), 'x')$$, '42501',
  'พนักงานบัญชีไม่อนุมัติจ่ายไม่ได้');
select test.as_user('0d');
select test.expect_error($$select public.reject_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'), '  ')$$, '23514',
  'ไม่อนุมัติต้องมีเหตุผล');
select public.reject_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'), 'ยอดไม่ตรงใบกำกับ', 'มือถือหัวหน้าบัญชี');
select test.assert((select payment_rejected_by = '00000000-0000-0000-0000-00000000000d' and payment_rejected_at is not null
                           and payment_rejection_reason = 'ยอดไม่ตรงใบกำกับ' and payment_rejection_device = 'มือถือหัวหน้าบัญชี'
                           and payment_rejected_by_name is not null and payment_approved_at is null
                    from public.v_expenses where id = test.expense('ชุด27-ไม่อนุมัติ')),
  'ไม่อนุมัติจ่าย: ชื่อ เวลา อุปกรณ์ เหตุผล');
select test.expect_error($$select public.record_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'), current_date, 1605, 'transfer')$$,
  '23514', 'ไม่อนุมัติแล้ว → หัวหน้าบัญชีบันทึกจ่ายไม่ได้ (ต้องส่งใหม่ก่อน)');
select test.expect_error($$select public.reject_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'), 'ซ้ำ')$$, '23514',
  'ไม่อนุมัติซ้ำไม่ได้');
select test.as_user('08');
select test.expect_error($$select public.resubmit_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'))$$, '42501',
  'ฝ่ายแพ็คส่งใหม่ไม่ได้');
select test.as_user('0c');
select public.resubmit_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'), 'แนบใบกำกับใหม่แล้ว');
select test.assert((select payment_rejected_at is null and payment_rejection_reason is null
                           and payment_approval_note = 'ส่งขออนุมัติจ่ายใหม่: แนบใบกำกับใหม่แล้ว'
                    from public.expenses where id = test.expense('ชุด27-ไม่อนุมัติ')), 'ส่งใหม่ → ล้างเหตุผล กลับไปรออนุมัติ');
select test.as_user('0d');
select public.approve_expense_payment(test.expense('ชุด27-ไม่อนุมัติ'), null, 'มือถือหัวหน้าบัญชี');
select test.assert((select payment_approved_at is not null from public.expenses where id = test.expense('ชุด27-ไม่อนุมัติ')),
  'ส่งใหม่แล้วอนุมัติจ่ายได้');

-- 9) LINE: รออนุมัติจ่าย (ในวงเงิน → กลุ่มบัญชี · เกินวงเงิน → กลุ่มผู้บริหาร) · ไม่อนุมัติ → กลุ่มบัญชี
reset role;
select test.assert(exists (select 1 from public.line_groups where code = 'accounting' and name = 'ERP-บัญชี'),
  'มีกลุ่ม LINE ERP-บัญชี');
select test.assert((select count(*) = 1 from public.notifications
                    where event_type = 'expense_payment_approval' and link = '#/expenses/' || test.expense('ชุด27-เล็ก')
                      and message like 'รออนุมัติจ่าย % 3,210.00 บาท ครบ __/__/____'),
  'บิล 3,210 รออนุมัติจ่าย → แจ้ง (ใคร/อะไร/เท่าไร/ครบเมื่อไร)');
select test.assert((select count(*) = 1 from public.notifications
                    where event_type = 'expense_payment_approval_executive' and link = '#/expenses/' || test.expense('ชุด27-ใหญ่')
                      and message like 'รออนุมัติจ่าย %64,200.00 บาท%'),
  'บิล 64,200 เกินวงเงิน → แจ้งแบบผู้บริหาร (หลังผ่านอนุมัติค่าใช้จ่าย)');
select test.assert(not exists (select 1 from public.notifications
                               where link in ('#/expenses/' || test.expense('ชุด27-เงินสดย่อย'),
                                              '#/expenses/' || test.expense('ชุด27-ใหญ่'))
                                 and event_type = 'expense_payment_approval'),
  'เงินสดย่อยที่จ่ายแล้ว / บิลใหญ่ ไม่ส่งเข้ากลุ่มบัญชี');
select test.assert((select count(*) = 1 from public.notifications
                    where event_type = 'expense_payment_rejected' and link = '#/expenses/' || test.expense('ชุด27-ไม่อนุมัติ')
                      and message like 'ไม่อนุมัติจ่าย %1,605.00 บาท: ยอดไม่ตรงใบกำกับ')
    and (select count(*) = 1 from public.notifications
         where event_type = 'expense_payment_approval' and link = '#/expenses/' || test.expense('ชุด27-ไม่อนุมัติ')
           and message like 'ส่งขออนุมัติจ่ายใหม่ %'),
  'ไม่อนุมัติ + ส่งใหม่ → แจ้งทั้งสองครั้ง');
select test.assert((select string_agg(rule_group.event_type || '=' || line_group.code, ',' order by rule_group.event_type)
                    from public.notification_rule_groups as rule_group
                    join public.line_groups as line_group on line_group.id = rule_group.line_group_id
                    where rule_group.event_type like 'expense_payment_%')
                   = 'expense_payment_approval=accounting,expense_payment_approval_executive=executive,expense_payment_rejected=accounting',
  'ผูกกลุ่ม: ในวงเงิน/ไม่อนุมัติ → บัญชี · เกินวงเงิน → ผู้บริหาร');
set role authenticated;

-- ---------------------------------------------------------------------
-- ซ) ใบเสนอราคา: พนักงานบัญชีดูอย่างเดียว · หัวหน้าบัญชีทำ/ส่งได้ (เทสต์ใน 99x/99y/99z)
-- ---------------------------------------------------------------------
select test.as_user('0c');
select test.assert((select count(*) > 0 from public.v_quotations)
    and (select count(*) > 0 from public.quotation_item_lines((select id from public.quotations order by created_at limit 1))),
  'พนักงานบัญชีเปิดดูใบเสนอราคา + รายการได้');
select test.expect_error($$select public.copy_quotation((select id from public.quotations order by created_at limit 1))$$, '42501',
  'พนักงานบัญชีคัดลอกใบเสนอราคาไม่ได้');
select test.expect_error($$select public.save_quotation(null, (select customer_id from public.quotations order by created_at limit 1),
  current_date + 30, '[]'::jsonb)$$, '42501', 'พนักงานบัญชีทำใบเสนอราคาไม่ได้');
select test.expect_error($$select public.cancel_quotation((select id from public.quotations where status = 'draft' order by created_at limit 1), 'x')$$,
  '42501', 'พนักงานบัญชียกเลิกใบเสนอราคาไม่ได้');

-- ---------------------------------------------------------------------
-- มุมมองตำแหน่ง (view-as): ผู้บริหารสลับเป็นหัวหน้าบัญชี/พนักงานบัญชี → สิทธิ์ตามตำแหน่งนั้น
-- ---------------------------------------------------------------------
reset role;
update public.profiles set can_switch_role = true where id = '00000000-0000-0000-0000-000000000001';
set role authenticated;
select test.as_user('01');
select public.set_view_as_position('chief_accountant');
select test.assert(public.is_accounting_lead() and not public.has_position('executive') and public.can_approve_payment(50000)
    and not public.can_approve_payment(50000.01), 'มองเป็นหัวหน้าบัญชี: อนุมัติจ่ายได้ในวงเงินเท่านั้น');
select public.set_view_as_position('finance');
select test.assert(public.can_see_billing() and not public.is_accounting_lead() and not public.can_approve_payment(1),
  'มองเป็นพนักงานบัญชี: เห็นเอกสาร แต่อนุมัติจ่ายไม่ได้');
select public.set_view_as_position(null);

-- ---------------------------------------------------------------------
-- ปิดเดือน: พนักงานบัญชีปิดไม่ได้ (หัวหน้าบัญชีปิดได้ — เทสต์ใน 99m)
-- ---------------------------------------------------------------------
select test.as_user('0c');
select test.expect_error($$select public.close_accounting_period((date_trunc('month', current_date) - interval '1 month')::date,
  '[{"storage_path": "x"}]')$$, '42501', 'พนักงานบัญชีปิดเดือนไม่ได้');

-- ---------------------------------------------------------------------
-- จ) ค้นหากลาง: IV / RC (เห็นเฉพาะตำแหน่งที่เห็นเอกสารการเงิน)
-- ---------------------------------------------------------------------
select test.as_user('0c');
select test.assert((select count(*) > 0 and bool_and(link like '#/invoices/%') from public.global_search('IV-2026')
                    where entity_type = 'invoice'), 'ค้นหา IV → ลิงก์ใบแจ้งหนี้');
select test.assert((select count(*) > 0 and bool_and(link like '#/receipts/%' and subtitle like 'ใบเสร็จรับเงิน%')
                    from public.global_search('RC-2026') where entity_type = 'receipt'), 'ค้นหา RC → ลิงก์ใบเสร็จ');
insert into public.document_tags (entity_type, entity_id, tag)
select 'invoice', id, 'ลูกค้าVIP' from public.invoices order by document_number limit 1;
select test.assert((select count(*) = 1 from public.global_search('#ลูกค้าVIP') where entity_type = 'invoice'), 'แท็กบนใบแจ้งหนี้ค้นได้');
select test.as_user('08');
select test.assert(not exists (select 1 from public.global_search('IV-2026')) and not exists (select 1 from public.global_search('RC-2026')),
  'ฝ่ายแพ็คค้นไม่เจอ IV/RC');

-- ---------------------------------------------------------------------
-- ง) ยกเลิกใบเสร็จ → PO ลูกค้าที่ปิดแล้วเปิดกลับอัตโนมัติ + LINE ผู้บริหาร (PO มัดจำของ 99z ปิดแล้ว)
-- ---------------------------------------------------------------------
reset role;
create temporary table void_target as
select receipt.id as receipt_id, receipt.document_number, customer_po.id as po_id
from public.receipts as receipt
join public.receipt_allocations as allocation on allocation.receipt_id = receipt.id
join public.invoices as invoice on invoice.id = allocation.invoice_id
join public.customer_purchase_orders as customer_po on customer_po.id = invoice.customer_po_id
where customer_po.customer_reference = 'PO-DEP-001' and receipt.voided_at is null and invoice.invoice_type = 'delivery'
order by receipt.document_number limit 1;
grant select on void_target to authenticated;
select test.assert((select status from public.customer_purchase_orders where id = (select po_id from void_target)) = 'completed',
  'ก่อนยกเลิก: PO ปิดแล้ว (ส่งครบ + รับเงินครบ)');
set role authenticated;
select test.as_user('0c');
select public.void_receipt((select receipt_id from void_target), 'โอนเงินเด้ง');
reset role;
select test.assert((select status from public.customer_purchase_orders where id = (select po_id from void_target)) = 'open',
  'ยกเลิกใบเสร็จ → PO เปิดกลับอัตโนมัติ');
select test.assert((select count(*) = 1 from public.customer_po_events
                    where customer_po_id = (select po_id from void_target) and event_type = 'reopened'
                      and note = 'เปิดกลับอัตโนมัติ: ยกเลิกใบเสร็จ ' || (select document_number from void_target) || ' — โอนเงินเด้ง'
                      and created_by = '00000000-0000-0000-0000-00000000000c'),
  'ประวัติ PO: เปิดกลับ + เลข RC + เหตุผล + ผู้ทำ');
select test.assert((select count(*) = 1 from public.notifications
                    where event_type = 'customer_po_reopened_receipt_void' and link = '#/customer-pos/' || (select po_id from void_target)
                      and message like 'ยกเลิกใบเสร็จ ' || (select document_number from void_target) || '%โอนเงินเด้ง%')
    and exists (select 1 from public.notification_rule_groups as rule_group
                join public.line_groups as line_group on line_group.id = rule_group.line_group_id
                where rule_group.event_type = 'customer_po_reopened_receipt_void' and line_group.code = 'executive'),
  'LINE กลุ่มผู้บริหาร: ยกเลิกใบเสร็จ → เปิด PO กลับ');

-- ---------------------------------------------------------------------
-- ค) ล็อกเริ่มผลิตจนกว่ามัดจำเข้า (ค่าเริ่มต้นปิด = แค่เตือน)
-- ---------------------------------------------------------------------
select test.assert((select not deposit_production_lock_enabled from public.accounting_settings), 'ค่าเริ่มต้น: ปิดล็อก');
-- PO ใหม่ มัดจำ 30% ยังไม่ออกใบแจ้งหนี้ + ใบสั่งผลิตผูก PO
insert into public.boms (sku_id, version, batch_size, batch_unit, output_base_units_per_batch, status)
select id, 1, 10, 'kg', 1000, 'active' from public.skus where code = 'IV-SKU';
insert into public.customer_purchase_orders (customer_id, customer_reference, created_by)
select customer_id, 'PO-LOCK-001', '00000000-0000-0000-0000-000000000006' from public.skus where code = 'IV-SKU';
insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units, sort_order)
select (select id from public.customer_purchase_orders where customer_reference = 'PO-LOCK-001'), id, 1000, 1, 1000, 10
from public.skus where code = 'IV-SKU';
insert into public.production_orders (customer_po_item_id, sku_id, bom_id, planned_batch_count, status)
select item.id, item.sku_id, (select id from public.boms where sku_id = item.sku_id and status = 'active' limit 1), 1, 'draft'
from public.customer_po_items as item
join public.customer_purchase_orders as customer_po on customer_po.id = item.customer_po_id
where customer_po.customer_reference = 'PO-LOCK-001';
update public.production_orders set status = 'ready_to_produce'
where customer_po_item_id in (select item.id from public.customer_po_items as item
  join public.customer_purchase_orders as customer_po on customer_po.id = item.customer_po_id
  where customer_po.customer_reference = 'PO-LOCK-001');
select test.assert((select deposit_percent = 30 from public.customer_po_payment_terms as terms
                    join public.customer_purchase_orders as customer_po on customer_po.id = terms.customer_po_id
                    where customer_po.customer_reference = 'PO-LOCK-001'), 'PO ใหม่ได้มัดจำ 30% จากลูกค้า');
create function test.start_lock_order() returns void language sql as $$
  update public.production_orders set status = 'in_production'
  where customer_po_item_id in (select item.id from public.customer_po_items as item
    join public.customer_purchase_orders as customer_po on customer_po.id = item.customer_po_id
    where customer_po.customer_reference = 'PO-LOCK-001')
$$;
-- ปิดล็อก → เริ่มผลิตได้ (แค่เตือน) · ทดสอบแล้วถอยด้วย savepoint
begin;
select test.start_lock_order();
rollback;
update public.accounting_settings set deposit_production_lock_enabled = true;
select test.expect_error('select test.start_lock_order()', '23514', 'เปิดล็อก + มัดจำยังไม่เข้า → เริ่มผลิตไม่ได้');
-- ปิดการเตือนมัดจำทั้งระบบ → ล็อกไม่ทำงาน
update public.accounting_settings set deposit_hold_enabled = false;
begin;
select test.start_lock_order();
rollback;
update public.accounting_settings set deposit_hold_enabled = true;
-- มัดจำ 0% → ไม่ติดล็อก
update public.customer_po_payment_terms set deposit_percent = 0, pre_delivery_percent = 0
where customer_po_id = (select id from public.customer_purchase_orders where customer_reference = 'PO-LOCK-001');
begin;
select test.start_lock_order();
rollback;
update public.accounting_settings set deposit_production_lock_enabled = false;

reset role;
drop table void_target;
set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
