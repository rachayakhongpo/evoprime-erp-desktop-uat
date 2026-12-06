begin;

create table if not exists public.uat_role_master_permissions (
  position_code text not null references public.positions(code),
  resource text not null check (resource in ('customers','suppliers','skus','company_profile')),
  can_view boolean not null default true,
  can_add boolean not null default true,
  can_edit boolean not null default true,
  primary key (position_code, resource)
);
alter table public.uat_role_master_permissions enable row level security;
revoke all on public.uat_role_master_permissions from public, anon, authenticated;
grant select, insert, update on public.uat_role_master_permissions to authenticated;
drop policy if exists developer_manage_master_permissions on public.uat_role_master_permissions;
create policy developer_manage_master_permissions on public.uat_role_master_permissions
  for all to authenticated
  using (public.real_position_code() = 'developer')
  with check (public.real_position_code() = 'developer' and position_code <> 'developer');

create or replace function public.uat_master_permission(resource_name text, operation text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select case
    when public.real_position_code() = 'developer' then true
    when public.real_position_code() is null then false
    else coalesce((
      select case operation when 'view' then rule.can_view
        when 'add' then rule.can_view and rule.can_add
        when 'edit' then rule.can_view and rule.can_edit
        else false end
      from public.uat_role_master_permissions rule
      where rule.position_code = public.real_position_code() and rule.resource = resource_name
    ), true)
  end;
$$;
revoke all on function public.uat_master_permission(text,text) from public, anon;
grant execute on function public.uat_master_permission(text,text) to authenticated;

create or replace function public.save_uat_master_permissions(target_position text, rules jsonb)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  if public.real_position_code() is distinct from 'developer' or target_position = 'developer' then
    raise exception 'รายการนี้แก้ไขได้เฉพาะผู้พัฒนาระบบ' using errcode = '42501';
  end if;
  insert into public.uat_role_master_permissions(position_code, resource, can_view, can_add, can_edit)
  select target_position, rule.resource, rule.can_view, rule.can_add, rule.can_edit
  from jsonb_to_recordset(rules) as rule(resource text, can_view boolean, can_add boolean, can_edit boolean)
  on conflict (position_code, resource) do update set
    can_view = excluded.can_view, can_add = excluded.can_add, can_edit = excluded.can_edit;
end;
$$;
revoke all on function public.save_uat_master_permissions(text,jsonb) from public, anon;
grant execute on function public.save_uat_master_permissions(text,jsonb) to authenticated;

do $$
declare relation text;
begin
  foreach relation in array array['customers','suppliers','skus','company_profile'] loop
    execute format('drop policy if exists uat_master_view on public.%I', relation);
    execute format('drop policy if exists uat_master_add on public.%I', relation);
    execute format('drop policy if exists uat_master_edit on public.%I', relation);
    execute format('create policy uat_master_view on public.%I as restrictive for select to authenticated using (public.uat_master_permission(%L, ''view''))', relation, relation);
    execute format('create policy uat_master_add on public.%I as restrictive for insert to authenticated with check (public.uat_master_permission(%L, ''add''))', relation, relation);
    execute format('create policy uat_master_edit on public.%I as restrictive for update to authenticated using (public.uat_master_permission(%L, ''edit'')) with check (public.uat_master_permission(%L, ''edit''))', relation, relation, relation);
  end loop;
end;
$$;

create or replace function public.decide_quotation_price(target_quotation_id uuid, approve boolean, note text default null, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  clean_note text := nullif(btrim(note), '');
begin
  if public.real_position_code() is distinct from 'executive' then
    raise exception 'อนุมัติใบเสนอราคาได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' or saved.price_approval_status <> 'pending' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติ' using errcode = 'check_violation';
  end if;
  if approve is null then
    raise exception 'เลือกผลการพิจารณา' using errcode = 'invalid_parameter_value';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  update public.quotations
  set price_approval_status = case when approve then 'approved' else 'rejected' end,
      price_decided_at = now(), price_decided_by = auth.uid(),
      price_decision_device = left(nullif(btrim(device), ''), 300), price_decision_note = clean_note
  where id = saved.id
  returning * into saved;
  if saved.approval_requested_by is not null then
    insert into public.quotation_decision_alerts (recipient_id, quotation_id, document_number, approved, decision_note)
    values (saved.approval_requested_by, saved.id, saved.document_number, approve, clean_note);
  end if;
  return saved;
end;
$$;

commit;
