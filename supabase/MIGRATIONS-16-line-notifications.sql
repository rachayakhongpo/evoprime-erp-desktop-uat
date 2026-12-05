-- =====================================================================
-- MIGRATIONS-16 — ชุดที่ 16: เฟส 4 · LINE แจ้งเตือนจริง · กลุ่ม 5 กลุ่ม · เหตุการณ์→กลุ่ม เปิด/ปิด · คิว+ประวัติการส่ง · สรุปรายวัน 08:00
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ติดตั้ง Edge Function line-notify ตาม docs/DEPLOY-LINE-NOTIFY.md แล้วตั้ง Group ID ที่ ตั้งค่า → การแจ้งเตือน
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612101000_line_notifications.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000')) <> 28 then
    raise exception 'ต้องรัน MIGRATIONS-15-finance-reports-month-close.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612101000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612101000_line_notifications.sql
-- #####################################################################

-- =====================================================================
-- Migration 29 (ชุด 16): LINE แจ้งเตือนจริง — เฟส 4 PR #22 (Blueprint 5)
--   1) line_groups               กลุ่ม LINE 5 กลุ่ม (Group ID ผู้บริหารกรอก/เลือกจากกลุ่มที่บอทเข้าร่วม)
--   2) line_group_candidates     กลุ่มที่บอทถูกเชิญเข้า (Edge Function รับจาก LINE webhook) → เลือกเป็น Group ID ได้
--   3) notification_rules        เหตุการณ์ → เปิด/ปิด · notification_rule_groups เหตุการณ์ → กลุ่ม
--   4) notifications             คิวข้อความ (outbox) + กันส่งซ้ำ · notification_deliveries ผลส่งต่อกลุ่ม
--   5) enqueue_notification()    หน้าเว็บเรียก → ปิดชื่อสารจริงในข้อความ (11.2) → Edge Function line-notify ส่ง
--   6) สรุปรายวัน 08:00          enqueue_daily_summary() — งานค้างต่อกลุ่ม (cron เรียก Edge Function)
-- กติกาสำคัญ:
--   - Channel access token / channel secret อยู่ใน Supabase secrets ของ Edge Function เท่านั้น (ไม่อยู่ในฐานข้อมูล/หน้าเว็บ)
--   - ข้อความ LINE: เลขเอกสาร + ข้อความสั้น + ลิงก์ในระบบ · ห้ามชื่อสารจริง/ราคา/ต้นทุน
--   - ตั้งค่า/ประวัติ/กลุ่ม: ผู้บริหารเท่านั้น
-- ถอยกลับ: supabase/rollbacks/202612101000_line_notifications.rollback.sql
-- =====================================================================

create table public.line_groups (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z_]+$'),
  name text not null check (btrim(name) <> ''),
  -- Group ID จาก LINE (ขึ้นต้น C + 32 ตัวอักษร) · ว่าง = ยังไม่ตั้ง (ข้ามกลุ่มนี้)
  line_group_ref text check (line_group_ref is null or line_group_ref ~ '^C[0-9a-f]{32}$'),
  is_active boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.line_groups is 'กลุ่ม LINE ปลายทาง (Blueprint 5) — Group ID ผู้บริหารตั้งที่ ตั้งค่า → การแจ้งเตือน';

create table public.line_group_candidates (
  line_group_ref text primary key check (line_group_ref ~ '^C[0-9a-f]{32}$'),
  group_name text,
  last_event text,
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
comment on table public.line_group_candidates is 'กลุ่มที่บอท ERP ถูกเชิญเข้า (จาก LINE webhook) — ให้ผู้บริหารเลือกเป็น Group ID ไม่ต้องพิมพ์เอง';

create table public.notification_rules (
  event_type text primary key check (event_type ~ '^[a-z_]+$'),
  description text not null,
  -- instant ส่งทันที · daily อยู่ในสรุปรายวันเท่านั้น · system สวิตช์ของระบบ (daily_summary)
  kind text not null default 'instant' check (kind in ('instant', 'daily', 'system')),
  is_enabled boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.notification_rules is 'เหตุการณ์แจ้งเตือน LINE เปิด/ปิดได้ทีละเหตุการณ์ (ค่าเริ่มต้นเปิดทุกจุด — Blueprint 5 "ส่งทุกเหตุการณ์ก่อน ปรับทีหลัง")';

create table public.notification_rule_groups (
  event_type text not null references public.notification_rules (event_type) on delete cascade,
  line_group_id uuid not null references public.line_groups (id) on delete cascade,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  primary key (event_type, line_group_id)
);
comment on table public.notification_rule_groups is 'เหตุการณ์ → กลุ่ม LINE ปลายทาง';

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  event_type text not null references public.notification_rules (event_type),
  document_number text,
  link text check (link is null or link ~ '^#/'),           -- ลิงก์ในระบบ (Edge Function ต่อหน้า URL เว็บให้)
  message text,
  -- กันส่งซ้ำ: เหตุการณ์ + เลขเอกสาร + ข้อความ + วัน (เวลาไทย) เดียวกัน = ข้อความเดียว
  dedupe_key text not null unique,
  target_group_id uuid references public.line_groups (id),  -- สรุปรายวัน: ส่งเฉพาะกลุ่มนี้ (ว่าง = ตามเหตุการณ์)
  status text not null default 'pending' check (status in ('pending', 'sent', 'failed', 'skipped')),
  attempts integer not null default 0,
  last_error text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.notifications is 'คิวข้อความ LINE + ประวัติการส่ง (ไม่ลบ) — Edge Function line-notify ส่งและอัปเดตสถานะ';
create index notifications_status_idx on public.notifications (status, created_at);

create table public.notification_deliveries (
  id uuid primary key default gen_random_uuid(),                -- ใช้เป็น X-Line-Retry-Key (LINE ไม่ส่งซ้ำเมื่อลองใหม่)
  notification_id uuid not null references public.notifications (id),
  line_group_id uuid not null references public.line_groups (id),
  status text not null default 'pending' check (status in ('pending', 'sent', 'failed')),
  http_status integer,
  error text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (notification_id, line_group_id)
);
comment on table public.notification_deliveries is 'ผลการส่งข้อความต่อกลุ่ม (สำเร็จ/ล้ม + รหัส HTTP จาก LINE)';

do $$
declare
  table_name text;
begin
  foreach table_name in array array['line_groups', 'notification_rules', 'notification_rule_groups', 'notifications',
                                     'notification_deliveries'] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
  end loop;
  foreach table_name in array array['line_groups', 'line_group_candidates', 'notification_rules', 'notification_rule_groups',
                                     'notifications', 'notification_deliveries'] loop
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
  end loop;
end;
$$;
-- ผู้บริหารเท่านั้น (Edge Function ใช้ service role อ่าน/เขียนได้โดยไม่ผ่าน RLS)
create policy line_groups_select on public.line_groups for select to authenticated using (public.has_position('executive'));
create policy line_groups_insert on public.line_groups for insert to authenticated with check (public.has_position('executive'));
create policy line_groups_update on public.line_groups for update to authenticated
  using (public.has_position('executive')) with check (public.has_position('executive'));
create policy line_group_candidates_select on public.line_group_candidates
  for select to authenticated using (public.has_position('executive'));
create policy notification_rules_select on public.notification_rules for select to authenticated using (public.has_position('executive'));
create policy notification_rules_update on public.notification_rules for update to authenticated
  using (public.has_position('executive')) with check (public.has_position('executive'));
create policy notification_rule_groups_select on public.notification_rule_groups
  for select to authenticated using (public.has_position('executive'));
create policy notification_rule_groups_insert on public.notification_rule_groups for insert to authenticated with check (public.has_position('executive'));
create policy notification_rule_groups_delete on public.notification_rule_groups
  for delete to authenticated using (public.has_position('executive'));
create policy notifications_select on public.notifications for select to authenticated using (public.has_position('executive'));
create policy notification_deliveries_select on public.notification_deliveries
  for select to authenticated using (public.has_position('executive'));

-- ---------------------------------------------------------------------
-- ค่าเริ่มต้น: 5 กลุ่ม · ทุกเหตุการณ์ที่เตรียมไว้ตั้งแต่เฟส 1-3.5 เปิดอยู่ (ตรงกับ src/shared/api/notification-hooks.js)
-- ---------------------------------------------------------------------
insert into public.line_groups (code, name, sort_order) values
  ('executive', 'ERP-ผู้บริหาร', 1),
  ('planning_purchasing', 'ERP-วางแผน-จัดซื้อ', 2),
  ('warehouse_qc', 'ERP-คลัง-QC', 3),
  ('production_packing', 'ERP-ผลิต-แพ็ค', 4),
  ('shipping', 'ERP-จัดส่ง', 5);
insert into public.notification_rules (event_type, description, kind, sort_order) values
  ('customer_po_created', 'PO ลูกค้าใหม่', 'instant', 1),
  ('production_order_created', 'สร้างใบสั่งผลิต', 'instant', 2),
  ('production_order_status_changed', 'ใบสั่งผลิตเปลี่ยนสถานะ', 'instant', 3),
  ('production_order_cancelled', 'ยกเลิกใบสั่งผลิต', 'instant', 4),
  ('purchase_order_pending_approval', 'PO ซื้อรออนุมัติ', 'instant', 5),
  ('purchase_order_approved', 'PO ซื้ออนุมัติแล้ว', 'instant', 6),
  ('purchase_order_returned', 'PO ซื้อถูกตีกลับ', 'instant', 7),
  ('delivery_today', 'ของเข้าวันนี้', 'instant', 8),
  ('goods_received_awaiting_qc', 'ของเข้ารับแล้ว รอ QC', 'instant', 9),
  ('qc_failed', 'QC ไม่ผ่าน → กักกัน', 'instant', 10),
  ('stock_below_reorder', 'สารต่ำกว่าจุดสั่ง', 'instant', 11),
  ('stock_adjustment_pending', 'ขอปรับยอดสต็อก รออนุมัติ', 'instant', 12),
  ('requisition_created', 'ใบเบิกใหม่รอจ่าย', 'instant', 13),
  ('requisition_delivered', 'ส่งมอบของตามใบเบิกแล้ว รอผลิตรับ', 'instant', 14),
  ('non_po_receipt_pending', 'รับเข้าไม่มี PO รออนุมัติ', 'instant', 15),
  ('fg_dispatch_pending', 'ขอส่งออก FG รออนุมัติ', 'instant', 16),
  ('batch_step_started', 'Batch เริ่มขั้น (ชั่ง/ผสม/บรรจุ)', 'instant', 17),
  ('batch_step_finished', 'Batch เสร็จขั้น รอ QC', 'instant', 18),
  ('production_qc_failed', 'QC ระหว่างผลิตไม่ผ่าน — หยุดงาน', 'instant', 19),
  ('production_issue_reported', 'รายงานปัญหาระหว่างผลิต', 'instant', 20),
  ('batch_closed', 'ปิด Batch แล้ว (Yield %)', 'instant', 21),
  ('batch_yield_low', 'Yield ต่ำกว่าเกณฑ์', 'instant', 22),
  ('production_order_completed', 'ใบสั่งผลิตผลิตครบ → รอแพ็ค', 'instant', 23),
  ('fg_lot_ready', 'Lot FG ผ่าน QC พร้อมส่ง', 'instant', 24),
  ('delivery_pending_release', 'ใบส่งของรออนุมัติปล่อย', 'instant', 25),
  ('delivery_released', 'ใบส่งของอนุมัติปล่อยแล้ว → ออกรถได้', 'instant', 26),
  ('delivery_delivered', 'ส่งของถึงลูกค้าแล้ว', 'instant', 27),
  ('expense_pending_approval', 'ค่าใช้จ่ายเกินวงเงิน รออนุมัติ', 'instant', 28),
  ('accounting_month_ready', 'ไฟล์ FlowAccount ของเดือนพร้อมแล้ว', 'instant', 29),
  ('plan_published', 'เผยแพร่แผนผลิต', 'instant', 30),
  ('payment_due_soon', 'ใบวางบิลครบกำหนดชำระใน 3 วัน', 'daily', 31),
  ('payment_overdue', 'ใบวางบิลเกินกำหนดชำระ', 'daily', 32),
  ('payable_due', 'เจ้าหนี้ครบกำหนดจ่ายใน 7 วัน / เกินกำหนด', 'daily', 33),
  ('accounting_month_reminder', 'ปิดเดือนบัญชีและเตรียมไฟล์ FlowAccount', 'daily', 34),
  ('daily_summary', 'สรุปงานค้างรายวัน 08:00 (ส่งแต่ละกลุ่มตามเหตุการณ์ที่ผูกไว้)', 'system', 35);
insert into public.notification_rule_groups (event_type, line_group_id)
select rule.event_type, line_group.id from (values
  ('customer_po_created', 'planning_purchasing'),
  ('customer_po_created', 'executive'),
  ('production_order_created', 'planning_purchasing'),
  ('production_order_status_changed', 'planning_purchasing'),
  ('production_order_status_changed', 'production_packing'),
  ('production_order_cancelled', 'executive'),
  ('production_order_cancelled', 'planning_purchasing'),
  ('purchase_order_pending_approval', 'executive'),
  ('purchase_order_approved', 'planning_purchasing'),
  ('purchase_order_returned', 'planning_purchasing'),
  ('delivery_today', 'warehouse_qc'),
  ('delivery_today', 'planning_purchasing'),
  ('goods_received_awaiting_qc', 'warehouse_qc'),
  ('qc_failed', 'warehouse_qc'),
  ('qc_failed', 'planning_purchasing'),
  ('qc_failed', 'executive'),
  ('stock_below_reorder', 'planning_purchasing'),
  ('stock_adjustment_pending', 'warehouse_qc'),
  ('stock_adjustment_pending', 'executive'),
  ('requisition_created', 'warehouse_qc'),
  ('requisition_delivered', 'production_packing'),
  ('non_po_receipt_pending', 'executive'),
  ('non_po_receipt_pending', 'warehouse_qc'),
  ('fg_dispatch_pending', 'executive'),
  ('batch_step_started', 'production_packing'),
  ('batch_step_finished', 'production_packing'),
  ('batch_step_finished', 'warehouse_qc'),
  ('production_qc_failed', 'production_packing'),
  ('production_qc_failed', 'executive'),
  ('production_issue_reported', 'production_packing'),
  ('production_issue_reported', 'executive'),
  ('batch_closed', 'production_packing'),
  ('batch_closed', 'executive'),
  ('batch_yield_low', 'production_packing'),
  ('batch_yield_low', 'executive'),
  ('production_order_completed', 'production_packing'),
  ('production_order_completed', 'planning_purchasing'),
  ('production_order_completed', 'executive'),
  ('fg_lot_ready', 'production_packing'),
  ('fg_lot_ready', 'planning_purchasing'),
  ('fg_lot_ready', 'shipping'),
  ('delivery_pending_release', 'executive'),
  ('delivery_pending_release', 'shipping'),
  ('delivery_released', 'shipping'),
  ('delivery_released', 'production_packing'),
  ('delivery_delivered', 'shipping'),
  ('delivery_delivered', 'executive'),
  ('expense_pending_approval', 'executive'),
  ('accounting_month_ready', 'executive'),
  ('plan_published', 'production_packing'),
  ('plan_published', 'warehouse_qc'),
  ('plan_published', 'planning_purchasing'),
  ('payment_due_soon', 'executive'),
  ('payment_overdue', 'executive'),
  ('payable_due', 'executive'),
  ('accounting_month_reminder', 'executive')
) as rule (event_type, group_code) join public.line_groups as line_group on line_group.code = rule.group_code;

-- ---------------------------------------------------------------------
-- ฟังก์ชัน
-- ---------------------------------------------------------------------
-- ปิดชื่อสารจริงในข้อความ (พนักงานอาจพิมพ์ชื่อสารในหมายเหตุ QC) → แทนด้วยรหัส M-0001
--   ตัวอย่าง: 'ถุง Whey Protein Isolate 90% ฉีก' → 'ถุง M-0001 ฉีก'
create function public.mask_secret_text(input text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  result text := input;
  secret record;
begin
  if input is null then
    return null;
  end if;
  for secret in
    select material.code, btrim(secret_row.name) as name
    from public.material_secrets as secret_row
    join public.materials as material on material.id = secret_row.material_id
    where length(btrim(secret_row.name)) >= 3
    order by length(btrim(secret_row.name)) desc
  loop
    result := regexp_replace(result, regexp_replace(secret.name, '([\.\^\$\*\+\?\(\)\[\]\{\}\|\\])', '\\\1', 'g'), secret.code, 'gi');
  end loop;
  return result;
end;
$$;
revoke all on function public.mask_secret_text(text) from public, anon, authenticated;

-- หน้าเว็บเรียกเมื่อเกิดเหตุการณ์ → คืน id ข้อความ (null = ปิดเหตุการณ์นี้ไว้ หรือส่งไปแล้ววันนี้)
--   ข้อความตัดเหลือ 300 ตัวอักษร · ลิงก์ต้องเป็นลิงก์ในระบบ (#/...)
create function public.enqueue_notification(event_type text, document_number text default null, link text default null,
                                            message text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  rule public.notification_rules;
  clean_message text := left(public.mask_secret_text(nullif(btrim(message), '')), 300);
  clean_document text := left(nullif(btrim(document_number), ''), 60);
  clean_link text := nullif(btrim(link), '');
  saved_id uuid;
begin
  if not public.is_active_staff() then
    raise exception 'เฉพาะพนักงานที่ใช้งานได้' using errcode = 'insufficient_privilege';
  end if;
  select * into rule from public.notification_rules where notification_rules.event_type = enqueue_notification.event_type;
  if rule.event_type is null or rule.kind <> 'instant' then
    raise exception 'ไม่รู้จักเหตุการณ์แจ้งเตือน %', enqueue_notification.event_type using errcode = 'check_violation';
  end if;
  if clean_link is not null and clean_link !~ '^#/' then
    raise exception 'ลิงก์ต้องเป็นลิงก์ในระบบ (#/...)' using errcode = 'check_violation';
  end if;
  if not rule.is_enabled then
    return null;
  end if;
  insert into public.notifications (event_type, document_number, link, message, dedupe_key, created_by)
  values (rule.event_type, clean_document, clean_link, clean_message,
          rule.event_type || ':' || coalesce(clean_document, '') || ':' || md5(coalesce(clean_message, '') || coalesce(clean_link, ''))
            || ':' || to_char(now() at time zone 'Asia/Bangkok', 'YYYY-MM-DD'),
          auth.uid())
  on conflict (dedupe_key) do nothing
  returning id into saved_id;
  return saved_id;
end;
$$;

-- งานค้างวันนี้ต่อเหตุการณ์ (ใช้สร้างสรุปรายวัน) — ไม่มีชื่อสาร/ยอดเงิน มีแต่จำนวน
create function public.line_daily_sections(target_date date)
returns table (event_type text, label text, item_count bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select * from (values
    ('purchase_order_pending_approval', 'PO ซื้อรออนุมัติ',
      (select count(*) from public.purchase_orders where status = 'pending_approval')),
    ('delivery_today', 'ของเข้าวันนี้ (นัดส่ง)',
      (select count(*) from public.purchase_order_deliveries where status = 'scheduled' and expected_date = target_date)),
    ('goods_received_awaiting_qc', 'Lot รอ QC',
      (select count(*) from public.lots where status = 'hold')),
    ('stock_below_reorder', 'สารต่ำกว่าจุดสั่ง',
      (select count(*) from public.v_material_stock where is_below_reorder)),
    ('requisition_created', 'ใบเบิกรอจ่าย',
      (select count(*) from public.material_requisitions where status = 'requested')),
    ('stock_adjustment_pending', 'ขอปรับยอดสต็อกรออนุมัติ',
      (select count(*) from public.stock_adjustments where status = 'pending_approval')),
    ('non_po_receipt_pending', 'รับเข้าไม่มี PO รออนุมัติ',
      (select count(*) from public.non_po_receipts where status = 'pending_approval')),
    ('fg_dispatch_pending', 'ขอส่งออก FG รออนุมัติ',
      (select count(*) from public.fg_dispatch_requests where status = 'pending_approval')),
    ('batch_step_started', 'Batch กำลังผลิต',
      (select count(*) from public.production_batches where status in ('weighing', 'mixing', 'filling'))),
    ('batch_step_finished', 'ขั้นผลิตรอ QC',
      (select count(*) from public.batch_steps where status = 'qc_pending')),
    ('production_order_completed', 'ใบสั่งผลิตรอแพ็ค',
      (select count(*) from public.v_packing_queue)),
    ('delivery_pending_release', 'ใบส่งของรออนุมัติปล่อย',
      (select count(*) from public.delivery_notes where status = 'pending_release')),
    ('delivery_released', 'ใบส่งของรอออกรถ',
      (select count(*) from public.delivery_notes where status = 'released')),
    ('delivery_released', 'ใบส่งของกำลังส่ง',
      (select count(*) from public.delivery_notes where status = 'in_transit')),
    ('expense_pending_approval', 'ค่าใช้จ่ายรออนุมัติ',
      (select count(*) from public.expenses where status = 'pending_approval')),
    ('payment_due_soon', 'ใบวางบิลครบกำหนดชำระใน 3 วัน',
      (select count(*) from public.billing_notes where status in ('billed', 'partially_paid')
         and due_date between target_date and target_date + 3)),
    ('payment_overdue', 'ใบวางบิลเกินกำหนดชำระ',
      (select count(*) from public.billing_notes where status in ('billed', 'partially_paid') and due_date < target_date)),
    ('payable_due', 'เจ้าหนี้ครบกำหนดจ่ายใน 7 วัน/เกินกำหนด',
      (select count(*) from public.expenses where status in ('approved', 'partially_paid') and due_date <= target_date + 7)),
    ('accounting_month_reminder', 'ยังไม่ปิดเดือน ' || to_char(date_trunc('month', target_date) - interval '1 month', 'MM/YYYY'),
      (select case when public.is_month_locked((date_trunc('month', target_date) - interval '1 month')::date) then 0 else 1 end)::bigint)
  ) as section (event_type, label, item_count)
$$;
revoke all on function public.line_daily_sections(date) from public, anon, authenticated;

-- สรุปรายวันต่อกลุ่ม: เฉพาะเหตุการณ์ที่เปิดและผูกกลุ่มนั้น · ไม่มีงานค้าง = ไม่ส่ง
--   ตัวอย่าง (ERP-คลัง-QC): "สรุปงานค้าง 03/12\n• Lot รอ QC 4 รายการ\n• ใบเบิกรอจ่าย 2 รายการ"
create function public.line_daily_summary(target_date date)
returns table (line_group_id uuid, group_code text, group_name text, summary text)
language sql
stable
security definer
set search_path = ''
as $$
  select line_group.id, line_group.code, line_group.name,
         'สรุปงานค้าง ' || to_char(target_date, 'DD/MM') || chr(10)
           || string_agg('• ' || section.label || ' ' || section.item_count || ' รายการ', chr(10) order by rule.sort_order, section.label)
  from public.line_daily_sections(target_date) as section
  join public.notification_rules as rule on rule.event_type = section.event_type and rule.is_enabled
  join public.notification_rule_groups as rule_group on rule_group.event_type = rule.event_type
  join public.line_groups as line_group on line_group.id = rule_group.line_group_id and line_group.is_active
  where section.item_count > 0
    and exists (select 1 from public.notification_rules as switch where switch.event_type = 'daily_summary' and switch.is_enabled)
  group by line_group.id, line_group.code, line_group.name, line_group.sort_order
  order by line_group.sort_order
$$;
revoke all on function public.line_daily_summary(date) from public, anon, authenticated;

-- ดูตัวอย่างสรุปวันนี้ (ผู้บริหาร — หน้าตั้งค่า)
create function public.preview_line_daily_summary()
returns table (line_group_id uuid, group_code text, group_name text, summary text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive') then
    raise exception 'เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  return query select * from public.line_daily_summary((now() at time zone 'Asia/Bangkok')::date);
end;
$$;

-- สร้างข้อความสรุปรายวันลงคิว (Edge Function เรียกด้วย service role ตามเวลา 08:00 · ผู้บริหารกด "ส่งสรุปตอนนี้" ได้)
--   กันส่งซ้ำ: 1 กลุ่ม 1 ข้อความต่อวัน
create function public.enqueue_daily_summary(target_date date default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  summary_date date := coalesce(target_date, (now() at time zone 'Asia/Bangkok')::date);
  inserted integer;
begin
  if auth.uid() is not null and not public.has_position('executive') then
    raise exception 'เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  insert into public.notifications (event_type, document_number, link, message, dedupe_key, target_group_id, created_by)
  select 'daily_summary', null, '#/', summary.summary,
         'daily_summary:' || summary.group_code || ':' || to_char(summary_date, 'YYYY-MM-DD'), summary.line_group_id, auth.uid()
  from public.line_daily_summary(summary_date) as summary
  on conflict (dedupe_key) do nothing;
  get diagnostics inserted = row_count;
  return inserted;
end;
$$;
revoke all on function public.enqueue_daily_summary(date) from public, anon;
grant execute on function public.enqueue_daily_summary(date) to authenticated, service_role;

-- ส่งใหม่ (ผู้บริหาร): ข้อความที่ล้ม → กลับเข้าคิว (กลุ่มที่ส่งสำเร็จแล้วไม่ส่งซ้ำ)
create function public.retry_notification(target_notification_id uuid)
returns public.notifications
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.notifications;
begin
  if not public.has_position('executive') then
    raise exception 'เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  update public.notifications set status = 'pending', attempts = 0, last_error = null
  where id = target_notification_id and status in ('failed', 'skipped')
  returning * into saved_row;
  if saved_row.id is null then
    raise exception 'ส่งใหม่ได้เฉพาะข้อความที่ส่งไม่สำเร็จ' using errcode = 'check_violation';
  end if;
  return saved_row;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.enqueue_notification(text, text, text, text)',
    'public.preview_line_daily_summary()',
    'public.retry_notification(uuid)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- Views (ผู้บริหาร)
-- ---------------------------------------------------------------------
-- ประวัติการส่ง + กลุ่มที่ส่งสำเร็จ/ล้ม
create view public.v_notifications
with (security_invoker = true)
as
select
  notification.*,
  rule.description as event_description,
  target.name as target_group_name,
  (select string_agg(line_group.name, ', ' order by line_group.sort_order) from public.notification_deliveries as delivery
   join public.line_groups as line_group on line_group.id = delivery.line_group_id
   where delivery.notification_id = notification.id and delivery.status = 'sent') as sent_group_names,
  (select string_agg(line_group.name || ' (' || coalesce(delivery.http_status::text, '-') || ')', ', ' order by line_group.sort_order)
   from public.notification_deliveries as delivery
   join public.line_groups as line_group on line_group.id = delivery.line_group_id
   where delivery.notification_id = notification.id and delivery.status = 'failed') as failed_group_names,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name
from public.notifications as notification
join public.notification_rules as rule on rule.event_type = notification.event_type
left join public.line_groups as target on target.id = notification.target_group_id
left join public.profiles as creator on creator.id = notification.created_by;

-- เหตุการณ์ + กลุ่มที่ผูก (หน้าตั้งค่า)
create view public.v_notification_rules
with (security_invoker = true)
as
select
  rule.*,
  coalesce((select array_agg(rule_group.line_group_id order by line_group.sort_order) from public.notification_rule_groups as rule_group
            join public.line_groups as line_group on line_group.id = rule_group.line_group_id
            where rule_group.event_type = rule.event_type), '{}') as line_group_ids
from public.notification_rules as rule;

revoke all on public.v_notifications, public.v_notification_rules from anon, public;
grant select on public.v_notifications, public.v_notification_rules to authenticated;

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
  ('202612101000', 'line_notifications')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612101000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
