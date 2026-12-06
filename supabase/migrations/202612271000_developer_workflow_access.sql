-- Developers use the available application workflows with their own audit identity.
create or replace function public.is_read_only_user()
returns boolean
language sql stable security definer set search_path = ''
as $$ select false $$;

comment on function public.is_read_only_user() is 'Compatibility guard for the retired developer read-only mode.';

create or replace function public.has_position(variadic allowed_position_codes text[])
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(public.current_position_code() = any (allowed_position_codes), false)
      or (coalesce(array_length(allowed_position_codes, 1), 0) > 0
          and coalesce(public.real_position_code() = 'developer', false))
$$;

-- Keep the protected business tables behind their existing workflow RPCs.
create function public.delete_master_record(entity_key text, target_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  table_name text := case entity_key
    when 'customers' then 'customers'
    when 'suppliers' then 'suppliers'
    when 'materials' then 'materials'
    when 'material-groups' then 'material_groups'
    when 'skus' then 'skus'
    when 'production-rooms' then 'production_rooms'
    when 'storage-locations' then 'storage_locations'
  end;
  existing_id uuid;
  deleted integer;
begin
  if public.real_position_code() is distinct from 'developer' then
    raise exception 'เฉพาะผู้พัฒนาระบบจึงจะลบข้อมูลหลักได้' using errcode = 'insufficient_privilege';
  end if;
  if table_name is null or target_id is null then
    raise exception 'ไม่พบประเภทข้อมูลที่ลบได้' using errcode = 'invalid_parameter_value';
  end if;

  execute format('select id from public.%I where id = $1 for update', table_name)
    into existing_id using target_id;
  if existing_id is null then
    return false;
  end if;

  -- These records are part of the master record, rather than historical transactions.
  if entity_key = 'materials' then
    delete from public.material_secrets where material_id = target_id;
  elsif entity_key = 'customers' then
    delete from public.customer_finance_terms where customer_id = target_id;
  elsif entity_key = 'skus' then
    delete from public.sku_packaging_levels where sku_id = target_id;
  end if;

  execute format('delete from public.%I where id = $1', table_name) using target_id;
  get diagnostics deleted = row_count;
  return deleted = 1;
exception
  when foreign_key_violation then
    raise exception 'รายการนี้ถูกใช้งานอยู่ ให้ปิดใช้งานเพื่อเก็บประวัติ' using errcode = 'foreign_key_violation';
end;
$$;

revoke all on function public.delete_master_record(text, uuid) from public, anon;
grant execute on function public.delete_master_record(text, uuid) to authenticated;
