-- ถอย migration 19: ใบเบิกส่งมอบหลายรอบ · สร้างล่วงหน้า · ยกเลิกอัตโนมัติ
-- คำเตือน: ประวัติรอบส่งมอบหาย (movement ที่ส่งมอบไปแล้วยังอยู่) · ใบเบิก "ส่งมอบบางส่วน" กลายเป็น "ส่งมอบแล้ว รอรับ"
--          ค่า "สร้างใบเบิกล่วงหน้า" ในตั้งค่าคลังหาย (กลับเป็นสร้างวันเดียวกัน)
begin;
drop view if exists public.v_requisition_deliveries;
drop view if exists public.v_material_requisitions;
drop view if exists public.v_requisition_picks;
drop function if exists public.close_requisition_remaining(uuid, text);
create or replace function public.create_due_requisitions()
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
create or replace function public.resolve_requisition_dispute(target_requisition_id uuid, note text, device text default null)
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
drop function if exists public.refresh_requisition_status(uuid);
drop function if exists public.requisition_due_cutoff();
alter table public.material_requisition_picks drop column if exists delivery_id;
drop table if exists public.material_requisition_deliveries;
update public.material_requisitions set status = 'delivered' where status = 'partially_delivered';
alter table public.material_requisitions drop column if exists closed_short_at,
  drop column if exists closed_short_by, drop column if exists closed_short_reason;
alter table public.material_requisitions drop constraint material_requisitions_status_check;
alter table public.material_requisitions add constraint material_requisitions_status_check
  check (status in ('requested', 'delivered', 'received', 'disputed', 'cancelled'));
alter table public.inventory_settings drop column if exists requisition_lead_days;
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

revoke all on public.v_material_requisitions, public.v_requisition_picks from anon, public;
grant select on public.v_material_requisitions, public.v_requisition_picks to authenticated;
delete from supabase_migrations.schema_migrations where version = '202612011000';
commit;
