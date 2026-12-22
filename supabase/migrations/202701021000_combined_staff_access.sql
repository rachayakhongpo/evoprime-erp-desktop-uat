-- Retain the primary identity and grant business access through all assigned positions.
create function public.staff_business_positions()
returns table(position_code text)
language sql stable security definer set search_path = ''
as $$
  select case when root.code = 'developer' then 'executive' else root.code end
  from (select public.real_position_code() as code) root where root.code is not null
  union
  select grant_row.position_code from public.staff_secondary_positions grant_row
  where grant_row.employee_id = auth.uid()
    and public.real_position_code() not in ('developer')
$$;
revoke all on function public.staff_business_positions() from public,anon,authenticated;

create or replace function public.current_position_code()
returns text language sql stable security definer set search_path = ''
as $$
  select case public.real_position_code()
    when 'developer' then 'executive'
    else public.real_position_code()
  end
$$;

create or replace function public.has_position(variadic allowed_position_codes text[])
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from public.staff_business_positions() business
                where business.position_code = any(allowed_position_codes))
    or (coalesce(array_length(allowed_position_codes, 1), 0) > 0
        and coalesce(public.real_position_code() = 'developer', false))
$$;

revoke execute on function public.switch_staff_position(text) from public,anon,authenticated;
do $$
begin
  if to_regclass('public.uat_role_menu_settings') is not null then
    execute 'alter policy read_effective_role_menu_settings on public.uat_role_menu_settings using (public.has_position(position_code))';
  end if;
  if to_regprocedure('public.uat_master_permission(text,text)') is not null then
    execute $policy$
      create or replace function public.uat_master_permission(resource_name text, operation text)
      returns boolean language sql stable security definer set search_path = ''
      as $access$
        select case when public.real_position_code() = 'developer' then true else exists (
          select 1 from public.staff_business_positions() as pos
          left join public.uat_role_master_permissions as rule
            on rule.position_code = pos.position_code and rule.resource = resource_name
          where (operation <> 'view' or resource_name <> 'suppliers'
            or pos.position_code in ('executive','rd','purchasing','warehouse','qc','planner',
                                     'factory_manager','finance','chief_accountant'))
            and (operation = 'view' or pos.position_code = any(case resource_name
            when 'customers' then array['executive','sales','planner','finance','chief_accountant']
            when 'suppliers' then array['executive','purchasing','finance','chief_accountant','factory_manager']
            when 'skus' then array['executive','sales','planner']
            when 'company_profile' then array['executive']
            else array[pos.position_code] end))
            and coalesce(rule.can_view,true)
            and case operation when 'view' then true
              when 'add' then coalesce(rule.can_add,true)
              when 'edit' then coalesce(rule.can_edit,true) else false end
        ) end
      $access$
    $policy$;
  end if;
end;
$$;

-- A multi-department employee can perform each eligible R&D step.
-- A signature on a given production plan still requires a distinct employee.
create function public.rd_handoff_actor(action text, stage text default null)
returns text language sql stable security definer set search_path = ''
as $$
  select p.position_code from public.staff_business_positions() p
  where p.position_code = any(case
    when action in ('executive_approve','requirement_decide') or
      (action = 'revise' and stage = 'executive_review') then array['executive']
    when action in ('plan','start') then array['production','planner','factory_manager']
    when action in ('plan_approve','plan_revise') then array['production','planner','factory_manager','rd','executive']
    when action in ('stock_ready','shortage','received') then array['warehouse']
    when action = 'ordered' then array['purchasing']
    else array['rd','executive'] end)
  order by (p.position_code = public.real_position_code()) desc,
    p.position_code limit 1
$$;
revoke all on function public.rd_handoff_actor(text,text) from public,anon,authenticated;

do $$
declare body text;
begin
  body := pg_get_functiondef('public.advance_rd_handoff_core(uuid,text,text,uuid,date,integer,text)'::regprocedure);
  body := replace(body, 'actor text := public.current_position_code();', 'actor text;');
  body := replace(body, 'if flow.project_id is null or project.status = ''closed'' then',
    'actor := case when public.real_position_code() = ''developer'' then ''developer'' else public.rd_handoff_actor(operation, flow.stage) end;
     if flow.project_id is null or project.status = ''closed'' then');
  body := replace(body, 'and e.actor_role = actor) then',
    'and (e.actor_role = actor or e.actor_id = auth.uid())) then');
  execute body;
end;
$$;

create or replace function public.check_rd_action_permission(action_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare allowed boolean;
begin
  if public.real_position_code() is distinct from 'developer'
     and to_regclass('public.uat_role_menu_settings') is not null then
    execute 'select (rules -> ''/rd-actions'' ->> $1)::boolean from public.uat_role_menu_settings where position_code = $2'
    into allowed using action_key, public.rd_handoff_actor(action_key);
    if allowed is false then
      raise exception 'บัญชีนี้ไม่มีสิทธิ์ทำรายการ R&D นี้' using errcode = 'insufficient_privilege';
    end if;
  end if;
end;
$$;
