-- =====================================================================
-- MIGRATIONS-05 — ชุดที่ 5: Lot · stock movements · รับของเข้า · QC รับเข้า · คลัง/WIP/FG · ปรับยอด (เฟส 2 ชุด A)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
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
-- ประกอบด้วย 3 migration ตามลำดับ:
--   1. 202611291000_inventory_foundation.sql
--   2. 202611291010_goods_receiving_qc.sql
--   3. 202611291020_stock_operations_fg.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010')) <> 12 then
    raise exception 'ต้องรัน MIGRATIONS-04-purchasing.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202611291000', '202611291010', '202611291020')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/3: 202611291000_inventory_foundation.sql
-- #####################################################################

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

-- #####################################################################
-- ส่วนที่ 2/3: 202611291010_goods_receiving_qc.sql
-- #####################################################################

-- =====================================================================
-- Migration 14: รับของเข้า + QC รับเข้า (Blueprint 4.6 · mockup 10, 05)
-- ทำอะไร:
--   goods_receipts            ใบรับของ GR-2569-0001 ต่อนัดของเข้าของ PO (รับบางส่วนได้ · ปิดการรับ = ปิดนัด)
--   v_purchase_order_receipt_progress  สั่ง vs รับจริงต่อรายการ (ขาด/เกินเป็น %)
--   qc_form_templates/fields  ฟอร์ม QC ปรับได้ต่อจุดตรวจ มีเวอร์ชัน (Blueprint 6)
--   qc_inspections/values     ผลตรวจต่อ Lot + ค่าที่กรอก + ช่องที่ QC เพิ่มเองหน้างาน
--   ฟังก์ชัน:
--     start_goods_receipt()       คลัง: เริ่มรับจากนัดของเข้า
--     attach_receipt_documents()  คลัง: รูปใบส่งของ / COA
--     receive_purchase_lot()      คลัง: ต่อรายการ ถุง · น้ำหนักรับจริง · Lot Supplier · หมดอายุ · รูป
--                                 → ออก Lot M-0017-2611-004 เข้า "กักกัน QC" สถานะรอ QC (ยังเบิกไม่ได้)
--     close_goods_receipt()       คลัง: ปิดการรับ → นัดของเข้าเป็น "รับแล้ว" + ลงประวัติ PO
--     save_qc_form_template()     QC/ผู้บริหาร: บันทึกแม่แบบเป็นเวอร์ชันใหม่ (ผลตรวจเดิมอ้างเวอร์ชันเดิม)
--     record_qc_inspection()      QC: ผ่านหลาย Lot พร้อมกัน / ตรวจแยกด้วยฟอร์ม / ไม่ผ่านทีละ Lot
--                                 ผ่าน (วัตถุดิบ) = ย้ายกักกัน → คลังหลัก · ผ่าน (FG) = พร้อมส่ง · ไม่ผ่าน = ค้างกักกัน
--     return_lot_to_supplier()    จัดซื้อ/คลัง: Lot ไม่ผ่าน ส่งคืน Supplier = movement ออก
-- กติกาสำคัญ:
--   - ขาด/เกิน % = (รับ − สั่ง) ÷ สั่ง × 100 · ตัวอย่าง: สั่ง 600 รับ 598.5 → ขาด 1.5 kg (−0.25%)
--   - ตรวจแยกแล้วค่าตัวเลขนอกเกณฑ์ min-max → กด "ผ่าน" ไม่ได้ (ต้องเลือกไม่ผ่าน) · ตัวอย่าง: ความชื้น ≤ 6 กรอก 6.4 → ไม่ผ่าน
--   - ไม่ผ่านต้องมีเหตุผล และตัดสินทีละ Lot (Blueprint 4.6)
-- Rollback: supabase/rollbacks/202611291010_goods_receiving_qc.rollback.sql
-- =====================================================================

insert into public.document_types (code, name_th, prefix) values ('goods_receipt', 'ใบรับของ', 'GR')
on conflict (code) do nothing;

-- ประวัติ PO: เพิ่มเหตุการณ์ "รับของแล้ว"
alter table public.purchase_order_events drop constraint purchase_order_events_event_type_check;
alter table public.purchase_order_events add constraint purchase_order_events_event_type_check
  check (event_type in (
    'created', 'submitted', 'approved', 'returned', 'cancelled', 'delivery_scheduled', 'delivery_rescheduled',
    'delivery_received'
  ));

-- ---------------------------------------------------------------------
-- 1) ใบรับของ
-- ---------------------------------------------------------------------
create table public.goods_receipts (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,
  purchase_order_id uuid not null references public.purchase_orders (id),
  purchase_order_delivery_id uuid references public.purchase_order_deliveries (id),
  status text not null default 'receiving' check (status in ('receiving', 'closed')),
  closed_at timestamptz,
  closed_by uuid,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.goods_receipts is 'ใบรับของต่อนัดของเข้า — receiving = กำลังรับ · closed = ปิดการรับแล้ว';
create index goods_receipts_order_idx on public.goods_receipts (purchase_order_id);
create unique index goods_receipts_open_delivery_idx on public.goods_receipts (purchase_order_delivery_id)
  where status = 'receiving';
create trigger goods_receipts_assign_number
  before insert or update on public.goods_receipts
  for each row execute function public.assign_document_number('goods_receipt');

alter table public.lots
  add constraint lots_goods_receipt_fk foreign key (goods_receipt_id) references public.goods_receipts (id);

-- ---------------------------------------------------------------------
-- 2) ฟอร์ม QC ปรับได้ (แม่แบบต่อจุดตรวจ + เวอร์ชัน)
--   checkpoint: receiving = QC รับเข้า (วัตถุดิบ/บรรจุภัณฑ์) · fg_release = QC FG ก่อนพร้อมส่ง
--   field_type: pass_fail ผ่าน/ไม่ผ่าน · number ตัวเลข (min-max) · choice ตัวเลือก · text ข้อความ · photo รูป (บังคับ/ไม่)
-- ---------------------------------------------------------------------
create table public.qc_form_templates (
  id uuid primary key default gen_random_uuid(),
  checkpoint text not null check (checkpoint in ('receiving', 'fg_release')),
  name text not null check (btrim(name) <> ''),
  version integer not null check (version >= 1),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (checkpoint, version)
);
comment on table public.qc_form_templates is 'แม่แบบฟอร์ม QC ต่อจุดตรวจ — แก้ = เวอร์ชันใหม่ (ผลตรวจเดิมยังอ้างเวอร์ชันเดิม)';
create unique index qc_form_templates_active_idx on public.qc_form_templates (checkpoint) where is_active;

create table public.qc_form_fields (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references public.qc_form_templates (id),
  label text not null check (btrim(label) <> ''),
  field_type text not null check (field_type in ('pass_fail', 'number', 'choice', 'text', 'photo')),
  unit text,
  min_value numeric,
  max_value numeric,
  options text[],
  is_required boolean not null default false,
  sort_order smallint not null default 100,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (field_type <> 'choice' or coalesce(array_length(options, 1), 0) >= 2),
  check (min_value is null or max_value is null or min_value <= max_value)
);
create index qc_form_fields_template_idx on public.qc_form_fields (template_id, sort_order);

-- ค่าเริ่มต้น (Blueprint 6): รับเข้า = ผ่าน/ไม่ผ่าน + รูป + หมายเหตุ + ความชื้น
-- (ผ่าน/ไม่ผ่าน = ปุ่มตัดสิน · หมายเหตุ = ช่องหมายเหตุของผลตรวจ — ทุกฟอร์มมีอยู่แล้ว)
with receiving as (
  insert into public.qc_form_templates (checkpoint, name, version) values ('receiving', 'QC รับเข้า', 1)
  returning id
)
insert into public.qc_form_fields (template_id, label, field_type, unit, is_required, sort_order)
select receiving.id, field.label, field.field_type, field.unit, field.is_required, field.sort_order
from receiving, (values
  ('ความชื้น', 'number', '%', false, 1),
  ('รูปถ่าย', 'photo', null, true, 2)
) as field (label, field_type, unit, is_required, sort_order);

with fg as (
  insert into public.qc_form_templates (checkpoint, name, version) values ('fg_release', 'QC FG ก่อนส่ง', 1)
  returning id
)
insert into public.qc_form_fields (template_id, label, field_type, options, is_required, sort_order)
select fg.id, field.label, field.field_type, field.options, field.is_required, field.sort_order
from fg, (values
  ('สภาพลัง/ฉลาก', 'choice', array['ปกติ', 'ลังบุบ', 'ฉลากผิด'], true, 1),
  ('รูปถ่าย', 'photo', null::text[], true, 2)
) as field (label, field_type, options, is_required, sort_order);

-- ---------------------------------------------------------------------
-- 3) ผลตรวจ QC
-- ---------------------------------------------------------------------
create table public.qc_inspections (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null references public.lots (id),
  template_id uuid references public.qc_form_templates (id),   -- ว่าง = ผ่านแบบกดหลาย Lot พร้อมกัน
  result text not null check (result in ('passed', 'failed')),
  note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (result <> 'failed' or nullif(btrim(note), '') is not null)
);
comment on table public.qc_inspections is 'ผลตรวจ QC ต่อ Lot — บันทึกผู้ตรวจ เวลา อุปกรณ์';
create index qc_inspections_lot_idx on public.qc_inspections (lot_id);

create table public.qc_inspection_values (
  id uuid primary key default gen_random_uuid(),
  inspection_id uuid not null references public.qc_inspections (id),
  field_id uuid references public.qc_form_fields (id),       -- ว่าง = ช่องที่ QC เพิ่มเองหน้างาน
  label text not null,
  value_text text,
  value_number numeric,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index qc_inspection_values_inspection_idx on public.qc_inspection_values (inspection_id);

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'goods_receipts', 'qc_form_templates', 'qc_form_fields', 'qc_inspections', 'qc_inspection_values'
  ] loop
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
-- 4) ฟังก์ชันรับของ (คลัง ผู้จัดการ ผู้บริหาร)
-- ---------------------------------------------------------------------
create function public.start_goods_receipt(target_delivery_id uuid)
returns public.goods_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  delivery public.purchase_order_deliveries;
  saved_receipt public.goods_receipts;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'รับของเข้าได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into delivery from public.purchase_order_deliveries where id = target_delivery_id for update;
  if delivery.id is null or delivery.status <> 'scheduled' then
    raise exception 'ไม่พบนัดของเข้าที่รออยู่' using errcode = 'no_data_found';
  end if;
  select * into saved_receipt from public.goods_receipts
  where purchase_order_delivery_id = target_delivery_id and status = 'receiving';
  if saved_receipt.id is null then
    insert into public.goods_receipts (purchase_order_id, purchase_order_delivery_id, created_by)
    values (delivery.purchase_order_id, target_delivery_id, auth.uid())
    returning * into saved_receipt;
  end if;
  return saved_receipt;
end;
$$;

-- รูปใบส่งของ / COA (อาจมีชื่อสารจริง → restricted/)
create function public.attach_receipt_documents(target_receipt_id uuid, paths text[], caption text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'แนบเอกสารรับของได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not exists (select 1 from public.goods_receipts where id = target_receipt_id) then
    raise exception 'ไม่พบใบรับของ' using errcode = 'no_data_found';
  end if;
  return public.attach_files('goods_receipt', target_receipt_id, paths, true, caption);
end;
$$;

-- รับ 1 รายการ → Lot ใหม่ในกักกัน QC
-- ตัวอย่าง: M-0017 · 24 ถุง · 598.5 kg · Lot Supplier TB2611A · หมดอายุ 2027-08-01 → M-0017-2611-004 (รอ QC)
create function public.receive_purchase_lot(
  target_receipt_id uuid,
  target_order_item_id uuid,
  received_quantity numeric,
  container_count integer default null,
  supplier_lot_number text default null,
  expiry_date date default null,
  notes text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.lots
language plpgsql
security definer
set search_path = ''
as $$
declare
  receipt public.goods_receipts;
  order_item public.purchase_order_items;
  material_code text;
  lot_prefix text;
  quarantine_id uuid := public.default_location('quarantine');
  saved_lot public.lots;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'รับของเข้าได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into receipt from public.goods_receipts where id = target_receipt_id for update;
  if receipt.id is null or receipt.status <> 'receiving' then
    raise exception 'ใบรับของนี้ปิดแล้วหรือไม่พบ' using errcode = 'check_violation';
  end if;
  select * into order_item from public.purchase_order_items
  where id = target_order_item_id and purchase_order_id = receipt.purchase_order_id;
  if order_item.id is null then
    raise exception 'รายการนี้ไม่อยู่ในใบสั่งซื้อของใบรับ' using errcode = 'check_violation';
  end if;
  if received_quantity is null or received_quantity <= 0 then
    raise exception 'กรอกน้ำหนัก/จำนวนรับจริงมากกว่า 0' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปถุง/ป้ายอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  if quarantine_id is null then
    raise exception 'ยังไม่มีห้องกักกัน QC — เพิ่มในตั้งค่า → ห้องคลัง' using errcode = 'check_violation';
  end if;

  select code into material_code from public.materials where id = order_item.material_id;
  lot_prefix := material_code || '-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM');
  insert into public.lots (
    lot_number, lot_kind, material_id, purchase_order_item_id, goods_receipt_id, supplier_lot_number,
    container_count, expiry_date, notes, created_by
  ) values (
    lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 3), 'material', order_item.material_id,
    order_item.id, receipt.id, nullif(btrim(supplier_lot_number), ''), receive_purchase_lot.container_count,
    receive_purchase_lot.expiry_date, nullif(btrim(notes), ''), auth.uid()
  )
  returning * into saved_lot;
  perform public.record_stock_movement(
    saved_lot.id, 'receive', null, quarantine_id, received_quantity, 'รับจาก PO', null, device);
  perform public.attach_files('lot', saved_lot.id, photo_paths, true, 'รูปตอนรับของ');
  return saved_lot;
end;
$$;

create function public.close_goods_receipt(target_receipt_id uuid, note text default null)
returns public.goods_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_receipt public.goods_receipts;
  lot_count integer;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ปิดการรับได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select count(*) into lot_count from public.lots where goods_receipt_id = target_receipt_id;
  if lot_count = 0 then
    raise exception 'ยังไม่ได้บันทึกรับรายการใด' using errcode = 'check_violation';
  end if;
  update public.goods_receipts
  set status = 'closed', closed_at = now(), closed_by = auth.uid(), notes = coalesce(nullif(btrim(note), ''), notes)
  where id = target_receipt_id and status = 'receiving'
  returning * into saved_receipt;
  if saved_receipt.id is null then
    raise exception 'ใบรับของนี้ปิดแล้วหรือไม่พบ' using errcode = 'check_violation';
  end if;
  update public.purchase_order_deliveries set status = 'received'
  where id = saved_receipt.purchase_order_delivery_id and status = 'scheduled';
  insert into public.purchase_order_events (purchase_order_id, event_type, note, created_by)
  values (saved_receipt.purchase_order_id, 'delivery_received',
          'รับของ ' || saved_receipt.document_number || ' · ' || lot_count || ' Lot → กักกัน QC', auth.uid());
  return saved_receipt;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) ฟังก์ชัน QC
-- ---------------------------------------------------------------------

-- fields = [{ "label": "ความชื้น", "field_type": "number", "unit": "%", "min_value": null, "max_value": 6,
--             "options": null, "is_required": true }]
create function public.save_qc_form_template(target_checkpoint text, template_name text, fields jsonb)
returns public.qc_form_templates
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_template public.qc_form_templates;
  next_version integer;
  field jsonb;
  position_number integer := 0;
begin
  if not public.has_position('executive', 'qc') then
    raise exception 'แก้ฟอร์ม QC ได้เฉพาะ QC หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if jsonb_typeof(fields) <> 'array' or jsonb_array_length(fields) = 0 then
    raise exception 'ฟอร์มต้องมีอย่างน้อย 1 ช่อง' using errcode = 'check_violation';
  end if;
  select coalesce(max(version), 0) + 1 into next_version from public.qc_form_templates where checkpoint = target_checkpoint;
  update public.qc_form_templates set is_active = false where checkpoint = target_checkpoint and is_active;
  insert into public.qc_form_templates (checkpoint, name, version, created_by)
  values (target_checkpoint, btrim(template_name), next_version, auth.uid())
  returning * into saved_template;
  for field in select value from jsonb_array_elements(fields) loop
    position_number := position_number + 1;
    insert into public.qc_form_fields (
      template_id, label, field_type, unit, min_value, max_value, options, is_required, sort_order, created_by
    ) values (
      saved_template.id, btrim(field ->> 'label'), field ->> 'field_type', nullif(btrim(field ->> 'unit'), ''),
      (field ->> 'min_value')::numeric, (field ->> 'max_value')::numeric,
      case when jsonb_typeof(field -> 'options') = 'array'
        then array(select jsonb_array_elements_text(field -> 'options')) end,
      coalesce((field ->> 'is_required')::boolean, false), position_number, auth.uid()
    );
  end loop;
  return saved_template;
end;
$$;

-- บันทึกผล QC
--   target_lot_ids: ผ่านหลาย Lot พร้อมกันได้ · ไม่ผ่าน = 1 Lot + เหตุผล
--   field_values = [{ "field_id": uuid, "value_text": "...", "value_number": 5.2 }]  (ตามแม่แบบ)
--   extra_values = [{ "label": "สีผง", "value_text": "ขาวนวล" }, { "label": "pH", "value_number": 6.8 }]  (QC เพิ่มเอง)
-- ตัวอย่าง: ผ่าน M-0017-2611-002 + M-0042-2611-001 พร้อมกัน → ทั้งสอง Lot ย้ายกักกัน → คลังหลัก ใช้ได้ทันที
create function public.record_qc_inspection(
  target_lot_ids uuid[],
  passed boolean,
  template_id uuid default null,
  field_values jsonb default '[]'::jsonb,
  extra_values jsonb default '[]'::jsonb,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  inspection_id uuid;
  form_field public.qc_form_fields;
  given jsonb;
  extra jsonb;
  main_id uuid := public.default_location('main');
  quarantine_balance record;
  inspected integer := 0;
  clean_note text := nullif(btrim(note), '');
begin
  if not public.has_position('executive', 'qc') then
    raise exception 'บันทึกผล QC ได้เฉพาะ QC หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if coalesce(array_length(target_lot_ids, 1), 0) = 0 then
    raise exception 'เลือก Lot อย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if not passed then
    if array_length(target_lot_ids, 1) > 1 then
      raise exception 'ไม่ผ่านต้องบันทึกทีละ Lot' using errcode = 'check_violation';
    end if;
    if clean_note is null then
      raise exception 'ไม่ผ่านต้องใส่เหตุผลในหมายเหตุ' using errcode = 'check_violation';
    end if;
  end if;

  -- ตรวจแยกด้วยฟอร์ม: ช่องบังคับต้องครบ · ตัวเลขนอกเกณฑ์ห้ามกดผ่าน
  if template_id is not null then
    for form_field in select * from public.qc_form_fields where qc_form_fields.template_id = record_qc_inspection.template_id loop
      given := null;
      select value into given from jsonb_array_elements(coalesce(field_values, '[]'::jsonb))
      where value ->> 'field_id' = form_field.id::text limit 1;
      if form_field.field_type = 'photo' then
        if form_field.is_required and coalesce(array_length(photo_paths, 1), 0) = 0 then
          raise exception using errcode = 'check_violation', message = 'ต้องถ่ายรูป: ' || form_field.label;
        end if;
      elsif form_field.is_required and nullif(btrim(coalesce(given ->> 'value_text', given ->> 'value_number')), '') is null then
        raise exception using errcode = 'check_violation', message = 'กรอกให้ครบ: ' || form_field.label;
      end if;
      if passed and form_field.field_type = 'number' and (given ->> 'value_number') is not null
         and ((form_field.min_value is not null and (given ->> 'value_number')::numeric < form_field.min_value)
           or (form_field.max_value is not null and (given ->> 'value_number')::numeric > form_field.max_value)) then
        raise exception using errcode = 'check_violation',
          message = form_field.label || ' นอกเกณฑ์ — เลือก "ไม่ผ่าน" หรือแก้ค่า';
      end if;
      if passed and form_field.field_type = 'pass_fail' and given ->> 'value_text' = 'ไม่ผ่าน' then
        raise exception using errcode = 'check_violation', message = form_field.label || ' ไม่ผ่าน — เลือก "ไม่ผ่าน" ทั้ง Lot';
      end if;
    end loop;
  end if;

  for target_lot in select * from public.lots where id = any (target_lot_ids) order by lot_number for update loop
    if target_lot.status <> 'hold' then
      raise exception using errcode = 'check_violation', message = 'Lot ' || target_lot.lot_number || ' ไม่ได้รอ QC แล้ว';
    end if;
    insert into public.qc_inspections (lot_id, template_id, result, note, device, created_by)
    values (target_lot.id, record_qc_inspection.template_id, case when passed then 'passed' else 'failed' end,
            clean_note, left(nullif(btrim(device), ''), 300), auth.uid())
    returning id into inspection_id;
    insert into public.qc_inspection_values (inspection_id, field_id, label, value_text, value_number, created_by)
    select inspection_id, form_field_row.id, form_field_row.label, nullif(btrim(value ->> 'value_text'), ''),
           (value ->> 'value_number')::numeric, auth.uid()
    from jsonb_array_elements(coalesce(field_values, '[]'::jsonb)) as value
    join public.qc_form_fields as form_field_row on form_field_row.id = (value ->> 'field_id')::uuid
    where record_qc_inspection.template_id is not null and form_field_row.template_id = record_qc_inspection.template_id;
    for extra in select value from jsonb_array_elements(coalesce(extra_values, '[]'::jsonb)) loop
      if nullif(btrim(extra ->> 'label'), '') is not null then
        insert into public.qc_inspection_values (inspection_id, label, value_text, value_number, created_by)
        values (inspection_id, btrim(extra ->> 'label'), nullif(btrim(extra ->> 'value_text'), ''),
                (extra ->> 'value_number')::numeric, auth.uid());
      end if;
    end loop;
    perform public.attach_files('qc_inspection', inspection_id, photo_paths, target_lot.lot_kind = 'material', 'รูป QC');

    update public.lots
    set status = case when passed then 'released' else 'rejected' end, status_changed_at = now(), status_changed_by = auth.uid()
    where id = target_lot.id;
    -- วัตถุดิบผ่าน: ย้ายยอดทั้งหมดในห้องกักกันเข้าคลังหลัก · FG ผ่าน: อยู่คลัง FG สถานะพร้อมส่ง
    if passed and target_lot.lot_kind = 'material' then
      if main_id is null then
        raise exception 'ยังไม่มีห้องคลังหลัก' using errcode = 'check_violation';
      end if;
      for quarantine_balance in
        select balance.location_id, balance.quantity
        from public.v_lot_location_balances as balance
        join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
        where balance.lot_id = target_lot.id and balance.quantity > 0
      loop
        perform public.record_stock_movement(target_lot.id, 'qc_release', quarantine_balance.location_id, main_id,
          quarantine_balance.quantity, 'QC ผ่าน', null, device);
      end loop;
    end if;
    inspected := inspected + 1;
  end loop;
  if inspected <> array_length(target_lot_ids, 1) then
    raise exception 'ไม่พบ Lot บางรายการ' using errcode = 'no_data_found';
  end if;
  return inspected;
end;
$$;

-- Lot ไม่ผ่าน → ส่งคืน Supplier (ยอดในกักกันออกจากโรงงาน)
create function public.return_lot_to_supplier(target_lot_id uuid, note text, device text default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  quarantine_balance record;
  moved integer := 0;
begin
  if not public.has_position('executive', 'purchasing', 'warehouse') then
    raise exception 'ส่งคืน Supplier ได้เฉพาะจัดซื้อ คลัง หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(note), '') is null then
    raise exception 'ใส่หมายเหตุการส่งคืน (เช่น เลขใบคืน/ผู้รับ)' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id;
  if target_lot.id is null or target_lot.status <> 'rejected' then
    raise exception 'ส่งคืนได้เฉพาะ Lot ที่ QC ไม่ผ่าน' using errcode = 'check_violation';
  end if;
  for quarantine_balance in
    select balance.location_id, balance.quantity
    from public.v_lot_location_balances as balance
    join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
    where balance.lot_id = target_lot_id and balance.quantity > 0
  loop
    perform public.record_stock_movement(target_lot_id, 'return_to_supplier', quarantine_balance.location_id, null,
      quarantine_balance.quantity, 'ส่งคืน Supplier (QC ไม่ผ่าน)', note, device);
    moved := moved + 1;
  end loop;
  if moved = 0 then
    raise exception 'Lot นี้ไม่มียอดค้างในกักกัน' using errcode = 'check_violation';
  end if;
  return moved;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.start_goods_receipt(uuid)',
    'public.attach_receipt_documents(uuid, text[], text)',
    'public.receive_purchase_lot(uuid, uuid, numeric, integer, text, date, text, text[], text)',
    'public.close_goods_receipt(uuid, text)',
    'public.save_qc_form_template(text, text, jsonb)',
    'public.record_qc_inspection(uuid[], boolean, uuid, jsonb, jsonb, text, text[], text)',
    'public.return_lot_to_supplier(uuid, text, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 6) Views
-- ---------------------------------------------------------------------

-- สั่ง vs รับจริงต่อรายการ PO · ตัวอย่าง: สั่ง 600 รับ 598.5 → difference −1.5 · −0.25%
create view public.v_purchase_order_receipt_progress
with (security_invoker = true)
as
with received as (
  select lot.purchase_order_item_id, sum(movement.quantity) as quantity, count(distinct lot.id) as lot_count
  from public.stock_movements as movement
  join public.lots as lot on lot.id = movement.lot_id
  where movement.movement_type = 'receive'
  group by lot.purchase_order_item_id
)
select
  item.id as purchase_order_item_id,
  item.purchase_order_id,
  item.material_id,
  material.code as material_code,
  secret.name as material_name,
  material.stock_unit,
  item.quantity as ordered_quantity,
  coalesce(received.quantity, 0) as received_quantity,
  coalesce(received.quantity, 0) - item.quantity as difference_quantity,
  round((coalesce(received.quantity, 0) - item.quantity) / item.quantity * 100, 2) as difference_percent,
  coalesce(received.lot_count, 0) as lot_count,
  item.sort_order
from public.purchase_order_items as item
join public.materials as material on material.id = item.material_id
left join public.material_secrets as secret on secret.material_id = item.material_id
left join received on received.purchase_order_item_id = item.id;
comment on view public.v_purchase_order_receipt_progress is 'สั่ง vs รับจริงต่อรายการ PO (ขาด/เกินเป็น %)';

-- คิว QC: Lot ที่รอตรวจ (วัตถุดิบในกักกัน + FG รอ QC FG)
create view public.v_qc_queue
with (security_invoker = true)
as
select
  lot.id as lot_id,
  lot.lot_number,
  lot.lot_kind,
  lot.material_id,
  material.code as material_code,
  secret.name as material_name,
  material.category_code,
  material.stock_unit,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  coalesce(sum(balance.quantity), 0) as quantity,
  supplier.name as supplier_name,
  receipt.document_number as goods_receipt_number,
  lot.production_order_id,
  lot.batch_reference,
  lot.expiry_date,
  lot.received_at,
  (select count(*) from public.attachments as attachment
    where attachment.entity_type = 'lot' and attachment.entity_id = lot.id) as photo_count
from public.lots as lot
left join public.v_lot_location_balances as balance on balance.lot_id = lot.id
left join public.materials as material on material.id = lot.material_id
left join public.material_secrets as secret on secret.material_id = lot.material_id
left join public.skus as sku on sku.id = lot.sku_id
left join public.goods_receipts as receipt on receipt.id = lot.goods_receipt_id
left join public.purchase_order_items as order_item on order_item.id = lot.purchase_order_item_id
left join public.purchase_orders as purchase_order on purchase_order.id = order_item.purchase_order_id
left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
where lot.status = 'hold'
group by lot.id, material.id, secret.name, sku.id, supplier.name, receipt.document_number;
comment on view public.v_qc_queue is 'Lot ที่รอ QC (รับเข้า + FG) พร้อมจำนวนรูปตอนรับ';

revoke all on public.v_purchase_order_receipt_progress, public.v_qc_queue from anon, public;
grant select on public.v_purchase_order_receipt_progress, public.v_qc_queue to authenticated;

-- #####################################################################
-- ส่วนที่ 3/3: 202611291020_stock_operations_fg.sql
-- #####################################################################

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
  ('202611291000', 'inventory_foundation'),
  ('202611291010', 'goods_receiving_qc'),
  ('202611291020', 'stock_operations_fg')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202611291000', '202611291010', '202611291020')) <> 3 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
