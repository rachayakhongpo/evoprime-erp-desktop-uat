-- =====================================================================
-- MIGRATIONS-06 — ชุดที่ 6: เลขเอกสารปี ค.ศ. · อนุมัติส่งออก FG · รับเข้าไม่มี PO · ใบเบิกวัตถุดิบ (เฟส 2 ชุด B)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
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
--   1. 202611301000_document_year_fg_dispatch_approval.sql
--   2. 202611301010_non_po_receipts.sql
--   3. 202611301020_material_requisitions.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020')) <> 15 then
    raise exception 'ต้องรัน MIGRATIONS-05-inventory.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202611301000', '202611301010', '202611301020')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/3: 202611301000_document_year_fg_dispatch_approval.sql
-- #####################################################################

-- =====================================================================
-- Migration 16: เลขเอกสารใช้ปี ค.ศ. + ส่งออก FG ด้วยมือต้องอนุมัติ (คำตอบ PR #9 ข้อ 1 และ 3)
-- ทำอะไร:
--   1) เลขเอกสารทุกชนิด (CPO MO PR PO GR + ชนิดใหม่) ใช้ปี ค.ศ. 4 หลัก: PO-2026-0001
--      เอกสารที่ออกไปแล้วด้วยเลข 2569 คงเดิม (เลขแก้ไม่ได้อยู่แล้ว) · เลขรันของปี ค.ศ. เริ่ม 0001 ใหม่
--      ตัวนับเดิมของปี 2569 ยังอยู่ (ไม่ลบข้อมูล) แต่ไม่ถูกใช้อีก
--   2) ส่งออก FG ด้วยมือ (ส่งลูกค้า/ตัวอย่าง/ของเสีย) = คำขอ → ผู้จัดการ/ผู้บริหารอนุมัติก่อน (การ์ดในงานของฉัน)
--      อนุมัติแล้วระบบสร้าง movement ให้ (ฟังก์ชัน dispatch_fg เดิม — หน้าเว็บเรียกตรงไม่ได้อีก)
--   3) รูปแนบรองรับเอกสารชนิดใหม่ของชุด 6 (คำขอส่ง FG · รับเข้าไม่มี PO · จ่ายของตามใบเบิก)
-- กติกาสำคัญ: บันทึกผู้ขอ/ผู้อนุมัติ ชื่อ เวลา อุปกรณ์ · ไม่อนุมัติต้องมีเหตุผล · ห้ามอนุมัติคำขอของตัวเอง
-- Rollback: supabase/rollbacks/202611301000_document_year_fg_dispatch_approval.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ปีของเลขเอกสาร: พ.ศ. → ค.ศ.
-- ---------------------------------------------------------------------
alter table public.document_number_counters rename column buddhist_year to document_year;
alter table public.document_number_counters drop constraint document_number_counters_buddhist_year_check;
alter table public.document_number_counters add constraint document_number_counters_document_year_check
  check (document_year between 2000 and 2700);
comment on column public.document_number_counters.document_year is
  'ปีของเลขเอกสาร — ตั้งแต่ชุด 6 ใช้ ค.ศ. (2026) · แถวปี 2569 คือตัวนับเดิมก่อนเปลี่ยน (ไม่ถูกใช้แล้ว)';

-- ตัวอย่าง: ('purchase_order') ครั้งแรกของปี 2026 (เวลาไทย) → 'PO-2026-0001'
create or replace function public.next_document_number(target_document_type text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  calendar_year integer := extract(year from (now() at time zone 'Asia/Bangkok'))::integer;
  document_prefix text;
  running_number integer;
begin
  select prefix into document_prefix from public.document_types where code = target_document_type;
  if document_prefix is null then
    raise exception 'ไม่รู้จักชนิดเอกสาร %', target_document_type;
  end if;

  insert into public.document_number_counters (document_type_code, document_year, last_number)
  values (target_document_type, calendar_year, 1)
  on conflict (document_type_code, document_year)
  do update set last_number = public.document_number_counters.last_number + 1, updated_at = now()
  returning last_number into running_number;

  return document_prefix || '-' || calendar_year || '-' || case
    when running_number < 10000 then lpad(running_number::text, 4, '0')
    else running_number::text
  end;
end;
$$;
revoke all on function public.next_document_number(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) รูปแนบ: ชนิดเอกสารใหม่
-- ---------------------------------------------------------------------
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick'
));

-- ---------------------------------------------------------------------
-- 3) คำขอส่งออก FG (ชั่วคราว จนใบส่งของเฟส 3 มา)
-- ตัวอย่าง: คลังขอส่ง FG-2611-004-01 จำนวน 20 ลัง (24,000 ซอง) ส่งลูกค้า → ผู้จัดการอนุมัติ → ตัดจากคลัง FG
-- ---------------------------------------------------------------------
create table public.fg_dispatch_requests (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null references public.lots (id),
  base_quantity numeric(14, 4) not null check (base_quantity > 0),     -- หน่วยเล็กสุด (ซอง)
  reason text not null check (reason in ('customer', 'sample', 'waste')),
  note text,
  status text not null default 'pending_approval' check (status in ('pending_approval', 'approved', 'rejected')),
  request_device text,
  decided_at timestamptz,
  decided_by uuid,
  decision_device text,
  decision_note text,
  stock_movement_id uuid references public.stock_movements (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.fg_dispatch_requests is 'คำขอส่งออก FG ด้วยมือ — ผู้จัดการ/ผู้บริหารอนุมัติก่อน (คำตอบ PR #9 ข้อ 3)';
create index fg_dispatch_requests_status_idx on public.fg_dispatch_requests (status, created_at);

create trigger fg_dispatch_requests_set_audit_columns
  before insert or update on public.fg_dispatch_requests
  for each row execute function public.set_audit_columns();
create trigger fg_dispatch_requests_write_audit_log
  after insert or update or delete on public.fg_dispatch_requests
  for each row execute function public.write_audit_log();
alter table public.fg_dispatch_requests enable row level security;
revoke all on public.fg_dispatch_requests from anon;
create policy fg_dispatch_requests_select on public.fg_dispatch_requests
  for select to authenticated using (public.is_active_staff());

-- ส่งออกตรงไม่ได้อีก — ต้องผ่านคำขอ + อนุมัติ (ฟังก์ชันอนุมัติเรียก dispatch_fg ให้)
revoke execute on function public.dispatch_fg(uuid, numeric, text, text, text[], text) from authenticated;

create function public.request_fg_dispatch(
  target_lot_id uuid,
  base_quantity numeric,
  reason text,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.fg_dispatch_requests
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_lot public.lots;
  available numeric;
  pending numeric;
  saved_request public.fg_dispatch_requests;
begin
  perform public.require_manual_fg_enabled();
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ขอส่งออก FG ได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if reason is null or reason not in ('customer', 'sample', 'waste') then
    raise exception 'เลือกเหตุผล: ส่งลูกค้า / ตัวอย่าง / ของเสีย' using errcode = 'check_violation';
  end if;
  select * into target_lot from public.lots where id = target_lot_id for update;
  if target_lot.id is null or target_lot.lot_kind <> 'fg' then
    raise exception 'ไม่พบ Lot FG' using errcode = 'no_data_found';
  end if;
  if reason <> 'waste' and target_lot.status <> 'released' then
    raise exception 'Lot นี้ยังไม่ผ่าน QC FG (ยังไม่พร้อมส่ง)' using errcode = 'check_violation';
  end if;
  if base_quantity is null or base_quantity <= 0 then
    raise exception 'กรอกจำนวนมากกว่า 0' using errcode = 'check_violation';
  end if;
  -- ยอดที่ขอได้ = ยอดในคลัง FG − คำขอที่ยังรออนุมัติของ Lot นี้ (กันขอซ้อนเกินของจริง)
  select coalesce(sum(balance.quantity), 0) into available
  from public.v_lot_location_balances as balance
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg'
  where balance.lot_id = target_lot_id;
  select coalesce(sum(request.base_quantity), 0) into pending
  from public.fg_dispatch_requests as request
  where request.lot_id = target_lot_id and request.status = 'pending_approval';
  if base_quantity > available - pending then
    raise exception using errcode = 'check_violation',
      message = 'เกินยอดที่ขอได้ (คลัง FG ' || trim(to_char(available, 'FM999999990.##')) || ' · รออนุมัติอยู่ '
        || trim(to_char(pending, 'FM999999990.##')) || ')';
  end if;
  insert into public.fg_dispatch_requests (lot_id, base_quantity, reason, note, request_device, created_by)
  values (target_lot_id, request_fg_dispatch.base_quantity, request_fg_dispatch.reason, nullif(btrim(note), ''),
          left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_request;
  perform public.attach_files('fg_dispatch_request', saved_request.id, photo_paths, false, 'รูปตอนขอส่งออก FG');
  return saved_request;
end;
$$;

create function public.decide_fg_dispatch(
  target_request_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.fg_dispatch_requests
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_request public.fg_dispatch_requests;
  movement public.stock_movements;
  clean_note text := nullif(btrim(note), '');
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติส่งออก FG ได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_request from public.fg_dispatch_requests where id = target_request_id for update;
  if saved_request.id is null or saved_request.status <> 'pending_approval' then
    raise exception 'คำขอนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  if saved_request.created_by = auth.uid() then
    raise exception 'อนุมัติคำขอของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  if approve then
    movement := public.dispatch_fg(saved_request.lot_id, saved_request.base_quantity, saved_request.reason,
      coalesce(saved_request.note, '') || ' (อนุมัติแล้ว)', null, device);
  end if;
  update public.fg_dispatch_requests
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note, stock_movement_id = movement.id
  where id = target_request_id
  returning * into saved_request;
  return saved_request;
end;
$$;

revoke all on function public.request_fg_dispatch(uuid, numeric, text, text, text[], text) from public, anon;
grant execute on function public.request_fg_dispatch(uuid, numeric, text, text, text[], text) to authenticated;
revoke all on function public.decide_fg_dispatch(uuid, boolean, text, text) from public, anon;
grant execute on function public.decide_fg_dispatch(uuid, boolean, text, text) to authenticated;

create view public.v_fg_dispatch_requests
with (security_invoker = true)
as
select
  request.*,
  lot.lot_number,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  coalesce(nullif(requester.nickname, ''), requester.full_name) as requested_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as decided_by_name
from public.fg_dispatch_requests as request
join public.lots as lot on lot.id = request.lot_id
join public.skus as sku on sku.id = lot.sku_id
left join public.profiles as requester on requester.id = request.created_by
left join public.profiles as decider on decider.id = request.decided_by;
comment on view public.v_fg_dispatch_requests is 'คำขอส่งออก FG + Lot SKU ผู้ขอ ผู้อนุมัติ';
revoke all on public.v_fg_dispatch_requests from anon, public;
grant select on public.v_fg_dispatch_requests to authenticated;

-- #####################################################################
-- ส่วนที่ 2/3: 202611301010_non_po_receipts.sql
-- #####################################################################

-- =====================================================================
-- Migration 17: รับเข้าโดยไม่มี PO (เฟส 2 ชุด B ข้อ A)
-- ทำอะไร:
--   non_po_receipts / non_po_receipt_lines   ใบรับเข้าไม่มี PO เลข NR-2026-0001 · เหตุผล:
--       opening_balance  ยกยอดตั้งต้นจากระบบเดิม (หลายรายการในใบเดียว — ใช้วันเริ่มใช้จริง)
--       supplier_sample  ตัวอย่างจาก Supplier · cash_purchase ซื้อเงินสดด่วน · customer_return คืนจากลูกค้า
--       other            อื่น ๆ (ต้องระบุ) — เหตุผลอื่นนอกจากยกยอดตั้งต้น = ใบละ 1 รายการ
--   lot_unit_costs     ต้นทุนต่อหน่วยของ Lot (ไม่บังคับ ใช้คิดต้นทุนจริงเฟส 3.5) — ลับ: ผู้บริหาร R&D จัดซื้อ
--   movement ชนิดใหม่  receive_non_po (ว่าง → กักกัน QC) · non_po_rejected (กักกัน → ว่าง เมื่อไม่อนุมัติ)
--   ฟังก์ชัน: create_non_po_receipt() คลัง/ผู้จัดการ/ผู้บริหาร · decide_non_po_receipt() ผู้จัดการ/ผู้บริหาร (ไม่ใช่ผู้ขอ)
-- ลำดับงาน: คลังบันทึก → ออก Lot + QR เข้ากักกัน QC (เหมือนรับปกติ) → ผู้จัดการ/ผู้บริหารอนุมัติ → QC ตรวจ
--   ตัวอย่าง: ยกยอด M-0017 2 ถุง 50 kg + M-0042 1 ถุง 25 kg → NR-2026-0001 · Lot M-0017-2611-005, M-0042-2611-002
--            → อนุมัติ → QC เห็นการ์ดรอตรวจ · ไม่อนุมัติ → ยอดออกจากกักกัน Lot เป็น "ไม่ผ่าน"
-- กติกาสำคัญ: QC ตรวจ Lot ที่ยังไม่อนุมัติไม่ได้ (trigger บน qc_inspections) · รูปบังคับทุกรายการ
-- Rollback: supabase/rollbacks/202611301010_non_po_receipts.rollback.sql
-- =====================================================================

insert into public.document_types (code, name_th, prefix) values ('non_po_receipt', 'ใบรับเข้าไม่มี PO', 'NR')
on conflict (code) do nothing;

alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch', 'receive_non_po', 'non_po_rejected'
));

create table public.non_po_receipts (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,
  reason_code text not null check (reason_code in (
    'opening_balance', 'supplier_sample', 'cash_purchase', 'customer_return', 'other'
  )),
  reason_note text,
  supplier_id uuid references public.suppliers (id),
  status text not null default 'pending_approval' check (status in ('pending_approval', 'approved', 'rejected')),
  notes text,
  request_device text,
  decided_at timestamptz,
  decided_by uuid,
  decision_device text,
  decision_note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (reason_code <> 'other' or nullif(btrim(reason_note), '') is not null)
);
comment on table public.non_po_receipts is 'ใบรับเข้าไม่มี PO (NR-2026-0001) — ผู้จัดการ/ผู้บริหารอนุมัติก่อน QC ตรวจ';
create index non_po_receipts_status_idx on public.non_po_receipts (status, created_at);
create trigger non_po_receipts_assign_number
  before insert or update on public.non_po_receipts
  for each row execute function public.assign_document_number('non_po_receipt');

create table public.non_po_receipt_lines (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.non_po_receipts (id),
  lot_id uuid not null unique references public.lots (id),
  material_id uuid not null references public.materials (id),
  sort_order smallint not null default 100,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index non_po_receipt_lines_receipt_idx on public.non_po_receipt_lines (receipt_id);

-- ต้นทุนต่อหน่วยของ Lot (บาท/หน่วยสต็อก ก่อน VAT) — ลับเหมือนราคาซื้อ
create table public.lot_unit_costs (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null unique references public.lots (id),
  unit_cost numeric(14, 4) not null check (unit_cost >= 0),
  source text not null default 'non_po_receipt',
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.lot_unit_costs is 'ต้นทุนต่อหน่วยของ Lot (ใช้คิดต้นทุนจริงเฟส 3.5) — เห็นเฉพาะผู้บริหาร R&D จัดซื้อ';

do $$
declare
  table_name text;
begin
  foreach table_name in array array['non_po_receipts', 'non_po_receipt_lines', 'lot_unit_costs'] loop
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
create policy non_po_receipts_select on public.non_po_receipts
  for select to authenticated using (public.is_active_staff());
create policy non_po_receipt_lines_select on public.non_po_receipt_lines
  for select to authenticated using (public.is_active_staff());
create policy lot_unit_costs_select on public.lot_unit_costs
  for select to authenticated using (public.can_see_costs());

-- ---------------------------------------------------------------------
-- บันทึกรับเข้าไม่มี PO
--   items = [{ "material_id": uuid, "quantity": 50, "container_count": 2, "supplier_lot_number": "A1",
--              "expiry_date": "2027-08-01", "unit_cost": 175, "photo_paths": ["restricted/lot/2026-11/x.jpg"] }]
-- ---------------------------------------------------------------------
create function public.create_non_po_receipt(
  reason_code text,
  items jsonb,
  reason_note text default null,
  supplier_id uuid default null,
  notes text default null,
  device text default null
)
returns public.non_po_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_receipt public.non_po_receipts;
  item jsonb;
  item_photos text[];
  material_code text;
  lot_prefix text;
  saved_lot public.lots;
  quarantine_id uuid := public.default_location('quarantine');
  position_number integer := 0;
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'รับเข้าได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มรายการอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if reason_code <> 'opening_balance' and jsonb_array_length(items) > 1 then
    raise exception 'รับหลายรายการในใบเดียวได้เฉพาะ "ยกยอดตั้งต้น"' using errcode = 'check_violation';
  end if;
  if quarantine_id is null then
    raise exception 'ยังไม่มีห้องกักกัน QC' using errcode = 'check_violation';
  end if;
  insert into public.non_po_receipts (reason_code, reason_note, supplier_id, notes, request_device, created_by)
  values (create_non_po_receipt.reason_code, nullif(btrim(reason_note), ''), create_non_po_receipt.supplier_id,
          nullif(btrim(create_non_po_receipt.notes), ''), left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_receipt;

  for item in select value from jsonb_array_elements(items) loop
    position_number := position_number + 1;
    select code into material_code from public.materials where id = (item ->> 'material_id')::uuid and is_active;
    if material_code is null then
      raise exception using errcode = 'check_violation', message = 'รายการที่ ' || position_number || ': เลือกสาร';
    end if;
    if coalesce((item ->> 'quantity')::numeric, 0) <= 0 then
      raise exception using errcode = 'check_violation', message = material_code || ': กรอกน้ำหนัก/จำนวนมากกว่า 0';
    end if;
    item_photos := array(select jsonb_array_elements_text(coalesce(item -> 'photo_paths', '[]'::jsonb)));
    if coalesce(array_length(item_photos, 1), 0) = 0 then
      raise exception using errcode = 'check_violation', message = material_code || ': ถ่ายรูปถุง/ป้ายอย่างน้อย 1 รูป';
    end if;
    lot_prefix := material_code || '-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM');
    insert into public.lots (
      lot_number, lot_kind, material_id, supplier_lot_number, container_count, expiry_date, notes, created_by
    ) values (
      lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 3), 'material', (item ->> 'material_id')::uuid,
      nullif(btrim(item ->> 'supplier_lot_number'), ''), (item ->> 'container_count')::integer,
      (item ->> 'expiry_date')::date, 'รับเข้าไม่มี PO ' || saved_receipt.document_number, auth.uid()
    )
    returning * into saved_lot;
    insert into public.non_po_receipt_lines (receipt_id, lot_id, material_id, sort_order, created_by)
    values (saved_receipt.id, saved_lot.id, saved_lot.material_id, position_number, auth.uid());
    perform public.record_stock_movement(saved_lot.id, 'receive_non_po', null, quarantine_id,
      (item ->> 'quantity')::numeric, 'รับเข้าไม่มี PO', saved_receipt.document_number, device);
    perform public.attach_files('lot', saved_lot.id, item_photos, true, 'รูปตอนรับเข้าไม่มี PO');
    if nullif(item ->> 'unit_cost', '') is not null then
      insert into public.lot_unit_costs (lot_id, unit_cost, created_by)
      values (saved_lot.id, (item ->> 'unit_cost')::numeric, auth.uid());
    end if;
  end loop;
  return saved_receipt;
end;
$$;

create function public.decide_non_po_receipt(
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
  update public.non_po_receipts
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note
  where id = target_receipt_id
  returning * into saved_receipt;
  return saved_receipt;
end;
$$;

revoke all on function public.create_non_po_receipt(text, jsonb, text, uuid, text, text) from public, anon;
grant execute on function public.create_non_po_receipt(text, jsonb, text, uuid, text, text) to authenticated;
revoke all on function public.decide_non_po_receipt(uuid, boolean, text, text) from public, anon;
grant execute on function public.decide_non_po_receipt(uuid, boolean, text, text) to authenticated;

-- QC ตรวจ Lot ที่รับเข้าไม่มี PO ได้เมื่ออนุมัติแล้วเท่านั้น
create function public.require_non_po_approval_before_qc()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.non_po_receipt_lines as line
    join public.non_po_receipts as receipt on receipt.id = line.receipt_id
    where line.lot_id = new.lot_id and receipt.status <> 'approved'
  ) then
    raise exception 'รับเข้าไม่มี PO ยังไม่ได้รับอนุมัติ — QC ตรวจไม่ได้' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
create trigger qc_inspections_require_non_po_approval
  before insert on public.qc_inspections
  for each row execute function public.require_non_po_approval_before_qc();

-- ---------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------
create view public.v_non_po_receipts
with (security_invoker = true)
as
select
  receipt.*,
  supplier.name as supplier_name,
  (select count(*) from public.non_po_receipt_lines as line where line.receipt_id = receipt.id) as line_count,
  coalesce(nullif(requester.nickname, ''), requester.full_name) as requested_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as decided_by_name
from public.non_po_receipts as receipt
left join public.suppliers as supplier on supplier.id = receipt.supplier_id
left join public.profiles as requester on requester.id = receipt.created_by
left join public.profiles as decider on decider.id = receipt.decided_by;

create view public.v_non_po_receipt_lines
with (security_invoker = true)
as
select
  line.id,
  line.receipt_id,
  line.lot_id,
  line.material_id,
  line.sort_order,
  lot.lot_number,
  lot.status as lot_status,
  lot.container_count,
  lot.supplier_lot_number,
  lot.expiry_date,
  material.code as material_code,
  secret.name as material_name,
  material.stock_unit,
  (select movement.quantity from public.stock_movements as movement
    where movement.lot_id = line.lot_id and movement.movement_type = 'receive_non_po' limit 1) as quantity,
  cost.unit_cost
from public.non_po_receipt_lines as line
join public.lots as lot on lot.id = line.lot_id
join public.materials as material on material.id = line.material_id
left join public.material_secrets as secret on secret.material_id = line.material_id
left join public.lot_unit_costs as cost on cost.lot_id = line.lot_id;
comment on view public.v_non_po_receipt_lines is 'รายการรับเข้าไม่มี PO + Lot + จำนวน · ชื่อสาร/ต้นทุนเป็น null ถ้าไม่มีสิทธิ์';

create or replace view public.v_qc_queue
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
  -- รับเข้าไม่มี PO ต้องผู้จัดการ/ผู้บริหารอนุมัติก่อน QC จะเห็น
  and not exists (
    select 1 from public.non_po_receipt_lines as line
    join public.non_po_receipts as receipt on receipt.id = line.receipt_id
    where line.lot_id = lot.id and receipt.status <> 'approved'
  )
group by lot.id, material.id, secret.name, sku.id, supplier.name, receipt.document_number;
comment on view public.v_qc_queue is 'Lot ที่รอ QC (รับเข้า + FG) พร้อมจำนวนรูปตอนรับ · รับเข้าไม่มี PO แสดงเมื่ออนุมัติแล้ว';

revoke all on public.v_non_po_receipts, public.v_non_po_receipt_lines from anon, public;
grant select on public.v_non_po_receipts, public.v_non_po_receipt_lines to authenticated;

-- #####################################################################
-- ส่วนที่ 3/3: 202611301020_material_requisitions.sql
-- #####################################################################

-- =====================================================================
-- Migration 18: ใบเบิกวัตถุดิบอัตโนมัติ (เฟส 2 ชุด B ข้อ B · mockup 06 · Blueprint 4.7)
-- ทำอะไร:
--   material_requisitions        ใบเบิก RQ-2026-0001 ต่อใบสั่งผลิต
--                                planned = จาก BOM × จำนวน Batch (+ Loss %) · supplementary = ใบเบิกเสริมระหว่างผลิต
--   material_requisition_lines   สารที่ต้องเบิก (Code เท่านั้น — Blueprint 11.2 ใบเบิก/ใบชั่ง = Code)
--   material_requisition_picks   คลังยืนยันจ่ายทีละรายการ: Lot จริง · น้ำหนักชั่งจริง · รูป · เหตุผลเปลี่ยน Lot
--   ลำดับงาน: สร้างใบเบิก (วางแผน/ผู้จัดการ หรืออัตโนมัติเมื่อกิจกรรม "เบิก-ชั่ง" ถึงกำหนด)
--            → คลังจ่ายทีละรายการ (ยังไม่ตัดสต็อก) → "ส่งมอบ" = movement คลังหลัก → WIP ของใบสั่งผลิต ตัดสต็อกทันที
--            → ฝ่ายผลิตกด "รับของ" (ตรง/ไม่ตรง) → ไม่ตรงขึ้นการ์ดให้ผู้จัดการ
--   v_material_planning_requirements (แทนชุด 3): ใบสั่งผลิตที่เบิกไปแล้วไม่นับยอดกันไว้ซ้ำ (แผนจอง "ถูกใช้" เมื่อเบิก)
--   v_production_order_issue_status  สถานะเบิกของใบสั่งผลิต: ยังไม่เบิก / บางส่วน / ครบ
-- กติกาสำคัญ:
--   - แนะนำ Lot ตาม FIFO (วันรับ → วันหมดอายุ) เฉพาะ Lot ผ่าน QC ในคลังหลัก · จ่าย Lot อื่นต้องระบุเหตุผล
--   - เบิกเต็มถุงได้ ส่วนเกินอยู่ใน WIP ของใบสั่งผลิตนั้น (คืนด้วยหน้า "คืนของ" เดิม)
--     ตัวอย่าง: ต้องการ 367.2 kg จ่ายเต็มถุง 375 kg → เกิน 7.8 kg อยู่ WIP-MO-2026-0004
--   - ยอดที่ "จ่ายแล้วยังไม่ส่งมอบ" จองไว้ไม่ให้ใบอื่นหยิบซ้ำ (ยอดหยิบได้ = ยอดในห้อง − ที่จ่ายค้างส่งมอบ)
-- Rollback: supabase/rollbacks/202611301020_material_requisitions.rollback.sql
-- =====================================================================

insert into public.document_types (code, name_th, prefix) values ('material_requisition', 'ใบเบิกวัตถุดิบ', 'RQ')
on conflict (code) do nothing;

create table public.material_requisitions (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,
  production_order_id uuid not null references public.production_orders (id),
  requisition_type text not null default 'planned' check (requisition_type in ('planned', 'supplementary')),
  -- requested รอจ่าย · delivered ส่งมอบแล้ว รอผลิตรับ · received รับแล้ว · disputed รับไม่ตรง (รอผู้จัดการ) · cancelled
  status text not null default 'requested' check (status in ('requested', 'delivered', 'received', 'disputed', 'cancelled')),
  reason text,
  auto_created boolean not null default false,
  wip_location_id uuid references public.storage_locations (id),
  delivered_at timestamptz,
  delivered_by uuid,
  delivery_device text,
  received_at timestamptz,
  received_by uuid,
  receipt_device text,
  receipt_note text,
  dispute_resolved_at timestamptz,
  dispute_resolved_by uuid,
  dispute_resolution_note text,
  cancel_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (requisition_type <> 'supplementary' or nullif(btrim(reason), '') is not null),
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.material_requisitions is 'ใบเบิกวัตถุดิบ (RQ) — จาก BOM × Batch หรือเบิกเสริม · ส่งมอบ = ตัดสต็อกเข้า WIP';
create index material_requisitions_order_idx on public.material_requisitions (production_order_id);
create index material_requisitions_status_idx on public.material_requisitions (status, created_at);
-- 1 ใบสั่งผลิต มีใบเบิกตามแผน (planned) ได้ 1 ใบที่ยังไม่ยกเลิก
create unique index material_requisitions_one_planned_idx on public.material_requisitions (production_order_id)
  where requisition_type = 'planned' and status <> 'cancelled';
create trigger material_requisitions_assign_number
  before insert or update on public.material_requisitions
  for each row execute function public.assign_document_number('material_requisition');

create table public.material_requisition_lines (
  id uuid primary key default gen_random_uuid(),
  requisition_id uuid not null references public.material_requisitions (id),
  material_id uuid not null references public.materials (id),
  required_quantity numeric(14, 4) not null check (required_quantity > 0),
  sort_order smallint not null default 100,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (requisition_id, material_id)
);
create index material_requisition_lines_requisition_idx on public.material_requisition_lines (requisition_id);

create table public.material_requisition_picks (
  id uuid primary key default gen_random_uuid(),
  line_id uuid not null references public.material_requisition_lines (id),
  lot_id uuid not null references public.lots (id),
  source_location_id uuid not null references public.storage_locations (id),
  quantity numeric(14, 4) not null check (quantity > 0),          -- น้ำหนักชั่งจริง
  lot_change_reason text,                                          -- จ่ายไม่ตรง Lot ที่ FIFO แนะนำ
  device text,
  stock_movement_id uuid references public.stock_movements (id),  -- มีค่าเมื่อส่งมอบแล้ว
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.material_requisition_picks is 'คลังจ่ายจริงต่อรายการ (Lot · น้ำหนักชั่ง · รูป) — ตัดสต็อกตอนส่งมอบ';
create index material_requisition_picks_line_idx on public.material_requisition_picks (line_id);
create index material_requisition_picks_lot_idx on public.material_requisition_picks (lot_id) where stock_movement_id is null;

do $$
declare
  table_name text;
begin
  foreach table_name in array array['material_requisitions', 'material_requisition_lines', 'material_requisition_picks'] loop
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
-- ตัวช่วยภายใน
-- ---------------------------------------------------------------------

-- ยอดที่หยิบได้ของ Lot ในห้อง = ยอดในห้อง − ที่จ่ายค้างส่งมอบ · ตัวอย่าง: 600 − ค้างส่ง 375 = 225
create function public.lot_free_for_picking(target_lot_id uuid, target_location_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select public.lot_location_balance(target_lot_id, target_location_id)
    - coalesce((select sum(pick.quantity) from public.material_requisition_picks as pick
                where pick.lot_id = target_lot_id and pick.source_location_id = target_location_id
                  and pick.stock_movement_id is null), 0)
$$;
revoke all on function public.lot_free_for_picking(uuid, uuid) from public, anon;
grant execute on function public.lot_free_for_picking(uuid, uuid) to authenticated;

-- Lot ที่ FIFO แนะนำ (ผ่าน QC · คลังหลัก · ยังหยิบได้) ของสาร
create function public.fifo_suggested_lot(target_material_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select lot.id
  from public.v_lot_location_balances as balance
  join public.lots as lot on lot.id = balance.lot_id and lot.status = 'released' and lot.material_id = target_material_id
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'main'
  where public.lot_free_for_picking(lot.id, balance.location_id) > 0
  order by lot.received_at, lot.expiry_date nulls last, lot.lot_number
  limit 1
$$;
revoke all on function public.fifo_suggested_lot(uuid) from public, anon;
grant execute on function public.fifo_suggested_lot(uuid) to authenticated;

-- ห้อง WIP ของใบสั่งผลิต (ไม่มี = สร้างใหม่ WIP-MO-2026-0004)
create function public.ensure_wip_location(target_order_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  location_id uuid;
  order_number text;
begin
  select id into location_id from public.storage_locations
  where production_order_id = target_order_id and location_type = 'wip' and is_active
  order by created_at limit 1;
  if location_id is null then
    select document_number into order_number from public.production_orders where id = target_order_id;
    insert into public.storage_locations (code, name, location_type, production_order_id, sort_order)
    values ('WIP-' || order_number, 'WIP ' || order_number, 'wip', target_order_id, 50)
    on conflict (code) do update set is_active = true
    returning id into location_id;
  end if;
  return location_id;
end;
$$;
revoke all on function public.ensure_wip_location(uuid) from public, anon, authenticated;

-- สร้างใบเบิก (ภายใน) · items = null → จาก BOM × Batch · items = [{material_id, quantity}] → ใบเบิกเสริม
create function public.create_requisition_internal(
  target_order_id uuid,
  target_type text,
  items jsonb,
  requisition_reason text,
  is_auto boolean
)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
declare
  production_order public.production_orders;
  saved_requisition public.material_requisitions;
  item jsonb;
  position_number integer := 0;
begin
  select * into production_order from public.production_orders where id = target_order_id;
  if production_order.id is null then
    raise exception 'ไม่พบใบสั่งผลิต' using errcode = 'no_data_found';
  end if;
  if production_order.status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตปิด/ยกเลิกแล้ว สร้างใบเบิกไม่ได้' using errcode = 'check_violation';
  end if;
  if target_type = 'planned' and exists (
    select 1 from public.material_requisitions
    where production_order_id = target_order_id and requisition_type = 'planned' and status <> 'cancelled'
  ) then
    raise exception using errcode = 'unique_violation',
      message = 'ใบสั่งผลิต ' || production_order.document_number || ' มีใบเบิกตามแผนแล้ว (ใช้ใบเบิกเสริมแทน)';
  end if;
  insert into public.material_requisitions (production_order_id, requisition_type, reason, auto_created, created_by)
  values (target_order_id, target_type, nullif(btrim(requisition_reason), ''), is_auto, auth.uid())
  returning * into saved_requisition;

  if target_type = 'planned' then
    insert into public.material_requisition_lines (requisition_id, material_id, required_quantity, sort_order, created_by)
    select saved_requisition.id, quantity.material_id,
           round(sum(quantity.issue_quantity_per_batch) * production_order.planned_batch_count, 4),
           row_number() over (order by quantity.material_code), auth.uid()
    from public.v_bom_item_quantities as quantity
    where quantity.bom_id = production_order.bom_id
    group by quantity.material_id, quantity.material_code
    having sum(quantity.issue_quantity_per_batch) > 0;
  else
    if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
      raise exception 'เพิ่มสารที่ต้องการเบิกอย่างน้อย 1 รายการ' using errcode = 'check_violation';
    end if;
    for item in select value from jsonb_array_elements(items) loop
      position_number := position_number + 1;
      if coalesce((item ->> 'quantity')::numeric, 0) <= 0 then
        raise exception using errcode = 'check_violation', message = 'รายการที่ ' || position_number || ': จำนวนต้องมากกว่า 0';
      end if;
      insert into public.material_requisition_lines (requisition_id, material_id, required_quantity, sort_order, created_by)
      values (saved_requisition.id, (item ->> 'material_id')::uuid, (item ->> 'quantity')::numeric, position_number, auth.uid());
    end loop;
  end if;
  if not exists (select 1 from public.material_requisition_lines where requisition_id = saved_requisition.id) then
    raise exception 'BOM ของใบสั่งผลิตนี้ไม่มีรายการสาร' using errcode = 'check_violation';
  end if;
  return saved_requisition;
end;
$$;
revoke all on function public.create_requisition_internal(uuid, text, jsonb, text, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- ฟังก์ชันที่หน้าเว็บเรียก
-- ---------------------------------------------------------------------
create function public.create_requisition_from_order(target_order_id uuid)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'factory_manager', 'planner') then
    raise exception 'สร้างใบเบิกได้เฉพาะวางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  return public.create_requisition_internal(target_order_id, 'planned', null, null, false);
end;
$$;

-- สร้างใบเบิกอัตโนมัติ: ใบสั่งผลิตที่กิจกรรม "เบิก-ชั่ง" เริ่มภายในวันนี้ (เวลาไทย) หรือเลยมาแล้ว และยังไม่มีใบเบิกตามแผน
-- หน้า "งานของฉัน" ของคลัง/วางแผน/ผู้จัดการเรียกทุกครั้งที่เปิด (ทำซ้ำได้ ไม่สร้างซ้ำ) · เฟส 4 ย้ายไปงานตามเวลา
create function public.create_due_requisitions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  due_order record;
  created integer := 0;
  tomorrow_start timestamptz :=
    (date_trunc('day', now() at time zone 'Asia/Bangkok') + interval '1 day') at time zone 'Asia/Bangkok';
begin
  if not public.is_active_staff() then
    raise exception 'ต้องเข้าสู่ระบบ' using errcode = 'insufficient_privilege';
  end if;
  for due_order in
    select distinct production_order.id
    from public.plan_activities as activity
    join public.production_orders as production_order on production_order.id = activity.production_order_id
    where activity.activity_type = 'dispense_weigh' and activity.status <> 'cancelled'
      and activity.planned_start < tomorrow_start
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

-- ใบเบิกเสริมระหว่างผลิต (ผลิตขอ → คลังจ่าย) · items = [{ "material_id": uuid, "quantity": 5 }]
create function public.create_supplementary_requisition(target_order_id uuid, items jsonb, reason text)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'factory_manager', 'planner', 'production') then
    raise exception 'ขอเบิกเสริมได้เฉพาะผลิต วางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการเบิกเสริม' using errcode = 'check_violation';
  end if;
  return public.create_requisition_internal(target_order_id, 'supplementary', items, reason, false);
end;
$$;

-- คลังจ่าย 1 ครั้ง (ยังไม่ตัดสต็อก) · ตัวอย่าง: M-0017 จ่าย Lot M-0017-2611-002 ชั่งได้ 375 kg + รูป
create function public.pick_requisition_line(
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
  select status into requisition_status from public.material_requisitions where id = line.requisition_id for update;
  if line.id is null or requisition_status <> 'requested' then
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

-- ลบรายการจ่ายที่บันทึกผิด (ก่อนส่งมอบเท่านั้น — ยังไม่มี movement)
create function public.remove_requisition_pick(target_pick_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'แก้การจ่ายได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  delete from public.attachments where entity_type = 'requisition_pick' and entity_id = target_pick_id;
  delete from public.material_requisition_picks where id = target_pick_id and stock_movement_id is null;
  if not found then
    raise exception 'ลบไม่ได้ (ส่งมอบแล้วหรือไม่พบ)' using errcode = 'check_violation';
  end if;
end;
$$;

-- ส่งมอบ = movement คลังหลัก → WIP ของใบสั่งผลิต ตัดสต็อกทันที (รายการที่ยังไม่ได้จ่าย = ส่งมอบบางส่วน)
create function public.deliver_requisition(target_requisition_id uuid, device text default null)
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
begin
  if not public.has_position('executive', 'factory_manager', 'warehouse') then
    raise exception 'ส่งมอบได้เฉพาะคลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_requisition from public.material_requisitions where id = target_requisition_id for update;
  if saved_requisition.id is null or saved_requisition.status <> 'requested' then
    raise exception 'ใบเบิกนี้ไม่ได้รอจ่ายแล้ว' using errcode = 'check_violation';
  end if;
  if not exists (
    select 1 from public.material_requisition_picks as pick
    join public.material_requisition_lines as line on line.id = pick.line_id
    where line.requisition_id = target_requisition_id
  ) then
    raise exception 'ยังไม่ได้จ่ายรายการใด' using errcode = 'check_violation';
  end if;
  wip_id := public.ensure_wip_location(saved_requisition.production_order_id);
  for staged_pick in
    select pick_row.* from public.material_requisition_picks as pick_row
    join public.material_requisition_lines as line on line.id = pick_row.line_id
    where line.requisition_id = target_requisition_id and pick_row.stock_movement_id is null
    order by pick_row.created_at
  loop
    movement := public.record_stock_movement(staged_pick.lot_id, 'issue', staged_pick.source_location_id, wip_id, staged_pick.quantity,
      'จ่ายตามใบเบิก ' || saved_requisition.document_number, staged_pick.lot_change_reason, device,
      saved_requisition.production_order_id);
    update public.material_requisition_picks set stock_movement_id = movement.id where id = staged_pick.id;
  end loop;
  update public.material_requisitions
  set status = 'delivered', delivered_at = now(), delivered_by = auth.uid(),
      delivery_device = left(nullif(btrim(device), ''), 300), wip_location_id = wip_id
  where id = target_requisition_id
  returning * into saved_requisition;
  return saved_requisition;
end;
$$;

-- ฝ่ายผลิตรับของ: ตรง → received · ไม่ตรง (ต้องระบุ) → disputed ขึ้นการ์ดให้ผู้จัดการ
create function public.receive_requisition(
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
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'กดรับของได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not matches and nullif(btrim(note), '') is null then
    raise exception 'ระบุสิ่งที่ไม่ตรง เช่น ถุง M-0017 ขาด 1 ถุง' using errcode = 'check_violation';
  end if;
  update public.material_requisitions
  set status = case when matches then 'received' else 'disputed' end, received_at = now(), received_by = auth.uid(),
      receipt_device = left(nullif(btrim(device), ''), 300), receipt_note = nullif(btrim(note), '')
  where id = target_requisition_id and status = 'delivered'
  returning * into saved_requisition;
  if saved_requisition.id is null then
    raise exception 'ใบเบิกนี้ไม่ได้รอรับของ' using errcode = 'check_violation';
  end if;
  return saved_requisition;
end;
$$;

create function public.resolve_requisition_dispute(target_requisition_id uuid, note text, device text default null)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_requisition public.material_requisitions;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'ปิดเรื่องรับของไม่ตรงได้เฉพาะผู้จัดการหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(note), '') is null then
    raise exception 'บันทึกผลการตรวจสอบ (เช่น ปรับยอดแล้ว / จ่ายเพิ่มด้วยใบเบิกเสริม)' using errcode = 'check_violation';
  end if;
  update public.material_requisitions
  set status = 'received', dispute_resolved_at = now(), dispute_resolved_by = auth.uid(),
      dispute_resolution_note = btrim(note)
  where id = target_requisition_id and status = 'disputed'
  returning * into saved_requisition;
  if saved_requisition.id is null then
    raise exception 'ใบเบิกนี้ไม่ได้รอตรวจสอบ' using errcode = 'check_violation';
  end if;
  return saved_requisition;
end;
$$;

create function public.cancel_requisition(target_requisition_id uuid, reason text)
returns public.material_requisitions
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_requisition public.material_requisitions;
begin
  if not public.has_position('executive', 'factory_manager', 'planner') then
    raise exception 'ยกเลิกใบเบิกได้เฉพาะวางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.material_requisitions set status = 'cancelled', cancel_reason = btrim(cancel_requisition.reason)
  where id = target_requisition_id and status = 'requested'
  returning * into saved_requisition;
  if saved_requisition.id is null then
    raise exception 'ยกเลิกได้เฉพาะใบเบิกที่ยังไม่ส่งมอบ' using errcode = 'check_violation';
  end if;
  -- ของที่จ่ายค้าง (ยังไม่ตัดสต็อก) ปล่อยคืนให้ใบอื่นหยิบได้
  delete from public.attachments where entity_type = 'requisition_pick' and entity_id in (
    select pick.id from public.material_requisition_picks as pick
    join public.material_requisition_lines as line on line.id = pick.line_id
    where line.requisition_id = target_requisition_id);
  delete from public.material_requisition_picks
  where line_id in (select id from public.material_requisition_lines where requisition_id = target_requisition_id);
  return saved_requisition;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.create_requisition_from_order(uuid)',
    'public.create_due_requisitions()',
    'public.create_supplementary_requisition(uuid, jsonb, text)',
    'public.pick_requisition_line(uuid, uuid, uuid, numeric, text, text[], text)',
    'public.remove_requisition_pick(uuid)',
    'public.deliver_requisition(uuid, text)',
    'public.receive_requisition(uuid, boolean, text, text)',
    'public.resolve_requisition_dispute(uuid, text, text)',
    'public.cancel_requisition(uuid, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- Views (Code เท่านั้น — ไม่มีชื่อสารจริงในใบเบิก)
-- ---------------------------------------------------------------------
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
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as received_by_name
from public.material_requisitions as requisition
join public.production_orders as production_order on production_order.id = requisition.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.customers as customer on customer.id = production_order.customer_id
left join public.storage_locations as wip on wip.id = requisition.wip_location_id
left join public.profiles as requester on requester.id = requisition.created_by
left join public.profiles as deliverer on deliverer.id = requisition.delivered_by
left join public.profiles as receiver on receiver.id = requisition.received_by;
comment on view public.v_material_requisitions is 'ใบเบิก + ใบสั่งผลิต SKU ลูกค้า ห้อง WIP จำนวนรายการที่จ่ายครบ';

create view public.v_requisition_lines
with (security_invoker = true)
as
select
  line.*,
  material.code as material_code,
  material.stock_unit,
  coalesce((select sum(pick.quantity) from public.material_requisition_picks as pick where pick.line_id = line.id), 0)
    as picked_quantity,
  public.fifo_suggested_lot(line.material_id) as suggested_lot_id
from public.material_requisition_lines as line
join public.materials as material on material.id = line.material_id;
comment on view public.v_requisition_lines is 'รายการใบเบิก (Code) + ยอดจ่ายแล้ว + Lot ที่ FIFO แนะนำ';

create view public.v_requisition_picks
with (security_invoker = true)
as
select
  pick.*,
  lot.lot_number,
  location.code as source_location_code,
  coalesce(nullif(picker.nickname, ''), picker.full_name) as picked_by_name
from public.material_requisition_picks as pick
join public.lots as lot on lot.id = pick.lot_id
join public.storage_locations as location on location.id = pick.source_location_id
left join public.profiles as picker on picker.id = pick.created_by;

-- สถานะเบิกของใบสั่งผลิต: เทียบยอดตาม BOM × Batch (+Loss) กับยอดที่ส่งมอบเข้า WIP แล้ว
-- ตัวอย่าง: 3 สาร เบิกครบ 2 → partial · ครบ 3 → complete · ยังไม่เบิก → none
create view public.v_production_order_issue_status
with (security_invoker = true)
as
with required as (
  select production_order.id as production_order_id, quantity.material_id,
         sum(quantity.issue_quantity_per_batch) * production_order.planned_batch_count as required_quantity
  from public.production_orders as production_order
  join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
  group by production_order.id, quantity.material_id
),
issued as (
  select movement.production_order_id, lot.material_id, sum(movement.quantity) as issued_quantity
  from public.stock_movements as movement
  join public.lots as lot on lot.id = movement.lot_id
  where movement.movement_type = 'issue'
  group by movement.production_order_id, lot.material_id
)
select
  required.production_order_id,
  count(*) as material_count,
  count(*) filter (where coalesce(issued.issued_quantity, 0) >= required.required_quantity) as fully_issued_count,
  count(*) filter (where coalesce(issued.issued_quantity, 0) > 0) as started_count,
  case
    when count(*) filter (where coalesce(issued.issued_quantity, 0) > 0) = 0 then 'none'
    when count(*) filter (where coalesce(issued.issued_quantity, 0) >= required.required_quantity) = count(*) then 'complete'
    else 'partial'
  end as issue_status
from required
left join issued on issued.production_order_id = required.production_order_id and issued.material_id = required.material_id
group by required.production_order_id;
comment on view public.v_production_order_issue_status is 'สถานะเบิกต่อใบสั่งผลิต: none ยังไม่เบิก · partial บางส่วน · complete ครบ';

create or replace view public.v_material_planning_requirements
with (security_invoker = true)
as
with committed_quantities as (
  select
    requirement.material_id,
    requirement.required_quantity as reserved_quantity,
    0::numeric as production_order_quantity,
    requirement.needed_by
  from public.v_reservation_material_requirements as requirement
  where requirement.status = 'reserved'
  union all
  select
    quantity.material_id,
    0,
    -- เบิกไปแล้ว (ส่งมอบเข้า WIP) ไม่นับเป็นยอดกันไว้ซ้ำ เพราะสต็อกคลังหลักลดลงแล้ว
    greatest(
      quantity.issue_quantity_per_batch * production_order.planned_batch_count
        - coalesce((
            select sum(movement.quantity)
            from public.stock_movements as movement
            join public.lots as lot on lot.id = movement.lot_id
            where movement.movement_type = 'issue'
              and movement.production_order_id = production_order.id
              and lot.material_id = quantity.material_id
          ), 0),
      0),
    production_order.due_date
  from public.production_orders as production_order
  join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
  where production_order.status in ('draft', 'waiting_materials', 'ready_to_produce')
)
select
  material.id as material_id,
  material.code as material_code,
  material.stock_unit,
  sum(committed.reserved_quantity) as reserved_quantity,
  sum(committed.production_order_quantity) as production_order_quantity,
  sum(committed.reserved_quantity + committed.production_order_quantity) as total_committed_quantity,
  min(committed.needed_by) as earliest_needed_by
from committed_quantities as committed
join public.materials as material on material.id = committed.material_id
group by material.id;

comment on view public.v_material_planning_requirements is 'ยอดสารที่ถูกกันไว้ต่อสาร (จอง + ใบสั่งผลิตที่ยังไม่ผลิต − ที่เบิกไปแล้ว)';

revoke all on public.v_material_requisitions, public.v_requisition_lines, public.v_requisition_picks,
  public.v_production_order_issue_status from anon, public;
grant select on public.v_material_requisitions, public.v_requisition_lines, public.v_requisition_picks,
  public.v_production_order_issue_status to authenticated;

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
  ('202611301000', 'document_year_fg_dispatch_approval'),
  ('202611301010', 'non_po_receipts'),
  ('202611301020', 'material_requisitions')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202611301000', '202611301010', '202611301020')) <> 3 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
