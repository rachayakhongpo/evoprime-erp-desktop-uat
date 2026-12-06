create or replace function public.copy_quotation(target_quotation_id uuid)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  source public.quotations;
begin
  perform public.require_quotation_draft_position();
  select * into source from public.quotations where id = target_quotation_id;
  if source.id is null then
    raise exception 'ไม่พบใบเสนอราคา' using errcode = 'no_data_found';
  end if;
  return public.save_quotation(
    null, source.customer_id, (now() at time zone 'Asia/Bangkok')::date + 30,
    (select jsonb_agg(jsonb_build_object('sku_id', item.sku_id, 'quantity', item.quantity, 'packaging_level', item.packaging_level,
                                         'unit_price', item.unit_price, 'notes', item.notes) order by item.sort_order)
     from public.quotation_items as item where item.quotation_id = source.id),
    case when source.requested_delivery_date >= (now() at time zone 'Asia/Bangkok')::date then source.requested_delivery_date end,
    source.vat_percent, source.payment_terms,
    concat_ws(' · ', 'คัดลอกจาก ' || source.document_number, source.notes));
end;
$$;

drop function public.save_sales_document(text, uuid, uuid, date, jsonb, date, numeric, text, text);
drop trigger quotations_assign_number on public.quotations;
create trigger quotations_assign_number before insert or update on public.quotations
  for each row execute function public.assign_document_number('quotation');
drop function public.assign_quotation_document_number();

delete from public.document_number_counters where document_type_code = 'proforma_invoice'
  and not exists (select 1 from public.quotations where document_number like 'PI-%');
delete from public.document_types where code = 'proforma_invoice'
  and not exists (select 1 from public.document_number_counters where document_type_code = 'proforma_invoice');

drop trigger customers_tax_id_13 on public.customers;
drop trigger suppliers_tax_id_13 on public.suppliers;
drop trigger company_profile_tax_id_13 on public.company_profile;
drop function public.check_tax_id_13();
