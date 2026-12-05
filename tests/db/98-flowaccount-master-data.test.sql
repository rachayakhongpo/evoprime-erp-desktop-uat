-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 13: บัญชีโรงงาน A — รหัสผู้ติดต่อ CU/SP · ฟิลด์ FlowAccount · จับคู่ลูกค้า=Supplier · ผังบัญชี · หมวดค่าใช้จ่าย · บันทึกส่งออก
-- รันผ่าน: npm run test:db (ต่อจาก 97)
-- ผู้ใช้: ...01 ผู้บริหาร · ...03 จัดซื้อ · ...06 วางแผน · ...08 แพ็ค · ...0c การเงิน (สร้างในเทสต์ 95)
-- =====================================================================

create schema test;
grant usage on schema test to authenticated, anon;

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
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || suffix, false)
$$;
create function test.customer() returns uuid language sql as $$
  select customer_id from public.skus where code = 'SKU-TEST-01'
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- รหัสผู้ติดต่อ + ฟิลด์
-- ---------------------------------------------------------------------
select test.assert(
  not exists (select 1 from public.customers where contact_code !~ '^CU-[0-9]{4}$')
    and not exists (select 1 from public.suppliers where contact_code !~ '^SP-[0-9]{4}$')
    and (select branch_code from public.customers where id = test.customer()) = '00000'
    and (select business_type from public.customers where id = test.customer()) = 'juristic',
  'ทุกรายมีรหัส CU-0001 / SP-0001 · สาขาเริ่มต้น 00000 สำนักงานใหญ่ · นิติบุคคล');

set role authenticated;
select test.as_user('0c');
insert into public.customers (name, business_type, tax_id, billing_address, postal_code, mobile_phone)
values ('บริษัท ลูกค้าใหม่ จำกัด', 'juristic', '0105558096348', '141/12 ถ.สุรวงศ์ บางรัก กรุงเทพฯ', '10500', '0812345678');
select test.assert(
  (select contact_code from public.customers where name = 'บริษัท ลูกค้าใหม่ จำกัด')
    = 'CU-' || lpad((select count(*) from public.customers)::text, 4, '0'),
  'การเงินเพิ่มลูกค้าได้ → รหัส CU ถัดไปอัตโนมัติ');
select test.expect_error($$update public.customers set contact_code = 'CU-9999' where name = 'บริษัท ลูกค้าใหม่ จำกัด'$$, '23514',
  'แก้รหัสผู้ติดต่อไม่ได้');
select test.expect_error($$update public.customers set branch_code = '1' where name = 'บริษัท ลูกค้าใหม่ จำกัด'$$, '23514',
  'รหัสสาขาต้อง 5 หลัก');
select test.expect_error($$update public.customers set postal_code = '105' where name = 'บริษัท ลูกค้าใหม่ จำกัด'$$, '23514',
  'รหัสไปรษณีย์ต้อง 5 หลัก');
select test.assert((select count(*) from public.suppliers) > 0, 'การเงินเห็นรายชื่อ Supplier (ทำค่าใช้จ่าย/เจ้าหนี้)');
insert into public.suppliers (name, tax_id, payment_terms_days, bank_name, bank_account_name, bank_account_number,
                              bank_branch_code, bank_branch_name, bank_account_type)
values ('บริษัท ลูกค้าใหม่ จำกัด (ฝ่ายขายวัตถุดิบ)', '0105558096348', 45, 'ธนาคารกสิกรไทย', 'บริษัท ลูกค้าใหม่ จำกัด',
        '1234567890', '0001', 'สีลม', 'ออมทรัพย์');
select test.assert(
  (select contact_code from public.suppliers where tax_id = '0105558096348') like 'SP-____',
  'Supplier ใหม่ได้รหัส SP อัตโนมัติ');

-- ---------------------------------------------------------------------
-- แถวส่งออกผู้ติดต่อ + จับคู่ลูกค้า = Supplier
-- ---------------------------------------------------------------------
select test.as_user('08');
select test.expect_error($$select count(*) from public.flowaccount_contact_rows()$$, '42501', 'ฝ่ายแพ็คดึงข้อมูลส่งออกไม่ได้');
select test.expect_error($$select public.link_supplier_to_customer(gen_random_uuid(), null)$$, '42501', 'ฝ่ายแพ็คจับคู่ไม่ได้');
select test.as_user('0c');
create temporary table rows_before as select * from public.flowaccount_contact_rows();
grant select on rows_before to authenticated;
select test.assert(
  (select contact_type from rows_before where business_name = 'บริษัท ลูกค้าใหม่ จำกัด') = 'ลูกค้า'
    and (select contact_type from rows_before where business_name = 'บริษัท ลูกค้าใหม่ จำกัด (ฝ่ายขายวัตถุดิบ)') = 'ผู้จำหน่าย'
    and (select business_type from rows_before where business_name = 'บริษัท ลูกค้าใหม่ จำกัด') = 'นิติบุคคล'
    and (select credit_days from rows_before where contact_id = test.customer()) = 30
    and (select count(*) from rows_before where last_exported_at is null) = (select count(*) from rows_before),
  'แถวส่งออก: ลูกค้า/ผู้จำหน่าย · นิติบุคคล · เครดิตลูกค้าจากเงื่อนไขการเงิน (30) · ยังไม่เคยส่ง');
select public.link_supplier_to_customer(
  (select id from public.suppliers where tax_id = '0105558096348'),
  (select id from public.customers where name = 'บริษัท ลูกค้าใหม่ จำกัด'));
create temporary table rows_linked as select * from public.flowaccount_contact_rows();
grant select on rows_linked to authenticated;
select test.assert(
  (select count(*) from rows_linked where tax_id = '0105558096348') = 1
    and (select contact_type || '|' || contact_code from rows_linked where tax_id = '0105558096348')
        = 'ผู้จำหน่ายและลูกค้า|' || (select contact_code from public.customers where name = 'บริษัท ลูกค้าใหม่ จำกัด')
    and (select bank_name || '|' || credit_days from rows_linked where tax_id = '0105558096348') = 'ธนาคารกสิกรไทย|45',
  'จับคู่แล้ว = รายเดียว "ผู้จำหน่ายและลูกค้า" รหัส CU · ธนาคาร/เครดิตจาก Supplier เมื่อลูกค้าไม่มี');
select test.expect_error(
  $$select public.link_supplier_to_customer((select id from public.suppliers where tax_id is distinct from '0105558096348' limit 1),
    (select id from public.customers where name = 'บริษัท ลูกค้าใหม่ จำกัด'))$$,
  '23505', 'ลูกค้า 1 รายจับคู่ Supplier ได้รายเดียว');

-- บันทึกการส่งออก
select public.record_flowaccount_export('contacts', 'FlowAccount-ผู้ติดต่อ-2026-12-02.xlsx', 1,
  jsonb_build_array(jsonb_build_object('contact_kind', 'customer',
    'contact_id', (select id from public.customers where name = 'บริษัท ลูกค้าใหม่ จำกัด'),
    'contact_code', (select contact_code from public.customers where name = 'บริษัท ลูกค้าใหม่ จำกัด'),
    'snapshot', jsonb_build_object('ชื่อธุรกิจ', 'บริษัท ลูกค้าใหม่ จำกัด', 'เบอร์มือถือ', '0812345678'))),
  null, null, null, 'มือถือการเงิน');
select test.assert(
  (select last_exported_at is not null and last_snapshot ->> 'เบอร์มือถือ' = '0812345678'
   from public.flowaccount_contact_rows() where business_name = 'บริษัท ลูกค้าใหม่ จำกัด')
    and (select created_by from public.flowaccount_exports where export_type = 'contacts') = '00000000-0000-0000-0000-00000000000c'
    and (select count(*) from public.v_flowaccount_exports) = 1,
  'บันทึกว่าส่งแล้ว (ผู้ส่ง เวลา ข้อมูลที่ส่ง) → ครั้งหน้าไม่ส่งซ้ำ + เทียบแก้ไขหลังส่งได้');

-- สินค้า
select test.assert(
  exists (select 1 from public.flowaccount_product_rows() where sku_code = 'SKU-TEST-01' and unit_name is not null),
  'แถวสินค้า: รหัส SKU · ชื่อ · หน่วยเล็กสุด');

-- ---------------------------------------------------------------------
-- ผังบัญชี + หมวดค่าใช้จ่าย
-- ---------------------------------------------------------------------
select test.assert(
  (select count(*) from public.flowaccount_accounts) = 121
    and (select name from public.flowaccount_accounts where code = '51111.01') = 'ซื้อสินค้า'
    and (select count(*) from public.expense_categories) = 10
    and (select account_code from public.expense_categories where name = 'ค่าไฟฟ้า') = '53031.01',
  'ผังบัญชี 121 บัญชีจากแม่แบบจริง · หมวดเริ่มต้น 10 หมวดผูกรหัส (ค่าไฟฟ้า → 53031.01)');
insert into public.expense_categories (name, account_code) values ('ค่าตรวจวิเคราะห์แล็บ', '53070');
select test.expect_error($$insert into public.expense_categories (name, account_code) values ('ผิดรหัส', '99999')$$, '23503',
  'หมวดต้องผูกรหัสที่มีในผังบัญชี');
select test.as_user('08');
select test.expect_error($$insert into public.expense_categories (name, account_code) values ('แพ็คเพิ่ม', '59910')$$, '42501',
  'ฝ่ายแพ็คเพิ่มหมวดค่าใช้จ่ายไม่ได้');
select test.assert((select count(*) from public.flowaccount_exports) = 0, 'ฝ่ายแพ็คไม่เห็นประวัติส่งออก');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.expense_categories$$, '42501', 'anon อ่านหมวดค่าใช้จ่ายไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
