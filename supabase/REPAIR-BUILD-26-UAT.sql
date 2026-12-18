begin;

create or replace function public.can_read_quotation_record(target_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select public.is_active_staff() and exists (
    select 1 from public.quotations q where q.id = target_id
      and (q.created_by = auth.uid() or public.has_position('executive', 'chief_accountant'))
  );
$$;
revoke all on function public.can_read_quotation_record(uuid) from public, anon;
grant execute on function public.can_read_quotation_record(uuid) to authenticated;

create policy quotation_record_scope on public.quotations as restrictive for select to authenticated
using (created_by = auth.uid() or public.has_position('executive', 'chief_accountant'));
create policy quotation_item_record_scope on public.quotation_items as restrictive for select to authenticated
using (public.can_read_quotation_record(quotation_id));

create function public.guard_quotation_record_update()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if auth.uid() is not null and not public.can_read_quotation_record(old.id) then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์แก้ใบเสนอราคาใบนี้' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;
create trigger quotations_guard_record_update before update on public.quotations
for each row execute function public.guard_quotation_record_update();

create table public.sales_document_followups (
  quotation_id uuid primary key references public.quotations(id),
  quotation_created_by uuid,
  customer_po_id uuid unique references public.customer_purchase_orders(id),
  revision_note text,
  accepted_at timestamptz,
  signed_quote_path text,
  customer_po_path text,
  so_issued_at timestamptz,
  so_snapshot jsonb,
  signed_so_path text,
  check (signed_quote_path is null or (accepted_at is not null and customer_po_id is not null)),
  check ((customer_po_path is null) = (so_issued_at is null)),
  check (signed_so_path is null or customer_po_path is not null)
);
alter table public.sales_document_followups enable row level security;
revoke all on public.sales_document_followups from public, anon, authenticated;
grant select on public.sales_document_followups to authenticated;
create policy sales_followups_read on public.sales_document_followups for select to authenticated
using (public.can_read_quotation_record(quotation_id) or (customer_po_id is not null and public.is_active_staff()));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('sales-documents', 'sales-documents', false, 10485760, array['application/pdf','image/jpeg','image/png']);

create function public.may_attach_sales_document(target_id uuid, kind text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select public.is_active_staff() and case kind
    when 'quotation' then public.can_read_quotation_record(target_id)
      and public.has_position('executive','sales','chief_accountant')
      and exists (select 1 from public.quotations q join public.sales_document_followups f on f.quotation_id=q.id
        where q.id=target_id and q.status='sent' and f.accepted_at is not null)
    when 'po' then exists (select 1 from public.sales_document_followups f join public.customer_purchase_orders p on p.id=f.customer_po_id
      where p.id=target_id and p.status='open' and f.customer_po_path is null
        and (p.created_by=auth.uid() or f.quotation_created_by=auth.uid() or public.has_position('executive','chief_accountant','planner')))
    when 'so' then exists (select 1 from public.sales_document_followups f join public.customer_purchase_orders p on p.id=f.customer_po_id
      where p.id=target_id and f.customer_po_path is not null and f.signed_so_path is null
        and (p.created_by=auth.uid() or f.quotation_created_by=auth.uid() or public.has_position('executive','chief_accountant','planner')))
    else false end
$$;
revoke all on function public.may_attach_sales_document(uuid,text) from public, anon;
grant execute on function public.may_attach_sales_document(uuid,text) to authenticated;

create policy sales_document_upload on storage.objects for insert to authenticated
with check (bucket_id='sales-documents'
  and split_part(name,'/',1)=auth.uid()::text
  and case when split_part(name,'/',3) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then public.may_attach_sales_document(split_part(name,'/',3)::uuid,split_part(name,'/',2))
    else false end);

create policy sales_document_download on storage.objects for select to authenticated
using (bucket_id='sales-documents' and exists (
  select 1 from public.sales_document_followups f
  where (name=f.signed_quote_path and public.can_read_quotation_record(f.quotation_id))
     or (name in (f.customer_po_path,f.signed_so_path) and exists (
       select 1 from public.customer_purchase_orders p where p.id=f.customer_po_id
        and (p.created_by=auth.uid() or f.quotation_created_by=auth.uid() or public.has_position('executive','chief_accountant','planner'))
     ))
));

create function public.confirm_quotation_with_po_internal(target_quotation_id uuid, customer_reference text default null, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  created_po public.customer_purchase_orders;
  item public.quotation_items;
  created_item_id uuid;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'sent' then
    raise exception 'ยืนยันได้เฉพาะใบเสนอราคาที่ส่งแล้ว' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'ใบเสนอราคาหมดอายุแล้ว (ยืนราคาถึง %) — ทำใบใหม่', to_char(saved.valid_until, 'DD/MM/YYYY')
      using errcode = 'check_violation';
  end if;
  insert into public.customer_purchase_orders (customer_id, customer_reference, requested_delivery_date, notes, created_by)
  values (saved.customer_id, nullif(btrim(customer_reference), ''), saved.requested_delivery_date,
          concat_ws(' · ', 'จาก ' || saved.document_number, saved.notes), auth.uid())
  returning * into created_po;
  for item in select * from public.quotation_items where quotation_id = saved.id order by sort_order loop
    insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units,
                                          requested_delivery_date, sort_order, notes, created_by)
    values (created_po.id, item.sku_id, item.quantity, item.packaging_level, item.base_units,
            coalesce(item.requested_delivery_date, saved.requested_delivery_date), item.sort_order, item.notes, auth.uid())
    returning id into created_item_id;
    insert into public.customer_po_item_prices (customer_po_item_id, unit_price, created_by)
    values (created_item_id, item.unit_price, auth.uid());
  end loop;
  update public.quotations
  set status = 'confirmed', confirmed_at = now(), confirmed_by = auth.uid(), confirm_device = left(nullif(btrim(device), ''), 300),
      customer_reference = nullif(btrim(confirm_quotation_with_po_internal.customer_reference), ''), customer_po_id = created_po.id
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;
revoke all on function public.confirm_quotation(uuid,text,text) from public, anon, authenticated;
revoke all on function public.confirm_quotation_with_po_internal(uuid,text,text) from public, anon, authenticated;

create function public.record_quotation_customer_reply(
  target_id uuid, decision text, revision_text text default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare q public.quotations;
begin
  perform public.require_quotation_position();
  select * into q from public.quotations where id=target_id for update;
  if not public.can_read_quotation_record(target_id) or q.status is distinct from 'sent'
    or q.price_approval_status is distinct from 'approved' then
    raise exception 'บันทึกคำตอบได้เฉพาะใบที่ส่งลูกค้าแล้วและมีสิทธิ์จัดการ' using errcode='check_violation';
  end if;
  if decision='accept' then
    insert into public.sales_document_followups (quotation_id,accepted_at) values (target_id,now())
    on conflict (quotation_id) do update set accepted_at=coalesce(sales_document_followups.accepted_at,excluded.accepted_at);
  elsif decision='revise' and nullif(btrim(revision_text),'') is not null then
    insert into public.sales_document_followups (quotation_id,revision_note) values (target_id,left(btrim(revision_text),3000))
    on conflict (quotation_id) do update set revision_note=excluded.revision_note, accepted_at=null;
    update public.quotations set status='draft', price_approval_status='not_required',
      sent_at=null,sent_by=null,approval_requested_by=null,price_decided_at=null,price_decided_by=null,
      price_decision_device=null,price_decision_note=null where id=target_id;
  else
    raise exception 'กรุณาเลือกผลตอบกลับและกรอกรายละเอียดที่ต้องแก้' using errcode='check_violation';
  end if;
end;
$$;

create function public.record_sales_document(
  target_id uuid, kind text, file_path text, po_reference text default null
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare q public.quotations; p public.customer_purchase_orders;
begin
  -- Use the same locks as the customer reply and document transitions.
  if kind='quotation' then
    select * into q from public.quotations where id=target_id for update;
  else
    select * into p from public.customer_purchase_orders where id=target_id for update;
  end if;
  if not public.may_attach_sales_document(target_id,kind)
    or file_path is null
    or not starts_with(file_path,auth.uid()::text || '/' || kind || '/' || target_id::text || '/')
    or not exists (select 1 from storage.objects where bucket_id='sales-documents' and name=file_path) then
    raise exception 'แนบไฟล์ไม่ได้ในขั้นตอนนี้ หรือไม่พบไฟล์ที่อัปโหลด' using errcode='check_violation';
  end if;

  if kind='quotation' then
    select * into q from public.confirm_quotation_with_po_internal(target_id,null,null);
    update public.sales_document_followups set signed_quote_path=file_path, customer_po_id=q.customer_po_id, quotation_created_by=q.created_by
      where quotation_id=target_id;
    return q.customer_po_id;
  elsif kind='po' then
    update public.customer_purchase_orders set customer_reference=nullif(left(btrim(po_reference),160),''),
      received_on=(now() at time zone 'Asia/Bangkok')::date where id=target_id;
    update public.sales_document_followups f set customer_po_path=file_path, so_issued_at=now(),
      so_snapshot=(
        select jsonb_build_object(
          'number','SO-' || regexp_replace(po.document_number,'^[^-]+-',''),
          'issued_on',po.received_on,'customer',c.name,'quotation',quote.document_number,
          'reference',po.customer_reference,'delivery',po.requested_delivery_date,
          'items',coalesce((
            select jsonb_agg(jsonb_build_object('code',sku.code,'name',sku.name,
              'quantity',i.ordered_quantity,'unit',coalesce(level.unit_name,'หน่วย')) order by i.sort_order,i.id)
            from public.customer_po_items i join public.skus sku on sku.id=i.sku_id
            left join public.sku_packaging_levels level on level.sku_id=i.sku_id and level.level=i.ordered_packaging_level
            where i.customer_po_id=po.id
          ),'[]'::jsonb)
        )
        from public.customer_purchase_orders po join public.customers c on c.id=po.customer_id
        join public.quotations quote on quote.id=f.quotation_id where po.id=target_id
      )
      where f.customer_po_id=target_id;
  else
    update public.sales_document_followups set signed_so_path=file_path where customer_po_id=target_id;
  end if;
  return target_id;
end;
$$;

revoke all on function public.record_quotation_customer_reply(uuid,text,text),
  public.record_sales_document(uuid,text,text,text) from public, anon;
grant execute on function public.record_quotation_customer_reply(uuid,text,text),
  public.record_sales_document(uuid,text,text,text) to authenticated;

create function public.require_received_customer_po()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if exists (
    select 1 from public.customer_po_items i join public.sales_document_followups f on f.customer_po_id=i.customer_po_id
    where i.id=new.customer_po_item_id and f.customer_po_path is null
  ) then
    raise exception 'กรุณาแนบ PO จากลูกค้าก่อนสร้างใบสั่งผลิต' using errcode='check_violation';
  end if;
  return new;
end;
$$;
create trigger production_order_requires_received_po before insert or update of customer_po_item_id on public.production_orders
for each row execute function public.require_received_customer_po();

CREATE OR REPLACE FUNCTION public.quotation_item_lines(target_quotation_id uuid)
 RETURNS TABLE(id uuid, quotation_id uuid, sku_id uuid, sku_code text, sku_name text, quantity integer, packaging_level smallint, packaging_unit_name text, base_units integer, requested_delivery_date date, sort_order smallint, notes text, price_missing boolean, unit_price numeric, agreed_unit_price numeric, line_amount numeric, unit_price_per_level numeric, needs_price_approval boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  show_price boolean := public.can_see_billing() or public.has_position('sales');
begin
  -- ชุด 27: อ่านรายการได้ทุกคนที่เปิดใบเสนอราคาได้ (รวมพนักงานบัญชี = ดูอย่างเดียว) · ราคายังซ่อนตาม can_see_billing
  if not (public.can_see_billing() or public.has_position('planner', 'sales')) then
    raise exception 'ดูใบเสนอราคาได้เฉพาะผู้บริหาร บัญชี หรือวางแผน' using errcode = 'insufficient_privilege';
  end if;
  if not public.can_read_quotation_record(target_quotation_id) then return; end if;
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

create or replace function public.quotation_item_summary(target_quotation_id uuid)
returns table (item_count bigint, missing_price_count bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select count(*), count(*) filter (where item.unit_price is null)
  from public.quotation_items as item
  where public.can_read_quotation_record(target_quotation_id) and item.quotation_id = target_quotation_id
    and (public.can_see_billing() or public.has_position('planner', 'sales'))
$$;

create or replace function public.copy_quotation(target_quotation_id uuid)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  source public.quotations;
begin
  if not public.can_read_quotation_record(target_quotation_id) then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์คัดลอกใบเสนอราคาใบนี้' using errcode='insufficient_privilege';
  end if;
  perform public.require_quotation_draft_position();
  select * into source from public.quotations where id = target_quotation_id;
  if source.id is null then
    raise exception 'ไม่พบใบเสนอราคา' using errcode = 'no_data_found';
  end if;
  return public.save_sales_document(
    case when source.document_number like 'PI-%' then 'pi' else 'qt' end,
    null, source.customer_id, (now() at time zone 'Asia/Bangkok')::date + 30,
    (select jsonb_agg(jsonb_build_object('sku_id', item.sku_id, 'quantity', item.quantity, 'packaging_level', item.packaging_level,
                                         'unit_price', item.unit_price, 'notes', item.notes) order by item.sort_order)
     from public.quotation_items as item where item.quotation_id = source.id),
    case when source.requested_delivery_date >= (now() at time zone 'Asia/Bangkok')::date then source.requested_delivery_date end,
    source.vat_percent, source.payment_terms,
    concat_ws(' · ', 'คัดลอกจาก ' || source.document_number, source.notes));
end;
$$;

commit;
