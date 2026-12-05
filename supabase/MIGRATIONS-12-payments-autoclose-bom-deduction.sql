-- =====================================================================
-- MIGRATIONS-12 — ชุดที่ 12: รับเงินหลายงวด · ปิด PO ลูกค้า/ใบสั่งผลิตอัตโนมัติ · ตัดเศษรอแพ็คเป็นของเสีย · ตัดสต็อค BOM+FIFO
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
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
--   1. 202612061000_payments_autoclose_bom_deduction.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000')) <> 24 then
    raise exception 'ต้องรัน MIGRATIONS-11-packing-shipping-billing.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612061000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612061000_payments_autoclose_bom_deduction.sql
-- #####################################################################

-- =====================================================================
-- Migration 25: รับเงินหลายงวด · ปิด PO ลูกค้า/ใบสั่งผลิตอัตโนมัติ · ตัดเศษรอแพ็คเป็นของเสีย · ตัดสต็อค BOM+FIFO
--               (คำตอบ PR #15 ข้อ 3-5 + Blueprint 4.7 "ตัดสต็อค BOM+FIFO แบบ v1 ยังมีเป็นเมนูแยก")
-- ทำอะไร:
--   1) billing_payments  รับเงินหลายงวดต่อใบวางบิล: วันที่ ยอดรับ หัก ณ ที่จ่าย วิธี หมายเหตุ · ยกเลิกงวดที่บันทึกผิดได้ (เหตุผล)
--                        สถานะใบวางบิล: billed วางบิลแล้ว → partially_paid รับบางส่วน → paid รับครบ
--   2) ปิดอัตโนมัติ      ใบสั่งผลิต "แพ็คแล้ว" + FG ของใบนี้ส่งออกหมด → "ส่งแล้ว/ปิดงาน"
--                        PO ลูกค้า ส่งครบทุกรายการ + ใบส่งของทุกใบอยู่ในใบวางบิลที่รับเงินครบ → "ปิด (ส่งครบ)"
--                        ผู้บริหารเปิดกลับได้พร้อมเหตุผล (ไทม์ไลน์ + audit) · customer_po_events ไทม์ไลน์ PO ลูกค้า
--   3) write_off_wip_fg  ตัดเศษที่ค้างห้องรอแพ็คเป็นของเสีย (เหตุผล + รูปบังคับ) → ห้องของเสีย/ทำลาย
--   4) ตัดสต็อค BOM+FIFO (SD-2026-0001) เมนูแยกสำหรับงานด่วน/ทดลอง/R&D: SKU + จำนวน (ซอง/Batch)
--                        → สาร (Code) จาก BOM active × Loss % → ผู้จัดการ/ผู้บริหารอนุมัติ → ตัด Lot ตาม FIFO จากคลังหลัก
--                        ไปห้อง WIP ที่เลือก หรือ "ใช้ไปเลย" (ไม่ผ่านใบเบิก/Batch) · เหตุผลบังคับ · ย้อนรอยได้
-- กติกาสำคัญ:
--   - ยอดเงินทุกงวดอยู่ตารางลับ เห็นเฉพาะผู้บริหาร/การเงิน (can_see_billing)
--   - ยอดสต็อกทุกชนิดยังมาจาก stock_movements (ตัดสต็อค BOM = transfer/consume ปกติ)
-- Rollback: supabase/rollbacks/202612061000_payments_autoclose_bom_deduction.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) รับเงินหลายงวด
-- ---------------------------------------------------------------------
alter table public.billing_notes drop constraint billing_notes_status_check;
alter table public.billing_notes add constraint billing_notes_status_check
  check (status in ('billed', 'partially_paid', 'paid', 'cancelled'));
comment on column public.billing_notes.paid_on is 'วันที่รับเงินงวดสุดท้าย (ตอนรับครบ) — รายละเอียดทุกงวดอยู่ billing_payments';
comment on column public.billing_notes.paid_amount is 'ยอดรับรวมทุกงวด (รวมหัก ณ ที่จ่าย) ตอนรับครบ';

create table public.billing_payments (
  id uuid primary key default gen_random_uuid(),
  billing_note_id uuid not null references public.billing_notes (id),
  paid_on date not null,
  amount numeric(14, 2) not null check (amount >= 0),                     -- เงินที่ได้รับจริง
  withholding_amount numeric(14, 2) not null default 0 check (withholding_amount >= 0),  -- หัก ณ ที่จ่าย
  payment_method text not null check (payment_method in ('transfer', 'cash', 'cheque', 'other')),
  note text,
  device text,
  voided_at timestamptz,
  voided_by uuid,
  void_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (amount + withholding_amount > 0),
  check (voided_at is null or nullif(btrim(void_reason), '') is not null)
);
comment on table public.billing_payments is 'รับเงินแต่ละงวดของใบวางบิล (วันที่ ยอด หัก ณ ที่จ่าย วิธี) — ยกเลิกงวดได้แต่ไม่ลบ';
create index billing_payments_note_idx on public.billing_payments (billing_note_id);

-- ใบที่รับเงินแล้วจาก PR #15 (รับครั้งเดียว) → ย้ายเป็นงวดที่ 1 (ส่วนต่างจากยอดบิล = หัก ณ ที่จ่าย ตามที่หมายเหตุไว้)
insert into public.billing_payments (billing_note_id, paid_on, amount, withholding_amount, payment_method, note, created_at, created_by)
select id, paid_on, paid_amount, greatest(total_amount - paid_amount, 0), payment_method,
       coalesce(payment_note, 'ย้ายจากการรับเงินครั้งเดียว (ชุด 11)'), coalesce(paid_recorded_at, now()), paid_recorded_by
from public.billing_notes where status = 'paid';

-- ---------------------------------------------------------------------
-- 2) ไทม์ไลน์ PO ลูกค้า + ด่านเปิดกลับ
-- ---------------------------------------------------------------------
create table public.customer_po_events (
  id uuid primary key default gen_random_uuid(),
  customer_po_id uuid not null references public.customer_purchase_orders (id),
  event_type text not null check (event_type in ('auto_completed', 'reopened')),
  from_status text,
  to_status text,
  note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.customer_po_events is 'ไทม์ไลน์ PO ลูกค้า: ปิดอัตโนมัติ (ส่งครบ + รับเงินครบ) · ผู้บริหารเปิดกลับ (เหตุผล)';
create index customer_po_events_po_idx on public.customer_po_events (customer_po_id, created_at);

-- ---------------------------------------------------------------------
-- 3) ตัดสต็อค BOM+FIFO
-- ---------------------------------------------------------------------
insert into public.document_types (code, name_th, prefix) values ('stock_deduction', 'ตัดสต็อค BOM', 'SD')
on conflict (code) do nothing;

create table public.bom_stock_deductions (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,                 -- SD-2026-0001
  sku_id uuid not null references public.skus (id),
  bom_id uuid not null references public.boms (id),     -- BOM active ตอนขอ (ตรึง)
  quantity_unit text not null check (quantity_unit in ('base_units', 'batches')),
  requested_quantity numeric(14, 4) not null check (requested_quantity > 0),
  batch_factor numeric(14, 6) not null check (batch_factor > 0),   -- = จำนวน Batch (เช่น 3,000 ซอง ÷ 9,000 = 0.333333)
  purpose text not null check (purpose in ('urgent', 'trial', 'rd', 'other')),
  reason text not null check (btrim(reason) <> ''),
  destination_location_id uuid references public.storage_locations (id),   -- null = ใช้ไปเลย (ตัดออกจากสต็อก)
  -- pending_approval รออนุมัติ · executed อนุมัติ+ตัดแล้ว · rejected ไม่อนุมัติ · cancelled ยกเลิก
  status text not null default 'pending_approval' check (status in ('pending_approval', 'executed', 'rejected', 'cancelled')),
  request_device text,
  decided_at timestamptz,
  decided_by uuid,
  decision_device text,
  decision_note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status not in ('rejected', 'cancelled') or nullif(btrim(decision_note), '') is not null)
);
comment on table public.bom_stock_deductions is 'ตัดสต็อค BOM+FIFO แบบ v1 (เมนูแยก) — งานด่วน/ทดลอง/R&D ไม่ผ่านใบเบิก/Batch';
create index bom_stock_deductions_status_idx on public.bom_stock_deductions (status);
create trigger bom_stock_deductions_assign_number
  before insert or update on public.bom_stock_deductions
  for each row execute function public.assign_document_number('stock_deduction');

create table public.bom_stock_deduction_lines (
  id uuid primary key default gen_random_uuid(),
  deduction_id uuid not null references public.bom_stock_deductions (id),
  material_id uuid not null references public.materials (id),
  required_quantity numeric(14, 4) not null check (required_quantity > 0),   -- สูตร × Batch × (1 + Loss %)
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (deduction_id, material_id)
);

create table public.bom_stock_deduction_picks (
  id uuid primary key default gen_random_uuid(),
  line_id uuid not null references public.bom_stock_deduction_lines (id),
  lot_id uuid not null references public.lots (id),
  quantity numeric(14, 4) not null check (quantity > 0),
  stock_movement_id uuid not null references public.stock_movements (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index bom_stock_deduction_picks_line_idx on public.bom_stock_deduction_picks (line_id);
create index bom_stock_deduction_picks_lot_idx on public.bom_stock_deduction_picks (lot_id);

do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'billing_payments', 'customer_po_events', 'bom_stock_deductions', 'bom_stock_deduction_lines', 'bom_stock_deduction_picks'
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
      'create policy %I on public.%I for select to authenticated using (%s)',
      table_name || '_select', table_name,
      case when table_name = 'billing_payments' then 'public.can_see_billing()' else 'public.is_active_staff()' end);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 4) ฟังก์ชัน: รับเงินหลายงวด
-- ---------------------------------------------------------------------

-- คำนวณสถานะใบวางบิลจากงวดที่ยังไม่ยกเลิก (ใช้ภายใน)
-- ตัวอย่าง: บิล 24,075 · งวด 1 รับ 10,000 → รับบางส่วน · งวด 2 รับ 13,352.75 + หัก ณ ที่จ่าย 722.25 → รับครบ
create function public.refresh_billing_note_status(target_note_id uuid)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
  settled numeric;
  last_payment public.billing_payments;
begin
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.status = 'cancelled' then
    return saved_note;
  end if;
  select coalesce(sum(amount + withholding_amount), 0) into settled
  from public.billing_payments where billing_note_id = target_note_id and voided_at is null;
  select * into last_payment from public.billing_payments
  where billing_note_id = target_note_id and voided_at is null order by paid_on desc, created_at desc limit 1;
  update public.billing_notes
  set status = case when settled >= total_amount and settled > 0 then 'paid'
                    when settled > 0 then 'partially_paid' else 'billed' end,
      paid_on = case when settled >= total_amount and settled > 0 then last_payment.paid_on end,
      paid_amount = case when settled >= total_amount and settled > 0 then settled end,
      payment_method = case when settled >= total_amount and settled > 0 then last_payment.payment_method end,
      paid_recorded_at = case when settled >= total_amount and settled > 0 then last_payment.created_at end,
      paid_recorded_by = case when settled >= total_amount and settled > 0 then last_payment.created_by end
  where id = target_note_id
  returning * into saved_note;
  return saved_note;
end;
$$;
revoke all on function public.refresh_billing_note_status(uuid) from public, anon, authenticated;

drop function public.record_billing_payment(uuid, date, numeric, text, text);
-- บันทึกรับเงิน 1 งวด · ยอดรับ + หัก ณ ที่จ่าย ต้องไม่เกินยอดคงเหลือ · มีหัก ณ ที่จ่าย ต้องมีหมายเหตุ (เช่น 3% ค่าจ้างทำของ)
create function public.record_billing_payment(
  target_note_id uuid,
  paid_on date,
  paid_amount numeric,
  payment_method text,
  note text default null,
  withholding_amount numeric default 0,
  device text default null
)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
  outstanding numeric;
  withheld numeric := coalesce(withholding_amount, 0);
begin
  perform public.require_billing_position();
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status not in ('billed', 'partially_paid') then
    raise exception 'ใบวางบิลนี้ไม่ได้รอรับเงิน' using errcode = 'check_violation';
  end if;
  if paid_on is null or paid_amount is null or paid_amount < 0 or withheld < 0 or paid_amount + withheld <= 0 then
    raise exception 'กรอกวันที่และยอดรับเงิน' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีรับเงิน' using errcode = 'check_violation';
  end if;
  if withheld > 0 and nullif(btrim(note), '') is null then
    raise exception 'มีหัก ณ ที่จ่าย — ใส่หมายเหตุ (เช่น เลขหนังสือรับรอง 3%%)' using errcode = 'check_violation';
  end if;
  select saved_note.total_amount - coalesce(sum(payment.amount + payment.withholding_amount), 0) into outstanding
  from public.billing_payments as payment where payment.billing_note_id = target_note_id and payment.voided_at is null;
  if paid_amount + withheld > outstanding then
    raise exception using errcode = 'check_violation',
      message = 'ยอดเกินยอดคงเหลือ (' || trim(to_char(outstanding, 'FM999999990.00')) || ')';
  end if;
  insert into public.billing_payments (billing_note_id, paid_on, amount, withholding_amount, payment_method, note, device, created_by)
  values (target_note_id, record_billing_payment.paid_on, paid_amount, withheld, record_billing_payment.payment_method,
          nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid());
  return public.refresh_billing_note_status(target_note_id);
end;
$$;

-- ยกเลิกงวดที่บันทึกผิด (ไม่ลบ) · ใบที่ปิด PO ไปแล้วจะไม่เปิด PO คืนเอง (ผู้บริหารเปิดกลับเอง)
create function public.void_billing_payment(target_payment_id uuid, reason text)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  payment public.billing_payments;
begin
  perform public.require_billing_position();
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิกงวด' using errcode = 'check_violation';
  end if;
  select * into payment from public.billing_payments where id = target_payment_id for update;
  if payment.id is null or payment.voided_at is not null then
    raise exception 'ไม่พบงวดนี้ หรือยกเลิกไปแล้ว' using errcode = 'check_violation';
  end if;
  update public.billing_payments set voided_at = now(), voided_by = auth.uid(), void_reason = btrim(reason)
  where id = target_payment_id;
  return public.refresh_billing_note_status(payment.billing_note_id);
end;
$$;

-- ยกเลิกใบวางบิลได้เฉพาะยังไม่มีงวดรับเงิน
create or replace function public.cancel_billing_note(target_note_id uuid, reason text)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
begin
  perform public.require_billing_position();
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'billed' then
    raise exception 'ยกเลิกได้เฉพาะใบที่ยังไม่รับเงิน (มีงวดรับเงิน → ยกเลิกงวดก่อน)' using errcode = 'check_violation';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.billing_notes
  set status = 'cancelled', cancel_reason = btrim(reason), cancelled_at = now(), cancelled_by = auth.uid()
  where id = target_note_id returning * into saved_note;
  return saved_note;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) ปิดอัตโนมัติ + เปิดกลับ
-- ---------------------------------------------------------------------

-- ใบสั่งผลิต "แพ็คแล้ว" + Lot FG ของใบนี้ส่งออกแล้ว (มี fg_dispatch) และไม่เหลือในคลัง FG/รอแพ็ค → "ส่งแล้ว/ปิดงาน"
create function public.try_close_production_order(target_order_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if target_order_id is null
     or not exists (select 1 from public.production_orders where id = target_order_id and status = 'packed')
     or not exists (
       select 1 from public.stock_movements as movement
       join public.lots as lot on lot.id = movement.lot_id and lot.lot_kind = 'fg' and lot.production_order_id = target_order_id
       where movement.movement_type = 'fg_dispatch')
     or exists (
       select 1 from public.v_lot_location_balances as balance
       join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind in ('fg', 'wip_fg') and lot.production_order_id = target_order_id
       join public.storage_locations as location on location.id = balance.location_id
         and location.location_type in ('fg', 'awaiting_packing')
       where balance.quantity > 0) then
    return false;
  end if;
  update public.production_orders set status = 'shipped_closed' where id = target_order_id and status = 'packed';
  insert into public.production_order_events (production_order_id, event_type, from_status, to_status, note, created_by)
  values (target_order_id, 'status_changed', 'packed', 'shipped_closed', 'ส่ง FG ครบ (อัตโนมัติ)', auth.uid());
  return true;
end;
$$;
revoke all on function public.try_close_production_order(uuid) from public, anon, authenticated;

-- PO ลูกค้า: ทุกรายการส่งครบ (ใบส่งของที่ปล่อยแล้ว) + ใบส่งของทุกใบของ PO อยู่ในใบวางบิลที่รับเงินครบ → ปิด
-- ตัวอย่าง: สั่ง 59,400 · ส่ง 18,000 + 41,400 · วางบิล 2 ใบ รับครบทั้ง 2 ใบ → "ปิด (ส่งครบ)" + ไทม์ไลน์
create function public.try_close_customer_po(target_po_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if target_po_id is null
     or not exists (select 1 from public.customer_purchase_orders where id = target_po_id and status = 'open')
     or exists (
       select 1 from public.customer_po_items as item
       where item.customer_po_id = target_po_id
         and item.ordered_base_units > coalesce((
           select sum(note_item.base_units) from public.delivery_note_items as note_item
           join public.delivery_notes as note on note.id = note_item.delivery_note_id
             and note.status in ('released', 'in_transit', 'delivered')
           where note_item.customer_po_item_id = item.id), 0))
     or exists (
       select 1 from public.delivery_notes as note
       where note.status in ('released', 'in_transit', 'delivered')
         and (note.customer_po_id = target_po_id or exists (
               select 1 from public.delivery_note_items as note_item
               join public.customer_po_items as item on item.id = note_item.customer_po_item_id
               where note_item.delivery_note_id = note.id and item.customer_po_id = target_po_id))
         and not exists (
           select 1 from public.billing_note_items as bill_item
           join public.billing_notes as bill on bill.id = bill_item.billing_note_id and bill.status = 'paid'
           where bill_item.delivery_note_id = note.id)) then
    return false;
  end if;
  perform set_config('erp.customer_po_transition', 'auto', true);
  update public.customer_purchase_orders set status = 'completed' where id = target_po_id and status = 'open';
  perform set_config('erp.customer_po_transition', '', true);
  insert into public.customer_po_events (customer_po_id, event_type, from_status, to_status, note, created_by)
  values (target_po_id, 'auto_completed', 'open', 'completed', 'ส่งครบ + รับเงินครบ (อัตโนมัติ)', auth.uid());
  return true;
end;
$$;
revoke all on function public.try_close_customer_po(uuid) from public, anon, authenticated;

-- PO ลูกค้าที่เกี่ยวกับใบส่งของ (ผูกหัว PO หรือผูกรายการ PO)
create function public.delivery_note_customer_pos(target_note_id uuid)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select customer_po_id from public.delivery_notes where id = target_note_id and customer_po_id is not null
  union
  select item.customer_po_id from public.delivery_note_items as note_item
  join public.customer_po_items as item on item.id = note_item.customer_po_item_id
  where note_item.delivery_note_id = target_note_id
$$;
revoke all on function public.delivery_note_customer_pos(uuid) from public, anon, authenticated;

-- ใบส่งของปล่อยของแล้ว → ลองปิด PO ลูกค้า
create function public.delivery_notes_try_close_po()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  po_id uuid;
begin
  for po_id in select public.delivery_note_customer_pos(new.id) loop
    perform public.try_close_customer_po(po_id);
  end loop;
  return null;
end;
$$;
revoke all on function public.delivery_notes_try_close_po() from public, anon, authenticated;
create trigger delivery_notes_try_close_po
  after update of status on public.delivery_notes
  for each row when (new.status = 'released' and old.status is distinct from 'released')
  execute function public.delivery_notes_try_close_po();

-- ใบวางบิลรับเงินครบ → ลองปิด PO ลูกค้าของทุกใบส่งของในใบวางบิล
create function public.billing_notes_try_close_po()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  po_id uuid;
begin
  for po_id in
    select distinct public.delivery_note_customer_pos(item.delivery_note_id)
    from public.billing_note_items as item where item.billing_note_id = new.id
  loop
    perform public.try_close_customer_po(po_id);
  end loop;
  return null;
end;
$$;
revoke all on function public.billing_notes_try_close_po() from public, anon, authenticated;
create trigger billing_notes_try_close_po
  after update of status on public.billing_notes
  for each row when (new.status = 'paid' and old.status is distinct from 'paid')
  execute function public.billing_notes_try_close_po();

-- ด่าน: PO ลูกค้า "ปิด → เปิด" ทำได้ผ่าน reopen_customer_po() เท่านั้น (ผู้บริหาร + เหตุผล)
create function public.guard_customer_po_reopen()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.status = 'completed' and new.status <> 'completed'
     and coalesce(current_setting('erp.customer_po_transition', true), '') <> 'reopen' then
    raise exception 'PO ที่ปิดแล้ว เปิดกลับได้เฉพาะผู้บริหาร พร้อมเหตุผล (ปุ่ม "เปิด PO กลับ")'
      using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_customer_po_reopen() from public, anon, authenticated;
create trigger customer_purchase_orders_guard_reopen
  before update of status on public.customer_purchase_orders
  for each row execute function public.guard_customer_po_reopen();

create function public.reopen_customer_po(target_po_id uuid, reason text)
returns public.customer_purchase_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_po public.customer_purchase_orders;
begin
  if not public.has_position('executive') then
    raise exception 'เปิด PO ลูกค้ากลับได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการเปิดกลับ' using errcode = 'check_violation';
  end if;
  select * into saved_po from public.customer_purchase_orders where id = target_po_id for update;
  if saved_po.id is null or saved_po.status <> 'completed' then
    raise exception 'PO นี้ไม่ได้ปิดอยู่' using errcode = 'check_violation';
  end if;
  perform set_config('erp.customer_po_transition', 'reopen', true);
  update public.customer_purchase_orders set status = 'open' where id = target_po_id returning * into saved_po;
  perform set_config('erp.customer_po_transition', '', true);
  insert into public.customer_po_events (customer_po_id, event_type, from_status, to_status, note, created_by)
  values (target_po_id, 'reopened', 'completed', 'open', btrim(reason), auth.uid());
  return saved_po;
end;
$$;

-- ผู้บริหารเปิดใบสั่งผลิตที่ "ส่งแล้ว/ปิดงาน" กลับเป็น "แพ็คแล้ว" (เหตุผลลงไทม์ไลน์)
create function public.reopen_production_order(target_order_id uuid, reason text)
returns public.production_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_order public.production_orders;
begin
  if not public.has_position('executive') then
    raise exception 'เปิดใบสั่งผลิตกลับได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการเปิดกลับ' using errcode = 'check_violation';
  end if;
  select * into saved_order from public.production_orders where id = target_order_id for update;
  if saved_order.id is null or saved_order.status <> 'shipped_closed' then
    raise exception 'ใบสั่งผลิตนี้ไม่ได้ปิดงานอยู่' using errcode = 'check_violation';
  end if;
  update public.production_orders set status = 'packed' where id = target_order_id returning * into saved_order;
  insert into public.production_order_events (production_order_id, event_type, from_status, to_status, note, created_by)
  values (target_order_id, 'status_changed', 'shipped_closed', 'packed', 'ผู้บริหารเปิดกลับ: ' || btrim(reason), auth.uid());
  return saved_order;
end;
$$;

-- ของออกจาก WIP → ลองปิดการผลิต · ออกจากรอแพ็ค → ลองปิดการแพ็ค · FG ออกจากคลัง FG → ลองปิดใบสั่งผลิต (ส่งครบ)
create or replace function public.stock_movements_try_complete_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id uuid;
  source_type text;
begin
  select production_order_id, location_type into order_id, source_type
  from public.storage_locations where id = new.from_location_id;
  if source_type = 'wip' and order_id is not null then
    perform public.try_complete_production_order(order_id);
  elsif source_type = 'awaiting_packing' then
    select production_order_id into order_id from public.lots where id = new.lot_id and lot_kind = 'wip_fg';
    perform public.try_complete_packing(order_id);
    perform public.try_close_production_order(order_id);
  elsif source_type = 'fg' then
    select production_order_id into order_id from public.lots where id = new.lot_id and lot_kind = 'fg';
    perform public.try_close_production_order(order_id);
  end if;
  return null;
end;
$$;

-- ---------------------------------------------------------------------
-- 6) ตัดเศษรอแพ็คเป็นของเสีย (คำตอบ PR #15 ข้อ 5)
--   ตัวอย่าง: แพ็คแล้ว 66 ลัง เหลือเศษ 15 ซอง (ซองยับ) → ตัด 15 ซองเข้าห้องของเสีย เหตุผล "ซองยับ แพ็คไม่ได้" + รูป
--   base_units ว่าง = ตัดเศษทั้งหมดของใบสั่งผลิตนี้ · ห้องรอแพ็คว่าง + ผลิตครบ → ใบสั่งผลิต "แพ็คแล้ว" อัตโนมัติ
-- ---------------------------------------------------------------------
create function public.write_off_wip_fg(
  target_order_id uuid,
  reason text,
  photo_paths text[],
  base_units integer default null,
  device text default null
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  scrap_id uuid := public.default_location('scrap');
  available numeric;
  remaining numeric;
  take numeric;
  source record;
  movement public.stock_movements;
  first_movement uuid;
  written numeric := 0;
begin
  if not public.has_position('executive', 'factory_manager', 'packing') then
    raise exception 'ตัดเศษได้เฉพาะฝ่ายแพ็ค ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลที่ตัดเศษเป็นของเสีย' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปเศษก่อนตัดเป็นของเสีย (บังคับ)' using errcode = 'check_violation';
  end if;
  if scrap_id is null then
    raise exception 'ยังไม่มีห้องของเสีย/ทำลาย' using errcode = 'check_violation';
  end if;
  select coalesce(sum(balance.quantity), 0) into available
  from public.v_lot_location_balances as balance
  join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'wip_fg' and lot.production_order_id = target_order_id
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'awaiting_packing';
  if available <= 0 then
    raise exception 'ไม่มีเศษค้างห้องรอแพ็ค' using errcode = 'check_violation';
  end if;
  if base_units is not null and (base_units <= 0 or base_units > available) then
    raise exception using errcode = 'check_violation',
      message = 'จำนวนต้องมากกว่า 0 และไม่เกินเศษที่ค้าง (' || trim(to_char(available, 'FM999999990')) || ')';
  end if;
  remaining := coalesce(base_units, available);
  -- ตัดจาก Batch หลังสุดก่อน (เศษมักอยู่ Batch สุดท้าย)
  for source in
    select balance.lot_id, balance.location_id, balance.quantity
    from public.v_lot_location_balances as balance
    join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'wip_fg' and lot.production_order_id = target_order_id
    join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'awaiting_packing'
    left join public.production_batches as batch on batch.id = lot.production_batch_id
    where balance.quantity > 0
    order by batch.batch_index desc nulls last, lot.lot_number desc
  loop
    exit when remaining <= 0;
    take := least(remaining, source.quantity);
    movement := public.record_stock_movement(source.lot_id, 'scrap', source.location_id, scrap_id, take,
      'ตัดเศษรอแพ็คเป็นของเสีย', btrim(reason), left(nullif(btrim(device), ''), 300), target_order_id);
    first_movement := coalesce(first_movement, movement.id);
    remaining := remaining - take;
    written := written + take;
  end loop;
  perform public.attach_files('stock_movement', first_movement, photo_paths, false, 'รูปเศษรอแพ็ค → ของเสีย');
  return written;
end;
$$;

-- ---------------------------------------------------------------------
-- 7) ตัดสต็อค BOM+FIFO
-- ---------------------------------------------------------------------

-- ขอตัดสต็อค · quantity_unit 'base_units' = จำนวนซอง · 'batches' = จำนวน Batch
-- ตัวอย่าง: SKU 9,000 ซอง/Batch · ขอ 3,000 ซอง → 0.333333 Batch · M-0017 สูตร 122.4 kg/Batch Loss 2%
--          → ต้องใช้ 122.4 × 0.333333 × 1.02 = 41.616 kg (บรรจุภัณฑ์ไม่คูณ Loss)
create function public.request_bom_stock_deduction(
  target_sku_id uuid,
  quantity numeric,
  quantity_unit text,
  purpose text,
  reason text,
  destination_location_id uuid default null,
  device text default null
)
returns public.bom_stock_deductions
language plpgsql
security definer
set search_path = ''
as $$
declare
  active_bom public.boms;
  factor numeric;
  destination_type text;
  saved_row public.bom_stock_deductions;
begin
  if not public.has_position('executive', 'factory_manager', 'rd', 'planner', 'production', 'warehouse') then
    raise exception 'ขอตัดสต็อค BOM ได้เฉพาะคลัง ผลิต วางแผน R&D ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if quantity is null or quantity <= 0 then
    raise exception 'กรอกจำนวนมากกว่า 0' using errcode = 'check_violation';
  end if;
  if coalesce(quantity_unit, '') not in ('base_units', 'batches') then
    raise exception 'เลือกหน่วย (ซอง หรือ Batch)' using errcode = 'check_violation';
  end if;
  if coalesce(purpose, '') not in ('urgent', 'trial', 'rd', 'other') then
    raise exception 'เลือกประเภทงาน' using errcode = 'check_violation';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผล (บังคับ)' using errcode = 'check_violation';
  end if;
  select * into active_bom from public.boms where sku_id = target_sku_id and status = 'active' limit 1;
  if active_bom.id is null then
    raise exception 'SKU นี้ยังไม่มี BOM ที่ใช้งานอยู่' using errcode = 'check_violation';
  end if;
  if destination_location_id is not null then
    select location_type into destination_type from public.storage_locations where id = destination_location_id and is_active;
    if destination_type is distinct from 'wip' then
      raise exception 'ปลายทางต้องเป็นห้อง WIP (หรือ "ใช้ไปเลย")' using errcode = 'check_violation';
    end if;
  end if;
  factor := case when quantity_unit = 'batches' then quantity
                 else quantity / nullif(active_bom.output_base_units_per_batch, 0) end;
  if factor is null or factor <= 0 then
    raise exception 'BOM ยังไม่ได้ตั้งจำนวนซองต่อ Batch' using errcode = 'check_violation';
  end if;
  insert into public.bom_stock_deductions (sku_id, bom_id, quantity_unit, requested_quantity, batch_factor, purpose, reason,
                                           destination_location_id, request_device, created_by)
  values (target_sku_id, active_bom.id, quantity_unit, quantity, round(factor, 6), purpose, btrim(reason),
          destination_location_id, left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  insert into public.bom_stock_deduction_lines (deduction_id, material_id, required_quantity, created_by)
  select saved_row.id, line.material_id, round(sum(line.quantity_per_batch * factor *
           case when item.usage_basis = 'per_batch' then 1 + active_bom.loss_allowance_percent / 100 else 1 end), 4), auth.uid()
  from public.v_bom_item_quantities as line
  join public.bom_items as item on item.id = line.bom_item_id
  where line.bom_id = active_bom.id
  group by line.material_id
  having sum(line.quantity_per_batch) > 0;
  return saved_row;
end;
$$;

-- อนุมัติ → ตัด Lot ผ่าน QC ในคลังหลักตาม FIFO (รับก่อน → วันหมดอายุ → เลข Lot) · ไม่พอ = อนุมัติไม่ได้
-- ปลายทาง WIP = transfer · ใช้ไปเลย = consume · อนุมัติใบตัวเองไม่ได้ · ไม่อนุมัติต้องมีเหตุผล
create function public.decide_bom_stock_deduction(target_deduction_id uuid, approve boolean, note text default null, device text default null)
returns public.bom_stock_deductions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.bom_stock_deductions;
  line public.bom_stock_deduction_lines;
  source record;
  remaining numeric;
  take numeric;
  movement public.stock_movements;
  material_code text;
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติตัดสต็อคได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_row from public.bom_stock_deductions where id = target_deduction_id for update;
  if saved_row.id is null or saved_row.status <> 'pending_approval' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  if saved_row.created_by = auth.uid() then
    raise exception 'อนุมัติใบของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve then
    if nullif(btrim(note), '') is null then
      raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
    end if;
    update public.bom_stock_deductions
    set status = 'rejected', decided_at = now(), decided_by = auth.uid(), decision_device = clean_device, decision_note = btrim(note)
    where id = target_deduction_id returning * into saved_row;
    return saved_row;
  end if;
  for line in select * from public.bom_stock_deduction_lines where deduction_id = target_deduction_id order by created_at loop
    remaining := line.required_quantity;
    for source in
      select balance.lot_id, balance.location_id, balance.quantity
      from public.v_lot_location_balances as balance
      join public.lots as lot on lot.id = balance.lot_id and lot.material_id = line.material_id and lot.status = 'released'
      join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'main'
      where balance.quantity > 0
      order by lot.received_at, lot.expiry_date nulls last, lot.lot_number, location.sort_order
    loop
      exit when remaining <= 0;
      take := least(remaining, source.quantity);
      movement := public.record_stock_movement(source.lot_id,
        case when saved_row.destination_location_id is null then 'consume' else 'transfer' end,
        source.location_id, saved_row.destination_location_id, take,
        'ตัดสต็อค BOM (' || saved_row.document_number || ')', saved_row.reason, clean_device);
      insert into public.bom_stock_deduction_picks (line_id, lot_id, quantity, stock_movement_id, created_by)
      values (line.id, source.lot_id, take, movement.id, auth.uid());
      remaining := remaining - take;
    end loop;
    if remaining > 0 then
      select code into material_code from public.materials where id = line.material_id;
      raise exception using errcode = 'check_violation',
        message = material_code || ' ในคลังหลักไม่พอ (ขาด ' || trim(to_char(remaining, 'FM999999990.####')) || ') — อนุมัติไม่ได้';
    end if;
  end loop;
  update public.bom_stock_deductions
  set status = 'executed', decided_at = now(), decided_by = auth.uid(), decision_device = clean_device,
      decision_note = nullif(btrim(note), '')
  where id = target_deduction_id returning * into saved_row;
  return saved_row;
end;
$$;

create function public.cancel_bom_stock_deduction(target_deduction_id uuid, reason text)
returns public.bom_stock_deductions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.bom_stock_deductions;
begin
  select * into saved_row from public.bom_stock_deductions where id = target_deduction_id for update;
  if saved_row.id is null or saved_row.status <> 'pending_approval' then
    raise exception 'ยกเลิกได้เฉพาะใบที่ยังรออนุมัติ' using errcode = 'check_violation';
  end if;
  if saved_row.created_by is distinct from auth.uid() and not public.has_position('executive', 'factory_manager') then
    raise exception 'ยกเลิกได้เฉพาะผู้ขอ ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(cancel_bom_stock_deduction.reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.bom_stock_deductions
  set status = 'cancelled', decided_at = now(), decided_by = auth.uid(), decision_note = btrim(cancel_bom_stock_deduction.reason)
  where id = target_deduction_id returning * into saved_row;
  return saved_row;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.record_billing_payment(uuid, date, numeric, text, text, numeric, text)',
    'public.void_billing_payment(uuid, text)',
    'public.reopen_customer_po(uuid, text)',
    'public.reopen_production_order(uuid, text)',
    'public.write_off_wip_fg(uuid, text, text[], integer, text)',
    'public.request_bom_stock_deduction(uuid, numeric, text, text, text, uuid, text)',
    'public.decide_bom_stock_deduction(uuid, boolean, text, text)',
    'public.cancel_bom_stock_deduction(uuid, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 8) Views
-- ---------------------------------------------------------------------

-- ใบวางบิล + รับแล้ว/คงเหลือ (คอลัมน์ใหม่ต่อท้าย) · สถานะเงินเพิ่ม partially_paid (รับบางส่วน — ยังนับเกิน/ใกล้กำหนดได้)
create or replace view public.v_billing_notes
with (security_invoker = true)
as
with settled as (
  select billing_note_id, sum(amount) as received_amount, sum(withholding_amount) as withheld_amount,
         count(*) as payment_count, max(paid_on) as last_paid_on
  from public.billing_payments where voided_at is null
  group by billing_note_id
)
select
  note.*,
  customer.name as customer_name,
  customer.address as customer_address,
  customer.tax_id as customer_tax_id,
  note.due_date - (now() at time zone 'Asia/Bangkok')::date as days_until_due,
  case
    when note.status = 'paid' then 'paid'
    when note.status = 'cancelled' then 'cancelled'
    when note.due_date < (now() at time zone 'Asia/Bangkok')::date then 'overdue'
    when note.due_date <= (now() at time zone 'Asia/Bangkok')::date + 7 then 'due_soon'
    when note.status = 'partially_paid' then 'partially_paid'
    else 'billed'
  end as payment_state,
  (select string_agg(distinct delivery.document_number, ', ')
   from public.billing_note_items as item join public.delivery_notes as delivery on delivery.id = item.delivery_note_id
   where item.billing_note_id = note.id) as delivery_note_numbers,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as paid_recorded_by_name,
  coalesce(settled.received_amount, 0) as received_amount,
  coalesce(settled.withheld_amount, 0) as withheld_amount,
  case when note.status = 'cancelled' then 0
       else note.total_amount - coalesce(settled.received_amount, 0) - coalesce(settled.withheld_amount, 0) end as outstanding_amount,
  coalesce(settled.payment_count, 0) as payment_count,
  settled.last_paid_on
from public.billing_notes as note
join public.customers as customer on customer.id = note.customer_id
left join public.profiles as creator on creator.id = note.created_by
left join public.profiles as receiver on receiver.id = note.paid_recorded_by
left join settled on settled.billing_note_id = note.id
where public.can_see_billing();
comment on view public.v_billing_notes is 'ใบวางบิล + สถานะเงิน + รับแล้ว/คงเหลือ — เฉพาะผู้บริหาร/การเงิน';

create view public.v_billing_payments
with (security_invoker = true)
as
select
  payment.*,
  coalesce(nullif(recorder.nickname, ''), recorder.full_name) as recorded_by_name,
  coalesce(nullif(voider.nickname, ''), voider.full_name) as voided_by_name
from public.billing_payments as payment
left join public.profiles as recorder on recorder.id = payment.created_by
left join public.profiles as voider on voider.id = payment.voided_by
where public.can_see_billing();

create view public.v_customer_po_events
with (security_invoker = true)
as
select event.*, coalesce(nullif(actor.nickname, ''), actor.full_name) as created_by_name
from public.customer_po_events as event
left join public.profiles as actor on actor.id = event.created_by;

-- ตัดสต็อค BOM: หัว + ชื่อผู้ขอ/ผู้อนุมัติ + ปลายทาง
create view public.v_bom_stock_deductions
with (security_invoker = true)
as
select
  deduction.*,
  sku.code as sku_code,
  sku.name as sku_name,
  bom.version as bom_version,
  bom.loss_allowance_percent,
  bom.output_base_units_per_batch,
  round(deduction.batch_factor * bom.output_base_units_per_batch) as base_units,
  location.code as destination_code,
  (select count(*) from public.bom_stock_deduction_lines as line where line.deduction_id = deduction.id) as line_count,
  coalesce(nullif(requester.nickname, ''), requester.full_name) as created_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as decided_by_name
from public.bom_stock_deductions as deduction
join public.skus as sku on sku.id = deduction.sku_id
join public.boms as bom on bom.id = deduction.bom_id
left join public.storage_locations as location on location.id = deduction.destination_location_id
left join public.profiles as requester on requester.id = deduction.created_by
left join public.profiles as decider on decider.id = deduction.decided_by;

-- รายการสาร (Code) · ต้องใช้ · ใช้ได้ในคลังหลักตอนนี้ (ผ่าน QC) · พอ/ไม่พอ · ตัดแล้ว
create view public.v_bom_stock_deduction_lines
with (security_invoker = true)
as
select
  line.*,
  material.code as material_code,
  material.stock_unit,
  coalesce((
    select sum(balance.quantity) from public.v_lot_location_balances as balance
    join public.lots as lot on lot.id = balance.lot_id and lot.material_id = line.material_id and lot.status = 'released'
    join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'main'
  ), 0) as available_quantity,
  coalesce((select sum(pick.quantity) from public.bom_stock_deduction_picks as pick where pick.line_id = line.id), 0) as deducted_quantity
from public.bom_stock_deduction_lines as line
join public.materials as material on material.id = line.material_id;
comment on view public.v_bom_stock_deduction_lines is 'รายการสารของใบตัดสต็อค BOM (Code + ปริมาณ · ไม่มีชื่อสาร/% สูตร)';

create view public.v_bom_stock_deduction_picks
with (security_invoker = true)
as
select
  pick.*,
  line.deduction_id,
  material.code as material_code,
  material.stock_unit,
  lot.lot_number,
  movement.movement_type,
  movement.created_at as moved_at
from public.bom_stock_deduction_picks as pick
join public.bom_stock_deduction_lines as line on line.id = pick.line_id
join public.materials as material on material.id = line.material_id
join public.lots as lot on lot.id = pick.lot_id
join public.stock_movements as movement on movement.id = pick.stock_movement_id;

revoke all on public.v_billing_payments, public.v_customer_po_events, public.v_bom_stock_deductions,
  public.v_bom_stock_deduction_lines, public.v_bom_stock_deduction_picks from anon, public;
grant select on public.v_billing_payments, public.v_customer_po_events, public.v_bom_stock_deductions,
  public.v_bom_stock_deduction_lines, public.v_bom_stock_deduction_picks to authenticated;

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
  ('202612061000', 'payments_autoclose_bom_deduction')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612061000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
