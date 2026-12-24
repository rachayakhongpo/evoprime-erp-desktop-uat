create or replace function public.save_employee_assessment_response(
  target_employee uuid, answers jsonb, strengths_note text, support_note text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  is_self boolean := actor = target_employee;
  keys text[] := case when is_self
    then array['accuracy','deadline','discipline','confidentiality','problem_solving']
    else array['clarity','handoff','cooperation','ownership','attitude'] end;
  period date := date_trunc('month', now() at time zone 'Asia/Bangkok')::date;
begin
  if actor is null or not public.is_active_staff() then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์ส่งแบบประเมิน' using errcode = 'insufficient_privilege';
  end if;
  if target_employee is null or (not is_self and not exists (
    select 1 from public.profiles p where p.id = target_employee
      and p.is_active and p.position_code <> 'developer'
  )) then
    raise exception 'เลือกบัญชีพนักงานที่เปิดใช้งาน';
  end if;
  if jsonb_typeof(answers) is distinct from 'object' then
    raise exception 'รูปแบบข้อมูลการประเมินไม่ถูกต้อง' using errcode = 'invalid_parameter_value';
  end if;
  if not (answers ?& keys) or answers - keys <> '{}'::jsonb or exists (
    select 1 from jsonb_each(answers) as item
    where item.value not in ('1'::jsonb, '2'::jsonb, '3'::jsonb, '4'::jsonb, '5'::jsonb)
  ) then
    raise exception 'กรุณาตรวจคำตอบให้ครบทุกเกณฑ์' using errcode = 'invalid_parameter_value';
  end if;
  insert into public.employee_assessment_responses
    (reviewer_id, subject_id, period_start, criteria, strengths, support_needed)
  values
    (actor, target_employee, period, answers, nullif(btrim(strengths_note), ''), nullif(btrim(support_note), ''))
  on conflict (reviewer_id, subject_id, period_start) do update
  set criteria = excluded.criteria, strengths = excluded.strengths,
      support_needed = excluded.support_needed, updated_at = now();
end;
$$;
revoke all on function public.save_employee_assessment_response(uuid,jsonb,text,text) from public, anon;
grant execute on function public.save_employee_assessment_response(uuid,jsonb,text,text) to authenticated;

-- Correct installment labels on databases that already ran suite 26.
create or replace function public.create_advance_invoice(
  target_po_id uuid,
  invoice_type text,
  vat_percent numeric default 7,
  invoiced_on date default null,
  due_date date default null,
  amount numeric default null,
  notes text default null
)
returns public.invoices
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.invoices;
  customer_po public.customer_purchase_orders;
  terms public.customer_po_payment_terms;
  order_subtotal numeric;
  percent numeric;
  goods numeric;
  balance record;
  invoice_date date := coalesce(invoiced_on, (now() at time zone 'Asia/Bangkok')::date);
  label text;
begin
  perform public.require_billing_position();
  if coalesce(invoice_type, '') not in ('deposit', 'pre_delivery') then
    raise exception 'ชนิดงวดไม่ถูกต้อง (มัดจำ / งวดก่อนส่ง)' using errcode = 'check_violation';
  end if;
  if coalesce(vat_percent, -1) not in (0, 7) then
    raise exception 'VAT ต้องเป็น 7%% หรือ 0%%' using errcode = 'check_violation';
  end if;
  select * into customer_po from public.customer_purchase_orders where id = target_po_id for update;
  if customer_po.id is null or customer_po.status <> 'open' then
    raise exception 'ออกใบแจ้งหนี้งวดได้เฉพาะ PO ลูกค้าที่ยังเปิดอยู่' using errcode = 'check_violation';
  end if;
  select * into terms from public.customer_po_payment_terms where customer_po_id = target_po_id;
  order_subtotal := public.customer_po_order_subtotal(target_po_id);
  if order_subtotal is null then
    raise exception 'ยังมีรายการใน PO ที่ไม่มีราคา — ใส่ราคาที่หน้า PO ลูกค้าก่อน' using errcode = 'check_violation';
  end if;
  percent := case when invoice_type = 'deposit' then coalesce(terms.deposit_percent, 0) else coalesce(terms.pre_delivery_percent, 0) end;
  goods := coalesce(round(amount, 2), round(order_subtotal * percent / 100, 2));
  if goods is null or goods <= 0 then
    raise exception 'PO นี้ไม่มี%ตามเงื่อนไข — ตั้งเงื่อนไขชำระ หรือใส่ยอดเอง',
      case when invoice_type = 'deposit' then 'มัดจำ' else 'งวดก่อนส่ง' end using errcode = 'check_violation';
  end if;
  select * into balance from public.customer_po_advance_balance(target_po_id);
  if balance.advance_invoiced + goods > order_subtotal then
    raise exception 'ยอดงวดรวมเกินยอด PO (%)', trim(to_char(order_subtotal, 'FM999,999,990.00')) using errcode = 'check_violation';
  end if;
  if due_date is not null and due_date < invoice_date then
    raise exception 'วันครบกำหนดต้องไม่ก่อนวันออกใบแจ้งหนี้' using errcode = 'check_violation';
  end if;
  label := case when invoice_type = 'deposit' then 'เงินมัดจำ' else 'งวดก่อนส่งสินค้า' end
    || case when amount is null then ' ' || trim_scale(percent)::text || '%' else '' end
    || ' ตาม ' || customer_po.document_number
    || coalesce(' (PO ลูกค้า ' || nullif(btrim(customer_po.customer_reference), '') || ')', '');
  insert into public.invoices (customer_id, customer_po_id, invoice_type, invoiced_on, credit_days, due_date, vat_percent,
                               goods_amount, advance_deduction, subtotal, vat_amount, total_amount, notes)
  values (customer_po.customer_id, target_po_id, create_advance_invoice.invoice_type, invoice_date,
          coalesce(create_advance_invoice.due_date, invoice_date) - invoice_date, coalesce(create_advance_invoice.due_date, invoice_date),
          create_advance_invoice.vat_percent, goods, 0, goods, round(goods * create_advance_invoice.vat_percent / 100, 2),
          goods + round(goods * create_advance_invoice.vat_percent / 100, 2), nullif(btrim(create_advance_invoice.notes), ''))
  returning * into saved;
  insert into public.invoice_items (invoice_id, line_type, description, customer_po_id, amount, sort_order)
  values (saved.id, 'installment', label, target_po_id, goods, 10);
  return saved;
end;
$$;

notify pgrst, 'reload schema';
