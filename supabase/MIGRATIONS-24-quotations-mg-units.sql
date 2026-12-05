-- =====================================================================
-- MIGRATIONS-24 — ชุดที่ 24: ใบเสนอราคา (QT) → PO ลูกค้า · หน่วย mg + ความหนาแน่น · จอง FG ยกมาให้ PO ลูกค้าที่เปิดอยู่
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ผู้บริหาร/การเงิน: บัญชีโรงงาน → ใบเสนอราคา (QT)
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612181000_quotations_mg_units.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000')) <> 36 then
    raise exception 'ต้องรัน MIGRATIONS-23-initial-data-import.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612181000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612181000_quotations_mg_units.sql
-- #####################################################################

-- =====================================================================
-- Migration 37 (ชุด 24): คำตอบ PR #29 + ใบเสนอราคา (QT) → PO ลูกค้า
--   ก) คำตอบ PR #29
--     3) FG ยกมา "ลูกค้าที่จองไว้": ลูกค้ามี PO ที่เปิดอยู่และสั่ง SKU นี้ → จองจริง (lots.reserved_customer_po_id)
--        ใบส่งของของ PO อื่นใช้ Lot ที่จองไว้ไม่ได้ · PO ปิด/ยกเลิก = ปลดจองเอง · ไม่มี PO เปิด = หมายเหตุเหมือนเดิม
--     4) หน่วย mg: สต็อก/สูตร/ชั่ง (แปลง kg ↔ g ↔ mg อัตโนมัติ) · ช่อง "ความหนาแน่น kg/L" ของสาร (เตรียมไว้สำหรับ L/mL · เริ่มต้น 1)
--   ข) ใบเสนอราคา QT-2026-0001 (ผู้บริหาร/การเงิน — มีราคาขาย)
--     ร่าง → ส่งแล้ว → ลูกค้ายืนยัน (แปลงเป็น PO ลูกค้าอัตโนมัติ: SKU จำนวน กำหนดส่ง ราคา/ซอง) · หมดอายุ (เลยวันยืนราคา) · ยกเลิก
--     ราคาต่อซองต่ำกว่าราคาตกลง (sku_prices ล่าสุด) หรือยังไม่มีราคาตกลง → ผู้บริหารอนุมัติราคาก่อนส่ง (ชื่อ เวลา อุปกรณ์)
-- ถอยกลับ: supabase/rollbacks/202612181000_quotations_mg_units.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ก-4) หน่วย mg + ความหนาแน่น
-- ---------------------------------------------------------------------
alter table public.materials drop constraint materials_stock_unit_check;
alter table public.materials add constraint materials_stock_unit_check
  check (stock_unit in ('kg', 'g', 'mg', 'l', 'ml', 'pcs'));
alter table public.materials add column density_kg_per_l numeric(10, 4) not null default 1 check (density_kg_per_l > 0);
comment on column public.materials.density_kg_per_l is 'ความหนาแน่น kg/L (เตรียมไว้แปลงสารเหลว L/mL เป็นน้ำหนัก — ค่าเริ่มต้น 1 · ยังไม่มีหน้าจอ)';

-- ตัวคูณจาก kg เป็นหน่วยน้ำหนัก · ตัวอย่าง: kg → 1 · g → 1,000 · mg → 1,000,000 · หน่วยอื่น → null
create function public.weight_factor_from_kg(unit text)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case unit when 'kg' then 1::numeric when 'g' then 1000::numeric when 'mg' then 1000000::numeric end
$$;
grant execute on function public.weight_factor_from_kg(text) to authenticated;

-- นำเข้า Excel: รับ mg (หน่วยนับ + สัดส่วน % ในสูตร)
create or replace function public.import_stock_unit(raw text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  value text := lower(btrim(coalesce(raw, '')));
begin
  if value = '' then
    return null;
  end if;
  return case
    when value in ('kg', 'กก.', 'กิโลกรัม') then 'kg'
    when value in ('g', 'กรัม') then 'g'
    when value in ('mg', 'มก.', 'มิลลิกรัม') then 'mg'
    when value in ('l', 'ลิตร') then 'l'
    when value in ('ml', 'มล.', 'มิลลิลิตร') then 'ml'
    when value in ('pcs', 'pc', 'ซอง', 'กล่อง', 'ลัง', 'ชิ้น', 'ม้วน', 'แผ่น', 'ใบ', 'ขวด', 'ถุง') then 'pcs'
    else 'invalid' end;
end;
$$;

create or replace function public.import_boms(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  recipe text;
  recipe_rows jsonb;
  first_row jsonb;
  row_data jsonb;
  item jsonb;
  results jsonb := '[]'::jsonb;
  row_errors jsonb;
  batch_kg numeric;
  sachet_grams numeric;
  loss_value numeric;
  percent_total numeric;
  wanted_items jsonb;
  material public.materials;
  type_value text;
  percent_value numeric;
  per_sachet numeric;
  quantity_value numeric;
  target_sku public.skus;
  sku_count integer;
  draft public.boms;
  latest public.boms;
  latest_items jsonb;
  wanted_compare jsonb;
  saved_item_id uuid;
  bom_action text;
  sku_labels text;
  customer_value text;
begin
  for recipe, recipe_rows in
    select btrim(value ->> 'recipe'), jsonb_agg(value order by coalesce((value ->> 'sort_order')::numeric, 0), (value ->> '_row')::int)
    from jsonb_array_elements(coalesce(rows, '[]'::jsonb))
    group by btrim(value ->> 'recipe')
  loop
    row_errors := '[]'::jsonb;
    first_row := recipe_rows -> 0;
    begin
      if recipe is null or recipe = '' then
        raise exception 'กรอกช่อง "ชื่อสูตร (BOM)"' using errcode = 'check_violation';
      end if;
      customer_value := public.import_text(first_row, 'customer');
      if customer_value is not null and public.import_find_customer(customer_value) is null then
        raise exception 'ไม่พบลูกค้า "%" (ชื่อต้องตรงกับชีตลูกค้า)', customer_value using errcode = 'check_violation';
      end if;
      batch_kg := public.import_number(first_row, 'batch_kg', 'ผลิตต่อ 1 Batch (kg)');
      sachet_grams := public.import_number(first_row, 'sachet_grams', 'ขนาดซอง (กรัม)');
      loss_value := coalesce(public.import_number(first_row, 'loss_percent', 'Loss (%)'), 0);
      if coalesce(batch_kg, 0) <= 0 then
        raise exception 'กรอก "ผลิตต่อ 1 Batch (kg)" มากกว่า 0 (แถวแรกของสูตร)' using errcode = 'check_violation';
      end if;
      if loss_value < 0 or loss_value > 50 then
        raise exception '"Loss (%%)" ต้องอยู่ระหว่าง 0-50' using errcode = 'check_violation';
      end if;
      select count(*), string_agg(code, ', ' order by code) into sku_count, sku_labels
      from public.skus where lower(btrim(bom_recipe_name)) = lower(recipe) and is_active;
      if sku_count = 0 then
        raise exception 'ไม่มี SKU ที่ใช้สูตร "%" (กรอกชื่อสูตรในชีตสินค้า คอลัมน์ "สูตร BOM ที่ใช้")', recipe using errcode = 'check_violation';
      end if;

      -- รายการ: ตรวจทุกแถว เก็บแถวผิดทั้งหมด
      wanted_items := '[]'::jsonb;
      percent_total := 0;
      for row_data in select value from jsonb_array_elements(recipe_rows) loop
        begin
          material := null;
          select * into material from public.materials
          where id = public.import_find_material(public.import_required(row_data, 'material', 'รายการ'));
          if material.id is null then
            raise exception 'ไม่พบ "%" (ชื่อต้องตรงกับชีตวัตถุดิบ)', public.import_text(row_data, 'material') using errcode = 'check_violation';
          end if;
          type_value := coalesce(public.import_text(row_data, 'item_type'),
            case when material.category_code = 'raw_material' then 'วัตถุดิบ' else 'บรรจุภัณฑ์' end);
          if type_value not in ('วัตถุดิบ', 'บรรจุภัณฑ์', 'กันชื้น', 'ฉลาก/สติ๊กเกอร์', 'อื่นๆ') then
            raise exception '"ประเภทรายการ" เลือกจากรายการ' using errcode = 'check_violation';
          end if;
          percent_value := public.import_number(row_data, 'percent', 'สัดส่วน (%)');
          per_sachet := public.import_number(row_data, 'per_sachet', 'ปริมาณต่อ 1 ซอง (ชิ้น)');
          if type_value = 'วัตถุดิบ' then
            if coalesce(percent_value, 0) <= 0 or percent_value > 100 then
              raise exception 'วัตถุดิบต้องกรอก "สัดส่วน (%%)" มากกว่า 0 ไม่เกิน 100' using errcode = 'check_violation';
            end if;
            if material.stock_unit not in ('kg', 'g', 'mg') then
              raise exception '% หน่วย % — วัตถุดิบที่คิดเป็น %% ต้องมีหน่วย kg g หรือ mg', material.code, material.stock_unit
                using errcode = 'check_violation';
            end if;
            percent_total := percent_total + percent_value;
            -- Batch kg × % → หน่วยของสาร · ตัวอย่าง: 200 kg × 60% = 120 kg (สารหน่วย g = 120,000 g)
            quantity_value := round(batch_kg * percent_value / 100 * public.weight_factor_from_kg(material.stock_unit), 6);
            wanted_items := wanted_items || jsonb_build_object('material_id', material.id, 'usage_basis', 'per_batch',
              'packaging_level', null, 'quantity', quantity_value, 'percentage', percent_value,
              'notes', public.import_text(row_data, 'notes'));
          else
            if coalesce(per_sachet, 0) <= 0 then
              raise exception '% ต้องกรอก "ปริมาณต่อ 1 ซอง (ชิ้น)" มากกว่า 0', type_value using errcode = 'check_violation';
            end if;
            wanted_items := wanted_items || jsonb_build_object('material_id', material.id, 'usage_basis', 'per_packaging_level',
              'packaging_level', 1, 'quantity', per_sachet, 'percentage', null, 'notes', public.import_text(row_data, 'notes'));
          end if;
        exception when others then
          row_errors := row_errors || public.import_result('boms', row_data, 'error', recipe, sqlerrm);
        end;
      end loop;
      if jsonb_array_length(row_errors) = 0 and abs(percent_total - 100) > 0.01 then
        raise exception 'สัดส่วนวัตถุดิบรวม % %% — ต้องรวม = 100', trim_scale(percent_total) using errcode = 'check_violation';
      end if;
      if jsonb_array_length(row_errors) > 0 then
        results := results || row_errors;
        continue;
      end if;
      select coalesce(jsonb_agg(jsonb_build_object(
               'material_id', wanted ->> 'material_id', 'usage_basis', wanted ->> 'usage_basis',
               'packaging_level', (wanted ->> 'packaging_level')::int, 'quantity', (wanted ->> 'quantity')::numeric)
               order by wanted ->> 'material_id', wanted ->> 'usage_basis', (wanted ->> 'quantity')::numeric), '[]'::jsonb)
        into wanted_compare from jsonb_array_elements(wanted_items) as wanted;

      -- ทุก SKU ที่ใช้สูตรนี้
      bom_action := null;
      for target_sku in
        select * from public.skus where lower(btrim(bom_recipe_name)) = lower(recipe) and is_active order by code
      loop
        sachet_grams := coalesce(sachet_grams, nullif(substring(target_sku.description from 'ซอง ([0-9.]+) g'), '')::numeric);
        if coalesce(sachet_grams, 0) <= 0 then
          raise exception 'กรอก "ขนาดซอง (กรัม)" (ชีต BOM หรือชีตสินค้า) เพื่อคิดผลผลิตต่อ Batch' using errcode = 'check_violation';
        end if;
        draft := null;
        latest := null;
        select * into draft from public.boms where sku_id = target_sku.id and status = 'draft' order by version desc limit 1;
        if draft.id is null then
          select * into latest from public.boms where sku_id = target_sku.id order by version desc limit 1;
          if latest.id is not null then
            select coalesce(jsonb_agg(jsonb_build_object(
                     'material_id', existing_item.material_id::text, 'usage_basis', existing_item.usage_basis,
                     'packaging_level', existing_item.packaging_level::int, 'quantity', existing_item.quantity::numeric)
                     order by existing_item.material_id::text, existing_item.usage_basis, existing_item.quantity), '[]'::jsonb)
              into latest_items from public.bom_items as existing_item where existing_item.bom_id = latest.id;
            if latest.batch_size = batch_kg and latest.batch_unit = 'kg'
               and latest.output_base_units_per_batch = floor(batch_kg * 1000 / sachet_grams)
               and latest_items = wanted_compare then
              bom_action := coalesce(bom_action, 'skip');
              continue;
            end if;
          end if;
          insert into public.boms (sku_id, version, batch_size, batch_unit, output_base_units_per_batch,
                                   loss_allowance_percent, unit_weight_grams, notes)
          values (target_sku.id, coalesce(latest.version, 0) + 1, batch_kg, 'kg', floor(batch_kg * 1000 / sachet_grams)::integer,
                  loss_value, sachet_grams, 'สูตร "' || recipe || '" จากไฟล์ตั้งต้น (ร่าง — R&D เปิดใช้ที่หน้า BOM)')
          returning * into draft;
          bom_action := 'create';
        else
          delete from public.bom_item_formula_percentages
          where bom_item_id in (select id from public.bom_items where bom_id = draft.id);
          delete from public.bom_items where bom_id = draft.id;
          update public.boms
          set batch_size = batch_kg, batch_unit = 'kg', output_base_units_per_batch = floor(batch_kg * 1000 / sachet_grams)::integer,
              loss_allowance_percent = loss_value, unit_weight_grams = sachet_grams
          where id = draft.id;
          bom_action := case when bom_action = 'create' then 'create' else 'update' end;
        end if;
        for item in select value from jsonb_array_elements(wanted_items) with ordinality as entry(value, position) loop
          insert into public.bom_items (bom_id, material_id, usage_basis, packaging_level, quantity, sort_order, notes)
          values (draft.id, (item ->> 'material_id')::uuid, item ->> 'usage_basis', (item ->> 'packaging_level')::smallint,
                  (item ->> 'quantity')::numeric,
                  (select count(*) * 10 from public.bom_items where bom_id = draft.id) + 10, item ->> 'notes')
          returning id into saved_item_id;
          if item ->> 'percentage' is not null then
            insert into public.bom_item_formula_percentages (bom_item_id, percentage)
            values (saved_item_id, (item ->> 'percentage')::numeric);
          end if;
        end loop;
      end loop;
      for row_data in select value from jsonb_array_elements(recipe_rows) loop
        results := results || public.import_result('boms', row_data, bom_action,
          recipe || ' → ' || sku_labels || case when bom_action = 'skip' then '' else ' (ร่าง)' end,
          case when bom_action = 'skip' then 'สูตรเหมือนเวอร์ชันที่มีอยู่' end);
      end loop;
    exception when others then
      for row_data in select value from jsonb_array_elements(recipe_rows) loop
        results := results || public.import_result('boms', row_data, 'error', recipe, sqlerrm);
      end loop;
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ก-3) จอง FG ยกมาให้ PO ลูกค้าที่เปิดอยู่
-- ---------------------------------------------------------------------
alter table public.lots add column reserved_customer_po_id uuid references public.customer_purchase_orders (id);
comment on column public.lots.reserved_customer_po_id is 'Lot FG จองให้ PO ลูกค้านี้ (มีผลเมื่อ PO ยังเปิด) — ใบส่งของของ PO อื่นใช้ไม่ได้';
create index lots_reserved_customer_po_idx on public.lots (reserved_customer_po_id) where reserved_customer_po_id is not null;

-- ใบส่งของใช้ Lot ที่จองให้ PO อื่น (ที่ยังเปิด) ไม่ได้ · ตัวอย่าง: Lot จองให้ CPO-2026-0003 → ใบส่งของของ CPO-2026-0005 = ปฏิเสธ
create function public.guard_reserved_fg_lot()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  reserved_po public.customer_purchase_orders;
  note_po_id uuid;
begin
  select customer_po.* into reserved_po
  from public.lots as lot
  join public.customer_purchase_orders as customer_po on customer_po.id = lot.reserved_customer_po_id
  where lot.id = new.lot_id and customer_po.status = 'open';
  if reserved_po.id is null then
    return new;
  end if;
  select customer_po_id into note_po_id from public.delivery_notes where id = new.delivery_note_id;
  if note_po_id is distinct from reserved_po.id then
    raise exception 'Lot นี้จองให้ PO ลูกค้า % แล้ว — เลือก Lot อื่น', reserved_po.document_number using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
create trigger delivery_note_items_guard_reserved_lot
  before insert or update of lot_id on public.delivery_note_items
  for each row execute function public.guard_reserved_fg_lot();

create or replace view public.v_fg_available_lots
with (security_invoker = true)
as
with fg_balances as (
  select balance.lot_id, sum(balance.quantity) as fg_quantity
  from public.v_lot_location_balances as balance
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg'
  group by balance.lot_id
  having sum(balance.quantity) > 0
),
reserved as (
  select item.lot_id, sum(item.base_units) as reserved_quantity
  from public.delivery_note_items as item
  join public.delivery_notes as note on note.id = item.delivery_note_id and note.status = 'pending_release'
  group by item.lot_id
)
select
  lot.id as lot_id,
  lot.lot_number,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  sku.customer_id as sku_customer_id,
  lot.production_order_id,
  production_order.document_number as production_order_number,
  lot.batch_reference,
  lot.received_at,
  fg_balances.fg_quantity,
  coalesce(reserved.reserved_quantity, 0) as reserved_quantity,
  fg_balances.fg_quantity - coalesce(reserved.reserved_quantity, 0) as available_quantity,
  row_number() over (partition by lot.sku_id order by lot.received_at, lot.lot_number) as fifo_rank,
  -- จองให้ PO ลูกค้า (เฉพาะ PO ที่ยังเปิด — ปิด/ยกเลิกแล้ว = ไม่จอง)
  case when reserved_po.status = 'open' then reserved_po.id end as reserved_customer_po_id,
  case when reserved_po.status = 'open' then reserved_po.document_number end as reserved_customer_po_number
from fg_balances
join public.lots as lot on lot.id = fg_balances.lot_id and lot.lot_kind = 'fg' and lot.status = 'released'
join public.skus as sku on sku.id = lot.sku_id
left join public.production_orders as production_order on production_order.id = lot.production_order_id
left join reserved on reserved.lot_id = lot.id
left join public.customer_purchase_orders as reserved_po on reserved_po.id = lot.reserved_customer_po_id;

-- FG ยกมา: จองจริงเมื่อมี PO ลูกค้าเปิดอยู่
create or replace function public.import_fg_opening(rows jsonb, device text)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  sku_value text;
  target_sku public.skus;
  cases numeric;
  boxes numeric;
  sachets numeric;
  per_case numeric;
  per_box numeric;
  total_units numeric;
  status_value text;
  produced_value date;
  customer_value text;
  customer_ref uuid;
  reserved_po public.customer_purchase_orders;
  row_key text;
  saved_lot public.lots;
  lot_prefix text;
  fg_location uuid := public.default_location('fg');
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    sku_value := null;
    target_sku := null;
    begin
      sku_value := upper(public.import_required(row_data, 'sku', 'สินค้า (รหัส SKU)'));
      select * into target_sku from public.skus where upper(code) = sku_value;
      if target_sku.id is null then
        raise exception 'ไม่พบ SKU % (ต้องมีในชีตสินค้า)', sku_value using errcode = 'check_violation';
      end if;
      cases := coalesce(public.import_number(row_data, 'cases', 'จำนวน (ลัง)'), 0);
      boxes := coalesce(public.import_number(row_data, 'boxes', 'จำนวน (กระสอบ/กล่อง)'), 0);
      sachets := coalesce(public.import_number(row_data, 'sachets', 'จำนวน (ซอง)'), 0);
      if cases < 0 or boxes < 0 or sachets < 0 or cases <> trunc(cases) or boxes <> trunc(boxes) or sachets <> trunc(sachets) then
        raise exception 'จำนวนต้องเป็นจำนวนเต็มไม่ติดลบ' using errcode = 'check_violation';
      end if;
      per_box := public.sku_base_units_per_level(target_sku.id, 2::smallint);
      per_case := public.sku_base_units_per_level(target_sku.id, 3::smallint);
      if boxes > 0 and per_box is null then
        raise exception 'SKU % ไม่มีหน่วยชั้น 2 (กล่อง) — กรอก "ซอง/กล่อง" ในชีตสินค้า', sku_value using errcode = 'check_violation';
      end if;
      if cases > 0 and per_case is null then
        raise exception 'SKU % ไม่มีหน่วยชั้น 3 (ลัง) — กรอก "กล่อง/ลัง" ในชีตสินค้า', sku_value using errcode = 'check_violation';
      end if;
      total_units := cases * coalesce(per_case, 0) + boxes * coalesce(per_box, 0) + sachets;
      if total_units <= 0 then
        raise exception 'กรอกจำนวน (ลัง/กล่อง/ซอง) อย่างน้อย 1 ช่อง' using errcode = 'check_violation';
      end if;
      status_value := case public.import_required(row_data, 'status', 'สถานะ')
        when 'พร้อมส่ง' then 'released' when 'รอ QC' then 'hold' else 'invalid' end;
      if status_value = 'invalid' then
        raise exception 'ช่อง "สถานะ" ใส่ พร้อมส่ง หรือ รอ QC' using errcode = 'check_violation';
      end if;
      produced_value := public.import_date(row_data, 'produced_on', 'วันผลิต');
      customer_value := public.import_text(row_data, 'reserved_customer');
      customer_ref := case when customer_value is not null then public.import_find_customer(customer_value) end;
      if customer_value is not null and customer_ref is null then
        raise exception 'ไม่พบลูกค้า "%" (ชื่อต้องตรงกับชีตลูกค้า)', customer_value using errcode = 'check_violation';
      end if;
      -- จองจริงเมื่อลูกค้ามี PO ที่เปิดอยู่และสั่ง SKU นี้ (PO เก่าสุดก่อน) · ไม่มี = บันทึกในหมายเหตุ (คำตอบ PR #29 ข้อ 3)
      reserved_po := null;
      if customer_ref is not null then
        select customer_po.* into reserved_po
        from public.customer_purchase_orders as customer_po
        where customer_po.customer_id = customer_ref and customer_po.status = 'open'
          and exists (select 1 from public.customer_po_items as item
                      where item.customer_po_id = customer_po.id and item.sku_id = target_sku.id)
        order by customer_po.received_on, customer_po.document_number
        limit 1;
      end if;
      if fg_location is null then
        raise exception 'ยังไม่มีห้องคลัง FG' using errcode = 'check_violation';
      end if;
      row_key := concat_ws('|', 'FG', target_sku.code, coalesce(public.import_text(row_data, 'batch_reference'), '-'),
                           coalesce(produced_value::text, '-'), total_units::text);
      if exists (select 1 from public.initial_stock_import_keys as stored where stored.import_key = row_key) then
        results := results || public.import_result('fg_opening', row_data, 'skip', target_sku.code, 'นำเข้าแล้ว');
        continue;
      end if;
      lot_prefix := 'FG-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM') || '-000';
      insert into public.lots (lot_number, lot_kind, sku_id, batch_reference, status, status_changed_at, status_changed_by, notes,
                               reserved_customer_po_id, created_by)
      values (lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 2), 'fg', target_sku.id,
              public.import_text(row_data, 'batch_reference'), status_value,
              case when status_value = 'released' then now() end, case when status_value = 'released' then auth.uid() end,
              concat_ws(' · ', 'FG ยกยอดตั้งต้น', 'ผลิต ' || to_char(produced_value, 'DD/MM/YYYY'),
                        'จองให้ ' || customer_value || coalesce(' (' || reserved_po.document_number || ')', ' (ยังไม่มี PO เปิด — หมายเหตุ)'),
                        public.import_text(row_data, 'notes')),
              reserved_po.id, auth.uid())
      returning * into saved_lot;
      perform public.record_stock_movement(saved_lot.id, 'fg_receive', null, fg_location, total_units,
        'ยกยอดตั้งต้น', 'FG ยกมาจากไฟล์ตั้งต้น', device);
      insert into public.initial_stock_import_keys (import_key, lot_id) values (row_key, saved_lot.id);
      results := results || public.import_result('fg_opening', row_data, 'create',
        saved_lot.lot_number || ' ' || target_sku.code || ' ' || total_units::text || ' ซอง'
        || case when status_value = 'hold' then ' (รอ QC)' else '' end
        || coalesce(' จองให้ ' || reserved_po.document_number, ''));
    exception when others then
      results := results || public.import_result('fg_opening', row_data, 'error', sku_value, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ข) ใบเสนอราคา (QT)
-- ---------------------------------------------------------------------
insert into public.document_types (code, name_th, prefix) values ('quotation', 'ใบเสนอราคา', 'QT')
on conflict (code) do nothing;

-- ราคาตกลงต่อซอง (ราคาขายล่าสุดที่มีผลแล้ว ÷ จำนวนซองในหน่วยที่ตั้งราคา)
--   ตัวอย่าง: ตั้งลังละ 4,050 บาท (1 ลัง = 900 ซอง) → 4.50 บาท/ซอง · ไม่มีราคา = null
create function public.sku_agreed_price_per_base_unit(target_sku_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select round(price.unit_price / nullif(public.sku_base_units_per_level(price.sku_id, price.packaging_level), 0), 4)
  from public.sku_prices as price
  where price.sku_id = target_sku_id
    and price.effective_from <= (now() at time zone 'Asia/Bangkok')::date
  order by price.effective_from desc, price.created_at desc
  limit 1
$$;
revoke all on function public.sku_agreed_price_per_base_unit(uuid) from public, anon, authenticated;

create table public.quotations (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,               -- QT-2026-0001 (ระบบออกให้)
  customer_id uuid not null references public.customers (id),
  quoted_on date not null default (now() at time zone 'Asia/Bangkok')::date,
  valid_until date not null,                          -- ยืนราคาถึง (เลยวันนี้ = หมดอายุ)
  requested_delivery_date date,                       -- กำหนดส่งที่เสนอ (ไปเป็นกำหนดส่งของ PO ลูกค้า)
  vat_percent numeric(5, 2) not null default 7 check (vat_percent between 0 and 30),
  payment_terms text,                                 -- เงื่อนไขชำระ (พิมพ์บนใบเสนอราคา) เช่น "เครดิต 30 วัน · มัดจำ 30%"
  notes text,
  status text not null default 'draft' check (status in ('draft', 'sent', 'confirmed', 'cancelled')),
  -- อนุมัติราคา: not_required = ไม่มีรายการต่ำกว่าราคาตกลง · pending = รอผู้บริหาร · approved / rejected
  price_approval_status text not null default 'not_required'
    check (price_approval_status in ('not_required', 'pending', 'approved', 'rejected')),
  price_decided_at timestamptz,
  price_decided_by uuid,
  price_decision_device text,
  price_decision_note text,
  sent_at timestamptz,
  sent_by uuid,
  confirmed_at timestamptz,
  confirmed_by uuid,
  confirm_device text,
  customer_reference text,                            -- เลข PO ของลูกค้าตอนยืนยัน
  customer_po_id uuid unique references public.customer_purchase_orders (id),
  cancel_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (valid_until >= quoted_on),
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null),
  check (status <> 'confirmed' or customer_po_id is not null)
);
comment on table public.quotations is 'ใบเสนอราคา (QT) → ลูกค้ายืนยัน = PO ลูกค้าอัตโนมัติ — เห็นเฉพาะผู้บริหาร/การเงิน (มีราคาขาย)';
create trigger quotations_assign_number
  before insert or update on public.quotations
  for each row execute function public.assign_document_number('quotation');

-- รายการ: SKU × จำนวนตามหน่วยที่เสนอ · ราคาต่อซอง (ก่อน VAT) · ราคาตกลง ณ ตอนบันทึก (เทียบว่าต่ำกว่าไหม)
--   ตัวอย่าง: 50 ลัง (1 ลัง = 900 ซอง) × 4.20 บาท/ซอง = 45,000 ซอง · 189,000 บาท · ราคาตกลง 4.50 → ต่ำกว่า ต้องอนุมัติ
create table public.quotation_items (
  id uuid primary key default gen_random_uuid(),
  quotation_id uuid not null references public.quotations (id),
  sku_id uuid not null references public.skus (id),
  quantity integer not null check (quantity > 0),
  packaging_level smallint not null check (packaging_level between 1 and 3),
  base_units integer not null check (base_units > 0),   -- ระบบคำนวณจากหน่วยบรรจุ
  unit_price numeric(14, 4) not null check (unit_price >= 0),
  agreed_unit_price numeric(14, 4),                     -- ราคาตกลงต่อซอง ณ ตอนบันทึก (null = ยังไม่มี)
  requested_delivery_date date,
  sort_order smallint not null default 100,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.quotation_items is 'รายการใบเสนอราคา: SKU จำนวน ราคา/ซอง + ราคาตกลง ณ ตอนบันทึก';
create index quotation_items_quotation_idx on public.quotation_items (quotation_id);

do $$
declare
  table_name text;
begin
  foreach table_name in array array['quotations', 'quotation_items'] loop
    execute format('create trigger %I before insert or update on public.%I for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
    execute format('revoke insert, update, delete on public.%I from authenticated', table_name);
  end loop;
end;
$$;
-- อ่านได้: ผู้บริหาร/การเงิน · เขียนผ่านฟังก์ชันเท่านั้น
create policy quotations_select on public.quotations for select to authenticated using (public.can_see_billing());
create policy quotation_items_select on public.quotation_items for select to authenticated using (public.can_see_billing());

-- สถานะที่เห็น: ส่งแล้วแต่เลยวันยืนราคา = หมดอายุ · ตัวอย่าง: ยืนราคาถึง 31 ธ.ค. วันนี้ 2 ม.ค. → expired
create function public.quotation_effective_status(status text, valid_until date)
returns text
language sql
stable
set search_path = ''
as $$
  select case when status = 'sent' and valid_until < (now() at time zone 'Asia/Bangkok')::date then 'expired' else status end
$$;
grant execute on function public.quotation_effective_status(text, date) to authenticated;

create view public.v_quotations
with (security_invoker = true)
as
select
  quotation.*,
  public.quotation_effective_status(quotation.status, quotation.valid_until) as effective_status,
  customer.name as customer_name,
  customer.contact_code as customer_code,
  coalesce(customer.legal_name, customer.name) as customer_legal_name,
  coalesce(customer.billing_address, customer.address) as customer_address,
  customer.tax_id as customer_tax_id,
  customer.branch_name as customer_branch_name,
  customer.contact_name as customer_contact_name,
  customer.phone as customer_phone,
  customer_po.document_number as customer_po_number,
  totals.item_count,
  totals.subtotal,
  round(totals.subtotal * quotation.vat_percent / 100, 2) as vat_amount,
  totals.subtotal + round(totals.subtotal * quotation.vat_percent / 100, 2) as total_amount,
  totals.below_agreed_count,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as price_decided_by_name
from public.quotations as quotation
join public.customers as customer on customer.id = quotation.customer_id
left join public.customer_purchase_orders as customer_po on customer_po.id = quotation.customer_po_id
left join public.profiles as creator on creator.id = quotation.created_by
left join public.profiles as decider on decider.id = quotation.price_decided_by
cross join lateral (
  select count(*) as item_count,
         coalesce(round(sum(item.base_units * item.unit_price), 2), 0) as subtotal,
         count(*) filter (where item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) as below_agreed_count
  from public.quotation_items as item
  where item.quotation_id = quotation.id
) as totals;

create view public.v_quotation_items
with (security_invoker = true)
as
select
  item.*,
  sku.code as sku_code,
  sku.name as sku_name,
  level.unit_name as packaging_unit_name,
  round(item.base_units * item.unit_price, 2) as line_amount,
  -- ราคาต่อหน่วยที่เสนอ · ตัวอย่าง: 4.20 บาท/ซอง × 900 ซอง/ลัง = 3,780 บาท/ลัง
  round(item.unit_price * item.base_units / item.quantity, 4) as unit_price_per_level,
  (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) as needs_price_approval
from public.quotation_items as item
join public.skus as sku on sku.id = item.sku_id
left join public.sku_packaging_levels as level on level.sku_id = item.sku_id and level.level = item.packaging_level;

-- ผู้แก้ใบเสนอราคา
create function public.require_quotation_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.can_see_billing() then
    raise exception 'ใบเสนอราคาทำได้เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
end;
$$;
revoke all on function public.require_quotation_position() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- บันทึกร่าง (สร้าง/แก้ทั้งใบ) · items = [{"sku_id", "quantity", "packaging_level", "unit_price", "requested_delivery_date", "notes"}]
--   ราคาต่อซอง · ระบบเก็บราคาตกลง ณ ตอนบันทึก · แก้ใบที่ส่งแล้ว/ยืนยันแล้วไม่ได้
-- ---------------------------------------------------------------------
create function public.save_quotation(
  target_quotation_id uuid,
  customer_id uuid,
  valid_until date,
  items jsonb,
  requested_delivery_date date default null,
  vat_percent numeric default 7,
  payment_terms text default null,
  notes text default null
)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  item jsonb;
  position_number integer := 0;
  units_per_level numeric;
  sku_customer uuid;
begin
  perform public.require_quotation_position();
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มรายการอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.customers where id = save_quotation.customer_id and is_active) then
    raise exception 'เลือกลูกค้า' using errcode = 'check_violation';
  end if;
  if valid_until is null or valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'วันยืนราคาต้องไม่ก่อนวันนี้' using errcode = 'check_violation';
  end if;
  if target_quotation_id is null then
    insert into public.quotations (customer_id, valid_until, requested_delivery_date, vat_percent, payment_terms, notes)
    values (save_quotation.customer_id, save_quotation.valid_until, save_quotation.requested_delivery_date,
            coalesce(save_quotation.vat_percent, 7), nullif(btrim(save_quotation.payment_terms), ''),
            nullif(btrim(save_quotation.notes), ''))
    returning * into saved;
  else
    select * into saved from public.quotations where id = target_quotation_id for update;
    if saved.id is null or saved.status <> 'draft' then
      raise exception 'แก้ได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
    end if;
    update public.quotations
    set customer_id = save_quotation.customer_id, valid_until = save_quotation.valid_until,
        requested_delivery_date = save_quotation.requested_delivery_date,
        vat_percent = coalesce(save_quotation.vat_percent, 7),
        payment_terms = nullif(btrim(save_quotation.payment_terms), ''), notes = nullif(btrim(save_quotation.notes), ''),
        -- แก้ราคาหลังอนุมัติ = ต้องอนุมัติใหม่
        price_approval_status = 'not_required', price_decided_at = null, price_decided_by = null,
        price_decision_device = null, price_decision_note = null
    where id = saved.id
    returning * into saved;
    delete from public.quotation_items where quotation_id = saved.id;
  end if;

  for item in select value from jsonb_array_elements(items) loop
    position_number := position_number + 1;
    select sku.customer_id into sku_customer from public.skus as sku where sku.id = (item ->> 'sku_id')::uuid and sku.is_active;
    if not found then
      raise exception 'รายการที่ %: เลือก SKU', position_number using errcode = 'check_violation';
    end if;
    if coalesce((item ->> 'quantity')::numeric, 0) <= 0 or (item ->> 'quantity')::numeric <> trunc((item ->> 'quantity')::numeric) then
      raise exception 'รายการที่ %: จำนวนต้องเป็นจำนวนเต็มมากกว่า 0', position_number using errcode = 'check_violation';
    end if;
    if nullif(item ->> 'unit_price', '') is null or (item ->> 'unit_price')::numeric < 0 then
      raise exception 'รายการที่ %: กรอกราคาต่อซอง', position_number using errcode = 'check_violation';
    end if;
    units_per_level := public.sku_base_units_per_level((item ->> 'sku_id')::uuid, coalesce((item ->> 'packaging_level')::smallint, 1::smallint));
    if units_per_level is null then
      raise exception 'รายการที่ %: SKU ยังตั้งหน่วยบรรจุไม่ครบชั้นที่เลือก', position_number using errcode = 'check_violation';
    end if;
    insert into public.quotation_items (quotation_id, sku_id, quantity, packaging_level, base_units, unit_price,
                                        agreed_unit_price, requested_delivery_date, sort_order, notes)
    values (saved.id, (item ->> 'sku_id')::uuid, (item ->> 'quantity')::integer,
            coalesce((item ->> 'packaging_level')::smallint, 1::smallint),
            (item ->> 'quantity')::integer * units_per_level, round((item ->> 'unit_price')::numeric, 4),
            public.sku_agreed_price_per_base_unit((item ->> 'sku_id')::uuid),
            nullif(item ->> 'requested_delivery_date', '')::date, position_number * 10, nullif(btrim(item ->> 'notes'), ''));
  end loop;
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- ส่งใบเสนอราคา: มีราคาต่ำกว่าราคาตกลง/ยังไม่มีราคาตกลง → ต้องผ่านผู้บริหารก่อน
--   ผู้บริหารกดส่งเอง = อนุมัติในตัว (บันทึกชื่อ เวลา อุปกรณ์) · การเงินกดส่ง = ขออนุมัติ (pending) → ผู้บริหารอนุมัติ → ส่ง
-- ---------------------------------------------------------------------
create function public.send_quotation(target_quotation_id uuid, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  needs_approval boolean;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' then
    raise exception 'ส่งได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'เลยวันยืนราคาแล้ว — แก้วันยืนราคาก่อนส่ง' using errcode = 'check_violation';
  end if;
  select exists (
    select 1 from public.quotation_items as item
    where item.quotation_id = saved.id and (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price)
  ) into needs_approval;
  if needs_approval and saved.price_approval_status <> 'approved' then
    if public.has_position('executive') then
      update public.quotations
      set price_approval_status = 'approved', price_decided_at = now(), price_decided_by = auth.uid(),
          price_decision_device = left(nullif(btrim(device), ''), 300), price_decision_note = 'ผู้บริหารส่งเอง'
      where id = saved.id;
    else
      update public.quotations set price_approval_status = 'pending' where id = saved.id returning * into saved;
      return saved;   -- รอผู้บริหารอนุมัติราคา (ยังเป็นร่าง)
    end if;
  end if;
  update public.quotations
  set status = 'sent', sent_at = now(), sent_by = auth.uid(),
      price_approval_status = case when needs_approval then 'approved' else 'not_required' end
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

-- ผู้บริหารอนุมัติ/ไม่อนุมัติราคา (อนุมัติแล้ว → ส่งให้ทันที) · ไม่อนุมัติต้องมีเหตุผล (กลับเป็นร่างให้แก้ราคา)
create function public.decide_quotation_price(target_quotation_id uuid, approve boolean, note text default null, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  clean_note text := nullif(btrim(note), '');
begin
  if not public.has_position('executive') then
    raise exception 'อนุมัติราคาได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' or saved.price_approval_status <> 'pending' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติราคา' using errcode = 'check_violation';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  update public.quotations
  set price_approval_status = case when approve then 'approved' else 'rejected' end,
      price_decided_at = now(), price_decided_by = auth.uid(),
      price_decision_device = left(nullif(btrim(device), ''), 300), price_decision_note = clean_note,
      status = case when approve then 'sent' else 'draft' end,
      sent_at = case when approve then now() end, sent_by = case when approve then auth.uid() end
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- ลูกค้ายืนยัน → PO ลูกค้าอัตโนมัติ (หัว: ลูกค้า เลข PO ลูกค้า กำหนดส่ง · รายการ: SKU จำนวน หน่วย กำหนดส่ง · ราคา/ซอง)
--   ตัวอย่าง: QT-2026-0004 ยืนยัน เลข PO ลูกค้า "PO-778" → CPO-2026-0012 (หมายเหตุ "จาก QT-2026-0004")
-- ---------------------------------------------------------------------
create function public.confirm_quotation(target_quotation_id uuid, customer_reference text default null, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  created_po public.customer_purchase_orders;
  item public.quotation_items;
  created_item_id uuid;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'sent' then
    raise exception 'ยืนยันได้เฉพาะใบเสนอราคาที่ส่งแล้ว' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'ใบเสนอราคาหมดอายุแล้ว (ยืนราคาถึง %) — ทำใบใหม่', to_char(saved.valid_until, 'DD/MM/YYYY')
      using errcode = 'check_violation';
  end if;
  insert into public.customer_purchase_orders (customer_id, customer_reference, requested_delivery_date, notes, created_by)
  values (saved.customer_id, nullif(btrim(customer_reference), ''), saved.requested_delivery_date,
          concat_ws(' · ', 'จาก ' || saved.document_number, saved.notes), auth.uid())
  returning * into created_po;
  for item in select * from public.quotation_items where quotation_id = saved.id order by sort_order loop
    insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units,
                                          requested_delivery_date, sort_order, notes, created_by)
    values (created_po.id, item.sku_id, item.quantity, item.packaging_level, item.base_units,
            coalesce(item.requested_delivery_date, saved.requested_delivery_date), item.sort_order, item.notes, auth.uid())
    returning id into created_item_id;
    insert into public.customer_po_item_prices (customer_po_item_id, unit_price, created_by)
    values (created_item_id, item.unit_price, auth.uid());
  end loop;
  update public.quotations
  set status = 'confirmed', confirmed_at = now(), confirmed_by = auth.uid(), confirm_device = left(nullif(btrim(device), ''), 300),
      customer_reference = nullif(btrim(confirm_quotation.customer_reference), ''), customer_po_id = created_po.id
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

-- ยกเลิก (ร่าง/ส่งแล้ว/หมดอายุ) ต้องมีเหตุผล · ยืนยันแล้วยกเลิกไม่ได้ (ยกเลิกที่ PO ลูกค้า)
create function public.cancel_quotation(target_quotation_id uuid, reason text)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
begin
  perform public.require_quotation_position();
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลที่ยกเลิก' using errcode = 'check_violation';
  end if;
  update public.quotations set status = 'cancelled', cancel_reason = btrim(reason)
  where id = target_quotation_id and status in ('draft', 'sent')
  returning * into saved;
  if saved.id is null then
    raise exception 'ยกเลิกได้เฉพาะใบเสนอราคาที่ยังไม่ยืนยัน' using errcode = 'check_violation';
  end if;
  return saved;
end;
$$;

-- ราคาตกลงต่อซองของ SKU (หน้าทำใบเสนอราคา) — ผู้บริหาร/การเงิน
create function public.quotation_sku_prices()
returns table (sku_id uuid, agreed_unit_price numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.require_quotation_position();
  return query
  select sku.id, public.sku_agreed_price_per_base_unit(sku.id) from public.skus as sku where sku.is_active;
end;
$$;

revoke all on function public.save_quotation(uuid, uuid, date, jsonb, date, numeric, text, text),
  public.send_quotation(uuid, text), public.decide_quotation_price(uuid, boolean, text, text),
  public.confirm_quotation(uuid, text, text), public.cancel_quotation(uuid, text), public.quotation_sku_prices()
  from public, anon;
grant execute on function public.save_quotation(uuid, uuid, date, jsonb, date, numeric, text, text),
  public.send_quotation(uuid, text), public.decide_quotation_price(uuid, boolean, text, text),
  public.confirm_quotation(uuid, text, text), public.cancel_quotation(uuid, text), public.quotation_sku_prices()
  to authenticated;

-- #####################################################################
-- บันทึกว่ารัน migration ไหนไปแล้ว (รูปแบบเดียวกับ Supabase CLI)
-- #####################################################################

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);
insert into supabase_migrations.schema_migrations (version, name) values
  ('202612181000', 'quotations_mg_units')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612181000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
