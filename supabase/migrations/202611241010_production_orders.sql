-- =====================================================================
-- Migration 6: ใบสั่งผลิต (แกนกลาง) + สถานะ + ไทม์ไลน์ (Blueprint 4.2)
-- ทำอะไร:
--   production_orders        ใบสั่งผลิต MO-2569-0001 · 1 ใบ = 1 SKU = 1 BOM (เวอร์ชันที่ใช้งานตอนสร้าง) = 1 ลูกค้า
--   production_order_events  ไทม์ไลน์: สร้าง · เปลี่ยนสถานะ · ยกเลิก · หมายเหตุ (รูปแนบจะผูกเพิ่มเมื่อมีตาราง attachments)
--   change_production_order_status()  เปลี่ยนสถานะได้ทางเดียว ตรวจลำดับ + สิทธิ์ + บันทึกไทม์ไลน์
--   v_production_orders      ใบสั่งผลิต + ข้อมูลที่หน้าจอใช้ (เลข PO ลูกค้า, SKU, จำนวนตามทฤษฎี)
-- ลำดับสถานะ (Blueprint 4.2 + ยกเลิก ตาม DECISIONS 2569-11-24):
--   draft ร่าง → waiting_materials รอวัตถุดิบ → ready_to_produce พร้อมผลิต → in_production กำลังผลิต
--   → awaiting_packing รอแพ็ค → packed แพ็คแล้ว/FG → shipped_closed ส่งแล้ว/ปิดงาน
--   cancelled ยกเลิก: ได้เฉพาะก่อนเริ่มผลิต ต้องใส่เหตุผล · ผู้บริหาร/ผู้จัดการโรงงานเท่านั้น
-- กติกาสำคัญ:
--   - customer_id ว่าง = "ผลิตเก็บ" (Blueprint 10) · ถ้าผูกรายการ PO ลูกค้า ลูกค้าและ SKU ต้องตรงกับ PO
--   - BOM ต้องเป็นเวอร์ชันที่ใช้งาน (active) ตอนสร้าง แล้วตรึงไว้ — เปลี่ยนสูตรภายหลังไม่กระทบใบเดิม
--   - คอลัมน์ status แก้ตรง ๆ ไม่ได้ (ถอนสิทธิ์ระดับคอลัมน์) ต้องผ่าน change_production_order_status()
--   - เริ่มผลิตแล้ว แก้ SKU / BOM / จำนวน Batch ไม่ได้
--   - ไม่มีการลบ ใช้สถานะยกเลิก
-- Rollback: supabase/rollbacks/202611241010_production_orders.rollback.sql
-- =====================================================================

create table public.production_orders (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,             -- MO-2569-0001 (ระบบออกให้)
  customer_po_item_id uuid references public.customer_po_items (id),
  customer_id uuid references public.customers (id),  -- null = ผลิตเก็บ
  sku_id uuid not null references public.skus (id),
  bom_id uuid not null references public.boms (id),
  planned_batch_count integer not null check (planned_batch_count > 0),
  due_date date,                                    -- วันที่ต้องเสร็จ (ส่ง/เข้า FG)
  status text not null default 'draft' check (status in (
    'draft', 'waiting_materials', 'ready_to_produce', 'in_production',
    'awaiting_packing', 'packed', 'shipped_closed', 'cancelled'
  )),
  cancel_reason text,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.production_orders is 'ใบสั่งผลิต — แกนที่ทุกรายการ (ใบเบิก Batch QC แพ็ค ส่ง) เกาะเพื่อย้อนรอย';
comment on column public.production_orders.customer_id is 'null = ผลิตเก็บ (ไม่ผูกลูกค้า)';
comment on column public.production_orders.bom_id is 'BOM เวอร์ชันที่ใช้ ตรึงตั้งแต่สร้าง';

create index production_orders_status_idx on public.production_orders (status);
create index production_orders_customer_po_item_idx on public.production_orders (customer_po_item_id);
create index production_orders_sku_idx on public.production_orders (sku_id);

create trigger production_orders_assign_number
  before insert or update on public.production_orders
  for each row execute function public.assign_document_number('production_order');

-- ---------------------------------------------------------------------
-- ตรวจความถูกต้องตอนเพิ่ม/แก้
-- ---------------------------------------------------------------------
create function public.validate_production_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  po_item record;
  bom_row record;
begin
  -- ผูก PO ลูกค้า → ลูกค้า/SKU มาจาก PO เสมอ (กันกรอกไม่ตรงกัน)
  if new.customer_po_item_id is not null then
    select item.sku_id, po.customer_id, po.status
      into po_item
    from public.customer_po_items as item
    join public.customer_purchase_orders as po on po.id = item.customer_po_id
    where item.id = new.customer_po_item_id;
    if po_item.sku_id is distinct from new.sku_id then
      raise exception 'SKU ของใบสั่งผลิตต้องตรงกับรายการใน PO ลูกค้า' using errcode = 'check_violation';
    end if;
    if tg_op = 'INSERT' and po_item.status <> 'open' then
      raise exception 'PO ลูกค้านี้ปิดหรือยกเลิกแล้ว สร้างใบสั่งผลิตเพิ่มไม่ได้' using errcode = 'check_violation';
    end if;
    new.customer_id := po_item.customer_id;
  end if;

  select bom.sku_id, bom.status into bom_row from public.boms as bom where bom.id = new.bom_id;
  if bom_row.sku_id is distinct from new.sku_id then
    raise exception 'BOM ที่เลือกไม่ใช่ของ SKU นี้' using errcode = 'check_violation';
  end if;

  if tg_op = 'INSERT' then
    if bom_row.status <> 'active' then
      raise exception 'ต้องใช้ BOM เวอร์ชันที่ใช้งานอยู่ (active)' using errcode = 'check_violation';
    end if;
    new.status := 'draft';           -- ใบใหม่เริ่มที่ร่างเสมอ
    new.cancel_reason := null;
  else
    -- เริ่มผลิตแล้ว: แก้สิ่งที่กระทบการเบิก/ผลิตไม่ได้
    if old.status in ('in_production', 'awaiting_packing', 'packed', 'shipped_closed', 'cancelled')
       and (new.sku_id is distinct from old.sku_id
            or new.bom_id is distinct from old.bom_id
            or new.planned_batch_count is distinct from old.planned_batch_count
            or new.customer_po_item_id is distinct from old.customer_po_item_id) then
      raise exception 'ใบสั่งผลิตสถานะ % แก้ SKU/BOM/จำนวน Batch ไม่ได้', old.status
        using errcode = 'check_violation';
    end if;
  end if;
  return new;
end;
$$;

create trigger production_orders_validate
  before insert or update on public.production_orders
  for each row execute function public.validate_production_order();

-- ---------------------------------------------------------------------
-- ไทม์ไลน์
-- ---------------------------------------------------------------------
create table public.production_order_events (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  event_type text not null check (event_type in ('created', 'status_changed', 'cancelled', 'note')),
  from_status text,
  to_status text,
  note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  -- หมายเหตุต้องมีข้อความ และไม่ใส่สถานะ (กันพนักงานเพิ่ม "เหตุการณ์เปลี่ยนสถานะ" ปลอมในไทม์ไลน์)
  check (event_type <> 'note' or (nullif(btrim(note), '') is not null and from_status is null and to_status is null))
);
comment on table public.production_order_events is 'ไทม์ไลน์ใบสั่งผลิต (ใคร ทำอะไร เมื่อไร) — เพิ่มอย่างเดียว ไม่แก้ ไม่ลบ';

create index production_order_events_order_idx
  on public.production_order_events (production_order_id, created_at);

-- สร้างใบสั่งผลิต → บันทึกเหตุการณ์ "สร้าง" อัตโนมัติ
create function public.log_production_order_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.production_order_events (production_order_id, event_type, to_status, created_by)
  values (new.id, 'created', new.status, auth.uid());
  return new;
end;
$$;

create trigger production_orders_log_created
  after insert on public.production_orders
  for each row execute function public.log_production_order_created();

-- ---------------------------------------------------------------------
-- เปลี่ยนสถานะ (ทางเดียวที่เปลี่ยนได้)
-- ลำดับที่อนุญาต:
--   draft             → waiting_materials, ready_to_produce, cancelled
--   waiting_materials → ready_to_produce, cancelled
--   ready_to_produce  → waiting_materials (สารถูกดึงไปใช้งานอื่น), in_production, cancelled
--   in_production     → awaiting_packing
--   awaiting_packing  → packed
--   packed            → shipped_closed
--   shipped_closed / cancelled → (จบ ไม่เปลี่ยนอีก)
-- ใครเปลี่ยนได้ (ค่าเริ่มต้นเฟส 1 รอทบทวน — เฟส 2-3 ระบบจะเปลี่ยนอัตโนมัติจากใบเบิก/ผลิต/แพ็ค/ส่ง):
--   ยกเลิก = ผู้บริหาร ผู้จัดการโรงงาน · อื่น ๆ = ผู้บริหาร ผู้จัดการโรงงาน วางแผน
-- ---------------------------------------------------------------------
create function public.allowed_next_production_statuses(current_status text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case current_status
    when 'draft' then array['waiting_materials', 'ready_to_produce', 'cancelled']
    when 'waiting_materials' then array['ready_to_produce', 'cancelled']
    when 'ready_to_produce' then array['waiting_materials', 'in_production', 'cancelled']
    when 'in_production' then array['awaiting_packing']
    when 'awaiting_packing' then array['packed']
    when 'packed' then array['shipped_closed']
    else array[]::text[]
  end
$$;

create function public.change_production_order_status(
  target_order_id uuid,
  new_status text,
  reason text default null
)
returns public.production_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_order public.production_orders;
  previous_status text;
begin
  if new_status = 'cancelled' then
    if not public.has_position('executive', 'factory_manager') then
      raise exception 'ยกเลิกใบสั่งผลิตได้เฉพาะผู้บริหารหรือผู้จัดการโรงงาน'
        using errcode = 'insufficient_privilege';
    end if;
    if nullif(btrim(reason), '') is null then
      raise exception 'กรุณาใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
    end if;
  elsif not public.has_position('executive', 'factory_manager', 'planner') then
    raise exception 'ตำแหน่งของคุณเปลี่ยนสถานะใบสั่งผลิตไม่ได้' using errcode = 'insufficient_privilege';
  end if;

  select * into current_order from public.production_orders where id = target_order_id for update;
  if current_order.id is null then
    raise exception 'ไม่พบใบสั่งผลิต' using errcode = 'no_data_found';
  end if;
  if not new_status = any (public.allowed_next_production_statuses(current_order.status)) then
    raise exception 'เปลี่ยนสถานะจาก % เป็น % ไม่ได้', current_order.status, new_status
      using errcode = 'check_violation';
  end if;
  previous_status := current_order.status;

  update public.production_orders
  set status = new_status,
      cancel_reason = case when new_status = 'cancelled' then btrim(reason) else cancel_reason end
  where id = target_order_id
  returning * into current_order;

  insert into public.production_order_events
    (production_order_id, event_type, from_status, to_status, note, created_by)
  values (
    target_order_id,
    case when new_status = 'cancelled' then 'cancelled' else 'status_changed' end,
    previous_status,
    new_status,
    nullif(btrim(reason), ''),
    auth.uid()
  );
  return current_order;
end;
$$;
revoke all on function public.change_production_order_status(uuid, text, text) from public, anon;
grant execute on function public.change_production_order_status(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- View สำหรับหน้าจอ
-- จำนวนตามทฤษฎี = จำนวน Batch × ซองต่อ Batch ของ BOM
-- ตัวอย่าง: 5 Batch × 9,000 ซอง = 45,000 ซอง (= 50 ลัง ของ SKU ที่ 1 ลัง 900 ซอง)
-- ---------------------------------------------------------------------
create view public.v_production_orders
with (security_invoker = true)
as
select
  production_order.*,
  production_order.customer_id is null as is_make_to_stock,
  customer.name as customer_name,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference,
  sku.code as sku_code,
  sku.name as sku_name,
  bom.version as bom_version,
  production_order.planned_batch_count * bom.output_base_units_per_batch as planned_base_units
from public.production_orders as production_order
join public.skus as sku on sku.id = production_order.sku_id
join public.boms as bom on bom.id = production_order.bom_id
left join public.customers as customer on customer.id = production_order.customer_id
left join public.customer_po_items as po_item on po_item.id = production_order.customer_po_item_id
left join public.customer_purchase_orders as customer_po on customer_po.id = po_item.customer_po_id;
comment on view public.v_production_orders is 'ใบสั่งผลิต + ชื่อลูกค้า/SKU/เลข PO + จำนวนตามทฤษฎี';

-- ความคืบหน้าต่อรายการ PO ลูกค้า: สั่งเท่าไร วางแผนผลิตไปแล้วเท่าไร (ไม่นับใบที่ยกเลิก)
-- ตัวอย่าง: สั่ง 45,000 ซอง · มีใบสั่งผลิต 3 Batch × 9,000 = 27,000 → ยังต้องวางแผนอีก 18,000
create view public.v_customer_po_item_progress
with (security_invoker = true)
as
select
  item.id as customer_po_item_id,
  item.customer_po_id,
  item.sku_id,
  item.ordered_base_units,
  coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as planned_base_units,
  item.ordered_base_units - coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as remaining_base_units
from public.customer_po_items as item
left join public.production_orders as production_order on production_order.customer_po_item_id = item.id
left join public.boms as bom on bom.id = production_order.bom_id
group by item.id;
comment on view public.v_customer_po_item_progress is 'ยอดสั่ง vs ยอดที่มีใบสั่งผลิตแล้ว ต่อรายการ PO ลูกค้า';

revoke all on public.v_production_orders, public.v_customer_po_item_progress from anon, public;
grant select on public.v_production_orders, public.v_customer_po_item_progress to authenticated;

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array['production_orders', 'production_order_events'] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
  end loop;
end;
$$;

alter table public.production_orders enable row level security;
alter table public.production_order_events enable row level security;
revoke all on public.production_orders, public.production_order_events from anon;

-- สถานะแก้ตรงไม่ได้: ถอนสิทธิ์ update ทั้งตาราง แล้วให้คืนเฉพาะคอลัมน์ที่แก้ได้
revoke update on public.production_orders from authenticated;
grant update (customer_po_item_id, sku_id, bom_id, planned_batch_count, due_date, notes)
  on public.production_orders to authenticated;

create policy production_orders_select on public.production_orders
  for select to authenticated using (public.is_active_staff());
create policy production_orders_insert on public.production_orders
  for insert to authenticated with check (public.has_position('executive', 'factory_manager', 'planner'));
create policy production_orders_update on public.production_orders
  for update to authenticated
  using (public.has_position('executive', 'factory_manager', 'planner'))
  with check (public.has_position('executive', 'factory_manager', 'planner'));

-- ไทม์ไลน์: ทุกคนอ่านได้ · พนักงานเพิ่มได้เฉพาะ "หมายเหตุ" (เหตุการณ์อื่นระบบบันทึกเอง) · แก้/ลบไม่ได้
create policy production_order_events_select on public.production_order_events
  for select to authenticated using (public.is_active_staff());
create policy production_order_events_insert_note on public.production_order_events
  for insert to authenticated
  with check (public.is_active_staff() and event_type = 'note');
