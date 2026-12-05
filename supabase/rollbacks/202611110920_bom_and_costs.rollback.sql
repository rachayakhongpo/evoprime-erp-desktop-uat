-- ถอย migration 3/4: ลบตาราง BOM และฟังก์ชันที่เกี่ยวข้อง
-- คำเตือน: ข้อมูล BOM ทั้งหมดจะหาย — ต้องถอย 202611110930 ก่อน
begin;

drop function if exists public.activate_bom(uuid);
drop table if exists public.bom_item_formula_percentages;
drop table if exists public.bom_items;
drop table if exists public.boms;
drop function if exists public.sku_base_units_per_level(uuid, smallint);
drop function if exists public.require_draft_bom_for_item();
drop function if exists public.protect_non_draft_bom();

delete from supabase_migrations.schema_migrations where version = '202611110920';
commit;
