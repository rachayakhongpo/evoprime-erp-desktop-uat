-- ถอย migration 10: คำขอเลื่อนแผน
-- คำเตือน: คำขอทั้งหมดจะหาย (การเลื่อนแผนที่อนุมัติไปแล้วยังอยู่ในการ์ดและไทม์ไลน์)
begin;
drop view if exists public.v_reschedule_requests;
drop function if exists public.decide_reschedule_request(uuid, boolean, text, text);
drop table if exists public.plan_reschedule_requests;
drop function if exists public.validate_reschedule_request();
delete from supabase_migrations.schema_migrations where version = '202611271010';
commit;
