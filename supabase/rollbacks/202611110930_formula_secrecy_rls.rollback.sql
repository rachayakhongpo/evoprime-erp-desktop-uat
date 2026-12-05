-- ถอย migration 4/4: ลบ views, ฟังก์ชัน create_material และ policies ของข้อมูลหลัก/BOM
-- ผลหลังถอย: ตารางยังอยู่และยังเปิด RLS แต่ไม่มี policy → ไม่มีใครอ่าน/เขียนผ่านแอปได้ (ปลอดภัย ไม่รั่ว)
begin;

drop function if exists public.create_material(text, text, text, uuid, text);

drop view if exists public.v_bom_gross_profit;
drop view if exists public.v_bom_cost_by_category;
drop view if exists public.v_bom_costs;
drop view if exists public.v_bom_item_costs;
drop view if exists public.v_material_latest_prices;
drop view if exists public.v_bom_items;
drop view if exists public.v_materials;

do $$
declare
  policy_row record;
begin
  for policy_row in
    select policyname, tablename from pg_policies
    where schemaname = 'public' and tablename = any (array[
      'material_categories', 'materials', 'customers', 'skus', 'sku_packaging_levels',
      'production_rooms', 'storage_locations', 'boms', 'bom_items', 'suppliers',
      'material_secrets', 'material_groups', 'material_suppliers', 'bom_item_formula_percentages',
      'material_prices', 'sku_prices', 'customer_finance_terms'
    ])
  loop
    execute format('drop policy %I on public.%I', policy_row.policyname, policy_row.tablename);
  end loop;
end;
$$;

delete from supabase_migrations.schema_migrations where version = '202611110930';
commit;
