-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 17: ค้นหากลาง · แท็ก · ย้อนรอย Lot + ข้อความ LINE 100 ตัวอักษร + ผู้จัดการอ่านประวัติ LINE
-- รันผ่าน: npm run test:db (ต่อจาก 99n — มี Lot FG ที่แพ็คแล้ว ส่งลูกค้าแล้ว ใบวางบิล จากเทสต์ 90-99)
-- ผู้ใช้: ...01 ผู้บริหาร · ...04 คลัง · ...08 แพ็ค · ...0a ผู้จัดการ · ...0c การเงิน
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
grant execute on all functions in schema test to authenticated, anon, service_role;

-- Lot FG ที่แพ็คจาก Batch แล้วและมีใบส่งของ
create function test.fg_lot() returns uuid language sql as $$
  select run.fg_lot_id from public.packing_runs as run
  join public.delivery_note_items as item on item.lot_id = run.fg_lot_id
  join public.delivery_notes as note on note.id = item.delivery_note_id and note.status <> 'cancelled'
  order by run.created_at limit 1
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;

set role authenticated;
-- ---------------------------------------------------------------------
-- 1) LINE: ตัด 100 ตัวอักษร (ปิดชื่อสารก่อนตัด) · ผู้จัดการอ่านประวัติได้ แก้ไม่ได้
-- ---------------------------------------------------------------------
select test.as_user('08');
create temporary table long_message as
  select public.enqueue_notification('qc_failed', 'LONG-1', '#/qc', 'วิตามินซี ' || repeat('ก', 150)) as id;
grant select on long_message to authenticated;
select test.as_user('01');
select test.assert((select length(message) = 100 and message like 'M-____ %' and message like '%…' from public.notifications
                    where id = (select id from long_message)), 'ข้อความ LINE ตัดที่ 100 ตัวอักษร + ปิดชื่อสาร');
select test.as_user('0a');
select test.assert((select count(*) from public.v_notifications) > 0
    and (select count(*) from public.line_groups) >= 5, 'ผู้จัดการอ่านประวัติ + ชื่อกลุ่มได้');  -- ชุด 27 เพิ่มกลุ่มบัญชี
update public.notification_rules set is_enabled = false;
update public.line_groups set line_group_ref = null;
select test.as_user('01');
select test.assert((select count(*) from public.notification_rules where not is_enabled) = 0
    and (select count(*) from public.line_groups where line_group_ref is not null) >= 1, 'ผู้จัดการแก้ตั้งค่า LINE ไม่ได้');
select test.as_user('0c');
select test.assert((select count(*) from public.v_notifications) = 0, 'การเงินไม่เห็นประวัติ LINE');

-- ---------------------------------------------------------------------
-- 2) ค้นหากลางตามสิทธิ์
-- ---------------------------------------------------------------------
select test.as_user('01');
select test.assert((select count(*) from public.global_search('BN-') where entity_type = 'billing_note') >= 1
    and (select count(*) from public.global_search('วิตามิน') where entity_type = 'material') = 1
    and (select title from public.global_search('วิตามิน') where entity_type = 'material') like 'M-____ วิตามิน%'
    and (select count(*) from public.global_search('FG-') where entity_type = 'lot') >= 1
    and (select bool_and(link like '#/%') from public.global_search('M-0')),
  'ผู้บริหาร: ค้นเลขใบวางบิล · ชื่อสาร · Lot · ลิงก์ในระบบ');
select test.assert((select match_rank from public.global_search((select document_number from public.billing_notes limit 1)) limit 1) = 0,
  'ตรงทั้งคำมาก่อน');
select test.assert((select count(*) from public.global_search('a')) = 0, 'คำค้นสั้นเกิน = ไม่ค้น');
select test.as_user('08');
select test.assert((select count(*) from public.global_search('BN-') where entity_type = 'billing_note') = 0, 'แพ็คค้นใบวางบิลไม่เจอ');
select test.assert((select count(*) from public.global_search('วิตามิน') where entity_type in ('material', 'lot')) = 0, 'แพ็คค้นชื่อสารไม่เจอ');
select test.assert((select count(*) from public.global_search('M-0001') where entity_type = 'material') = 1
    and (select title from public.global_search('M-0001') where entity_type = 'material') = 'M-0001', 'แพ็คเห็นแค่รหัสสาร');
select test.as_user('0c');
select test.assert((select count(*) from public.global_search('BN-') where entity_type = 'billing_note') >= 1,
  'การเงินค้นใบวางบิลเจอ');

-- ---------------------------------------------------------------------
-- 3) แท็ก: ติดได้เฉพาะเอกสารที่เห็น · เห็นแท็กเฉพาะเอกสารที่เห็น · ค้นด้วย #แท็ก
-- ---------------------------------------------------------------------
select test.as_user('08');
insert into public.document_tags (entity_type, entity_id, tag) values ('lot', test.fg_lot(), 'ด่วน');
select test.expect_error($$insert into public.document_tags (entity_type, entity_id, tag) values ('lot', test.fg_lot(), 'ด่วน')$$,
  '23505', 'แท็กซ้ำบนเอกสารเดียวกันไม่ได้');
select test.expect_error($$insert into public.document_tags (entity_type, entity_id, tag) values ('lot', test.fg_lot(), '#ด่วน')$$,
  '23514', 'แท็กห้ามมี #');
select test.expect_error($$insert into public.document_tags (entity_type, entity_id, tag) values ('unknown', test.fg_lot(), 'x')$$,
  '42501', 'ชนิดเอกสารที่ไม่รู้จัก (RLS ปฏิเสธก่อน)');
select test.as_user('0c');
create temporary table finance_bill as select id from public.billing_notes limit 1;
grant select on finance_bill to authenticated;
insert into public.document_tags (entity_type, entity_id, tag) values ('billing_note', (select id from finance_bill), 'ติดตามหนี้');
select test.as_user('08');
select test.expect_error($$insert into public.document_tags (entity_type, entity_id, tag) values ('billing_note', (select id from finance_bill), 'x')$$,
  '42501', 'แพ็คติดแท็กใบวางบิลไม่ได้');
select test.assert((select count(*) from public.v_tag_counts where tag = 'ติดตามหนี้') = 0
    and (select document_count from public.v_tag_counts where tag = 'ด่วน') = 1
    and (select count(*) from public.global_search('#ด่วน')) = 1
    and (select count(*) from public.global_search('#ติดตามหนี้')) = 0,
  'แพ็คเห็นแท็กเฉพาะเอกสารที่เห็น · ค้น #ด่วน เจอ Lot');
select test.as_user('04');
delete from public.document_tags where tag = 'ด่วน';
select test.as_user('08');
select test.assert((select count(*) from public.document_tags where tag = 'ด่วน') = 1, 'คนอื่นลบแท็กของเราไม่ได้');
select test.as_user('01');
delete from public.document_tags where tag = 'ติดตามหนี้';
select test.assert((select count(*) from public.document_tags where tag = 'ติดตามหนี้') = 0, 'ผู้บริหารลบแท็กได้');

-- ---------------------------------------------------------------------
-- 4) ย้อนรอย Lot
-- ---------------------------------------------------------------------
select test.as_user('01');
create temporary table fg_trace as select public.trace_lot(test.fg_lot()) as data;
grant select on fg_trace to authenticated;
select test.assert(
  (select data -> 'lot' ->> 'lot_kind' = 'fg'
      and jsonb_array_length(data -> 'batches') >= 1
      and jsonb_array_length(data -> 'inputs') >= 1
      and jsonb_array_length(data -> 'deliveries') >= 1
      and jsonb_array_length(data -> 'timeline') >= 2
      and (data -> 'inputs' -> 0 ->> 'material_code') like 'M-%'
      and (data -> 'inputs' -> 0 ->> 'material_name') is not null
   from fg_trace),
  'ย้อนกลับจาก Lot FG: Batch · Lot วัตถุดิบ (ผู้บริหารเห็นชื่อ) · ใบส่งของ · เส้นเวลา');
select test.assert(
  (select (data -> 'timeline' -> 0 ->> 'at') <= (data -> 'timeline' -> -1 ->> 'at') from fg_trace), 'เส้นเวลาเรียงเก่า → ใหม่');
create temporary table material_trace as
  select public.trace_lot(((select data -> 'inputs' -> 0 ->> 'lot_id' from fg_trace))::uuid) as data;
grant select on material_trace to authenticated;
select test.assert(
  (select data -> 'lot' ->> 'lot_kind' = 'material'
      and exists (select 1 from jsonb_array_elements(data -> 'outputs') as output where (output ->> 'lot_id')::uuid = test.fg_lot())
      and jsonb_array_length(data -> 'deliveries') >= 1
      and jsonb_array_length(data -> 'inputs') = 0
   from material_trace),
  'ไปข้างหน้าจาก Lot วัตถุดิบ: อยู่ใน Lot FG ไหน · ส่งลูกค้าไหน');
select test.as_user('08');
select test.assert(
  (select bool_and(input ->> 'material_name' is null) from jsonb_array_elements(public.trace_lot(test.fg_lot()) -> 'inputs') as input),
  'แพ็คย้อนรอยได้แต่ไม่เห็นชื่อสาร (รหัสเท่านั้น)');
select test.expect_error($$select public.trace_lot(gen_random_uuid())$$, 'P0002', 'Lot ที่ไม่มี');
reset role;

set role anon;
select test.expect_error($$select * from public.global_search('BN-')$$, '42501', 'anon ค้นหาไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
