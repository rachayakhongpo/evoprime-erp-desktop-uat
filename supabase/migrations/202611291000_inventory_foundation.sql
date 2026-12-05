-- =====================================================================
-- Migration 13: รากฐานคลัง — ห้องคลัง · ตั้งค่าคลัง · รูปแนบ · Lot · stock_movements · ยอดสต็อก (เฟส 2 ชุด A)
-- ทำอะไร:
--   storage_locations (เดิม)   เพิ่มชนิด "ของเสีย/ทำลาย" (scrap) + ผูกห้อง WIP กับใบสั่งผลิต
--                              + ห้องเริ่มต้น "กักกัน QC" (QC-HOLD) และ "ของเสีย/ทำลาย" (SCRAP)
--   materials (เดิม)           เพิ่ม "จุดสั่งซื้อ" (reorder_point) — ค่าตั้ง ไม่ใช่ยอดคงเหลือ
--   inventory_settings         ตั้งค่าคลัง 1 แถว: เกณฑ์ปรับยอดที่คลังทำเองได้ 2% · ใกล้หมดอายุ 60 วัน · ปุ่ม FG ชั่วคราว
--   attachments + bucket       รูปแนบทุกจุด (ใบส่งของ COA ถุง/ป้าย Lot ผล QC ปรับยอด) เก็บใน Supabase Storage
--   lots                       Lot วัตถุดิบ M-0017-2611-004 / Lot FG FG-2611-004-01 + สถานะ QC (hold/released/rejected)
--   stock_movements            ทุกการเคลื่อนไหวเป็นแถว: Lot · ห้องต้นทาง → ปลายทาง · จำนวน · เหตุผล · ผู้ทำ · เวลา · อุปกรณ์
--   view ยอด                   v_lot_location_balances · v_stock_lots · v_material_stock · v_stock_movements
--                              + แก้ v_material_shortages ให้หักสต็อกที่ใช้ได้จริง และนับ PO เฉพาะส่วนที่ยังไม่ได้รับ
-- กติกาสำคัญ (CLAUDE.md ข้อ 2):
--   - ไม่มี field ยอดคงเหลือที่ไหนเลย ยอดทุกชนิด = Σ เข้า − Σ ออก จาก stock_movements
--     ตัวอย่าง: รับ 600 kg เข้ากักกัน → QC ผ่าน ย้าย 600 กักกัน→คลังหลัก → เบิก 150 คลังหลัก→WIP
--               ยอดคลังหลัก = 600 − 150 = 450 kg · กักกัน = 600 − 600 = 0 · WIP = 150
--   - movement แก้/ลบไม่ได้ (ผิดให้บันทึกปรับยอดเป็นแถวใหม่) · เขียนผ่านฟังก์ชันฐานข้อมูลเท่านั้น
--   - ยอดห้องไหนติดลบไม่ได้: ฟังก์ชันล็อก Lot แล้วตรวจยอดก่อนบันทึกทุกครั้ง (กันสองคนเบิกพร้อมกัน)
--   - รูปที่อาจเห็นชื่อสารจริง (ถุง ใบส่งของ COA) อยู่โฟลเดอร์ restricted/ เห็นเฉพาะตำแหน่งที่เห็นชื่อสาร (11.2)
-- Rollback: supabase/rollbacks/202611291000_inventory_foundation.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ห้องคลัง: ชนิดของเสีย + WIP ผูกใบสั่งผลิต + ห้องเริ่มต้น
--   main คลังหลัก · quarantine กักกัน QC · wip WIP · awaiting_packing รอแพ็ค · fg คลัง FG · scrap ของเสีย/ทำลาย
-- ---------------------------------------------------------------------
alter table public.storage_locations drop constraint storage_locations_location_type_check;
alter table public.storage_locations add constraint storage_locations_location_type_check
  check (location_type in ('main', 'wip', 'awaiting_packing', 'fg', 'quarantine', 'scrap'));
alter table public.storage_locations
  add column production_order_id uuid references public.production_orders (id);
comment on column public.storage_locations.production_order_id is 'ห้อง WIP ของใบสั่งผลิตใบไหน (สร้างต่อใบสั่งผลิต ad hoc)';

insert into public.storage_locations (code, name, location_type, sort_order) values
  ('QC-HOLD', 'กักกัน QC',       'quarantine', 2),
  ('SCRAP',   'ของเสีย/ทำลาย',  'scrap',      9)
on conflict (code) do nothing;

-- ---------------------------------------------------------------------
-- 2) จุดสั่งซื้อของสาร (ต่ำกว่านี้ = เตือน) — ตัวอย่าง: M-0042 จุดสั่ง 200 kg · ใช้ได้ 180 → "ต่ำกว่าจุดสั่ง"
-- ---------------------------------------------------------------------
alter table public.materials
  add column reorder_point numeric(14, 4) check (reorder_point >= 0);
comment on column public.materials.reorder_point is 'จุดสั่งซื้อ (หน่วยสต็อก) — ยอดใช้ได้ต่ำกว่านี้ระบบเตือน · ว่าง = ไม่เตือน';

-- ---------------------------------------------------------------------
-- 3) ตั้งค่าคลัง (1 แถวเท่านั้น) — แก้ได้เฉพาะผู้บริหาร
-- ---------------------------------------------------------------------
create table public.inventory_settings (
  id uuid primary key default gen_random_uuid(),
  singleton boolean not null default true unique check (singleton),   -- มีได้แถวเดียว
  -- ปรับยอด: ส่วนต่าง ≤ ค่านี้ (%) คลังบันทึกเองได้ · เกิน = ผู้จัดการ/ผู้บริหารอนุมัติ
  -- ตัวอย่าง: ระบบ 42.0 kg นับได้ 40.5 → ต่าง 1.5 = 3.57% > 2% → ต้องอนุมัติ
  adjustment_auto_approve_percent numeric(5, 2) not null default 2
    check (adjustment_auto_approve_percent between 0 and 100),
  near_expiry_days integer not null default 60 check (near_expiry_days between 0 and 3650),
  -- ปุ่ม "รับ FG จากแพ็ค" / "ส่งออก FG" ชั่วคราว (ปิดเมื่อหน้าแพ็ค/ใบส่งของเฟส 3 มา)
  manual_fg_enabled boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.inventory_settings is 'ตั้งค่าคลัง (แถวเดียว): เกณฑ์ปรับยอด % · วันใกล้หมดอายุ · เปิด/ปิดปุ่ม FG ชั่วคราว';
insert into public.inventory_settings default values;

-- ---------------------------------------------------------------------
-- 4) รูปแนบ — ไฟล์อยู่ Storage bucket "erp-attachments" · ตารางนี้บอกว่าไฟล์ไหนเป็นของเอกสารอะไร
--   storage_path ขึ้นต้น restricted/ = อาจเห็นชื่อสารจริง (เห็นเฉพาะตำแหน่งที่เห็นชื่อสาร) · general/ = ทุกคนเห็น
--   ตัวอย่าง: restricted/lot/2026-11/9f1c….jpg (รูปถุง Whey) · general/fg_lot/2026-11/1a2b….jpg (รูปลัง FG)
-- ---------------------------------------------------------------------
create table public.attachments (
  id uuid primary key default gen_random_uuid(),
  entity_type text not null check (entity_type in (
    'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count'
  )),
  entity_id uuid not null,
  storage_path text not null unique check (storage_path ~ '^(restricted|general)/[a-z_]+/[0-9]{4}-[0-9]{2}/[A-Za-z0-9._-]+$'),
  is_restricted boolean generated always as (storage_path like 'restricted/%') stored,
  caption text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.attachments is 'รูปแนบ (ไฟล์ใน Storage bucket erp-attachments) — restricted/ เห็นเฉพาะผู้เห็นชื่อสารจริง';
create index attachments_entity_idx on public.attachments (entity_type, entity_id);

-- ใช้ภายในฟังก์ชันอื่น: แนบรูปหลายไฟล์ · ตรวจว่ารูปของสารอยู่โฟลเดอร์ restricted/
-- ตัวอย่าง: attach_files('lot', lot_id, array['restricted/lot/2026-11/a.jpg'], true, 'ถุง/ป้าย')
create function public.attach_files(
  target_entity_type text,
  target_entity_id uuid,
  paths text[],
  restricted boolean,
  caption text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  file_path text;
  attached integer := 0;
begin
  foreach file_path in array coalesce(paths, '{}') loop
    if restricted and file_path not like 'restricted/%' then
      raise exception 'รูปที่เกี่ยวกับสารต้องอยู่โฟลเดอร์ restricted/ (%)', file_path using errcode = 'check_violation';
    end if;
    insert into public.attachments (entity_type, entity_id, storage_path, caption, created_by)
    values (target_entity_type, target_entity_id, file_path, attach_files.caption, auth.uid());
    attached := attached + 1;
  end loop;
  return attached;
end;
$$;
revoke all on function public.attach_files(text, uuid, text[], boolean, text) from public, anon, authenticated;

-- Storage bucket + สิทธิ์ไฟล์ (บน Supabase จริงเท่านั้น — ฐานข้อมูลเทสต์ไม่มี schema storage)
-- อัปโหลด: พนักงานที่ใช้งานได้ · อ่าน: general/ ทุกคน, restricted/ เฉพาะผู้เห็นชื่อสาร · แก้/ลบไฟล์: ไม่มีใครทำได้จากหน้าเว็บ
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('erp-attachments', 'erp-attachments', false, 10485760, array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
    on conflict (id) do nothing;
    execute $policy$
      create policy erp_attachments_insert on storage.objects for insert to authenticated
      with check (bucket_id = 'erp-attachments' and public.is_active_staff()
                  and (storage.foldername(name))[1] in ('restricted', 'general'))
    $policy$;
    execute $policy$
      create policy erp_attachments_select on storage.objects for select to authenticated
      using (bucket_id = 'erp-attachments' and public.is_active_staff()
             and ((storage.foldername(name))[1] = 'general' or public.can_see_material_names()))
    $policy$;
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) Lot
--   lot_kind material: วัตถุดิบ/บรรจุภัณฑ์ (จำนวนเป็นหน่วยสต็อกของสาร เช่น kg, pcs)
--   lot_kind fg:       สินค้าสำเร็จรูป (จำนวนเป็นหน่วยเล็กสุดของ SKU = ซอง แสดงเป็นลัง+ซองที่หน้าจอ)
--   status hold = รอ QC (ยังเบิก/ส่งไม่ได้) · released = ผ่าน QC (ใช้ได้/พร้อมส่ง) · rejected = ไม่ผ่าน (ค้างกักกัน)
--   *สถานะคือผล QC ไม่ใช่ยอด — Lot ที่ใช้หมดแล้วดูจากยอด = 0
-- ---------------------------------------------------------------------
create table public.lot_number_counters (
  prefix text primary key,          -- เช่น 'M-0017-2611' หรือ 'FG-2611-004'
  last_number integer not null default 0 check (last_number >= 0),
  updated_at timestamptz not null default now()
);
comment on table public.lot_number_counters is 'ตัวนับเลข Lot ต่อ prefix (ระบบใช้ภายใน ไม่ใช่ยอดสต็อก)';

-- ตัวอย่าง: next_lot_sequence('M-0017-2611', 3) ครั้งที่ 4 ของเดือน → '004'
create function public.next_lot_sequence(lot_prefix text, digits integer)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  running_number integer;
begin
  insert into public.lot_number_counters (prefix, last_number) values (lot_prefix, 1)
  on conflict (prefix) do update set last_number = public.lot_number_counters.last_number + 1, updated_at = now()
  returning last_number into running_number;
  return case when length(running_number::text) < digits then lpad(running_number::text, digits, '0')
              else running_number::text end;
end;
$$;
revoke all on function public.next_lot_sequence(text, integer) from public, anon, authenticated;

create table public.lots (
  id uuid primary key default gen_random_uuid(),
  lot_number text not null unique,
  lot_kind text not null check (lot_kind in ('material', 'fg')),
  material_id uuid references public.materials (id),
  sku_id uuid references public.skus (id),
  status text not null default 'hold' check (status in ('hold', 'released', 'rejected')),
  -- รับจาก PO (วัตถุดิบ)
  purchase_order_item_id uuid references public.purchase_order_items (id),
  goods_receipt_id uuid,                                   -- FK เพิ่มใน migration ถัดไป
  supplier_lot_number text,
  container_count integer check (container_count >= 0),    -- จำนวนถุง/ภาชนะ
  expiry_date date,
  -- FG: ผูก Batch/ใบสั่งผลิต (ย้อนรอยถึง Lot วัตถุดิบในเฟส 3)
  production_order_id uuid references public.production_orders (id),
  batch_reference text,
  received_at timestamptz not null default now(),
  status_changed_at timestamptz,
  status_changed_by uuid,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check ((lot_kind = 'material' and material_id is not null and sku_id is null)
      or (lot_kind = 'fg' and sku_id is not null and material_id is null))
);
comment on table public.lots is 'Lot วัตถุดิบ (M-0017-2611-004) และ Lot FG (FG-2611-004-01) — ยอดคงเหลือดู v_lot_location_balances';
comment on column public.lots.status is 'hold = รอ QC · released = ผ่าน QC ใช้ได้/พร้อมส่ง · rejected = ไม่ผ่าน (ค้างกักกัน)';
create index lots_material_idx on public.lots (material_id);
create index lots_sku_idx on public.lots (sku_id);
create index lots_status_idx on public.lots (status);
create index lots_received_idx on public.lots (received_at);

-- ---------------------------------------------------------------------
-- 6) stock_movements — ทุกการเคลื่อนไหว (Blueprint 7) · from = ห้องต้นทาง (ว่าง = เข้ามาจากนอกโรงงาน/ปรับเพิ่ม)
--                                                       to   = ห้องปลายทาง (ว่าง = ออกจากโรงงาน/ปรับลด/สูญเสีย)
--   receive            ว่าง → กักกัน QC           รับของจาก PO
--   qc_release         กักกัน → คลังหลัก          QC ผ่าน
--   return_to_supplier กักกัน → ว่าง              QC ไม่ผ่าน ส่งคืน Supplier
--   transfer           ห้อง → ห้อง                ย้ายห้อง
--   issue              คลังหลัก → WIP             จ่ายตามใบเบิก (ชุด B)
--   return             WIP → คลังหลัก/WIP         คืนของเหลือ (Lot เดิม)
--   production_loss    WIP → ว่าง                 ส่วนต่างตอนคืน = สูญเสียระหว่างผลิตของ Batch
--   adjust_in / adjust_out                        ปรับยอดจากการนับ
--   scrap              ห้อง → ของเสีย/ทำลาย
--   fg_receive         ว่าง → คลัง FG             รับ FG จากแพ็ค
--   fg_dispatch        คลัง FG → ว่าง             ส่งลูกค้า/ตัวอย่าง
-- ---------------------------------------------------------------------
create table public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null references public.lots (id),
  movement_type text not null check (movement_type in (
    'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
    'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch'
  )),
  from_location_id uuid references public.storage_locations (id),
  to_location_id uuid references public.storage_locations (id),
  quantity numeric(14, 4) not null check (quantity > 0),
  reason text,
  note text,
  production_order_id uuid references public.production_orders (id),
  stock_adjustment_id uuid,                               -- FK เพิ่มใน migration ถัดไป
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (from_location_id is not null or to_location_id is not null),
  check (from_location_id is distinct from to_location_id)
);
comment on table public.stock_movements is 'การเคลื่อนไหวสต็อกทุกชนิด (แถวต่อแถว แก้/ลบไม่ได้) — ยอดทุกชนิดคำนวณจากตารางนี้';
create index stock_movements_lot_idx on public.stock_movements (lot_id, created_at);
create index stock_movements_from_idx on public.stock_movements (from_location_id);
create index stock_movements_to_idx on public.stock_movements (to_location_id);
create index stock_movements_created_idx on public.stock_movements (created_at);

-- movement แก้/ลบไม่ได้ (ผิดให้ปรับยอดเป็นแถวใหม่ — ย้อนดูได้ตลอด)
create function public.protect_stock_movements()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'รายการเคลื่อนไหวสต็อกแก้/ลบไม่ได้ — ให้บันทึกปรับยอดเป็นรายการใหม่' using errcode = 'check_violation';
end;
$$;
create trigger stock_movements_protect
  before update or delete on public.stock_movements
  for each row execute function public.protect_stock_movements();

-- ยอดของ Lot ในห้องหนึ่ง (ใช้ในฟังก์ชัน) ตัวอย่าง: เข้า 600 ออก 150 → 450
create function public.lot_location_balance(target_lot_id uuid, target_location_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(case when movement.to_location_id = target_location_id then movement.quantity else 0 end), 0)
       - coalesce(sum(case when movement.from_location_id = target_location_id then movement.quantity else 0 end), 0)
  from public.stock_movements as movement
  where movement.lot_id = target_lot_id
    and (movement.to_location_id = target_location_id or movement.from_location_id = target_location_id)
$$;
revoke all on function public.lot_location_balance(uuid, uuid) from public, anon;
grant execute on function public.lot_location_balance(uuid, uuid) to authenticated;

-- บันทึก movement 1 แถว (ใช้ภายในฟังก์ชันอื่นเท่านั้น): ล็อก Lot → ตรวจยอดต้นทางพอ → เพิ่มแถว
-- ตัวอย่าง: ต้นทางมี 7.8 kg ขอย้าย 8 → error "ยอดไม่พอ"
create function public.record_stock_movement(
  target_lot_id uuid,
  target_movement_type text,
  source_location_id uuid,
  destination_location_id uuid,
  moved_quantity numeric,
  movement_reason text default null,
  movement_note text default null,
  movement_device text default null,
  related_production_order_id uuid default null,
  related_adjustment_id uuid default null
)
returns public.stock_movements
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_movement public.stock_movements;
  available numeric;
begin
  if moved_quantity is null or moved_quantity <= 0 then
    raise exception 'จำนวนต้องมากกว่า 0' using errcode = 'check_violation';
  end if;
  perform 1 from public.lots where id = target_lot_id for update;
  if not found then
    raise exception 'ไม่พบ Lot' using errcode = 'no_data_found';
  end if;
  if source_location_id is not null then
    available := public.lot_location_balance(target_lot_id, source_location_id);
    if available < moved_quantity then
      raise exception using errcode = 'check_violation',
        message = 'ยอดในห้องต้นทางไม่พอ (มี ' || trim(to_char(available, 'FM999999990.####')) || ' ต้องการ '
          || trim(to_char(moved_quantity, 'FM999999990.####')) || ')';
    end if;
  end if;
  insert into public.stock_movements (
    lot_id, movement_type, from_location_id, to_location_id, quantity, reason, note, device,
    production_order_id, stock_adjustment_id, created_by
  ) values (
    target_lot_id, target_movement_type, source_location_id, destination_location_id, moved_quantity,
    nullif(btrim(movement_reason), ''), nullif(btrim(movement_note), ''), left(nullif(btrim(movement_device), ''), 300),
    related_production_order_id, related_adjustment_id, auth.uid()
  )
  returning * into saved_movement;
  return saved_movement;
end;
$$;
revoke all on function public.record_stock_movement(uuid, text, uuid, uuid, numeric, text, text, text, uuid, uuid)
  from public, anon, authenticated;

-- ห้องแรกของชนิดที่กำหนด (ใช้ภายใน) ตัวอย่าง: default_location('quarantine') → QC-HOLD
create function public.default_location(target_location_type text)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select id from public.storage_locations
  where location_type = target_location_type and is_active
  order by sort_order, code
  limit 1
$$;
revoke all on function public.default_location(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- audit + RLS (อ่าน: พนักงาน · เขียน: ผ่านฟังก์ชันเท่านั้น ยกเว้นตั้งค่าคลัง = ผู้บริหารแก้ได้)
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array['inventory_settings', 'attachments', 'lots', 'stock_movements'] loop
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
  end loop;
end;
$$;
alter table public.lot_number_counters enable row level security;
revoke all on public.lot_number_counters from anon, authenticated;

create policy inventory_settings_select on public.inventory_settings
  for select to authenticated using (public.is_active_staff());
create policy inventory_settings_update on public.inventory_settings
  for update to authenticated using (public.has_position('executive')) with check (public.has_position('executive'));
create policy attachments_select on public.attachments
  for select to authenticated using (public.is_active_staff() and (not is_restricted or public.can_see_material_names()));
create policy lots_select on public.lots
  for select to authenticated using (public.is_active_staff());
create policy stock_movements_select on public.stock_movements
  for select to authenticated using (public.is_active_staff());

-- ---------------------------------------------------------------------
-- 7) Views ยอดสต็อก (security_invoker: ชื่อสาร/Supplier ตาม RLS ของผู้เรียก)
-- ---------------------------------------------------------------------

-- ยอดต่อ Lot ต่อห้อง (แสดงเฉพาะที่ไม่เป็น 0)
create view public.v_lot_location_balances
with (security_invoker = true)
as
select lot_id, location_id, sum(quantity) as quantity
from (
  select movement.lot_id, movement.to_location_id as location_id, movement.quantity
  from public.stock_movements as movement where movement.to_location_id is not null
  union all
  select movement.lot_id, movement.from_location_id, -movement.quantity
  from public.stock_movements as movement where movement.from_location_id is not null
) as flows
group by lot_id, location_id
having sum(quantity) <> 0;
comment on view public.v_lot_location_balances is 'ยอดคงเหลือต่อ Lot ต่อห้อง = Σ เข้า − Σ ออก จาก stock_movements';

-- ราย Lot ในแต่ละห้อง (หน้าสต็อก) · fifo_rank = ลำดับเบิกในคลังหลัก (รับก่อน → ใช้ก่อน, วันรับเท่ากันดูวันหมดอายุ)
create view public.v_stock_lots
with (security_invoker = true)
as
select
  lot.id as lot_id,
  lot.lot_number,
  lot.lot_kind,
  lot.status,
  lot.material_id,
  material.code as material_code,
  secret.name as material_name,
  material.category_code,
  material.stock_unit,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  balance.location_id,
  location.code as location_code,
  location.name as location_name,
  location.location_type,
  balance.quantity,
  lot.expiry_date,
  lot.received_at,
  lot.supplier_lot_number,
  lot.container_count,
  supplier.name as supplier_name,
  purchase_order.document_number as purchase_order_number,
  lot.production_order_id,
  production_order.document_number as production_order_number,
  lot.batch_reference,
  case when location.location_type = 'main' and lot.status = 'released' then
    row_number() over (
      partition by lot.material_id, location.location_type, lot.status
      order by lot.received_at, lot.expiry_date nulls last, lot.lot_number)
  end as fifo_rank
from public.v_lot_location_balances as balance
join public.lots as lot on lot.id = balance.lot_id
join public.storage_locations as location on location.id = balance.location_id
left join public.materials as material on material.id = lot.material_id
left join public.material_secrets as secret on secret.material_id = lot.material_id
left join public.skus as sku on sku.id = lot.sku_id
left join public.purchase_order_items as order_item on order_item.id = lot.purchase_order_item_id
left join public.purchase_orders as purchase_order on purchase_order.id = order_item.purchase_order_id
left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
left join public.production_orders as production_order on production_order.id = lot.production_order_id;
comment on view public.v_stock_lots is 'ราย Lot ต่อห้องที่ยังมียอด + FIFO — ชื่อสาร/Supplier เป็น null ถ้าไม่มีสิทธิ์';

-- สรุปต่อสาร: ใช้ได้ (คลังหลัก ผ่าน QC) − กันไว้ (แผนจอง + ใบสั่งผลิตที่ยังไม่ผลิต) = ว่าง
-- ตัวอย่าง (mockup 11): M-0017 ใช้ได้ 1,148.5 · กันไว้ 734.4 → ว่าง 414.1 kg · M-0042 ใช้ได้ 180 · กันไว้ 244.8 → ขาด 64.8
create view public.v_material_stock
with (security_invoker = true)
as
with per_material as (
  select
    lot.material_id,
    sum(case when location.location_type = 'main' and lot.status = 'released' then balance.quantity else 0 end) as available_quantity,
    sum(case when location.location_type = 'quarantine' then balance.quantity else 0 end) as quarantine_quantity,
    sum(case when location.location_type = 'wip' then balance.quantity else 0 end) as wip_quantity,
    count(distinct lot.id) filter (where location.location_type <> 'scrap') as lot_count,
    min(lot.expiry_date) filter (where location.location_type = 'main' and lot.status = 'released') as nearest_expiry_date,
    max(lot.received_at) as last_received_at
  from public.v_lot_location_balances as balance
  join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'material'
  join public.storage_locations as location on location.id = balance.location_id
  group by lot.material_id
)
select
  material.id as material_id,
  material.code as material_code,
  secret.name as material_name,
  material.category_code,
  material.stock_unit,
  material.reorder_point,
  coalesce(stock.available_quantity, 0) as available_quantity,
  coalesce(stock.quarantine_quantity, 0) as quarantine_quantity,
  coalesce(stock.wip_quantity, 0) as wip_quantity,
  coalesce(requirement.total_committed_quantity, 0) as committed_quantity,
  coalesce(stock.available_quantity, 0) - coalesce(requirement.total_committed_quantity, 0) as free_quantity,
  coalesce(stock.lot_count, 0) as lot_count,
  stock.nearest_expiry_date,
  stock.last_received_at,
  material.reorder_point is not null and coalesce(stock.available_quantity, 0) < material.reorder_point as is_below_reorder,
  stock.nearest_expiry_date is not null
    and stock.nearest_expiry_date <= (now() at time zone 'Asia/Bangkok')::date
      + (select settings.near_expiry_days from public.inventory_settings as settings) as is_near_expiry
from public.materials as material
left join public.material_secrets as secret on secret.material_id = material.id
left join per_material as stock on stock.material_id = material.id
left join public.v_material_planning_requirements as requirement on requirement.material_id = material.id
where material.is_active or stock.material_id is not null;
comment on view public.v_material_stock is 'ยอดต่อสาร: ใช้ได้ − กันไว้ = ว่าง · กักกัน · WIP · เตือนจุดสั่ง/ใกล้หมดอายุ (คำนวณสดจาก movements)';

-- ประวัติเข้า-ออก (ต่อ Lot / ต่อห้อง)
create view public.v_stock_movements
with (security_invoker = true)
as
select
  movement.id,
  movement.lot_id,
  lot.lot_number,
  lot.lot_kind,
  lot.material_id,
  lot.sku_id,
  movement.movement_type,
  movement.from_location_id,
  from_location.code as from_location_code,
  movement.to_location_id,
  to_location.code as to_location_code,
  movement.quantity,
  movement.reason,
  movement.note,
  movement.production_order_id,
  movement.stock_adjustment_id,
  movement.device,
  movement.created_at,
  movement.created_by,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as created_by_name
from public.stock_movements as movement
join public.lots as lot on lot.id = movement.lot_id
left join public.storage_locations as from_location on from_location.id = movement.from_location_id
left join public.storage_locations as to_location on to_location.id = movement.to_location_id
left join public.profiles as actor on actor.id = movement.created_by;
comment on view public.v_stock_movements is 'ประวัติเข้า-ออก พร้อมรหัสห้องและชื่อผู้ทำ';

-- สารที่ขาด (แทนของชุด 4): หักสต็อกใช้ได้จริง · PO นับเฉพาะส่วนที่ยังไม่ได้รับ
-- ตัวอย่าง: กันไว้ 734.4 · ใช้ได้ 300 · PO ค้างรับ 300 · ขอซื้อ 100 → ขาด 34.4 kg
create or replace view public.v_material_shortages
with (security_invoker = true)
as
with received as (
  select lot.purchase_order_item_id, sum(movement.quantity) as quantity
  from public.stock_movements as movement
  join public.lots as lot on lot.id = movement.lot_id
  where movement.movement_type = 'receive' and lot.purchase_order_item_id is not null
  group by lot.purchase_order_item_id
),
on_order as (
  select item.material_id, sum(greatest(item.quantity - coalesce(received.quantity, 0), 0)) as quantity
  from public.purchase_order_items as item
  join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
  left join received on received.purchase_order_item_id = item.id
  where purchase_order.status in ('draft', 'pending_approval', 'approved')
  group by item.material_id
),
requested as (
  select item.material_id, sum(item.quantity) as quantity
  from public.purchase_request_items as item
  join public.purchase_requests as request on request.id = item.purchase_request_id
  where request.status = 'open'
  group by item.material_id
),
available as (
  select lot.material_id, sum(balance.quantity) as quantity
  from public.v_lot_location_balances as balance
  join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'material' and lot.status = 'released'
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'main'
  group by lot.material_id
)
select
  requirement.material_id,
  requirement.material_code,
  requirement.stock_unit,
  requirement.total_committed_quantity,
  coalesce(on_order.quantity, 0) as on_order_quantity,
  coalesce(requested.quantity, 0) as requested_quantity,
  greatest(requirement.total_committed_quantity - coalesce(available.quantity, 0)
    - coalesce(on_order.quantity, 0) - coalesce(requested.quantity, 0), 0) as shortage_quantity,
  requirement.earliest_needed_by,
  coalesce(available.quantity, 0) as available_quantity
from public.v_material_planning_requirements as requirement
left join on_order on on_order.material_id = requirement.material_id
left join requested on requested.material_id = requirement.material_id
left join available on available.material_id = requirement.material_id;
comment on view public.v_material_shortages is 'สารที่ขาด = กันไว้ − ใช้ได้ในคลังหลัก − PO ค้างรับ − ขอซื้อแล้ว';

revoke all on public.v_lot_location_balances, public.v_stock_lots, public.v_material_stock, public.v_stock_movements
  from anon, public;
grant select on public.v_lot_location_balances, public.v_stock_lots, public.v_material_stock, public.v_stock_movements
  to authenticated;
