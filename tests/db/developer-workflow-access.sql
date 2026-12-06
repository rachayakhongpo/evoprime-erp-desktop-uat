begin;

insert into auth.users (id, email) values
 ('ab000000-0000-4000-8000-000000000001', 'workflow-dev@example.invalid'),
 ('ab000000-0000-4000-8000-000000000002', 'workflow-exec@example.invalid'),
 ('ab000000-0000-4000-8000-000000000003', 'workflow-disabled@example.invalid');
update public.profiles set position_code = 'developer' where id in ('ab000000-0000-4000-8000-000000000001', 'ab000000-0000-4000-8000-000000000003');
update public.profiles set position_code = 'executive' where id = 'ab000000-0000-4000-8000-000000000002';
update public.profiles set is_active = false where id = 'ab000000-0000-4000-8000-000000000003';

set local role authenticated;
set local request.jwt.claim.sub = 'ab000000-0000-4000-8000-000000000001';
do $$
declare
  item uuid;
  linked_sku uuid;
begin
  assert public.real_position_code() = 'developer';
  assert not public.is_read_only_user();
  assert public.has_position('warehouse') and public.has_position('executive');
  insert into public.customers (name) values ('Test developer CRUD') returning id into item;
  update public.customers set name = 'Test developer edit' where id = item;
  assert exists (select 1 from public.customers where id = item and updated_by = auth.uid() and name = 'Test developer edit');
  insert into public.skus (code, name, customer_id) values ('TEST-DEV-CRUD', 'Linked SKU', item)
    returning id into linked_sku;
  begin
    perform public.delete_master_record('customers', item);
    raise exception 'The application deleted a linked record';
  exception when foreign_key_violation then null;
  end;
  assert public.delete_master_record('skus', linked_sku);
  assert public.delete_master_record('customers', item);
  assert not exists (select 1 from public.customers where id = item);
  assert exists (select 1 from public.audit_log where record_id = item and changed_by = auth.uid() and action = 'delete');
end;
$$;

set local request.jwt.claim.sub = 'ab000000-0000-4000-8000-000000000002';
do $$
begin
  assert not public.has_position('warehouse');
  begin
    perform public.delete_master_record('customers', 'ab000000-0000-4000-8000-000000000001');
    raise exception 'Executive acquired developer master-data deletion';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'ab000000-0000-4000-8000-000000000003';
do $$
begin
  assert not public.is_active_staff();
  assert not public.has_position('warehouse');
end;
$$;

rollback;
