-- =====================================================================
-- MIGRATIONS-14 — ชุดที่ 14: บัญชีโรงงาน B · ค่าใช้จ่ายโรงงาน · บิลซื้อจาก PO อัตโนมัติ · จ่าย Supplier หลายงวด · อายุหนี้ · ส่งออกค่าใช้จ่าย
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ตั้งค่า → ตั้งค่าบัญชี: ใส่ชื่อช่องทางชำระเงินให้ตรงกับ FlowAccount
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612081000_expenses_payables.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000')) <> 26 then
    raise exception 'ต้องรัน MIGRATIONS-13-flowaccount-master-data.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612081000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612081000_expenses_payables.sql
-- #####################################################################

-- =====================================================================
-- Migration 27: บัญชีโรงงาน ชุด B — ค่าใช้จ่ายโรงงาน + เจ้าหนี้ (AP) + ข้อมูลส่งออกค่าใช้จ่าย FlowAccount
--               (เฟส 3.5 · docs/flowaccount/README.md · แม่แบบ Template-Import-Expense.xlsx)
-- ทำอะไร:
--   1) accounting_settings  วงเงินที่ต้องอนุมัติ (ค่าเริ่มต้น 5,000 บาท) + ชื่อช่องทางชำระเงินใน FlowAccount (โอนเงิน/เงินสด/...)
--   2) expenses             ค่าใช้จ่าย/บิลซื้อ EXP-2026-0001: วันที่ · Supplier · ค้างจ่าย (เครดิต/วันครบกำหนด) หรือจ่ายแล้ว
--                           · สถานะ รออนุมัติ → อนุมัติ(ค้างจ่าย) → จ่ายบางส่วน → จ่ายแล้ว · รูปใบเสร็จบังคับ (บันทึกเอง)
--      expense_lines        หมวด (→ ผังบัญชี) · รายละเอียด · จำนวน หน่วย ราคา ส่วนลด · VAT 7%/0%/ยกเว้นภาษี
--                           · หัก ณ ที่จ่าย ภงด 3/53 + ประเภทเงินได้ + อัตรา (ครบชุดหรือไม่มีเลย)
--      expense_payments     จ่าย Supplier หลายงวด (ยกเลิกงวดได้ ไม่ลบ)
--   3) บิลซื้ออัตโนมัติ      ปิดใบรับของ (GR) → สร้างค่าใช้จ่ายหมวด "ซื้อวัตถุดิบ/บรรจุภัณฑ์" (51111.01) ผูก PO + GR
--                           ยอด = จำนวนที่รับ × ราคาใน PO · VAT ตาม PO · เครดิตตาม Supplier
--   4) v_ap_aging อายุหนี้ Supplier · v_expense_export_rows แถวพร้อมส่งออกตามแม่แบบ
-- กติกาสำคัญ:
--   - ความลับต้นทุนวัตถุดิบ (DECISIONS 61): บิลซื้อจาก PO รวมเป็น 1 บรรทัดต่อ GR ต่อ VAT ("ซื้อตาม PO-… รับ GR-…")
--     ไม่แยกราคาต่อสาร → การเงินเห็นยอดบิล แต่ไม่เห็นราคา/ชื่อสาร
--   - เห็นค่าใช้จ่าย: ผู้บริหาร + การเงิน · ผู้จัดการโรงงานเห็นเฉพาะที่บันทึกเอง (ไม่ใช่บิลซื้อจาก PO)
-- Rollback: supabase/rollbacks/202612081000_expenses_payables.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ตั้งค่า · เลขเอกสาร · รูปแนบ
-- ---------------------------------------------------------------------
insert into public.document_types (code, name_th, prefix) values ('expense', 'ค่าใช้จ่าย/บิลซื้อ', 'EXP')
on conflict (code) do nothing;

alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue', 'batch_waste',
  'delivery_dispatch', 'delivery_arrival', 'expense'
));

create table public.accounting_settings (
  id uuid primary key default gen_random_uuid(),
  singleton boolean not null default true unique check (singleton),
  expense_approval_limit numeric(14, 2) not null default 5000 check (expense_approval_limit >= 0),
  -- ชื่อช่องทางชำระเงินตามที่ตั้งไว้ใน FlowAccount (ต้องตรงทุกตัวอักษร เช่น "ธนาคารกสิกรไทย บัญชีที่ 1")
  channel_transfer text not null default 'โอนเงิน',
  channel_cash text not null default 'เงินสด',
  channel_cheque text not null default 'เช็ค',
  channel_other text not null default 'อื่นๆ',
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.accounting_settings is 'ตั้งค่าบัญชีโรงงาน 1 แถว: วงเงินค่าใช้จ่ายที่ต้องอนุมัติ · ชื่อช่องทางชำระเงินใน FlowAccount';
insert into public.accounting_settings default values;

-- ---------------------------------------------------------------------
-- 2) ค่าใช้จ่าย / บิลซื้อ
-- ---------------------------------------------------------------------
create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,                -- EXP-2026-0001
  source text not null default 'manual' check (source in ('manual', 'purchase_order')),
  purchase_order_id uuid references public.purchase_orders (id),
  goods_receipt_id uuid unique references public.goods_receipts (id),
  expense_date date not null,
  supplier_id uuid not null references public.suppliers (id),
  description text,                                      -- รายละเอียดเอกสาร
  credit_days integer not null default 0 check (credit_days between 0 and 999),
  due_date date not null,
  -- ยอดเงินตรึงตอนบันทึก (เอกสารเงิน ไม่ใช่ยอดสต็อก)
  subtotal numeric(14, 2) not null,
  vat_amount numeric(14, 2) not null,
  total_amount numeric(14, 2) not null,
  withholding_amount numeric(14, 2) not null default 0,
  net_payable numeric(14, 2) not null,                   -- = รวม − หัก ณ ที่จ่าย (ยอดที่ต้องจ่ายจริง)
  -- pending_approval รออนุมัติ (เกินวงเงิน) · approved ค้างจ่าย · partially_paid จ่ายบางส่วน · paid จ่ายแล้ว
  -- rejected ไม่อนุมัติ · cancelled ยกเลิก
  status text not null check (status in ('pending_approval', 'approved', 'partially_paid', 'paid', 'rejected', 'cancelled')),
  notes text,                                            -- หมายเหตุ (แสดงในเอกสาร FlowAccount)
  internal_note text,                                    -- โน้ตภายใน
  decided_at timestamptz,
  decided_by uuid,
  decision_device text,
  decision_note text,
  cancel_reason text,
  flowaccount_export_id uuid references public.flowaccount_exports (id),
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (source = 'manual' or (purchase_order_id is not null and goods_receipt_id is not null)),
  check (status not in ('rejected', 'cancelled') or nullif(btrim(coalesce(decision_note, cancel_reason)), '') is not null)
);
comment on table public.expenses is 'ค่าใช้จ่ายโรงงาน/บิลซื้อ (เจ้าหนี้) — ส่งออกให้ FlowAccount ตาม Template-Import-Expense.xlsx';
create index expenses_status_idx on public.expenses (status, due_date);
create index expenses_date_idx on public.expenses (expense_date);
create index expenses_supplier_idx on public.expenses (supplier_id);
create trigger expenses_assign_number
  before insert or update on public.expenses
  for each row execute function public.assign_document_number('expense');

create table public.expense_lines (
  id uuid primary key default gen_random_uuid(),
  expense_id uuid not null references public.expenses (id),
  line_number smallint not null check (line_number >= 1),
  category_id uuid not null references public.expense_categories (id),
  description text not null check (btrim(description) <> ''),
  quantity numeric(15, 4) not null check (quantity >= 0),
  unit text check (unit is null or char_length(unit) <= 10),
  unit_price numeric(15, 4) not null check (unit_price >= 0),
  discount numeric(14, 2) not null default 0 check (discount >= 0),
  vat_type text not null check (vat_type in ('7%', '0%', 'ยกเว้นภาษี')),
  withholding_form text check (withholding_form in ('ภงด 3', 'ภงด 53')),
  income_type text,
  income_type_description text,
  withholding_rate numeric(5, 2) check (withholding_rate in (0.75, 1, 2, 3, 5, 10, 15)),
  amount numeric(14, 2) not null,                        -- = จำนวน × ราคา − ส่วนลด (ก่อน VAT)
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (expense_id, line_number),
  check (discount <= round(quantity * unit_price, 2)),
  -- หัก ณ ที่จ่าย: ครบชุด (แบบฟอร์ม ประเภทเงินได้ อัตรา) หรือไม่มีเลย
  check ((withholding_form is null and income_type is null and withholding_rate is null)
      or (withholding_form is not null and income_type is not null and withholding_rate is not null))
);
create index expense_lines_expense_idx on public.expense_lines (expense_id);

create table public.expense_payments (
  id uuid primary key default gen_random_uuid(),
  expense_id uuid not null references public.expenses (id),
  paid_on date not null,
  amount numeric(14, 2) not null check (amount > 0),
  payment_method text not null check (payment_method in ('transfer', 'cash', 'cheque', 'other')),
  note text,
  device text,
  voided_at timestamptz,
  voided_by uuid,
  void_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (voided_at is null or nullif(btrim(void_reason), '') is not null)
);
comment on table public.expense_payments is 'จ่ายเงิน Supplier แต่ละงวด (ยกเลิกงวดได้แต่ไม่ลบ)';
create index expense_payments_expense_idx on public.expense_payments (expense_id);

do $$
declare
  table_name text;
begin
  foreach table_name in array array['accounting_settings', 'expenses', 'expense_lines', 'expense_payments'] loop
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
-- ผู้บริหาร/การเงินเห็นทั้งหมด · ผู้จัดการโรงงานเห็นเฉพาะค่าใช้จ่ายที่บันทึกเอง (บิลซื้อจาก PO = ราคาวัตถุดิบ เห็นไม่ได้)
create function public.can_see_expense(target_source text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.can_see_billing() or (target_source = 'manual' and public.has_position('factory_manager'))
$$;
revoke all on function public.can_see_expense(text) from public, anon;
grant execute on function public.can_see_expense(text) to authenticated;

create policy accounting_settings_select on public.accounting_settings for select to authenticated using (public.is_active_staff());
create policy accounting_settings_update on public.accounting_settings for update to authenticated
  using (public.can_see_billing()) with check (public.can_see_billing());
create policy expenses_select on public.expenses for select to authenticated using (public.can_see_expense(source));
create policy expense_lines_select on public.expense_lines for select to authenticated
  using (exists (select 1 from public.expenses as expense where expense.id = expense_id and public.can_see_expense(expense.source)));
create policy expense_payments_select on public.expense_payments for select to authenticated
  using (exists (select 1 from public.expenses as expense where expense.id = expense_id and public.can_see_expense(expense.source)));

-- ---------------------------------------------------------------------
-- 3) ฟังก์ชัน
-- ---------------------------------------------------------------------
-- ประเภทเงินได้ตามชีต "ประเภทเงินได้" ของแม่แบบ (ข้อ 1–6) · ข้อ 4(ข)(1.3) 4(ข)(2.5) 6 ต้องมีคำอธิบาย
create function public.flowaccount_income_types()
returns text[]
language sql
immutable
set search_path = ''
as $$
  select array[
    '1. เงินเดือน ค่าจ้าง เบี้ยเลี้ยง โบนัส ฯลฯ ตามมาตรา 40(1)',
    '2. ค่าธรรมเนียม ค่านายหน้า ฯลฯ ตามมาตรา 40(2)',
    '3. ค่าแห่งลิขสิทธิ์ ฯลฯ ตามมาตรา 40(3)',
    '4. (ก) ค่าดอกเบี้ย ฯลฯ ตามมาตรา 40(4)(ก)',
    '4. (ข)(1.1) กิจการที่ต้องเสียภาษีเงินได้นิติบุคคลในอัตราร้อยละ 25 ของกำไรสุทธิ',
    '4. (ข)(1.2) กิจการที่ต้องเสียภาษีเงินได้นิติบุคคลในอัตราร้อยละ 20 ของกำไรสุทธิ',
    '4. (ข)(1.3) กิจการที่ต้องเสียภาษีเงินได้นิติบุคคลในอัตราอื่น ของกำไรสุทธิ (กรุณาระบุ)',
    '4. (ข)(2.1) กำไรสุทธิของกิจการที่ได้รับยกเว้นเงินได้นิติบุคคล',
    '4. (ข)(2.2) เงินปันผลหรือเงินส่วนแบ่งของกำไรที่ได้รับยกเว้นฯ',
    '4. (ข)(2.3) กำไรสุทธิส่วนที่ได้หักผลขาดทุนสุทธิยกมาไม่เกิน 5 ปี',
    '4. (ข)(2.4) กำไรที่รับทางบัญชีโดยวิธีส่วนได้เสีย (equity method)',
    '4. (ข)(2.5) อื่นๆ (กรุณาระบุ)',
    '5. การจ่ายเงินได้ที่ต้องหักภาษี ณ ที่จ่ายตามคำสั่งกรมสรรพากรฯ',
    '6. อื่นๆ (กรุณาระบุ)'
  ]
$$;
grant execute on function public.flowaccount_income_types() to authenticated;

-- ใส่รายการ + คำนวณยอดหัวเอกสาร (ใช้ภายใน)
--   ต่อบรรทัด: ยอด = จำนวน × ราคา − ส่วนลด · VAT 7% = ยอด × 7% · หัก ณ ที่จ่าย = ยอด × อัตรา
--   ตัวอย่าง: ค่าขนส่ง 1 × 10,000 VAT 7% หัก 1% → ยอด 10,000 + VAT 700 = 10,700 · หัก 100 → จ่ายจริง 10,600
create function public.save_expense_lines(target_expense_id uuid, lines jsonb)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  line jsonb;
  line_position integer := 0;
  line_amount numeric;
  quantity numeric;
  unit_price numeric;
  discount numeric;
  vat_type text;
  form text;
  income text;
  rate numeric;
  sum_amount numeric := 0;
  sum_vat numeric := 0;
  sum_withholding numeric := 0;
  saved_row public.expenses;
begin
  if jsonb_typeof(lines) is distinct from 'array' or jsonb_array_length(lines) = 0 then
    raise exception 'เพิ่มรายการค่าใช้จ่ายอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if jsonb_array_length(lines) > 300 then
    raise exception 'เอกสารเดียวมีได้ไม่เกิน 300 รายการ (กติกา FlowAccount)' using errcode = 'check_violation';
  end if;
  for line in select * from jsonb_array_elements(lines) loop
    line_position := line_position + 1;
    quantity := coalesce((line ->> 'quantity')::numeric, 1);
    unit_price := (line ->> 'unit_price')::numeric;
    discount := coalesce((line ->> 'discount')::numeric, 0);
    vat_type := coalesce(nullif(line ->> 'vat_type', ''), '7%');
    form := nullif(btrim(line ->> 'withholding_form'), '');
    income := nullif(btrim(line ->> 'income_type'), '');
    rate := nullif(line ->> 'withholding_rate', '')::numeric;
    if nullif(btrim(line ->> 'description'), '') is null then
      raise exception 'รายการที่ %: ใส่รายละเอียดค่าใช้จ่าย', line_position using errcode = 'check_violation';
    end if;
    if unit_price is null or unit_price < 0 or quantity < 0 then
      raise exception 'รายการที่ %: จำนวน/ราคาต้องไม่ติดลบ', line_position using errcode = 'check_violation';
    end if;
    if not exists (select 1 from public.expense_categories where id = (line ->> 'category_id')::uuid and is_active) then
      raise exception 'รายการที่ %: เลือกหมวดค่าใช้จ่าย', line_position using errcode = 'check_violation';
    end if;
    if income is not null and not income = any (public.flowaccount_income_types()) then
      raise exception 'รายการที่ %: ประเภทเงินได้ไม่ตรงรายการของ FlowAccount', line_position using errcode = 'check_violation';
    end if;
    if income is not null and (income like '6.%' or income like '4. (ข)(1.3)%' or income like '4. (ข)(2.5)%')
       and nullif(btrim(line ->> 'income_type_description'), '') is null then
      raise exception 'รายการที่ %: ประเภทเงินได้นี้ต้องมีคำอธิบาย', line_position using errcode = 'check_violation';
    end if;
    line_amount := round(quantity * unit_price, 2) - discount;
    insert into public.expense_lines (expense_id, line_number, category_id, description, quantity, unit, unit_price, discount,
                                      vat_type, withholding_form, income_type, income_type_description, withholding_rate,
                                      amount, created_by)
    values (target_expense_id, line_position, (line ->> 'category_id')::uuid, btrim(line ->> 'description'), quantity,
            nullif(btrim(line ->> 'unit'), ''), unit_price, discount, vat_type, form, income,
            nullif(btrim(line ->> 'income_type_description'), ''), rate, line_amount, auth.uid());
    sum_amount := sum_amount + line_amount;
    sum_vat := sum_vat + case when vat_type = '7%' then round(line_amount * 0.07, 2) else 0 end;
    sum_withholding := sum_withholding + coalesce(round(line_amount * rate / 100, 2), 0);
  end loop;
  update public.expenses
  set subtotal = sum_amount, vat_amount = sum_vat, total_amount = sum_amount + sum_vat,
      withholding_amount = sum_withholding, net_payable = sum_amount + sum_vat - sum_withholding
  where id = target_expense_id
  returning * into saved_row;
  return saved_row;
end;
$$;
revoke all on function public.save_expense_lines(uuid, jsonb) from public, anon, authenticated;

-- สถานะจากงวดจ่าย (ใช้ภายใน) · ตัวอย่าง: จ่ายจริง 10,600 · งวด 1 จ่าย 5,000 → จ่ายบางส่วน · งวด 2 จ่าย 5,600 → จ่ายแล้ว
create function public.refresh_expense_status(target_expense_id uuid)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
  paid numeric;
begin
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.status not in ('approved', 'partially_paid', 'paid') then
    return saved_row;
  end if;
  select coalesce(sum(amount), 0) into paid from public.expense_payments
  where expense_id = target_expense_id and voided_at is null;
  update public.expenses
  set status = case when paid >= net_payable and net_payable > 0 then 'paid' when paid > 0 then 'partially_paid'
                    when net_payable = 0 then 'paid' else 'approved' end
  where id = target_expense_id returning * into saved_row;
  return saved_row;
end;
$$;
revoke all on function public.refresh_expense_status(uuid) from public, anon, authenticated;

-- บันทึกค่าใช้จ่ายโรงงาน (ผู้บริหาร การเงิน ผู้จัดการโรงงาน)
--   lines = [{ "category_id": uuid, "description": "ค่าไฟเดือน พ.ย.", "quantity": 1, "unit": "เดือน", "unit_price": 48500,
--              "discount": 0, "vat_type": "7%", "withholding_form": null, "income_type": null, "withholding_rate": null }]
--   paid_on + payment_method = จ่ายแล้วทันที (จ่ายเต็มยอดจ่ายจริง) · ว่าง = ค้างจ่าย (เครดิต/วันครบกำหนด)
--   เกินวงเงิน (ตั้งค่า ค่าเริ่มต้น 5,000) → รอผู้จัดการ/ผู้บริหารอนุมัติ (จ่ายแล้วทันทีไม่ได้จนกว่าจะอนุมัติ)
create function public.record_expense(
  target_supplier_id uuid,
  expense_date date,
  lines jsonb,
  photo_paths text[],
  credit_days integer default 0,
  due_date date default null,
  description text default null,
  notes text default null,
  internal_note text default null,
  paid_on date default null,
  payment_method text default null,
  device text default null
)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
  approval_limit numeric;
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  if not public.has_position('executive', 'finance', 'factory_manager') then
    raise exception 'บันทึกค่าใช้จ่ายได้เฉพาะผู้บริหาร การเงิน หรือผู้จัดการโรงงาน' using errcode = 'insufficient_privilege';
  end if;
  if not exists (select 1 from public.suppliers where id = target_supplier_id) then
    raise exception 'เลือกผู้จำหน่าย/ผู้รับเงิน' using errcode = 'check_violation';
  end if;
  if expense_date is null then
    raise exception 'ใส่วันที่เอกสาร' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปใบเสร็จ/ใบกำกับอย่างน้อย 1 รูป (บังคับ)' using errcode = 'check_violation';
  end if;
  if coalesce(credit_days, 0) < 0 or credit_days > 999 then
    raise exception 'เครดิต (วัน) ต้องอยู่ระหว่าง 0-999' using errcode = 'check_violation';
  end if;
  if (paid_on is null) <> (nullif(payment_method, '') is null) then
    raise exception 'จ่ายแล้วต้องใส่ทั้งวันที่จ่ายและวิธีจ่าย' using errcode = 'check_violation';
  end if;
  insert into public.expenses (source, expense_date, supplier_id, description, credit_days, due_date,
                               subtotal, vat_amount, total_amount, net_payable, status, notes, internal_note, device, created_by)
  values ('manual', record_expense.expense_date, target_supplier_id, nullif(btrim(record_expense.description), ''),
          coalesce(record_expense.credit_days, 0),
          coalesce(record_expense.due_date, record_expense.expense_date + coalesce(record_expense.credit_days, 0)),
          0, 0, 0, 0, 'approved', nullif(btrim(notes), ''), nullif(btrim(internal_note), ''), clean_device, auth.uid())
  returning * into saved_row;
  if saved_row.due_date < saved_row.expense_date then
    raise exception 'วันครบกำหนดต้องไม่ก่อนวันที่เอกสาร' using errcode = 'check_violation';
  end if;
  -- เครดิตกับวันครบกำหนดต้องสัมพันธ์กัน (กติกา FlowAccount) → เก็บเครดิต = วันครบกำหนด − วันที่เอกสาร
  update public.expenses set credit_days = saved_row.due_date - saved_row.expense_date where id = saved_row.id;
  saved_row := public.save_expense_lines(saved_row.id, lines);
  select expense_approval_limit into approval_limit from public.accounting_settings limit 1;
  if saved_row.total_amount > coalesce(approval_limit, 5000) then
    if paid_on is not null then
      raise exception 'ยอดเกินวงเงิน % บาท ต้องรออนุมัติก่อนบันทึกจ่าย', coalesce(approval_limit, 5000) using errcode = 'check_violation';
    end if;
    update public.expenses set status = 'pending_approval' where id = saved_row.id returning * into saved_row;
  end if;
  perform public.attach_files('expense', saved_row.id, photo_paths, false, 'ใบเสร็จ/ใบกำกับ ' || saved_row.document_number);
  if paid_on is not null then
    insert into public.expense_payments (expense_id, paid_on, amount, payment_method, note, device, created_by)
    values (saved_row.id, paid_on, saved_row.net_payable, payment_method, 'จ่ายตอนบันทึก', clean_device, auth.uid());
    saved_row := public.refresh_expense_status(saved_row.id);
  end if;
  return saved_row;
end;
$$;

-- อนุมัติ/ไม่อนุมัติค่าใช้จ่ายที่เกินวงเงิน (ผู้จัดการ/ผู้บริหาร ไม่ใช่ของตัวเอง · ชื่อ เวลา อุปกรณ์)
create function public.decide_expense(target_expense_id uuid, approve boolean, note text default null, device text default null)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติค่าใช้จ่ายได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.id is null or saved_row.status <> 'pending_approval' then
    raise exception 'รายการนี้ไม่ได้รออนุมัติ' using errcode = 'check_violation';
  end if;
  if saved_row.created_by = auth.uid() then
    raise exception 'อนุมัติรายการของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve and nullif(btrim(note), '') is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  update public.expenses
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(decide_expense.device), ''), 300), decision_note = nullif(btrim(decide_expense.note), '')
  where id = target_expense_id returning * into saved_row;
  return saved_row;
end;
$$;

-- จ่าย Supplier 1 งวด (ผู้บริหาร/การเงิน) · รวมไม่เกินยอดจ่ายจริง
create function public.record_expense_payment(
  target_expense_id uuid,
  paid_on date,
  amount numeric,
  payment_method text,
  note text default null,
  device text default null
)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
  outstanding numeric;
begin
  perform public.require_billing_position();
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.id is null or saved_row.status not in ('approved', 'partially_paid') then
    raise exception 'รายการนี้ไม่ได้รอจ่าย' using errcode = 'check_violation';
  end if;
  if paid_on is null or amount is null or amount <= 0 then
    raise exception 'กรอกวันที่และยอดจ่าย' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีจ่าย' using errcode = 'check_violation';
  end if;
  select saved_row.net_payable - coalesce(sum(payment.amount), 0) into outstanding
  from public.expense_payments as payment where payment.expense_id = target_expense_id and payment.voided_at is null;
  if amount > outstanding then
    raise exception using errcode = 'check_violation',
      message = 'ยอดเกินยอดค้างจ่าย (' || trim(to_char(outstanding, 'FM999999990.00')) || ')';
  end if;
  insert into public.expense_payments (expense_id, paid_on, amount, payment_method, note, device, created_by)
  values (target_expense_id, record_expense_payment.paid_on, record_expense_payment.amount,
          record_expense_payment.payment_method, nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid());
  return public.refresh_expense_status(target_expense_id);
end;
$$;

create function public.void_expense_payment(target_payment_id uuid, reason text)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  payment public.expense_payments;
begin
  perform public.require_billing_position();
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิกงวด' using errcode = 'check_violation';
  end if;
  select * into payment from public.expense_payments where id = target_payment_id for update;
  if payment.id is null or payment.voided_at is not null then
    raise exception 'ไม่พบงวดนี้ หรือยกเลิกไปแล้ว' using errcode = 'check_violation';
  end if;
  update public.expense_payments set voided_at = now(), voided_by = auth.uid(), void_reason = btrim(reason)
  where id = target_payment_id;
  return public.refresh_expense_status(payment.expense_id);
end;
$$;

-- ยกเลิกค่าใช้จ่าย: ยังไม่มีงวดจ่าย + ยังไม่ส่งออก FlowAccount (ส่งแล้วต้องให้สำนักงานยกเลิกใน FlowAccount ก่อน)
create function public.cancel_expense(target_expense_id uuid, reason text)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.expenses;
begin
  select * into saved_row from public.expenses where id = target_expense_id for update;
  if saved_row.id is null or saved_row.status not in ('pending_approval', 'approved') then
    raise exception 'ยกเลิกได้เฉพาะรายการที่ยังไม่จ่าย (มีงวดจ่าย → ยกเลิกงวดก่อน)' using errcode = 'check_violation';
  end if;
  if not (public.can_see_billing() or saved_row.created_by = auth.uid()) then
    raise exception 'ยกเลิกได้เฉพาะผู้บันทึก ผู้บริหาร หรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
  if saved_row.flowaccount_export_id is not null then
    raise exception 'ส่งออก FlowAccount ไปแล้ว — ให้สำนักงานบัญชียกเลิกใน FlowAccount แล้วบันทึกปรับปรุง' using errcode = 'check_violation';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.expenses set status = 'cancelled', cancel_reason = btrim(reason), decided_at = now(), decided_by = auth.uid()
  where id = target_expense_id returning * into saved_row;
  return saved_row;
end;
$$;

-- บิลซื้ออัตโนมัติเมื่อปิดใบรับของ (ใช้ภายใน · trigger)
--   1 บรรทัดต่อ GR: "ซื้อวัตถุดิบ/บรรจุภัณฑ์ ตาม PO-2026-0003 (รับ GR-2026-0007) 4 รายการ" · จำนวน 1 · ราคา = Σ(รับจริง × ราคา PO)
--   VAT ตาม PO (7% / 0%) · เครดิต = เครดิตของ Supplier · ไม่มีราคาใน PO = ไม่สร้าง (การเงินบันทึกเอง)
create function public.create_purchase_expense(target_receipt_id uuid)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  receipt public.goods_receipts;
  purchase_order public.purchase_orders;
  amount numeric;
  item_count integer;
  missing_price integer;
  category uuid;
  credit integer;
  bill_date date;
  saved_row public.expenses;
begin
  select * into receipt from public.goods_receipts where id = target_receipt_id;
  if receipt.id is null or exists (select 1 from public.expenses where goods_receipt_id = target_receipt_id) then
    return null;
  end if;
  select * into purchase_order from public.purchase_orders where id = receipt.purchase_order_id;
  select coalesce(sum(movement.quantity * price.unit_price), 0), count(distinct lot.purchase_order_item_id),
         count(*) filter (where price.unit_price is null)
  into amount, item_count, missing_price
  from public.lots as lot
  join public.stock_movements as movement on movement.lot_id = lot.id and movement.movement_type = 'receive'
  left join public.purchase_order_item_prices as price on price.purchase_order_item_id = lot.purchase_order_item_id
  where lot.goods_receipt_id = target_receipt_id;
  if item_count = 0 or missing_price > 0 then
    return null;
  end if;
  select id into category from public.expense_categories where account_code = '51111.01' and is_active order by sort_order limit 1;
  if category is null then
    return null;
  end if;
  select coalesce(payment_terms_days, 0) into credit from public.suppliers where id = purchase_order.supplier_id;
  bill_date := (coalesce(receipt.closed_at, now()) at time zone 'Asia/Bangkok')::date;
  insert into public.expenses (source, purchase_order_id, goods_receipt_id, expense_date, supplier_id, description,
                               credit_days, due_date, subtotal, vat_amount, total_amount, net_payable, status, created_by)
  values ('purchase_order', purchase_order.id, receipt.id, bill_date, purchase_order.supplier_id,
          'บิลซื้อตาม ' || purchase_order.document_number || ' รับของ ' || receipt.document_number,
          credit, bill_date + credit, 0, 0, 0, 0, 'approved', auth.uid())
  returning * into saved_row;
  saved_row := public.save_expense_lines(saved_row.id, jsonb_build_array(jsonb_build_object(
    'category_id', category,
    'description', 'ซื้อวัตถุดิบ/บรรจุภัณฑ์ ตาม ' || purchase_order.document_number || ' (รับ ' || receipt.document_number || ') '
                   || item_count || ' รายการ',
    'quantity', 1, 'unit', 'บิล', 'unit_price', round(amount, 2),
    'vat_type', case when purchase_order.vat_percent = 0 then '0%' else '7%' end)));
  return saved_row;
end;
$$;
revoke all on function public.create_purchase_expense(uuid) from public, anon, authenticated;

create function public.goods_receipts_create_expense()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.create_purchase_expense(new.id);
  return null;
end;
$$;
revoke all on function public.goods_receipts_create_expense() from public, anon, authenticated;
create trigger goods_receipts_create_expense
  after update of status on public.goods_receipts
  for each row when (new.status = 'closed' and old.status is distinct from 'closed')
  execute function public.goods_receipts_create_expense();

-- ใบรับของที่ปิดไปแล้วก่อน migration นี้ → สร้างบิลซื้อย้อนหลัง (ค้างจ่ายตามเครดิต — การเงินบันทึกจ่ายที่จ่ายไปแล้ว)
select public.create_purchase_expense(id) from public.goods_receipts where status = 'closed' order by closed_at;

-- บันทึกว่าค่าใช้จ่ายชุดนี้ส่งออก FlowAccount แล้ว (ผู้บริหาร/การเงิน)
create function public.record_expense_export(
  expense_ids uuid[],
  file_name text,
  row_count integer,
  period_start date,
  period_end date,
  device text default null
)
returns public.flowaccount_exports
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_export public.flowaccount_exports;
begin
  perform public.require_billing_position();
  if coalesce(array_length(expense_ids, 1), 0) = 0 then
    raise exception 'ไม่มีรายการให้ส่งออก' using errcode = 'check_violation';
  end if;
  saved_export := public.record_flowaccount_export('expenses', file_name, row_count, '[]'::jsonb, period_start, period_end,
    array_length(expense_ids, 1) || ' เอกสาร', device);
  update public.expenses set flowaccount_export_id = saved_export.id
  where id = any (expense_ids) and status in ('approved', 'partially_paid', 'paid');
  return saved_export;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.record_expense(uuid, date, jsonb, text[], integer, date, text, text, text, date, text, text)',
    'public.decide_expense(uuid, boolean, text, text)',
    'public.record_expense_payment(uuid, date, numeric, text, text, text)',
    'public.void_expense_payment(uuid, text)',
    'public.cancel_expense(uuid, text)',
    'public.record_expense_export(uuid[], text, integer, date, date, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 4) Views
-- ---------------------------------------------------------------------
-- ผู้ติดต่อใน FlowAccount ของ Supplier: จับคู่ลูกค้าแล้ว = ใช้รหัส/ชื่อลูกค้า (รายเดียว "ผู้จำหน่ายและลูกค้า")
create view public.v_supplier_flowaccount_contacts
with (security_invoker = true)
as
select
  supplier.id as supplier_id,
  coalesce(customer.contact_code, supplier.contact_code) as contact_code,
  coalesce(customer.name, supplier.name) as contact_name,
  coalesce(customer.tax_id, supplier.tax_id) as tax_id,
  coalesce(customer.branch_code, supplier.branch_code) as branch_code,
  coalesce(nullif(btrim(coalesce(customer.billing_address, supplier.billing_address)), ''),
           coalesce(customer.address, supplier.address)) as billing_address,
  coalesce(customer.postal_code, supplier.postal_code) as postal_code,
  exists (
    select 1 from public.flowaccount_contact_exports as exported
    where (exported.contact_kind = 'supplier' and exported.contact_id = supplier.id)
       or (exported.contact_kind = 'customer' and exported.contact_id = supplier.same_as_customer_id)
  ) as exported_to_flowaccount
from public.suppliers as supplier
left join public.customers as customer on customer.id = supplier.same_as_customer_id;

-- ค่าใช้จ่าย + Supplier + จ่ายแล้ว/ค้าง + สถานะครบกำหนด
--   payable_state: pending_approval · overdue เกินกำหนด · due_soon ครบใน 7 วัน · open ค้างจ่าย · paid · rejected · cancelled
create view public.v_expenses
with (security_invoker = true)
as
with paid as (
  select expense_id, sum(amount) as paid_amount, max(paid_on) as last_paid_on, count(*) as payment_count
  from public.expense_payments where voided_at is null group by expense_id
)
select
  expense.*,
  supplier.name as supplier_name,
  contact.contact_code as flowaccount_contact_code,
  contact.contact_name as flowaccount_contact_name,
  purchase_order.document_number as purchase_order_number,
  receipt.document_number as goods_receipt_number,
  coalesce(paid.paid_amount, 0) as paid_amount,
  case when expense.status in ('rejected', 'cancelled') then 0
       else expense.net_payable - coalesce(paid.paid_amount, 0) end as outstanding_amount,
  paid.last_paid_on,
  coalesce(paid.payment_count, 0) as payment_count,
  expense.due_date - (now() at time zone 'Asia/Bangkok')::date as days_until_due,
  case
    when expense.status in ('paid', 'rejected', 'cancelled', 'pending_approval') then expense.status
    when expense.due_date < (now() at time zone 'Asia/Bangkok')::date then 'overdue'
    when expense.due_date <= (now() at time zone 'Asia/Bangkok')::date + 7 then 'due_soon'
    else 'open'
  end as payable_state,
  (select string_agg(distinct category.name, ', ') from public.expense_lines as line
   join public.expense_categories as category on category.id = line.category_id where line.expense_id = expense.id) as category_names,
  (select count(*) from public.attachments where entity_type = 'expense' and entity_id = expense.id) as photo_count,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as decided_by_name,
  export_row.created_at as exported_at
from public.expenses as expense
join public.suppliers as supplier on supplier.id = expense.supplier_id
join public.v_supplier_flowaccount_contacts as contact on contact.supplier_id = expense.supplier_id
left join public.purchase_orders as purchase_order on purchase_order.id = expense.purchase_order_id
left join public.goods_receipts as receipt on receipt.id = expense.goods_receipt_id
left join paid on paid.expense_id = expense.id
left join public.profiles as creator on creator.id = expense.created_by
left join public.profiles as decider on decider.id = expense.decided_by
left join public.flowaccount_exports as export_row on export_row.id = expense.flowaccount_export_id;
comment on view public.v_expenses is 'ค่าใช้จ่าย/บิลซื้อ + จ่ายแล้ว/ค้างจ่าย + สถานะครบกำหนด (RLS ตามตาราง expenses)';

create view public.v_expense_lines
with (security_invoker = true)
as
select line.*, category.name as category_name, account.code as account_code, account.name as account_name
from public.expense_lines as line
join public.expense_categories as category on category.id = line.category_id
join public.flowaccount_accounts as account on account.code = category.account_code;

create view public.v_expense_payments
with (security_invoker = true)
as
select payment.*, coalesce(nullif(recorder.nickname, ''), recorder.full_name) as recorded_by_name,
       coalesce(nullif(voider.nickname, ''), voider.full_name) as voided_by_name
from public.expense_payments as payment
left join public.profiles as recorder on recorder.id = payment.created_by
left join public.profiles as voider on voider.id = payment.voided_by;

-- อายุหนี้ Supplier (ค้างจ่าย ณ วันนี้) · ยังไม่ถึงกำหนด · เกิน 1-30 · 31-60 · 61-90 · เกิน 90 วัน
-- ตัวอย่าง: บิล 10,600 ครบกำหนด 40 วันก่อน → ช่อง 31-60
create view public.v_ap_aging
with (security_invoker = true)
as
select
  expense.supplier_id,
  max(expense.supplier_name) as supplier_name,
  max(expense.flowaccount_contact_code) as contact_code,
  count(*) as document_count,
  sum(expense.outstanding_amount) as outstanding_amount,
  sum(expense.outstanding_amount) filter (where expense.days_until_due >= 0) as not_due_amount,
  sum(expense.outstanding_amount) filter (where expense.days_until_due between -30 and -1) as overdue_1_30,
  sum(expense.outstanding_amount) filter (where expense.days_until_due between -60 and -31) as overdue_31_60,
  sum(expense.outstanding_amount) filter (where expense.days_until_due between -90 and -61) as overdue_61_90,
  sum(expense.outstanding_amount) filter (where expense.days_until_due < -90) as overdue_over_90,
  min(expense.due_date) as oldest_due_date
from public.v_expenses as expense
where expense.status in ('approved', 'partially_paid') and expense.outstanding_amount > 0
group by expense.supplier_id;

-- แถวส่งออกค่าใช้จ่าย (1 แถว = 1 บรรทัด) ตามแม่แบบ Template-Import-Expense.xlsx — ผู้บริหาร/การเงิน
--   เลขอ้างอิง: บิลซื้อจาก PO = เลขใบรับของ (GR) · บันทึกเอง = EXP · จ่ายครบแล้ว = วันที่จ่ายงวดสุดท้าย + วิธีจ่าย
create view public.v_expense_export_rows
with (security_invoker = true)
as
select
  expense.id as expense_id,
  expense.document_number,
  expense.status,
  expense.expense_date,
  expense.credit_days,
  expense.due_date,
  coalesce(expense.goods_receipt_number, expense.document_number) as reference,
  expense.description as document_description,
  line.line_number,
  line.description as line_description,
  line.account_code || ' / ' || line.account_name as account_label,
  line.quantity,
  line.unit,
  line.unit_price,
  line.discount,
  line.vat_type,
  expense.flowaccount_contact_code || ' / ' || expense.flowaccount_contact_name as supplier_label,
  contact.tax_id,
  contact.branch_code,
  contact.billing_address,
  contact.postal_code,
  contact.exported_to_flowaccount as supplier_exported,
  case when expense.status = 'paid' then expense.last_paid_on end as paid_on,
  case when expense.status = 'paid' then (
    select case last_payment.payment_method
             when 'transfer' then settings.channel_transfer when 'cash' then settings.channel_cash
             when 'cheque' then settings.channel_cheque else settings.channel_other end
    from public.expense_payments as last_payment, public.accounting_settings as settings
    where last_payment.expense_id = expense.id and last_payment.voided_at is null
    order by last_payment.paid_on desc, last_payment.created_at desc limit 1) end as payment_channel,
  line.withholding_form,
  line.income_type,
  line.income_type_description,
  line.withholding_rate,
  expense.notes,
  trim(concat_ws(' · ', 'ERP ' || expense.document_number, expense.internal_note,
    case when expense.status = 'partially_paid' then 'จ่ายแล้วบางส่วน ' || expense.paid_amount || ' บาท' end)) as internal_note,
  expense.flowaccount_export_id,
  expense.exported_at
from public.v_expenses as expense
join public.v_expense_lines as line on line.expense_id = expense.id
join public.v_supplier_flowaccount_contacts as contact on contact.supplier_id = expense.supplier_id
where expense.status in ('approved', 'partially_paid', 'paid') and public.can_see_billing();
comment on view public.v_expense_export_rows is 'แถวส่งออกค่าใช้จ่ายให้ FlowAccount (ตามแม่แบบ) — เฉพาะผู้บริหาร/การเงิน';

revoke all on public.v_supplier_flowaccount_contacts, public.v_expenses, public.v_expense_lines, public.v_expense_payments,
  public.v_ap_aging, public.v_expense_export_rows from anon, public;
grant select on public.v_supplier_flowaccount_contacts, public.v_expenses, public.v_expense_lines, public.v_expense_payments,
  public.v_ap_aging, public.v_expense_export_rows to authenticated;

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
  ('202612081000', 'expenses_payables')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612081000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
