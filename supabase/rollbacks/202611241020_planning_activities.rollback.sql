-- ถอย migration 7: กิจกรรมบนกระดานแผนผลิต
-- คำเตือน: การ์ดแผนทั้งหมดจะหาย — ต้องถอย 202611241030 ก่อน
begin;
drop function if exists public.shift_production_order_activities(uuid, interval, timestamptz);
drop view if exists public.v_room_schedule_conflicts;
drop view if exists public.v_master_schedule;
drop table if exists public.plan_activities;
drop function if exists public.validate_plan_activity();
delete from supabase_migrations.schema_migrations where version = '202611241020';
commit;
