create function public.create_rm_with_supplier_price(
  material_name text,
  unit text,
  group_id uuid,
  secret_notes text,
  reorder_point numeric,
  supplier_id uuid,
  unit_price numeric
)
returns public.materials
language plpgsql
security invoker
set search_path = ''
as $$
declare
  saved public.materials;
begin
  if unit_price is null or unit_price < 0 or unit_price::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'กรุณาระบุราคาต่อหน่วยตั้งแต่ 0 บาท' using errcode = 'check_violation';
  end if;

  if not exists (
    select 1 from public.suppliers s
    where s.id = create_rm_with_supplier_price.supplier_id and s.is_active
  ) then
    raise exception 'กรุณาเลือก Supplier ที่ใช้งานอยู่' using errcode = 'check_violation';
  end if;

  saved := public.create_material(material_name, 'raw_material', unit, group_id, secret_notes);
  if reorder_point is not null then
    update public.materials m
    set reorder_point = create_rm_with_supplier_price.reorder_point
    where m.id = saved.id
    returning m.* into saved;
    if not found then
      raise exception 'ไม่มีสิทธิ์บันทึกจุดสั่งซื้อ' using errcode = 'insufficient_privilege';
    end if;
  end if;

  insert into public.material_suppliers (material_id, supplier_id, is_preferred)
  values (saved.id, supplier_id, true);

  insert into public.material_prices (material_id, supplier_id, price_type, unit_price)
  values (saved.id, supplier_id, 'standard', unit_price);
  return saved;
end;
$$;

revoke all on function public.create_rm_with_supplier_price(text, text, uuid, text, numeric, uuid, numeric)
from public, anon;
grant execute on function public.create_rm_with_supplier_price(text, text, uuid, text, numeric, uuid, numeric)
to authenticated;
