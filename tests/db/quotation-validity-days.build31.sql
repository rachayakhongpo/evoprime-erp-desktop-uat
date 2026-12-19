-- Run after REPAIR-BUILD-31-UAT.sql on a disposable database.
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
  q := public.save_quotation_by_validity_days(null,null,c,15,
    jsonb_build_array(jsonb_build_object('sku_id',sku,'quantity',10,'unit_price',20)),null,7,'ชำระหลังตรวจรับ',null,20,30,45);
  assert q.document_number like 'QT-%' and q.credit_days=45 and q.deposit_percent=20;
  assert q.valid_until = (q.created_at at time zone 'Asia/Bangkok')::date + 15;
  declare root_number text := q.document_number;
  begin
    q := public.save_quotation_by_validity_days(q.id,0,c,45,
      jsonb_build_array(jsonb_build_object('sku_id',sku,'quantity',10,'unit_price',22)),
      null,7,'ชำระหลังตรวจรับ',null,20,30,45);
    assert q.valid_until = (q.created_at at time zone 'Asia/Bangkok')::date + 45;
    assert q.revision=1 and q.document_number=root_number || '-R01';
    assert exists(select from public.quotation_revision_index(q.id) where document_number=root_number);
    begin
      perform public.revise_quotation_payment_details(q.id,0,c,current_date+30,'[]',null,7,null,null,0,0,0);
      raise exception 'Stale draft edited';
    exception when check_violation then null;
    end;
  end;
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
  assert exists(select from public.v_quotations where id=qid and price_decided_by_name='executive@example.test');
  perform public.send_quotation(qid);
  perform public.record_quotation_customer_reply(qid,'revise','แก้กำหนดส่ง');
  assert exists(select from public.quotations where id=qid and status='draft');
  assert exists(select from public.sales_document_followups where quotation_id=qid and revision_note='แก้กำหนดส่ง');
  perform public.submit_quotation_for_approval(qid);
  perform set_config('request.jwt.claim.sub','ba260000-0000-4000-8000-000000000004',true);
  perform public.decide_quotation_price(qid,true);
  perform set_config('request.jwt.claim.sub','ba260000-0000-4000-8000-000000000001',true);
  perform public.send_quotation(qid);

  assert not exists(select from public.sales_document_followups where quotation_id=qid and customer_po_id is not null);
  path := auth.uid() || '/quotation/' || qid || '/signed.pdf';
  insert into storage.objects(bucket_id,name) values ('sales-documents',path);
  po := public.receive_signed_quotation(qid,path);
  reset role;
  assert exists(select from public.customer_po_payment_terms where customer_po_id=po and credit_days=45 and deposit_percent=20 and pre_delivery_percent=30);
  set local role authenticated;
  assert exists(select from public.sales_document_followups where quotation_id=qid and customer_po_id=po and customer_po_path is null);
  assert exists(select from storage.objects where name=path);
  path := auth.uid() || '/po/' || po || '/received.pdf';
  insert into storage.objects(bucket_id,name) values ('sales-documents',path);
  perform public.record_sales_document(po,'po',path,customer_ref);
  assert exists(select from public.sales_document_followups where customer_po_id=po and so_snapshot->>'reference'=customer_ref and jsonb_array_length(so_snapshot->'items')=1);
  perform public.save_sales_order_presentation(po,0,'กรุงเทพฯ',current_date+21,'นัดส่งรอบเช้า');
  assert exists(select from public.sales_document_followups where customer_po_id=po and so_snapshot->>'note'='นัดส่งรอบเช้า');
  path := auth.uid() || '/so/' || po || '/signed.pdf';
  insert into storage.objects(bucket_id,name) values ('sales-documents',path);
  perform public.record_sales_document(po,'so',path);
  assert exists(select from public.sales_document_followups where customer_po_id=po and signed_so_path=path);
  begin
    perform public.save_sales_order_presentation(po,1,'',null,'');
    raise exception 'Signed SO was editable';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'ba260000-0000-4000-8000-000000000004';
do $$
declare own_quote public.quotations;
begin
  own_quote := public.copy_quotation(current_setting('test.build26_quote')::uuid);
  own_quote := public.send_quotation(own_quote.id);
  perform public.assign_quotation_sales(own_quote.id,'ba260000-0000-4000-8000-000000000002');
  assert own_quote.status='sent' and own_quote.price_decided_by=auth.uid();
  perform set_config('test.build28_handoff',own_quote.id::text,true);
end;
$$;
set local request.jwt.claim.sub = 'ba260000-0000-4000-8000-000000000002';
do $$
declare q uuid := current_setting('test.build28_handoff')::uuid; p uuid; path text;
begin
  assert exists(select 1 from public.v_quotations where id=q);
  assert exists(select 1 from public.quotation_item_lines(q));
  path := auth.uid() || '/quotation/' || q || '/handoff.pdf';
  begin
    perform public.receive_signed_quotation(q,path);
    raise exception 'Opened PO without uploaded file';
  exception when check_violation then null;
  end;
  assert not exists(select 1 from public.sales_document_followups where quotation_id=q);
  insert into storage.objects(bucket_id,name) values ('sales-documents',path);
  p := public.receive_signed_quotation(q,path);
  assert exists(select 1 from public.sales_document_followups where quotation_id=q and customer_po_id=p and assigned_sales_id=auth.uid());
end;
$$;
rollback;
