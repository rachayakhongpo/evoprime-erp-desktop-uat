-- =====================================================================
-- MIGRATIONS-10 — ชุดที่ 10: ปิด Batch · Yield · ของเสีย · Lot WIP-FG รอแพ็ค · ต้นทุนจริง · ใบสั่งผลิตผลิตครบ (เฟส 3 ชุด B)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → เสร็จ ไม่ต้องทำอะไรต่อ
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612041000_batch_close.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000')) <> 22 then
    raise exception 'ต้องรัน MIGRATIONS-09-production-answers.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612041000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612041000_batch_close.sql
-- #####################################################################

-- =====================================================================
-- Migration 23: ปิด Batch + รายงาน Batch + ต้นทุนจริง (เฟส 3 ชุด B · mockup 08-batch-report · Blueprint 4.8)
-- ทำอะไร:
--   batch_closures        ปิด Batch 1 ครั้งต่อ Batch: ได้จริง (หน่วยเล็กสุด) vs เป้า → Yield % · ของเสีย มี/ไม่มี
--                         ผู้ปิด เวลา อุปกรณ์ · ผู้จัดการ "รับทราบรายงาน" (ชื่อ เวลา อุปกรณ์)
--   batch_waste_items     ของเสียต่อ Batch: ชนิด (ผง/ซอง/กล่อง/อื่น) จำนวน สาเหตุ รูป
--                         เลือก Lot ใน WIP → movement "ของเสีย" WIP → ห้องของเสีย/ทำลาย (SCRAP)
--   Lot WIP-FG            ผลผลิตของ Batch เข้าห้อง "รอแพ็ค" (PACK-WAIT) เป็น Lot ชนิด wip_fg (ยังไม่ใช่ Lot FG)
--                         เลข WF-2611-004-2 (ตามเลข Batch B-2611-004-2) · movement ใหม่ production_output (ว่าง → รอแพ็ค)
--                         ชุด C จะแพ็ค WIP-FG → ลัง → Lot FG · ระหว่างนี้ปุ่ม "รับ FG จากแพ็ค" ชั่วคราวยังใช้ได้
--   ใบสั่งผลิตผลิตครบ      ทุก Batch ปิด + WIP ของใบสั่งผลิตว่าง → สถานะ "รอแพ็ค" อัตโนมัติ (ไทม์ไลน์บันทึกให้)
--                         WIP ยังมีของค้าง → ผู้จัดการ/ผู้บริหารปิดได้เมื่อระบุเหตุผล (complete_production_order)
--   PO ลูกค้า             ความคืบหน้า "ผลิตแล้ว X จาก Y ซอง" (v_customer_po_item_progress.produced_base_units)
--   ต้นทุนจริงต่อ Batch    สารที่ชั่งจริง + บรรจุภัณฑ์ที่ใช้จริง + ของเสียที่ทิ้ง × ต้นทุน Lot ที่ใช้จริง (Lot เก่าสุดถูกเบิกก่อน = FIFO)
--                         เทียบต้นทุนมาตรฐาน BOM · ไม่รวมค่าแรง/โสหุ้ย · เห็นเฉพาะผู้เห็นต้นทุน (Blueprint 11.2)
--   ตั้งค่า yield_alert_percent (ค่าเริ่มต้น 95%) — Yield ต่ำกว่านี้แจ้งเตือน
-- กติกาสำคัญ:
--   - ปิดได้เมื่อขั้นบรรจุผ่าน QC แล้ว (Batch "รอปิด") · ฝ่ายผลิต ผู้จัดการ ผู้บริหาร
--   - Yield = ได้จริง ÷ เป้า (ซองต่อ Batch ของ BOM) · ตัวอย่าง: ได้ 19,640 ซอง เป้า 20,000 → 98.2%
--   - ได้จริงต่างจากยอดรอบบรรจุรวม → ต้องใส่เหตุผล
--   - "ไม่มีของเสีย" ไม่ต้องกรอกรายการ · "มีของเสีย" ต้องมีอย่างน้อย 1 รายการ
--   - ฝ่ายผลิตเห็น Code + ปริมาณเท่านั้น (view ไม่มีชื่อสาร/% สูตร)
-- Rollback: supabase/rollbacks/202612041000_batch_close.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ตั้งค่า · ชนิด Lot · ชนิด movement · รูปแนบ
-- ---------------------------------------------------------------------
alter table public.inventory_settings
  add column yield_alert_percent numeric(5, 2) not null default 95 check (yield_alert_percent between 0 and 100);
comment on column public.inventory_settings.yield_alert_percent is 'Yield ต่ำกว่า % นี้ → แจ้งเตือน (ค่าเริ่มต้น 95%)';

-- Lot WIP-FG: ผลผลิตที่บรรจุซองแล้ว รอแพ็คเป็นลัง (ผูก SKU เหมือน FG แต่ไม่นับเป็นสต็อก FG)
alter table public.lots drop constraint lots_lot_kind_check;
alter table public.lots add constraint lots_lot_kind_check check (lot_kind in ('material', 'fg', 'wip_fg'));
alter table public.lots drop constraint lots_check;
alter table public.lots add constraint lots_check
  check ((lot_kind = 'material' and material_id is not null and sku_id is null)
      or (lot_kind in ('fg', 'wip_fg') and sku_id is not null and material_id is null));
alter table public.lots add column production_batch_id uuid references public.production_batches (id);
comment on column public.lots.production_batch_id is 'Lot WIP-FG ของ Batch ไหน (ย้อนรอยถึงใบชั่ง/Lot วัตถุดิบ)';
create unique index lots_wip_fg_batch_idx on public.lots (production_batch_id) where lot_kind = 'wip_fg';

alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch', 'receive_non_po', 'non_po_rejected', 'consume',
  'production_output'
));

alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue', 'batch_waste'
));

-- ---------------------------------------------------------------------
-- 2) ตาราง
-- ---------------------------------------------------------------------
create table public.batch_closures (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null unique references public.production_batches (id),
  target_units integer not null check (target_units > 0),             -- เป้า = ซองต่อ Batch ของ BOM
  filled_units_recorded integer not null check (filled_units_recorded >= 0),  -- รวมจากรอบบรรจุ
  produced_units integer not null check (produced_units >= 0),        -- ได้จริง (หน่วยเล็กสุด)
  yield_percent numeric(7, 2) not null,
  difference_note text,                                               -- เหตุผลที่ได้จริง ≠ รอบบรรจุรวม
  waste_status text not null check (waste_status in ('none', 'recorded')),
  notes text,
  output_lot_id uuid references public.lots (id),
  closed_at timestamptz not null default now(),
  closed_by uuid,
  close_device text,
  acknowledged_at timestamptz,
  acknowledged_by uuid,
  acknowledge_device text,
  acknowledge_note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (produced_units = filled_units_recorded or nullif(btrim(difference_note), '') is not null)
);
comment on table public.batch_closures is 'ปิด Batch: ได้จริง vs เป้า (Yield) · ของเสีย · ผู้ปิด · ผู้จัดการรับทราบรายงาน';

create table public.batch_waste_items (
  id uuid primary key default gen_random_uuid(),
  batch_closure_id uuid not null references public.batch_closures (id),
  waste_type text not null check (waste_type in ('powder', 'sachet', 'box', 'other')),
  quantity numeric(14, 4) not null check (quantity > 0),
  unit text not null,
  cause text not null check (btrim(cause) <> ''),
  material_id uuid references public.materials (id),
  lot_id uuid references public.lots (id),
  stock_movement_id uuid references public.stock_movements (id),
  note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.batch_waste_items is 'ของเสียต่อ Batch — มี Lot = ตัดจาก WIP เข้าห้องของเสีย · ผงผสมแล้วไม่มี Lot (ตัดสต็อกไปตอนชั่งแล้ว)';
create index batch_waste_items_closure_idx on public.batch_waste_items (batch_closure_id);

do $$
declare
  table_name text;
begin
  foreach table_name in array array['batch_closures', 'batch_waste_items'] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
    execute format(
      'create policy %I on public.%I for select to authenticated using (public.is_active_staff())',
      table_name || '_select', table_name);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 3) ใบสั่งผลิต "ผลิตครบ"
-- ---------------------------------------------------------------------

-- ยอดคงเหลือรวมใน WIP ของใบสั่งผลิต (ทุก Lot) · ตัวอย่าง: WIP-MO-2026-0004 เหลือ M-0017 7.8 kg + ซองฟอยล์ 40 ใบ → 47.8
create function public.production_order_wip_balance(target_order_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(balance.quantity), 0)
  from public.v_lot_location_balances as balance
  join public.storage_locations as location on location.id = balance.location_id
  where location.location_type = 'wip' and location.production_order_id = target_order_id
$$;
revoke all on function public.production_order_wip_balance(uuid) from public, anon;
grant execute on function public.production_order_wip_balance(uuid) to authenticated;

-- ทุก Batch ปิดแล้ว (ไม่นับที่ยกเลิก · ต้องมีอย่างน้อย 1 Batch)
create function public.all_batches_closed(target_order_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.production_batches where production_order_id = target_order_id and status = 'closed')
     and not exists (select 1 from public.production_batches
                     where production_order_id = target_order_id and status not in ('closed', 'cancelled'))
$$;
revoke all on function public.all_batches_closed(uuid) from public, anon, authenticated;

-- เปลี่ยนใบสั่งผลิต "กำลังผลิต" → "รอแพ็ค" + ไทม์ไลน์ (ใช้ภายใน)
create function public.mark_production_order_completed(target_order_id uuid, event_note text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.production_orders set status = 'awaiting_packing'
  where id = target_order_id and status = 'in_production';
  if not found then
    return false;
  end if;
  insert into public.production_order_events (production_order_id, event_type, from_status, to_status, note, created_by)
  values (target_order_id, 'status_changed', 'in_production', 'awaiting_packing', event_note, auth.uid());
  return true;
end;
$$;
revoke all on function public.mark_production_order_completed(uuid, text) from public, anon, authenticated;

-- ปิดใบสั่งผลิตอัตโนมัติเมื่อทุก Batch ปิด + WIP ว่าง (เรียกหลังปิด Batch และทุกครั้งที่ของออกจาก WIP)
create function public.try_complete_production_order(target_order_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if target_order_id is null
     or not exists (select 1 from public.production_orders where id = target_order_id and status = 'in_production')
     or not public.all_batches_closed(target_order_id)
     or public.production_order_wip_balance(target_order_id) > 0 then
    return false;
  end if;
  return public.mark_production_order_completed(target_order_id, 'ผลิตครบทุก Batch + WIP ว่าง (อัตโนมัติ)');
end;
$$;
revoke all on function public.try_complete_production_order(uuid) from public, anon, authenticated;

-- ของออกจาก WIP (คืนคลัง/สูญเสีย/ของเสีย/ใช้ผลิต) → ลองปิดใบสั่งผลิต
create function public.stock_movements_try_complete_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id uuid;
begin
  select production_order_id into order_id from public.storage_locations
  where id = new.from_location_id and location_type = 'wip';
  if order_id is not null then
    perform public.try_complete_production_order(order_id);
  end if;
  return null;
end;
$$;
revoke all on function public.stock_movements_try_complete_order() from public, anon, authenticated;
create trigger stock_movements_try_complete_order
  after insert on public.stock_movements
  for each row when (new.from_location_id is not null)
  execute function public.stock_movements_try_complete_order();

-- เปลี่ยนสถานะด้วยมือ: "กำลังผลิต → รอแพ็ค" ต้องปิดครบทุก Batch + WIP ว่าง
-- (ใบสั่งผลิตที่ไม่มี Batch ในระบบ = ใบเก่าก่อนเฟส 3 → เปลี่ยนด้วยมือได้เหมือนเดิม)
create or replace function public.change_production_order_status(
  target_order_id uuid,
  new_status text,
  reason text default null
)
returns public.production_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_order public.production_orders;
  previous_status text;
begin
  if new_status = 'cancelled' then
    if not public.has_position('executive', 'factory_manager') then
      raise exception 'ยกเลิกใบสั่งผลิตได้เฉพาะผู้บริหารหรือผู้จัดการโรงงาน'
        using errcode = 'insufficient_privilege';
    end if;
    if nullif(btrim(reason), '') is null then
      raise exception 'กรุณาใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
    end if;
  elsif not public.has_position('executive', 'factory_manager', 'planner') then
    raise exception 'ตำแหน่งของคุณเปลี่ยนสถานะใบสั่งผลิตไม่ได้' using errcode = 'insufficient_privilege';
  end if;

  select * into current_order from public.production_orders where id = target_order_id for update;
  if current_order.id is null then
    raise exception 'ไม่พบใบสั่งผลิต' using errcode = 'no_data_found';
  end if;
  if not new_status = any (public.allowed_next_production_statuses(current_order.status)) then
    raise exception 'เปลี่ยนสถานะจาก % เป็น % ไม่ได้', current_order.status, new_status
      using errcode = 'check_violation';
  end if;
  if current_order.status = 'in_production' and new_status = 'awaiting_packing'
     and exists (select 1 from public.production_batches where production_order_id = target_order_id) then
    if not public.all_batches_closed(target_order_id) then
      raise exception 'ยังปิด Batch ไม่ครบ — ปิดทุก Batch ก่อน' using errcode = 'check_violation';
    end if;
    if public.production_order_wip_balance(target_order_id) > 0 then
      raise exception 'WIP ยังมีของค้าง — คืนคลังก่อน หรือผู้จัดการปิดพร้อมเหตุผล' using errcode = 'check_violation';
    end if;
  end if;
  previous_status := current_order.status;

  update public.production_orders
  set status = new_status,
      cancel_reason = case when new_status = 'cancelled' then btrim(reason) else cancel_reason end
  where id = target_order_id
  returning * into current_order;

  insert into public.production_order_events
    (production_order_id, event_type, from_status, to_status, note, created_by)
  values (
    target_order_id,
    case when new_status = 'cancelled' then 'cancelled' else 'status_changed' end,
    previous_status,
    new_status,
    nullif(btrim(reason), ''),
    auth.uid()
  );
  return current_order;
end;
$$;

-- ผู้จัดการ/ผู้บริหารปิดการผลิตทั้งที่ WIP ยังมีของค้าง (ต้องมีเหตุผล) · ของที่ค้างยังคืนคลังภายหลังได้ตามปกติ
-- ตัวอย่าง: WIP เหลือซองฟอยล์ 40 ใบ รอคลังมารับคืนพรุ่งนี้ → ปิดก่อนเพื่อให้แพ็คเริ่มได้ เหตุผล "คลังรับคืนพรุ่งนี้"
create function public.complete_production_order(target_order_id uuid, reason text, device text default null)
returns public.production_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_order public.production_orders;
  leftover numeric;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'ปิดการผลิตทั้งที่ WIP มีของค้าง ได้เฉพาะผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลที่ปิดทั้งที่ WIP มีของค้าง' using errcode = 'check_violation';
  end if;
  select * into saved_order from public.production_orders where id = target_order_id for update;
  if saved_order.id is null or saved_order.status <> 'in_production' then
    raise exception 'ใบสั่งผลิตนี้ไม่ได้อยู่ระหว่างผลิต' using errcode = 'check_violation';
  end if;
  if not public.all_batches_closed(target_order_id) then
    raise exception 'ยังปิด Batch ไม่ครบ — ปิดทุก Batch ก่อน' using errcode = 'check_violation';
  end if;
  leftover := public.production_order_wip_balance(target_order_id);
  perform public.mark_production_order_completed(target_order_id,
    'ผู้จัดการปิดการผลิต (WIP ค้าง ' || trim(to_char(leftover, 'FM999999990.####')) || ') เหตุผล: ' || btrim(reason)
      || coalesce(' · ' || left(nullif(btrim(device), ''), 120), ''));
  select * into saved_order from public.production_orders where id = target_order_id;
  return saved_order;
end;
$$;

-- ---------------------------------------------------------------------
-- 4) ปิด Batch
--   waste_items = [{ "waste_type": "sachet", "quantity": 12, "cause": "ซีลไม่สนิท", "lot_id": uuid,
--                    "note": "...", "photo_paths": ["general/batch_waste/2026-12/x.jpg"] }]
--   ตัวอย่าง: ได้ 19,640 ซอง (รอบบรรจุรวม 19,640) เป้า 20,000 → Yield 98.2% · ซองเสีย 12 ใบ ตัดจาก WIP เข้า SCRAP
--             → Lot WF-2611-004-2 = 19,640 ซอง ในห้องรอแพ็ค
-- ---------------------------------------------------------------------
create function public.close_production_batch(
  target_batch_id uuid,
  produced_units integer,
  no_waste boolean,
  waste_items jsonb default '[]'::jsonb,
  difference_note text default null,
  notes text default null,
  device text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  batch public.production_batches;
  production_order public.production_orders;
  target integer;
  recorded integer;
  closure public.batch_closures;
  wip_id uuid;
  scrap_id uuid := public.default_location('scrap');
  packing_id uuid := public.default_location('awaiting_packing');
  item jsonb;
  item_lot public.lots;
  item_unit text;
  item_quantity numeric;
  waste_row public.batch_waste_items;
  movement public.stock_movements;
  output_lot public.lots;
  clean_device text := left(nullif(btrim(device), ''), 300);
  order_completed boolean;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'ปิด Batch ได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into batch from public.production_batches where id = target_batch_id for update;
  if batch.id is null then
    raise exception 'ไม่พบ Batch' using errcode = 'no_data_found';
  end if;
  if batch.status <> 'awaiting_close' then
    raise exception 'ปิด Batch ได้เมื่อขั้นบรรจุผ่าน QC แล้ว (สถานะ "รอปิด")' using errcode = 'check_violation';
  end if;
  if produced_units is null or produced_units < 0 then
    raise exception 'กรอกจำนวนที่ผลิตได้' using errcode = 'check_violation';
  end if;
  if no_waste is null then
    raise exception 'เลือก "ไม่มีของเสีย" หรือ "มีของเสีย"' using errcode = 'check_violation';
  end if;
  waste_items := coalesce(waste_items, '[]'::jsonb);
  if no_waste and jsonb_array_length(waste_items) > 0 then
    raise exception 'เลือก "ไม่มีของเสีย" แล้ว ไม่ต้องกรอกรายการ' using errcode = 'check_violation';
  end if;
  if not no_waste and jsonb_array_length(waste_items) = 0 then
    raise exception 'มีของเสีย — กรอกอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;

  select * into production_order from public.production_orders where id = batch.production_order_id;
  select output_base_units_per_batch into target from public.boms where id = production_order.bom_id;
  select coalesce(sum(fill.filled_units), 0) into recorded
  from public.batch_fill_rounds as fill
  join public.batch_steps as step on step.id = fill.batch_step_id and step.batch_id = target_batch_id;
  if produced_units <> recorded and nullif(btrim(difference_note), '') is null then
    raise exception using errcode = 'check_violation',
      message = 'จำนวนที่ได้ต่างจากรอบบรรจุรวม (' || recorded || ') — ใส่เหตุผล';
  end if;

  insert into public.batch_closures (
    batch_id, target_units, filled_units_recorded, produced_units, yield_percent, difference_note, waste_status,
    notes, closed_by, close_device, created_by
  ) values (
    target_batch_id, target, recorded, close_production_batch.produced_units,
    round(close_production_batch.produced_units::numeric / target * 100, 2),
    case when close_production_batch.produced_units <> recorded then btrim(difference_note) end,
    case when no_waste then 'none' else 'recorded' end,
    nullif(btrim(notes), ''), auth.uid(), clean_device, auth.uid()
  )
  returning * into closure;

  -- ของเสีย: มี Lot = ตัดจาก WIP ของใบสั่งผลิตนี้เข้าห้องของเสีย · ซอง/กล่องต้องเลือก Lot บรรจุภัณฑ์
  wip_id := public.ensure_wip_location(batch.production_order_id);
  for item in select * from jsonb_array_elements(waste_items) loop
    item_quantity := (item ->> 'quantity')::numeric;
    if item_quantity is null or item_quantity <= 0 then
      raise exception 'ของเสีย: กรอกจำนวนมากกว่า 0' using errcode = 'check_violation';
    end if;
    if nullif(btrim(item ->> 'cause'), '') is null then
      raise exception 'ของเสีย: เลือกสาเหตุ' using errcode = 'check_violation';
    end if;
    if coalesce(item ->> 'waste_type', '') not in ('powder', 'sachet', 'box', 'other') then
      raise exception 'ของเสีย: ชนิดไม่ถูกต้อง' using errcode = 'check_violation';
    end if;
    item_lot := null;
    if nullif(item ->> 'lot_id', '') is not null then
      select * into item_lot from public.lots where id = (item ->> 'lot_id')::uuid;
      if item_lot.id is null or item_lot.lot_kind <> 'material' then
        raise exception 'ของเสีย: ไม่พบ Lot' using errcode = 'no_data_found';
      end if;
    elsif item ->> 'waste_type' in ('sachet', 'box') then
      raise exception 'ของเสียซอง/กล่อง: เลือก Lot บรรจุภัณฑ์ใน WIP' using errcode = 'check_violation';
    end if;
    item_unit := case
      when item_lot.id is not null then (select stock_unit from public.materials where id = item_lot.material_id)
      when item ->> 'waste_type' = 'powder' then 'kg'
      else coalesce(nullif(btrim(item ->> 'unit'), ''), 'หน่วย')
    end;
    insert into public.batch_waste_items (batch_closure_id, waste_type, quantity, unit, cause, material_id, lot_id, note, created_by)
    values (closure.id, item ->> 'waste_type', item_quantity, item_unit, btrim(item ->> 'cause'),
            item_lot.material_id, item_lot.id, nullif(btrim(item ->> 'note'), ''), auth.uid())
    returning * into waste_row;
    if item_lot.id is not null then
      if public.lot_location_balance(item_lot.id, wip_id) < item_quantity then
        raise exception using errcode = 'check_violation',
          message = 'ของเสีย: ' || item_lot.lot_number || ' ใน WIP มีไม่พอ (มี '
            || trim(to_char(public.lot_location_balance(item_lot.id, wip_id), 'FM999999990.####')) || ')';
      end if;
      movement := public.record_stock_movement(item_lot.id, 'scrap', wip_id, scrap_id, item_quantity,
        'ของเสียจากการผลิต', batch.batch_number || ' · ' || btrim(item ->> 'cause'), clean_device, batch.production_order_id);
      update public.batch_waste_items set stock_movement_id = movement.id where id = waste_row.id;
    end if;
    if jsonb_typeof(item -> 'photo_paths') = 'array' then
      perform public.attach_files('batch_waste', waste_row.id,
        array(select jsonb_array_elements_text(item -> 'photo_paths')), false, 'รูปของเสีย ' || batch.batch_number);
    end if;
  end loop;

  -- ผลผลิต → Lot WIP-FG ในห้องรอแพ็ค (ยังไม่ใช่ Lot FG — ชุด C แพ็คเป็นลัง)
  if close_production_batch.produced_units > 0 then
    if packing_id is null then
      raise exception 'ยังไม่มีห้อง "รอแพ็ค"' using errcode = 'check_violation';
    end if;
    insert into public.lots (lot_number, lot_kind, sku_id, status, production_order_id, production_batch_id, batch_reference, created_by)
    values ('WF-' || regexp_replace(batch.batch_number, '^B-', ''), 'wip_fg', production_order.sku_id, 'released',
            batch.production_order_id, target_batch_id, batch.batch_number, auth.uid())
    returning * into output_lot;
    perform public.record_stock_movement(output_lot.id, 'production_output', null, packing_id,
      close_production_batch.produced_units, 'ผลผลิตจาก Batch', batch.batch_number, clean_device, batch.production_order_id);
    update public.batch_closures set output_lot_id = output_lot.id where id = closure.id returning * into closure;
  end if;

  update public.production_batches set status = 'closed' where id = target_batch_id;
  order_completed := public.try_complete_production_order(batch.production_order_id);
  return jsonb_build_object(
    'closure_id', closure.id,
    'batch_number', batch.batch_number,
    'yield_percent', closure.yield_percent,
    'yield_below_alert', closure.yield_percent < coalesce((select yield_alert_percent from public.inventory_settings limit 1), 95),
    'output_lot_number', output_lot.lot_number,
    'production_order_id', batch.production_order_id,
    'production_order_number', production_order.document_number,
    'production_order_completed', order_completed,
    'all_batches_closed', public.all_batches_closed(batch.production_order_id),
    'wip_balance', public.production_order_wip_balance(batch.production_order_id)
  );
end;
$$;

-- ผู้จัดการ "รับทราบรายงาน Batch" (บันทึกชื่อ เวลา อุปกรณ์) · รับทราบรายงานที่ตัวเองปิดไม่ได้
create function public.acknowledge_batch_report(target_batch_id uuid, note text default null, device text default null)
returns public.batch_closures
language plpgsql
security definer
set search_path = ''
as $$
declare
  closure public.batch_closures;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'รับทราบรายงานได้เฉพาะผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into closure from public.batch_closures where batch_id = target_batch_id for update;
  if closure.id is null then
    raise exception 'Batch นี้ยังไม่ปิด' using errcode = 'check_violation';
  end if;
  if closure.acknowledged_at is not null then
    raise exception 'รับทราบรายงานนี้ไปแล้ว' using errcode = 'check_violation';
  end if;
  if closure.closed_by = auth.uid() then
    raise exception 'รับทราบรายงานที่ตัวเองปิดไม่ได้ — ให้ผู้จัดการ/ผู้บริหารอีกคน' using errcode = 'insufficient_privilege';
  end if;
  update public.batch_closures
  set acknowledged_at = now(), acknowledged_by = auth.uid(),
      acknowledge_device = left(nullif(btrim(device), ''), 300), acknowledge_note = nullif(btrim(note), '')
  where id = closure.id
  returning * into closure;
  return closure;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.close_production_batch(uuid, integer, boolean, jsonb, text, text, text)',
    'public.acknowledge_batch_report(uuid, text, text)',
    'public.complete_production_order(uuid, text, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) Views (Code + ปริมาณเท่านั้น — ไม่มีชื่อสาร/% สูตร)
-- ---------------------------------------------------------------------
create view public.v_batch_closures
with (security_invoker = true)
as
select
  closure.*,
  batch.batch_number,
  batch.production_order_id,
  production_order.document_number as production_order_number,
  sku.code as sku_code,
  sku.name as sku_name,
  customer.name as customer_name,
  output_lot.lot_number as output_lot_number,
  closure.yield_percent < coalesce((select yield_alert_percent from public.inventory_settings limit 1), 95) as yield_below_alert,
  coalesce(nullif(closer.nickname, ''), closer.full_name) as closed_by_name,
  closer.position_code as closed_by_position_code,
  coalesce(nullif(acknowledger.nickname, ''), acknowledger.full_name) as acknowledged_by_name
from public.batch_closures as closure
join public.production_batches as batch on batch.id = closure.batch_id
join public.production_orders as production_order on production_order.id = batch.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.customers as customer on customer.id = production_order.customer_id
left join public.lots as output_lot on output_lot.id = closure.output_lot_id
left join public.profiles as closer on closer.id = closure.closed_by
left join public.profiles as acknowledger on acknowledger.id = closure.acknowledged_by;
comment on view public.v_batch_closures is 'ปิด Batch: ได้จริง เป้า Yield ของเสีย ผู้ปิด ผู้รับทราบ · Lot WIP-FG';

create view public.v_batch_waste_items
with (security_invoker = true)
as
select
  waste.*,
  closure.batch_id,
  lot.lot_number,
  material.code as material_code,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as created_by_name
from public.batch_waste_items as waste
join public.batch_closures as closure on closure.id = waste.batch_closure_id
left join public.lots as lot on lot.id = waste.lot_id
left join public.materials as material on material.id = waste.material_id
left join public.profiles as actor on actor.id = waste.created_by;

-- ใช้สารจริง vs สูตรต่อ Batch (Code เท่านั้น)
--   formula   = สารในขั้นชั่ง: เป้า = สูตร × 1 Batch (ไม่รวม Loss) · ใช้จริง = ชั่งจริงรวม
--   packaging = บรรจุภัณฑ์: เป้า = ต่อหน่วย × จำนวนที่ได้จริง (ยังไม่ปิด = รอบบรรจุรวม) · ใช้จริง = ตัดจาก WIP + ของเสียที่ทิ้ง
--   ตัวอย่าง: M-0017 สูตร 122.4 ใช้จริง 124.1 → +1.39% · ซองฟอยล์ เป้า 19,640 ใช้ 19,640 + เสีย 12 → +0.06%
create view public.v_batch_material_usage
with (security_invoker = true)
as
with usage_rows as (
  select
    target.batch_id,
    'formula'::text as usage_kind,
    target.material_id,
    target.material_code,
    target.stock_unit,
    target.target_quantity,
    target.weighed_quantity as used_quantity,
    0::numeric as waste_quantity
  from public.v_batch_weighing_targets as target
  union all
  select
    target.batch_id,
    'packaging',
    target.material_id,
    target.material_code,
    target.stock_unit,
    target.quantity_per_unit * coalesce(
      (select closure.produced_units from public.batch_closures as closure where closure.batch_id = target.batch_id),
      (select sum(fill.filled_units) from public.batch_fill_rounds as fill where fill.batch_step_id = target.batch_step_id), 0),
    target.used_quantity,
    coalesce((select sum(waste.quantity) from public.batch_waste_items as waste
              join public.batch_closures as closure on closure.id = waste.batch_closure_id
              where closure.batch_id = target.batch_id and waste.material_id = target.material_id), 0)
  from public.v_batch_packaging_targets as target
)
select
  usage_rows.*,
  usage_rows.used_quantity + usage_rows.waste_quantity - usage_rows.target_quantity as difference_quantity,
  case when usage_rows.target_quantity > 0 then
    round((usage_rows.used_quantity + usage_rows.waste_quantity - usage_rows.target_quantity) / usage_rows.target_quantity * 100, 2)
  end as difference_percent
from usage_rows;
comment on view public.v_batch_material_usage is 'ใช้สารจริง vs สูตรต่อ Batch (Code + ปริมาณ · ไม่มีชื่อสาร/% สูตร)';

-- ต้นทุนต่อหน่วยของ Lot (ลับ: ผู้เห็นต้นทุน) — ลำดับที่ใช้:
--   1) ต้นทุนที่กรอกตอนรับเข้าไม่มี PO (lot_unit_costs) 2) ราคาใน PO ที่รับ Lot นั้นมา
--   3) ราคาซื้อล่าสุดของสาร 4) ราคามาตรฐานของสาร · ไม่มีเลย = null (นับใน missing_cost_count)
create view public.v_lot_unit_costs
with (security_invoker = true)
as
select
  lot.id as lot_id,
  lot.material_id,
  coalesce(lot_cost.unit_cost, po_price.unit_price, last_price.unit_price, standard_price.unit_price) as unit_cost,
  case
    when lot_cost.unit_cost is not null then 'lot'
    when po_price.unit_price is not null then 'purchase_order'
    when last_price.unit_price is not null then 'last_purchase'
    when standard_price.unit_price is not null then 'standard'
  end as cost_source
from public.lots as lot
left join public.lot_unit_costs as lot_cost on lot_cost.lot_id = lot.id
left join public.purchase_order_item_prices as po_price on po_price.purchase_order_item_id = lot.purchase_order_item_id
left join public.v_material_latest_prices as last_price
  on last_price.material_id = lot.material_id and last_price.price_type = 'last_purchase'
left join public.v_material_latest_prices as standard_price
  on standard_price.material_id = lot.material_id and standard_price.price_type = 'standard'
where lot.lot_kind = 'material' and public.can_see_costs();
comment on view public.v_lot_unit_costs is 'ต้นทุนต่อหน่วยของ Lot วัตถุดิบ (Lot → PO → ราคาซื้อล่าสุด → มาตรฐาน) — เฉพาะผู้เห็นต้นทุน';

-- ต้นทุนจริงต่อ Batch (ไม่รวมค่าแรง/โสหุ้ย) vs ต้นทุนมาตรฐาน BOM — เฉพาะผู้เห็นต้นทุน
-- ตัวอย่าง: สาร 9,800 + บรรจุภัณฑ์ 1,200 + ของเสีย 15 = 11,015 บาท/Batch · ได้ 8,900 ซอง → 1.2376 บาท/ซอง
--          · 900 ซอง/ลัง → 1,113.88 บาท/ลัง · มาตรฐาน 1.1789 บาท/ซอง → สูงกว่า +4.98%
create view public.v_batch_actual_costs
with (security_invoker = true)
as
with cost_lines as (
  select step.batch_id, 'material'::text as cost_kind, weighing.weighed_quantity as quantity, cost.unit_cost
  from public.batch_weighings as weighing
  join public.batch_steps as step on step.id = weighing.batch_step_id
  left join public.v_lot_unit_costs as cost on cost.lot_id = weighing.lot_id
  union all
  select step.batch_id, 'packaging', use_row.quantity, cost.unit_cost
  from public.batch_packaging_uses as use_row
  join public.batch_steps as step on step.id = use_row.batch_step_id
  left join public.v_lot_unit_costs as cost on cost.lot_id = use_row.lot_id
  union all
  select closure.batch_id, 'waste', waste.quantity, cost.unit_cost
  from public.batch_waste_items as waste
  join public.batch_closures as closure on closure.id = waste.batch_closure_id
  left join public.v_lot_unit_costs as cost on cost.lot_id = waste.lot_id
  where waste.lot_id is not null
),
totals as (
  select
    batch.id as batch_id,
    coalesce(sum(line.quantity * line.unit_cost) filter (where line.cost_kind = 'material'), 0) as material_cost,
    coalesce(sum(line.quantity * line.unit_cost) filter (where line.cost_kind = 'packaging'), 0) as packaging_cost,
    coalesce(sum(line.quantity * line.unit_cost) filter (where line.cost_kind = 'waste'), 0) as waste_cost,
    count(line.cost_kind) filter (where line.unit_cost is null) as missing_cost_count
  from public.production_batches as batch
  left join cost_lines as line on line.batch_id = batch.id
  where public.can_see_costs()
  group by batch.id
)
select
  totals.batch_id,
  batch.batch_number,
  batch.production_order_id,
  totals.material_cost,
  totals.packaging_cost,
  totals.waste_cost,
  totals.material_cost + totals.packaging_cost + totals.waste_cost as total_cost,
  totals.missing_cost_count,
  closure.produced_units,
  bom_cost.base_units_per_top_level,
  round((totals.material_cost + totals.packaging_cost + totals.waste_cost) / nullif(closure.produced_units, 0), 4) as cost_per_base_unit,
  round((totals.material_cost + totals.packaging_cost + totals.waste_cost) / nullif(closure.produced_units, 0)
    * bom_cost.base_units_per_top_level, 2) as cost_per_top_level_unit,
  bom_cost.standard_cost_per_batch,
  bom_cost.standard_cost_per_base_unit,
  bom_cost.standard_cost_per_top_level_unit,
  bom_cost.missing_standard_price_count,
  round(((totals.material_cost + totals.packaging_cost + totals.waste_cost) / nullif(closure.produced_units, 0)
    - bom_cost.standard_cost_per_base_unit) / nullif(bom_cost.standard_cost_per_base_unit, 0) * 100, 2) as difference_percent
from totals
join public.production_batches as batch on batch.id = totals.batch_id
join public.production_orders as production_order on production_order.id = batch.production_order_id
left join public.batch_closures as closure on closure.batch_id = batch.id
left join public.v_bom_costs as bom_cost on bom_cost.bom_id = production_order.bom_id;
comment on view public.v_batch_actual_costs is 'ต้นทุนจริงต่อ Batch (สาร + บรรจุภัณฑ์ + ของเสีย × ต้นทุน Lot) vs มาตรฐาน BOM — ไม่รวมค่าแรง/โสหุ้ย · เฉพาะผู้เห็นต้นทุน';

-- PO ลูกค้า: เพิ่ม "ผลิตแล้ว" (ได้จริงจาก Batch ที่ปิดแล้ว) — คอลัมน์เดิมเหมือนเดิม
-- ตัวอย่าง: สั่ง 45,000 ซอง · ปิดแล้ว 2 Batch ได้ 8,900 + 8,870 → ผลิตแล้ว 17,770 จาก 45,000
create or replace view public.v_customer_po_item_progress
with (security_invoker = true)
as
select
  item.id as customer_po_item_id,
  item.customer_po_id,
  item.sku_id,
  item.ordered_base_units,
  coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as planned_base_units,
  item.ordered_base_units - coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as remaining_base_units,
  coalesce((
    select sum(closure.produced_units)
    from public.batch_closures as closure
    join public.production_batches as batch on batch.id = closure.batch_id
    join public.production_orders as produced_order on produced_order.id = batch.production_order_id
    where produced_order.customer_po_item_id = item.id and produced_order.status <> 'cancelled'
  ), 0) as produced_base_units
from public.customer_po_items as item
left join public.production_orders as production_order on production_order.customer_po_item_id = item.id
left join public.boms as bom on bom.id = production_order.bom_id
group by item.id;

-- ใบสั่งผลิต: ผลิตแล้ว (ได้จริงรวม) + WIP คงเหลือ — ใช้หน้ารายละเอียดใบสั่งผลิต
create view public.v_production_order_output
with (security_invoker = true)
as
select
  production_order.id as production_order_id,
  production_order.planned_batch_count,
  count(batch.id) filter (where batch.status = 'closed') as closed_batch_count,
  count(batch.id) filter (where batch.status not in ('closed', 'cancelled')) as open_batch_count,
  coalesce(sum(closure.produced_units), 0) as produced_base_units,
  production_order.planned_batch_count * bom.output_base_units_per_batch as planned_base_units,
  public.production_order_wip_balance(production_order.id) as wip_balance
from public.production_orders as production_order
join public.boms as bom on bom.id = production_order.bom_id
left join public.production_batches as batch on batch.production_order_id = production_order.id
left join public.batch_closures as closure on closure.batch_id = batch.id
group by production_order.id, bom.output_base_units_per_batch;

revoke all on public.v_batch_closures, public.v_batch_waste_items, public.v_batch_material_usage,
  public.v_lot_unit_costs, public.v_batch_actual_costs, public.v_production_order_output from anon, public;
grant select on public.v_batch_closures, public.v_batch_waste_items, public.v_batch_material_usage,
  public.v_lot_unit_costs, public.v_batch_actual_costs, public.v_production_order_output to authenticated;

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
  ('202612041000', 'batch_close')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612041000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
