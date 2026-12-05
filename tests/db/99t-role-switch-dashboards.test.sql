-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 20: สลับมุมมองตำแหน่ง (สิทธิ์ฐานข้อมูลตามตำแหน่งที่เลือก) + Dashboard ต่อฝ่าย
-- รันผ่าน: npm run test:db (ต่อจาก 99s)
-- ผู้ใช้: ...01 ผู้บริหาร · ...0a ผู้จัดการโรงงาน · ...04 คลัง · ...07 ผลิต · ...0c การเงิน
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
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || suffix, false)
$$;

-- ---------------------------------------------------------------------
-- 1) สลับมุมมองตำแหน่ง
-- ---------------------------------------------------------------------
set role authenticated;
-- สลับได้เฉพาะบัญชีผู้บริหาร (คำตอบ PR #26 ข้อ 1)
select test.as_user('0a');
select test.expect_error($$select public.set_view_as_position('warehouse')$$, '42501', 'ผู้จัดการสลับมุมมองไม่ได้');
-- RLS: ผู้จัดการแก้ profile ไม่ได้ → update ไม่โดนแถวใดเลย
update public.profiles set can_switch_role = true where id = auth.uid();
select test.assert(not (select can_switch_role from public.profiles where id = auth.uid()), 'ผู้จัดการเปิดสิทธิ์สลับให้ตัวเองไม่ได้');

select test.as_user('01');
select test.expect_error($$select public.set_view_as_position('warehouse')$$, '42501', 'ผู้บริหารยังไม่เปิดสิทธิ์ = สลับไม่ได้');
update public.profiles set can_switch_role = true where id = '00000000-0000-0000-0000-00000000000a';
select test.assert(not (select can_switch_role from public.profiles where id = '00000000-0000-0000-0000-00000000000a'),
  'เปิดสิทธิ์สลับให้ผู้จัดการไม่ได้ (เฉพาะผู้บริหาร — ระบบปิดให้อัตโนมัติ)');
update public.profiles set can_switch_role = true where id = auth.uid();
select test.expect_error($$update public.profiles set view_as_position = 'warehouse' where id = auth.uid()$$,
  '42501', 'ตั้งมุมมองตรง ๆ ไม่ได้ (ผ่านเมนูเท่านั้น)');
select test.assert(public.current_position_code() = 'executive', 'ก่อนสลับ = ตำแหน่งจริง');
select test.expect_error($$select public.set_view_as_position('nobody')$$, '22023', 'ตำแหน่งไม่มีจริง');

-- สลับเป็นผลิต → ฐานข้อมูลซ่อนชื่อสารจริงตามตำแหน่งผลิต
select test.assert(public.set_view_as_position('production') = 'production', 'สลับเป็นผลิต');
select test.assert(public.current_position_code() = 'production' and public.real_position_code() = 'executive',
  'ตำแหน่งที่มีผล = ผลิต · ตำแหน่งจริง = ผู้บริหาร');
select test.assert((select count(*) from public.v_materials where material_name is not null) = 0,
  'ในฐานะผลิต: ไม่เห็นชื่อสารจริง (RLS/view บังคับจริง)');
select test.assert(not public.can_see_material_names() and not public.can_see_formula_percentages(),
  'สิทธิ์ความลับสูตรตามตำแหน่งที่สลับ');

-- ทำรายการตอนสลับ → audit = คนจริง + ในฐานะ
insert into public.document_tags (entity_type, entity_id, tag)
select 'production_order', id, 'ทดสอบสลับ' from public.production_orders limit 1;
reset role;
select test.assert((select changed_by = '00000000-0000-0000-0000-000000000001' and acting_as_position = 'production'
                    from public.audit_log where table_name = 'document_tags' order by changed_at desc, id limit 1),
  'audit: ผู้ทำจริง + ในฐานะ ผลิต');
set role authenticated;
select test.as_user('01');

-- สลับเป็นคลัง → เห็นชื่อสาร (ตามคลัง) · ไม่เห็นการเงิน · แก้ผู้ใช้ไม่ได้
select public.set_view_as_position('warehouse');
select test.assert((select count(*) from public.v_materials where material_name is not null) > 0, 'ในฐานะคลัง: เห็นชื่อสาร');
select test.assert((select count(*) from public.billing_notes) = 0, 'ในฐานะคลัง: ไม่เห็นใบวางบิล');
update public.profiles set nickname = 'x-test' where id = '00000000-0000-0000-0000-000000000004';
select test.assert((select coalesce(nickname, '') <> 'x-test' from public.profiles where id = '00000000-0000-0000-0000-000000000004'),
  'ในฐานะคลัง: แก้ผู้ใช้ไม่ได้');

-- กลับเป็นตัวเอง
select test.assert(public.set_view_as_position(null) = 'executive', 'กลับเป็นตัวเอง');
select test.assert((select view_as_position is null from public.profiles where id = auth.uid()), 'ล้างมุมมองแล้ว');
delete from public.document_tags where tag = 'ทดสอบสลับ';
reset role;
select test.assert((select acting_as_position is null from public.audit_log where table_name = 'document_tags'
                    order by changed_at desc, id limit 1), 'audit ตอนเป็นตัวเอง: ไม่มี "ในฐานะ"');

-- ย้ายผู้บริหารไปตำแหน่งอื่นระหว่างสลับ → ปิดสิทธิ์ + กลับตำแหน่งจริงอัตโนมัติ
set role authenticated;
select test.as_user('01');
select public.set_view_as_position('packing');
reset role;
update public.profiles set position_code = 'factory_manager' where id = '00000000-0000-0000-0000-000000000001';
select test.assert((select not can_switch_role and view_as_position is null from public.profiles
                    where id = '00000000-0000-0000-0000-000000000001'), 'ไม่ใช่ผู้บริหารแล้ว = ปิดสิทธิ์สลับ + ล้างมุมมอง');
update public.profiles set position_code = 'executive' where id = '00000000-0000-0000-0000-000000000001';
set role authenticated;

-- ---------------------------------------------------------------------
-- 2) Dashboard ต่อฝ่าย
-- ---------------------------------------------------------------------
select test.as_user('01');
select test.assert(
  (select bool_and(public.department_dashboard(department, current_date - 365, current_date) ? 'kpis'
               and public.department_dashboard(department, current_date - 365, current_date) ? 'charts')
   from unnest(array['planner', 'purchasing', 'warehouse', 'qc', 'production', 'packing', 'finance', 'rd', 'overview']) as department),
  'ผู้บริหาร: ทุกฝ่ายมี kpis + charts');
select test.assert(public.department_dashboard('nobody', current_date, current_date) is null, 'ฝ่ายไม่รู้จัก = null');
select test.expect_error($$select public.department_dashboard('qc', current_date, current_date - 1)$$, '22023', 'ช่วงวันที่กลับด้าน');
select test.expect_error($$select public.department_dashboard('qc', current_date - 400, current_date)$$, '22023', 'ช่วงเกิน 1 ปี');
select test.assert((public.department_dashboard('planner', current_date, current_date) -> 'charts' -> 'schedule_next_7_days') is not null
    and jsonb_array_length(public.department_dashboard('planner', current_date, current_date) -> 'charts' -> 'schedule_next_7_days') = 7,
  'ตารางงาน 7 วัน = 7 แถว');
select test.assert((public.department_dashboard('overview', current_date - 365, current_date) -> 'kpis' ->> 'produced_units')::numeric > 0,
  'ภาพรวม: มียอดผลิตจาก Batch ที่ปิดในเทสต์ก่อนหน้า');
select test.assert((public.department_dashboard('overview', current_date - 365, current_date) -> 'kpis' -> 'gross_profit') <> 'null'::jsonb,
  'ผู้บริหาร: เห็นกำไรขั้นต้น');
select test.assert((public.department_dashboard('finance', current_date - 365, current_date) -> 'kpis' ->> 'sales')::numeric > 0,
  'ผู้บริหาร: เห็นยอดขาย');
select test.assert(jsonb_array_length(public.department_dashboard('finance', current_date, current_date) -> 'charts' -> 'receivable_aging') = 5,
  'อายุลูกหนี้ 5 ช่วง');

-- ผู้จัดการโรงงาน: ภาพรวมได้ แต่ไม่มียอดขาย/กำไร (null)
select test.as_user('0a');
select test.assert((public.department_dashboard('overview', current_date - 365, current_date) -> 'kpis' -> 'gross_profit') = 'null'::jsonb
    and (public.department_dashboard('overview', current_date - 365, current_date) -> 'kpis' -> 'sales') = 'null'::jsonb
    and jsonb_array_length(public.department_dashboard('overview', current_date - 365, current_date) -> 'charts' -> 'profit_by_sku') = 0,
  'ผู้จัดการ: ไม่เห็นยอดขาย/กำไร');
select test.assert((public.department_dashboard('finance', current_date - 365, current_date) -> 'kpis' ->> 'sales')::numeric = 0,
  'ผู้จัดการ: การเงิน = 0 (RLS)');

-- การเงิน: เห็นยอดขาย ไม่เห็นกำไร
select test.as_user('0c');
select test.assert((public.department_dashboard('overview', current_date - 365, current_date) -> 'kpis' ->> 'sales')::numeric > 0
    and (public.department_dashboard('overview', current_date - 365, current_date) -> 'kpis' -> 'gross_profit') = 'null'::jsonb,
  'การเงิน: ยอดขายได้ กำไรไม่ได้');

-- ผู้บริหารสลับเป็นคลัง → Dashboard การเงินเป็น 0 ตามสิทธิ์คลัง
select test.as_user('01');
update public.profiles set can_switch_role = true where id = auth.uid();
select public.set_view_as_position('warehouse');
select test.assert((public.department_dashboard('finance', current_date - 365, current_date) -> 'kpis' ->> 'sales')::numeric = 0
    and (public.department_dashboard('overview', current_date - 365, current_date) -> 'kpis' -> 'gross_profit') = 'null'::jsonb,
  'ผู้บริหารในฐานะคลัง: ไม่เห็นยอดขาย/กำไร');
select public.set_view_as_position(null);
update public.profiles set can_switch_role = false where id = auth.uid();

-- ผู้ไม่มีตำแหน่ง
select test.as_user('0b');
select test.expect_error($$select public.department_dashboard('qc', current_date, current_date)$$, '42501', 'ไม่มีตำแหน่ง = ดูไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
