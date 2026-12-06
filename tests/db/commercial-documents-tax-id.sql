begin;

insert into auth.users (id, email)
values ('ac000000-0000-4000-8000-000000000001', 'commercial-test@example.invalid');
update public.profiles set position_code = 'executive'
where id = 'ac000000-0000-4000-8000-000000000001';

insert into public.customers (name, tax_id) values ('Commercial test customer', '0101234567890');
insert into public.skus (code, name, customer_id)
select 'COMM-TEST', 'Commercial test SKU', id from public.customers where name = 'Commercial test customer';
insert into public.sku_packaging_levels (sku_id, level, unit_name, units_per_level_below)
select id, 1, 'ซอง', 1 from public.skus where code = 'COMM-TEST';

do $$
begin
  begin
    insert into public.suppliers (name, tax_id) values ('Invalid supplier', '01012345678901');
    raise exception '14-character tax ID accepted';
  exception when check_violation then
    assert sqlerrm like '%13%';
  end;
  begin
    update public.customers set tax_id = '010123456789X' where name = 'Commercial test customer';
    raise exception 'Tax ID with a letter accepted';
  exception when check_violation then
    assert sqlerrm like '%13%';
  end;
end;
$$;

set local role authenticated;
set local request.jwt.claim.sub = 'ac000000-0000-4000-8000-000000000001';
do $$
declare
  customer uuid := (select id from public.customers where name = 'Commercial test customer');
  sku uuid := (select id from public.skus where code = 'COMM-TEST');
  items jsonb := jsonb_build_array(jsonb_build_object(
    'sku_id', sku, 'quantity', 10, 'packaging_level', 1, 'unit_price', 12.5, 'notes', 'Spec A'
  ));
  expiry date := (now() at time zone 'Asia/Bangkok')::date + 30;
  pi public.quotations;
  qt public.quotations;
  next_pi public.quotations;
begin
  pi := public.save_sales_document('pi', null, customer, expiry, items, null, 7, E'Deposit 30%\nBalance due in 15 days', null);
  qt := public.save_sales_document('qt', null, customer, expiry, items, null, 0, 'Pay in full', null);
  assert pi.document_number like 'PI-%';
  assert qt.document_number like 'QT-%';
  assert pi.payment_terms = E'Deposit 30%\nBalance due in 15 days' and qt.payment_terms = 'Pay in full';
  assert (select notes from public.quotation_item_lines(pi.id) limit 1) = 'Spec A';
  pi := public.save_sales_document('pi', pi.id, customer, expiry, items, null, 7, 'Pay within 7 days', null);
  assert pi.payment_terms = 'Pay within 7 days';
  next_pi := public.copy_quotation(pi.id);
  assert next_pi.document_number like 'PI-%' and next_pi.document_number <> pi.document_number;
  assert next_pi.payment_terms = pi.payment_terms;
end;
$$;

rollback;
