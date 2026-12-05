-- =====================================================================
-- Migration 11: ขอซื้อ (PR) → ใบสั่งซื้อ (PO) → อนุมัติบนมือถือ (Blueprint 3, 4.5 · mockup 04)
-- ทำอะไร:
--   purchase_requests / purchase_request_items      ใบขอซื้อ PR-2569-0001 (จากสารที่ขาดในแผนจอง หรือกรอกเอง)
--   purchase_orders / purchase_order_items          ใบสั่งซื้อ PO-2569-0001: Supplier · สาร (Code) · จำนวน · VAT · กำหนดส่ง
--   purchase_order_item_prices                      ราคาต่อหน่วย (ลับ: เห็นเฉพาะผู้เห็นต้นทุน — ผู้บริหาร R&D จัดซื้อ)
--   purchase_order_events                           ประวัติ: สร้าง · ส่งขออนุมัติ · อนุมัติ · ตีกลับ · ยกเลิก · นัด/เลื่อนของเข้า
--   ฟังก์ชัน (ทางเดียวที่เขียนข้อมูลได้ — ตรวจตำแหน่งในตัว):
--     create_purchase_request()   จัดซื้อ วางแผน ผู้บริหาร
--     save_purchase_order()       จัดซื้อ ผู้บริหาร (แก้ได้เฉพาะ "ร่าง")
--     submit_purchase_order()     จัดซื้อ ผู้บริหาร → รออนุมัติ
--     decide_purchase_order()     ผู้บริหารคนใดคนหนึ่ง (Blueprint 3: ไม่มีวงเงิน) · บันทึกชื่อ เวลา อุปกรณ์
--                                 อนุมัติ → ราคาซื้อล่าสุดของสารอัปเดตอัตโนมัติ (ใช้ในต้นทุน BOM)
--                                 ตีกลับ → ต้องมีเหตุผล → กลับเป็นร่างให้จัดซื้อแก้แล้วส่งใหม่
--     cancel_purchase_order() / cancel_purchase_request()   ต้องมีเหตุผล
-- สถานะ PO: draft ร่าง → pending_approval รออนุมัติ → approved อนุมัติแล้ว · cancelled ยกเลิก
--           (รับของ/รับบางส่วน มาในเฟส 2)
-- ตัวอย่างตัวเลข (mockup 04): M-0017 150 kg × 180 = 27,000 · M-0042 120 kg × 42 = 5,040 · รวมก่อน VAT 32,040
--                             VAT 7% = 2,242.80 · รวม 34,282.80 บาท
-- Rollback: supabase/rollbacks/202611281000_purchase_requests_orders.rollback.sql
-- =====================================================================

insert into public.document_types (code, name_th, prefix) values
  ('purchase_request', 'ใบขอซื้อ', 'PR'),
  ('purchase_order', 'ใบสั่งซื้อ', 'PO');

-- ---------------------------------------------------------------------
-- ใบขอซื้อ
-- ---------------------------------------------------------------------
create table public.purchase_requests (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,
  -- reservation_shortage = สร้างจากสารที่ขาดในหน้าแผนจอง · manual = กรอกเอง
  source text not null default 'manual' check (source in ('manual', 'reservation_shortage')),
  production_order_id uuid references public.production_orders (id),   -- "สำหรับงาน" (ไม่บังคับ)
  needed_by date,
  -- open = รอทำ PO · ordered = ทำ PO แล้ว · cancelled = ยกเลิก
  status text not null default 'open' check (status in ('open', 'ordered', 'cancelled')),
  cancel_reason text,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.purchase_requests is 'ใบขอซื้อ (PR) — จากสารที่ขาดในแผนจอง หรือกรอกเอง';

create table public.purchase_request_items (
  id uuid primary key default gen_random_uuid(),
  purchase_request_id uuid not null references public.purchase_requests (id),
  material_id uuid not null references public.materials (id),
  quantity numeric(14, 4) not null check (quantity > 0),     -- หน่วยสต็อกของสาร
  sort_order smallint not null default 100,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index purchase_request_items_request_idx on public.purchase_request_items (purchase_request_id);

create trigger purchase_requests_assign_number
  before insert or update on public.purchase_requests
  for each row execute function public.assign_document_number('purchase_request');

-- ---------------------------------------------------------------------
-- ใบสั่งซื้อ
-- ---------------------------------------------------------------------
create table public.purchase_orders (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,
  supplier_id uuid not null references public.suppliers (id),
  purchase_request_id uuid references public.purchase_requests (id),
  production_order_id uuid references public.production_orders (id),   -- "สำหรับงาน"
  required_by date,                                                    -- ต้องการของภายใน
  vat_percent numeric(5, 2) not null default 7 check (vat_percent between 0 and 30),
  status text not null default 'draft'
    check (status in ('draft', 'pending_approval', 'approved', 'cancelled')),
  notes text,
  submitted_at timestamptz,
  submitted_by uuid,
  approved_at timestamptz,
  approved_by uuid,
  approval_device text,
  approval_note text,
  returned_reason text,          -- เหตุผลล่าสุดที่ผู้บริหารตีกลับ
  cancel_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.purchase_orders is 'ใบสั่งซื้อ Supplier (PO) — แก้ได้เฉพาะร่าง · อนุมัติโดยผู้บริหารคนใดคนหนึ่ง';
create index purchase_orders_status_idx on public.purchase_orders (status);

create trigger purchase_orders_assign_number
  before insert or update on public.purchase_orders
  for each row execute function public.assign_document_number('purchase_order');

create table public.purchase_order_items (
  id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid not null references public.purchase_orders (id),
  purchase_request_item_id uuid references public.purchase_request_items (id),
  material_id uuid not null references public.materials (id),
  quantity numeric(14, 4) not null check (quantity > 0),
  sort_order smallint not null default 100,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index purchase_order_items_order_idx on public.purchase_order_items (purchase_order_id);
create index purchase_order_items_material_idx on public.purchase_order_items (material_id);

-- ราคาต่อหน่วย (ลับ) — แยกตารางเพื่อให้ RLS ไม่ส่งราคาให้คลัง/วางแผน/หน้างาน
create table public.purchase_order_item_prices (
  id uuid primary key default gen_random_uuid(),
  purchase_order_item_id uuid not null unique references public.purchase_order_items (id),
  unit_price numeric(14, 4) not null check (unit_price >= 0),     -- บาท/หน่วยสต็อก ก่อน VAT
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.purchase_order_item_prices is 'ราคาซื้อต่อหน่วย (ก่อน VAT) — เห็นเฉพาะผู้บริหาร R&D จัดซื้อ';

create table public.purchase_order_events (
  id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid not null references public.purchase_orders (id),
  event_type text not null check (event_type in (
    'created', 'submitted', 'approved', 'returned', 'cancelled', 'delivery_scheduled', 'delivery_rescheduled'
  )),
  note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index purchase_order_events_order_idx on public.purchase_order_events (purchase_order_id, created_at);

-- ---------------------------------------------------------------------
-- audit + RLS (อ่านอย่างเดียว — เขียนผ่านฟังก์ชันด้านล่างเท่านั้น)
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'purchase_requests', 'purchase_request_items', 'purchase_orders', 'purchase_order_items',
    'purchase_order_item_prices', 'purchase_order_events'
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
  end loop;
end;
$$;

-- หัวเอกสารและจำนวน (Code) ทุกตำแหน่งอ่านได้ · ชื่อ Supplier ถูกกรองด้วย RLS ของ suppliers อยู่แล้ว
create policy purchase_requests_select on public.purchase_requests
  for select to authenticated using (public.is_active_staff());
create policy purchase_request_items_select on public.purchase_request_items
  for select to authenticated using (public.is_active_staff());
create policy purchase_orders_select on public.purchase_orders
  for select to authenticated using (public.is_active_staff());
create policy purchase_order_items_select on public.purchase_order_items
  for select to authenticated using (public.is_active_staff());
create policy purchase_order_events_select on public.purchase_order_events
  for select to authenticated using (public.is_active_staff());
-- ราคา: เฉพาะผู้เห็นต้นทุน
create policy purchase_order_item_prices_select on public.purchase_order_item_prices
  for select to authenticated using (public.can_see_costs());

-- ---------------------------------------------------------------------
-- ฟังก์ชันเขียนข้อมูล (security definer + ตรวจตำแหน่งเอง)
-- ---------------------------------------------------------------------

-- ใบขอซื้อ: items = [{ "material_id": uuid, "quantity": >0, "notes": text }]
create function public.create_purchase_request(
  items jsonb,
  needed_by date default null,
  source text default 'manual',
  production_order_id uuid default null,
  notes text default null
)
returns public.purchase_requests
language plpgsql
security definer
set search_path = ''
as $$
declare
  new_request public.purchase_requests;
  request_item jsonb;
  item_index integer := 0;
begin
  if not public.has_position('executive', 'purchasing', 'planner') then
    raise exception 'สร้างใบขอซื้อได้เฉพาะจัดซื้อ วางแผน ผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มสารอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  insert into public.purchase_requests (source, production_order_id, needed_by, notes)
  values (create_purchase_request.source, create_purchase_request.production_order_id,
          create_purchase_request.needed_by, create_purchase_request.notes)
  returning * into new_request;
  for request_item in select * from jsonb_array_elements(items) loop
    item_index := item_index + 1;
    insert into public.purchase_request_items (purchase_request_id, material_id, quantity, notes, sort_order)
    values (new_request.id, (request_item ->> 'material_id')::uuid, (request_item ->> 'quantity')::numeric,
            nullif(request_item ->> 'notes', ''), item_index * 10);
  end loop;
  return new_request;
end;
$$;

create function public.cancel_purchase_request(target_request_id uuid, reason text)
returns public.purchase_requests
language plpgsql
security definer
set search_path = ''
as $$
declare
  request public.purchase_requests;
begin
  if not public.has_position('executive', 'purchasing', 'planner') then
    raise exception 'ยกเลิกใบขอซื้อได้เฉพาะจัดซื้อ วางแผน ผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'กรุณาใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.purchase_requests set status = 'cancelled', cancel_reason = btrim(reason)
  where id = target_request_id and status = 'open'
  returning * into request;
  if request.id is null then
    raise exception 'ใบขอซื้อนี้ทำ PO แล้วหรือยกเลิกไปแล้ว' using errcode = 'check_violation';
  end if;
  return request;
end;
$$;

-- บันทึก PO (สร้างใหม่ / แก้ร่าง) ทั้งใบในคำสั่งเดียว
-- items = [{ "material_id": uuid, "quantity": >0, "unit_price": >=0, "purchase_request_item_id": uuid|null }]
create function public.save_purchase_order(
  target_order_id uuid,
  supplier_id uuid,
  items jsonb,
  required_by date default null,
  vat_percent numeric default 7,
  purchase_request_id uuid default null,
  production_order_id uuid default null,
  notes text default null
)
returns public.purchase_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_order public.purchase_orders;
  order_item jsonb;
  new_item_id uuid;
  item_index integer := 0;
begin
  if not public.has_position('executive', 'purchasing') then
    raise exception 'ทำใบสั่งซื้อได้เฉพาะจัดซื้อหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มสารอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if exists (select 1 from jsonb_array_elements(items) as row_item
             where nullif(row_item ->> 'unit_price', '') is null or (row_item ->> 'unit_price')::numeric < 0) then
    raise exception 'กรอกราคาต่อหน่วยทุกรายการ (ตั้งแต่ 0)' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.suppliers where id = save_purchase_order.supplier_id and is_active) then
    raise exception 'เลือก Supplier ที่ใช้งานอยู่' using errcode = 'check_violation';
  end if;

  if target_order_id is null then
    insert into public.purchase_orders (supplier_id, purchase_request_id, production_order_id, required_by, vat_percent, notes)
    values (save_purchase_order.supplier_id, save_purchase_order.purchase_request_id,
            save_purchase_order.production_order_id, save_purchase_order.required_by,
            coalesce(save_purchase_order.vat_percent, 7), save_purchase_order.notes)
    returning * into saved_order;
    insert into public.purchase_order_events (purchase_order_id, event_type, note, created_by)
    values (saved_order.id, 'created',
            case when save_purchase_order.purchase_request_id is not null
              then 'จากใบขอซื้อ ' || (select document_number from public.purchase_requests where id = save_purchase_order.purchase_request_id) end,
            auth.uid());
  else
    select * into saved_order from public.purchase_orders where id = target_order_id for update;
    if saved_order.id is null then
      raise exception 'ไม่พบใบสั่งซื้อ' using errcode = 'no_data_found';
    end if;
    if saved_order.status <> 'draft' then
      raise exception 'ใบสั่งซื้อนี้ไม่ใช่ร่างแล้ว แก้ไม่ได้' using errcode = 'check_violation';
    end if;
    delete from public.purchase_order_item_prices
    where purchase_order_item_id in (select id from public.purchase_order_items where purchase_order_id = target_order_id);
    delete from public.purchase_order_items where purchase_order_id = target_order_id;
    update public.purchase_orders
    set supplier_id = save_purchase_order.supplier_id,
        required_by = save_purchase_order.required_by,
        vat_percent = coalesce(save_purchase_order.vat_percent, 7),
        production_order_id = save_purchase_order.production_order_id,
        notes = save_purchase_order.notes
    where id = target_order_id
    returning * into saved_order;
  end if;

  for order_item in select * from jsonb_array_elements(items) loop
    item_index := item_index + 1;
    insert into public.purchase_order_items (purchase_order_id, purchase_request_item_id, material_id, quantity, sort_order)
    values (saved_order.id, nullif(order_item ->> 'purchase_request_item_id', '')::uuid,
            (order_item ->> 'material_id')::uuid, (order_item ->> 'quantity')::numeric, item_index * 10)
    returning id into new_item_id;
    insert into public.purchase_order_item_prices (purchase_order_item_id, unit_price)
    values (new_item_id, (order_item ->> 'unit_price')::numeric);
  end loop;

  -- ใบขอซื้อที่ทำ PO แล้ว
  if saved_order.purchase_request_id is not null then
    update public.purchase_requests set status = 'ordered'
    where id = saved_order.purchase_request_id and status = 'open';
  end if;
  return saved_order;
end;
$$;

create function public.submit_purchase_order(target_order_id uuid)
returns public.purchase_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_order public.purchase_orders;
begin
  if not public.has_position('executive', 'purchasing') then
    raise exception 'ส่งขออนุมัติได้เฉพาะจัดซื้อหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  update public.purchase_orders
  set status = 'pending_approval', submitted_at = now(), submitted_by = auth.uid()
  where id = target_order_id and status = 'draft'
    and exists (select 1 from public.purchase_order_items where purchase_order_id = target_order_id)
  returning * into saved_order;
  if saved_order.id is null then
    raise exception 'ส่งขออนุมัติไม่ได้ (ไม่ใช่ร่าง หรือยังไม่มีรายการ)' using errcode = 'check_violation';
  end if;
  insert into public.purchase_order_events (purchase_order_id, event_type, note, created_by)
  values (target_order_id, 'submitted', 'ส่งขออนุมัติ', auth.uid());
  return saved_order;
end;
$$;

-- อนุมัติ/ตีกลับ — ผู้บริหารคนใดคนหนึ่ง (Blueprint 3) · บันทึกชื่อ เวลา อุปกรณ์ (CLAUDE.md ข้อ 5)
create function public.decide_purchase_order(
  target_order_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.purchase_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_order public.purchase_orders;
  clean_note text := nullif(btrim(note), '');
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  if not public.has_position('executive') then
    raise exception 'อนุมัติใบสั่งซื้อได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_order from public.purchase_orders where id = target_order_id for update;
  if saved_order.id is null then
    raise exception 'ไม่พบใบสั่งซื้อ' using errcode = 'no_data_found';
  end if;
  if saved_order.status <> 'pending_approval' then
    raise exception 'ใบสั่งซื้อนี้ไม่ได้รออนุมัติ (อาจมีผู้บริหารท่านอื่นตัดสินแล้ว)' using errcode = 'check_violation';
  end if;

  if approve then
    update public.purchase_orders
    set status = 'approved', approved_at = now(), approved_by = auth.uid(),
        approval_device = clean_device, approval_note = clean_note
    where id = target_order_id
    returning * into saved_order;
    -- ราคาซื้อล่าสุดของสาร = ราคาใน PO ที่อนุมัติ (ใช้ในต้นทุน BOM แบบ "ราคาซื้อล่าสุด")
    insert into public.material_prices (material_id, supplier_id, price_type, unit_price, effective_from, notes)
    select item.material_id, saved_order.supplier_id, 'last_purchase', price.unit_price,
           (now() at time zone 'Asia/Bangkok')::date, 'จาก ' || saved_order.document_number
    from public.purchase_order_items as item
    join public.purchase_order_item_prices as price on price.purchase_order_item_id = item.id
    where item.purchase_order_id = target_order_id;
    insert into public.purchase_order_events (purchase_order_id, event_type, note, device, created_by)
    values (target_order_id, 'approved', clean_note, clean_device, auth.uid());
  else
    if clean_note is null then
      raise exception 'ตีกลับต้องใส่เหตุผล' using errcode = 'check_violation';
    end if;
    update public.purchase_orders
    set status = 'draft', returned_reason = clean_note, submitted_at = null, submitted_by = null
    where id = target_order_id
    returning * into saved_order;
    insert into public.purchase_order_events (purchase_order_id, event_type, note, device, created_by)
    values (target_order_id, 'returned', clean_note, clean_device, auth.uid());
  end if;
  return saved_order;
end;
$$;

create function public.cancel_purchase_order(target_order_id uuid, reason text)
returns public.purchase_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_order public.purchase_orders;
begin
  if not public.has_position('executive', 'purchasing') then
    raise exception 'ยกเลิกใบสั่งซื้อได้เฉพาะจัดซื้อหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'กรุณาใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.purchase_orders set status = 'cancelled', cancel_reason = btrim(reason)
  where id = target_order_id and status <> 'cancelled'
  returning * into saved_order;
  if saved_order.id is null then
    raise exception 'ไม่พบใบสั่งซื้อ หรือยกเลิกไปแล้ว' using errcode = 'check_violation';
  end if;
  insert into public.purchase_order_events (purchase_order_id, event_type, note, created_by)
  values (target_order_id, 'cancelled', btrim(reason), auth.uid());
  return saved_order;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.create_purchase_request(jsonb, date, text, uuid, text)',
    'public.cancel_purchase_request(uuid, text)',
    'public.save_purchase_order(uuid, uuid, jsonb, date, numeric, uuid, uuid, text)',
    'public.submit_purchase_order(uuid)',
    'public.decide_purchase_order(uuid, boolean, text, text)',
    'public.cancel_purchase_order(uuid, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;
