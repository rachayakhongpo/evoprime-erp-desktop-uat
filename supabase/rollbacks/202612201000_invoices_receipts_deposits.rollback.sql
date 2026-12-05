-- ถอย migration 39 (ชุด 26): มัดจำ/งวดชำระ + ใบแจ้งหนี้ IV / ใบเสร็จ RC + คำตอบ PR #32
-- คำเตือน:
--   - ใบแจ้งหนี้ (IV) · ใบเสร็จ (RC) · การหักมัดจำ · เงื่อนไขชำระต่อ PO · ใบวางบิลที่รวมใบแจ้งหนี้ (ลิงก์) หายทั้งหมด
--     → ส่งออก/สำรองจาก Drive ก่อน (ไฟล์สำรองรายเดือนมีทุกตาราง) · ใบวางบิลแบบใหม่ยังอยู่แต่ไม่มีรายการ/ยอดรับ
--   - ใบส่งของที่ออกใบแจ้งหนี้ไปแล้ว กลับไป "รอวางบิล" (ระวังวางบิลซ้ำ)
--   - ช่องงวดก่อนส่ง % ของลูกค้า และตั้งค่า "มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต" หาย
--   - ใบเสนอราคา: วางแผนกลับมาเห็นราคา (แบบชุด 25) · รายการที่ยังไม่มีราคา → ใส่ราคาตกลง (หรือ 0) ให้
--   - งาน R&D ที่เปิดกลับแล้วยังอยู่ในสถานะปัจจุบัน · ประวัติการเปิดกลับหาย (ยังอยู่ใน audit log)
--   - กฎแจ้งเตือน LINE "มัดจำเข้าครบ": ปิดไว้ (ไม่ลบ ถ้ามีประวัติแจ้งเตือนแล้ว)
begin;
-- รายงาน/Dashboard/สรุป LINE กลับแบบเดิม
CREATE OR REPLACE FUNCTION public.dashboard_finance(period_start date, period_end date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION public.dashboard_overview(period_start date, period_end date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION public.line_daily_sections(target_date date)
 RETURNS TABLE(event_type text, label text, item_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION public.finance_sku_margins(period_start date, period_end date)
 RETURNS TABLE(sku_id uuid, sku_code text, sku_name text, units_sold numeric, sales_amount numeric, average_price numeric, cost_per_unit numeric, cost_amount numeric, units_without_cost numeric, gross_profit numeric, margin_percent numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.has_position('executive') then
    raise exception 'ต้นทุนจริงและกำไรขั้นต้นดูได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  return query
  with order_costs as (
    select cost.production_order_id, sum(cost.total_cost) / nullif(sum(cost.produced_units), 0) as unit_cost
    from public.v_batch_actual_costs as cost where cost.produced_units > 0
    group by cost.production_order_id
  ),
  lines as (
    select item.sku_id, item.base_units, item.amount, order_costs.unit_cost
    from public.billing_note_items as item
    join public.billing_notes as note on note.id = item.billing_note_id
    join public.delivery_note_items as delivery_item on delivery_item.id = item.delivery_note_item_id
    join public.lots as lot on lot.id = delivery_item.lot_id
    left join order_costs on order_costs.production_order_id = lot.production_order_id
    where note.status <> 'cancelled' and note.billed_on between period_start and period_end
  ),
  totals as (
    select lines.sku_id,
           sum(lines.base_units)::numeric as units,
           sum(lines.amount) as sales,
           sum(lines.base_units * lines.unit_cost) as cost,
           sum(lines.base_units) filter (where lines.unit_cost is null)::numeric as missing_units,
           sum(lines.base_units) filter (where lines.unit_cost is not null)::numeric as costed_units,
           sum(lines.amount) filter (where lines.unit_cost is not null) as costed_sales
    from lines group by lines.sku_id
  )
  select totals.sku_id, sku.code, sku.name, totals.units, round(totals.sales, 2),
         round(totals.sales / nullif(totals.units, 0), 4),
         round(totals.cost / nullif(totals.costed_units, 0), 4),
         round(coalesce(totals.cost, 0), 2),
         coalesce(totals.missing_units, 0),
         round(coalesce(totals.costed_sales, 0) - coalesce(totals.cost, 0), 2),
         round((coalesce(totals.costed_sales, 0) - coalesce(totals.cost, 0)) / nullif(totals.costed_sales, 0) * 100, 2)
  from totals join public.skus as sku on sku.id = totals.sku_id
  order by totals.sales desc;
end;
$function$;

CREATE OR REPLACE FUNCTION public.opening_balance_report(as_of date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  cutoff timestamptz := ((as_of + 1)::timestamp at time zone 'Asia/Bangkok');
  receivables jsonb;
  payables jsonb;
  stock jsonb;
begin
  perform public.require_billing_position();
  if as_of is null then
    raise exception 'เลือกวันที่' using errcode = 'check_violation';
  end if;
  select coalesce(jsonb_agg(row_data order by row_data ->> 'customer_name', row_data ->> 'document_number'), '[]'::jsonb)
  into receivables
  from (
    select jsonb_build_object(
      'document_number', note.document_number, 'customer_name', customer.name, 'contact_code', customer.contact_code,
      'billed_on', note.billed_on, 'due_date', note.due_date, 'total_amount', note.total_amount,
      'settled_amount', coalesce(settled.amount, 0),
      'outstanding_amount', note.total_amount - coalesce(settled.amount, 0)) as row_data
    from public.billing_notes as note
    join public.customers as customer on customer.id = note.customer_id
    left join lateral (
      select sum(payment.amount + payment.withholding_amount) as amount from public.billing_payments as payment
      where payment.billing_note_id = note.id and payment.paid_on <= as_of
        and (payment.voided_at is null or payment.voided_at >= cutoff)
    ) as settled on true
    where note.billed_on <= as_of and (note.status <> 'cancelled' or note.cancelled_at >= cutoff)
      and note.total_amount - coalesce(settled.amount, 0) > 0
  ) as rows;
  select coalesce(jsonb_agg(row_data order by row_data ->> 'supplier_name', row_data ->> 'document_number'), '[]'::jsonb)
  into payables
  from (
    select jsonb_build_object(
      'document_number', coalesce(receipt.document_number, expense.document_number), 'supplier_name', supplier.name,
      'contact_code', supplier.contact_code, 'expense_date', expense.expense_date, 'due_date', expense.due_date,
      'net_payable', expense.net_payable, 'paid_amount', coalesce(paid.amount, 0),
      'outstanding_amount', expense.net_payable - coalesce(paid.amount, 0)) as row_data
    from public.expenses as expense
    join public.suppliers as supplier on supplier.id = expense.supplier_id
    left join public.goods_receipts as receipt on receipt.id = expense.goods_receipt_id
    left join lateral (
      select sum(payment.amount) as amount from public.expense_payments as payment
      where payment.expense_id = expense.id and payment.paid_on <= as_of
        and (payment.voided_at is null or payment.voided_at >= cutoff)
    ) as paid on true
    where expense.expense_date <= as_of and expense.status in ('approved', 'partially_paid', 'paid')
      and expense.net_payable - coalesce(paid.amount, 0) > 0
  ) as rows;
  if public.has_position('executive') then
    with balances as (
      select movement.lot_id,
             sum(case when movement.to_location_id is not null then movement.quantity else 0 end)
             - sum(case when movement.from_location_id is not null then movement.quantity else 0 end) as quantity
      from public.stock_movements as movement
      where movement.created_at < cutoff
      group by movement.lot_id
    ),
    fg_costs as (
      select cost.production_order_id, sum(cost.total_cost) / nullif(sum(cost.produced_units), 0) as unit_cost
      from public.v_batch_actual_costs as cost where cost.produced_units > 0
      group by cost.production_order_id
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'lot_kind', lot.lot_kind, 'lot_number', lot.lot_number,
      'item_code', coalesce(material.code, sku.code), 'item_name', coalesce(secret.name, sku.name),
      'unit', coalesce(material.stock_unit, 'ซอง'), 'quantity', round(balances.quantity, 4),
      'unit_cost', round(coalesce(material_cost.unit_cost, fg_costs.unit_cost), 4),
      'value', round(balances.quantity * coalesce(material_cost.unit_cost, fg_costs.unit_cost), 2))
      order by lot.lot_kind desc, coalesce(material.code, sku.code), lot.lot_number), '[]'::jsonb)
    into stock
    from balances
    join public.lots as lot on lot.id = balances.lot_id
    left join public.materials as material on material.id = lot.material_id
    left join public.material_secrets as secret on secret.material_id = lot.material_id
    left join public.skus as sku on sku.id = lot.sku_id
    left join public.v_lot_unit_costs as material_cost on material_cost.lot_id = lot.id
    left join fg_costs on fg_costs.production_order_id = lot.production_order_id and lot.lot_kind = 'fg'
    where balances.quantity > 0.00005;
  end if;
  return jsonb_build_object('as_of', as_of, 'receivables', receivables, 'payables', payables,
                            'stock', stock, 'stock_visible', public.has_position('executive'));
end;
$function$;

drop view if exists public.v_sales_export_rows;
drop view if exists public.v_customer_balances;
drop view if exists public.v_receivable_documents;
drop view if exists public.v_customer_po_balances;
drop view if exists public.v_deposit_holds;
drop view if exists public.v_billing_note_invoices;
drop view if exists public.v_receipt_allocations;
drop view if exists public.v_receipts;
drop view if exists public.v_invoice_advance_deductions;
drop view if exists public.v_invoice_items;
drop view if exists public.v_invoices;
drop view if exists public.v_billing_notes;
drop view if exists public.v_quotations;

-- view เดิม (ใบวางบิล · ส่งออกรายการขาย · เงินเข้า-ออก · ใบเสนอราคา)
create view public.v_quotations
with (security_invoker = true)
as
select
  quotation.*,
  public.quotation_effective_status(quotation.status, quotation.valid_until) as effective_status,
  customer.name as customer_name,
  customer.contact_code as customer_code,
  coalesce(customer.legal_name, customer.name) as customer_legal_name,
  coalesce(customer.billing_address, customer.address) as customer_address,
  customer.tax_id as customer_tax_id,
  customer.branch_name as customer_branch_name,
  customer.contact_name as customer_contact_name,
  customer.phone as customer_phone,
  customer_po.document_number as customer_po_number,
  totals.item_count,
  totals.subtotal,
  round(totals.subtotal * quotation.vat_percent / 100, 2) as vat_amount,
  totals.subtotal + round(totals.subtotal * quotation.vat_percent / 100, 2) as total_amount,
  totals.below_agreed_count,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as price_decided_by_name
from public.quotations as quotation
join public.customers as customer on customer.id = quotation.customer_id
left join public.customer_purchase_orders as customer_po on customer_po.id = quotation.customer_po_id
left join public.profiles as creator on creator.id = quotation.created_by
left join public.profiles as decider on decider.id = quotation.price_decided_by
cross join lateral (
  select count(*) as item_count,
         coalesce(round(sum(item.base_units * item.unit_price), 2), 0) as subtotal,
         count(*) filter (where item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) as below_agreed_count
  from public.quotation_items as item
  where item.quotation_id = quotation.id
) as totals;

create view public.v_billing_notes
with (security_invoker = true)
as
with settled as (
  select billing_note_id, sum(amount) as received_amount, sum(withholding_amount) as withheld_amount,
         count(*) as payment_count, max(paid_on) as last_paid_on
  from public.billing_payments where voided_at is null
  group by billing_note_id
)
select
  -- คอลัมน์ตามแบบก่อนชุด 26 (ไม่ใช้ note.* เพราะจะได้ flowaccount_export_id เพิ่ม)
  note.id, note.document_number, note.customer_id, note.billed_on, note.credit_days, note.due_date, note.vat_percent,
  note.subtotal, note.vat_amount, note.total_amount, note.status, note.paid_on, note.paid_amount, note.payment_method,
  note.payment_note, note.paid_recorded_at, note.paid_recorded_by, note.notes, note.cancel_reason, note.cancelled_at,
  note.cancelled_by, note.created_at, note.created_by, note.updated_at, note.updated_by,
  customer.name as customer_name,
  customer.address as customer_address,
  customer.tax_id as customer_tax_id,
  note.due_date - (now() at time zone 'Asia/Bangkok')::date as days_until_due,
  case
    when note.status = 'paid' then 'paid'
    when note.status = 'cancelled' then 'cancelled'
    when note.due_date < (now() at time zone 'Asia/Bangkok')::date then 'overdue'
    when note.due_date <= (now() at time zone 'Asia/Bangkok')::date + 7 then 'due_soon'
    when note.status = 'partially_paid' then 'partially_paid'
    else 'billed'
  end as payment_state,
  (select string_agg(distinct delivery.document_number, ', ')
   from public.billing_note_items as item join public.delivery_notes as delivery on delivery.id = item.delivery_note_id
   where item.billing_note_id = note.id) as delivery_note_numbers,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as paid_recorded_by_name,
  coalesce(settled.received_amount, 0) as received_amount,
  coalesce(settled.withheld_amount, 0) as withheld_amount,
  case when note.status = 'cancelled' then 0
       else note.total_amount - coalesce(settled.received_amount, 0) - coalesce(settled.withheld_amount, 0) end as outstanding_amount,
  coalesce(settled.payment_count, 0) as payment_count,
  settled.last_paid_on
from public.billing_notes as note
join public.customers as customer on customer.id = note.customer_id
left join public.profiles as creator on creator.id = note.created_by
left join public.profiles as receiver on receiver.id = note.paid_recorded_by
left join settled on settled.billing_note_id = note.id
where public.can_see_billing();

create view public.v_sales_export_rows
with (security_invoker = true)
as
select
  note.id as billing_note_id,
  note.document_number,
  note.status,
  note.billed_on,
  note.vat_percent,
  note.document_number as reference,
  'ใบส่งของ ' || note.delivery_note_numbers as document_description,
  row_number() over (partition by note.id order by item.delivery_note_number, item.sku_code, item.lot_number) as line_number,
  item.sku_code,
  item.sku_name,
  (select level_row.unit_name from public.sku_packaging_levels as level_row
   where level_row.sku_id = item.sku_id and level_row.level = 1) as unit_name,
  'Lot ' || item.lot_number || ' · ' || item.delivery_note_number as line_description,
  item.base_units as quantity,
  item.unit_price,
  item.amount,
  customer.contact_code as customer_code,
  customer.name as customer_name,
  customer.tax_id,
  coalesce(nullif(btrim(customer.billing_address), ''), customer.address) as billing_address,
  customer.branch_code,
  exists (select 1 from public.flowaccount_contact_exports as exported
          where exported.contact_kind = 'customer' and exported.contact_id = customer.id) as customer_exported,
  case when note.status = 'paid' then note.last_paid_on end as paid_on,
  case when note.status = 'paid' then (
    select case last_payment.payment_method
             when 'transfer' then settings.channel_transfer when 'cash' then settings.channel_cash
             when 'cheque' then settings.channel_cheque else settings.channel_other end
    from public.billing_payments as last_payment, public.accounting_settings as settings
    where last_payment.billing_note_id = note.id and last_payment.voided_at is null
    order by last_payment.paid_on desc, last_payment.created_at desc limit 1) end as payment_channel,
  note.notes,
  trim(concat_ws(' · ', 'ERP ' || note.document_number,
    case when note.withheld_amount > 0 then 'ลูกค้าหัก ณ ที่จ่าย ' || note.withheld_amount || ' บาท' end,
    case when note.status = 'partially_paid' then 'รับแล้วบางส่วน ' || note.received_amount || ' บาท' end)) as internal_note,
  raw_note.flowaccount_export_id,
  export_row.created_at as exported_at
from public.v_billing_notes as note
join public.billing_notes as raw_note on raw_note.id = note.id
join public.v_billing_note_items as item on item.billing_note_id = note.id
join public.customers as customer on customer.id = note.customer_id
left join public.flowaccount_exports as export_row on export_row.id = raw_note.flowaccount_export_id
where note.status <> 'cancelled' and public.can_see_billing();

create or replace view public.v_cash_movements
with (security_invoker = true)
as
select
  payment.id, 'in'::text as direction, payment.paid_on, payment.amount, payment.withholding_amount,
  payment.payment_method, payment.note, note.id as document_id, note.document_number,
  customer.contact_code as party_code, customer.name as party_name, payment.created_at
from public.billing_payments as payment
join public.billing_notes as note on note.id = payment.billing_note_id
join public.customers as customer on customer.id = note.customer_id
where payment.voided_at is null and public.can_see_billing()
union all
select
  payment.id, 'out', payment.paid_on, payment.amount, 0,
  payment.payment_method, payment.note, expense.id, expense.document_number,
  supplier.contact_code, supplier.name, payment.created_at
from public.expense_payments as payment
join public.expenses as expense on expense.id = payment.expense_id
join public.suppliers as supplier on supplier.id = expense.supplier_id
where payment.voided_at is null and public.can_see_billing();
revoke all on public.v_billing_notes, public.v_sales_export_rows, public.v_cash_movements, public.v_quotations from anon, public;
grant select on public.v_billing_notes, public.v_sales_export_rows, public.v_cash_movements, public.v_quotations to authenticated;

-- ปิดเดือนกลับแบบเดิม (ไฟล์ขาย = ใบวางบิลเท่านั้น)
create or replace function public.close_accounting_period(
  target_month date,
  files jsonb,
  expense_ids uuid[] default '{}',
  billing_note_ids uuid[] default '{}',
  device text default null
)
returns public.accounting_periods
language plpgsql
security definer
set search_path = ''
as $$
declare
  month_start date := date_trunc('month', target_month)::date;
  month_end date := (date_trunc('month', target_month) + interval '1 month - 1 day')::date;
  folder text := 'FlowAccount/' || to_char(date_trunc('month', target_month), 'YYYY-MM') || '/';
  saved_period public.accounting_periods;
  file_row jsonb;
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  perform public.require_billing_position();
  if month_start is null or month_start >= date_trunc('month', (now() at time zone 'Asia/Bangkok'))::date then
    raise exception 'ปิดได้เฉพาะเดือนที่ผ่านไปแล้ว' using errcode = 'check_violation';
  end if;
  if public.is_month_locked(month_start) then
    raise exception 'เดือน % ปิดไปแล้ว', to_char(month_start, 'MM/YYYY') using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.expenses where status = 'pending_approval' and expense_date between month_start and month_end) then
    raise exception 'มีค่าใช้จ่ายรออนุมัติในเดือนนี้ — อนุมัติ/ไม่อนุมัติให้ครบก่อนปิดเดือน' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(files) is distinct from 'array' or jsonb_array_length(files) = 0 then
    raise exception 'ไม่มีไฟล์ของเดือนนี้' using errcode = 'check_violation';
  end if;
  for file_row in select * from jsonb_array_elements(files) loop
    if coalesce(file_row ->> 'storage_path', '') not like folder || '%' then
      raise exception 'ไฟล์ต้องอยู่ในโฟลเดอร์ %', folder using errcode = 'check_violation';
    end if;
  end loop;
  if coalesce(array_length(expense_ids, 1), 0) > 0 then
    perform public.record_expense_export(expense_ids, 'FlowAccount-Expenses-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.expense_lines where expense_id = any (expense_ids)), month_start, month_end, clean_device);
  end if;
  if coalesce(array_length(billing_note_ids, 1), 0) > 0 then
    perform public.record_sales_export(billing_note_ids, 'FlowAccount-Sales-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.billing_note_items where billing_note_id = any (billing_note_ids)),
      month_start, month_end, clean_device);
  end if;
  insert into public.accounting_periods (period_month, status, close_count, closed_at, closed_by, close_device, created_by)
  values (month_start, 'closed', 1, now(), auth.uid(), clean_device, auth.uid())
  on conflict (period_month) do update
    set status = 'closed', close_count = public.accounting_periods.close_count + 1, closed_at = now(),
        closed_by = auth.uid(), close_device = clean_device
  returning * into saved_period;
  insert into public.accounting_period_files (accounting_period_id, close_round, file_kind, file_name, storage_path, row_count, created_by)
  select saved_period.id, saved_period.close_count, item ->> 'file_kind', item ->> 'file_name', item ->> 'storage_path',
         coalesce((item ->> 'row_count')::integer, 0), auth.uid()
  from jsonb_array_elements(files) as item;
  return saved_period;
end;
$$;

-- ฟังก์ชันใบแจ้งหนี้/ใบเสร็จ
drop function if exists public.record_sales_export_documents(uuid[], text, integer, date, date, text);
drop function if exists public.receivable_due_dates();
drop function if exists public.customer_po_deposit_state(uuid);
drop function if exists public.void_receipt(uuid, text);
drop function if exists public.record_receipt(uuid, date, text, jsonb, text, text);
drop function if exists public.create_billing_note_from_invoices(uuid, uuid[], date, text);
drop function if exists public.cancel_invoice(uuid, text);
drop function if exists public.create_delivery_invoice(uuid, uuid[], numeric, date, jsonb, text);
drop function if exists public.create_advance_invoice(uuid, text, numeric, date, date, numeric, text);
drop function if exists public.set_customer_po_payment_terms(uuid, numeric, numeric, integer, text);

-- ฟังก์ชันเดิมกลับเป็นแบบก่อนชุด 26 (ต้องทำก่อนลบตาราง เพราะอ้างตารางใหม่)
CREATE OR REPLACE FUNCTION public.delivery_note_billed(target_note_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.billing_note_items as item
    join public.billing_notes as note on note.id = item.billing_note_id and note.status <> 'cancelled'
    where item.delivery_note_id = target_note_id)
$function$;

CREATE OR REPLACE FUNCTION public.try_close_customer_po(target_po_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if target_po_id is null
     or not exists (select 1 from public.customer_purchase_orders where id = target_po_id and status = 'open')
     or exists (
       select 1 from public.customer_po_items as item
       where item.customer_po_id = target_po_id
         and item.ordered_base_units > coalesce((
           select sum(note_item.base_units) from public.delivery_note_items as note_item
           join public.delivery_notes as note on note.id = note_item.delivery_note_id
             and note.status in ('released', 'in_transit', 'delivered')
           where note_item.customer_po_item_id = item.id), 0))
     or exists (
       select 1 from public.delivery_notes as note
       where note.status in ('released', 'in_transit', 'delivered')
         and (note.customer_po_id = target_po_id or exists (
               select 1 from public.delivery_note_items as note_item
               join public.customer_po_items as item on item.id = note_item.customer_po_item_id
               where note_item.delivery_note_id = note.id and item.customer_po_id = target_po_id))
         and not exists (
           select 1 from public.billing_note_items as bill_item
           join public.billing_notes as bill on bill.id = bill_item.billing_note_id and bill.status = 'paid'
           where bill_item.delivery_note_id = note.id)) then
    return false;
  end if;
  perform set_config('erp.customer_po_transition', 'auto', true);
  update public.customer_purchase_orders set status = 'completed' where id = target_po_id and status = 'open';
  perform set_config('erp.customer_po_transition', '', true);
  insert into public.customer_po_events (customer_po_id, event_type, from_status, to_status, note, created_by)
  values (target_po_id, 'auto_completed', 'open', 'completed', 'ส่งครบ + รับเงินครบ (อัตโนมัติ)', auth.uid());
  return true;
end;
$function$;

CREATE OR REPLACE FUNCTION public.refresh_billing_note_status(target_note_id uuid)
 RETURNS billing_notes
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  saved_note public.billing_notes;
  settled numeric;
  last_payment public.billing_payments;
begin
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.status = 'cancelled' then
    return saved_note;
  end if;
  select coalesce(sum(amount + withholding_amount), 0) into settled
  from public.billing_payments where billing_note_id = target_note_id and voided_at is null;
  select * into last_payment from public.billing_payments
  where billing_note_id = target_note_id and voided_at is null order by paid_on desc, created_at desc limit 1;
  update public.billing_notes
  set status = case when settled >= total_amount and settled > 0 then 'paid'
                    when settled > 0 then 'partially_paid' else 'billed' end,
      paid_on = case when settled >= total_amount and settled > 0 then last_payment.paid_on end,
      paid_amount = case when settled >= total_amount and settled > 0 then settled end,
      payment_method = case when settled >= total_amount and settled > 0 then last_payment.payment_method end,
      paid_recorded_at = case when settled >= total_amount and settled > 0 then last_payment.created_at end,
      paid_recorded_by = case when settled >= total_amount and settled > 0 then last_payment.created_by end
  where id = target_note_id
  returning * into saved_note;
  return saved_note;
end;
$function$;

CREATE OR REPLACE FUNCTION public.record_billing_payment(target_note_id uuid, paid_on date, paid_amount numeric, payment_method text, note text DEFAULT NULL::text, withholding_amount numeric DEFAULT 0, device text DEFAULT NULL::text)
 RETURNS billing_notes
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  saved_note public.billing_notes;
  outstanding numeric;
  withheld numeric := coalesce(withholding_amount, 0);
begin
  perform public.require_billing_position();
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status not in ('billed', 'partially_paid') then
    raise exception 'ใบวางบิลนี้ไม่ได้รอรับเงิน' using errcode = 'check_violation';
  end if;
  if paid_on is null or paid_amount is null or paid_amount < 0 or withheld < 0 or paid_amount + withheld <= 0 then
    raise exception 'กรอกวันที่และยอดรับเงิน' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีรับเงิน' using errcode = 'check_violation';
  end if;
  if withheld > 0 and nullif(btrim(note), '') is null then
    raise exception 'มีหัก ณ ที่จ่าย — ใส่หมายเหตุ (เช่น เลขหนังสือรับรอง 3%%)' using errcode = 'check_violation';
  end if;
  select saved_note.total_amount - coalesce(sum(payment.amount + payment.withholding_amount), 0) into outstanding
  from public.billing_payments as payment where payment.billing_note_id = target_note_id and payment.voided_at is null;
  if paid_amount + withheld > outstanding then
    raise exception using errcode = 'check_violation',
      message = 'ยอดเกินยอดคงเหลือ (' || trim(to_char(outstanding, 'FM999999990.00')) || ')';
  end if;
  insert into public.billing_payments (billing_note_id, paid_on, amount, withholding_amount, payment_method, note, device, created_by)
  values (target_note_id, record_billing_payment.paid_on, paid_amount, withheld, record_billing_payment.payment_method,
          nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid());
  return public.refresh_billing_note_status(target_note_id);
end;
$function$;

drop function if exists public.delivery_note_settled(uuid);
drop function if exists public.refresh_invoice_status(uuid);
drop function if exists public.customer_po_advance_balance(uuid, uuid);
drop function if exists public.invoice_settled_amount(uuid);
drop function if exists public.customer_po_order_subtotal(uuid);

drop table if exists public.billing_note_invoices;
drop table if exists public.receipt_allocations;
drop table if exists public.receipts;
drop table if exists public.invoice_advance_deductions;
drop table if exists public.invoice_items;
drop table if exists public.invoices;
drop function if exists public.lock_closed_month_invoices();
drop function if exists public.lock_closed_month_receipts();
drop trigger if exists customer_purchase_orders_default_payment_terms on public.customer_purchase_orders;
drop function if exists public.customer_po_default_payment_terms();
drop table if exists public.customer_po_payment_terms;
alter table public.accounting_settings drop column if exists deposit_hold_enabled;
alter table public.customer_finance_terms drop constraint if exists customer_finance_terms_advance_total_check;
alter table public.customer_finance_terms drop column if exists pre_delivery_percent;
delete from public.document_number_counters where document_type_code in ('invoice', 'receipt');
delete from public.document_types where code in ('invoice', 'receipt');
delete from public.notification_rule_groups where event_type = 'customer_deposit_received';
update public.notification_rules set is_enabled = false where event_type = 'customer_deposit_received';
delete from public.notification_rules as rule
where rule.event_type = 'customer_deposit_received'
  and not exists (select 1 from public.notifications as notification where notification.event_type = rule.event_type);

-- R&D: ประวัติเปิดกลับ
drop function if exists public.reopen_rd_project(uuid, text, text);
drop table if exists public.rd_project_reopenings;

-- ใบเสนอราคา: กลับเป็นแบบชุด 25 (วางแผนเห็นราคา)
drop function if exists public.quotation_item_lines(uuid);
drop function if exists public.quotation_item_summary(uuid);
update public.quotation_items set unit_price = coalesce(agreed_unit_price, 0) where unit_price is null;
alter table public.quotation_items alter column unit_price set not null;
drop policy quotation_items_select on public.quotation_items;
create policy quotation_items_select on public.quotation_items for select to authenticated
  using (public.can_see_billing() or public.has_position('planner'));

create or replace function public.save_quotation(
  target_quotation_id uuid,
  customer_id uuid,
  valid_until date,
  items jsonb,
  requested_delivery_date date default null,
  vat_percent numeric default 7,
  payment_terms text default null,
  notes text default null
)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  item jsonb;
  position_number integer := 0;
  units_per_level numeric;
  sku_customer uuid;
begin
  -- ร่าง: ผู้บริหาร/การเงิน + วางแผน (คำตอบ PR #31 ข้อ 1) · ส่ง/ยืนยัน/อนุมัติ ยังเฉพาะผู้บริหาร/การเงิน
  perform public.require_quotation_draft_position();
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มรายการอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.customers where id = save_quotation.customer_id and is_active) then
    raise exception 'เลือกลูกค้า' using errcode = 'check_violation';
  end if;
  if valid_until is null or valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'วันยืนราคาต้องไม่ก่อนวันนี้' using errcode = 'check_violation';
  end if;
  if target_quotation_id is null then
    insert into public.quotations (customer_id, valid_until, requested_delivery_date, vat_percent, payment_terms, notes)
    values (save_quotation.customer_id, save_quotation.valid_until, save_quotation.requested_delivery_date,
            coalesce(save_quotation.vat_percent, 7), nullif(btrim(save_quotation.payment_terms), ''),
            nullif(btrim(save_quotation.notes), ''))
    returning * into saved;
  else
    select * into saved from public.quotations where id = target_quotation_id for update;
    if saved.id is null or saved.status <> 'draft' then
      raise exception 'แก้ได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
    end if;
    update public.quotations
    set customer_id = save_quotation.customer_id, valid_until = save_quotation.valid_until,
        requested_delivery_date = save_quotation.requested_delivery_date,
        vat_percent = coalesce(save_quotation.vat_percent, 7),
        payment_terms = nullif(btrim(save_quotation.payment_terms), ''), notes = nullif(btrim(save_quotation.notes), ''),
        -- แก้ราคาหลังอนุมัติ = ต้องอนุมัติใหม่
        price_approval_status = 'not_required', price_decided_at = null, price_decided_by = null,
        price_decision_device = null, price_decision_note = null
    where id = saved.id
    returning * into saved;
    delete from public.quotation_items where quotation_id = saved.id;
  end if;

  for item in select value from jsonb_array_elements(items) loop
    position_number := position_number + 1;
    select sku.customer_id into sku_customer from public.skus as sku where sku.id = (item ->> 'sku_id')::uuid and sku.is_active;
    if not found then
      raise exception 'รายการที่ %: เลือก SKU', position_number using errcode = 'check_violation';
    end if;
    if coalesce((item ->> 'quantity')::numeric, 0) <= 0 or (item ->> 'quantity')::numeric <> trunc((item ->> 'quantity')::numeric) then
      raise exception 'รายการที่ %: จำนวนต้องเป็นจำนวนเต็มมากกว่า 0', position_number using errcode = 'check_violation';
    end if;
    if nullif(item ->> 'unit_price', '') is null or (item ->> 'unit_price')::numeric < 0 then
      raise exception 'รายการที่ %: กรอกราคาต่อซอง', position_number using errcode = 'check_violation';
    end if;
    units_per_level := public.sku_base_units_per_level((item ->> 'sku_id')::uuid, coalesce((item ->> 'packaging_level')::smallint, 1::smallint));
    if units_per_level is null then
      raise exception 'รายการที่ %: SKU ยังตั้งหน่วยบรรจุไม่ครบชั้นที่เลือก', position_number using errcode = 'check_violation';
    end if;
    insert into public.quotation_items (quotation_id, sku_id, quantity, packaging_level, base_units, unit_price,
                                        agreed_unit_price, requested_delivery_date, sort_order, notes)
    values (saved.id, (item ->> 'sku_id')::uuid, (item ->> 'quantity')::integer,
            coalesce((item ->> 'packaging_level')::smallint, 1::smallint),
            (item ->> 'quantity')::integer * units_per_level, round((item ->> 'unit_price')::numeric, 4),
            public.sku_agreed_price_per_base_unit((item ->> 'sku_id')::uuid),
            nullif(item ->> 'requested_delivery_date', '')::date, position_number * 10, nullif(btrim(item ->> 'notes'), ''));
  end loop;
  return saved;
end;
$$;

create or replace function public.send_quotation(target_quotation_id uuid, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  needs_approval boolean;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' then
    raise exception 'ส่งได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'เลยวันยืนราคาแล้ว — แก้วันยืนราคาก่อนส่ง' using errcode = 'check_violation';
  end if;
  select exists (
    select 1 from public.quotation_items as item
    where item.quotation_id = saved.id and (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price)
  ) into needs_approval;
  if needs_approval and saved.price_approval_status <> 'approved' then
    if public.has_position('executive') then
      update public.quotations
      set price_approval_status = 'approved', price_decided_at = now(), price_decided_by = auth.uid(),
          price_decision_device = left(nullif(btrim(device), ''), 300), price_decision_note = 'ผู้บริหารส่งเอง'
      where id = saved.id;
    else
      update public.quotations set price_approval_status = 'pending' where id = saved.id returning * into saved;
      -- LINE กลุ่มผู้บริหาร (คำตอบ PR #31 ข้อ 5) · ไม่มียอดเงินในข้อความ
      perform public.enqueue_notification('quotation_price_approval', saved.document_number, '#/quotations/' || saved.id,
        'ใบเสนอราคารออนุมัติราคา · ' || (select name from public.customers where id = saved.customer_id));
      return saved;   -- รอผู้บริหารอนุมัติราคา (ยังเป็นร่าง)
    end if;
  end if;
  update public.quotations
  set status = 'sent', sent_at = now(), sent_by = auth.uid(),
      price_approval_status = case when needs_approval then 'approved' else 'not_required' end
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

create or replace function public.quotation_sku_prices()
returns table (sku_id uuid, agreed_unit_price numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.require_quotation_draft_position();
  return query
  select sku.id, public.sku_agreed_price_per_base_unit(sku.id) from public.skus as sku where sku.is_active;
end;
$$;

delete from supabase_migrations.schema_migrations where version = '202612201000';
commit;
