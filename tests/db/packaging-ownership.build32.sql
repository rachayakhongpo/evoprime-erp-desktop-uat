begin;
insert into auth.users(id,email) values ('ba320000-0000-4000-8000-000000000001','owner32@example.test');
update public.profiles set position_code='executive' where id='ba320000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claim.sub='ba320000-0000-4000-8000-000000000001';
do $$
declare c uuid; material public.materials; raw_material public.materials; sku uuid; formula public.boms;
begin
  insert into public.customers(name) values ('Packaging 32') returning id into c;
  material := public.create_material_with_owner('ขวดสีขาว','packaging','pcs',null,null,c,10);
  assert material.packaging_owner_id=c and material.reorder_point=10;
  begin
    perform public.create_material_with_owner('วัตถุดิบ','raw_material','kg',null,null,c,null);
    raise exception 'Raw material acquired an unrelated packaging owner';
  exception when check_violation then null;
  end;
  raw_material := public.create_material('วัตถุดิบ A','raw_material','kg',null,null);
  insert into public.skus(code,name,customer_id) values ('FGB32','สินค้า B32',c) returning id into sku;
  insert into public.sku_packaging_levels(sku_id,level,unit_name,units_per_level_below) values (sku,1,'ขวด',1);
  formula := public.save_bom_formula(sku,null,1,10,2,jsonb_build_array(
    jsonb_build_object('material_id',raw_material.id,'usage_basis','per_batch','quantity',1,'percentage',100),
    jsonb_build_object('material_id',material.id,'usage_basis','per_packaging_level','quantity',1,'packaging_level',1,'scrap_percent',5)
  ));
  assert (select issue_quantity_per_batch from public.v_bom_item_quantities where bom_id=formula.id and material_id=material.id)=105;
  assert (select issue_quantity_per_batch from public.v_bom_item_quantities where bom_id=formula.id and material_id=raw_material.id)=1.02;
  perform packaging_owner_name,fg_customer_name,production_bom_version from public.v_stock_lots limit 1;
end;
$$;
rollback;
