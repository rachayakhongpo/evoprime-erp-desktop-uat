-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 25: R&D พัฒนาสูตร + คำตอบ PR #31 (ใบเสนอราคา)
-- รันผ่าน: npm run test:db (ต่อจาก 99x) · ข้อมูลตัวอย่างเท่านั้น
-- ผู้ใช้: ...01 ผู้บริหาร · ...02 R&D (เปิดใช้ชั่วคราวในไฟล์นี้) · ...04 คลัง · ...06 วางแผน · ...0a ผู้จัดการ · ...0d หัวหน้าบัญชี (ชุด 27: ทำ/ส่งใบเสนอราคา)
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
create function test.customer() returns uuid language sql stable as $$
  select id from public.customers where name = 'ลูกค้า QT ตัวอย่าง'
$$;
create function test.material(material_code text) returns uuid language sql stable as $$
  select id from public.materials where code = material_code
$$;
-- 50 ลัง × ราคา/ซอง (ลูกค้า QT ตัวอย่าง · ราคาตกลง 4.50/ซอง จาก 99x)
create function test.items(price numeric) returns jsonb language sql stable as $$
  select jsonb_build_array(jsonb_build_object('sku_id', (select id from public.skus where code = 'QT-SKU'),
    'quantity', 50, 'packaging_level', 3, 'unit_price', price))
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;
create temporary table test_result (label text, result jsonb);
grant all on test_result to authenticated;
create function test.id(result_label text) returns uuid language sql stable as $$
  select (result ->> 'id')::uuid from test_result where label = result_label
$$;
grant execute on function test.id(text) to authenticated;

-- ---------------------------------------------------------------------
-- ก-1) วางแผนทำร่างได้ · ส่ง/ยืนยัน/อนุมัติ = ผู้บริหาร/การเงิน
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('06');
insert into test_result select 'planner_qt', to_jsonb(public.save_quotation(null, test.customer(), current_date + 30, test.items(4.0)));
select test.assert(test.id('planner_qt') is not null, 'วางแผนทำร่างใบเสนอราคาได้');
-- คำตอบ PR #32 ข้อ 1 (ชุด 26): วางแผนกรอกจำนวน/กำหนดส่งอย่างเดียว ไม่เห็นราคา (รายละเอียดเทสต์ 99z)
select test.assert((select count(*) from public.v_quotations where id = test.id('planner_qt')) = 1,
  'วางแผนเห็นใบเสนอราคา');
select test.expect_error('select public.quotation_sku_prices()', '42501', 'วางแผนไม่เห็นราคาตกลง (ชุด 26)');
select test.expect_error(format($$select public.send_quotation(%L)$$, test.id('planner_qt')), '42501', 'วางแผนส่งไม่ได้');
select test.expect_error(format($$select public.cancel_quotation(%L, 'x')$$, test.id('planner_qt')), '42501', 'วางแผนยกเลิกไม่ได้');
select test.expect_error(format($$select public.decide_quotation_price(%L, true)$$, test.id('planner_qt')), '42501',
  'วางแผนอนุมัติราคาไม่ได้');

-- ก-5) การเงินใส่ราคาแล้วส่ง (ราคา 4.00 < ราคาตกลง 4.50) → รออนุมัติ + LINE กลุ่มผู้บริหาร
select test.as_user('0d');
select public.save_quotation(test.id('planner_qt'), test.customer(), current_date + 30, test.items(4.0));
select test.assert((select price_approval_status = 'pending' from public.send_quotation(test.id('planner_qt'), 'PC การเงิน')),
  'ราคาต่ำกว่าราคาตกลง → รอผู้บริหารอนุมัติ');
reset role;
select test.assert(exists (select 1 from public.notifications as notification
                           join public.quotations as quotation on quotation.document_number = notification.document_number
                           where notification.event_type = 'quotation_price_approval' and quotation.id = test.id('planner_qt')
                             and notification.link = '#/quotations/' || quotation.id
                             and notification.message like 'ใบเสนอราคารออนุมัติราคา%'),
  'แจ้ง LINE: ใบเสนอราคารออนุมัติราคา');
select test.assert(exists (select 1 from public.notification_rule_groups as rule_group
                           join public.line_groups as line_group on line_group.id = rule_group.line_group_id
                           where rule_group.event_type in ('quotation_price_approval', 'quotation_confirmed')
                             and line_group.code = 'executive'
                           having count(*) = 2), 'ส่งกลุ่มผู้บริหาร 2 เหตุการณ์');
set role authenticated;
select test.as_user('01');
select test.assert((select status = 'sent' from public.decide_quotation_price(test.id('planner_qt'), true, 'ลูกค้าประจำ', 'มือถือผู้บริหาร')),
  'ผู้บริหารอนุมัติราคา → ส่งแล้ว');
select test.as_user('0d');
select test.expect_error(format($$select public.apply_quotation_prices_to_skus(%L)$$, test.id('planner_qt')), '42501',
  'การเงินอัปเดตราคาตกลงไม่ได้');
select test.as_user('01');
select test.expect_error(format($$select public.apply_quotation_prices_to_skus(%L)$$, test.id('planner_qt')), '23514',
  'ยังไม่ยืนยัน → อัปเดตราคาตกลงไม่ได้');
select test.as_user('0d');
select public.confirm_quotation(test.id('planner_qt'), 'PO-ลูกค้า-77', 'PC การเงิน');
reset role;
select test.assert(exists (select 1 from public.notifications as notification
                           join public.quotations as quotation on quotation.document_number = notification.document_number
                           where notification.event_type = 'quotation_confirmed' and quotation.id = test.id('planner_qt')
                             and notification.message like 'ลูกค้ายืนยันใบเสนอราคา → CPO-%'),
  'แจ้ง LINE: ลูกค้ายืนยัน (บอกเลข PO ลูกค้า)');

-- ก-4) ไม่อัตโนมัติ: ราคาตกลงยังเดิม จนผู้บริหารกด "อัปเดต"
select test.assert(public.sku_agreed_price_per_base_unit((select id from public.skus where code = 'QT-SKU')) = 4.5,
  'ยืนยันแล้ว ราคาตกลงยังไม่เปลี่ยน');
set role authenticated;
select test.as_user('01');
select test.assert(public.apply_quotation_prices_to_skus(test.id('planner_qt')) = 1, 'ผู้บริหารอัปเดตราคาตกลง 1 SKU');
reset role;
select test.assert(public.sku_agreed_price_per_base_unit((select id from public.skus where code = 'QT-SKU')) = 4.0,
  'ราคาตกลงใหม่ = 4.00 บาท/ซอง (มีผลวันนี้)');
set role authenticated;
select test.assert(public.apply_quotation_prices_to_skus(test.id('planner_qt')) = 0, 'กดซ้ำ = ไม่เพิ่ม (ราคาเท่าเดิมแล้ว)');
select test.assert(exists (select 1 from public.sku_prices
                           where notes = 'ราคาตกลงจาก ' || (select document_number from public.quotations where id = test.id('planner_qt'))
                             and packaging_level = 1 and created_by = '00000000-0000-0000-0000-000000000001'),
  'บันทึกที่มา + ผู้ทำ');

-- ก-3) คัดลอกเป็นใบใหม่ (ใบยืนยันแล้ว/หมดอายุก็ได้) → ร่าง ยืนราคา 30 วัน
select test.as_user('06');
insert into test_result select 'copy', to_jsonb(public.copy_quotation(test.id('planner_qt')));
select test.assert((select status = 'draft' and price_approval_status = 'not_required'
                           and valid_until = (now() at time zone 'Asia/Bangkok')::date + 30
                           and notes like 'คัดลอกจาก QT-%' and customer_id = test.customer()
                    from public.quotations where id = test.id('copy')), 'คัดลอก → ร่างใหม่');
-- ชุด 26: วางแผนคัดลอก → ได้รายการ/จำนวน แต่ราคาว่าง (การเงินใส่ราคา) · ผู้บริหาร/การเงินคัดลอก → ราคาเดิม
reset role;
select test.assert((select count(*) = 1 and min(unit_price) is null and min(agreed_unit_price) = 4.0
                    from public.quotation_items where quotation_id = test.id('copy')), 'รายการเดิม · ราคาว่าง · ราคาตกลงดึงใหม่');
set role authenticated;
select test.as_user('0d');
insert into test_result select 'copy_finance', to_jsonb(public.copy_quotation(test.id('planner_qt')));
select test.assert((select count(*) = 1 and min(unit_price) = 4.0
                    from public.quotation_items where quotation_id = test.id('copy_finance')), 'การเงินคัดลอก → ราคาเดิม');
select test.as_user('08');
select test.expect_error(format($$select public.copy_quotation(%L)$$, test.id('planner_qt')), '42501', 'ฝ่ายแพ็คคัดลอกไม่ได้');
reset role;

-- ---------------------------------------------------------------------
-- ข) R&D
-- ---------------------------------------------------------------------
update public.profiles set is_active = true where id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select test.as_user('06');
select test.expect_error($$select public.save_rd_project(null, null, 'ทดลอง')$$, '42501', 'วางแผนทำงาน R&D ไม่ได้');
select test.as_user('02');
select test.expect_error($$select public.save_rd_project(null, null, ' ')$$, '23514', 'ต้องมีชื่องาน');
insert into test_result select 'project', to_jsonb(public.save_rd_project(null, test.customer(), 'เครื่องดื่มผงรสส้ม',
  'ผงชง', 'หวานน้อย วิตามินซีสูง', current_date + 14));
select test.assert((select document_number like 'RD-____-____' and status = 'requested' from public.rd_projects
                    where id = test.id('project')), 'สร้างงาน R&D เลข RD- สถานะ ขอพัฒนา');
select test.assert((select status = 'in_progress' from public.set_rd_project_status(test.id('project'), 'in_progress')),
  'เปลี่ยนเป็น กำลังทำ');
select test.expect_error(format($$select public.set_rd_project_status(%L, 'customer_approved')$$, test.id('project')), '23514',
  'ลูกค้าอนุมัติต้องผ่านปุ่มอนุมัติสูตร');

-- รอบ 1: มีสารชั่วคราว (ยังไม่อยู่ในระบบ) · ราคา M-0001 ว่าง → ราคาล่าสุด
select test.expect_error(format($$select public.save_rd_trial(%L, null, '{"sachet_size_g": 10}', '[{"free_name": "x", "grams_per_sachet": 1}]',
  array['general/rd_trial/2026-12/a.jpg'])$$, test.id('project')), '23514', 'รูปทดลองต้องอยู่ restricted/');
insert into test_result select 'trial1', to_jsonb(public.save_rd_trial(test.id('project'), null,
  '{"sachet_size_g": 10, "produce_quantity": 1000, "loss_percent": 2, "markup_percent": 20, "tasting_result": "หวานไป", "tasting_score": 3}',
  jsonb_build_array(
    jsonb_build_object('group_name', 'Active', 'material_id', test.material('M-0001'), 'grams_per_sachet', 6),
    jsonb_build_object('group_name', 'Inactive', 'material_id', test.material('M-0002'), 'grams_per_sachet', 3, 'price_per_kg', 400),
    jsonb_build_object('group_name', 'Flavor', 'free_name', 'กลิ่นส้มทดลอง', 'grams_per_sachet', 1, 'price_per_kg', 1000))));
select test.assert((select round_number = 1 from public.rd_trials where id = test.id('trial1'))
    and (select status = 'trial' from public.rd_projects where id = test.id('project')), 'รอบ 1 + สถานะเป็น ทดลอง');
reset role;
select test.assert((select price_per_kg is not null and price_per_kg = public.rd_default_price_per_kg(material_id)
                    from public.rd_trial_items where trial_id = test.id('trial1') and material_id = test.material('M-0001')),
  'ราคา/kg ว่าง → ราคาล่าสุดในระบบ');
set role authenticated;
select test.assert((select percent_total = 100 and is_complete and missing_grams = 0 and unlinked_count = 1
                           and cost_per_sachet = round((6 * (select price_per_kg from public.rd_trial_items
                                                             where trial_id = test.id('trial1') and material_id = test.material('M-0001'))
                                                        + 3 * 400 + 1 * 1000) / 1000, 4)
                           and price_per_sachet = round(cost_per_sachet * 1.2, 4)
                           and total_produce_grams = 10 * 1000 * 1.02
                    from public.v_rd_trials where id = test.id('trial1')),
  'สรุปรอบ: 100% · ต้นทุน Σ g × ราคา/kg ÷ 1000 · Markup 20% · ใช้สารรวม 10 g × 1,000 × 1.02');
select test.assert((select percent = 60 and display_name is not null and material_code = 'M-0001'
                    from public.v_rd_trial_items where trial_id = test.id('trial1') and material_id = test.material('M-0001')),
  '% ต่อสาร = 6 ÷ 10 × 100 + ชื่อจริง (R&D)');
select test.expect_error(format($$select public.approve_rd_project(%L, %L, null, 'RD-SKU-1', 'ส้มผง', 50)$$,
  test.id('project'), test.id('trial1')), '23514', 'มีสารชั่วคราว → ทำ BOM ไม่ได้');
select test.expect_error(format($$select public.request_rd_trial_deduction(%L, 10, 'ทดลอง')$$, test.id('trial1')), '23514',
  'มีสารชั่วคราว → เบิกไม่ได้');

-- รอบ 2: ครบ 100% · สารในระบบทั้งหมด + รูป
insert into test_result select 'trial2', to_jsonb(public.save_rd_trial(test.id('project'), null,
  '{"sachet_size_g": 10, "produce_quantity": 1000, "loss_percent": 2, "markup_percent": 25, "tasting_result": "ลูกค้าชอบ", "tasting_score": 5}',
  jsonb_build_array(
    jsonb_build_object('group_name', 'Active', 'material_id', test.material('M-0001'), 'grams_per_sachet', 6.5, 'price_per_kg', 130),
    jsonb_build_object('group_name', 'Inactive', 'material_id', test.material('M-0002'), 'grams_per_sachet', 3.5, 'price_per_kg', 400)),
  array['restricted/rd_trial/2026-12/trial2.jpg']));
select test.assert((select round_number = 2 and photo_count = 1 and is_complete and cost_per_sachet = 2.245
                           and price_per_sachet = round(2.245 * 1.25, 4)
                    from public.v_rd_trials where id = test.id('trial2')),
  'รอบ 2: ต้นทุน 6.5×130 + 3.5×400 = 2,245 ÷ 1000 = 2.245 บาท/ซอง · รูป 1');
-- รอบ 3: ไม่ครบ 100%
insert into test_result select 'trial3', to_jsonb(public.save_rd_trial(test.id('project'), null, '{"sachet_size_g": 10}',
  jsonb_build_array(jsonb_build_object('material_id', test.material('M-0001'), 'grams_per_sachet', 9))));
select test.assert((select not is_complete and missing_grams = 1 from public.v_rd_trials where id = test.id('trial3')),
  'รอบ 3 รวม 90% ขาด 1 g');
select test.expect_error(format($$select public.approve_rd_project(%L, %L, null, 'RD-SKU-1', 'ส้มผง', 50)$$,
  test.id('project'), test.id('trial3')), '23514', 'ไม่ครบ 100% → ทำ BOM ไม่ได้');

-- ความลับ: วางแผน/คลัง ไม่เห็นงาน R&D และรูปทดลอง · ผู้บริหารเห็น
select test.as_user('06');
select test.assert((select count(*) from public.v_rd_projects) = 0 and (select count(*) from public.rd_trials) = 0
    and (select count(*) from public.v_rd_trial_items) = 0, 'วางแผนไม่เห็น R&D');
select test.as_user('04');
select test.assert((select count(*) from public.rd_trial_items) = 0
    and (select count(*) from public.attachments where entity_type = 'rd_trial') = 0, 'คลังไม่เห็นสูตรทดลอง/รูปทดลอง');
select test.as_user('01');
select test.assert((select trial_count = 3 and latest_round = 3 and customer_name = 'ลูกค้า QT ตัวอย่าง'
                    from public.v_rd_projects where id = test.id('project'))
    and (select count(*) from public.attachments where entity_type = 'rd_trial') = 1, 'ผู้บริหารเห็น R&D + รูป');

-- เบิกสารทดลอง: 200 ซอง × (1 + 2%) → M-0001 6.5 × 200 × 1.02 = 1,326 g = 1.326 kg
select test.as_user('02');
select test.expect_error(format($$select public.request_rd_trial_deduction(%L, 0, 'x')$$, test.id('trial2')), '23514', 'จำนวนซอง > 0');
select test.expect_error(format($$select public.request_rd_trial_deduction(%L, 10, ' ')$$, test.id('trial2')), '23514', 'ต้องมีเหตุผล');
insert into test_result select 'deduction', to_jsonb(public.request_rd_trial_deduction(test.id('trial2'), 200, 'ทำตัวอย่างส่งลูกค้า',
  null, 'มือถือ R&D'));
select test.assert((select status = 'pending_approval' and purpose = 'rd' and sku_id is null and bom_id is null
                           and document_number like 'SD-____-____'
                    from public.bom_stock_deductions where id = test.id('deduction')), 'ใบตัดสต็อค R&D รออนุมัติ');
select test.assert((select required_quantity = 1.326 from public.bom_stock_deduction_lines
                    where deduction_id = test.id('deduction') and material_id = test.material('M-0001'))
    and (select required_quantity = 0.714 from public.bom_stock_deduction_lines
         where deduction_id = test.id('deduction') and material_id = test.material('M-0002')), 'จำนวนเบิก (kg)');
select test.as_user('04');
select test.assert((select sku_code is null and rd_round_number = 2 and rd_project_number like 'RD-%' and base_units = 200
                           and loss_allowance_percent = 2
                    from public.v_bom_stock_deductions where id = test.id('deduction')),
  'คลังเห็นใบตัดสต็อค R&D (เลขงาน + รอบ · ไม่มีชื่อสาร)');
select test.as_user('0a');
select public.decide_bom_stock_deduction(test.id('deduction'), true, 'อนุมัติทดลอง', 'แท็บเล็ตผู้จัดการ');
select test.assert((select status = 'executed' from public.bom_stock_deductions where id = test.id('deduction'))
    and (select sum(quantity) = 1.326 from public.bom_stock_deduction_picks as pick
         join public.bom_stock_deduction_lines as line on line.id = pick.line_id
         where line.deduction_id = test.id('deduction') and line.material_id = test.material('M-0001')),
  'ผู้จัดการอนุมัติ → ตัด FIFO ครบ');

-- ลูกค้าอนุมัติรอบ 2 → SKU ใหม่ + BOM ร่าง Batch 50 kg
select test.as_user('02');
select test.expect_error(format($$select public.approve_rd_project(%L, %L, null, 'QT-SKU', 'ซ้ำ', 50)$$,
  test.id('project'), test.id('trial2')), '23505', 'รหัส SKU ซ้ำ');
select test.assert((select status = 'sample_sent' from public.set_rd_project_status(test.id('project'), 'sample_sent')), 'ส่งตัวอย่าง');
insert into test_result select 'approved', to_jsonb(public.approve_rd_project(test.id('project'), test.id('trial2'), null,
  'RD-SKU-1', 'เครื่องดื่มผงรสส้ม', 50, 'มือถือ R&D'));
select test.assert((select status = 'customer_approved' and approved_trial_id = test.id('trial2') and approval_device = 'มือถือ R&D'
                           and approved_by = '00000000-0000-0000-0000-000000000002'
                    from public.rd_projects where id = test.id('project')), 'ลูกค้าอนุมัติ (ผู้ทำ เวลา อุปกรณ์)');
select test.assert((select sku.code = 'RD-SKU-1' and sku.customer_id = test.customer() and sku.bom_recipe_name = 'เครื่องดื่มผงรสส้ม'
                    from public.skus as sku where sku.id = (select sku_id from public.rd_projects where id = test.id('project')))
    and (select unit_name = 'ซอง' from public.sku_packaging_levels
         where sku_id = (select sku_id from public.rd_projects where id = test.id('project')) and level = 1),
  'สร้าง SKU ใหม่ของลูกค้า หน่วย ซอง');
select test.assert((select status = 'draft' and version = 1 and batch_size = 50 and batch_unit = 'kg'
                           and output_base_units_per_batch = 5000 and unit_weight_grams = 10 and loss_allowance_percent = 2
                    from public.boms where id = (select bom_id from public.rd_projects where id = test.id('project'))),
  'BOM ร่าง: 50 kg ÷ 10 g = 5,000 ซอง · Loss 2%');
select test.assert((select item.quantity = 32.5 and percent.percentage = 65
                    from public.bom_items as item
                    join public.bom_item_formula_percentages as percent on percent.bom_item_id = item.id
                    where item.bom_id = (select bom_id from public.rd_projects where id = test.id('project'))
                      and item.material_id = test.material('M-0001'))
    and (select count(*) = 2 from public.bom_items where bom_id = (select bom_id from public.rd_projects where id = test.id('project'))),
  'สาร 65% × 50 kg = 32.5 kg');
select test.expect_error(format($$select public.save_rd_trial(%L, null, '{"sachet_size_g": 10}', '[{"free_name": "x", "grams_per_sachet": 1}]')$$,
  test.id('project')), '23514', 'อนุมัติแล้ว เพิ่มรอบไม่ได้');
select test.expect_error(format($$select public.set_rd_project_status(%L, 'trial')$$, test.id('project')), '23514',
  'อนุมัติแล้ว ย้อนสถานะไม่ได้');
select test.expect_error(format($$select public.set_rd_project_status(%L, 'closed', ' ')$$, test.id('project')), '23514',
  'ปิดงานต้องมีเหตุผล');
select test.assert((select status = 'closed' and closed_reason = 'ส่งต่อผลิตแล้ว'
                    from public.set_rd_project_status(test.id('project'), 'closed', 'ส่งต่อผลิตแล้ว')), 'ปิดงาน');
select test.expect_error(format($$select public.save_rd_project(%L, null, 'แก้')$$, test.id('project')), '23514', 'ปิดแล้วแก้ไม่ได้');

-- งานที่ 2: ผูก SKU เดิม (ลูกค้าเดียวกัน) → BOM เวอร์ชันถัดไป
insert into test_result select 'project2', to_jsonb(public.save_rd_project(null, test.customer(), 'ปรับสูตร QT'));
insert into test_result select 'p2trial', to_jsonb(public.save_rd_trial(test.id('project2'), null, '{"sachet_size_g": 5}',
  jsonb_build_array(jsonb_build_object('material_id', test.material('M-0001'), 'grams_per_sachet', 5))));
insert into test_result select 'project2_approved', to_jsonb(public.approve_rd_project(test.id('project2'), test.id('p2trial'),
  (select id from public.skus where code = 'QT-SKU'), null, null, 10));
select test.assert((select bom.version = coalesce((select max(version) from public.boms as old
                                                   where old.sku_id = bom.sku_id and old.id <> bom.id), 0) + 1
                           and bom.output_base_units_per_batch = 2000
                           and bom.sku_id = (select id from public.skus where code = 'QT-SKU')
                    from public.boms as bom
                    where bom.id = (select (result ->> 'bom_id')::uuid from test_result where label = 'project2_approved')),
  'SKU เดิม → BOM เวอร์ชันถัดไป (10 kg ÷ 5 g = 2,000 ซอง)');
reset role;
update public.profiles set is_active = false where id = '00000000-0000-0000-0000-000000000002';
drop table test_result;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
