-- Validate changes without rewriting historical identification numbers.
create function public.check_tax_id_13()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.tax_id is not distinct from old.tax_id then
    return new;
  end if;
  if new.tax_id is not null and new.tax_id !~ '^[0-9]{13}$' then
    raise exception 'เลขประจำตัวผู้เสียภาษีต้องเป็นตัวเลข 13 หลัก'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger customers_tax_id_13 before insert or update of tax_id on public.customers
  for each row execute function public.check_tax_id_13();
create trigger suppliers_tax_id_13 before insert or update of tax_id on public.suppliers
  for each row execute function public.check_tax_id_13();
create trigger company_profile_tax_id_13 before insert or update of tax_id on public.company_profile
  for each row execute function public.check_tax_id_13();

insert into public.document_types (code, name_th, prefix)
values ('proforma_invoice', 'Pro Forma Invoice', 'PI') on conflict (code) do nothing;

create function public.assign_quotation_document_number()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.document_number := public.next_document_number(
      case when current_setting('erp.sales_document_kind', true) = 'pi'
           then 'proforma_invoice' else 'quotation' end
    );
  elsif new.document_number is distinct from old.document_number then
    raise exception 'ห้ามแก้เลขเอกสาร' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

revoke all on function public.assign_quotation_document_number() from public, anon, authenticated;
drop trigger quotations_assign_number on public.quotations;
create trigger quotations_assign_number before insert or update on public.quotations
  for each row execute function public.assign_quotation_document_number();

-- Delegate pricing, draft locking, line validation and auditing to the existing save RPC.
create function public.save_sales_document(
  document_kind text,
  target_quotation_id uuid,
  customer_id uuid,
  valid_until date,
  items jsonb,
  requested_delivery_date date,
  vat_percent numeric,
  payment_terms text,
  notes text
)
returns public.quotations
language plpgsql
set search_path = ''
as $$
declare
  saved public.quotations;
  previous_kind text := current_setting('erp.sales_document_kind', true);
begin
  if document_kind is null or document_kind not in ('qt', 'pi') then
    raise exception 'เลือกประเภทเอกสาร QT หรือ PI' using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.sales_document_kind', document_kind, true);
  saved := public.save_quotation(
    target_quotation_id, customer_id, valid_until, items, requested_delivery_date,
    case when public.can_see_billing() then vat_percent else 7 end,
    case when public.can_see_billing() then payment_terms end, notes
  );
  perform set_config('erp.sales_document_kind', coalesce(previous_kind, ''), true);
  return saved;
end;
$$;

revoke all on function public.save_sales_document(text, uuid, uuid, date, jsonb, date, numeric, text, text)
  from public, anon;
grant execute on function public.save_sales_document(text, uuid, uuid, date, jsonb, date, numeric, text, text)
  to authenticated;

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
