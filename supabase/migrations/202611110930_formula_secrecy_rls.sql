-- =====================================================================
-- Migration 4/4: RLS (สิทธิ์ตามตำแหน่ง) + ความลับสูตร Blueprint 11.2 + views ที่หน้าเว็บใช้
-- ทำอะไร:
--   1) policy ของทุกตารางข้อมูลหลักและ BOM (ใครอ่าน / ใครเพิ่ม / ใครแก้)
--   2) views สำหรับหน้าเว็บ: v_materials, v_bom_items, v_material_latest_prices,
--      v_bom_costs, v_bom_cost_by_category, v_bom_gross_profit
--   3) ฟังก์ชัน create_material (เพิ่มสาร + ชื่อจริง ในคำสั่งเดียว)
--
-- ความลับสูตร (Blueprint 11.2) บังคับที่ฐานข้อมูล:
-- | ตำแหน่ง              | ชื่อสารจริง | Code | สูตร % | ต้นทุน/ราคาซื้อ* | ราคาขาย/การเงิน |
-- | ผู้บริหาร            |     ✓      |  ✓   |   ✓    |       ✓         |       ✓        |
-- | R&D                 |     ✓      |  ✓   |   ✓    |       ✓         |       ✗        |
-- | จัดซื้อ               |     ✓      |  ✓   |   ✗    |       ✓         |       ✗        |
-- | คลัง / QC / ผจก.โรงงาน* |  ✓      |  ✓   |   ✗    |       ✗         |       ✗        |
-- | วางแผน               |     ✗      |  ✓   |   ✗    |       ✗         |       ✗        |
-- | ผลิต / แพ็ค / ผู้ช่วย |     ✗      |  ✓   |   ✗    |       ✗         |       ✗        |
-- * ไม่อยู่ในตาราง 11.2 → เจ้าของโปรเจกต์ยืนยันแล้ว 2569-11-24 (ดู docs/DECISIONS.md)
-- หมายเหตุ: ใบชั่ง/ใบเบิกแสดงปริมาณต่อ Batch ให้ทุกตำแหน่ง แม้คำนวณย้อนเป็น % ได้ — ยอมรับตาม 11.2 (ยืนยัน 2569-11-24)
--
-- วิธีบังคับ: ข้อมูลลับอยู่คนละตาราง (material_secrets, bom_item_formula_percentages, material_prices ...)
--   ตำแหน่งที่ไม่มีสิทธิ์ query แล้ว "ไม่ได้แถวกลับมาเลย" · views ใช้ security_invoker
--   จึงเคารพ RLS ของผู้เรียก → คอลัมน์ลับใน view กลายเป็น null
-- กติกาทั่วไป: ไม่มี policy ลบ (delete) ยกเว้นรายการใน BOM ร่าง · ผู้ไม่ได้ login (anon) ไม่มีสิทธิ์ใดเลย
-- Rollback: supabase/rollbacks/202611110930_formula_secrecy_rls.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Policies
-- ตัวช่วย: สร้าง policy select / insert / update ให้ตารางทีเดียว
--   reader_condition  = ใครอ่านได้ · writer_positions = ตำแหน่งที่เพิ่ม/แก้ได้ (null = ไม่มีใครแก้ผ่านแอป)
-- ---------------------------------------------------------------------
create function pg_temp.create_standard_policies(
  target_table text,
  reader_condition text,
  writer_positions text[],
  allow_update boolean default true
)
returns void
language plpgsql
as $$
declare
  writer_condition text;
begin
  execute format(
    'create policy %I on public.%I for select to authenticated using (%s)',
    target_table || '_select', target_table, reader_condition);

  if writer_positions is null then
    return;
  end if;
  writer_condition := format('public.has_position(variadic %L::text[])', writer_positions);

  execute format(
    'create policy %I on public.%I for insert to authenticated with check (%s)',
    target_table || '_insert', target_table, writer_condition);
  if allow_update then
    execute format(
      'create policy %I on public.%I for update to authenticated using (%s) with check (%s)',
      target_table || '_update', target_table, writer_condition, writer_condition);
  end if;
end;
$$;

-- ---- ข้อมูลที่ไม่ลับ: พนักงานที่ใช้งานได้ทุกตำแหน่งอ่านได้ ----
select pg_temp.create_standard_policies('material_categories', 'public.is_active_staff()',
  array['executive']);
-- สาร (Code, ประเภท, หน่วย): ทุกตำแหน่งเห็น · เพิ่ม/แก้: ผู้บริหาร R&D จัดซื้อ
select pg_temp.create_standard_policies('materials', 'public.is_active_staff()',
  array['executive', 'rd', 'purchasing']);
select pg_temp.create_standard_policies('customers', 'public.is_active_staff()',
  array['executive', 'planner']);
select pg_temp.create_standard_policies('skus', 'public.is_active_staff()',
  array['executive', 'planner']);
select pg_temp.create_standard_policies('sku_packaging_levels', 'public.is_active_staff()',
  array['executive', 'planner']);
select pg_temp.create_standard_policies('production_rooms', 'public.is_active_staff()',
  array['executive', 'factory_manager', 'planner']);
select pg_temp.create_standard_policies('storage_locations', 'public.is_active_staff()',
  array['executive', 'factory_manager', 'warehouse']);
-- BOM หัว + รายการ (Code + ปริมาณ): ทุกตำแหน่งเห็น เพราะใช้ทำใบชั่ง/ใบเบิก/แผนจอง · แก้: ผู้บริหาร R&D
select pg_temp.create_standard_policies('boms', 'public.is_active_staff()',
  array['executive', 'rd']);
select pg_temp.create_standard_policies('bom_items', 'public.is_active_staff()',
  array['executive', 'rd']);

-- Supplier: ฝ่ายที่ทำงานกับของเข้า (ผลิต/แพ็ค/ผู้ช่วยไม่ต้องใช้ — ชื่อ Supplier บางรายบอกใบ้ชนิดสารได้)
select pg_temp.create_standard_policies('suppliers',
  'public.has_position(''executive'', ''rd'', ''purchasing'', ''warehouse'', ''qc'', ''planner'', ''factory_manager'')',
  array['executive', 'purchasing']);

-- ---- ลับระดับ "ชื่อสารจริง" (11.2) ----
select pg_temp.create_standard_policies('material_secrets', 'public.can_see_material_names()',
  array['executive', 'rd', 'purchasing']);
select pg_temp.create_standard_policies('material_groups', 'public.can_see_material_names()',
  array['executive', 'rd', 'purchasing']);
select pg_temp.create_standard_policies('material_suppliers', 'public.can_see_material_names()',
  array['executive', 'purchasing']);

-- ---- ลับระดับ "สูตร %" (11.2) ----
select pg_temp.create_standard_policies('bom_item_formula_percentages',
  'public.can_see_formula_percentages()', array['executive', 'rd']);

-- ---- ลับระดับ "ต้นทุน" — ราคาเป็นประวัติ เพิ่มได้อย่างเดียว ไม่มีแก้ทับ ----
select pg_temp.create_standard_policies('material_prices', 'public.can_see_costs()',
  array['executive', 'purchasing'], allow_update => false);

-- ---- ลับระดับ "ราคาขาย/การเงิน" เฉพาะผู้บริหาร ----
select pg_temp.create_standard_policies('sku_prices', 'public.can_see_sales_and_finance()',
  array['executive'], allow_update => false);
select pg_temp.create_standard_policies('customer_finance_terms', 'public.can_see_sales_and_finance()',
  array['executive']);

-- ลบรายการได้เฉพาะใน BOM ร่าง (trigger require_draft_bom_for_item ตรวจสถานะร่างอีกชั้น)
create policy bom_items_delete on public.bom_items
  for delete to authenticated using (public.has_position('executive', 'rd'));
create policy bom_item_formula_percentages_delete on public.bom_item_formula_percentages
  for delete to authenticated using (public.has_position('executive', 'rd'));

-- ---------------------------------------------------------------------
-- 2) Views สำหรับหน้าเว็บ (security_invoker = เคารพ RLS ของผู้ที่เรียก)
-- ---------------------------------------------------------------------

-- รายการสาร: ทุกตำแหน่งได้ Code · material_name / กลุ่ม เป็น null สำหรับตำแหน่งที่ไม่มีสิทธิ์
create view public.v_materials
with (security_invoker = true)
as
select
  material.id,
  material.code,
  material.category_code,
  category.name_th as category_name,
  material.stock_unit,
  material.material_group_id,
  material_group.name as material_group_name,
  secret.name as material_name,
  secret.notes as secret_notes,
  material.is_active,
  material.created_at,
  material.created_by,
  material.updated_at,
  material.updated_by
from public.materials as material
join public.material_categories as category on category.code = material.category_code
left join public.material_groups as material_group on material_group.id = material.material_group_id
left join public.material_secrets as secret on secret.material_id = material.id;
comment on view public.v_materials is 'สาร + ชื่อจริง (null ถ้าไม่มีสิทธิ์ตาม 11.2)';

-- รายการใน BOM: Code + ปริมาณ ทุกตำแหน่ง · ชื่อสาร/% สูตร null ถ้าไม่มีสิทธิ์
create view public.v_bom_items
with (security_invoker = true)
as
select
  item.id,
  item.bom_id,
  item.material_id,
  material.code as material_code,
  material.category_code,
  material.stock_unit,
  secret.name as material_name,
  item.usage_basis,
  item.packaging_level,
  item.quantity,
  formula.percentage as formula_percentage,
  item.sort_order,
  item.notes,
  item.created_at,
  item.created_by,
  item.updated_at,
  item.updated_by
from public.bom_items as item
join public.materials as material on material.id = item.material_id
left join public.material_secrets as secret on secret.material_id = item.material_id
left join public.bom_item_formula_percentages as formula on formula.bom_item_id = item.id;
comment on view public.v_bom_items is 'รายการ BOM — ชื่อสารและ % สูตรเป็น null ถ้าไม่มีสิทธิ์ตาม 11.2';

-- ราคาล่าสุดต่อสารต่อประเภทราคา (วันที่มีผลล่าสุด ถ้าวันเดียวกันใช้แถวที่บันทึกทีหลัง)
-- ราคาที่วันที่มีผลยังไม่ถึงจะยังไม่ถูกใช้
create view public.v_material_latest_prices
with (security_invoker = true)
as
select distinct on (price.material_id, price.price_type)
  price.material_id,
  price.price_type,
  price.unit_price,
  price.supplier_id,
  price.effective_from,
  price.created_at
from public.material_prices as price
where price.effective_from <= current_date
  and public.can_see_costs()
order by price.material_id, price.price_type, price.effective_from desc, price.created_at desc;
comment on view public.v_material_latest_prices is 'ราคาล่าสุด (standard / last_purchase) ต่อสาร — เฉพาะผู้เห็นต้นทุน';

-- ต้นทุนต่อรายการ BOM (ใช้ภายใน view ด้านล่าง)
-- ปริมาณต่อ Batch: per_batch = quantity
--                 per_packaging_level = quantity × (ซองต่อ Batch ÷ ซองต่อหน่วยของชั้นนั้น)
-- ตัวอย่าง: กล่อง 1 ใบ/กล่อง · Batch 9,000 ซอง · กล่อง = 30 ซอง → 300 ใบ
create view public.v_bom_item_costs
with (security_invoker = true)
as
select
  item.id as bom_item_id,
  item.bom_id,
  item.material_id,
  material.category_code,
  case
    when item.usage_basis = 'per_batch' then item.quantity
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
  end as quantity_per_batch,
  standard_price.unit_price as standard_unit_price,
  last_purchase_price.unit_price as last_purchase_unit_price
from public.bom_items as item
join public.boms as bom on bom.id = item.bom_id
join public.materials as material on material.id = item.material_id
left join public.v_material_latest_prices as standard_price
  on standard_price.material_id = item.material_id and standard_price.price_type = 'standard'
left join public.v_material_latest_prices as last_purchase_price
  on last_purchase_price.material_id = item.material_id
  and last_purchase_price.price_type = 'last_purchase'
where public.can_see_costs();

-- ต้นทุน BOM ต่อ Batch / ต่อหน่วยเล็กสุด (ซอง) / ต่อหน่วยชั้นบนสุด (ลัง) — 2 ฐานราคา
-- missing_* = จำนวนรายการที่ไม่มีราคา (ถ้า > 0 ต้นทุนยังไม่ครบ ห้ามใช้ตั้งราคา)
-- ตัวอย่าง (tests/db): 10,610 บาท/Batch · 9,000 ซอง → 1.1789 บาท/ซอง · 900 ซอง/ลัง → 1,061 บาท/ลัง
create view public.v_bom_costs
with (security_invoker = true)
as
with totals as (
  select
    bom.id as bom_id,
    bom.sku_id,
    bom.version,
    bom.status,
    bom.output_base_units_per_batch,
    count(cost.bom_item_id) as item_count,
    sum(cost.quantity_per_batch * cost.standard_unit_price) as standard_cost_per_batch,
    count(cost.bom_item_id) filter (
      where cost.standard_unit_price is null or cost.quantity_per_batch is null
    ) as missing_standard_price_count,
    sum(cost.quantity_per_batch * cost.last_purchase_unit_price) as last_purchase_cost_per_batch,
    count(cost.bom_item_id) filter (
      where cost.last_purchase_unit_price is null or cost.quantity_per_batch is null
    ) as missing_last_purchase_price_count,
    public.sku_base_units_per_level(
      bom.sku_id,
      (select max(level) from public.sku_packaging_levels where sku_id = bom.sku_id)
    ) as base_units_per_top_level
  from public.boms as bom
  left join public.v_bom_item_costs as cost on cost.bom_id = bom.id
  where public.can_see_costs()
  group by bom.id
)
select
  totals.*,
  standard_cost_per_batch / output_base_units_per_batch as standard_cost_per_base_unit,
  standard_cost_per_batch / output_base_units_per_batch * base_units_per_top_level
    as standard_cost_per_top_level_unit,
  last_purchase_cost_per_batch / output_base_units_per_batch as last_purchase_cost_per_base_unit,
  last_purchase_cost_per_batch / output_base_units_per_batch * base_units_per_top_level
    as last_purchase_cost_per_top_level_unit
from totals;
comment on view public.v_bom_costs is 'ต้นทุน BOM (ไม่รวมค่าแรง/โสหุ้ย) — เฉพาะผู้บริหาร R&D จัดซื้อ';

-- ต้นทุนแยกประเภท (วัตถุดิบ บรรจุภัณฑ์ กันชื้น ฉลาก อื่นๆ) ต่อ Batch
create view public.v_bom_cost_by_category
with (security_invoker = true)
as
select
  cost.bom_id,
  cost.category_code,
  sum(cost.quantity_per_batch * cost.standard_unit_price) as standard_cost_per_batch,
  sum(cost.quantity_per_batch * cost.last_purchase_unit_price) as last_purchase_cost_per_batch,
  count(*) as item_count
from public.v_bom_item_costs as cost
group by cost.bom_id, cost.category_code;
comment on view public.v_bom_cost_by_category is 'ต้นทุน BOM แยกประเภทรายการ';

-- กำไรขั้นต้นต่อหน่วยเล็กสุด (เฉพาะผู้บริหาร Blueprint 11.3)
-- ราคาขายต่อซอง = ราคาล่าสุด ÷ จำนวนซองในหน่วยที่ตั้งราคา
-- ตัวอย่าง: ขายลังละ 2,250 · 1 ลัง = 900 ซอง → 2.50 บาท/ซอง · ต้นทุน 1.1789 → กำไร 1.3211 (52.84%)
create view public.v_bom_gross_profit
with (security_invoker = true)
as
with latest_sku_price as (
  select distinct on (price.sku_id)
    price.sku_id,
    price.packaging_level,
    price.unit_price,
    price.effective_from
  from public.sku_prices as price
  where price.effective_from <= current_date
  order by price.sku_id, price.effective_from desc, price.created_at desc
),
priced as (
  select
    cost.bom_id,
    cost.sku_id,
    cost.version,
    cost.status,
    sku_price.unit_price / nullif(public.sku_base_units_per_level(cost.sku_id, sku_price.packaging_level), 0)
      as sale_price_per_base_unit,
    cost.standard_cost_per_base_unit,
    cost.missing_standard_price_count
  from public.v_bom_costs as cost
  join latest_sku_price as sku_price on sku_price.sku_id = cost.sku_id
  where public.can_see_sales_and_finance()
)
select
  priced.*,
  sale_price_per_base_unit - standard_cost_per_base_unit as gross_profit_per_base_unit,
  (sale_price_per_base_unit - standard_cost_per_base_unit)
    / nullif(sale_price_per_base_unit, 0) * 100 as gross_margin_percent
from priced;
comment on view public.v_bom_gross_profit is 'กำไรขั้นต้นต่อซองเทียบต้นทุนมาตรฐาน — เฉพาะผู้บริหาร';

-- สิทธิ์ใช้ views: login แล้วเท่านั้น (RLS ข้างในตัดสินว่าเห็นแถว/คอลัมน์ไหน)
revoke all on
  public.v_materials, public.v_bom_items, public.v_material_latest_prices, public.v_bom_item_costs,
  public.v_bom_costs, public.v_bom_cost_by_category, public.v_bom_gross_profit
from anon, public;
grant select on
  public.v_materials, public.v_bom_items, public.v_material_latest_prices, public.v_bom_item_costs,
  public.v_bom_costs, public.v_bom_cost_by_category, public.v_bom_gross_profit
to authenticated;

-- ---------------------------------------------------------------------
-- 3) เพิ่มสารใหม่พร้อมชื่อจริงในคำสั่งเดียว (ถ้าขั้นใดล้ม จะไม่มีอะไรถูกบันทึก)
-- ใช้สิทธิ์ผู้เรียก → RLS ตรวจว่าเป็นผู้บริหาร/R&D/จัดซื้อ · คืนแถวสารที่มี Code ใหม่ เช่น M-0001
-- เรียกจากเว็บ: supabase.rpc('create_material', { material_name, category, unit })
-- ---------------------------------------------------------------------
create function public.create_material(
  material_name text,
  category text,
  unit text,
  group_id uuid default null,
  secret_notes text default null
)
returns public.materials
language plpgsql
set search_path = ''
as $$
declare
  new_material public.materials;
begin
  if material_name is null or btrim(material_name) = '' then
    raise exception 'กรุณาใส่ชื่อสาร' using errcode = 'check_violation';
  end if;

  -- ไม่ส่ง code: trigger assign_material_code ออกเลขให้
  insert into public.materials (category_code, stock_unit, material_group_id)
  values (category, unit, group_id)
  returning * into new_material;

  insert into public.material_secrets (material_id, name, notes)
  values (new_material.id, btrim(material_name), secret_notes);

  return new_material;
end;
$$;

revoke all on function public.create_material(text, text, text, uuid, text) from anon, public;
grant execute on function public.create_material(text, text, text, uuid, text) to authenticated;
revoke all on function public.activate_bom(uuid) from anon, public;
grant execute on function public.activate_bom(uuid) to authenticated;
