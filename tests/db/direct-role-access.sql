begin;

insert into auth.users (id, email)
values ('de000000-0000-4000-8000-000000000001', 'test-developer@example.invalid'),
       ('de000000-0000-4000-8000-000000000002', 'test-executive@example.invalid'),
       ('de000000-0000-4000-8000-000000000003', 'test-employee@example.invalid');

update public.profiles set position_code = 'developer' where id = 'de000000-0000-4000-8000-000000000001';
update public.profiles set position_code = 'executive' where id = 'de000000-0000-4000-8000-000000000002';
update public.profiles set position_code = 'warehouse' where id = 'de000000-0000-4000-8000-000000000003';

set local role authenticated;
set local request.jwt.claim.sub = 'de000000-0000-4000-8000-000000000001';
do $$
begin
  assert public.real_position_code() = 'developer';
  assert public.current_position_code() = 'executive';
  assert public.is_read_only_user();
  assert public.can_see_billing() and public.can_see_formula_percentages() and public.can_see_rd();
  assert not has_function_privilege(current_user, 'public.set_view_as_position(text)', 'EXECUTE');

  perform public.update_employee_access(
    'de000000-0000-4000-8000-000000000003', 'Sandbox Employee', null, null, 'qc', true
  );
  assert exists (select 1 from public.profiles where id = 'de000000-0000-4000-8000-000000000003'
    and position_code = 'qc' and full_name = 'Sandbox Employee');
  assert exists (select 1 from public.audit_log
    where changed_by = auth.uid() and record_id = 'de000000-0000-4000-8000-000000000003'
      and acting_as_position is null);
  begin
    perform public.update_employee_access(
      'de000000-0000-4000-8000-000000000003', 'Sandbox Employee', null, null, 'executive', true
    );
    raise exception 'Privilege escalation was accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.customers set name = name where false;
    raise exception 'A developer business-data write was accepted';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'de000000-0000-4000-8000-000000000002';
do $$
begin
  assert public.current_position_code() = 'executive' and public.can_see_billing();
  begin
    perform public.update_employee_access(
      'de000000-0000-4000-8000-000000000003', 'Sandbox Employee', null, null, 'warehouse', true
    );
    raise exception 'An executive permission change was accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.profiles set position_code = 'warehouse'
    where id = 'de000000-0000-4000-8000-000000000003';
    raise exception 'Direct profile updates were permitted';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'de000000-0000-4000-8000-000000000003';
do $$
begin
  assert public.current_position_code() = 'qc';
  assert not public.can_see_billing();
end;
$$;

rollback;
