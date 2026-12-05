-- =====================================================================
-- Migration 15: ย้ายห้อง · คืนจาก WIP · ปรับยอด/นับสต็อก (อนุมัติเมื่อเกินเกณฑ์) · FG ชั่วคราว (mockup 11, 12)
-- ทำอะไร:
--   transfer_stock()           ย้าย Lot ระหว่างห้อง (WIP→WIP / ทิ้งเป็นของเสีย = ผู้จัดการ/ผู้บริหาร — Blueprint 3, 4.7)
--   return_from_wip()          คืนของเหลือจาก WIP เป็น Lot เดิม · ชั่งจริง · ส่วนต่าง = "สูญเสียระหว่างผลิต" ของ Batch · รูปบังคับ
--   stock_adjustments          ปรับยอดจากการนับ: ระบบ vs นับจริง · สาเหตุ · รูป
--     request_stock_adjustment()  ส่วนต่าง ≤ เกณฑ์ (ตั้งค่า 2%) → บันทึกทันที · เกิน → รอผู้จัดการ/ผู้บริหารอนุมัติ
--     decide_stock_adjustment()   อนุมัติ/ไม่อนุมัติ บันทึกชื่อ เวลา อุปกรณ์ (ห้ามอนุมัติคำขอของตัวเอง)
--   FG ชั่วคราว (จนหน้าแพ็ค/ใบส่งของเฟส 3 มา — ปิดได้ที่ตั้งค่าคลัง):
--     receive_fg_lot()           รับ FG จากแพ็ค: SKU · จำนวน (ลัง/กล่อง/ซอง แปลงเป็นซอง) · ใบสั่งผลิต/Batch · รูป
--                                → Lot FG-2611-004-01 เข้าคลัง FG สถานะ "รอ QC FG"
--     dispatch_fg()              ส่งออกจากคลัง FG: ส่งลูกค้า / ตัวอย่าง / ของเสีย
--     confirm_fg_count()         นับ FG สิ้นวัน ตรงกับระบบ → "ยืนยันยอดสิ้นวัน" (ไม่สร้าง movement)
--   views: v_stock_adjustments · v_fg_stock_summary (ยกมา/เข้า/ออก/คงเหลือวันนี้) · v_fg_stock_confirmations
-- กติกาสำคัญ:
--   - ส่วนต่าง % = |นับจริง − ระบบ| ÷ ระบบ × 100 (ระบบ = 0 → ถือว่า 100%)
--     ตัวอย่าง: ระบบ 42.0 นับ 40.5 → −1.5 kg = 3.57% > 2% → ต้องอนุมัติ · ระบบ 600 นับ 598 → 0.33% → คลังบันทึกเอง
--   - ปรับลดเพราะ "เสียหาย/หก" หรือ "หมดอายุ ทำลาย" → ย้ายเข้าห้องของเสีย/ทำลาย (ไม่หายไปเฉย ๆ)
--   - อนุมัติภายหลัง: ใช้ส่วนต่างตอนขอ (ไม่ใช่ยอดตอนอนุมัติ) — ถ้ายอดตอนนั้นไม่พอจะอนุมัติไม่ได้
-- Rollback: supabase/rollbacks/202611291020_stock_operations_fg.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ปรับยอด
-- ---------------------------------------------------------------------
create table public.stock_adjustments (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null references public.lots (id),
  location_id uuid not null references public.storage_locations (id),
  system_quantity numeric(14, 4) not null,                  -- ยอดระบบตอนนับ (สำเนาไว้เทียบ ไม่ใช่ยอดคงเหลือ)
  counted_quantity numeric(14, 4) not null check (counted_quantity >= 0),
  difference_quantity numeric(14, 4) not null,              -- นับจริง − ระบบ
  difference_percent numeric(7, 2) not null,
  reason_code text not null check (reason_code in ('weighing_error', 'damaged', 'expired_destroyed', 'found_extra', 'other')),
  note text,
  status text not null check (status in ('applied', 'pending_approval', 'rejected')),
  request_device text,
  decided_at timestamptz,
  decided_by uuid,
  decision_device text,
  decision_note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (difference_quantity <> 0),
  check (reason_code <> 'other' or nullif(btrim(note), '') is not null)
);
comment on table public.stock_adjustments is 'คำขอ/บันทึกปรับยอดจากการนับ — applied = ปรับแล้ว (สร้าง movement) · pending_approval = รอผู้จัดการ';
create index stock_adjustments_status_idx on public.stock_adjustments (status, created_at);

alter table public.stock_movements
  add constraint stock_movements_adjustment_fk foreign key (stock_adjustment_id) references public.stock_adjustments (id);

-- ---------------------------------------------------------------------
-- 2) ยืนยันยอด FG สิ้นวัน
-- ---------------------------------------------------------------------
create table public.fg_stock_confirmations (
  id uuid primary key default gen_random_uuid(),
  count_date date not null default (now() at time zone 'Asia/Bangkok')::date,
  sku_id uuid not null references public.skus (id),
  system_base_units numeric(14, 4) not null,
  counted_base_units numeric(14, 4) not null,
  note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (system_base_units = counted_base_units)
);
comment on table public.fg_stock_confirmations is 'ยืนยันยอด FG สิ้นวัน (นับตรงกับระบบ) — ผู้ยืนยัน เวลา อุปกรณ์ · ไม่สร้าง movement';
create index fg_stock_confirmations_date_idx on public.fg_stock_confirmations (count_date desc, sku_id);

do $$
declare
  table_name text;
begin
  foreach table_name in array array['stock_adjustments', 'fg_stock_confirmations'] loop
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
-- 3) ย้ายห้อง
-- ---------------------------------------------------------------------
create function public.transfer_stock(
  target_lot_id uuid,
  source_location_id uuid,
  destination_location_id uuid,
  moved_quantity numeric,
  reason text,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.stock_movements
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  source_type text;
  destination_type text;
  saved_movement public.stock_movements;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ย้ายห้องได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการย้าย' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id;
  select location_type into source_type from public.storage_locations where id = source_location_id;
  select location_type into destination_type from public.storage_locations where id = destination_location_id and is_active;
  if target_lot.id is null or source_type is null or destination_type is null then
    raise exception 'ไม่พบ Lot หรือห้อง' using errcode = 'no_data_found';
  end if;
  if source_type in ('quarantine', 'scrap') or destination_type = 'quarantine' then
    raise exception 'ของในกักกัน QC/ของเสีย ย้ายด้วยมือไม่ได้ (ใช้ผล QC หรือส่งคืน Supplier)' using errcode = 'check_violation';
  end if;
  if target_lot.status <> 'released' and destination_type <> 'scrap' then
    raise exception 'Lot ที่ยังไม่ผ่าน QC ย้ายไม่ได้' using errcode = 'check_violation';
  end if;
  -- วัตถุดิบ: คลังหลัก/WIP/ของเสีย · FG: คลัง FG/รอแพ็ค/ของเสีย
  if (target_lot.lot_kind = 'material' and destination_type not in ('main', 'wip', 'scrap'))
     or (target_lot.lot_kind = 'fg' and destination_type not in ('fg', 'awaiting_packing', 'scrap')) then
    raise exception 'ห้องปลายทางไม่ตรงชนิดของ (วัตถุดิบ/FG)' using errcode = 'check_violation';
  end if;
  -- Blueprint 4.7: WIP ย้ายได้เมื่อผู้จัดการอนุมัติ · Blueprint 3: ของเสีย = ผู้จัดการ
  if ((source_type = 'wip' and destination_type = 'wip') or destination_type = 'scrap')
     and not public.has_position('executive', 'factory_manager') then
    raise exception 'ย้าย WIP → WIP หรือทิ้งเป็นของเสีย ต้องเป็นผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  saved_movement := public.record_stock_movement(
    target_lot_id, case when destination_type = 'scrap' then 'scrap' else 'transfer' end,
    source_location_id, destination_location_id, moved_quantity, reason, note, device);
  perform public.attach_files('stock_movement', saved_movement.id, photo_paths, target_lot.lot_kind = 'material', 'รูปย้ายห้อง');
  return saved_movement;
end;
$$;

-- ---------------------------------------------------------------------
-- 4) คืนของเหลือจาก WIP (mockup 12) — คืนยอดทั้งหมดในห้อง WIP ของ Lot นี้
-- ตัวอย่าง: WIP-A1 มี M-0017-2611-002 = 7.8 kg · ชั่งได้ 7.6 → คืนเข้าคลังหลัก 7.6 · สูญเสียระหว่างผลิต 0.2 (ของ MO ห้องนั้น)
-- ---------------------------------------------------------------------
create function public.return_from_wip(
  target_lot_id uuid,
  source_location_id uuid,
  destination_location_id uuid,
  weighed_quantity numeric,
  reason text,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  source_location public.storage_locations;
  destination_type text;
  expected numeric;
  loss numeric;
  photo_owner uuid;
  saved_movement public.stock_movements;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'คืนของได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'เลือกเหตุผลการคืน' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปถุง/ป้าย Lot ก่อนเก็บเข้าชั้น (บังคับ)' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id for update;
  select * into source_location from public.storage_locations where id = source_location_id;
  select location_type into destination_type from public.storage_locations where id = destination_location_id and is_active;
  if target_lot.id is null or source_location.id is null or destination_type is null then
    raise exception 'ไม่พบ Lot หรือห้อง' using errcode = 'no_data_found';
  end if;
  if source_location.location_type <> 'wip' or destination_type not in ('main', 'wip', 'scrap')
     or destination_location_id = source_location_id then
    raise exception 'คืนได้จาก WIP ไปคลังหลัก / WIP อื่น / ของเสีย' using errcode = 'check_violation';
  end if;
  if destination_type in ('wip', 'scrap') and not public.has_position('executive', 'factory_manager') then
    raise exception 'ย้าย WIP → WIP หรือทิ้งเป็นของเสีย ต้องเป็นผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  expected := public.lot_location_balance(target_lot_id, source_location_id);
  if expected <= 0 then
    raise exception 'Lot นี้ไม่มียอดในห้องนี้' using errcode = 'check_violation';
  end if;
  if weighed_quantity is null or weighed_quantity < 0 then
    raise exception 'กรอกน้ำหนักชั่งจริง' using errcode = 'check_violation';
  end if;
  if weighed_quantity > expected then
    raise exception using errcode = 'check_violation',
      message = 'ชั่งได้มากกว่ายอดระบบ (' || trim(to_char(expected, 'FM999999990.####')) || ') — ใช้ "ปรับยอด" แทน';
  end if;
  if weighed_quantity > 0 then
    saved_movement := public.record_stock_movement(
      target_lot_id, case when destination_type = 'scrap' then 'scrap' else 'return' end,
      source_location_id, destination_location_id, weighed_quantity, reason, note, device,
      source_location.production_order_id);
    photo_owner := saved_movement.id;
  end if;
  loss := expected - weighed_quantity;
  if loss > 0 then
    saved_movement := public.record_stock_movement(
      target_lot_id, 'production_loss', source_location_id, null, loss, 'สูญเสียระหว่างผลิต',
      'ส่วนต่างตอนคืน (ระบบ ' || trim(to_char(expected, 'FM999999990.####')) || ' ชั่งได้ '
        || trim(to_char(weighed_quantity, 'FM999999990.####')) || ')',
      device, source_location.production_order_id);
    photo_owner := coalesce(photo_owner, saved_movement.id);
  end if;
  perform public.attach_files('stock_movement', photo_owner, photo_paths, target_lot.lot_kind = 'material', 'รูปตอนคืนของ');
  return loss;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) ปรับยอด
-- ---------------------------------------------------------------------

-- ใช้ภายใน: สร้าง movement ตามส่วนต่าง · ลดเพราะเสียหาย/หมดอายุ → ห้องของเสีย
create function public.apply_stock_adjustment(adjustment public.stock_adjustments, device text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  scrap_id uuid := public.default_location('scrap');
  reason_label text := case adjustment.reason_code
    when 'weighing_error' then 'ปรับยอด: ชั่งคลาดเคลื่อน'
    when 'damaged' then 'ปรับยอด: เสียหาย/หก'
    when 'expired_destroyed' then 'ปรับยอด: หมดอายุ ทำลาย'
    when 'found_extra' then 'ปรับยอด: พบของเกินจากนับ'
    else 'ปรับยอด: อื่น ๆ' end;
begin
  if adjustment.difference_quantity > 0 then
    perform public.record_stock_movement(adjustment.lot_id, 'adjust_in', null, adjustment.location_id,
      adjustment.difference_quantity, reason_label, adjustment.note, device, null, adjustment.id);
  elsif adjustment.reason_code in ('damaged', 'expired_destroyed') and scrap_id is not null
        and scrap_id <> adjustment.location_id then
    perform public.record_stock_movement(adjustment.lot_id, 'scrap', adjustment.location_id, scrap_id,
      -adjustment.difference_quantity, reason_label, adjustment.note, device, null, adjustment.id);
  else
    perform public.record_stock_movement(adjustment.lot_id, 'adjust_out', adjustment.location_id, null,
      -adjustment.difference_quantity, reason_label, adjustment.note, device, null, adjustment.id);
  end if;
end;
$$;
revoke all on function public.apply_stock_adjustment(public.stock_adjustments, text) from public, anon, authenticated;

create function public.request_stock_adjustment(
  target_lot_id uuid,
  target_location_id uuid,
  counted_quantity numeric,
  reason_code text,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.stock_adjustments
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  system_quantity numeric;
  difference numeric;
  percent numeric;
  threshold numeric;
  saved_adjustment public.stock_adjustments;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ปรับยอดได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปประกอบการปรับยอดอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  if counted_quantity is null or counted_quantity < 0 then
    raise exception 'กรอกยอดนับจริง' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id for update;
  if target_lot.id is null or not exists (select 1 from public.storage_locations where id = target_location_id) then
    raise exception 'ไม่พบ Lot หรือห้อง' using errcode = 'no_data_found';
  end if;
  system_quantity := public.lot_location_balance(target_lot_id, target_location_id);
  difference := counted_quantity - system_quantity;
  if difference = 0 then
    raise exception 'นับได้ตรงกับระบบ ไม่ต้องปรับยอด' using errcode = 'check_violation';
  end if;
  percent := case when system_quantity = 0 then 100 else round(abs(difference) / system_quantity * 100, 2) end;
  select adjustment_auto_approve_percent into threshold from public.inventory_settings;

  insert into public.stock_adjustments (
    lot_id, location_id, system_quantity, counted_quantity, difference_quantity, difference_percent,
    reason_code, note, status, request_device, created_by
  ) values (
    target_lot_id, target_location_id, system_quantity, request_stock_adjustment.counted_quantity, difference, percent,
    request_stock_adjustment.reason_code, nullif(btrim(note), ''),
    case when percent <= threshold then 'applied' else 'pending_approval' end,
    left(nullif(btrim(device), ''), 300), auth.uid()
  )
  returning * into saved_adjustment;
  perform public.attach_files('stock_adjustment', saved_adjustment.id, photo_paths, target_lot.lot_kind = 'material', 'รูปนับสต็อก');
  if saved_adjustment.status = 'applied' then
    perform public.apply_stock_adjustment(saved_adjustment, device);
  end if;
  return saved_adjustment;
end;
$$;

create function public.decide_stock_adjustment(
  target_adjustment_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.stock_adjustments
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_adjustment public.stock_adjustments;
  clean_note text := nullif(btrim(note), '');
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติปรับยอดได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_adjustment from public.stock_adjustments where id = target_adjustment_id for update;
  if saved_adjustment.id is null or saved_adjustment.status <> 'pending_approval' then
    raise exception 'คำขอนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  if saved_adjustment.created_by = auth.uid() then
    raise exception 'อนุมัติคำขอปรับยอดของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  update public.stock_adjustments
  set status = case when approve then 'applied' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note
  where id = target_adjustment_id
  returning * into saved_adjustment;
  if approve then
    perform public.apply_stock_adjustment(saved_adjustment, device);
  end if;
  return saved_adjustment;
end;
$$;

-- ---------------------------------------------------------------------
-- 6) FG ชั่วคราว
-- ---------------------------------------------------------------------
create function public.require_manual_fg_enabled()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not coalesce((select manual_fg_enabled from public.inventory_settings), false) then
    raise exception 'ปุ่ม FG ชั่วคราวถูกปิดแล้ว (ใช้หน้าแพ็ค/ใบส่งของ)' using errcode = 'check_violation';
  end if;
end;
$$;
revoke all on function public.require_manual_fg_enabled() from public, anon, authenticated;

-- ตัวอย่าง: SKU s0001 · 35 ลัง (ชั้น 3 = 1,200 ซอง/ลัง) · MO-2569-0004 · Batch B-004-2
--          → 42,000 ซอง · Lot FG-2611-004-02 (ลำดับที่ 2 ของ MO นี้ในเดือนนี้) · รอ QC FG
create function public.receive_fg_lot(
  target_sku_id uuid,
  packaging_level smallint,
  packaging_quantity numeric,
  production_order_id uuid default null,
  batch_reference text default null,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.lots
language plpgsql
security definer
set search_path = ''
as $$
declare
  units_per_level numeric;
  order_number text;
  order_sku uuid;
  lot_prefix text;
  fg_location uuid := public.default_location('fg');
  saved_lot public.lots;
begin
  perform public.require_manual_fg_enabled();
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'รับ FG ได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if packaging_quantity is null or packaging_quantity <= 0 then
    raise exception 'กรอกจำนวนมากกว่า 0' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปลัง/ป้ายอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  if fg_location is null then
    raise exception 'ยังไม่มีห้องคลัง FG' using errcode = 'check_violation';
  end if;
  units_per_level := public.sku_base_units_per_level(target_sku_id, packaging_level);
  if units_per_level is null then
    raise exception 'ตั้งหน่วยบรรจุของ SKU ให้ครบก่อน' using errcode = 'check_violation';
  end if;
  if receive_fg_lot.production_order_id is not null then
    select document_number, sku_id into order_number, order_sku
    from public.production_orders where id = receive_fg_lot.production_order_id;
    if order_sku is distinct from target_sku_id then
      raise exception 'ใบสั่งผลิตไม่ใช่ SKU นี้' using errcode = 'check_violation';
    end if;
  end if;
  -- FG-ปีเดือน-เลขใบสั่งผลิต 3 หลัก(ไม่มี = 000)-ลำดับ 2 หลัก
  lot_prefix := 'FG-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM') || '-'
    || coalesce(lpad(right(substring(order_number from '([0-9]+)$'), 3), 3, '0'), '000');
  insert into public.lots (lot_number, lot_kind, sku_id, production_order_id, batch_reference, notes, created_by)
  values (lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 2), 'fg', target_sku_id,
          receive_fg_lot.production_order_id, nullif(btrim(batch_reference), ''), nullif(btrim(note), ''), auth.uid())
  returning * into saved_lot;
  perform public.record_stock_movement(saved_lot.id, 'fg_receive', null, fg_location,
    packaging_quantity * units_per_level, 'รับ FG จากแพ็ค', note, device, receive_fg_lot.production_order_id);
  perform public.attach_files('lot', saved_lot.id, photo_paths, false, 'รูปลัง FG');
  return saved_lot;
end;
$$;

-- reason: customer ส่งลูกค้า · sample ตัวอย่าง · waste ของเสีย (เข้าห้องของเสีย/ทำลาย)
create function public.dispatch_fg(
  target_lot_id uuid,
  base_quantity numeric,
  reason text,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.stock_movements
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  source_location uuid;
  scrap_id uuid := public.default_location('scrap');
  saved_movement public.stock_movements;
begin
  perform public.require_manual_fg_enabled();
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ส่งออก FG ได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if reason not in ('customer', 'sample', 'waste') then
    raise exception 'เลือกเหตุผล: ส่งลูกค้า / ตัวอย่าง / ของเสีย' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id;
  if target_lot.id is null or target_lot.lot_kind <> 'fg' then
    raise exception 'ไม่พบ Lot FG' using errcode = 'no_data_found';
  end if;
  if reason <> 'waste' and target_lot.status <> 'released' then
    raise exception 'Lot นี้ยังไม่ผ่าน QC FG (ยังไม่พร้อมส่ง)' using errcode = 'check_violation';
  end if;
  select balance.location_id into source_location
  from public.v_lot_location_balances as balance
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg'
  where balance.lot_id = target_lot_id and balance.quantity > 0
  order by balance.quantity desc limit 1;
  if source_location is null then
    raise exception 'Lot นี้ไม่มียอดในคลัง FG' using errcode = 'check_violation';
  end if;
  saved_movement := public.record_stock_movement(
    target_lot_id, case when reason = 'waste' then 'scrap' else 'fg_dispatch' end, source_location,
    case when reason = 'waste' then scrap_id end, base_quantity,
    case reason when 'customer' then 'ส่งลูกค้า' when 'sample' then 'ตัวอย่าง' else 'ของเสีย' end,
    note, device, target_lot.production_order_id);
  perform public.attach_files('stock_movement', saved_movement.id, photo_paths, false, 'รูปส่งออก FG');
  return saved_movement;
end;
$$;

-- counts = [{ "sku_id": uuid, "counted_base_units": 90000 }] · ตรงทุก SKU → บันทึกยืนยัน · ไม่ตรง → error (ให้ปรับยอดก่อน)
create function public.confirm_fg_count(counts jsonb, note text default null, device text default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  entry jsonb;
  system_units numeric;
  counted numeric;
  sku_code text;
  confirmed integer := 0;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ยืนยันยอด FG ได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if jsonb_typeof(counts) <> 'array' or jsonb_array_length(counts) = 0 then
    raise exception 'ไม่มีรายการนับ' using errcode = 'check_violation';
  end if;
  for entry in select value from jsonb_array_elements(counts) loop
    counted := (entry ->> 'counted_base_units')::numeric;
    select code into sku_code from public.skus where id = (entry ->> 'sku_id')::uuid;
    if sku_code is null or counted is null then
      raise exception 'ข้อมูลนับไม่ครบ' using errcode = 'check_violation';
    end if;
    select coalesce(sum(balance.quantity), 0) into system_units
    from public.v_lot_location_balances as balance
    join public.lots as lot on lot.id = balance.lot_id and lot.sku_id = (entry ->> 'sku_id')::uuid
    join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg';
    if system_units <> counted then
      raise exception using errcode = 'check_violation',
        message = sku_code || ' นับไม่ตรงระบบ (ระบบ ' || trim(to_char(system_units, 'FM999999990.##')) || ' นับ '
          || trim(to_char(counted, 'FM999999990.##')) || ') — บันทึกปรับยอดก่อน';
    end if;
    insert into public.fg_stock_confirmations (sku_id, system_base_units, counted_base_units, note, device, created_by)
    values ((entry ->> 'sku_id')::uuid, system_units, counted, nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid());
    confirmed := confirmed + 1;
  end loop;
  return confirmed;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.transfer_stock(uuid, uuid, uuid, numeric, text, text, text[], text)',
    'public.return_from_wip(uuid, uuid, uuid, numeric, text, text, text[], text)',
    'public.request_stock_adjustment(uuid, uuid, numeric, text, text, text[], text)',
    'public.decide_stock_adjustment(uuid, boolean, text, text)',
    'public.receive_fg_lot(uuid, smallint, numeric, uuid, text, text, text[], text)',
    'public.dispatch_fg(uuid, numeric, text, text, text[], text)',
    'public.confirm_fg_count(jsonb, text, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 7) Views
-- ---------------------------------------------------------------------
create view public.v_stock_adjustments
with (security_invoker = true)
as
select
  adjustment.*,
  lot.lot_number,
  lot.lot_kind,
  material.code as material_code,
  material.stock_unit,
  sku.code as sku_code,
  location.code as location_code,
  coalesce(nullif(requester.nickname, ''), requester.full_name) as requested_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as decided_by_name
from public.stock_adjustments as adjustment
join public.lots as lot on lot.id = adjustment.lot_id
join public.storage_locations as location on location.id = adjustment.location_id
left join public.materials as material on material.id = lot.material_id
left join public.skus as sku on sku.id = lot.sku_id
left join public.profiles as requester on requester.id = adjustment.created_by
left join public.profiles as decider on decider.id = adjustment.decided_by;
comment on view public.v_stock_adjustments is 'ปรับยอด/คำขอปรับยอด พร้อม Lot ห้อง ผู้ขอ ผู้อนุมัติ';

-- สรุป FG ต่อ SKU วันนี้ (เวลาไทย): ยกมา (ก่อน 00:00 วันนี้) + เข้า − ออก = คงเหลือ · แยกพร้อมส่ง/รอ QC
-- เข้า/ออก = movement ที่ข้ามขอบคลัง FG (ย้ายระหว่างห้อง FG ไม่นับ)
-- ตัวอย่าง: ยกมา 40 ลัง · เข้า 35 · ออก 0 → คงเหลือ 75 ลัง (ลังละ 1,200 ซอง = 90,000 ซอง)
create view public.v_fg_stock_summary
with (security_invoker = true)
as
with day_start as (
  select (date_trunc('day', now() at time zone 'Asia/Bangkok') at time zone 'Asia/Bangkok') as started_at
),
fg_flows as (
  select
    lot.sku_id,
    movement.created_at,
    case
      when to_location.location_type = 'fg' and coalesce(from_location.location_type, '') <> 'fg' then movement.quantity
      when from_location.location_type = 'fg' and coalesce(to_location.location_type, '') <> 'fg' then -movement.quantity
      else 0
    end as signed_quantity
  from public.stock_movements as movement
  join public.lots as lot on lot.id = movement.lot_id and lot.lot_kind = 'fg'
  left join public.storage_locations as from_location on from_location.id = movement.from_location_id
  left join public.storage_locations as to_location on to_location.id = movement.to_location_id
),
daily as (
  select
    flow.sku_id,
    sum(flow.signed_quantity) filter (where flow.created_at < day_start.started_at) as opening_quantity,
    sum(flow.signed_quantity) filter (where flow.created_at >= day_start.started_at and flow.signed_quantity > 0) as in_today,
    -sum(flow.signed_quantity) filter (where flow.created_at >= day_start.started_at and flow.signed_quantity < 0) as out_today
  from fg_flows as flow, day_start
  group by flow.sku_id
),
current_stock as (
  select
    lot.sku_id,
    sum(balance.quantity) as current_quantity,
    sum(balance.quantity) filter (where lot.status = 'released') as ready_quantity,
    sum(balance.quantity) filter (where lot.status = 'hold') as hold_quantity,
    count(distinct lot.id) as lot_count
  from public.v_lot_location_balances as balance
  join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'fg'
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg'
  group by lot.sku_id
)
select
  sku.id as sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  customer.name as customer_name,
  coalesce(daily.opening_quantity, 0) as opening_quantity,
  coalesce(daily.in_today, 0) as in_today,
  coalesce(daily.out_today, 0) as out_today,
  coalesce(current_stock.current_quantity, 0) as current_quantity,
  coalesce(current_stock.ready_quantity, 0) as ready_quantity,
  coalesce(current_stock.hold_quantity, 0) as hold_quantity,
  coalesce(current_stock.lot_count, 0) as lot_count,
  (select max(confirmation.created_at) from public.fg_stock_confirmations as confirmation
    where confirmation.sku_id = sku.id) as last_confirmed_at
from public.skus as sku
join daily on daily.sku_id = sku.id
left join current_stock on current_stock.sku_id = sku.id
left join public.customers as customer on customer.id = sku.customer_id;
comment on view public.v_fg_stock_summary is 'สรุป FG วันนี้ต่อ SKU: ยกมา + เข้า − ออก = คงเหลือ (หน่วยเล็กสุด) จาก movements ของคลัง FG';

create view public.v_fg_stock_confirmations
with (security_invoker = true)
as
select
  confirmation.*,
  sku.code as sku_code,
  sku.name as sku_name,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as confirmed_by_name
from public.fg_stock_confirmations as confirmation
join public.skus as sku on sku.id = confirmation.sku_id
left join public.profiles as actor on actor.id = confirmation.created_by;
comment on view public.v_fg_stock_confirmations is 'ประวัติยืนยันยอด FG สิ้นวัน';

revoke all on public.v_stock_adjustments, public.v_fg_stock_summary, public.v_fg_stock_confirmations from anon, public;
grant select on public.v_stock_adjustments, public.v_fg_stock_summary, public.v_fg_stock_confirmations to authenticated;
