-- =====================================================================
-- เทสต์ฐานข้อมูล: Code สาร · ต้นทุน BOM · ความลับสูตร Blueprint 11.2 · สิทธิ์เขียน · audit
-- รันผ่าน: npm run test:db (tests/db/run-db-tests.sh)
-- วิธีจำลองผู้ใช้: set role authenticated + set request.jwt.claim.sub = <user id> (เหมือน request จริงของ Supabase)
-- ตัวเลขตัวอย่างตรงกับ tests/unit/bom-cost.test.js:
--   Batch 30 kg ได้ 9,000 ซอง · กล่อง = 30 ซอง · ลัง = 30 กล่อง
--   ต้นทุนมาตรฐาน 10,610 บาท/Batch · 1,061 บาท/ลัง · ขายลังละ 2,250 → กำไร 52.84%
-- =====================================================================

-- ---------------------------------------------------------------------
-- ตัวช่วยเทสต์ (schema test ไม่อยู่บน Supabase จริง)
-- ---------------------------------------------------------------------
create schema test;
grant usage on schema test to authenticated, anon;

create function test.assert(condition boolean, message text) returns void language plpgsql as $$
begin
  if condition is not true then
    raise exception 'เทสต์ไม่ผ่าน: %', message;
  end if;
end;
$$;

-- ผู้ใช้ทดสอบ 1 คนต่อตำแหน่ง (+ 1 คนยังไม่มีตำแหน่ง)
create table test.users (position_code text primary key, user_id uuid not null);
insert into test.users values
  ('executive',       '00000000-0000-0000-0000-000000000001'),
  ('rd',              '00000000-0000-0000-0000-000000000002'),
  ('purchasing',      '00000000-0000-0000-0000-000000000003'),
  ('warehouse',       '00000000-0000-0000-0000-000000000004'),
  ('qc',              '00000000-0000-0000-0000-000000000005'),
  ('planner',         '00000000-0000-0000-0000-000000000006'),
  ('production',      '00000000-0000-0000-0000-000000000007'),
  ('packing',         '00000000-0000-0000-0000-000000000008'),
  ('assistant',       '00000000-0000-0000-0000-000000000009'),
  ('factory_manager', '00000000-0000-0000-0000-00000000000a'),
  ('none',            '00000000-0000-0000-0000-00000000000b');
grant select on test.users to authenticated;

-- สมัคร login → trigger ต้องสร้าง profile ให้อัตโนมัติ
insert into auth.users (id, email, raw_user_meta_data)
select user_id, position_code || '@test.local', jsonb_build_object('full_name', 'ทดสอบ ' || position_code)
from test.users;

select test.assert(
  (select count(*) from public.profiles where position_code is null) = 11,
  'สมัครใหม่ต้องได้ profile ที่ยังไม่มีตำแหน่ง');
select test.assert(
  (select full_name from public.profiles where id = '00000000-0000-0000-0000-000000000001') = 'ทดสอบ executive',
  'ชื่อจาก raw_user_meta_data.full_name');

-- ผู้ดูแล (ไม่ผ่าน RLS) ตั้งผู้บริหารคนแรก — วิธีเดียวกับคู่มือใน README
update public.profiles set position_code = 'executive'
where id = '00000000-0000-0000-0000-000000000001';

-- ---------------------------------------------------------------------
-- ผู้บริหารกำหนดตำแหน่งให้คนอื่นผ่าน RLS
-- ---------------------------------------------------------------------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';

update public.profiles as profile set position_code = test_user.position_code
from test.users as test_user
where profile.id = test_user.user_id and test_user.position_code not in ('executive', 'none');

select test.assert(
  (select count(*) from public.profiles where position_code is not null) = 10,
  'ผู้บริหารกำหนดตำแหน่งได้ 10 คน');

-- ---------------------------------------------------------------------
-- ผู้บริหารสร้างข้อมูลหลัก + BOM (ผ่าน RLS)
-- ---------------------------------------------------------------------
insert into public.material_groups (name) values ('วิตามิน');

select public.create_material('วิตามินซี', 'raw_material', 'kg',
  (select id from public.material_groups where name = 'วิตามิน'));
select public.create_material('คอลลาเจนไดเปปไทด์', 'raw_material', 'kg');
select public.create_material('ซองฟอยล์ 10x7', 'packaging', 'pcs');
select public.create_material('กล่องกระดาษ 30 ซอง', 'packaging', 'pcs');
select public.create_material('ซิลิก้าเจล 1 g', 'desiccant', 'pcs');
select public.create_material('ลังกระดาษ 30 กล่อง', 'packaging', 'pcs');

select test.assert(
  (select string_agg(code, ',' order by code) from public.materials)
    = 'M-0001,M-0002,M-0003,M-0004,M-0005,M-0006',
  'Code สารรันต่อเนื่อง M-0001..M-0006');

-- ส่ง Code มาเองไม่ได้ ระบบออกเลขถัดไปให้
insert into public.materials (code, category_code, stock_unit) values ('M-7777', 'other', 'pcs');
select test.assert(
  exists (select 1 from public.materials where code = 'M-0007')
    and not exists (select 1 from public.materials where code = 'M-7777'),
  'ระบบไม่ใช้ Code ที่ผู้ใช้ส่งมา');

-- แก้ Code ภายหลังไม่ได้
do $$
begin
  update public.materials set code = 'M-9999' where code = 'M-0001';
  raise exception 'SHOULD_HAVE_FAILED';
exception when check_violation then null;
end;
$$;

-- ชื่อซ้ำ (ต่างตัวพิมพ์/ช่องว่าง) ไม่ได้
do $$
begin
  perform public.create_material('  วิตามินซี ', 'raw_material', 'kg');
  raise exception 'SHOULD_HAVE_FAILED';
exception when unique_violation then null;
end;
$$;

-- ผู้ทำ+เวลา: ระบบใส่ผู้บริหารให้เอง แม้ส่ง created_by ปลอมมา
insert into public.suppliers (name, created_by)
values ('บริษัท ทดสอบซัพพลาย จำกัด', '00000000-0000-0000-0000-000000000007');
select test.assert(
  (select created_by from public.suppliers where name = 'บริษัท ทดสอบซัพพลาย จำกัด')
    = '00000000-0000-0000-0000-000000000001',
  'created_by ต้องเป็นผู้ที่ login จริง ไม่ใช่ค่าที่ส่งมา');

insert into public.material_suppliers (material_id, supplier_id, supplier_item_name)
select material.id, supplier.id, 'Ascorbic Acid 99%'
from public.materials as material, public.suppliers as supplier
where material.code = 'M-0001';

-- ราคามาตรฐาน + ราคาซื้อล่าสุด (บาท/หน่วยสต็อก)
insert into public.material_prices (material_id, price_type, unit_price, effective_from)
select material.id, price.price_type, price.unit_price, current_date - 1
from (values
  ('M-0001', 'standard', 120), ('M-0002', 'standard', 400), ('M-0003', 'standard', 0.5),
  ('M-0004', 'standard', 3),   ('M-0005', 'standard', 0.2), ('M-0006', 'standard', 15),
  ('M-0001', 'last_purchase', 130), ('M-0002', 'last_purchase', 380)
) as price (code, price_type, unit_price)
join public.materials as material on material.code = price.code;

-- ราคาเก่ากว่า และราคาอนาคต ต้องไม่ถูกใช้
insert into public.material_prices (material_id, price_type, unit_price, effective_from)
select id, 'standard', 999, current_date - 30 from public.materials where code = 'M-0001'
union all
select id, 'standard', 888, current_date + 30 from public.materials where code = 'M-0001';

insert into public.customers (name, contact_name) values ('ลูกค้าทดสอบ จำกัด', 'คุณเอ');
insert into public.customer_finance_terms (customer_id, credit_days, deposit_percent)
select id, 30, 50 from public.customers;

insert into public.skus (code, name, customer_id)
select 'SKU-TEST-01', 'คอลลาเจนผสมวิตามินซี ซอง 3.33 g', id from public.customers;

insert into public.sku_packaging_levels (sku_id, level, unit_name, units_per_level_below)
select sku.id, level.level, level.unit_name, level.units_per_level_below
from public.skus as sku,
  (values (1, 'ซอง', 1), (2, 'กล่อง', 30), (3, 'ลัง', 30)) as level (level, unit_name, units_per_level_below);

-- ขายลังละ 2,250 บาท (= 2.50 บาท/ซอง)
insert into public.sku_prices (sku_id, packaging_level, unit_price, effective_from)
select id, 3, 2250, current_date - 1 from public.skus;

insert into public.boms (sku_id, version, batch_size, batch_unit, output_base_units_per_batch)
select id, 1, 30, 'kg', 9000 from public.skus;

insert into public.bom_items (bom_id, material_id, usage_basis, packaging_level, quantity, sort_order)
select bom.id, material.id, item.usage_basis, item.packaging_level, item.quantity, item.sort_order
from public.boms as bom,
  (values
    ('M-0001', 'per_batch', null::smallint, 25, 1),
    ('M-0002', 'per_batch', null, 5, 2),
    ('M-0003', 'per_packaging_level', 1, 1, 3),
    ('M-0004', 'per_packaging_level', 2, 1, 4),
    ('M-0005', 'per_packaging_level', 2, 1, 5),
    ('M-0006', 'per_packaging_level', 3, 1, 6)
  ) as item (code, usage_basis, packaging_level, quantity, sort_order)
join public.materials as material on material.code = item.code;

-- % สูตร: 25/30 = 83.3333% · 5/30 = 16.6667%
insert into public.bom_item_formula_percentages (bom_item_id, percentage)
select item.id, case material.code when 'M-0001' then 83.333333 else 16.666667 end
from public.bom_items as item
join public.materials as material on material.id = item.material_id
where material.code in ('M-0001', 'M-0002');

-- ---------------------------------------------------------------------
-- ต้นทุน BOM (Blueprint 11.3)
-- ---------------------------------------------------------------------
select test.assert(
  (select standard_cost_per_batch from public.v_bom_costs) = 10610,
  'ต้นทุนมาตรฐาน/Batch = 10,610 (ใช้ราคา 120 ล่าสุด ไม่ใช่ 999 เก่า หรือ 888 อนาคต)');
select test.assert(
  (select round(standard_cost_per_base_unit, 4) from public.v_bom_costs) = 1.1789,
  'ต้นทุนมาตรฐาน/ซอง = 1.1789');
select test.assert(
  (select round(standard_cost_per_top_level_unit, 4) from public.v_bom_costs) = 1061,
  'ต้นทุนมาตรฐาน/ลัง = 1,061');
select test.assert(
  (select missing_standard_price_count from public.v_bom_costs) = 0, 'ราคามาตรฐานครบ');
-- ราคาซื้อล่าสุดมีแค่ 2 รายการ → ต้องบอกว่าไม่ครบ 4 รายการ (ไม่เดาเป็น 0)
select test.assert(
  (select missing_last_purchase_price_count from public.v_bom_costs) = 4,
  'ราคาซื้อล่าสุดไม่ครบ 4 รายการ');
select test.assert(
  (select standard_cost_per_batch from public.v_bom_cost_by_category where category_code = 'packaging')
    = 5550,
  'ต้นทุนบรรจุภัณฑ์/Batch = 4,500 + 900 + 150 = 5,550');
select test.assert(
  (select standard_cost_per_batch from public.v_bom_cost_by_category where category_code = 'desiccant')
    = 60,
  'ต้นทุนกันชื้น/Batch = 300 × 0.20 = 60');
select test.assert(
  (select round(sale_price_per_base_unit, 4) from public.v_bom_gross_profit) = 2.5,
  'ราคาขาย/ซอง = 2,250 / 900 = 2.50');
select test.assert(
  (select round(gross_margin_percent, 2) from public.v_bom_gross_profit) = 52.84,
  'กำไรขั้นต้น 52.84%');

-- ---------------------------------------------------------------------
-- BOM เวอร์ชัน: เปิดใช้ · เปิดเวอร์ชันใหม่ → เวอร์ชันเก่าถูกเก็บ
-- ---------------------------------------------------------------------
select public.activate_bom(id) from public.boms where version = 1;
select test.assert(
  (select status from public.boms where version = 1) = 'active'
    and (select activated_by from public.boms where version = 1) = '00000000-0000-0000-0000-000000000001',
  'BOM v1 เปิดใช้ พร้อมบันทึกผู้เปิด');

-- กติกา (migration ชุด 3): BOM ที่ยังไม่เคยถูกใช้ (ไม่มีใบสั่งผลิต/การจองอ้างถึง) แก้ทับได้แม้เปิดใช้แล้ว
-- ส่วน "เคยใช้แล้วแก้ไม่ได้" ทดสอบใน 30-bom-formula-reschedule.test.sql
update public.bom_items set quantity = 26 where sort_order = 1;
update public.boms set batch_size = 40 where version = 1;
select test.assert(
  (select quantity from public.bom_items where sort_order = 1) = 26
    and (select batch_size from public.boms where version = 1) = 40,
  'BOM ที่เปิดใช้แต่ยังไม่เคยใช้ผลิต แก้ทับได้');
update public.bom_items set quantity = 25 where sort_order = 1;
update public.boms set batch_size = 30 where version = 1;

insert into public.boms (sku_id, version, batch_size, batch_unit, output_base_units_per_batch)
select id, 2, 30, 'kg', 9000 from public.skus;
insert into public.bom_items (bom_id, material_id, usage_basis, quantity)
select bom.id, material.id, 'per_batch', 30
from public.boms as bom, public.materials as material
where bom.version = 2 and material.code = 'M-0001';
select public.activate_bom(id) from public.boms where version = 2;
select test.assert(
  (select string_agg(version || ':' || status, ',' order by version) from public.boms)
    = '1:archived,2:active',
  'เปิด v2 แล้ว v1 ต้องเป็น archived');

reset role;

-- ---------------------------------------------------------------------
-- ความลับสูตร: ตรวจทุกตำแหน่ง (รันด้วยสิทธิ์ของผู้ใช้นั้น ๆ)
-- ---------------------------------------------------------------------
create function test.check_visibility(
  label text,
  expect_names boolean,
  expect_percentages boolean,
  expect_costs boolean,
  expect_sales_finance boolean,
  expect_suppliers boolean
) returns void language plpgsql as $$
declare
  row_count integer;
begin
  -- Code + ปริมาณใน BOM ทุกตำแหน่งต้องเห็น (ใช้ทำใบชั่ง/ใบเบิก)
  select count(*) into row_count from public.v_materials where code ~ '^M-[0-9]{4,}$';
  perform test.assert(row_count = 7, label || ': ต้องเห็น Code สารทั้ง 7');
  select count(*) into row_count from public.v_bom_items where quantity > 0;
  perform test.assert(row_count = 7, label || ': ต้องเห็นปริมาณใน BOM');

  -- ชื่อสารจริง
  select count(*) into row_count from public.v_materials where material_name is not null;
  perform test.assert((row_count > 0) = expect_names, label || ': ชื่อสารใน v_materials');
  select count(*) into row_count from public.v_bom_items where material_name is not null;
  perform test.assert((row_count > 0) = expect_names, label || ': ชื่อสารใน v_bom_items');
  select count(*) into row_count from public.material_secrets;
  perform test.assert((row_count > 0) = expect_names, label || ': ตาราง material_secrets');
  select count(*) into row_count from public.material_groups;
  perform test.assert((row_count > 0) = expect_names, label || ': กลุ่มสาร');
  select count(*) into row_count from public.v_materials where material_group_name is not null;
  perform test.assert((row_count > 0) = expect_names, label || ': ชื่อกลุ่มใน v_materials');
  select count(*) into row_count from public.material_suppliers;
  perform test.assert((row_count > 0) = expect_names, label || ': ชื่อสินค้าของ Supplier');

  -- สูตร %
  select count(*) into row_count from public.v_bom_items where formula_percentage is not null;
  perform test.assert((row_count > 0) = expect_percentages, label || ': % ใน v_bom_items');
  select count(*) into row_count from public.bom_item_formula_percentages;
  perform test.assert((row_count > 0) = expect_percentages, label || ': ตาราง % สูตร');

  -- ต้นทุน
  select count(*) into row_count from public.material_prices;
  perform test.assert((row_count > 0) = expect_costs, label || ': ราคาสาร');
  select count(*) into row_count from public.v_material_latest_prices;
  perform test.assert((row_count > 0) = expect_costs, label || ': ราคาล่าสุด');
  select count(*) into row_count from public.v_bom_costs;
  perform test.assert((row_count > 0) = expect_costs, label || ': ต้นทุน BOM');
  select count(*) into row_count from public.v_bom_cost_by_category;
  perform test.assert((row_count > 0) = expect_costs, label || ': ต้นทุนแยกประเภท');

  -- ราคาขาย / การเงินลูกค้า / กำไร
  select count(*) into row_count from public.sku_prices;
  perform test.assert((row_count > 0) = expect_sales_finance, label || ': ราคาขาย');
  select count(*) into row_count from public.customer_finance_terms;
  perform test.assert((row_count > 0) = expect_sales_finance, label || ': เครดิต/มัดจำลูกค้า');
  select count(*) into row_count from public.v_bom_gross_profit;
  perform test.assert((row_count > 0) = expect_sales_finance, label || ': กำไรขั้นต้น');
  select count(*) into row_count from public.audit_log;
  perform test.assert((row_count > 0) = expect_sales_finance, label || ': audit_log (ผู้บริหารเท่านั้น)');

  -- Supplier
  select count(*) into row_count from public.suppliers;
  perform test.assert((row_count > 0) = expect_suppliers, label || ': รายชื่อ Supplier');

  -- ข้อมูลทั่วไปทุกตำแหน่งเห็น
  select count(*) into row_count from public.production_rooms;
  perform test.assert(row_count = 8, label || ': ห้องผลิต 8 ห้อง');
  select count(*) into row_count from public.storage_locations where location_type in ('main', 'awaiting_packing', 'fg');
  perform test.assert(row_count = 3, label || ': ห้องคลังเริ่มต้นชุด 1 (คลังหลัก รอแพ็ค FG) 3 ห้อง');
  select count(*) into row_count from public.skus;
  perform test.assert(row_count = 1, label || ': SKU');
  select count(*) into row_count from public.sku_packaging_levels;
  perform test.assert(row_count = 3, label || ': หน่วยบรรจุ');
  select count(*) into row_count from public.customers;
  perform test.assert(row_count = 1, label || ': ลูกค้า');
end;
$$;
grant execute on function test.check_visibility(text, boolean, boolean, boolean, boolean, boolean)
  to authenticated;

-- ผลที่คาดตาม Blueprint 11.2: (ชื่อสาร, สูตร %, ต้นทุน, ราคาขาย/การเงิน, Supplier)
create table test.expected_visibility (
  position_code text primary key,
  names boolean, percentages boolean, costs boolean, sales_finance boolean, suppliers boolean
);
insert into test.expected_visibility values
  ('executive',       true,  true,  true,  true,  true),
  ('rd',              true,  true,  true,  false, true),
  ('purchasing',      true,  false, true,  false, true),
  ('warehouse',       true,  false, false, false, true),
  ('qc',              true,  false, false, false, true),
  ('planner',         false, false, false, false, true),
  ('production',      false, false, false, false, false),
  ('packing',         false, false, false, false, false),
  ('assistant',       false, false, false, false, false),
  ('factory_manager', true,  false, false, false, true);

-- รันทีละตำแหน่ง (set role ต้องอยู่นอก function จึงใช้ \gexec สร้างคำสั่ง)
select format(
  'set role authenticated; set request.jwt.claim.sub = %L; '
  'select test.check_visibility(%L, %L, %L, %L, %L, %L); reset role;',
  test_user.user_id, expected.position_code, expected.names, expected.percentages,
  expected.costs, expected.sales_finance, expected.suppliers)
from test.expected_visibility as expected
join test.users as test_user using (position_code)
order by expected.position_code
\gexec

-- ---------------------------------------------------------------------
-- ผู้ใช้ที่ยังไม่มีตำแหน่ง: ไม่เห็นข้อมูลใด ๆ ยกเว้น profile ตัวเอง
-- ---------------------------------------------------------------------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000b';
select test.assert((select count(*) from public.v_materials) = 0, 'ไม่มีตำแหน่ง: ไม่เห็นสาร');
select test.assert((select count(*) from public.bom_items) = 0, 'ไม่มีตำแหน่ง: ไม่เห็น BOM');
select test.assert((select count(*) from public.customers) = 0, 'ไม่มีตำแหน่ง: ไม่เห็นลูกค้า');
select test.assert((select count(*) from public.profiles) = 1, 'ไม่มีตำแหน่ง: เห็นแค่ profile ตัวเอง');
reset role;

-- ---------------------------------------------------------------------
-- สิทธิ์เขียน
-- ---------------------------------------------------------------------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต

-- ผลิตเพิ่มสารไม่ได้
do $$
begin
  perform public.create_material('สารลับ', 'raw_material', 'kg');
  raise exception 'SHOULD_HAVE_FAILED';
exception when insufficient_privilege then null;
end;
$$;

-- ผลิตเลื่อนตำแหน่งตัวเองเป็นผู้บริหารไม่ได้ (RLS กรองแถวออก → แก้ได้ 0 แถว)
update public.profiles set position_code = 'executive'
where id = '00000000-0000-0000-0000-000000000007';
reset role;
select test.assert(
  (select position_code from public.profiles where id = '00000000-0000-0000-0000-000000000007')
    = 'production',
  'ผลิตต้องยกระดับสิทธิ์ตัวเองไม่ได้');

-- คลังเห็นชื่อสารได้ แต่แก้ชื่อไม่ได้ · ลบสารไม่ได้แม้เป็นผู้บริหาร (ไม่มี policy ลบ)
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000004';  -- คลัง
update public.material_secrets set name = 'แก้ชื่อ';
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';  -- ผู้บริหาร
delete from public.materials;
delete from public.customers;
reset role;
select test.assert(
  not exists (select 1 from public.material_secrets where name = 'แก้ชื่อ'), 'คลังแก้ชื่อสารไม่ได้');
select test.assert((select count(*) from public.materials) = 7, 'ลบสารไม่ได้');
select test.assert((select count(*) from public.customers) = 1, 'ลบลูกค้าไม่ได้');

-- ราคาเป็นประวัติ: จัดซื้อเพิ่มได้ แต่แก้ทับไม่ได้
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';  -- จัดซื้อ
insert into public.material_prices (material_id, price_type, unit_price)
select id, 'last_purchase', 0.55 from public.materials where code = 'M-0003';
update public.material_prices set unit_price = 1;
reset role;
select test.assert(
  (select count(*) from public.material_prices where unit_price = 1) = 0, 'ราคาแก้ทับไม่ได้');
select test.assert(
  (select count(*) from public.material_prices where unit_price = 0.55) = 1, 'จัดซื้อเพิ่มราคาได้');

-- ---------------------------------------------------------------------
-- ปิดใช้งานผู้ใช้ → หมดสิทธิ์ทันที
-- ---------------------------------------------------------------------
update public.profiles set is_active = false where id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';  -- R&D ที่ถูกปิด
select test.assert((select count(*) from public.material_secrets) = 0, 'ผู้ใช้ที่ถูกปิดไม่เห็นชื่อสาร');
select test.assert((select count(*) from public.bom_item_formula_percentages) = 0, 'ผู้ใช้ที่ถูกปิดไม่เห็น %');
reset role;

-- ---------------------------------------------------------------------
-- ไม่ได้ login (anon): ถูกปฏิเสธทุกตาราง/วิว
-- ---------------------------------------------------------------------
set role anon;
do $$
declare
  relation_name text;
begin
  foreach relation_name in array array[
    'materials', 'material_secrets', 'bom_items', 'bom_item_formula_percentages', 'profiles',
    'customers', 'v_materials', 'v_bom_items', 'v_bom_costs', 'audit_log'
  ] loop
    begin
      execute format('select count(*) from public.%I', relation_name);
      raise exception 'anon อ่าน % ได้ — ต้องไม่ได้', relation_name;
    exception when insufficient_privilege then null;
    end;
  end loop;
end;
$$;
reset role;

-- ---------------------------------------------------------------------
-- audit_log บันทึกทุกการเปลี่ยนแปลง พร้อมผู้ทำ
-- ---------------------------------------------------------------------
select test.assert(
  exists (
    select 1 from public.audit_log
    where table_name = 'material_secrets' and action = 'insert'
      and changed_by = '00000000-0000-0000-0000-000000000001'
  ),
  'audit_log บันทึกการเพิ่มชื่อสารโดยผู้บริหาร');

-- เก็บกวาด schema ทดสอบ
set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
