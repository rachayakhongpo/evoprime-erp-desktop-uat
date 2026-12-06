begin;

insert into auth.users (id, email) values
  ('aa100000-0000-4000-8000-000000000001', 'approval-sales@example.invalid'),
  ('aa100000-0000-4000-8000-000000000002', 'approval-peer@example.invalid'),
  ('aa100000-0000-4000-8000-000000000003', 'approval-executive@example.invalid'),
  ('aa100000-0000-4000-8000-000000000004', 'approval-admin@example.invalid');

update public.profiles
set position_code = case
  when id = 'aa100000-0000-4000-8000-000000000003' then 'executive'
  when id = 'aa100000-0000-4000-8000-000000000004' then 'developer'
  else 'sales'
end
where id::text like 'aa100000-%';

set local role authenticated;
set local request.jwt.claim.sub = 'aa100000-0000-4000-8000-000000000002';
do $$
declare
  customer uuid;
  sku uuid;
  items jsonb;
  quote public.quotations;
begin
  assert not public.can_see_billing();
  insert into public.customers (name) values ('Approval workflow test') returning id into customer;
  insert into public.skus (code, name, customer_id) values ('APPROVAL-TEST', 'Product test', customer)
    returning id into sku;
  insert into public.sku_packaging_levels (sku_id, level, unit_name, units_per_level_below)
    values (sku, 1, 'ซอง', 1);
  items := jsonb_build_array(jsonb_build_object('sku_id', sku, 'quantity', 10, 'unit_price', 12.5));
  quote := public.save_sales_document('qt', null, customer, current_date + 30, items, null, 7, null, null);
  assert (select total_amount from public.v_quotations where id = quote.id) = 133.75;
  perform set_config('test.approval_quote', quote.id::text, true);
  perform set_config('test.approval_items', items::text, true);
end;
$$;

set local request.jwt.claim.sub = 'aa100000-0000-4000-8000-000000000001';
do $$
declare
  quote_id uuid := current_setting('test.approval_quote')::uuid;
  quote public.quotations;
begin
  begin
    perform public.send_quotation(quote_id);
    raise exception 'Unapproved document sent';
  exception when check_violation then null;
  end;
  quote := public.submit_quotation_for_approval(quote_id);
  assert quote.price_approval_status = 'pending' and quote.approval_requested_by = auth.uid();
  assert quote.created_by <> auth.uid();
  begin
    perform public.decide_quotation_price(quote_id, true);
    raise exception 'Salesperson approved a document';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_quotation(quote_id, quote.customer_id, quote.valid_until,
      current_setting('test.approval_items')::jsonb);
    raise exception 'Pending document edited';
  exception when check_violation then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'aa100000-0000-4000-8000-000000000003';
do $$
declare
  quote_id uuid := current_setting('test.approval_quote')::uuid;
  quote public.quotations;
begin
  quote := public.decide_quotation_price(quote_id, false, 'แก้กำหนดส่ง');
  assert quote.status = 'draft' and quote.price_approval_status = 'rejected';
  assert not exists (select 1 from public.quotation_decision_alerts);
end;
$$;

set local request.jwt.claim.sub = 'aa100000-0000-4000-8000-000000000001';
do $$
declare
  quote_id uuid := current_setting('test.approval_quote')::uuid;
  quote public.quotations;
  alert public.quotation_decision_alerts;
begin
  select * into strict alert from public.quotation_decision_alerts;
  assert not alert.approved and alert.decision_note = 'แก้กำหนดส่ง';
  perform set_config('test.approval_alert', alert.id::text, true);
  begin
    perform public.submit_quotation_for_approval(quote_id);
    raise exception 'Rejected document resubmitted before revision';
  exception when check_violation then null;
  end;
  select * into quote from public.quotations where id = quote_id;
  quote := public.save_quotation(quote_id, quote.customer_id, quote.valid_until,
    current_setting('test.approval_items')::jsonb, current_date + 21);
  quote := public.submit_quotation_for_approval(quote.id);
  assert quote.price_approval_status = 'pending';
end;
$$;

set local request.jwt.claim.sub = 'aa100000-0000-4000-8000-000000000002';
do $$
begin
  assert not exists (select 1 from public.quotation_decision_alerts);
  perform public.dismiss_quotation_decision_alert(current_setting('test.approval_alert')::uuid);
end;
$$;

set local request.jwt.claim.sub = 'aa100000-0000-4000-8000-000000000004';
do $$
declare
  quote_id uuid := current_setting('test.approval_quote')::uuid;
  quote public.quotations;
  duplicate public.quotations;
begin
  assert public.has_position('warehouse');
  quote := public.decide_quotation_price(quote_id, true);
  assert quote.status = 'draft' and quote.price_approval_status = 'approved';
  assert not exists (select 1 from public.quotation_decision_alerts);
  duplicate := public.copy_quotation(quote_id);
  perform public.delete_quotation_draft(duplicate.id);
  assert not exists (select 1 from public.quotations where id = duplicate.id);
  assert exists (select 1 from public.audit_log where record_id = duplicate.id and action = 'delete' and changed_by = auth.uid());
end;
$$;

set local request.jwt.claim.sub = 'aa100000-0000-4000-8000-000000000001';
do $$
declare
  quote_id uuid := current_setting('test.approval_quote')::uuid;
  quote public.quotations;
begin
  assert (select count(*) from public.quotation_decision_alerts where dismissed_at is null) = 2;
  assert exists (select 1 from public.quotation_decision_alerts where approved and quotation_id = quote_id);
  perform public.dismiss_quotation_decision_alert(current_setting('test.approval_alert')::uuid);
  assert (select count(*) from public.quotation_decision_alerts where dismissed_at is null) = 1;
  quote := public.send_quotation(quote_id);
  assert quote.status = 'sent' and quote.price_approval_status = 'approved' and quote.sent_by = auth.uid();
end;
$$;

rollback;
