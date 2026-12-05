-- ถอย migration 6: ใบสั่งผลิต
-- คำเตือน: ใบสั่งผลิตและไทม์ไลน์ทั้งหมดจะหาย — ต้องถอย 202611241020 ก่อน
begin;
drop view if exists public.v_customer_po_item_progress;
drop view if exists public.v_production_orders;
drop function if exists public.change_production_order_status(uuid, text, text);
drop function if exists public.allowed_next_production_statuses(text);
drop table if exists public.production_order_events;
drop table if exists public.production_orders;
drop function if exists public.log_production_order_created();
drop function if exists public.validate_production_order();
delete from supabase_migrations.schema_migrations where version = '202611241010';
commit;
