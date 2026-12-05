begin;

insert into auth.users (id, email) values
  ('ae000000-0000-4000-8000-000000000001', 'developer@example.invalid'),
  ('ae000000-0000-4000-8000-000000000002', 'executive@example.invalid');
update public.profiles set position_code = 'developer' where id = 'ae000000-0000-4000-8000-000000000001';
update public.profiles set position_code = 'executive' where id = 'ae000000-0000-4000-8000-000000000002';

do $$
begin
  begin
    insert into auth.users (email, raw_app_meta_data) values (
      'denied@example.invalid',
      '{"erp_initial_position":"qc","erp_created_by":"ae000000-0000-4000-8000-000000000002"}'
    );
    raise exception 'Executive account creation was accepted';
  exception when insufficient_privilege then null;
  end;
end;
$$;

insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data, encrypted_password)
values ('ae000000-0000-4000-8000-000000000003', 'employee@example.invalid', '{"full_name":"Test Employee"}',
  '{"erp_initial_position":"qc","erp_created_by":"ae000000-0000-4000-8000-000000000001"}', 'first-hash');

set local role authenticated;
set local request.jwt.claim.sub = 'ae000000-0000-4000-8000-000000000003';
do $$
begin
  assert exists (select 1 from public.profiles where id = auth.uid() and must_change_password);
  assert public.current_position_code() is null;
  assert not public.is_active_staff();
  begin
    perform public.update_my_full_name('Unexpected name');
    raise exception 'A pending account modified its profile';
  exception when insufficient_privilege then null;
  end;
end;
$$;

reset role;
update auth.users set encrypted_password = 'new-hash' where id = 'ae000000-0000-4000-8000-000000000003';

set local role authenticated;
do $$
begin
  assert public.current_position_code() = 'qc';
  assert public.is_active_staff();
  assert public.update_my_full_name('  Updated Name  ') = 'Updated Name';
  assert exists (select 1 from public.profiles where id = auth.uid() and full_name = 'Updated Name');
end;
$$;

set local request.jwt.claim.sub = 'ae000000-0000-4000-8000-000000000001';
do $$
begin
  assert public.update_my_full_name('Updated Developer') = 'Updated Developer';
  assert public.real_position_code() = 'developer';
end;
$$;

rollback;
