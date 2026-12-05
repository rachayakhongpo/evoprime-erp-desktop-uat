-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 28: ตำแหน่งผู้พัฒนาระบบ (developer) — ดูได้ แก้ไขไม่ได้ทุกกรณี
-- รันผ่าน: npm run test:db (ต่อจาก 99zz — ใช้ข้อมูลตัวอย่างของเทสต์ก่อนหน้า) · ข้อมูลตัวอย่างเท่านั้น
-- ผู้ใช้: ...01 ผู้บริหาร · ...0f ผู้พัฒนาระบบ (สร้างในไฟล์นี้)
-- ตรวจ: เขียนลูกค้า/ใบสั่งผลิต/movements/payments ไม่ได้ ทั้งก่อนและหลังสลับเป็นผู้บริหาร
--       RPC แบบ security definer ก็เขียนไม่ได้ · ชื่อสารจริง/% สูตร/ต้นทุน ยังถูกปิด · จดการถูกปฏิเสธ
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
-- ข้อความต้องเป็นข้อความอ่านอย่างเดียว (ไม่ใช่ error อื่นที่บังเอิญ sqlstate ตรง)
create function test.expect_read_only(statement text, label text)
returns void language plpgsql as $$
begin
  execute statement;
  raise exception 'SHOULD_HAVE_FAILED';
exception when others then
  if sqlerrm <> public.read_only_message() then
    raise exception 'เทสต์ไม่ผ่าน: % — ได้ % (%) แทนข้อความอ่านอย่างเดียว', label, sqlstate, sqlerrm;
  end if;
end;
$$;
create function test.as_user(suffix text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || suffix, false);
$$;
-- จำลอง RPC เขียนข้อมูลแบบ security definer (เหมือนอนุมัติ/รับเข้า/ปิด batch — ข้าม RLS)
create function test.definer_write() returns void language sql security definer as $$
  update public.customers set notes = notes where id = (select id from public.customers order by created_at limit 1);
$$;
create function test.check_cannot_write(label text) returns void language plpgsql as $$
begin
  perform test.expect_read_only(
    $sql$insert into public.customers (name, contact_code) values ('ลูกค้าทดสอบ dev', 'C-DEV-01')$sql$,
    label || ': เพิ่มลูกค้า');
  perform test.expect_read_only('update public.customers set notes = ''dev''', label || ': แก้ลูกค้า');
  perform test.expect_read_only('delete from public.customers', label || ': ลบลูกค้า');
  perform test.expect_read_only('update public.production_orders set notes = notes', label || ': แก้ใบสั่งผลิต');
  perform test.expect_read_only('delete from public.production_orders', label || ': ลบใบสั่งผลิต');
  perform test.expect_read_only(
    'insert into public.stock_movements select * from public.stock_movements limit 1', label || ': เพิ่ม movement');
  perform test.expect_read_only('update public.stock_movements set quantity = quantity', label || ': แก้ movement');
  perform test.expect_read_only('update public.billing_payments set amount = amount', label || ': แก้รับชำระ');
  perform test.expect_read_only('delete from public.expense_payments', label || ': ลบจ่ายชำระ');
  perform test.expect_read_only('update public.profiles set full_name = full_name', label || ': แก้ผู้ใช้');
  perform test.expect_read_only('update public.positions set sort_order = sort_order', label || ': แก้ตำแหน่ง');
  perform test.expect_read_only('select test.definer_write()', label || ': RPC security definer');
  perform test.expect_error(
    $sql$insert into storage.objects (bucket_id, name) values ('erp-attachments', 'general/dev.jpg')$sql$,
    '42501', label || ': อัปโหลดรูป');
end;
$$;
grant execute on function test.check_cannot_write(text) to authenticated;

create function test.check_secrets_hidden(label text) returns void language plpgsql as $$
begin
  perform test.assert(not public.can_see_material_names(), label || ': ตัวตรวจชื่อสาร = ไม่เห็น');
  perform test.assert(not public.can_see_formula_percentages(), label || ': ตัวตรวจ % สูตร = ไม่เห็น');
  perform test.assert(not public.can_see_costs(), label || ': ตัวตรวจต้นทุน = ไม่เห็น');
  perform test.assert(not public.can_see_rd(), label || ': ตัวตรวจ R&D = ไม่เห็น');
  perform test.assert((select count(*) from public.material_secrets) = 0, label || ': ไม่เห็นชื่อสารจริง');
  perform test.assert((select count(*) from public.v_materials where material_name is not null) = 0,
    label || ': v_materials ไม่มีชื่อจริง');
  perform test.assert((select count(*) from public.bom_item_formula_percentages) = 0, label || ': ไม่เห็น % สูตร');
  perform test.assert((select count(*) from public.material_prices) = 0, label || ': ไม่เห็นราคาซื้อ');
  perform test.assert((select count(*) from public.rd_trials) = 0, label || ': ไม่เห็นงาน R&D');
  perform test.assert(not exists (select 1 from public.audit_log
                                  where table_name in ('material_secrets', 'bom_item_formula_percentages', 'material_prices')),
    label || ': audit log ไม่มีแถวตารางลับ');
  perform test.assert((select count(*) from public.audit_log_archives) = 0, label || ': ไม่เห็นไฟล์เก็บถาวร audit');
end;
$$;
grant execute on function test.check_secrets_hidden(text) to authenticated;
grant execute on all functions in schema test to authenticated, anon, service_role;

-- ---------------------------------------------------------------------
-- ตำแหน่ง + ตัวกันครบทุกตาราง
-- ---------------------------------------------------------------------
select test.assert(exists (select 1 from public.positions where code = 'developer' and name_th = 'ผู้พัฒนาระบบ'),
  'มีตำแหน่งผู้พัฒนาระบบ');
select test.assert(not exists (
  select 1 from pg_class as class_row
  join pg_namespace as namespace_row on namespace_row.oid = class_row.relnamespace
  where namespace_row.nspname = 'public' and class_row.relkind in ('r', 'p')
    and (not exists (select 1 from pg_trigger where tgrelid = class_row.oid and tgname = class_row.relname || '_read_only_guard')
         or (select count(*) from pg_policies
             where schemaname = 'public' and tablename = class_row.relname
               and policyname like class_row.relname || '_read_only_%' and permissive = 'RESTRICTIVE') <> 3)),
  'ทุกตารางใน public มีตัวกันอ่านอย่างเดียว (ตารางใหม่ต้องเรียก add_read_only_guard)');

-- พนักงานผู้พัฒนาระบบ ...0f (ผู้บริหารตั้งตำแหน่งให้) → เปิดสิทธิ์สลับอัตโนมัติ
insert into auth.users (id, email, raw_user_meta_data)
values ('00000000-0000-0000-0000-00000000000f', 'developer@test.local', '{"full_name": "ทดสอบ ผู้พัฒนาระบบ"}');
set role authenticated;
select test.as_user('01');
update public.profiles set position_code = 'developer' where id = '00000000-0000-0000-0000-00000000000f';
select test.assert((select can_switch_role from public.profiles where id = '00000000-0000-0000-0000-00000000000f'),
  'ผู้พัฒนาระบบเปิดสิทธิ์สลับอัตโนมัติ');
-- ผู้บริหารยังเขียนได้ตามปกติ (ตัวกันไม่กระทบตำแหน่งอื่น)
select test.assert(not public.is_read_only_user(), 'ผู้บริหารไม่ใช่อ่านอย่างเดียว');
update public.customers set notes = notes where id = (select id from public.customers order by created_at limit 1);
select test.assert((select count(*) from public.v_materials where material_name is not null) > 0,
  'ผู้บริหารเห็นชื่อสารจริง (ตัวเทียบ)');

-- ---------------------------------------------------------------------
-- ผู้พัฒนาระบบ: มุมมองตัวเอง
-- ---------------------------------------------------------------------
select test.as_user('0f');
select test.assert(public.is_read_only_user(), 'ผู้พัฒนาระบบ = อ่านอย่างเดียว');
select test.assert(public.current_position_code() = 'developer', 'ยังไม่สลับ = ตำแหน่งตัวเอง');

select test.check_cannot_write('มุมมองตัวเอง');

select test.check_secrets_hidden('มุมมองตัวเอง');

-- ---------------------------------------------------------------------
-- สลับดูในฐานะผู้บริหาร → เห็นหน้า/ข้อมูลทั่วไปของผู้บริหาร แต่ยังเขียนไม่ได้ + ความลับสูตรยังปิด
-- ---------------------------------------------------------------------
select test.assert(public.set_view_as_position('executive') = 'executive', 'ผู้พัฒนาระบบสลับเป็นผู้บริหารได้');
select test.assert(public.current_position_code() = 'executive', 'มุมมอง = ผู้บริหาร');
select test.assert(public.is_read_only_user(), 'สลับแล้วยังอ่านอย่างเดียว (ตรวจตำแหน่งจริง)');
select test.assert((select count(*) from public.customers) > 0, 'ในฐานะผู้บริหาร: เห็นลูกค้า');
select test.assert((select count(*) from public.production_orders) > 0, 'ในฐานะผู้บริหาร: เห็นใบสั่งผลิต');
select test.assert((select count(*) from public.billing_payments) = 0, 'ในฐานะผู้บริหาร: ไม่เห็นรับชำระ (ชุด 29 ปิดการเงิน)');
select test.assert((select count(*) from public.audit_log) > 0, 'ในฐานะผู้บริหาร: เห็นบันทึกตรวจสอบ');
select test.check_cannot_write('ในฐานะผู้บริหาร');
select test.check_secrets_hidden('ในฐานะผู้บริหาร');
select test.expect_error('select * from public.finance_sku_margins(current_date - 365, current_date)', '42501',
  'รายงานกำไรต่อ SKU (ต้นทุนจริง)');
select test.expect_error('select public.opening_balance_report(current_date)', '42501',
  'ยอดยกมา (มูลค่าสต็อกตามต้นทุน)');

-- audit: การสลับบันทึกผู้ทำจริง + ตำแหน่งที่สลับ
select test.assert(exists (select 1 from public.v_audit_log
                           where table_name = 'profiles' and changed_by = '00000000-0000-0000-0000-00000000000f'
                             and acting_as_position = 'executive' and changed_by_position = 'developer'),
  'audit: ผู้พัฒนาระบบ ดูในฐานะผู้บริหาร');

-- R&D / จัดซื้อ ก็ยังปิดความลับ
select public.set_view_as_position('rd');
select test.check_secrets_hidden('ในฐานะ R&D');
select public.set_view_as_position('purchasing');
select test.check_secrets_hidden('ในฐานะจัดซื้อ');
select test.check_cannot_write('ในฐานะจัดซื้อ');

-- จดการถูกปฏิเสธ (หน้าเว็บเรียกหลังกดปุ่ม) → read_only_denials + audit_log
select public.log_read_only_denial('insert:customers', '#/customers/new');
select public.log_read_only_denial('insert:customers', '#/customers/new');  -- ซ้ำใน 10 วินาที = ไม่จดซ้ำ
select test.assert((select count(*) from public.read_only_denials
                    where user_id = '00000000-0000-0000-0000-00000000000f' and viewing_as_position = 'purchasing') = 1,
  'จดการถูกปฏิเสธ 1 ครั้ง (พร้อมมุมมองที่สลับ)');
select test.expect_error($sql$insert into public.read_only_denials (user_id, action) values (auth.uid(), 'x')$sql$,
  '42501', 'เขียน read_only_denials ตรงไม่ได้');

-- กลับมุมมองตัวเอง
select test.assert(public.set_view_as_position(null) = 'developer', 'กลับมุมมองตัวเอง');

-- ผู้บริหารเห็นประวัติการถูกปฏิเสธใน audit
select test.as_user('01');
select test.assert(exists (select 1 from public.audit_log
                           where table_name = 'read_only_denials' and changed_by = '00000000-0000-0000-0000-00000000000f'),
  'audit: มีแถวการถูกปฏิเสธ');
select test.assert((select count(*) from public.read_only_denials) = 1, 'ผู้บริหารเห็นการถูกปฏิเสธ');
-- คนอื่นที่ไม่ใช่ผู้พัฒนาระบบเรียก log = ไม่มีผล
select public.log_read_only_denial('test', null);
select test.assert((select count(*) from public.read_only_denials) = 1, 'ผู้บริหารเรียก log ไม่จด');
-- ผู้บริหารยังเห็นความลับตามปกติ
select test.assert(public.can_see_formula_percentages() and public.can_see_costs(), 'ผู้บริหารเห็น % และต้นทุน');

-- ตำแหน่งอื่นสลับมุมมองไม่ได้ (ชุด 21 ยังอยู่)
select test.as_user('0a');
select test.expect_error($sql$select public.set_view_as_position('executive')$sql$, '42501', 'ผู้จัดการโรงงานสลับไม่ได้');

reset role;
-- เปลี่ยนผู้พัฒนาระบบเป็นตำแหน่งอื่น → ปิดสิทธิ์สลับ (ไม่ให้ค้างไว้)
update public.profiles set position_code = 'planner' where id = '00000000-0000-0000-0000-00000000000f';
select test.assert(not (select can_switch_role from public.profiles where id = '00000000-0000-0000-0000-00000000000f'),
  'เปลี่ยนตำแหน่ง → ปิดสิทธิ์สลับ');
update public.profiles set position_code = 'developer' where id = '00000000-0000-0000-0000-00000000000f';

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
