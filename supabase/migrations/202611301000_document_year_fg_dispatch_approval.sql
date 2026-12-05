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
