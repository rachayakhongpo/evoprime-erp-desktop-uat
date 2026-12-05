-- =====================================================================
-- ถอยกลับ Migration 40 (ชุด 27): ตำแหน่งบัญชี 3 ระดับ + อนุมัติจ่าย + ล็อกเริ่มผลิต + เปิด PO กลับเมื่อยกเลิกใบเสร็จ + ค้นหา IV/RC
-- ผลกระทบ:
--   - พนักงานตำแหน่ง "หัวหน้าบัญชี" กลับเป็น "การเงิน/บัญชี" (code finance) — บัญชีผู้ใช้ไม่หาย
--   - ข้อมูลอนุมัติจ่าย (ผู้อนุมัติ เวลา อุปกรณ์) ของบิลค่าใช้จ่ายหาย (ยังอยู่ใน audit_log)
--   - แท็กที่ติดบนใบแจ้งหนี้/ใบเสร็จถูกลบ (ตารางแท็กชุด 17 ไม่รู้จักเอกสารสองชนิดนี้)
--   - PO ที่ถูกเปิดกลับอัตโนมัติแล้ว ยังเปิดอยู่ (ประวัติใน customer_po_events)
--   - กลุ่ม LINE "ERP-บัญชี" ถูกลบ (ถ้ามีประวัติแจ้งเตือนแล้ว เก็บกลุ่มไว้แต่ไม่มีกติกาใดส่งเข้า)
--   - ใบเสนอราคา: การเงินกลับมาทำ/ส่งได้เหมือนชุด 26
-- =====================================================================

-- ใบเสนอราคา: กลับแบบชุด 26 (การเงินทำ/ส่งได้)
CREATE OR REPLACE FUNCTION public.require_quotation_position()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
begin
  if not public.can_see_billing() then
    raise exception 'ใบเสนอราคาทำได้เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
end;
$$;
CREATE OR REPLACE FUNCTION public.require_quotation_draft_position()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
begin
  if not (public.can_see_billing() or public.has_position('planner')) then
    raise exception 'ทำร่างใบเสนอราคาได้เฉพาะผู้บริหาร การเงิน หรือวางแผน' using errcode = 'insufficient_privilege';
  end if;
end;
$$;
CREATE OR REPLACE FUNCTION public.quotation_item_lines(target_quotation_id uuid)
 RETURNS TABLE(id uuid, quotation_id uuid, sku_id uuid, sku_code text, sku_name text, quantity integer, packaging_level smallint, packaging_unit_name text, base_units integer, requested_delivery_date date, sort_order smallint, notes text, price_missing boolean, unit_price numeric, agreed_unit_price numeric, line_amount numeric, unit_price_per_level numeric, needs_price_approval boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  show_price boolean := public.can_see_billing();
begin
  perform public.require_quotation_draft_position();
  return query
  select item.id, item.quotation_id, item.sku_id, sku.code, sku.name, item.quantity, item.packaging_level,
         level.unit_name, item.base_units, item.requested_delivery_date, item.sort_order, item.notes,
         item.unit_price is null,
         case when show_price then item.unit_price end,
         case when show_price then item.agreed_unit_price end,
         case when show_price then round(item.base_units * item.unit_price, 2) end,
         case when show_price then round(item.unit_price * item.base_units / item.quantity, 4) end,
         case when show_price then (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) end
  from public.quotation_items as item
  join public.skus as sku on sku.id = item.sku_id
  left join public.sku_packaging_levels as level on level.sku_id = item.sku_id and level.level = item.packaging_level
  where item.quotation_id = target_quotation_id
  order by item.sort_order;
end;
$$;

-- LINE รออนุมัติจ่าย / ไม่อนุมัติจ่าย + กลุ่มบัญชี (กลุ่มที่ผูก LINE แล้วจะถูกลบ — ผูกใหม่ได้หลังรันชุด 27 อีกครั้ง)
drop trigger if exists expenses_notify_payment_approval_insert on public.expenses;
drop trigger if exists expenses_notify_payment_approval_update on public.expenses;
drop function if exists public.notify_expense_payment_approval();
delete from public.notification_rule_groups
where event_type in ('expense_payment_approval', 'expense_payment_approval_executive', 'expense_payment_rejected');
update public.notification_rules set is_enabled = false
where event_type in ('expense_payment_approval', 'expense_payment_approval_executive', 'expense_payment_rejected');
delete from public.notification_rules as rule
where rule.event_type in ('expense_payment_approval', 'expense_payment_approval_executive', 'expense_payment_rejected')
  and not exists (select 1 from public.notifications where notifications.event_type = rule.event_type);
delete from public.notification_rule_groups
where line_group_id in (select id from public.line_groups where code = 'accounting');
delete from public.line_groups as line_group
where line_group.code = 'accounting'
  and not exists (select 1 from public.notifications where notifications.target_group_id = line_group.id);
drop function if exists public.resubmit_expense_payment(uuid, text);
drop function if exists public.reject_expense_payment(uuid, text, text);

-- ค้นหา/แท็ก
delete from public.document_tags where entity_type in ('invoice', 'receipt');
CREATE OR REPLACE FUNCTION public.global_search(search_text text)
 RETURNS TABLE(entity_type text, entity_id uuid, title text, subtitle text, link text, match_rank integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $$
declare
  query text := btrim(coalesce(search_text, ''));
  pattern text;
begin
  if length(query) < 2 then
    return;
  end if;
  if left(query, 1) = '#' then
    return query
      select tag_row.entity_type, tag_row.entity_id, described.title, described.subtitle, described.link, 0
      from public.document_tags as tag_row
      cross join lateral public.describe_entity(tag_row.entity_type, tag_row.entity_id) as described
      where lower(tag_row.tag) = lower(btrim(substr(query, 2)))
      order by tag_row.created_at desc
      limit 50;
    return;
  end if;
  pattern := '%' || replace(replace(replace(query, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  return query
  with candidates (entity_type, entity_id, matched) as (
    (select 'production_order', id, document_number from public.production_orders where document_number ilike pattern limit 8)
    union all (select 'customer_po', id, coalesce(document_number || ' ' || customer_reference, document_number) from public.customer_purchase_orders
               where document_number ilike pattern or customer_reference ilike pattern limit 8)
    union all (select 'purchase_request', id, document_number from public.purchase_requests where document_number ilike pattern limit 8)
    union all (select 'purchase_order', id, document_number from public.purchase_orders where document_number ilike pattern limit 8)
    union all (select 'requisition', id, document_number from public.material_requisitions where document_number ilike pattern limit 8)
    union all (select 'batch', id, batch_number from public.production_batches where batch_number ilike pattern limit 8)
    union all (select 'goods_receipt', id, document_number from public.goods_receipts where document_number ilike pattern limit 8)
    union all (select 'non_po_receipt', id, document_number from public.non_po_receipts where document_number ilike pattern limit 8)
    union all (select 'delivery_note', id, document_number from public.delivery_notes where document_number ilike pattern limit 8)
    union all (select 'billing_note', id, document_number from public.billing_notes where document_number ilike pattern limit 8)
    union all (select 'expense', id, document_number from public.expenses where document_number ilike pattern limit 8)
    union all (select 'lot', id, lot_number from public.lots where lot_number ilike pattern or supplier_lot_number ilike pattern limit 8)
    union all (select 'customer', id, name from public.customers where name ilike pattern or contact_code ilike pattern limit 8)
    union all (select 'sku', id, code from public.skus where code ilike pattern or name ilike pattern limit 8)
    union all (select 'material', material.id, material.code from public.materials as material
               left join public.material_secrets as secret on secret.material_id = material.id
               where material.code ilike pattern or secret.name ilike pattern limit 8)
    union all (select 'supplier', id, name from public.suppliers where name ilike pattern or contact_code ilike pattern limit 8)
  )
  select candidate.entity_type, candidate.entity_id, described.title, described.subtitle, described.link,
         case when lower(candidate.matched) = lower(query) then 0
              when candidate.matched ilike replace(replace(replace(query, '\', '\\'), '%', '\%'), '_', '\_') || '%' then 1
              else 2 end as match_rank
  from candidates as candidate
  cross join lateral public.describe_entity(candidate.entity_type, candidate.entity_id) as described
  order by 6, 3
  limit 50;
end;
$$

;

CREATE OR REPLACE FUNCTION public.describe_entity(entity_type text, entity_id uuid)
 RETURNS TABLE(title text, subtitle text, link text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $$
begin
  case entity_type
    when 'production_order' then
      return query select record.document_number, concat_ws(' · ', 'ใบสั่งผลิต', sku.code || ' ' || sku.name, record.status),
                          '#/production-orders/' || record.id
        from public.production_orders as record left join public.skus as sku on sku.id = record.sku_id where record.id = entity_id;
    when 'customer_po' then
      return query select record.document_number, concat_ws(' · ', 'PO ลูกค้า', customer.name, record.customer_reference),
                          '#/customer-pos/' || record.id
        from public.customer_purchase_orders as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'purchase_request' then
      return query select record.document_number, concat_ws(' · ', 'ใบขอซื้อ', record.status), '#/purchasing/requests/' || record.id
        from public.purchase_requests as record where record.id = entity_id;
    when 'purchase_order' then
      return query select record.document_number, concat_ws(' · ', 'PO ซื้อ', supplier.name, record.status), '#/purchasing/orders/' || record.id
        from public.purchase_orders as record left join public.suppliers as supplier on supplier.id = record.supplier_id
        where record.id = entity_id;
    when 'requisition' then
      return query select record.document_number, concat_ws(' · ', 'ใบเบิก', record.status), '#/requisitions/' || record.id
        from public.material_requisitions as record where record.id = entity_id;
    when 'batch' then
      return query select record.batch_number, concat_ws(' · ', 'Batch', record.status), '#/batches/' || record.id
        from public.production_batches as record where record.id = entity_id;
    when 'goods_receipt' then
      return query select record.document_number, concat_ws(' · ', 'ใบรับของ', purchase_order.document_number, record.status),
                          '#/purchasing/orders/' || record.purchase_order_id
        from public.goods_receipts as record left join public.purchase_orders as purchase_order on purchase_order.id = record.purchase_order_id
        where record.id = entity_id;
    when 'non_po_receipt' then
      return query select record.document_number, concat_ws(' · ', 'รับเข้าไม่มี PO', record.status), '#/warehouse/non-po/' || record.id
        from public.non_po_receipts as record where record.id = entity_id;
    when 'delivery_note' then
      return query select record.document_number, concat_ws(' · ', 'ใบส่งของ', customer.name, record.status), '#/shipping/' || record.id
        from public.delivery_notes as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'billing_note' then
      return query select record.document_number, concat_ws(' · ', 'ใบวางบิล', customer.name, record.status), '#/billing/' || record.id
        from public.billing_notes as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'expense' then
      return query select record.document_number, concat_ws(' · ', 'ค่าใช้จ่าย', supplier.name, record.status), '#/expenses/' || record.id
        from public.expenses as record left join public.suppliers as supplier on supplier.id = record.supplier_id
        where record.id = entity_id;
    when 'lot' then
      return query select record.lot_number,
                          concat_ws(' · ', case record.lot_kind when 'fg' then 'Lot FG' else 'Lot วัตถุดิบ' end,
                                    coalesce(material.code || coalesce(' ' || secret.name, ''), sku.code || ' ' || sku.name), record.status),
                          '#/stock/lots/' || record.id
        from public.lots as record
        left join public.materials as material on material.id = record.material_id
        left join public.material_secrets as secret on secret.material_id = record.material_id
        left join public.skus as sku on sku.id = record.sku_id
        where record.id = entity_id;
    when 'customer' then
      return query select record.name, concat_ws(' · ', 'ลูกค้า', record.contact_code), '#/settings/data/customers/' || record.id
        from public.customers as record where record.id = entity_id;
    when 'sku' then
      return query select record.code || ' ' || record.name, 'SKU', '#/settings/data/skus/' || record.id
        from public.skus as record where record.id = entity_id;
    when 'material' then
      return query select record.code || coalesce(' ' || secret.name, ''), 'สาร/วัสดุ', '#/settings/data/materials/' || record.id
        from public.materials as record left join public.material_secrets as secret on secret.material_id = record.id
        where record.id = entity_id;
    when 'supplier' then
      return query select record.name, concat_ws(' · ', 'Supplier', record.contact_code), '#/settings/data/suppliers/' || record.id
        from public.suppliers as record where record.id = entity_id;
    else
      return;
  end case;
end;
$$

;

CREATE OR REPLACE FUNCTION public.entity_table(entity_type text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $$
  select case entity_type
    when 'production_order' then 'production_orders'
    when 'customer_po' then 'customer_purchase_orders'
    when 'purchase_request' then 'purchase_requests'
    when 'purchase_order' then 'purchase_orders'
    when 'requisition' then 'material_requisitions'
    when 'batch' then 'production_batches'
    when 'goods_receipt' then 'goods_receipts'
    when 'non_po_receipt' then 'non_po_receipts'
    when 'delivery_note' then 'delivery_notes'
    when 'billing_note' then 'billing_notes'
    when 'expense' then 'expenses'
    when 'lot' then 'lots'
    when 'customer' then 'customers'
    when 'sku' then 'skus'
    when 'material' then 'materials'
    when 'supplier' then 'suppliers'
  end
$$

;

-- ยกเลิกใบเสร็จ: ไม่เปิด PO กลับ (แบบชุด 26)
CREATE OR REPLACE FUNCTION public.void_receipt(target_receipt_id uuid, reason text)
 RETURNS public.receipts
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  saved public.receipts;
begin
  perform public.require_billing_position();
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิกใบเสร็จ' using errcode = 'check_violation';
  end if;
  select * into saved from public.receipts where id = target_receipt_id for update;
  if saved.id is null or saved.voided_at is not null then
    raise exception 'ไม่พบใบเสร็จ หรือยกเลิกไปแล้ว' using errcode = 'check_violation';
  end if;
  update public.receipts set voided_at = now(), voided_by = auth.uid(), void_reason = btrim(reason)
  where id = target_receipt_id returning * into saved;
  perform public.refresh_invoice_status(allocation_row.invoice_id)
  from public.receipt_allocations as allocation_row where allocation_row.receipt_id = saved.id;
  return saved;
end;
$$

;

delete from public.notification_rule_groups where event_type = 'customer_po_reopened_receipt_void';
update public.notification_rules set is_enabled = false where event_type = 'customer_po_reopened_receipt_void';
delete from public.notification_rules as rule
where rule.event_type = 'customer_po_reopened_receipt_void'
  and not exists (select 1 from public.notifications as notification where notification.event_type = rule.event_type);

-- ล็อกเริ่มผลิต
drop trigger if exists production_orders_deposit_lock on public.production_orders;
drop function if exists public.guard_production_deposit_lock();

-- ปิดเดือน / บันทึกค่าใช้จ่าย / บันทึกจ่าย: กลับแบบชุด 26 (การเงินทำได้ ไม่มีขั้นอนุมัติจ่าย)
CREATE OR REPLACE FUNCTION public.close_accounting_period(target_month date, files jsonb, expense_ids uuid[] DEFAULT '{}'::uuid[], billing_note_ids uuid[] DEFAULT '{}'::uuid[], device text DEFAULT NULL::text)
 RETURNS public.accounting_periods
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  month_start date := date_trunc('month', target_month)::date;
  month_end date := (date_trunc('month', target_month) + interval '1 month - 1 day')::date;
  folder text := 'FlowAccount/' || to_char(date_trunc('month', target_month), 'YYYY-MM') || '/';
  saved_period public.accounting_periods;
  file_row jsonb;
  clean_device text := left(nullif(btrim(device), ''), 300);
  document_ids uuid[] := array_remove(coalesce(billing_note_ids, '{}'), null);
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
  if coalesce(array_length(document_ids, 1), 0) > 0 then
    perform public.record_sales_export_documents(document_ids, 'FlowAccount-Sales-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.billing_note_items where billing_note_id = any (document_ids))
        + (select count(*)::integer from public.invoice_items where invoice_id = any (document_ids)),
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
$$

;

CREATE OR REPLACE FUNCTION public.record_expense(target_supplier_id uuid, expense_date date, lines jsonb, photo_paths text[], credit_days integer DEFAULT 0, due_date date DEFAULT NULL::date, description text DEFAULT NULL::text, notes text DEFAULT NULL::text, internal_note text DEFAULT NULL::text, paid_on date DEFAULT NULL::date, payment_method text DEFAULT NULL::text, device text DEFAULT NULL::text)
 RETURNS public.expenses
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
$$

;

CREATE OR REPLACE FUNCTION public.record_expense_payment(target_expense_id uuid, paid_on date, amount numeric, payment_method text, note text DEFAULT NULL::text, device text DEFAULT NULL::text)
 RETURNS public.expenses
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
$$

;

-- อนุมัติจ่าย
drop trigger if exists expenses_reset_payment_approval on public.expenses;
drop function if exists public.reset_payment_approval_on_increase();
drop function if exists public.approve_expense_payment(uuid, text, text);
drop function if exists public.payment_approval_error(public.expenses);
drop function if exists public.can_approve_payment(numeric);
-- v_expenses มีคอลัมน์อนุมัติจ่าย → ลบแล้วสร้างใหม่แบบเดิม (พร้อมวิวที่อ้างถึง)
drop view if exists public.v_expense_export_rows;
drop view if exists public.v_ap_aging;
drop view if exists public.v_expenses;
alter table public.expenses
  drop column if exists payment_approved_at,
  drop column if exists payment_approved_by,
  drop column if exists payment_approval_device,
  drop column if exists payment_approval_note,
  drop column if exists payment_rejected_at,
  drop column if exists payment_rejected_by,
  drop column if exists payment_rejection_reason,
  drop column if exists payment_rejection_device;
create view public.v_expenses with (security_invoker = true) as
 WITH paid AS (
         SELECT expense_payments.expense_id,
            sum(expense_payments.amount) AS paid_amount,
            max(expense_payments.paid_on) AS last_paid_on,
            count(*) AS payment_count
           FROM expense_payments
          WHERE (expense_payments.voided_at IS NULL)
          GROUP BY expense_payments.expense_id
        )
 SELECT expense.id,
    expense.document_number,
    expense.source,
    expense.purchase_order_id,
    expense.goods_receipt_id,
    expense.expense_date,
    expense.supplier_id,
    expense.description,
    expense.credit_days,
    expense.due_date,
    expense.subtotal,
    expense.vat_amount,
    expense.total_amount,
    expense.withholding_amount,
    expense.net_payable,
    expense.status,
    expense.notes,
    expense.internal_note,
    expense.decided_at,
    expense.decided_by,
    expense.decision_device,
    expense.decision_note,
    expense.cancel_reason,
    expense.flowaccount_export_id,
    expense.device,
    expense.created_at,
    expense.created_by,
    expense.updated_at,
    expense.updated_by,
    supplier.name AS supplier_name,
    contact.contact_code AS flowaccount_contact_code,
    contact.contact_name AS flowaccount_contact_name,
    purchase_order.document_number AS purchase_order_number,
    receipt.document_number AS goods_receipt_number,
    COALESCE(paid.paid_amount, (0)::numeric) AS paid_amount,
        CASE
            WHEN (expense.status = ANY (ARRAY['rejected'::text, 'cancelled'::text])) THEN (0)::numeric
            ELSE (expense.net_payable - COALESCE(paid.paid_amount, (0)::numeric))
        END AS outstanding_amount,
    paid.last_paid_on,
    COALESCE(paid.payment_count, (0)::bigint) AS payment_count,
    (expense.due_date - ((now() AT TIME ZONE 'Asia/Bangkok'::text))::date) AS days_until_due,
        CASE
            WHEN (expense.status = ANY (ARRAY['paid'::text, 'rejected'::text, 'cancelled'::text, 'pending_approval'::text])) THEN expense.status
            WHEN (expense.due_date < ((now() AT TIME ZONE 'Asia/Bangkok'::text))::date) THEN 'overdue'::text
            WHEN (expense.due_date <= (((now() AT TIME ZONE 'Asia/Bangkok'::text))::date + 7)) THEN 'due_soon'::text
            ELSE 'open'::text
        END AS payable_state,
    ( SELECT string_agg(DISTINCT category.name, ', '::text) AS string_agg
           FROM (expense_lines line
             JOIN expense_categories category ON ((category.id = line.category_id)))
          WHERE (line.expense_id = expense.id)) AS category_names,
    ( SELECT count(*) AS count
           FROM attachments
          WHERE ((attachments.entity_type = 'expense'::text) AND (attachments.entity_id = expense.id))) AS photo_count,
    COALESCE(NULLIF(creator.nickname, ''::text), creator.full_name) AS created_by_name,
    COALESCE(NULLIF(decider.nickname, ''::text), decider.full_name) AS decided_by_name,
    export_row.created_at AS exported_at
   FROM ((((((((expenses expense
     JOIN suppliers supplier ON ((supplier.id = expense.supplier_id)))
     JOIN v_supplier_flowaccount_contacts contact ON ((contact.supplier_id = expense.supplier_id)))
     LEFT JOIN purchase_orders purchase_order ON ((purchase_order.id = expense.purchase_order_id)))
     LEFT JOIN goods_receipts receipt ON ((receipt.id = expense.goods_receipt_id)))
     LEFT JOIN paid ON ((paid.expense_id = expense.id)))
     LEFT JOIN profiles creator ON ((creator.id = expense.created_by)))
     LEFT JOIN profiles decider ON ((decider.id = expense.decided_by)))
     LEFT JOIN flowaccount_exports export_row ON ((export_row.id = expense.flowaccount_export_id)));
create view public.v_ap_aging with (security_invoker = true) as
 SELECT supplier_id,
    max(supplier_name) AS supplier_name,
    max(flowaccount_contact_code) AS contact_code,
    count(*) AS document_count,
    sum(outstanding_amount) AS outstanding_amount,
    sum(outstanding_amount) FILTER (WHERE (days_until_due >= 0)) AS not_due_amount,
    sum(outstanding_amount) FILTER (WHERE ((days_until_due >= '-30'::integer) AND (days_until_due <= '-1'::integer))) AS overdue_1_30,
    sum(outstanding_amount) FILTER (WHERE ((days_until_due >= '-60'::integer) AND (days_until_due <= '-31'::integer))) AS overdue_31_60,
    sum(outstanding_amount) FILTER (WHERE ((days_until_due >= '-90'::integer) AND (days_until_due <= '-61'::integer))) AS overdue_61_90,
    sum(outstanding_amount) FILTER (WHERE (days_until_due < '-90'::integer)) AS overdue_over_90,
    min(due_date) AS oldest_due_date
   FROM v_expenses expense
  WHERE ((status = ANY (ARRAY['approved'::text, 'partially_paid'::text])) AND (outstanding_amount > (0)::numeric))
  GROUP BY supplier_id;
create view public.v_expense_export_rows with (security_invoker = true) as
 SELECT expense.id AS expense_id,
    expense.document_number,
    expense.status,
    expense.expense_date,
    expense.credit_days,
    expense.due_date,
    COALESCE(expense.goods_receipt_number, expense.document_number) AS reference,
    expense.description AS document_description,
    line.line_number,
    line.description AS line_description,
    ((line.account_code || ' / '::text) || line.account_name) AS account_label,
    line.quantity,
    line.unit,
    line.unit_price,
    line.discount,
    line.vat_type,
    ((expense.flowaccount_contact_code || ' / '::text) || expense.flowaccount_contact_name) AS supplier_label,
    contact.tax_id,
    contact.branch_code,
    contact.billing_address,
    contact.postal_code,
    contact.exported_to_flowaccount AS supplier_exported,
        CASE
            WHEN (expense.status = 'paid'::text) THEN expense.last_paid_on
            ELSE NULL::date
        END AS paid_on,
        CASE
            WHEN (expense.status = 'paid'::text) THEN ( SELECT
                    CASE last_payment.payment_method
                        WHEN 'transfer'::text THEN settings.channel_transfer
                        WHEN 'cash'::text THEN settings.channel_cash
                        WHEN 'cheque'::text THEN settings.channel_cheque
                        ELSE settings.channel_other
                    END AS channel_other
               FROM expense_payments last_payment,
                accounting_settings settings
              WHERE ((last_payment.expense_id = expense.id) AND (last_payment.voided_at IS NULL))
              ORDER BY last_payment.paid_on DESC, last_payment.created_at DESC
             LIMIT 1)
            ELSE NULL::text
        END AS payment_channel,
    line.withholding_form,
    line.income_type,
    line.income_type_description,
    line.withholding_rate,
    expense.notes,
    TRIM(BOTH FROM concat_ws(' · '::text, ('ERP '::text || expense.document_number), expense.internal_note,
        CASE
            WHEN (expense.status = 'partially_paid'::text) THEN (('จ่ายแล้วบางส่วน '::text || expense.paid_amount) || ' บาท'::text)
            ELSE NULL::text
        END)) AS internal_note,
    expense.flowaccount_export_id,
    expense.exported_at
   FROM ((v_expenses expense
     JOIN v_expense_lines line ON ((line.expense_id = expense.id)))
     JOIN v_supplier_flowaccount_contacts contact ON ((contact.supplier_id = expense.supplier_id)))
  WHERE ((expense.status = ANY (ARRAY['approved'::text, 'partially_paid'::text, 'paid'::text])) AND can_see_billing());
grant select on public.v_expenses, public.v_ap_aging, public.v_expense_export_rows to authenticated;

alter table public.accounting_settings
  drop column if exists payment_approval_limit,
  drop column if exists deposit_production_lock_enabled;
drop policy accounting_settings_update on public.accounting_settings;
create policy accounting_settings_update on public.accounting_settings for update to authenticated
  using (public.can_see_billing()) with check (public.can_see_billing());

-- ลูกค้า/Supplier: กลับแบบชุด 15
drop policy customers_insert on public.customers;
drop policy customers_update on public.customers;
create policy customers_insert on public.customers for insert to authenticated
  with check (public.has_position('executive', 'planner', 'finance'));
create policy customers_update on public.customers for update to authenticated
  using (public.has_position('executive', 'planner', 'finance'))
  with check (public.has_position('executive', 'planner', 'finance'));
drop policy suppliers_select on public.suppliers;
drop policy suppliers_insert on public.suppliers;
drop policy suppliers_update on public.suppliers;
create policy suppliers_select on public.suppliers for select to authenticated
  using (public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'planner', 'factory_manager', 'finance'));
create policy suppliers_insert on public.suppliers for insert to authenticated
  with check (public.has_position('executive', 'purchasing', 'finance')
              or (public.has_position('factory_manager') and supplier_kind = 'general_payee'));
create policy suppliers_update on public.suppliers for update to authenticated
  using (public.has_position('executive', 'purchasing', 'finance')
         or (public.has_position('factory_manager') and supplier_kind = 'general_payee'))
  with check (public.has_position('executive', 'purchasing', 'finance')
              or (public.has_position('factory_manager') and supplier_kind = 'general_payee'));

drop function if exists public.require_accounting_lead();
drop function if exists public.is_accounting_lead();

-- ตำแหน่ง: หัวหน้าบัญชี → การเงิน/บัญชี
update public.profiles set view_as_position = null where view_as_position = 'chief_accountant';
update public.profiles set position_code = 'finance' where position_code = 'chief_accountant';
delete from public.positions where code = 'chief_accountant';
update public.positions set name_th = 'การเงิน/บัญชี' where code = 'finance';
create or replace function public.can_see_billing()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'finance')
$$;
