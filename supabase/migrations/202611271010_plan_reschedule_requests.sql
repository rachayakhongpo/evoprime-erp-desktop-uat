-- =====================================================================
-- Migration 10: คำขอเลื่อนแผนจากฝ่ายอื่น (Blueprint 4.3 "วางแผนเป็นเจ้าของวันที่ ฝ่ายอื่นขอเลื่อน")
-- ทำอะไร:
--   plan_reschedule_requests      คำขอ: ใบสั่งผลิต · ขั้นที่เริ่มเลื่อน (ไม่บังคับ) · เลื่อนกี่วัน · เหตุผล · ผู้ขอ · ผลอนุมัติ
--   decide_reschedule_request()   วางแผน/ผู้บริหาร อนุมัติ (→ เลื่อนการ์ดที่ยังไม่เสร็จทั้งชุดอัตโนมัติ) หรือไม่อนุมัติ
--                                 บันทึกชื่อ เวลา อุปกรณ์ ของผู้ตัดสิน (CLAUDE.md ข้อ 5)
--   v_reschedule_requests         คำขอ + เลขใบสั่งผลิต/สินค้า/ขั้น/ห้อง/ชื่อผู้ขอ สำหรับหน้าจอ
-- ใครขอได้ (ตามที่เจ้าของโปรเจกต์สั่ง): คลัง จัดซื้อ ผลิต · ใครตัดสิน: วางแผน ผู้บริหาร
-- ตัวอย่าง: ผลิตขอเลื่อน "ผสม ห้อง L2" ของ MO-2569-0001 +1 วัน เพราะเครื่องผสมซ่อม
--          → วางแผนกดอนุมัติ → การ์ดผสม บรรจุ แพ็ค ส่ง ที่ยังไม่เสร็จ (ตั้งแต่ผสม) เลื่อน +1 วันทั้งหมด
-- กติกาสำคัญ: ไม่มีการลบ/แก้คำขอผ่านแอป · ผลตัดสินเปลี่ยนได้ครั้งเดียว · ลงไทม์ไลน์ใบสั่งผลิตทุกครั้ง
-- Rollback: supabase/rollbacks/202611271010_plan_reschedule_requests.rollback.sql
-- =====================================================================

create table public.plan_reschedule_requests (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  from_activity_id uuid references public.plan_activities (id),   -- ว่าง = เลื่อนทุกการ์ดที่ยังไม่เสร็จ
  shift_days integer not null check (shift_days between -60 and 60 and shift_days <> 0),
  reason text not null check (btrim(reason) <> ''),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text,
  decision_device text,                 -- อุปกรณ์ที่กดตัดสิน (เช่น user agent ของมือถือ)
  shifted_activity_count integer,       -- จำนวนการ์ดที่ถูกเลื่อนตอนอนุมัติ
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.plan_reschedule_requests is 'คำขอเลื่อนแผนจากฝ่ายอื่น → วางแผน/ผู้บริหารอนุมัติแล้วเลื่อนทั้งชุด';

create index plan_reschedule_requests_status_idx on public.plan_reschedule_requests (status, created_at);
create index plan_reschedule_requests_order_idx on public.plan_reschedule_requests (production_order_id);

-- ตรวจตอนสร้างคำขอ: เริ่มที่ "รอตัดสิน" เสมอ · การ์ดต้องเป็นของใบสั่งผลิตนี้ · ใบที่ปิด/ยกเลิกแล้วขอไม่ได้
create function public.validate_reschedule_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_status text;
begin
  select status into order_status from public.production_orders where id = new.production_order_id;
  if order_status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตนี้ปิดงานหรือยกเลิกแล้ว ขอเลื่อนไม่ได้' using errcode = 'check_violation';
  end if;
  if new.from_activity_id is not null and not exists (
    select 1 from public.plan_activities
    where id = new.from_activity_id and production_order_id = new.production_order_id
  ) then
    raise exception 'ขั้นที่เลือกไม่ใช่ของใบสั่งผลิตนี้' using errcode = 'check_violation';
  end if;
  new.status := 'pending';
  new.decided_by := null;
  new.decided_at := null;
  new.decision_note := null;
  new.decision_device := null;
  new.shifted_activity_count := null;
  return new;
end;
$$;

create trigger plan_reschedule_requests_validate
  before insert on public.plan_reschedule_requests
  for each row execute function public.validate_reschedule_request();

create trigger plan_reschedule_requests_set_audit_columns
  before insert or update on public.plan_reschedule_requests
  for each row execute function public.set_audit_columns();
create trigger plan_reschedule_requests_write_audit_log
  after insert or update or delete on public.plan_reschedule_requests
  for each row execute function public.write_audit_log();

-- ---------------------------------------------------------------------
-- ตัดสินคำขอ (ทางเดียวที่เปลี่ยนสถานะคำขอได้)
-- อนุมัติ: เลื่อนการ์ดสถานะ planned ของใบสั่งผลิตนั้น ที่เริ่มตั้งแต่การ์ดที่ขอ (หรือทั้งหมด) ไป shift_days วัน
-- ---------------------------------------------------------------------
create function public.decide_reschedule_request(
  target_request_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.plan_reschedule_requests
language plpgsql
security definer
set search_path = ''
as $$
declare
  request public.plan_reschedule_requests;
  shift_from timestamptz;
  shifted_count integer := 0;
  order_number text;
  approver_name text;
begin
  if not public.has_position('executive', 'planner') then
    raise exception 'อนุมัติคำขอเลื่อนได้เฉพาะวางแผนหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into request from public.plan_reschedule_requests where id = target_request_id for update;
  if request.id is null then
    raise exception 'ไม่พบคำขอ' using errcode = 'no_data_found';
  end if;
  if request.status <> 'pending' then
    raise exception 'คำขอนี้ตัดสินไปแล้ว' using errcode = 'check_violation';
  end if;

  if approve then
    select planned_start into shift_from from public.plan_activities where id = request.from_activity_id;
    update public.plan_activities
    set planned_start = planned_start + make_interval(days => request.shift_days),
        planned_end = planned_end + make_interval(days => request.shift_days)
    where production_order_id = request.production_order_id
      and status = 'planned'
      and (shift_from is null or planned_start >= shift_from);
    get diagnostics shifted_count = row_count;
  end if;

  update public.plan_reschedule_requests
  set status = case when approve then 'approved' else 'rejected' end,
      decided_by = auth.uid(),
      decided_at = now(),
      decision_note = nullif(btrim(note), ''),
      decision_device = left(nullif(btrim(device), ''), 300),
      shifted_activity_count = case when approve then shifted_count end
  where id = target_request_id
  returning * into request;

  -- ลงไทม์ไลน์ใบสั่งผลิต
  select coalesce(nullif(nickname, ''), full_name) into approver_name from public.profiles where id = auth.uid();
  insert into public.production_order_events (production_order_id, event_type, note, created_by)
  values (
    request.production_order_id,
    'note',
    case when approve
      then format('อนุมัติขอเลื่อนแผน %s วัน (เลื่อน %s การ์ด) — %s', request.shift_days, shifted_count, request.reason)
      else format('ไม่อนุมัติขอเลื่อนแผน %s วัน — %s%s', request.shift_days, request.reason,
                  coalesce(' · ' || nullif(btrim(note), ''), ''))
    end,
    auth.uid()
  );
  return request;
end;
$$;
revoke all on function public.decide_reschedule_request(uuid, boolean, text, text) from public, anon;
grant execute on function public.decide_reschedule_request(uuid, boolean, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- View สำหรับหน้าจอ (การ์ด "ขอเลื่อนผลิต" ใน mockup 01)
-- ---------------------------------------------------------------------
create view public.v_reschedule_requests
with (security_invoker = true)
as
select
  request.*,
  production_order.document_number as production_order_number,
  sku.name as sku_name,
  activity.activity_type as from_activity_type,
  activity.planned_start as from_activity_start,
  room.code as room_code,
  requester.full_name as requester_name,
  requester.nickname as requester_nickname,
  requester.position_code as requester_position_code
from public.plan_reschedule_requests as request
join public.production_orders as production_order on production_order.id = request.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.plan_activities as activity on activity.id = request.from_activity_id
left join public.production_rooms as room on room.id = activity.production_room_id
left join public.profiles as requester on requester.id = request.created_by;
comment on view public.v_reschedule_requests is 'คำขอเลื่อนแผน + รายละเอียดสำหรับการ์ด';

revoke all on public.v_reschedule_requests from anon, public;
grant select on public.v_reschedule_requests to authenticated;

-- ---------------------------------------------------------------------
-- RLS: ทุกคนอ่านได้ · คลัง/จัดซื้อ/ผลิต ขอได้ · ไม่มีแก้/ลบผ่านแอป (ตัดสินผ่านฟังก์ชันเท่านั้น)
-- ---------------------------------------------------------------------
alter table public.plan_reschedule_requests enable row level security;
revoke all on public.plan_reschedule_requests from anon;

create policy plan_reschedule_requests_select on public.plan_reschedule_requests
  for select to authenticated using (public.is_active_staff());
create policy plan_reschedule_requests_insert on public.plan_reschedule_requests
  for insert to authenticated with check (public.has_position('warehouse', 'purchasing', 'production'));
