-- Run after REPAIR-BUILD-26-UAT.sql on a disposable database.
begin;
insert into auth.users(id,email) values
 ('ba260000-0000-4000-8000-000000000001','owner@example.test'),
 ('ba260000-0000-4000-8000-000000000002','peer@example.test'),
 ('ba260000-0000-4000-8000-000000000003','chief@example.test'),
 ('ba260000-0000-4000-8000-000000000004','executive@example.test');
update public.profiles set position_code=case right(id::text,1)
  when '3' then 'chief_accountant' when '4' then 'executive' else 'sales' end
where id::text like 'ba260000-%';

set local role authenticated;
set local request.jwt.claim.sub = 'ba260000-0000-4000-8000-000000000001';
do $$
declare c uuid; sku uuid; q public.quotations;
begin
  insert into public.customers(name) values ('Build 26') returning id into c;
  insert into public.skus(code,name,customer_id) values ('B26-TEST','Build 26 item',c) returning id into sku;
  insert into public.sku_packaging_levels(sku_id,level,unit_name,units_per_level_below) values (sku,1,'ซอง',1);
  q := public.save_sales_document('qt',null,c,current_date+30,
    jsonb_build_array(jsonb_build_object('sku_id',sku,'quantity',10,'unit_price',20)),null,7,null,null);
  perform public.submit_quotation_for_approval(q.id);
  perform set_config('test.build26_quote',q.id::text,true);
end;
$$;

set local request.jwt.claim.sub = 'ba260000-0000-4000-8000-000000000002';
do $$
declare qid uuid := current_setting('test.build26_quote')::uuid;
begin
  assert not exists(select from public.v_quotations where id=qid);
  assert not exists(select from public.quotation_items where quotation_id=qid);
  assert not exists(select from public.quotation_item_lines(qid));
  begin
    perform public.copy_quotation(qid);
    raise exception 'Peer copied the quotation';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'ba260000-0000-4000-8000-000000000003';
do $$ begin
  assert exists(select from public.v_quotations where id=current_setting('test.build26_quote')::uuid);
end $$;

set local request.jwt.claim.sub = 'ba260000-0000-4000-8000-000000000004';
select public.decide_quotation_price(current_setting('test.build26_quote')::uuid,true);

set local request.jwt.claim.sub = 'ba260000-0000-4000-8000-000000000001';
do $$
declare qid uuid := current_setting('test.build26_quote')::uuid;
        po uuid; path text; customer_ref text := 'PO-TEST-26';
begin
  perform public.send_quotation(qid);
  perform public.record_quotation_customer_reply(qid,'revise','แก้กำหนดส่ง');
  assert exists(select from public.quotations where id=qid and status='draft');
  assert exists(select from public.sales_document_followups where quotation_id=qid and revision_note='แก้กำหนดส่ง');
  perform public.submit_quotation_for_approval(qid);
  perform set_config('request.jwt.claim.sub','ba260000-0000-4000-8000-000000000004',true);
  perform public.decide_quotation_price(qid,true);
  perform set_config('request.jwt.claim.sub','ba260000-0000-4000-8000-000000000001',true);
  perform public.send_quotation(qid);
  perform public.record_quotation_customer_reply(qid,'accept');
  assert not exists(select from public.sales_document_followups where quotation_id=qid and customer_po_id is not null);
  path := auth.uid() || '/quotation/' || qid || '/signed.pdf';
  insert into storage.objects(bucket_id,name) values ('sales-documents',path);
  po := public.record_sales_document(qid,'quotation',path);
  assert exists(select from public.sales_document_followups where quotation_id=qid and customer_po_id=po and customer_po_path is null);
  assert exists(select from storage.objects where name=path);
  path := auth.uid() || '/po/' || po || '/received.pdf';
  insert into storage.objects(bucket_id,name) values ('sales-documents',path);
  perform public.record_sales_document(po,'po',path,customer_ref);
  assert exists(select from public.sales_document_followups where customer_po_id=po and so_snapshot->>'reference'=customer_ref and jsonb_array_length(so_snapshot->'items')=1);
  path := auth.uid() || '/so/' || po || '/signed.pdf';
  insert into storage.objects(bucket_id,name) values ('sales-documents',path);
  perform public.record_sales_document(po,'so',path);
  assert exists(select from public.sales_document_followups where customer_po_id=po and signed_so_path=path);
end;
$$;
rollback;
