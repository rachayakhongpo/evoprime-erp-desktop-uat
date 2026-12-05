-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 24: คำตอบ PR #29 (mg · จอง FG ยกมา) + ใบเสนอราคา QT → PO ลูกค้า
-- รันผ่าน: npm run test:db (ต่อจาก 99w) · ข้อมูลตัวอย่างเท่านั้น
-- ผู้ใช้: ...01 ผู้บริหาร · ...0d หัวหน้าบัญชี (ชุด 27) · ...06 วางแผน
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
-- ไฟล์ตัวอย่างตามแม่แบบ v2 (ชื่อสมมติ)
grant execute on all functions in schema test to authenticated, anon, service_role;

-- ข้อมูลตัวอย่าง: ลูกค้า + SKU 3 ชั้น (ซอง → กล่อง 30 → ลัง 30 = 900 ซอง) + ราคาตกลง ลังละ 4,050 (= 4.50/ซอง)
reset role;
insert into public.customers (name) values ('ลูกค้า QT ตัวอย่าง');
insert into public.skus (code, name, customer_id) values ('QT-SKU', 'สินค้า QT ตัวอย่าง', (select id from public.customers where name = 'ลูกค้า QT ตัวอย่าง'));
insert into public.sku_packaging_levels (sku_id, level, unit_name, units_per_level_below)
select id, 1, 'ซอง', 1 from public.skus where code = 'QT-SKU'
union all select id, 2, 'กล่อง', 30 from public.skus where code = 'QT-SKU'
union all select id, 3, 'ลัง', 30 from public.skus where code = 'QT-SKU';
insert into public.sku_prices (sku_id, packaging_level, unit_price, effective_from)
select id, 3, 4050, current_date - 1 from public.skus where code = 'QT-SKU';

-- ---------------------------------------------------------------------
-- ก-4) หน่วย mg
-- ---------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
create temporary table test_result (label text, result jsonb);
grant all on test_result to authenticated;
insert into test_result select 'mg', public.import_initial_data('{
  "materials": [{"_row": 3, "name": "วิตามินตัวอย่าง mg", "category": "วัตถุดิบ", "stock_unit": "mg"},
                {"_row": 4, "name": "ผงหลักตัวอย่าง mg", "category": "วัตถุดิบ", "stock_unit": "kg"}],
  "skus": [{"_row": 3, "name": "สินค้า mg ตัวอย่าง", "code": "MG-SKU", "sachet_grams": "5", "bom_name": "สูตร mg"}],
  "boms": [{"_row": 3, "recipe": "สูตร mg", "batch_kg": "100", "material": "วิตามินตัวอย่าง mg", "item_type": "วัตถุดิบ", "percent": "0.5"},
           {"_row": 4, "recipe": "สูตร mg", "batch_kg": "100", "material": "ผงหลักตัวอย่าง mg", "item_type": "วัตถุดิบ", "percent": "99.5"}]
}'::jsonb, false, 'mg.xlsx', null, 'restricted/2026-12/mg.xlsx');
select test.assert((select (result ->> 'committed')::boolean from test_result where label = 'mg'),
  'นำเข้าสารหน่วย mg: ' || (select (result -> 'results')::text from test_result where label = 'mg'));
select test.assert((select item.quantity = 500000 from public.bom_items as item
                    join public.material_secrets as secret on secret.material_id = item.material_id
                    where secret.name = 'วิตามินตัวอย่าง mg'), 'Batch 100 kg × 0.5% = 0.5 kg = 500,000 mg');
select test.assert(public.weight_factor_from_kg('mg') = 1000000 and public.weight_factor_from_kg('g') = 1000
    and public.weight_factor_from_kg('pcs') is null, 'ตัวคูณหน่วย');
select test.assert((select density_kg_per_l = 1 from public.materials limit 1), 'ความหนาแน่นเริ่มต้น 1');
reset role;
select test.expect_error($$update public.materials set density_kg_per_l = 0 where code = 'M-0001'$$, '23514', 'ความหนาแน่นต้องมากกว่า 0');

-- ---------------------------------------------------------------------
-- ก-3) FG ยกมา จองให้ PO ลูกค้าที่เปิดอยู่
-- ---------------------------------------------------------------------
insert into public.customer_purchase_orders (customer_id, notes)
select id, 'PO ตัวอย่างสำหรับจอง' from public.customers where name = 'ลูกค้า QT ตัวอย่าง';
insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units)
select customer_po.id, sku.id, 2, 3, 1
from public.customer_purchase_orders as customer_po, public.skus as sku
where customer_po.notes = 'PO ตัวอย่างสำหรับจอง' and sku.code = 'QT-SKU';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
insert into test_result select 'fg', public.import_initial_data('{
  "fg_opening": [{"_row": 2, "sku": "QT-SKU", "cases": "1", "status": "พร้อมส่ง", "reserved_customer": "ลูกค้า QT ตัวอย่าง", "batch_reference": "B-RES"},
                 {"_row": 3, "sku": "MG-SKU", "sachets": "100", "status": "พร้อมส่ง", "reserved_customer": "ลูกค้า QT ตัวอย่าง", "batch_reference": "B-NOTE"}]
}'::jsonb, false, 'fg.xlsx', null, 'restricted/2026-12/fg.xlsx');
select test.assert((select (result ->> 'committed')::boolean from test_result where label = 'fg'),
  'FG ยกมา: ' || (select (result -> 'results')::text from test_result where label = 'fg'));
select test.assert((select lot.reserved_customer_po_id = customer_po.id
                    from public.lots as lot, public.customer_purchase_orders as customer_po
                    where lot.batch_reference = 'B-RES' and customer_po.notes = 'PO ตัวอย่างสำหรับจอง'), 'มี PO เปิด = จองจริง');
select test.assert((select reserved_customer_po_id is null and notes like '%ยังไม่มี PO เปิด%' from public.lots where batch_reference = 'B-NOTE'),
  'ไม่มี PO ที่สั่ง SKU นี้ = หมายเหตุ');
select test.assert((select reserved_customer_po_number like 'CPO-%' from public.v_fg_available_lots where batch_reference = 'B-RES'),
  'Lot พร้อมส่งแสดง PO ที่จอง');
reset role;
-- ใบส่งของของ PO อื่นใช้ Lot ที่จองไม่ได้ · PO ที่จองใช้ได้
insert into public.customer_purchase_orders (customer_id, notes)
select id, 'PO อื่น' from public.customers where name = 'ลูกค้า QT ตัวอย่าง';
insert into public.delivery_notes (customer_id, customer_po_id)
select customer_po.customer_id, customer_po.id from public.customer_purchase_orders as customer_po where customer_po.notes = 'PO อื่น';
select test.expect_error($$insert into public.delivery_note_items (delivery_note_id, lot_id, sku_id, base_units)
  select note.id, lot.id, lot.sku_id, 10 from public.delivery_notes as note
  join public.customer_purchase_orders as customer_po on customer_po.id = note.customer_po_id and customer_po.notes = 'PO อื่น',
  public.lots as lot where lot.batch_reference = 'B-RES'$$, '23514', 'PO อื่นใช้ Lot ที่จองไม่ได้');
update public.customer_purchase_orders set status = 'cancelled', cancel_reason = 'ทดสอบปลดจอง' where notes = 'PO ตัวอย่างสำหรับจอง';
insert into public.delivery_note_items (delivery_note_id, lot_id, sku_id, base_units)
select note.id, lot.id, lot.sku_id, 10 from public.delivery_notes as note
join public.customer_purchase_orders as customer_po on customer_po.id = note.customer_po_id and customer_po.notes = 'PO อื่น',
public.lots as lot where lot.batch_reference = 'B-RES';
select test.assert(true, 'PO ที่จองยกเลิก = ปลดจองเอง');
delete from public.delivery_note_items where lot_id = (select id from public.lots where batch_reference = 'B-RES');

-- ---------------------------------------------------------------------
-- ข) ใบเสนอราคา
-- ---------------------------------------------------------------------
create function test.items(price numeric) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('sku_id', (select id from public.skus where code = 'QT-SKU'),
    'quantity', 50, 'packaging_level', 3, 'unit_price', price))
$$;
grant execute on function test.items(numeric) to authenticated;
set role authenticated;
-- ฝ่ายแพ็คทำ/เห็นใบเสนอราคาไม่ได้ (มีราคาขาย) · วางแผนทำร่างได้ตั้งแต่ชุด 25 (เทสต์ใน 99y)
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000008', false);
select test.expect_error($$select public.save_quotation(null, (select id from public.customers where name = 'ลูกค้า QT ตัวอย่าง'),
  current_date + 30, test.items(4.5))$$, '42501', 'ฝ่ายแพ็คทำใบเสนอราคาไม่ได้');

-- หัวหน้าบัญชี (ชุด 27 — พนักงานบัญชีทำ/ส่งไม่ได้แล้ว): ราคาเท่าราคาตกลง → ส่งได้เลย
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', false);
insert into test_result select 'qt1', to_jsonb(public.save_quotation(null,
  (select id from public.customers where name = 'ลูกค้า QT ตัวอย่าง'), current_date + 30, test.items(4.5), current_date + 14,
  7, 'เครดิต 30 วัน', 'ตัวอย่าง'));
select test.assert((select result ->> 'document_number' ~ '^QT-\d{4}-\d{4}$' from test_result where label = 'qt1'), 'เลข QT-ปี-0001');
select test.assert((select base_units = 45000 and agreed_unit_price = 4.5 and unit_price_per_level = 4050 and line_amount = 202500
                    and not needs_price_approval from public.v_quotation_items
                    where quotation_id = (select (result ->> 'id')::uuid from test_result where label = 'qt1')),
  '50 ลัง = 45,000 ซอง × 4.50 = 202,500 · ราคาตกลง 4.50');
select test.assert((select subtotal = 202500 and vat_amount = 14175 and total_amount = 216675 and effective_status = 'draft'
                    from public.v_quotations where id = (select (result ->> 'id')::uuid from test_result where label = 'qt1')), 'ยอดรวม + VAT 7%');
select test.assert((select status = 'sent' and price_approval_status = 'not_required'
                    from public.send_quotation((select (result ->> 'id')::uuid from test_result where label = 'qt1'))), 'ราคาไม่ต่ำกว่า = ส่งได้');
select test.expect_error(format($$select public.save_quotation(%L, (select id from public.customers where name = 'ลูกค้า QT ตัวอย่าง'),
  current_date + 30, test.items(4))$$, (select result ->> 'id' from test_result where label = 'qt1')), '23514', 'ส่งแล้วแก้ไม่ได้');

-- ราคาต่ำกว่าราคาตกลง → การเงินส่ง = รอผู้บริหาร
insert into test_result select 'qt2', to_jsonb(public.save_quotation(null,
  (select id from public.customers where name = 'ลูกค้า QT ตัวอย่าง'), current_date + 30, test.items(4.2)));
select test.assert((select status = 'draft' and price_approval_status = 'pending'
                    from public.send_quotation((select (result ->> 'id')::uuid from test_result where label = 'qt2'))),
  'ต่ำกว่าราคาตกลง = รอผู้บริหารอนุมัติ');
select test.expect_error(format($$select public.decide_quotation_price(%L, true)$$,
  (select result ->> 'id' from test_result where label = 'qt2')), '42501', 'การเงินอนุมัติราคาเองไม่ได้');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select test.expect_error(format($$select public.decide_quotation_price(%L, false)$$,
  (select result ->> 'id' from test_result where label = 'qt2')), '23514', 'ไม่อนุมัติต้องมีเหตุผล');
select test.assert((select status = 'sent' and price_approval_status = 'approved' and price_decision_device = 'iPad'
                    and price_decided_by = '00000000-0000-0000-0000-000000000001'
                    from public.decide_quotation_price((select (result ->> 'id')::uuid from test_result where label = 'qt2'), true, 'ลูกค้ารายใหญ่', 'iPad')),
  'ผู้บริหารอนุมัติ → ส่ง (ชื่อ เวลา อุปกรณ์)');

-- ผู้บริหารส่งเองราคาต่ำ = อนุมัติในตัว
insert into test_result select 'qt3', to_jsonb(public.save_quotation(null,
  (select id from public.customers where name = 'ลูกค้า QT ตัวอย่าง'), current_date + 30, test.items(4.0)));
select test.assert((select status = 'sent' and price_approval_status = 'approved' and price_decided_by = '00000000-0000-0000-0000-000000000001'
                    from public.send_quotation((select (result ->> 'id')::uuid from test_result where label = 'qt3'), 'PC')),
  'ผู้บริหารส่งเอง = อนุมัติในตัว');

-- ลูกค้ายืนยัน → PO ลูกค้า + ราคา
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', false);
insert into test_result select 'confirmed', to_jsonb(public.confirm_quotation(
  (select (result ->> 'id')::uuid from test_result where label = 'qt1'), 'PO-778', 'มือถือ'));
select test.assert((select customer_po.customer_reference = 'PO-778' and customer_po.requested_delivery_date = current_date + 14
                    and customer_po.notes like 'จาก QT-%' and customer_po.status = 'open'
                    from public.customer_purchase_orders as customer_po
                    where customer_po.id = (select (result ->> 'customer_po_id')::uuid from test_result where label = 'confirmed')),
  'แปลงเป็น PO ลูกค้า (เลข PO ลูกค้า · กำหนดส่ง · อ้างอิง QT)');
select test.assert((select item.ordered_quantity = 50 and item.ordered_packaging_level = 3 and item.ordered_base_units = 45000 and price.unit_price = 4.5
                    from public.customer_po_items as item join public.customer_po_item_prices as price on price.customer_po_item_id = item.id
                    where item.customer_po_id = (select (result ->> 'customer_po_id')::uuid from test_result where label = 'confirmed')),
  'รายการ + ราคา/ซอง ดึงมา');
select test.expect_error(format($$select public.cancel_quotation(%L, 'x')$$,
  (select result ->> 'id' from test_result where label = 'qt1')), '23514', 'ยืนยันแล้วยกเลิกไม่ได้');

-- หมดอายุ: ส่งแล้วเลยวันยืนราคา = expired · ยืนยันไม่ได้
reset role;
update public.quotations set valid_until = current_date - 1, quoted_on = current_date - 10
where id = (select (result ->> 'id')::uuid from test_result where label = 'qt3');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', false);
select test.assert((select effective_status = 'expired' from public.v_quotations
                    where id = (select (result ->> 'id')::uuid from test_result where label = 'qt3')), 'เลยวันยืนราคา = หมดอายุ');
select test.expect_error(format($$select public.confirm_quotation(%L)$$,
  (select result ->> 'id' from test_result where label = 'qt3')), '23514', 'หมดอายุยืนยันไม่ได้');
select test.assert((select status = 'cancelled' from public.cancel_quotation(
  (select (result ->> 'id')::uuid from test_result where label = 'qt3'), 'ลูกค้าไม่สนใจ')), 'ยกเลิก (มีเหตุผล)');

-- ฝ่ายแพ็คไม่เห็นใบเสนอราคา · วางแผนเห็น PO ลูกค้าที่แปลงแล้ว
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000008', false);
select test.assert((select count(*) = 0 from public.v_quotations) and (select count(*) = 0 from public.quotation_items),
  'ฝ่ายแพ็คไม่เห็นใบเสนอราคา');
select test.expect_error($$select * from public.quotation_sku_prices()$$, '42501', 'ฝ่ายแพ็คดูราคาตกลงไม่ได้');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
select test.assert(exists (select 1 from public.customer_purchase_orders
                           where id = (select (result ->> 'customer_po_id')::uuid from test_result where label = 'confirmed')),
  'วางแผนเห็น PO ลูกค้าที่แปลงแล้ว');
reset role;
drop table test_result;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
