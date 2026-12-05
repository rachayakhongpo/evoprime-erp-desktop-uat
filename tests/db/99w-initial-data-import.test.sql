-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 23: นำเข้าข้อมูลตั้งต้นจาก Excel (แม่แบบ v2 · docs/import/README.md)
-- รันผ่าน: npm run test:db (ต่อจาก 99v) · ข้อมูลตัวอย่างเท่านั้น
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
create function test.payload() returns jsonb language sql as $$
  select '{
    "rooms": [{"_row": 3, "code": "T9", "name": "ห้องทดสอบ 9", "room_size": "เล็ก", "room_use": "ผสม", "daily_capacity": "2", "status": "พร้อมใช้"}],
    "warehouse_rooms": [
      {"_row": 3, "code": "MAIN", "name": "คลังหลัก", "location_type": "คลังหลัก"},
      {"_row": 4, "code": "WIP-T9", "name": "WIP ห้อง T9", "location_type": "WIP"}
    ],
    "materials": [
      {"_row": 3, "name": "สารนำเข้าตัวอย่าง ก", "category": "วัตถุดิบ", "stock_unit": "kg", "group": "กลุ่มนำเข้า",
       "supplier": "บริษัท ตัวอย่างนำเข้า จำกัด", "reorder_point": "50", "standard_price": "120.5", "internal_code": "RM-01",
       "shelf_life_months": "24", "storage_hint": "โซน A", "notes": "ลับ"},
      {"_row": 4, "name": "สารนำเข้าตัวอย่าง ข", "category": "วัตถุดิบ", "stock_unit": "g"},
      {"_row": 5, "name": "ซองนำเข้าตัวอย่าง", "category": "บรรจุภัณฑ์", "stock_unit": "ซอง"}
    ],
    "suppliers": [{"_row": 3, "name": "บริษัท ตัวอย่างนำเข้า จำกัด", "phone": "02-000-0000", "payment_terms_days": "30",
                   "lead_time_days": "7", "legal_name": "บริษัท ตัวอย่างนำเข้า จำกัด (สำนักงานใหญ่)", "tax_id": "0105500000001",
                   "business_type": "นิติบุคคล", "branch_code": "0", "postal_code": "10110"}],
    "customers": [{"_row": 3, "name": "แบรนด์นำเข้าตัวอย่าง", "credit_days": "15", "deposit_percent": "30",
                   "legal_name": "บริษัท แบรนด์ตัวอย่าง จำกัด", "tax_id": "0105500000002", "branch_code": "1", "is_supplier": "ใช่"}],
    "skus": [{"_row": 3, "name": "สินค้านำเข้าตัวอย่าง", "code": "IMP-001", "customer": "แบรนด์นำเข้าตัวอย่าง",
              "sachet_grams": "10", "sachets_per_box": "30", "boxes_per_case": "30", "price_per_sachet": "12", "bom_name": "สูตรนำเข้า v1"}],
    "boms": [
      {"_row": 3, "recipe": "สูตรนำเข้า v1", "sachet_grams": "10", "batch_kg": "200", "loss_percent": "2", "sort_order": "1",
       "material": "สารนำเข้าตัวอย่าง ก", "item_type": "วัตถุดิบ", "percent": "60"},
      {"_row": 4, "recipe": "สูตรนำเข้า v1", "sort_order": "2", "material": "สารนำเข้าตัวอย่าง ข", "item_type": "วัตถุดิบ", "percent": "40"},
      {"_row": 5, "recipe": "สูตรนำเข้า v1", "sort_order": "3", "material": "ซองนำเข้าตัวอย่าง", "item_type": "บรรจุภัณฑ์", "per_sachet": "1"}
    ],
    "opening_stock": [
      {"_row": 3, "material": "สารนำเข้าตัวอย่าง ก", "supplier_lot_number": "SL-1", "quantity": "125.5", "unit": "kg",
       "expiry_date": "2027-08-01", "unit_cost": "118", "supplier": "บริษัท ตัวอย่างนำเข้า จำกัด", "location": "คลังหลัก",
       "counted_on": "2026-12-01", "counted_by": "ผู้นับตัวอย่าง"}
    ],
    "fg_opening": [
      {"_row": 2, "sku": "IMP-001", "cases": "2", "boxes": "3", "sachets": "5", "batch_reference": "B-OLD-1", "produced_on": "2026-11-20", "status": "พร้อมส่ง"},
      {"_row": 3, "sku": "IMP-001", "boxes": "1", "status": "รอ QC"}
    ]
  }'::jsonb
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;

set role authenticated;
-- สิทธิ์: ผู้บริหารเท่านั้น
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
select test.expect_error($$select public.import_initial_data(test.payload(), true)$$, '42501', 'ผู้จัดการนำเข้าไม่ได้');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select test.expect_error($$select public.import_initial_data(test.payload(), false)$$, '23514', 'นำเข้าจริงต้องเก็บไฟล์ต้นฉบับก่อน');

create temporary table test_result (label text, result jsonb);
grant all on test_result to authenticated;
-- 1) ตรวจ (dry run): ผ่านทุกแถว แต่ไม่บันทึก
insert into test_result select 'dry', public.import_initial_data(test.payload(), true, 'ตัวอย่าง.xlsx');
select test.assert((select (result ->> 'error_count')::int = 0 and not (result ->> 'committed')::boolean from test_result where label = 'dry'),
  'ตรวจผ่าน ไม่บันทึก: ' || (select (result -> 'results')::text from test_result where label = 'dry'));
select test.assert((select result -> 'summary' -> 'materials' ->> 'create' = '3' and result -> 'summary' -> 'boms' ->> 'create' = '3'
                    and result -> 'summary' -> 'fg_opening' ->> 'create' = '2' and result -> 'summary' -> 'warehouse_rooms' ->> 'update' = '1'
                    from test_result where label = 'dry'), 'สรุปต่อชีต');
select test.assert(not exists (select 1 from public.skus where code = 'IMP-001'), 'dry run ไม่เหลือข้อมูล');

-- 2) แถวผิด → บอกชีต+แถว · ไม่บันทึกอะไรเลยแม้สั่งนำเข้าจริง
insert into test_result select 'bad', public.import_initial_data(
  jsonb_set(jsonb_set(jsonb_set(test.payload(), '{materials,1,stock_unit}', '"ถัง"'), '{boms,1,percent}', '"30"'),
            '{opening_stock,0,location}', '"ห้องไม่มีจริง"'), false, 'x.xlsx', null, 'restricted/2026-12/x.xlsx');
select test.assert((select not (result ->> 'committed')::boolean from test_result where label = 'bad'), 'มีแถวผิด = ไม่บันทึก');
select test.assert(exists (select 1 from test_result, jsonb_array_elements(result -> 'results') as item
                           where label = 'bad' and item ->> 'sheet' = 'materials' and item ->> 'row' = '4' and item ->> 'message' like '%หน่วยนับ%'),
  'วัตถุดิบ แถว 4 หน่วยผิด');
select test.assert(exists (select 1 from test_result, jsonb_array_elements(result -> 'results') as item
                           where label = 'bad' and item ->> 'sheet' = 'opening_stock' and item ->> 'message' like '%ไม่พบห้อง%'), 'ห้องไม่มี');
select test.assert(not exists (select 1 from public.suppliers where name = 'บริษัท ตัวอย่างนำเข้า จำกัด'), 'แถวที่ถูกก็ไม่ถูกบันทึก');
insert into test_result select 'percent', public.import_initial_data(jsonb_set(test.payload(), '{boms,1,percent}', '"30"'), true);
select test.assert(exists (select 1 from test_result, jsonb_array_elements(result -> 'results') as item
                           where label = 'percent' and item ->> 'sheet' = 'boms' and item ->> 'message' like '%ต้องรวม = 100%'), '% รวมไม่ครบ 100');

-- 3) นำเข้าจริง
insert into test_result select 'real', public.import_initial_data(test.payload(), false, 'ตัวอย่าง.xlsx', 'test-device', 'restricted/2026-12/sample.xlsx');
select test.assert((select (result ->> 'committed')::boolean and result ->> 'non_po_receipt_number' like 'NR-%' from test_result where label = 'real'),
  'นำเข้าจริง + ใบรับเข้ายกยอด: ' || (select (result -> 'results')::text from test_result where label = 'real'));
select test.assert((select not is_active is false and notes like '%ใช้สำหรับ: ผสม%' from public.production_rooms where code = 'T9'), 'ห้องผลิต');
select test.assert((select location_type = 'wip' from public.storage_locations where code = 'WIP-T9'), 'ห้องคลัง WIP');
select test.assert((select contact_code like 'SP-%' and lead_time_days = 7 and branch_code = '00000' and branch_name = 'สำนักงานใหญ่'
                    and legal_name like '%(สำนักงานใหญ่)' and postal_code = '10110'
                    from public.suppliers where name = 'บริษัท ตัวอย่างนำเข้า จำกัด'), 'Supplier + ช่อง FlowAccount');
select test.assert((select customer.branch_code = '00001' and terms.credit_days = 15 and terms.deposit_percent = 30
                    and exists (select 1 from public.suppliers where same_as_customer_id = customer.id)
                    from public.customers as customer join public.customer_finance_terms as terms on terms.customer_id = customer.id
                    where customer.name = 'แบรนด์นำเข้าตัวอย่าง'), 'ลูกค้า + เครดิต/มัดจำ + เป็น Supplier ด้วย');
select test.assert(exists (select 1 from public.flowaccount_contact_rows()
                           where contact_code like 'CU-%' and business_name = 'บริษัท แบรนด์ตัวอย่าง จำกัด'), 'FlowAccount ใช้ชื่อจดทะเบียน');
select test.assert((select material.code ~ '^M-\d{4}$' and material.internal_code = 'RM-01' and material.shelf_life_months = 24
                    and exists (select 1 from public.material_suppliers as link where link.material_id = material.id and link.is_preferred)
                    from public.materials as material join public.material_secrets as secret on secret.material_id = material.id
                    where secret.name = 'สารนำเข้าตัวอย่าง ก'), 'วัตถุดิบ + Supplier หลัก (ผูกหลังชีต Supplier)');
select test.assert((select material.stock_unit = 'pcs' and material.unit_label = 'ซอง'
                    from public.materials as material join public.material_secrets as secret on secret.material_id = material.id
                    where secret.name = 'ซองนำเข้าตัวอย่าง'), 'หน่วยนับ ซอง → pcs (เก็บชื่อเดิม)');
select test.assert((select count(*) = 3 from public.sku_packaging_levels as level join public.skus as sku on sku.id = level.sku_id where sku.code = 'IMP-001')
    and (select unit_price = 12 from public.sku_prices as price join public.skus as sku on sku.id = price.sku_id where sku.code = 'IMP-001'),
  'SKU ซอง → กล่อง → ลัง + ราคาตกลง');
select test.assert((select bom.status = 'draft' and bom.batch_size = 200 and bom.output_base_units_per_batch = 20000 and bom.loss_allowance_percent = 2
                    and (select quantity = 120 from public.bom_items as item join public.material_secrets as secret on secret.material_id = item.material_id
                         where item.bom_id = bom.id and secret.name = 'สารนำเข้าตัวอย่าง ก')
                    and (select quantity = 80000 from public.bom_items as item join public.material_secrets as secret on secret.material_id = item.material_id
                         where item.bom_id = bom.id and secret.name = 'สารนำเข้าตัวอย่าง ข')
                    and (select usage_basis = 'per_packaging_level' and packaging_level = 1 and quantity = 1 from public.bom_items as item
                         join public.material_secrets as secret on secret.material_id = item.material_id
                         where item.bom_id = bom.id and secret.name = 'ซองนำเข้าตัวอย่าง')
                    and (select sum(pct.percentage) = 100 from public.bom_item_formula_percentages as pct
                         join public.bom_items as item on item.id = pct.bom_item_id where item.bom_id = bom.id)
                    from public.boms as bom join public.skus as sku on sku.id = bom.sku_id where sku.code = 'IMP-001'),
  'BOM ร่าง: 200 kg × 60% = 120 kg · 40% = 80,000 g · ซอง 1 ชิ้น/ซอง · ผลผลิต 20,000 ซอง');
select test.assert((select lot.status = 'hold' and lot.notes like '%เก็บที่ MAIN%'
                    and (select sum(case when movement.to_location_id = location.id then movement.quantity else -movement.quantity end)
                         from public.stock_movements as movement join public.storage_locations as location on location.location_type = 'quarantine'
                         where movement.lot_id = lot.id) = 125.5
                    from public.lots as lot where lot.supplier_lot_number = 'SL-1'), 'ยกมาเข้ากักกัน QC 125.5 kg');
select test.assert((select receipt.status = 'pending_approval' and receipt.from_initial_import
                    from public.non_po_receipts as receipt join test_result on receipt.document_number = test_result.result ->> 'non_po_receipt_number'
                    where test_result.label = 'real'), 'ใบรับเข้ายกยอดรออนุมัติ');
select test.assert((select status = 'released' from public.lots where batch_reference = 'B-OLD-1')
    and (select sum(movement.quantity) = 1895 from public.stock_movements as movement join public.lots as lot on lot.id = movement.lot_id
         where lot.batch_reference = 'B-OLD-1' and movement.movement_type = 'fg_receive' and movement.reason = 'ยกยอดตั้งต้น')
    and (select count(*) = 1 from public.lots as lot join public.skus as sku on sku.id = lot.sku_id
         where sku.code = 'IMP-001' and lot.lot_kind = 'fg' and lot.status = 'hold'),
  'FG ยกมา: 2 ลัง + 3 กล่อง + 5 ซอง = 1,895 ซอง พร้อมส่ง · อีก Lot รอ QC');
select test.assert((select source_file_path = 'restricted/2026-12/sample.xlsx' from public.initial_data_imports where file_name = 'ตัวอย่าง.xlsx'),
  'เก็บที่อยู่ไฟล์ต้นฉบับ');

-- 4) อนุมัติยอดยกมา: ผู้จัดการไม่ได้ · ผู้นำเข้าเองไม่ได้ถ้ามีผู้บริหารอื่น
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
select test.expect_error(format($$select public.decide_non_po_receipt(%L, true)$$,
  (select id from public.non_po_receipts where from_initial_import limit 1)), '42501', 'ผู้จัดการอนุมัติยอดยกมาไม่ได้');
reset role;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000e2', 'exec2@example.com');
update public.profiles set position_code = 'executive' where id = '00000000-0000-0000-0000-0000000000e2';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select test.expect_error(format($$select public.decide_non_po_receipt(%L, true)$$,
  (select id from public.non_po_receipts where from_initial_import limit 1)), '42501', 'มีผู้บริหารอื่น = ผู้นำเข้าอนุมัติเองไม่ได้');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
select test.assert((select status = 'approved' from public.decide_non_po_receipt(
  (select id from public.non_po_receipts where from_initial_import limit 1), true)), 'ผู้บริหารอีกคนอนุมัติ → QC ตรวจได้');
reset role;
update public.profiles set is_active = false where id = '00000000-0000-0000-0000-0000000000e2';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);

-- 5) นำเข้าซ้ำไฟล์เดิม → ไม่สร้างซ้ำ
insert into test_result select 'again', public.import_initial_data(test.payload(), false, 'ตัวอย่าง.xlsx', null, 'restricted/2026-12/sample-2.xlsx');
select test.assert((select (result ->> 'error_count')::int = 0
                    and coalesce(result -> 'summary' -> 'materials' ->> 'create', '0') = '0'
                    and result -> 'summary' -> 'materials' ->> 'update' = '3'
                    and result -> 'summary' -> 'boms' ->> 'update' = '3'
                    and result -> 'summary' -> 'opening_stock' ->> 'skip' = '1'
                    and result -> 'summary' -> 'fg_opening' ->> 'skip' = '2' from test_result where label = 'again'),
  'นำเข้าซ้ำ: อัปเดต/ข้าม ไม่สร้างใหม่ ' || (select (result -> 'summary')::text from test_result where label = 'again'));
select test.assert((select count(*) = 1 from public.suppliers where name = 'บริษัท ตัวอย่างนำเข้า จำกัด')
    and (select count(*) = 1 from public.material_secrets where name = 'สารนำเข้าตัวอย่าง ก')
    and (select count(*) = 1 from public.boms as bom join public.skus as sku on sku.id = bom.sku_id where sku.code = 'IMP-001')
    and (select count(*) = 1 from public.lots where supplier_lot_number = 'SL-1')
    and (select count(*) = 2 from public.lots as lot join public.skus as sku on sku.id = lot.sku_id where sku.code = 'IMP-001')
    and (select count(*) = 1 from public.material_prices as price join public.material_secrets as secret on secret.material_id = price.material_id
         where secret.name = 'สารนำเข้าตัวอย่าง ก')
    and (select count(*) = 1 from public.sku_prices as price join public.skus as sku on sku.id = price.sku_id where sku.code = 'IMP-001'),
  'ไม่มีรายการซ้ำ');

-- 6) BOM เปิดใช้แล้ว: เหมือนเดิม = ข้าม · ต่าง = ร่างเวอร์ชันใหม่ · ห้องคลังเปลี่ยนชนิดไม่ได้ · ช่องว่างคงค่าเดิม
reset role;
update public.boms set status = 'active' where sku_id = (select id from public.skus where code = 'IMP-001');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
insert into test_result select 'same', public.import_initial_data(test.payload(), true);
select test.assert((select result -> 'summary' -> 'boms' ->> 'skip' = '3' from test_result where label = 'same'), 'BOM เหมือนเดิม = ข้าม');
insert into test_result select 'changed', public.import_initial_data(
  jsonb_set(jsonb_set(test.payload(), '{boms,0,percent}', '"55"'), '{boms,1,percent}', '"45"'), false, null, null, 'restricted/2026-12/s3.xlsx');
select test.assert((select status = 'draft' and version = 2 from public.boms as bom join public.skus as sku on sku.id = bom.sku_id
                    where sku.code = 'IMP-001' order by version desc limit 1), 'สูตรต่าง = ร่าง v2');
insert into test_result select 'roomtype', public.import_initial_data(jsonb_set(test.payload(), '{warehouse_rooms,0,location_type}', '"ของเสีย"'), true);
select test.assert(exists (select 1 from test_result, jsonb_array_elements(result -> 'results') as item
                           where label = 'roomtype' and item ->> 'sheet' = 'warehouse_rooms' and item ->> 'message' like '%เปลี่ยนชนิด%'),
  'ห้องคลังเปลี่ยนชนิดไม่ได้');
insert into test_result select 'blank', public.import_initial_data(
  '{"suppliers": [{"_row": 3, "name": "บริษัท ตัวอย่างนำเข้า จำกัด"}]}'::jsonb, false, null, null, 'restricted/2026-12/s4.xlsx');
select test.assert((select phone = '02-000-0000' and tax_id = '0105500000001' from public.suppliers where name = 'บริษัท ตัวอย่างนำเข้า จำกัด'),
  'ช่องว่างไม่ล้างค่าเดิม');
select test.expect_error($$select public.import_rooms('[]'::jsonb)$$, '42501', 'เรียกฟังก์ชันย่อยตรง ๆ ไม่ได้');
reset role;
drop table test_result;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
