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
