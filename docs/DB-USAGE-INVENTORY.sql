-- รายงานอ่านอย่างเดียวสำหรับ Supabase Sandbox
-- seq_scan/idx_scan เป็นสัญญาณประกอบเท่านั้น การไม่พบการอ่าน
-- อาจเกิดจากเพิ่ง reset สถิติ งานตามรอบ หรือการเขียนอย่างเดียว
select datname, stats_reset
from pg_stat_database
where datname = current_database();

select schemaname, relname, n_live_tup as estimated_rows,
       seq_scan, idx_scan, n_tup_ins, n_tup_upd, n_tup_del,
       pg_size_pretty(pg_total_relation_size(relid)) as total_size
from pg_stat_user_tables
where schemaname = 'public'
order by coalesce(seq_scan, 0) + coalesce(idx_scan, 0), relname;

-- ตารางที่มี foreign key จากที่อื่น ห้ามตัดสินจากจำนวนการอ่านเพียงอย่างเดียว
select conrelid::regclass as referencing_table,
       confrelid::regclass as referenced_table,
       conname
from pg_constraint
where contype = 'f'
order by 2, 1, 3;

-- ตรวจ view ที่พึ่งพาตารางโดยตรง
select table_schema, table_name, view_schema, view_name
from information_schema.view_table_usage
where table_schema = 'public'
order by 2, 4;

-- ก่อนเสนอให้ลบ ตรวจเพิ่มทั้ง RPC, triggers, Edge Functions,
-- integrations และไฟล์ export แล้วสำรองและทดสอบบน Sandbox

-- ผลจากการตรวจ source รุ่นนี้:
-- profiles, rd_trials, rd_trial_reviews, rd_handoffs และ staff_secondary_positions
-- ยังอยู่ในเส้นทางทำงานปัจจุบัน
-- staff_active_position เป็นตัวอย่างโครงสร้างเดิมที่หน้าเว็บไม่เรียกแล้ว
-- แต่ยังมี foreign key และถูกอ้างจาก rollback ของสิทธิ์หลายฝ่าย
-- ให้ตรวจจำนวนข้อมูลและการพึ่งพาบน Sandbox ก่อนเสนอให้ถอดออก
