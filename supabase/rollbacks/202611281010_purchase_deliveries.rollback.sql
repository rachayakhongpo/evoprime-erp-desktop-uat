-- ถอย migration 12: นัดของเข้า + views จัดซื้อ
-- คำเตือน: นัดของเข้าทั้งหมดจะหาย
begin;
drop view if exists public.v_material_shortages;
drop view if exists public.v_material_arrivals;
drop view if exists public.v_purchase_orders;
drop function if exists public.schedule_purchase_delivery(uuid, date, time, text, uuid);
drop table if exists public.purchase_order_deliveries;
delete from supabase_migrations.schema_migrations where version = '202611281010';
commit;
