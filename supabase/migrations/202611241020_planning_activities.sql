-- =====================================================================
-- Migration 7: กิจกรรมบนกระดานแผนผลิต / ตารางงานรวม (Blueprint 4.3)
-- ทำอะไร:
--   plan_activities              การ์ด 1 ใบ = 1 กิจกรรมของใบสั่งผลิต (เบิก-ชั่ง ผสม บรรจุ แพ็ค ส่ง) + ห้อง + ช่วงเวลา
--   v_master_schedule            ตารางงานรวม (หน้าจอกรองช่วง 3/7/15 วันเอง) พร้อมเลขใบสั่ง/SKU/ห้อง
--   v_room_schedule_conflicts    คู่การ์ดที่ใช้ห้องเดียวกันเวลาซ้อนกัน (คิวชนห้อง) — แสดงเตือน ไม่บล็อก
--   shift_production_order_activities()  เลื่อนทุกการ์ดที่ยังไม่เสร็จของใบสั่งผลิตทีเดียว ("เลื่อนทั้งชุดคลิกเดียว")
-- กติกาสำคัญ:
--   - วางแผนเป็นเจ้าของวันที่ (Blueprint 4.3): เพิ่ม/แก้/เลื่อนการ์ด = วางแผน ผู้บริหาร
--     ฝ่ายอื่น "ขอเลื่อน" — ตารางคำขอจะทำพร้อมหน้าจอ (รอ mockup)
--   - การ์ด "สารเข้า" มาจากนัดของเข้า (ข้อ 5 จัดซื้อ) จะรวมเข้า v_master_schedule ภายหลัง
--   - คิวชนห้อง = เตือนเท่านั้น (ค่าเริ่มต้นรอทบทวน) เพราะบางงานใช้ห้องร่วมกันได้จริง
--   - ใบสั่งผลิตที่ยกเลิกแล้ว ไม่นับในตารางและการชนห้อง
-- Rollback: supabase/rollbacks/202611241020_planning_activities.rollback.sql
-- =====================================================================

create table public.plan_activities (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  -- dispense_weigh เบิก-ชั่ง · mixing ผสม · filling บรรจุ · packing แพ็ค · shipping ส่ง
  activity_type text not null
    check (activity_type in ('dispense_weigh', 'mixing', 'filling', 'packing', 'shipping')),
  production_room_id uuid references public.production_rooms (id),  -- แพ็ค/ส่ง อาจไม่ใช้ห้องผลิต
  planned_start timestamptz not null,
  planned_end timestamptz not null,
  status text not null default 'planned' check (status in ('planned', 'in_progress', 'done', 'cancelled')),
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (planned_end > planned_start)
);
comment on table public.plan_activities is 'การ์ดกิจกรรมบนกระดานแผนผลิต (ห้อง × ช่วงเวลา) ต่อใบสั่งผลิต';

create index plan_activities_time_idx on public.plan_activities (planned_start, planned_end);
create index plan_activities_room_idx on public.plan_activities (production_room_id, planned_start);
create index plan_activities_order_idx on public.plan_activities (production_order_id);

-- ห้องที่ปิดใช้งาน หรือใบสั่งผลิตที่จบ/ยกเลิกแล้ว ลงการ์ดใหม่ไม่ได้
create function public.validate_plan_activity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_status text;
  room_changed boolean := true;
begin
  if tg_op = 'UPDATE' then
    room_changed := new.production_room_id is distinct from old.production_room_id;
    if new.production_order_id is distinct from old.production_order_id then
      raise exception 'ย้ายการ์ดไปใบสั่งผลิตอื่นไม่ได้' using errcode = 'check_violation';
    end if;
  end if;

  select status into order_status from public.production_orders where id = new.production_order_id;
  if tg_op = 'INSERT' and order_status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตนี้ปิดงานหรือยกเลิกแล้ว ลงแผนเพิ่มไม่ได้' using errcode = 'check_violation';
  end if;

  if room_changed and new.production_room_id is not null and not exists (
    select 1 from public.production_rooms where id = new.production_room_id and is_active
  ) then
    raise exception 'ห้องผลิตนี้ปิดใช้งานอยู่' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger plan_activities_validate
  before insert or update on public.plan_activities
  for each row execute function public.validate_plan_activity();

-- ---------------------------------------------------------------------
-- ตารางงานรวม (ไม่รวมการ์ดที่ยกเลิก และใบสั่งผลิตที่ยกเลิก)
-- หน้าจอกรองช่วงวันเอง เช่น 7 วัน: where planned_start < วันนี้ + 7 and planned_end > วันนี้
-- ---------------------------------------------------------------------
create view public.v_master_schedule
with (security_invoker = true)
as
select
  activity.id,
  activity.production_order_id,
  production_order.document_number as production_order_number,
  production_order.status as production_order_status,
  production_order.due_date,
  sku.code as sku_code,
  sku.name as sku_name,
  activity.activity_type,
  activity.production_room_id,
  room.code as room_code,
  activity.planned_start,
  activity.planned_end,
  activity.status,
  activity.notes
from public.plan_activities as activity
join public.production_orders as production_order on production_order.id = activity.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.production_rooms as room on room.id = activity.production_room_id
where activity.status <> 'cancelled'
  and production_order.status <> 'cancelled';
comment on view public.v_master_schedule is 'ตารางงานรวม / กระดานแผน (Blueprint 4.3)';

-- คิวชนห้อง: ห้องเดียวกัน ช่วงเวลาซ้อนกัน (เริ่มก่อนอีกใบจบ และจบหลังอีกใบเริ่ม)
-- ตัวอย่าง: L1 08:00-12:00 กับ L1 11:00-15:00 → ชน · L1 08:00-12:00 กับ L1 12:00-15:00 → ไม่ชน (ต่อกันพอดี)
-- นับเฉพาะการ์ดที่ยังไม่เสร็จ/ไม่ยกเลิก · แต่ละคู่แสดงครั้งเดียว
create view public.v_room_schedule_conflicts
with (security_invoker = true)
as
select
  first_activity.production_room_id,
  first_activity.room_code,
  first_activity.id as first_activity_id,
  first_activity.production_order_number as first_production_order_number,
  first_activity.planned_start as first_start,
  first_activity.planned_end as first_end,
  second_activity.id as second_activity_id,
  second_activity.production_order_number as second_production_order_number,
  second_activity.planned_start as second_start,
  second_activity.planned_end as second_end
from public.v_master_schedule as first_activity
join public.v_master_schedule as second_activity
  on second_activity.production_room_id = first_activity.production_room_id
  and first_activity.id < second_activity.id
  and first_activity.planned_start < second_activity.planned_end
  and second_activity.planned_start < first_activity.planned_end
where first_activity.status in ('planned', 'in_progress')
  and second_activity.status in ('planned', 'in_progress');
comment on view public.v_room_schedule_conflicts is 'คู่การ์ดที่ใช้ห้องเดียวกันเวลาซ้อนกัน (เตือนวางแผน)';

revoke all on public.v_master_schedule, public.v_room_schedule_conflicts from anon, public;
grant select on public.v_master_schedule, public.v_room_schedule_conflicts to authenticated;

-- ---------------------------------------------------------------------
-- เลื่อนทั้งชุด: ขั้นล่าช้า → เลื่อนทุกการ์ดที่ยังไม่เสร็จของใบสั่งผลิตเดียวกันเท่ากัน (Blueprint 4.3)
-- ตัวอย่าง: ผสมล่าช้า 1 วัน → shift_production_order_activities(<id>, interval '1 day')
--          การ์ดบรรจุ แพ็ค ส่ง ที่ยัง planned เลื่อนตาม +1 วัน · การ์ดที่ done แล้วไม่ขยับ
-- ใช้สิทธิ์ของผู้เรียก (RLS: วางแผน/ผู้บริหาร) · คืนจำนวนการ์ดที่เลื่อน
-- ---------------------------------------------------------------------
create function public.shift_production_order_activities(
  target_order_id uuid,
  shift_by interval,
  from_time timestamptz default null   -- เลื่อนเฉพาะการ์ดที่เริ่มตั้งแต่เวลานี้ (ว่าง = ทุกการ์ดที่ยังไม่เสร็จ)
)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  shifted_count integer;
begin
  update public.plan_activities
  set planned_start = planned_start + shift_by,
      planned_end = planned_end + shift_by
  where production_order_id = target_order_id
    and status = 'planned'
    and (from_time is null or planned_start >= from_time);
  get diagnostics shifted_count = row_count;
  return shifted_count;
end;
$$;
revoke all on function public.shift_production_order_activities(uuid, interval, timestamptz) from public, anon;
grant execute on function public.shift_production_order_activities(uuid, interval, timestamptz) to authenticated;

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
create trigger plan_activities_set_audit_columns
  before insert or update on public.plan_activities
  for each row execute function public.set_audit_columns();
create trigger plan_activities_write_audit_log
  after insert or update or delete on public.plan_activities
  for each row execute function public.write_audit_log();

alter table public.plan_activities enable row level security;
revoke all on public.plan_activities from anon;

create policy plan_activities_select on public.plan_activities
  for select to authenticated using (public.is_active_staff());
create policy plan_activities_insert on public.plan_activities
  for insert to authenticated with check (public.has_position('executive', 'planner'));
create policy plan_activities_update on public.plan_activities
  for update to authenticated
  using (public.has_position('executive', 'planner'))
  with check (public.has_position('executive', 'planner'));
