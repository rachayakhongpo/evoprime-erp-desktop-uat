-- ถอย migration 8: แผนจองสาร
-- คำเตือน: ข้อมูลการจองทั้งหมดจะหาย
begin;
drop function if exists public.convert_reservation_to_production_order(uuid, date, uuid);
drop view if exists public.v_material_planning_requirements;
drop view if exists public.v_reservation_material_requirements;
drop table if exists public.material_reservations;
drop function if exists public.validate_material_reservation();
drop view if exists public.v_bom_item_quantities;
delete from supabase_migrations.schema_migrations where version = '202611241030';
commit;
