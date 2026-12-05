-- =====================================================================
-- MIGRATIONS-20 — ชุดที่ 20: บัญชีสลับมุมมองตำแหน่ง (สิทธิ์ฐานข้อมูลตามตำแหน่งที่เลือก) · Dashboard ต่อฝ่าย
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ผู้บริหารเปิดสิทธิ์ "สลับมุมมองตำแหน่ง" ให้บัญชีที่ต้องการในหน้า ตั้งค่า → ผู้ใช้และตำแหน่ง
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612141000_role_switch_dashboards.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000')) <> 32 then
    raise exception 'ต้องรัน MIGRATIONS-19-report-audit-drive-answers.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612141000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612141000_role_switch_dashboards.sql
-- #####################################################################

-- =====================================================================
-- Migration 33 (ชุด 20): บัญชีสลับมุมมองตำแหน่ง + Dashboard ต่อฝ่าย
--   1) สลับมุมมองตำแหน่ง ("ดูในฐานะ…"):
--      - ผู้บริหารเปิดสิทธิ์ profiles.can_switch_role ให้บัญชีที่กำหนด (หน้าผู้ใช้)
--      - บัญชีนั้นเลือกตำแหน่งที่จะดูผ่าน set_view_as_position() เท่านั้น → เก็บใน profiles.view_as_position
--      - current_position_code() คืน "ตำแหน่งที่กำลังดู" → RLS/view ทุกตัว (ความลับสูตร ต้นทุน การเงิน)
--        บังคับตามตำแหน่งนั้นจริงที่ฐานข้อมูล ไม่ใช่แค่ซ่อนในหน้าจอ
--      - audit_log.acting_as_position = ตำแหน่งที่สวมอยู่ตอนทำ (ผู้ทำ = changed_by = คนจริงเสมอ)
--      - ผู้อนุมัติทุกเอกสารบันทึก auth.uid() = ชื่อจริงเหมือนเดิม · LINE ไม่เปลี่ยน
--      - ค่าเริ่มต้นที่ปลอดภัย: บัญชีที่ไม่ใช่ผู้บริหารจริง สลับเป็น "ผู้บริหาร" ไม่ได้ (กันยกระดับสิทธิ์สูงสุด)
--   2) Dashboard ต่อฝ่าย: department_dashboard(ฝ่าย, วันเริ่ม, วันจบ) คืน jsonb {kpis, charts}
--      security invoker = ตัวเลขทุกตัวผ่าน RLS ของผู้ดู (ตำแหน่งที่ไม่มีสิทธิ์อ่าน = 0 / null)
--      ไม่มีค่าที่กรอกมือ ทุกตัวคำนวณจากตารางจริง
-- ถอยกลับ: supabase/rollbacks/202612141000_role_switch_dashboards.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) สลับมุมมองตำแหน่ง
-- ---------------------------------------------------------------------
alter table public.profiles add column can_switch_role boolean not null default false;
-- ไม่ผูก foreign key กับ positions (กันความกำกวมของ embed positions(...) ในหน้าเว็บ) → ตรวจใน set_view_as_position()
alter table public.profiles add column view_as_position text;
comment on column public.profiles.can_switch_role is 'บัญชีพิเศษ: สลับมุมมองเป็นตำแหน่งอื่นได้ (ผู้บริหารเปิดให้)';
comment on column public.profiles.view_as_position is 'ตำแหน่งที่กำลังดูในฐานะ (null = ตัวเอง) — เปลี่ยนผ่าน set_view_as_position() เท่านั้น';

-- ตำแหน่งจริงตามที่ผู้บริหารกำหนด (ไม่สนการสลับ) — ใช้ตัดสินสิทธิ์สลับ/แสดงผล
create function public.real_position_code()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select profile.position_code
  from public.profiles as profile
  where profile.id = auth.uid()
    and profile.is_active
$$;
comment on function public.real_position_code() is 'ตำแหน่งจริงของผู้ใช้ (ไม่สนการสลับมุมมอง)';

-- ตำแหน่งที่มีผล = ตำแหน่งที่กำลังดู (ถ้ามีสิทธิ์สลับและเลือกไว้) ไม่งั้นตำแหน่งจริง
--   ตัวอย่าง: คุณเอ (ผู้จัดการโรงงาน, can_switch_role) เลือก "คลัง" → ทุก RLS เห็นเป็น 'warehouse'
--   ตัวอย่าง: ถูกปิดสิทธิ์สลับ → กลับเป็นตำแหน่งจริงทันที แม้ view_as_position ยังค้าง
create or replace function public.current_position_code()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
           when profile.position_code is null then null
           when profile.can_switch_role and profile.view_as_position is not null then profile.view_as_position
           else profile.position_code
         end
  from public.profiles as profile
  where profile.id = auth.uid()
    and profile.is_active
$$;
comment on function public.current_position_code() is 'ตำแหน่งที่มีผลกับสิทธิ์ (รวมการสลับมุมมอง) · null ถ้าไม่มีสิทธิ์';

-- view_as_position เปลี่ยนได้ทางเดียวคือ set_view_as_position() · ปิดสิทธิ์สลับ → ล้างค่าที่ค้าง
create function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not new.can_switch_role then
    new.view_as_position := null;
  elsif new.view_as_position is distinct from old.view_as_position
        and coalesce(current_setting('erp.view_as_change', true), '') <> 'on' then
    raise exception 'เปลี่ยนมุมมองตำแหน่งผ่านเมนู "ดูในฐานะ…" เท่านั้น' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;
create trigger profiles_guard_view_as_position
  before update on public.profiles
  for each row execute function public.guard_view_as_position();

-- สลับมุมมอง: null/ตำแหน่งจริง = กลับเป็นตัวเอง
--   กติกา: ต้องมี can_switch_role · ตำแหน่งต้องมีจริง · ไม่ใช่ผู้บริหารจริง → เลือก 'executive' ไม่ได้
--   ตัวอย่าง: select set_view_as_position('warehouse') → 'warehouse' · set_view_as_position(null) → ตำแหน่งจริง
create function public.set_view_as_position(target_position text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_row public.profiles%rowtype;
  wanted text := nullif(btrim(coalesce(target_position, '')), '');
begin
  select * into profile_row from public.profiles where id = auth.uid() and is_active;
  if profile_row.id is null or profile_row.position_code is null then
    raise exception 'บัญชีนี้ยังไม่มีตำแหน่ง' using errcode = 'insufficient_privilege';
  end if;
  if not profile_row.can_switch_role then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์สลับมุมมองตำแหน่ง (ให้ผู้บริหารเปิดในหน้าผู้ใช้)' using errcode = 'insufficient_privilege';
  end if;
  if wanted = profile_row.position_code then
    wanted := null;
  end if;
  if wanted is not null then
    if not exists (select 1 from public.positions where code = wanted) then
      raise exception 'ไม่พบตำแหน่ง %', wanted using errcode = 'invalid_parameter_value';
    end if;
    if wanted = 'executive' and profile_row.position_code <> 'executive' then
      raise exception 'สลับเป็นผู้บริหารได้เฉพาะบัญชีผู้บริหาร' using errcode = 'insufficient_privilege';
    end if;
  end if;
  perform set_config('erp.view_as_change', 'on', true);
  update public.profiles set view_as_position = wanted where id = profile_row.id;
  perform set_config('erp.view_as_change', 'off', true);
  return coalesce(wanted, profile_row.position_code);
end;
$$;
revoke all on function public.set_view_as_position(text) from public, anon;
grant execute on function public.set_view_as_position(text) to authenticated;

-- audit: ตำแหน่งที่สวมอยู่ตอนทำ (null = ทำในฐานะตัวเอง) → แสดง "ชื่อจริง (ในฐานะ คลัง)"
alter table public.audit_log add column acting_as_position text;
comment on column public.audit_log.acting_as_position is 'ตำแหน่งที่สลับมุมมองอยู่ตอนทำ (null = ตัวเอง) · ผู้ทำจริง = changed_by';

create or replace function public.write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  record_row jsonb := to_jsonb(coalesce(new, old));
  raw_id text := record_row ->> 'id';
  effective_position text := public.current_position_code();
begin
  insert into public.audit_log (
    table_name, record_id, record_key, action, old_data, new_data, changed_by, device, ip_address, acting_as_position
  )
  values (
    tg_table_name,
    case when raw_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raw_id::uuid end,
    case when raw_id is null or raw_id !~* '^[0-9a-f]{8}-' then
      coalesce(raw_id, record_row ->> 'event_type', record_row ->> 'line_group_ref', record_row ->> 'code') end,
    lower(tg_op),
    case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
    case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end,
    auth.uid(),
    public.request_header('user-agent'),
    split_part(coalesce(public.request_header('x-forwarded-for'), public.request_header('x-real-ip'), ''), ',', 1),
    case when effective_position is distinct from public.real_position_code() then effective_position end
  );
  return coalesce(new, old);
end;
$$;

-- หน้า audit: เพิ่ม "ในฐานะ" (ต่อท้ายคอลัมน์เดิม)
create or replace view public.v_audit_log
with (security_invoker = true)
as
select
  log.id, log.table_name, log.record_id, log.record_key, log.action, log.old_data, log.new_data,
  log.changed_by, log.changed_at, log.device, log.ip_address,
  coalesce(nullif(actor.nickname, ''), actor.full_name) as changed_by_name,
  actor.position_code as changed_by_position,
  coalesce(log.new_data, log.old_data) ->> 'document_number' as document_number,
  concat_ws(' ', log.record_id::text, log.record_key, coalesce(log.new_data, log.old_data)::text) as search_text,
  log.acting_as_position
from public.audit_log as log
left join public.profiles as actor on actor.id = log.changed_by;

-- ---------------------------------------------------------------------
-- 2) Dashboard ต่อฝ่าย
--    รูปแบบผลลัพธ์: {"kpis": {"key": ตัวเลข|null}, "charts": {"key": [{"key": ป้าย, "value": ตัวเลข}]}}
--    ป้าย/ชื่อภาษาไทยอยู่ที่หน้าเว็บ (src/modules/dashboard/dashboard-definitions.js)
--    วันที่ทั้งหมดเป็นเวลาไทย · ช่วงวันที่รวมวันเริ่มและวันจบ
-- ---------------------------------------------------------------------
create function public.thai_today()
returns date
language sql
stable
set search_path = ''
as $$
  select (now() at time zone 'Asia/Bangkok')::date
$$;

-- แปลงผล query (key, value) เป็น json array เรียงตามลำดับที่ได้
--   ตัวอย่าง: [{"key": "draft", "value": 2}, {"key": "in_production", "value": 5}]
create function public.dashboard_rows(rows_json jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(rows_json, '[]'::jsonb)
$$;

-- ---- วางแผน ----
create function public.dashboard_planning(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'open_customer_pos', (select count(*) from public.customer_purchase_orders where status = 'open'),
      'active_orders', (select count(*) from public.production_orders
                        where status not in ('shipped_closed', 'cancelled')),
      'overdue_orders', (select count(*) from public.production_orders
                         where status in ('draft', 'waiting_materials', 'ready_to_produce', 'in_production')
                           and due_date < public.thai_today()),
      'missing_materials', (select count(*) from public.v_material_shortages where shortage_quantity > 0),
      'pending_reschedules', (select count(*) from public.plan_reschedule_requests where status = 'pending'),
      'orders_created', (select count(*) from public.production_orders
                         where (created_at at time zone 'Asia/Bangkok')::date between period_start and period_end)
    ),
    'charts', jsonb_build_object(
      'orders_by_status', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', status, 'value', total) order by sort_order)
        from (
          select status, count(*) as total,
                 array_position(array['draft', 'waiting_materials', 'ready_to_produce', 'in_production',
                                      'awaiting_packing', 'packed'], status) as sort_order
          from public.production_orders
          where status not in ('shipped_closed', 'cancelled')
          group by status
        ) as grouped)),
      -- ตารางงาน 7 วันข้างหน้า (นับการ์ดงานต่อวัน ตามวันเริ่ม)
      'schedule_next_7_days', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select count(*) from public.plan_activities as activity
          where activity.status <> 'cancelled'
            and (activity.planned_start at time zone 'Asia/Bangkok')::date = day::date)) order by day)
        from generate_series(public.thai_today(), public.thai_today() + 6, interval '1 day') as day)),
      'activities_by_type', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', activity_type, 'value', total) order by total desc)
        from (
          select activity_type, count(*) as total from public.plan_activities
          where status <> 'cancelled'
            and (planned_start at time zone 'Asia/Bangkok')::date between public.thai_today() and public.thai_today() + 6
          group by activity_type
        ) as grouped))
    )
  )
$$;

-- ---- จัดซื้อ ----
-- Supplier ส่งช้า: รอบส่งที่เลยวันนัดแล้วยังไม่รับ หรือรับของหลังวันนัด (นับในช่วงวันนัด)
--   ตัวอย่าง: นัด 3 ธ.ค. เปิดใบรับ 5 ธ.ค. → ช้า 1 ครั้ง
create function public.dashboard_purchasing(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with delivery_status as (
    select delivery.id, delivery.expected_date, delivery.status, purchase_order.supplier_id,
           (select min((receipt.created_at at time zone 'Asia/Bangkok')::date)
            from public.goods_receipts as receipt
            where receipt.purchase_order_delivery_id = delivery.id) as received_on
    from public.purchase_order_deliveries as delivery
    join public.purchase_orders as purchase_order on purchase_order.id = delivery.purchase_order_id
    where delivery.status <> 'cancelled'
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'po_pending_approval', (select count(*) from public.purchase_orders where status = 'pending_approval'),
      'po_awaiting_delivery', (select count(distinct purchase_order_id) from public.purchase_order_deliveries
                               where status = 'scheduled'),
      'deliveries_due_today', (select count(*) from delivery_status
                               where status = 'scheduled' and expected_date = public.thai_today()),
      'deliveries_overdue', (select count(*) from delivery_status
                             where status = 'scheduled' and expected_date < public.thai_today()),
      'below_reorder', (select count(*) from public.v_material_stock where is_below_reorder),
      'po_approved_in_period', (select count(*) from public.purchase_orders
                                where status = 'approved'
                                  and (approved_at at time zone 'Asia/Bangkok')::date between period_start and period_end)
    ),
    'charts', jsonb_build_object(
      'late_suppliers', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', supplier_name, 'value', late_count) order by late_count desc, supplier_name)
        from (
          select supplier.name as supplier_name, count(*) as late_count
          from delivery_status
          join public.suppliers as supplier on supplier.id = delivery_status.supplier_id
          where delivery_status.expected_date between period_start and period_end
            and ((delivery_status.status = 'scheduled' and delivery_status.expected_date < public.thai_today())
                 or delivery_status.received_on > delivery_status.expected_date)
          group by supplier.name
          order by late_count desc
          limit 8
        ) as grouped)),
      'deliveries_next_7_days', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select count(*) from delivery_status
          where delivery_status.status = 'scheduled' and delivery_status.expected_date = day::date)) order by day)
        from generate_series(public.thai_today(), public.thai_today() + 6, interval '1 day') as day)),
      'po_by_status', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', status, 'value', total) order by sort_order)
        from (
          select status, count(*) as total,
                 array_position(array['draft', 'pending_approval', 'approved', 'cancelled'], status) as sort_order
          from public.purchase_orders
          where (created_at at time zone 'Asia/Bangkok')::date between period_start and period_end
          group by status
        ) as grouped))
    )
  )
$$;

-- ---- คลัง ----
create function public.dashboard_warehouse(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'receipts_today', (select count(*) from public.goods_receipts
                         where (created_at at time zone 'Asia/Bangkok')::date = public.thai_today())
                        + (select count(*) from public.non_po_receipts
                           where (created_at at time zone 'Asia/Bangkok')::date = public.thai_today()),
      'awaiting_qc', (select count(*) from public.v_qc_queue),
      'requisitions_to_issue', (select count(*) from public.material_requisitions where status = 'requested'),
      'below_reorder', (select count(*) from public.v_material_stock where is_below_reorder),
      'near_expiry', (select count(*) from public.v_material_stock where is_near_expiry),
      'adjustments_pending', (select count(*) from public.stock_adjustments where status = 'pending_approval'),
      'fg_on_hand', (select coalesce(sum(current_quantity), 0) from public.v_fg_stock_summary),
      'fg_in_today', (select coalesce(sum(in_today), 0) from public.v_fg_stock_summary),
      'fg_out_today', (select coalesce(sum(out_today), 0) from public.v_fg_stock_summary)
    ),
    'charts', jsonb_build_object(
      'receipts_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select count(*) from public.goods_receipts as receipt
          where (receipt.created_at at time zone 'Asia/Bangkok')::date = day::date)) order by day)
        from generate_series(period_start, least(period_end, period_start + 30), interval '1 day') as day)),
      'requisitions_issued_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select count(*) from public.material_requisition_deliveries as delivery
          where (delivery.delivered_at at time zone 'Asia/Bangkok')::date = day::date)) order by day)
        from generate_series(period_start, least(period_end, period_start + 30), interval '1 day') as day)),
      'fg_by_sku', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', sku_code, 'value', current_quantity) order by current_quantity desc)
        from (
          select sku_code, current_quantity from public.v_fg_stock_summary
          where current_quantity > 0
          order by current_quantity desc
          limit 8
        ) as top_skus))
    )
  )
$$;

-- ---- QC ----
create function public.dashboard_qc(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with inspections as (
    select inspection.result, (inspection.created_at at time zone 'Asia/Bangkok')::date as inspected_on,
           case when inspection.batch_step_id is not null then 'in_process'
                else coalesce(template.checkpoint, 'receiving') end as checkpoint
    from public.qc_inspections as inspection
    left join public.qc_form_templates as template on template.id = inspection.template_id
    where (inspection.created_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'awaiting_receiving', (select count(*) from public.v_qc_queue where lot_kind = 'material'),
      'awaiting_in_process', (select count(*) from public.batch_steps where status = 'qc_pending'),
      'awaiting_fg', (select count(*) from public.v_qc_queue where lot_kind = 'fg'),
      'passed', (select count(*) from inspections where result = 'passed'),
      'failed', (select count(*) from inspections where result = 'failed'),
      'pass_rate', (select round(100.0 * count(*) filter (where result = 'passed') / nullif(count(*), 0), 1)
                    from inspections)
    ),
    'charts', jsonb_build_object(
      -- % ผ่านต่อวัน (วันที่ไม่มีการตรวจ = ไม่แสดง)
      'pass_rate_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', inspected_on, 'value', rate) order by inspected_on)
        from (
          select inspected_on, round(100.0 * count(*) filter (where result = 'passed') / count(*), 1) as rate
          from inspections group by inspected_on
        ) as grouped)),
      'failed_by_checkpoint', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', checkpoint, 'value', total) order by total desc)
        from (
          select checkpoint, count(*) as total from inspections where result = 'failed' group by checkpoint
        ) as grouped)),
      -- สาเหตุไม่ผ่าน = หัวข้อในฟอร์มที่ไม่ผ่าน (ไม่มีหัวข้อ = "ไม่ระบุหัวข้อ")
      'failure_causes', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', cause, 'value', total) order by total desc)
        from (
          select cause, count(*) as total
          from public.report_qc_failures(period_start, period_end) as failure
          cross join lateral unnest(
            case when cardinality(failure.failed_items) = 0 then array['ไม่ระบุหัวข้อ'] else failure.failed_items end
          ) as cause
          group by cause
          order by total desc
          limit 8
        ) as grouped))
    )
  )
$$;

-- ---- ผลิต ----
create function public.dashboard_production(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with closed as (
    select closure.*, batch.batch_number
    from public.batch_closures as closure
    join public.production_batches as batch on batch.id = closure.batch_id
    where (closure.closed_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'batches_in_progress', (select count(*) from public.production_batches
                              where status in ('weighing', 'mixing', 'filling', 'awaiting_close')),
      'batches_closed', (select count(*) from closed),
      'produced_units', (select coalesce(sum(produced_units), 0) from closed),
      'average_yield', (select round(100.0 * sum(produced_units) / nullif(sum(target_units), 0), 2) from closed),
      'open_issues', (select count(*) from public.production_issues where status = 'open'),
      'awaiting_receipt', (select count(*) from public.material_requisition_deliveries where status = 'delivered')
    ),
    'charts', jsonb_build_object(
      'batches_by_step', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', status, 'value', total) order by sort_order)
        from (
          select status, count(*) as total,
                 array_position(array['waiting', 'weighing', 'mixing', 'filling', 'awaiting_close'], status) as sort_order
          from public.production_batches
          where status in ('waiting', 'weighing', 'mixing', 'filling', 'awaiting_close')
          group by status
        ) as grouped)),
      -- Yield ต่อ Batch (12 Batch ล่าสุดในช่วง) · ตัวอย่าง: เป้า 15,000 ได้ 14,775 → 98.5
      'yield_per_batch', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', batch_number, 'value', yield_percent) order by closed_at)
        from (select batch_number, yield_percent, closed_at from closed order by closed_at desc limit 12) as latest)),
      -- ของเสีย: นับรายการตามสาเหตุ (หน่วยต่างกัน จึงนับจำนวนครั้ง ไม่รวมปริมาณ)
      'waste_by_cause', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', cause, 'value', total) order by total desc)
        from (
          select coalesce(nullif(btrim(waste.cause), ''), 'ไม่ระบุ') as cause, count(*) as total
          from public.batch_waste_items as waste
          join closed on closed.id = waste.batch_closure_id
          group by 1
          order by total desc
          limit 8
        ) as grouped)),
      'issues_by_type', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', issue_type, 'value', total) order by total desc)
        from (
          select issue_type, count(*) as total from public.production_issues
          where (created_at at time zone 'Asia/Bangkok')::date between period_start and period_end
          group by issue_type
        ) as grouped))
    )
  )
$$;

-- ---- แพ็ค/ส่งของ ----
-- ส่งตรงเวลา = ออกรถไม่เกินวันนัดส่ง (DECISIONS 106 · เหมือนรายงานส่งตรงเวลา)
create function public.dashboard_packing(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with dispatched as (
    select * from public.report_deliveries(period_start, period_end)
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'awaiting_packing', (select count(*) from public.v_packing_queue),
      'fg_ready_lots', (select count(*) from public.v_fg_available_lots where available_quantity > 0),
      'dn_pending_release', (select count(*) from public.delivery_notes where status = 'pending_release'),
      'dn_released', (select count(*) from public.delivery_notes where status = 'released'),
      'dn_in_transit', (select count(*) from public.delivery_notes where status = 'in_transit'),
      'dn_dispatched', (select count(*) from dispatched),
      'on_time_percent', (select round(100.0 * count(*) filter (where late_days = 0) / nullif(count(*), 0), 1)
                          from dispatched where promised_date is not null)
    ),
    'charts', jsonb_build_object(
      'delivery_notes_by_status', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', status, 'value', total) order by sort_order)
        from (
          select status, count(*) as total,
                 array_position(array['pending_release', 'released', 'in_transit', 'delivered'], status) as sort_order
          from public.delivery_notes
          where status in ('pending_release', 'released', 'in_transit')
             or (status = 'delivered' and (delivered_at at time zone 'Asia/Bangkok')::date between period_start and period_end)
          group by status
        ) as grouped)),
      'dispatches_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select count(*) from dispatched where dispatched.dispatched_date = day::date)) order by day)
        from generate_series(period_start, least(period_end, period_start + 30), interval '1 day') as day)),
      'late_by_customer', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', customer_name, 'value', total) order by total desc)
        from (
          select customer_name, count(*) as total from dispatched where late_days > 0
          group by customer_name order by total desc limit 8
        ) as grouped))
    )
  )
$$;

-- ---- การเงิน (ผู้บริหาร/การเงิน — ตำแหน่งอื่น RLS ให้ 0) ----
create function public.dashboard_finance(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with bills as (
    select * from public.v_billing_notes where status <> 'cancelled'
  ),
  open_expenses as (
    select * from public.v_expenses where status in ('approved', 'partially_paid')
  ),
  previous_month as (
    select (date_trunc('month', public.thai_today()) - interval '1 month')::date as month_start
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'sales', (select coalesce(sum(subtotal), 0) from bills where billed_on between period_start and period_end),
      'receivables', (select coalesce(sum(outstanding_amount), 0) from bills),
      'receivables_overdue', (select coalesce(sum(outstanding_amount), 0) from bills where days_until_due < 0),
      'payables_due_7_days', (select coalesce(sum(outstanding_amount), 0) from open_expenses
                              where due_date <= public.thai_today() + 7),
      'expenses', (select coalesce(sum(total_amount), 0) from public.v_expenses
                   where status not in ('rejected', 'cancelled')
                     and expense_date between period_start and period_end),
      -- ปิดเดือนก่อนแล้วหรือยัง: 1 = ปิดแล้ว · 0 = ยัง (ตัวอย่าง: วันนี้ 2 ธ.ค. → ดูเดือน พ.ย.)
      'previous_month_closed', (select case when exists (
                                  select 1 from public.accounting_periods as period, previous_month
                                  where period.period_month = previous_month.month_start and period.status = 'closed')
                                then 1 else 0 end)
    ),
    'charts', jsonb_build_object(
      -- ยอดขาย 6 เดือนล่าสุดถึงเดือนของวันจบ (ก่อน VAT)
      'sales_by_month', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', to_char(month_start, 'YYYY-MM'), 'value', (
          select coalesce(sum(subtotal), 0) from bills
          where billed_on >= month_start and billed_on < month_start + interval '1 month')) order by month_start)
        from generate_series(date_trunc('month', period_end) - interval '5 months', date_trunc('month', period_end),
                             interval '1 month') as month_start)),
      'receivable_aging', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', bucket, 'value', amount) order by sort_order)
        from (
          select bucket, sort_order, coalesce(sum(outstanding_amount), 0) as amount
          from (values ('not_due', 1), ('1_30', 2), ('31_60', 3), ('61_90', 4), ('over_90', 5)) as buckets(bucket, sort_order)
          left join bills on bills.outstanding_amount > 0 and buckets.bucket = case
              when bills.days_until_due >= 0 then 'not_due'
              when bills.days_until_due >= -30 then '1_30'
              when bills.days_until_due >= -60 then '31_60'
              when bills.days_until_due >= -90 then '61_90'
              else 'over_90' end
          group by bucket, sort_order
        ) as grouped)),
      'expenses_by_category', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', category_name, 'value', amount) order by amount desc)
        from (
          select category_name, sum(amount) as amount from public.v_expense_category_totals
          where month between date_trunc('month', period_start)::date and period_end
          group by category_name
          order by amount desc
          limit 8
        ) as grouped))
    )
  )
$$;

-- ---- R&D ----
-- ใช้สารจริงต่างจากสูตรเกินเกณฑ์ (ตั้งค่าคลัง usage_variance_alert_percent)
create function public.dashboard_rd(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with usage as (
    select * from public.report_material_usage(period_start, period_end)
  ),
  threshold as (
    select coalesce((select usage_variance_alert_percent from public.inventory_settings limit 1), 2) as percent
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'draft_boms', (select count(*) from public.boms where status = 'draft'),
      'active_boms', (select count(*) from public.boms where status = 'active'),
      'skus_without_bom', (select count(*) from public.skus as sku
                           where sku.is_active
                             and not exists (select 1 from public.boms as bom
                                             where bom.sku_id = sku.id and bom.status = 'active')),
      'usage_alerts', (select count(*) from usage, threshold where abs(usage.difference_percent) > threshold.percent)
    ),
    'charts', jsonb_build_object(
      'boms_by_status', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', status, 'value', total) order by sort_order)
        from (
          select status, count(*) as total,
                 array_position(array['draft', 'active', 'archived'], status) as sort_order
          from public.boms group by status
        ) as grouped)),
      -- ต่างจากสูตรเฉลี่ย (%) ต่อสาร · ตัวอย่าง: เป้า 122.4 ใช้ 126 → +2.94
      'usage_variance_by_material', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', material_code, 'value', average_percent)
                         order by abs(average_percent) desc)
        from (
          select material_code, round(avg(difference_percent), 2) as average_percent
          from usage
          where difference_percent is not null
          group by material_code
          order by abs(avg(difference_percent)) desc
          limit 8
        ) as grouped))
    )
  )
$$;

-- ---- ภาพรวมโรงงาน (ผู้บริหาร/ผู้จัดการโรงงาน) ----
--   ยอดขาย = ผู้บริหาร/การเงินเท่านั้น (RLS) · กำไรขั้นต้น = ผู้บริหารเท่านั้น (ตำแหน่งอื่นได้ null)
create function public.dashboard_overview(period_start date, period_end date)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with closed as (
    select * from public.batch_closures
    where (closed_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  ),
  shipped as (
    select item.base_units, (note.dispatched_at at time zone 'Asia/Bangkok')::date as dispatched_on
    from public.delivery_note_items as item
    join public.delivery_notes as note on note.id = item.delivery_note_id
    where note.dispatched_at is not null and note.status in ('in_transit', 'delivered')
      and (note.dispatched_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'produced_units', (select coalesce(sum(produced_units), 0) from closed),
      'shipped_units', (select coalesce(sum(base_units), 0) from shipped),
      'average_yield', (select round(100.0 * sum(produced_units) / nullif(sum(target_units), 0), 2) from closed),
      'sales', case when public.can_see_billing() then
                 (select coalesce(sum(subtotal), 0) from public.billing_notes
                  where status <> 'cancelled' and billed_on between period_start and period_end) end,
      'gross_profit', case when public.can_see_sales_and_finance() then
                        (select coalesce(sum(gross_profit), 0) from public.finance_sku_margins(period_start, period_end)) end,
      'total_pending',
        (select count(*) from public.purchase_orders where status = 'pending_approval')
        + (select count(*) from public.plan_reschedule_requests where status = 'pending')
        + (select count(*) from public.stock_adjustments where status = 'pending_approval')
        + (select count(*) from public.v_qc_queue)
        + (select count(*) from public.material_requisitions where status = 'requested')
        + (select count(*) from public.delivery_notes where status = 'pending_release')
        + (select count(*) from public.production_issues where status = 'open')
    ),
    'charts', jsonb_build_object(
      'produced_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select coalesce(sum(produced_units), 0) from closed
          where (closed.closed_at at time zone 'Asia/Bangkok')::date = day::date)) order by day)
        from generate_series(period_start, least(period_end, period_start + 30), interval '1 day') as day)),
      'shipped_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select coalesce(sum(base_units), 0) from shipped where shipped.dispatched_on = day::date)) order by day)
        from generate_series(period_start, least(period_end, period_start + 30), interval '1 day') as day)),
      'pending_by_department', jsonb_build_array(
        jsonb_build_object('key', 'purchasing', 'value',
          (select count(*) from public.purchase_orders where status = 'pending_approval')),
        jsonb_build_object('key', 'planner', 'value',
          (select count(*) from public.plan_reschedule_requests where status = 'pending')),
        jsonb_build_object('key', 'warehouse', 'value',
          (select count(*) from public.stock_adjustments where status = 'pending_approval')
          + (select count(*) from public.material_requisitions where status = 'requested')),
        jsonb_build_object('key', 'qc', 'value', (select count(*) from public.v_qc_queue)),
        jsonb_build_object('key', 'production', 'value',
          (select count(*) from public.production_issues where status = 'open')),
        jsonb_build_object('key', 'packing', 'value',
          (select count(*) from public.delivery_notes where status = 'pending_release'))
      ),
      'profit_by_sku', case when public.can_see_sales_and_finance() then public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', sku_code, 'value', gross_profit) order by gross_profit desc)
        from (
          select sku_code, gross_profit from public.finance_sku_margins(period_start, period_end)
          where gross_profit is not null
          order by gross_profit desc
          limit 8
        ) as grouped)) else '[]'::jsonb end
    )
  )
$$;

-- ตัวกลาง: เลือก Dashboard ตามฝ่าย · ช่วงวันที่ต้องถูกต้องและไม่เกิน 366 วัน
--   ตัวอย่าง: select department_dashboard('warehouse', '2026-12-01', '2026-12-31')
create function public.department_dashboard(department text, period_start date, period_end date)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
begin
  if not public.is_active_staff() then
    raise exception 'ไม่มีสิทธิ์ดู Dashboard' using errcode = 'insufficient_privilege';
  end if;
  if period_start is null or period_end is null or period_end < period_start or period_end - period_start > 366 then
    raise exception 'ช่วงวันที่ไม่ถูกต้อง (ไม่เกิน 1 ปี)' using errcode = 'invalid_parameter_value';
  end if;
  return case department
    when 'planner' then public.dashboard_planning(period_start, period_end)
    when 'purchasing' then public.dashboard_purchasing(period_start, period_end)
    when 'warehouse' then public.dashboard_warehouse(period_start, period_end)
    when 'qc' then public.dashboard_qc(period_start, period_end)
    when 'production' then public.dashboard_production(period_start, period_end)
    when 'packing' then public.dashboard_packing(period_start, period_end)
    when 'finance' then public.dashboard_finance(period_start, period_end)
    when 'rd' then public.dashboard_rd(period_start, period_end)
    when 'overview' then public.dashboard_overview(period_start, period_end)
    else null
  end;
end;
$$;

-- ฟังก์ชันย่อยเรียกผ่าน department_dashboard (เรียกตรงก็ได้ผลเท่ากัน เพราะ RLS ของผู้ดูบังคับเหมือนกัน)
revoke all on function public.thai_today() from public, anon;
revoke all on function public.dashboard_rows(jsonb) from public, anon;
revoke all on function public.dashboard_planning(date, date) from public, anon;
revoke all on function public.dashboard_purchasing(date, date) from public, anon;
revoke all on function public.dashboard_warehouse(date, date) from public, anon;
revoke all on function public.dashboard_qc(date, date) from public, anon;
revoke all on function public.dashboard_production(date, date) from public, anon;
revoke all on function public.dashboard_packing(date, date) from public, anon;
revoke all on function public.dashboard_finance(date, date) from public, anon;
revoke all on function public.dashboard_rd(date, date) from public, anon;
revoke all on function public.dashboard_overview(date, date) from public, anon;
revoke all on function public.department_dashboard(text, date, date) from public, anon;
revoke all on function public.real_position_code() from public, anon;
grant execute on function public.thai_today(), public.dashboard_rows(jsonb),
  public.dashboard_planning(date, date), public.dashboard_purchasing(date, date),
  public.dashboard_warehouse(date, date), public.dashboard_qc(date, date),
  public.dashboard_production(date, date), public.dashboard_packing(date, date),
  public.dashboard_finance(date, date), public.dashboard_rd(date, date),
  public.dashboard_overview(date, date), public.department_dashboard(text, date, date),
  public.real_position_code()
  to authenticated;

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
  ('202612141000', 'role_switch_dashboards')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612141000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
