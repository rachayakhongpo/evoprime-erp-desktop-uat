-- ถอย migration 37: คำตอบ PR #29 (หน่วย mg · ความหนาแน่น · จอง FG ยกมา) + ใบเสนอราคา (QT)
-- คำเตือน:
--   - ใบเสนอราคาทั้งหมดหาย (PO ลูกค้าที่แปลงจาก QT แล้วยังอยู่ครบ พร้อมราคา)
--   - การจอง FG ให้ PO ลูกค้าหาย (Lot ยังอยู่ หมายเหตุยังอยู่)
--   - สารหน่วย mg ที่มีอยู่ยังเป็น mg (ไม่แปลง/ไม่ลบ) แต่หน้าจอ/นำเข้ารุ่นเดิมไม่รู้จัก mg → แก้สารเป็น g เองถ้าต้องการ
begin;
drop function if exists public.quotation_sku_prices();
drop function if exists public.cancel_quotation(uuid, text);
drop function if exists public.confirm_quotation(uuid, text, text);
drop function if exists public.decide_quotation_price(uuid, boolean, text, text);
drop function if exists public.send_quotation(uuid, text);
drop function if exists public.save_quotation(uuid, uuid, date, jsonb, date, numeric, text, text);
drop function if exists public.require_quotation_position();
drop view if exists public.v_quotation_items;
drop view if exists public.v_quotations;
drop function if exists public.quotation_effective_status(text, date);
drop table if exists public.quotation_items;
drop table if exists public.quotations;
drop function if exists public.sku_agreed_price_per_base_unit(uuid);
delete from public.document_number_counters where document_type_code = 'quotation';
delete from public.document_types where code = 'quotation';

-- FG ยกมา / นำเข้า แบบชุด 23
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
      if customer_value is not null and public.import_find_customer(customer_value) is null then
        raise exception 'ไม่พบลูกค้า "%" (ชื่อต้องตรงกับชีตลูกค้า)', customer_value using errcode = 'check_violation';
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
      insert into public.lots (lot_number, lot_kind, sku_id, batch_reference, status, status_changed_at, status_changed_by, notes, created_by)
      values (lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 2), 'fg', target_sku.id,
              public.import_text(row_data, 'batch_reference'), status_value,
              case when status_value = 'released' then now() end, case when status_value = 'released' then auth.uid() end,
              concat_ws(' · ', 'FG ยกยอดตั้งต้น', 'ผลิต ' || to_char(produced_value, 'DD/MM/YYYY'),
                        'จองให้ ' || customer_value, public.import_text(row_data, 'notes')),
              auth.uid())
      returning * into saved_lot;
      perform public.record_stock_movement(saved_lot.id, 'fg_receive', null, fg_location, total_units,
        'ยกยอดตั้งต้น', 'FG ยกมาจากไฟล์ตั้งต้น', device);
      insert into public.initial_stock_import_keys (import_key, lot_id) values (row_key, saved_lot.id);
      results := results || public.import_result('fg_opening', row_data, 'create',
        saved_lot.lot_number || ' ' || target_sku.code || ' ' || total_units::text || ' ซอง'
        || case when status_value = 'hold' then ' (รอ QC)' else '' end);
    exception when others then
      results := results || public.import_result('fg_opening', row_data, 'error', sku_value, sqlerrm);
    end;
  end loop;
  return results;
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
            if material.stock_unit not in ('kg', 'g') then
              raise exception '% หน่วย % — วัตถุดิบที่คิดเป็น %% ต้องมีหน่วย kg หรือ g', material.code, material.stock_unit
                using errcode = 'check_violation';
            end if;
            percent_total := percent_total + percent_value;
            -- Batch kg × % → หน่วยของสาร · ตัวอย่าง: 200 kg × 60% = 120 kg (สารหน่วย g = 120,000 g)
            quantity_value := round(batch_kg * percent_value / 100 * case when material.stock_unit = 'g' then 1000 else 1 end, 6);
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
    when value in ('l', 'ลิตร') then 'l'
    when value in ('ml', 'มล.', 'มิลลิลิตร') then 'ml'
    when value in ('pcs', 'pc', 'ซอง', 'กล่อง', 'ลัง', 'ชิ้น', 'ม้วน', 'แผ่น', 'ใบ', 'ขวด', 'ถุง') then 'pcs'
    else 'invalid' end;
end;
$$;

-- Lot FG พร้อมส่งแบบเดิม (ชุด 11) — ถอดคอลัมน์จอง (create or replace ถอดคอลัมน์ไม่ได้ จึง drop แล้วสร้างใหม่)
drop view public.v_fg_available_lots;
create view public.v_fg_available_lots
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
  row_number() over (partition by lot.sku_id order by lot.received_at, lot.lot_number) as fifo_rank
from fg_balances
join public.lots as lot on lot.id = fg_balances.lot_id and lot.lot_kind = 'fg' and lot.status = 'released'
join public.skus as sku on sku.id = lot.sku_id
left join public.production_orders as production_order on production_order.id = lot.production_order_id
left join reserved on reserved.lot_id = lot.id;
comment on view public.v_fg_available_lots is 'Lot FG พร้อมส่ง: ในคลัง FG − จองในใบส่งของรออนุมัติ · FIFO ต่อ SKU';
revoke all on public.v_fg_available_lots from anon, public;
grant select on public.v_fg_available_lots to authenticated;
drop trigger if exists delivery_note_items_guard_reserved_lot on public.delivery_note_items;
drop function if exists public.guard_reserved_fg_lot();
drop index if exists public.lots_reserved_customer_po_idx;
alter table public.lots drop column if exists reserved_customer_po_id;
drop function if exists public.weight_factor_from_kg(text);
alter table public.materials drop column if exists density_kg_per_l;
alter table public.materials drop constraint materials_stock_unit_check;
-- not valid = สารหน่วย mg ที่มีอยู่ไม่ถูกแก้/ลบ (ไม่ทำลายข้อมูล) · สารใหม่/แก้ไขต้องเป็นหน่วยเดิม 5 แบบ
alter table public.materials add constraint materials_stock_unit_check
  check (stock_unit in ('kg', 'g', 'l', 'ml', 'pcs')) not valid;
delete from supabase_migrations.schema_migrations where version = '202612181000';
commit;
