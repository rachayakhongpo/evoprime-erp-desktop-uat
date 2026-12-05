-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 16: LINE แจ้งเตือน — ค่าเริ่มต้น · คิว+ปิดชื่อสาร+กันซ้ำ · เปิด/ปิดเหตุการณ์ · สรุปรายวัน · สิทธิ์
-- รันผ่าน: npm run test:db (ต่อจาก 99m)
-- ผู้ใช้: ...01 ผู้บริหาร · ...08 แพ็ค · ...0c การเงิน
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

-- ---------------------------------------------------------------------
-- ค่าเริ่มต้น
-- ---------------------------------------------------------------------
-- ชุด 27 เพิ่มกลุ่ม "ERP-บัญชี" → ตรวจ 5 กลุ่มตั้งต้นของชุด 16 ยังอยู่ครบ
select test.assert((select count(*) from public.line_groups
                    where code in ('executive', 'planning_purchasing', 'warehouse_qc', 'production_packing', 'shipping')) = 5
    and (select count(*) from public.notification_rules where not is_enabled) = 0
    and (select count(*) from public.notification_rule_groups) >= 30
    and exists (select 1 from public.notification_rules where event_type = 'daily_summary' and kind = 'system'),
  '5 กลุ่ม · ทุกเหตุการณ์เปิด · ผูกกลุ่มครบ');

set role authenticated;
-- ---------------------------------------------------------------------
-- คิวข้อความ: ปิดชื่อสาร · กันซ้ำ · ลิงก์ในระบบเท่านั้น
-- ---------------------------------------------------------------------
select test.as_user('08');
create temporary table queued as
  select public.enqueue_notification('qc_failed', 'M-0001-2611-001', '#/stock/lots/x', 'ถุงวิตามินซีฉีก 2 ถุง') as id;
grant select on queued to authenticated;
select test.assert((select id is not null from queued), 'พนักงานทั่วไปส่งแจ้งเตือนได้');
select test.assert(public.enqueue_notification('qc_failed', 'M-0001-2611-001', '#/stock/lots/x', 'ถุงวิตามินซีฉีก 2 ถุง') is null,
  'ข้อความเดิมวันเดียวกัน = ไม่ส่งซ้ำ');
select test.assert(public.enqueue_notification('qc_failed', 'M-0001-2611-001', '#/stock/lots/x', 'ถุงที่ 3 ฉีกเพิ่ม') is not null,
  'ข้อความต่างกัน = ส่งได้');
select test.expect_error($$select public.enqueue_notification('qc_failed', null, 'https://evil.example', 'x')$$, '23514', 'ลิงก์นอกระบบไม่ได้');
select test.expect_error($$select public.enqueue_notification('no_such_event')$$, '23514', 'เหตุการณ์ที่ไม่รู้จัก');
select test.expect_error($$select public.enqueue_notification('payment_overdue')$$, '23514', 'เหตุการณ์รายวันส่งทันทีไม่ได้');
select test.assert((select count(*) from public.notifications) = 0, 'แพ็คไม่เห็นประวัติการส่ง (RLS)');
update public.notification_rules set is_enabled = false;
select test.as_user('01');
select test.assert((select count(*) from public.notification_rules where not is_enabled) = 0, 'แพ็คแก้การตั้งค่าไม่มีผล (RLS)');
select test.assert(
  (select message from public.notifications where id = (select id from queued))
    = 'ถุง' || (select material.code from public.material_secrets as secret join public.materials as material on material.id = secret.material_id
                where secret.name = 'วิตามินซี') || 'ฉีก 2 ถุง'
    and (select status = 'pending' and created_by_name is not null and event_description like 'QC%' from public.v_notifications
         where id = (select id from queued)),
  'ชื่อสารจริงในข้อความถูกแทนด้วยรหัส M-xxxx · รอส่ง · ผู้แจ้ง');

-- ผู้บริหารปิดเหตุการณ์ → ไม่เข้าคิว
update public.notification_rules set is_enabled = false where event_type = 'plan_published';
select test.assert(public.enqueue_notification('plan_published', null, '#/planning', 'แผน 7 วัน') is null, 'ปิดเหตุการณ์แล้วไม่ส่ง');
update public.notification_rules set is_enabled = true where event_type = 'plan_published';
-- ตั้ง Group ID: รูปแบบต้องถูก
select test.expect_error($$update public.line_groups set line_group_ref = 'abc' where code = 'executive'$$, '23514', 'Group ID รูปแบบผิด');
update public.line_groups set line_group_ref = 'C' || repeat('a', 32) where code = 'executive';

-- ---------------------------------------------------------------------
-- สรุปรายวัน
-- ---------------------------------------------------------------------
select test.assert(
  (select count(*) from public.preview_line_daily_summary()) >= 1
    and (select bool_and(summary like 'สรุปงานค้าง %' and summary like '%รายการ%') from public.preview_line_daily_summary())
    and (select summary not like '%บาท%' from public.preview_line_daily_summary() where group_code = 'executive'),
  'ตัวอย่างสรุปรายวัน: มีงานค้าง · ไม่มีจำนวนเงิน');
select test.assert(public.enqueue_daily_summary() >= 1, 'ผู้บริหารกดส่งสรุปตอนนี้ได้');
select test.assert(public.enqueue_daily_summary() = 0, 'สรุปวันเดียวกันส่งกลุ่มละครั้งเดียว');
select test.assert((select bool_and(target_group_id is not null and event_type = 'daily_summary') from public.notifications
                    where event_type = 'daily_summary'), 'สรุปรายวันส่งเฉพาะกลุ่มของมัน');
update public.notification_rules set is_enabled = false where event_type = 'daily_summary';
select test.assert((select count(*) from public.preview_line_daily_summary()) = 0, 'ปิดสรุปรายวัน → ไม่มีสรุป');
update public.notification_rules set is_enabled = true where event_type = 'daily_summary';

-- ส่งใหม่เฉพาะที่ล้ม
reset role;
update public.notifications set status = 'failed', attempts = 3, last_error = '401' where id = (select id from queued);
set role authenticated;
select test.as_user('01');
select public.retry_notification((select id from queued));
select test.assert((select status = 'pending' and attempts = 0 from public.notifications where id = (select id from queued)), 'ส่งใหม่ → กลับเข้าคิว');
select test.expect_error($$select public.retry_notification((select id from queued))$$, '23514', 'ข้อความรอส่งอยู่แล้ว ส่งใหม่ไม่ได้');
select test.as_user('0c');
select test.expect_error($$select public.retry_notification((select id from queued))$$, '42501', 'การเงินส่งใหม่ไม่ได้');
select test.expect_error($$select * from public.preview_line_daily_summary()$$, '42501', 'การเงินดูตัวอย่างสรุปไม่ได้');
select test.expect_error($$select public.enqueue_daily_summary()$$, '42501', 'การเงินสั่งส่งสรุปไม่ได้');
reset role;

-- service role (Edge Function ตามเวลา 08:00): สั่งสรุปได้โดยไม่มีผู้ใช้
select set_config('request.jwt.claim.sub', '', false);
set role service_role;
select test.assert(public.enqueue_daily_summary(current_date + 1) >= 1, 'service role สร้างสรุปของวันได้');
reset role;

set role anon;
select test.expect_error($$select public.enqueue_notification('qc_failed')$$, '42501', 'anon ส่งแจ้งเตือนไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
