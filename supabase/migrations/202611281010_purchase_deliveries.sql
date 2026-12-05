-- =====================================================================
-- Migration 12: นัดของเข้า + ยอดสั่งซื้อ/ขาด + การ์ด "ของเข้า" บนตารางงานรวม (Blueprint 4.4, 4.5 · mockup 03)
-- ทำอะไร:
--   purchase_order_deliveries     นัดของเข้าของ PO ที่อนุมัติแล้ว: วันที่คาดรับ (+เวลา) · หมายเหตุ · เลื่อนได้ถ้า Supplier เลื่อน
--   schedule_purchase_delivery()  จัดซื้อ/ผู้บริหาร นัดใหม่หรือเลื่อนนัด (บันทึกในประวัติ PO ทุกครั้ง)
--   v_purchase_orders             PO + ชื่อ Supplier + ยอดรวมก่อน VAT / VAT / รวม (ยอดเงินเห็นเฉพาะผู้เห็นต้นทุน)
--   v_material_arrivals           การ์ด "ของเข้า" บนตารางงานรวม (Code สาร · PO · Supplier · นัด)
--   v_material_shortages          สารที่ขาด = ยอดกันไว้ (แผนจอง+ใบสั่งผลิต) − สั่งซื้อแล้ว − ขอซื้อแล้ว
-- สูตรสารที่ขาด (ตัวอย่าง): M-0001 กันไว้ 734.4 kg · PO อนุมัติ/รออนุมัติ 300 kg · ใบขอซื้อที่ยังไม่ทำ PO 100 kg
--   → ขาด 334.4 kg · ยังไม่หักสต็อกในคลัง (stock_movements มาในเฟส 2) — หน้าจอเตือนให้ตรวจคลังก่อนสั่ง
-- Rollback: supabase/rollbacks/202611281010_purchase_deliveries.rollback.sql
-- =====================================================================

create table public.purchase_order_deliveries (
  id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid not null references public.purchase_orders (id),
  expected_date date not null,
  expected_time time,
  -- scheduled = นัดอยู่ · received = รับแล้ว (เฟส 2) · cancelled = ยกเลิกนัด
  status text not null default 'scheduled' check (status in ('scheduled', 'received', 'cancelled')),
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.purchase_order_deliveries is 'นัดของเข้าของ PO — แสดงเป็นการ์ด "ของเข้า" บนตารางงานรวม';
create index purchase_order_deliveries_date_idx on public.purchase_order_deliveries (expected_date, status);
create index purchase_order_deliveries_order_idx on public.purchase_order_deliveries (purchase_order_id);

create trigger purchase_order_deliveries_set_audit_columns
  before insert or update on public.purchase_order_deliveries
  for each row execute function public.set_audit_columns();
create trigger purchase_order_deliveries_write_audit_log
  after insert or update or delete on public.purchase_order_deliveries
  for each row execute function public.write_audit_log();

alter table public.purchase_order_deliveries enable row level security;
revoke all on public.purchase_order_deliveries from anon;
create policy purchase_order_deliveries_select on public.purchase_order_deliveries
  for select to authenticated using (public.is_active_staff());

-- ---------------------------------------------------------------------
-- นัด/เลื่อนนัดของเข้า (target_delivery_id ว่าง = นัดใหม่)
-- ตัวอย่าง: นัด 14 พ.ย. 10:00 → Supplier เลื่อน → แก้เป็น 16 พ.ย. ประวัติ PO บันทึก "เลื่อนนัด 14 พ.ย. → 16 พ.ย."
-- ---------------------------------------------------------------------
create function public.schedule_purchase_delivery(
  target_order_id uuid,
  expected_date date,
  expected_time time default null,
  notes text default null,
  target_delivery_id uuid default null
)
returns public.purchase_order_deliveries
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_delivery public.purchase_order_deliveries;
  previous_date date;
begin
  if not public.has_position('executive', 'purchasing') then
    raise exception 'นัดของเข้าได้เฉพาะจัดซื้อหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if expected_date is null then
    raise exception 'กรอกวันที่คาดรับ' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.purchase_orders where id = target_order_id and status = 'approved') then
    raise exception 'นัดของเข้าได้เฉพาะใบสั่งซื้อที่อนุมัติแล้ว' using errcode = 'check_violation';
  end if;

  if target_delivery_id is null then
    insert into public.purchase_order_deliveries (purchase_order_id, expected_date, expected_time, notes)
    values (target_order_id, schedule_purchase_delivery.expected_date, schedule_purchase_delivery.expected_time,
            schedule_purchase_delivery.notes)
    returning * into saved_delivery;
    insert into public.purchase_order_events (purchase_order_id, event_type, note, created_by)
    values (target_order_id, 'delivery_scheduled',
            'นัดของเข้า ' || to_char(saved_delivery.expected_date, 'DD/MM/YYYY')
              || coalesce(' ' || to_char(saved_delivery.expected_time, 'HH24:MI'), ''),
            auth.uid());
  else
    select delivery.expected_date into previous_date
    from public.purchase_order_deliveries as delivery
    where delivery.id = target_delivery_id and delivery.purchase_order_id = target_order_id and delivery.status = 'scheduled'
    for update;
    if previous_date is null then
      raise exception 'ไม่พบนัดที่ยังรออยู่' using errcode = 'no_data_found';
    end if;
    update public.purchase_order_deliveries
    set expected_date = schedule_purchase_delivery.expected_date,
        expected_time = schedule_purchase_delivery.expected_time,
        notes = schedule_purchase_delivery.notes
    where id = target_delivery_id
    returning * into saved_delivery;
    insert into public.purchase_order_events (purchase_order_id, event_type, note, created_by)
    values (target_order_id, 'delivery_rescheduled',
            'เลื่อนนัด ' || to_char(previous_date, 'DD/MM/YYYY') || ' → ' || to_char(saved_delivery.expected_date, 'DD/MM/YYYY')
              || coalesce(' · ' || nullif(btrim(schedule_purchase_delivery.notes), ''), ''),
            auth.uid());
  end if;
  return saved_delivery;
end;
$$;
revoke all on function public.schedule_purchase_delivery(uuid, date, time, text, uuid) from public, anon;
grant execute on function public.schedule_purchase_delivery(uuid, date, time, text, uuid) to authenticated;

-- ---------------------------------------------------------------------
-- PO + ยอดเงิน (security_invoker: ตำแหน่งที่ไม่เห็นราคาได้ยอดเงินเป็น null · ชื่อ Supplier ตาม RLS)
-- ยอดรวมก่อน VAT = Σ จำนวน × ราคา · VAT = ยอดก่อน VAT × VAT% · รวม = ก่อน VAT + VAT
-- ตัวอย่าง: 32,040 × 7% = 2,242.80 → 34,282.80
-- ---------------------------------------------------------------------
create view public.v_purchase_orders
with (security_invoker = true)
as
with totals as (
  select
    item.purchase_order_id,
    count(item.id) as item_count,
    sum(item.quantity * price.unit_price) as subtotal,
    count(price.id) as priced_item_count
  from public.purchase_order_items as item
  left join public.purchase_order_item_prices as price on price.purchase_order_item_id = item.id
  group by item.purchase_order_id
)
select
  purchase_order.*,
  supplier.name as supplier_name,
  request.document_number as purchase_request_number,
  production_order.document_number as production_order_number,
  creator.full_name as created_by_name,
  creator.nickname as created_by_nickname,
  creator.position_code as created_by_position_code,
  coalesce(totals.item_count, 0) as item_count,
  case when totals.priced_item_count = totals.item_count then round(totals.subtotal, 2) end as subtotal,
  case when totals.priced_item_count = totals.item_count
    then round(totals.subtotal * purchase_order.vat_percent / 100, 2) end as vat_amount,
  case when totals.priced_item_count = totals.item_count
    then round(totals.subtotal * (1 + purchase_order.vat_percent / 100), 2) end as total_amount
from public.purchase_orders as purchase_order
left join totals on totals.purchase_order_id = purchase_order.id
left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
left join public.purchase_requests as request on request.id = purchase_order.purchase_request_id
left join public.production_orders as production_order on production_order.id = purchase_order.production_order_id
left join public.profiles as creator on creator.id = purchase_order.created_by;
comment on view public.v_purchase_orders is 'ใบสั่งซื้อ + Supplier + ยอดเงิน (ยอดเงินเฉพาะผู้เห็นต้นทุน)';

-- การ์ด "ของเข้า" (mockup 03: สารเข้า · M-0017, M-0042 · PO · นัด 10:00)
create view public.v_material_arrivals
with (security_invoker = true)
as
select
  delivery.id,
  delivery.purchase_order_id,
  purchase_order.document_number as purchase_order_number,
  purchase_order.production_order_id,
  supplier.name as supplier_name,
  delivery.expected_date,
  delivery.expected_time,
  -- เวลาไทยสำหรับวางบนตารางรายวัน (ไม่ระบุเวลา = 08:00)
  (delivery.expected_date + coalesce(delivery.expected_time, time '08:00')) at time zone 'Asia/Bangkok' as expected_at,
  delivery.status,
  delivery.notes,
  (select string_agg(distinct material.code, ', ' order by material.code)
   from public.purchase_order_items as item
   join public.materials as material on material.id = item.material_id
   where item.purchase_order_id = delivery.purchase_order_id) as material_codes
from public.purchase_order_deliveries as delivery
join public.purchase_orders as purchase_order on purchase_order.id = delivery.purchase_order_id
left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
where delivery.status <> 'cancelled' and purchase_order.status <> 'cancelled';
comment on view public.v_material_arrivals is 'นัดของเข้า สำหรับการ์ด "ของเข้า" บนตารางงานรวม';

-- สารที่ขาด (หน้าแผนจอง → สร้างใบขอซื้อ)
create view public.v_material_shortages
with (security_invoker = true)
as
with on_order as (
  select item.material_id, sum(item.quantity) as quantity
  from public.purchase_order_items as item
  join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
  where purchase_order.status in ('draft', 'pending_approval', 'approved')
  group by item.material_id
),
requested as (
  select item.material_id, sum(item.quantity) as quantity
  from public.purchase_request_items as item
  join public.purchase_requests as request on request.id = item.purchase_request_id
  where request.status = 'open'
  group by item.material_id
)
select
  requirement.material_id,
  requirement.material_code,
  requirement.stock_unit,
  requirement.total_committed_quantity,
  coalesce(on_order.quantity, 0) as on_order_quantity,
  coalesce(requested.quantity, 0) as requested_quantity,
  greatest(requirement.total_committed_quantity - coalesce(on_order.quantity, 0) - coalesce(requested.quantity, 0), 0)
    as shortage_quantity,
  requirement.earliest_needed_by
from public.v_material_planning_requirements as requirement
left join on_order on on_order.material_id = requirement.material_id
left join requested on requested.material_id = requirement.material_id;
comment on view public.v_material_shortages is 'สารที่ขาด = กันไว้ − สั่งซื้อแล้ว − ขอซื้อแล้ว (ยังไม่หักสต็อก — เฟส 2)';

revoke all on public.v_purchase_orders, public.v_material_arrivals, public.v_material_shortages from anon, public;
grant select on public.v_purchase_orders, public.v_material_arrivals, public.v_material_shortages to authenticated;
