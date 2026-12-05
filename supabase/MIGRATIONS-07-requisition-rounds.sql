-- =====================================================================
-- MIGRATIONS-07 — ชุดที่ 7: ใบเบิกส่งมอบหลายรอบ · สร้างล่วงหน้า N วันทำการ · ซื้อเงินสดอัปเดตราคาซื้อล่าสุด
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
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
-- ประกอบด้วย 2 migration ตามลำดับ:
--   1. 202612011000_requisition_rounds_lead_days.sql
--   2. 202612011010_cash_purchase_last_price.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020')) <> 18 then
    raise exception 'ต้องรัน MIGRATIONS-06-requisitions.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612011000', '202612011010')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/2: 202612011000_requisition_rounds_lead_days.sql
-- #####################################################################

-- =====================================================================
-- Migration 19: ใบเบิก — สร้างล่วงหน้า N วันทำการ · ยกเลิกอัตโนมัติเมื่อแผนเลื่อน · ส่งมอบหลายรอบในใบเดียว
-- (คำตอบคำถาม PR #10 ข้อ 1 แบบ ค และข้อ 3 แบบ ค)
-- ทำอะไร:
--   1) ตั้งค่าคลัง requisition_lead_days (0-3 วัน ค่าเริ่มต้น 1) — สร้างใบเบิกล่วงหน้ากี่วันทำการ
--      วันทำการ = จันทร์-เสาร์ · อาทิตย์หยุด · ไม่มีวันหยุดอื่น (เจ้าของโปรเจกต์ยืนยัน PR #11)
--      ตัวอย่าง: ตั้ง 1 · วันเสาร์ → สร้างใบเบิกของงาน "เบิก-ชั่ง" วันจันทร์ (ข้ามวันอาทิตย์)
--   2) create_due_requisitions() ยกเลิกใบเบิกอัตโนมัติให้เมื่อ: ใบสั่งผลิตถูกยกเลิก (ใบที่ยังรอจ่าย)
--      หรือแผน "เบิก-ชั่ง" ถูกเลื่อนออกนอกช่วง/ยกเลิก (เฉพาะใบที่ระบบสร้างและยังไม่ได้จ่ายอะไร)
--   3) material_requisition_deliveries = รอบส่งมอบ · ส่งมอบรอบ 1 ตามที่จ่ายได้ ใบยังเปิดจนจ่ายครบ (สถานะ "ส่งมอบบางส่วน")
--      ฝ่ายผลิตกดรับทีละรอบ · ของไม่มาจริง ๆ → close_requisition_remaining() ปิดยอดค้าง (ต้องมีเหตุผล)
--      ตัวอย่าง: M-0017 ครบ · PK-0101 ยังไม่มา → ส่งมอบรอบ 1 → ผลิตเริ่มชั่งได้ → PK-0101 มา → จ่าย + ส่งมอบรอบ 2 → ครบ
-- สถานะใบเบิก: requested รอจ่าย · partially_delivered ส่งมอบบางส่วน (ยังจ่ายต่อได้) · delivered ส่งครบ รอรับ
--             received รับครบ · disputed มีรอบที่รับไม่ตรง (รอผู้จัดการ) · cancelled
-- ใบเบิกที่ส่งมอบไปแล้วก่อนชุดนี้ ถูกบันทึกเป็นรอบที่ 1 ให้อัตโนมัติ
-- Rollback: supabase/rollbacks/202612011000_requisition_rounds_lead_days.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ตั้งค่า + สถานะ + คอลัมน์ปิดยอดค้าง
-- ---------------------------------------------------------------------
alter table public.inventory_settings
  add column requisition_lead_days integer not null default 1 check (requisition_lead_days between 0 and 3);
comment on column public.inventory_settings.requisition_lead_days is
  'สร้างใบเบิกอัตโนมัติล่วงหน้ากี่วันทำการก่อนงาน "เบิก-ชั่ง" (0 = วันเดียวกัน · วันอาทิตย์ไม่นับ)';

alter table public.material_requisitions drop constraint material_requisitions_status_check;
alter table public.material_requisitions add constraint material_requisitions_status_check check (status in (
  'requested', 'partially_delivered', 'delivered', 'received', 'disputed', 'cancelled'
));
alter table public.material_requisitions
  add column closed_short_at timestamptz,
  add column closed_short_by uuid,
  add column closed_short_reason text;
comment on column public.material_requisitions.closed_short_reason is 'ปิดยอดค้างจ่าย (ของไม่มา/ไม่ใช้แล้ว) — ถือว่าใบเบิกครบ';

-- ---------------------------------------------------------------------
-- 2) รอบส่งมอบ
-- ---------------------------------------------------------------------
create table public.material_requisition_deliveries (
  id uuid primary key default gen_random_uuid(),
  requisition_id uuid not null references public.material_requisitions (id),
  round_number smallint not null check (round_number >= 1),
  wip_location_id uuid references public.storage_locations (id),
  status text not null default 'delivered' check (status in ('delivered', 'received', 'disputed')),
  delivered_at timestamptz not null default now(),
  delivered_by uuid,
  delivery_device text,
  received_at timestamptz,
  received_by uuid,
  receipt_device text,
  receipt_note text,
  dispute_resolved_at timestamptz,
  dispute_resolved_by uuid,
  dispute_resolution_note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (requisition_id, round_number)
);
comment on table public.material_requisition_deliveries is 'รอบส่งมอบของใบเบิก — ฝ่ายผลิตกดรับทีละรอบ';

create trigger material_requisition_deliveries_set_audit_columns
  before insert or update on public.material_requisition_deliveries
  for each row execute function public.set_audit_columns();
create trigger material_requisition_deliveries_write_audit_log
  after insert or update or delete on public.material_requisition_deliveries
  for each row execute function public.write_audit_log();
alter table public.material_requisition_deliveries enable row level security;
revoke all on public.material_requisition_deliveries from anon;
create policy material_requisition_deliveries_select on public.material_requisition_deliveries
  for select to authenticated using (public.is_active_staff());

alter table public.material_requisition_picks
  add column delivery_id uuid references public.material_requisition_deliveries (id);
create index material_requisition_picks_delivery_idx on public.material_requisition_picks (delivery_id);

-- ใบเบิกที่ส่งมอบแล้วก่อนชุดนี้ → รอบที่ 1
insert into public.material_requisition_deliveries (
  requisition_id, round_number, wip_location_id, status, delivered_at, delivered_by, delivery_device,
  received_at, received_by, receipt_device, receipt_note, dispute_resolved_at, dispute_resolved_by, dispute_resolution_note,
  created_by
)
select id, 1, wip_location_id,
       case status when 'delivered' then 'delivered' when 'disputed' then 'disputed' else 'received' end,
       delivered_at, delivered_by, delivery_device, received_at, received_by, receipt_device, receipt_note,
       dispute_resolved_at, dispute_resolved_by, dispute_resolution_note, delivered_by
from public.material_requisitions
where delivered_at is not null;
update public.material_requisition_picks as pick
set delivery_id = delivery.id
from public.material_requisition_lines as line, public.material_requisition_deliveries as delivery
where line.id = pick.line_id and delivery.requisition_id = line.requisition_id and pick.stock_movement_id is not null;

-- ---------------------------------------------------------------------
-- 3) ตัวช่วย
-- ---------------------------------------------------------------------

-- เส้นตายสร้างใบเบิก: งานเบิก-ชั่งที่เริ่มก่อนเวลานี้ต้องมีใบเบิกแล้ว
-- ตัวอย่าง: ตั้ง 1 วัน · วันนี้ศุกร์ → ถึงสิ้นวันเสาร์ · วันนี้เสาร์ → ข้ามอาทิตย์ ถึงสิ้นวันจันทร์
create function public.requisition_due_cutoff()
returns timestamptz
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  lead_days integer;
  target_day date := (now() at time zone 'Asia/Bangkok')::date;
  added integer := 0;
begin
  select requisition_lead_days into lead_days from public.inventory_settings limit 1;
  while added < coalesce(lead_days, 1) loop
    target_day := target_day + 1;
    if extract(isodow from target_day) <> 7 then
      added := added + 1;
    end if;
  end loop;
  return (target_day + 1)::timestamp at time zone 'Asia/Bangkok';
end;
$$;
revoke all on function public.requisition_due_cutoff() from public, anon;
grant execute on function public.requisition_due_cutoff() to authenticated;

-- คำนวณสถานะใบเบิกใหม่จากรายการ + รอบส่งมอบ (ใช้ภายใน)
-- ครบ = ทุกรายการส่งมอบแล้ว ≥ ที่ต้องการ หรือปิดยอดค้างแล้ว
create function public.refresh_requisition_status(target_requisition_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  requisition public.material_requisitions;
  is_complete boolean;
  has_disputed boolean;
  has_unreceived boolean;
  has_round boolean;
  next_status text;
begin
  select * into requisition from public.material_requisitions where id = target_requisition_id;
  if requisition.id is null or requisition.status = 'cancelled' then
    return requisition.status;
  end if;
  is_complete := requisition.closed_short_at is not null or not exists (
    select 1 from public.material_requisition_lines as line
    where line.requisition_id = target_requisition_id
      and coalesce((select sum(pick.quantity) from public.material_requisition_picks as pick
                    where pick.line_id = line.id and pick.delivery_id is not null), 0) < line.required_quantity
  );
  select coalesce(bool_or(status = 'disputed'), false), coalesce(bool_or(status = 'delivered'), false), count(*) > 0
  into has_disputed, has_unreceived, has_round
  from public.material_requisition_deliveries where requisition_id = target_requisition_id;
  next_status := case
    when has_disputed then 'disputed'
    when not is_complete then case when has_round then 'partially_delivered' else 'requested' end
    when has_unreceived then 'delivered'
    else 'received'
  end;
  update public.material_requisitions set status = next_status
  where id = target_requisition_id and status is distinct from next_status;
  return next_status;
end;
$$;
revoke all on function public.refresh_requisition_status(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) ฟังก์ชันเดิมที่เปลี่ยน (ชื่อ/พารามิเตอร์เดิม หน้าเว็บไม่ต้องแก้การเรียก)
-- ---------------------------------------------------------------------

-- สร้างอัตโนมัติล่วงหน้าตามตั้งค่า + ยกเลิกใบที่ไม่ถึงกำหนดแล้ว
create or replace function public.create_due_requisitions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  due_order record;
  stale record;
  created integer := 0;
  cutoff timestamptz := public.requisition_due_cutoff();
begin
  if not public.is_active_staff() then
    raise exception 'ต้องเข้าสู่ระบบ' using errcode = 'insufficient_privilege';
  end if;

  -- ยกเลิกอัตโนมัติ: ใบสั่งผลิตยกเลิก (ใบที่ยังรอจ่าย) หรือแผนเบิก-ชั่งเลื่อน/ยกเลิก (ใบที่ระบบสร้าง ยังไม่ได้จ่าย)
  for stale in
    select requisition.id, production_order.status = 'cancelled' as order_cancelled
    from public.material_requisitions as requisition
    join public.production_orders as production_order on production_order.id = requisition.production_order_id
    where requisition.status = 'requested'
      and (
        production_order.status = 'cancelled'
        or (
          requisition.auto_created and requisition.requisition_type = 'planned'
          and not exists (
            select 1 from public.plan_activities as activity
            where activity.production_order_id = production_order.id and activity.activity_type = 'dispense_weigh'
              and activity.status <> 'cancelled' and activity.planned_start < cutoff
          )
          and not exists (
            select 1 from public.material_requisition_picks as pick
            join public.material_requisition_lines as line on line.id = pick.line_id
            where line.requisition_id = requisition.id
          )
        )
      )
  loop
    delete from public.attachments where entity_type = 'requisition_pick' and entity_id in (
      select pick.id from public.material_requisition_picks as pick
      join public.material_requisition_lines as line on line.id = pick.line_id
      where line.requisition_id = stale.id);
    delete from public.material_requisition_picks
    where line_id in (select id from public.material_requisition_lines where requisition_id = stale.id);
    update public.material_requisitions
    set status = 'cancelled',
        cancel_reason = case when stale.order_cancelled then 'ใบสั่งผลิตถูกยกเลิก — ระบบยกเลิกใบเบิกอัตโนมัติ'
                             else 'แผน "เบิก-ชั่ง" ถูกเลื่อน/ยกเลิก — ระบบยกเลิกใบเบิกอัตโนมัติ' end
    where id = stale.id;
  end loop;

  for due_order in
    select distinct production_order.id
    from public.plan_activities as activity
    join public.production_orders as production_order on production_order.id = activity.production_order_id
    where activity.activity_type = 'dispense_weigh' and activity.status <> 'cancelled'
      and activity.planned_start < cutoff
      and production_order.status not in ('shipped_closed', 'cancelled')
      and not exists (
        select 1 from public.material_requisitions as requisition
        where requisition.production_order_id = production_order.id
          and requisition.requisition_type = 'planned' and requisition.status <> 'cancelled'
      )
  loop
    perform public.create_requisition_internal(due_order.id, 'planned', null, null, true);
    created := created + 1;
  end loop;
  return created;
end;
$$;

-- จ่ายต่อได้ระหว่างส่งมอบบางส่วน
create or replace function public.pick_requisition_line(
  target_line_id uuid,
  target_lot_id uuid,
  source_location_id uuid,
  picked_quantity numeric,
  lot_change_reason text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.material_requisition_picks
language plpgsql
security definer
set search_path = ''
as $$
declare
  line public.material_requisition_lines;
  requisition_status text;
  target_lot public.lots;
  location_type text;
  free_quantity numeric;
  suggested uuid;
  saved_pick public.material_requisition_picks;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'จ่ายของได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into line from public.material_requisition_lines where id = target_line_id;
  select status into requisition_status from public.material_requisitions
  where id = line.requisition_id and closed_short_at is null for update;
  -- ส่งมอบบางส่วนแล้ว / มีรอบรับไม่ตรง ก็ยังจ่ายรายการที่ค้างต่อได้
  if line.id is null or requisition_status is null or requisition_status not in ('requested', 'partially_delivered', 'disputed') then
    raise exception 'ใบเบิกนี้ไม่ได้รอจ่ายแล้ว' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id for update;
  select storage_locations.location_type into location_type from public.storage_locations where id = source_location_id;
  if target_lot.id is null or target_lot.material_id is distinct from line.material_id then
    raise exception 'Lot นี้ไม่ใช่สารในรายการ' using errcode = 'check_violation';
  end if;
  if target_lot.status <> 'released' or location_type is distinct from 'main' then
    raise exception 'จ่ายได้เฉพาะ Lot ที่ผ่าน QC ในคลังหลัก' using errcode = 'check_violation';
  end if;
  if picked_quantity is null or picked_quantity <= 0 then
    raise exception 'กรอกน้ำหนักชั่งจริง' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปถุง/ตาชั่งอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  suggested := public.fifo_suggested_lot(line.material_id);
  if suggested is distinct from target_lot_id and nullif(btrim(lot_change_reason), '') is null then
    raise exception 'จ่ายไม่ตรง Lot ที่ระบบแนะนำ (FIFO) ต้องระบุเหตุผลการเปลี่ยน Lot' using errcode = 'check_violation';
  end if;
  free_quantity := public.lot_free_for_picking(target_lot_id, source_location_id);
  if picked_quantity > free_quantity then
    raise exception using errcode = 'check_violation',
      message = 'ยอดใน Lot ไม่พอ (หยิบได้ ' || trim(to_char(free_quantity, 'FM999999990.####')) || ')';
  end if;
  insert into public.material_requisition_picks (line_id, lot_id, source_location_id, quantity, lot_change_reason, device, created_by)
  values (target_line_id, target_lot_id, source_location_id, picked_quantity,
          case when suggested is distinct from target_lot_id then nullif(btrim(lot_change_reason), '') end,
          left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_pick;
  perform public.attach_files('requisition_pick', saved_pick.id, photo_paths, true, 'รูปตอนจ่ายของ');
  return saved_pick;
end;
$$;

-- ส่งมอบ 1 รอบ = ของที่ยืนยันจ่ายแล้วแต่ยังไม่ส่งมอบ → movement คลังหลัก → WIP · รอบถัดไปส่งต่อในใบเดิม
create or replace function public.deliver_requisition(target_requisition_id uuid, device text default null)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_requisition public.material_requisitions;
  wip_id uuid;
  staged_pick record;
  movement public.stock_movements;
  delivery_round public.material_requisition_deliveries;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ส่งมอบได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_requisition from public.material_requisitions where id = target_requisition_id for update;
  if saved_requisition.id is null or saved_requisition.closed_short_at is not null
     or saved_requisition.status not in ('requested', 'partially_delivered', 'disputed') then
    raise exception 'ใบเบิกนี้ไม่ได้รอจ่ายแล้ว' using errcode = 'check_violation';
  end if;
  if not exists (
    select 1 from public.material_requisition_picks as pick_row
    join public.material_requisition_lines as line on line.id = pick_row.line_id
    where line.requisition_id = target_requisition_id and pick_row.delivery_id is null
  ) then
    raise exception 'ยังไม่มีรายการที่จ่ายรอส่งมอบ' using errcode = 'check_violation';
  end if;
  wip_id := public.ensure_wip_location(saved_requisition.production_order_id);
  insert into public.material_requisition_deliveries (requisition_id, round_number, wip_location_id, delivered_by, delivery_device, created_by)
  values (target_requisition_id,
          coalesce((select max(round_number) from public.material_requisition_deliveries where requisition_id = target_requisition_id), 0) + 1,
          wip_id, auth.uid(), left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into delivery_round;
  for staged_pick in
    select pick_row.* from public.material_requisition_picks as pick_row
    join public.material_requisition_lines as line on line.id = pick_row.line_id
    where line.requisition_id = target_requisition_id and pick_row.delivery_id is null
    order by pick_row.created_at
  loop
    movement := public.record_stock_movement(staged_pick.lot_id, 'issue', staged_pick.source_location_id, wip_id,
      staged_pick.quantity, 'จ่ายตามใบเบิก ' || saved_requisition.document_number || ' รอบ ' || delivery_round.round_number,
      staged_pick.lot_change_reason, device, saved_requisition.production_order_id);
    update public.material_requisition_picks set stock_movement_id = movement.id, delivery_id = delivery_round.id
    where id = staged_pick.id;
  end loop;
  update public.material_requisitions
  set delivered_at = now(), delivered_by = auth.uid(), delivery_device = left(nullif(btrim(device), ''), 300),
      wip_location_id = wip_id
  where id = target_requisition_id;
  perform public.refresh_requisition_status(target_requisition_id);
  select * into saved_requisition from public.material_requisitions where id = target_requisition_id;
  return saved_requisition;
end;
$$;

-- ฝ่ายผลิตรับของ "รอบที่ส่งมอบก่อนสุดที่ยังไม่รับ" · ไม่ตรง (ต้องระบุ) → รอบนั้นรอผู้จัดการ
create or replace function public.receive_requisition(
  target_requisition_id uuid,
  matches boolean,
  note text default null,
  device text default null
)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_requisition public.material_requisitions;
  delivery_round public.material_requisition_deliveries;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'กดรับของได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not matches and nullif(btrim(note), '') is null then
    raise exception 'ระบุสิ่งที่ไม่ตรง เช่น ถุง M-0017 ขาด 1 ถุง' using errcode = 'check_violation';
  end if;
  select * into delivery_round from public.material_requisition_deliveries
  where requisition_id = target_requisition_id and status = 'delivered'
  order by round_number limit 1 for update;
  if delivery_round.id is null then
    raise exception 'ใบเบิกนี้ไม่มีรอบที่รอรับของ' using errcode = 'check_violation';
  end if;
  update public.material_requisition_deliveries
  set status = case when matches then 'received' else 'disputed' end, received_at = now(), received_by = auth.uid(),
      receipt_device = left(nullif(btrim(device), ''), 300), receipt_note = nullif(btrim(note), '')
  where id = delivery_round.id;
  update public.material_requisitions
  set received_at = now(), received_by = auth.uid(), receipt_device = left(nullif(btrim(device), ''), 300),
      receipt_note = nullif(btrim(note), '')
  where id = target_requisition_id;
  perform public.refresh_requisition_status(target_requisition_id);
  select * into saved_requisition from public.material_requisitions where id = target_requisition_id;
  return saved_requisition;
end;
$$;

-- ผู้จัดการปิดเรื่องรอบที่รับไม่ตรง (รอบที่เก่าสุดก่อน)
create or replace function public.resolve_requisition_dispute(target_requisition_id uuid, note text, device text default null)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_requisition public.material_requisitions;
  delivery_round public.material_requisition_deliveries;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'ปิดเรื่องรับของไม่ตรงได้เฉพาะผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(note), '') is null then
    raise exception 'บันทึกผลการตรวจสอบ (เช่น ปรับยอดแล้ว / จ่ายเพิ่มด้วยใบเบิกเสริม)' using errcode = 'check_violation';
  end if;
  select * into delivery_round from public.material_requisition_deliveries
  where requisition_id = target_requisition_id and status = 'disputed'
  order by round_number limit 1 for update;
  if delivery_round.id is null then
    raise exception 'ใบเบิกนี้ไม่ได้รอตรวจสอบ' using errcode = 'check_violation';
  end if;
  update public.material_requisition_deliveries
  set status = 'received', dispute_resolved_at = now(), dispute_resolved_by = auth.uid(), dispute_resolution_note = btrim(note)
  where id = delivery_round.id;
  update public.material_requisitions
  set dispute_resolved_at = now(), dispute_resolved_by = auth.uid(), dispute_resolution_note = btrim(note)
  where id = target_requisition_id;
  perform public.refresh_requisition_status(target_requisition_id);
  select * into saved_requisition from public.material_requisitions where id = target_requisition_id;
  return saved_requisition;
end;
$$;

-- ปิดยอดค้างจ่าย (ของไม่มา/ไม่ใช้แล้ว) หลังส่งมอบไปแล้วอย่างน้อย 1 รอบ — วางแผน ผู้จัดการ ผู้บริหาร
-- ของที่ยืนยันจ่ายแต่ยังไม่ส่งมอบ (ยังไม่ตัดสต็อก) ถูกปล่อยคืน
create function public.close_requisition_remaining(target_requisition_id uuid, reason text)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_requisition public.material_requisitions;
begin
  if not public.has_position('executive', 'factory_manager', 'planner') then
    raise exception 'ปิดยอดค้างได้เฉพาะวางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการปิดยอดค้าง' using errcode = 'check_violation';
  end if;
  select * into saved_requisition from public.material_requisitions where id = target_requisition_id for update;
  if saved_requisition.id is null or saved_requisition.closed_short_at is not null
     or saved_requisition.status not in ('partially_delivered', 'disputed')
     or not exists (select 1 from public.material_requisition_deliveries where requisition_id = target_requisition_id) then
    raise exception 'ปิดยอดค้างได้เฉพาะใบเบิกที่ส่งมอบบางส่วนแล้ว (ยังไม่ส่งเลย = ยกเลิกใบเบิก)' using errcode = 'check_violation';
  end if;
  delete from public.attachments where entity_type = 'requisition_pick' and entity_id in (
    select pick.id from public.material_requisition_picks as pick
    join public.material_requisition_lines as line on line.id = pick.line_id
    where line.requisition_id = target_requisition_id and pick.delivery_id is null);
  delete from public.material_requisition_picks
  where delivery_id is null
    and line_id in (select id from public.material_requisition_lines where requisition_id = target_requisition_id);
  update public.material_requisitions
  set closed_short_at = now(), closed_short_by = auth.uid(), closed_short_reason = btrim(close_requisition_remaining.reason)
  where id = target_requisition_id;
  perform public.refresh_requisition_status(target_requisition_id);
  select * into saved_requisition from public.material_requisitions where id = target_requisition_id;
  return saved_requisition;
end;
$$;
revoke all on function public.close_requisition_remaining(uuid, text) from public, anon;
grant execute on function public.close_requisition_remaining(uuid, text) to authenticated;

-- ---------------------------------------------------------------------
-- 5) Views (สร้างใหม่ — ตารางมีคอลัมน์เพิ่ม)
-- ---------------------------------------------------------------------
drop view public.v_material_requisitions;
drop view public.v_requisition_picks;

create view public.v_material_requisitions
with (security_invoker = true)
as
select
  requisition.*,
  production_order.document_number as production_order_number,
  production_order.planned_batch_count,
  sku.code as sku_code,
  sku.name as sku_name,
  customer.name as customer_name,
  wip.code as wip_location_code,
  (select count(*) from public.material_requisition_lines as line where line.requisition_id = requisition.id) as line_count,
  (select count(*) from public.material_requisition_lines as line
    where line.requisition_id = requisition.id
      and coalesce((select sum(pick.quantity) from public.material_requisition_picks as pick where pick.line_id = line.id), 0)
          >= line.required_quantity) as picked_line_count,
  coalesce(nullif(requester.nickname, ''), requester.full_name) as requested_by_name,
  requester.position_code as requested_by_position_code,
  coalesce(nullif(deliverer.nickname, ''), deliverer.full_name) as delivered_by_name,
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as received_by_name,
  (select count(*) from public.material_requisition_lines as line
    where line.requisition_id = requisition.id
      and coalesce((select sum(pick.quantity) from public.material_requisition_picks as pick
                    where pick.line_id = line.id and pick.delivery_id is not null), 0) >= line.required_quantity)
    as delivered_line_count,
  (select count(*) from public.material_requisition_deliveries as delivery where delivery.requisition_id = requisition.id)
    as round_count,
  (select count(*) from public.material_requisition_deliveries as delivery
    where delivery.requisition_id = requisition.id and delivery.status = 'delivered') as pending_receipt_round_count,
  (select count(*) from public.material_requisition_picks as pick
    join public.material_requisition_lines as line on line.id = pick.line_id
    where line.requisition_id = requisition.id and pick.delivery_id is null) as staged_pick_count
from public.material_requisitions as requisition
join public.production_orders as production_order on production_order.id = requisition.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.customers as customer on customer.id = production_order.customer_id
left join public.storage_locations as wip on wip.id = requisition.wip_location_id
left join public.profiles as requester on requester.id = requisition.created_by
left join public.profiles as deliverer on deliverer.id = requisition.delivered_by
left join public.profiles as receiver on receiver.id = requisition.received_by;
comment on view public.v_material_requisitions is 'ใบเบิก + ใบสั่งผลิต · จ่ายแล้ว/ส่งมอบแล้วกี่รายการ · จำนวนรอบ · รอบที่รอผลิตรับ';

create view public.v_requisition_picks
with (security_invoker = true)
as
select
  pick.*,
  lot.lot_number,
  location.code as source_location_code,
  coalesce(nullif(picker.nickname, ''), picker.full_name) as picked_by_name,
  delivery.round_number
from public.material_requisition_picks as pick
join public.lots as lot on lot.id = pick.lot_id
join public.storage_locations as location on location.id = pick.source_location_id
left join public.profiles as picker on picker.id = pick.created_by
left join public.material_requisition_deliveries as delivery on delivery.id = pick.delivery_id;

create view public.v_requisition_deliveries
with (security_invoker = true)
as
select
  delivery.*,
  wip.code as wip_location_code,
  coalesce(nullif(deliverer.nickname, ''), deliverer.full_name) as delivered_by_name,
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as received_by_name,
  coalesce(nullif(resolver.nickname, ''), resolver.full_name) as dispute_resolved_by_name
from public.material_requisition_deliveries as delivery
left join public.storage_locations as wip on wip.id = delivery.wip_location_id
left join public.profiles as deliverer on deliverer.id = delivery.delivered_by
left join public.profiles as receiver on receiver.id = delivery.received_by
left join public.profiles as resolver on resolver.id = delivery.dispute_resolved_by;
comment on view public.v_requisition_deliveries is 'รอบส่งมอบของใบเบิก + ผู้ส่ง ผู้รับ ผู้ปิดเรื่อง';

revoke all on public.v_material_requisitions, public.v_requisition_picks, public.v_requisition_deliveries from anon, public;
grant select on public.v_material_requisitions, public.v_requisition_picks, public.v_requisition_deliveries to authenticated;

-- #####################################################################
-- ส่วนที่ 2/2: 202612011010_cash_purchase_last_price.sql
-- #####################################################################

-- =====================================================================
-- Migration 20: ซื้อเงินสดด่วน → อัปเดต "ราคาซื้อล่าสุด" ของสาร (คำตอบคำถาม PR #10 ข้อ 2 แบบ ข)
-- ทำอะไร: decide_non_po_receipt() เมื่ออนุมัติใบรับเข้าไม่มี PO เหตุผล "ซื้อเงินสดด่วน" ที่กรอกต้นทุนต่อหน่วยไว้
--         → เพิ่มราคา last_purchase ของสาร (ที่มา "จาก NR-2026-0003 (ซื้อเงินสด)") ใช้ในต้นทุน BOM แบบราคาซื้อล่าสุด
-- กติกาสำคัญ: เหตุผลอื่น (ยกยอดตั้งต้น · ตัวอย่าง · คืนจากลูกค้า · อื่น ๆ) ไม่ใช่ราคาซื้อ → ไม่อัปเดต
--             อัปเดตหลังผู้จัดการ/ผู้บริหารอนุมัติเท่านั้น · ไม่กรอกต้นทุน = ไม่อัปเดต
-- ตัวอย่าง: ซื้อ M-0042 เงินสด 25 kg ต้นทุน 48 บาท/kg → อนุมัติ → ราคาซื้อล่าสุด M-0042 = 48
-- Rollback: supabase/rollbacks/202612011010_cash_purchase_last_price.rollback.sql
-- =====================================================================

create or replace function public.decide_non_po_receipt(
  target_receipt_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.non_po_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_receipt public.non_po_receipts;
  clean_note text := nullif(btrim(note), '');
  quarantine_balance record;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติรับเข้าไม่มี PO ได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_receipt from public.non_po_receipts where id = target_receipt_id for update;
  if saved_receipt.id is null or saved_receipt.status <> 'pending_approval' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  if saved_receipt.created_by = auth.uid() then
    raise exception 'อนุมัติใบของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  if not approve then
    -- ไม่อนุมัติ: เอายอดออกจากกักกัน (ของไม่ถูกรับเข้าระบบ) · Lot เป็น "ไม่ผ่าน"
    for quarantine_balance in
      select balance.lot_id, balance.location_id, balance.quantity
      from public.non_po_receipt_lines as line
      join public.v_lot_location_balances as balance on balance.lot_id = line.lot_id
      join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
      where line.receipt_id = target_receipt_id and balance.quantity > 0
    loop
      perform public.record_stock_movement(quarantine_balance.lot_id, 'non_po_rejected', quarantine_balance.location_id,
        null, quarantine_balance.quantity, 'ไม่อนุมัติรับเข้าไม่มี PO', clean_note, device);
    end loop;
    update public.lots set status = 'rejected', status_changed_at = now(), status_changed_by = auth.uid()
    where id in (select lot_id from public.non_po_receipt_lines where receipt_id = target_receipt_id);
  end if;
  -- ซื้อเงินสดด่วน: อนุมัติแล้วต้นทุนต่อหน่วยเป็น "ราคาซื้อล่าสุด" ของสาร (คำตอบ PR #10 ข้อ 2 แบบ ข)
  if approve and saved_receipt.reason_code = 'cash_purchase' then
    insert into public.material_prices (material_id, supplier_id, price_type, unit_price, effective_from, notes)
    select line.material_id, saved_receipt.supplier_id, 'last_purchase', cost.unit_cost,
           (now() at time zone 'Asia/Bangkok')::date, 'จาก ' || saved_receipt.document_number || ' (ซื้อเงินสด)'
    from public.non_po_receipt_lines as line
    join public.lot_unit_costs as cost on cost.lot_id = line.lot_id
    where line.receipt_id = target_receipt_id;
  end if;
  update public.non_po_receipts
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note
  where id = target_receipt_id
  returning * into saved_receipt;
  return saved_receipt;
end;
$$;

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
  ('202612011000', 'requisition_rounds_lead_days'),
  ('202612011010', 'cash_purchase_last_price')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612011000', '202612011010')) <> 2 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
