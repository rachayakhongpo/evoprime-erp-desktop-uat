-- ถอย migration 2/4: ลบตารางข้อมูลหลักทั้งหมด
-- คำเตือน: ข้อมูลสาร Supplier ลูกค้า SKU ห้อง จะหายทั้งหมด — ต้องถอย 202611110920 ก่อน
begin;

drop table if exists public.storage_locations;
drop table if exists public.production_rooms;
drop table if exists public.sku_prices;
drop table if exists public.sku_packaging_levels;
drop table if exists public.skus;
drop table if exists public.customer_finance_terms;
drop table if exists public.customers;
drop table if exists public.material_prices;
drop table if exists public.material_suppliers;
drop table if exists public.suppliers;
drop table if exists public.material_secrets;
drop table if exists public.materials;
drop function if exists public.assign_material_code();
drop sequence if exists public.material_code_seq;
drop table if exists public.material_groups;
drop table if exists public.material_categories;

delete from supabase_migrations.schema_migrations where version = '202611110910';
commit;
