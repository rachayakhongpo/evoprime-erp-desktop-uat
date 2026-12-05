-- ถอย migration 22: เลข Batch แบบเดิม · ขั้นชั่งต้องรอ QC · บรรจุไม่ตัดบรรจุภัณฑ์อัตโนมัติ
-- คำเตือน: Batch ที่สร้างแบบใหม่คงเลขเดิม · ขั้นชั่งที่ถูกปล่อยผ่านไม่ย้อนกลับ · บรรจุภัณฑ์ที่ตัดอัตโนมัติไปแล้วยังอยู่
begin;
create or replace function public.create_production_batches(target_order_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  production_order public.production_orders;
  default_room uuid;
  batch_row public.production_batches;
  next_index integer;
  created integer := 0;
begin
  if not public.has_position('executive', 'factory_manager', 'planner', 'production') then
    raise exception 'สร้าง Batch ได้เฉพาะผลิต วางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into production_order from public.production_orders where id = target_order_id for update;
  if production_order.id is null or production_order.status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตปิด/ยกเลิกแล้ว หรือไม่พบ' using errcode = 'check_violation';
  end if;
  select production_room_id into default_room from public.plan_activities
  where production_order_id = target_order_id and activity_type = 'mixing' and status <> 'cancelled' and production_room_id is not null
  order by planned_start limit 1;
  for next_index in 1 .. production_order.planned_batch_count loop
    if not exists (select 1 from public.production_batches where production_order_id = target_order_id and batch_index = next_index) then
      insert into public.production_batches (batch_number, production_order_id, batch_index, production_room_id, created_by)
      values ('B-' || regexp_replace(production_order.document_number, '^[A-Z]+-', '') || '-' || next_index,
              target_order_id, next_index, default_room, auth.uid())
      returning * into batch_row;
      insert into public.batch_steps (batch_id, step_type, step_order, production_room_id, created_by)
      values (batch_row.id, 'weighing', 1, default_room, auth.uid()),
             (batch_row.id, 'mixing', 2, default_room, auth.uid()),
             (batch_row.id, 'filling', 3, default_room, auth.uid());
      created := created + 1;
    end if;
  end loop;
  return created;
end;
$$;

create or replace function public.finish_batch_step(target_step_id uuid, deviation_reasons jsonb default '{}'::jsonb, device text default null)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  tolerance numeric;
  target_row record;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'จบขั้นได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into step from public.batch_steps where id = target_step_id for update;
  if step.id is null or step.status <> 'in_progress' then
    raise exception 'ขั้นนี้ไม่ได้อยู่ระหว่างทำ' using errcode = 'check_violation';
  end if;
  if step.step_type = 'weighing' then
    select weighing_tolerance_percent into tolerance from public.inventory_settings limit 1;
    for target_row in
      select quantity.material_id, material.code, sum(quantity.quantity_per_batch) as target_quantity,
             coalesce((select sum(weighing.weighed_quantity) from public.batch_weighings as weighing
                       where weighing.batch_step_id = target_step_id and weighing.material_id = quantity.material_id), 0) as weighed
      from public.production_batches as batch
      join public.production_orders as production_order on production_order.id = batch.production_order_id
      join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
      join public.bom_items as item on item.id = quantity.bom_item_id and item.usage_basis = 'per_batch'
      join public.materials as material on material.id = quantity.material_id
      where batch.id = step.batch_id
      group by quantity.material_id, material.code
    loop
      if target_row.weighed = 0 then
        raise exception using errcode = 'check_violation', message = 'ยังไม่ได้ชั่ง ' || target_row.code;
      end if;
      if abs(target_row.weighed - target_row.target_quantity) > target_row.target_quantity * coalesce(tolerance, 1) / 100 then
        if nullif(btrim(coalesce(deviation_reasons ->> target_row.material_id::text,
               (select string_agg(weighing.deviation_reason, ' · ') from public.batch_weighings as weighing
                where weighing.batch_step_id = target_step_id and weighing.material_id = target_row.material_id))), '') is null then
          raise exception using errcode = 'check_violation',
            message = target_row.code || ' ชั่งต่างจากเป้าเกิน ' || trim(to_char(coalesce(tolerance, 1), 'FM990.##')) || '% — ใส่เหตุผล';
        end if;
        insert into public.batch_weighing_deviations (batch_step_id, material_id, target_quantity, weighed_quantity, deviation_percent, reason, created_by)
        values (target_step_id, target_row.material_id, target_row.target_quantity, target_row.weighed,
                round((target_row.weighed - target_row.target_quantity) / target_row.target_quantity * 100, 2),
                coalesce(nullif(btrim(deviation_reasons ->> target_row.material_id::text), ''),
                  (select string_agg(weighing.deviation_reason, ' · ') from public.batch_weighings as weighing
                   where weighing.batch_step_id = target_step_id and weighing.material_id = target_row.material_id)),
                auth.uid())
        on conflict (batch_step_id, material_id) do nothing;
      end if;
    end loop;
  elsif step.step_type = 'filling' and not exists (select 1 from public.batch_fill_rounds where batch_step_id = target_step_id) then
    raise exception 'ยังไม่ได้บันทึกรอบบรรจุ' using errcode = 'check_violation';
  end if;
  update public.batch_steps
  set status = 'qc_pending', finished_at = now(), finished_by = auth.uid(), device = left(nullif(btrim(finish_batch_step.device), ''), 300)
  where id = target_step_id
  returning * into step;
  return step;
end;
$$;

create or replace function public.record_fill_round(
  target_step_id uuid,
  filled_units integer,
  waste_units integer default 0,
  waste_powder_quantity numeric default 0,
  note text default null,
  device text default null
)
returns public.batch_fill_rounds
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  saved_row public.batch_fill_rounds;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'บันทึกการบรรจุได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  step := public.require_step_in_progress(target_step_id, 'filling');
  if coalesce(filled_units, 0) <= 0 and coalesce(waste_units, 0) <= 0 then
    raise exception 'กรอกจำนวนที่บรรจุได้' using errcode = 'check_violation';
  end if;
  insert into public.batch_fill_rounds (batch_step_id, round_number, filled_units, waste_units, waste_powder_quantity, note, device, created_by)
  values (target_step_id,
          coalesce((select max(round_number) from public.batch_fill_rounds where batch_step_id = target_step_id), 0) + 1,
          coalesce(record_fill_round.filled_units, 0), coalesce(record_fill_round.waste_units, 0),
          coalesce(record_fill_round.waste_powder_quantity, 0), nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  return saved_row;
end;
$$;
drop function if exists public.consume_packaging_for_fill(uuid, integer, integer, text);
update public.qc_form_templates set is_active = true
where checkpoint = 'weighing' and version = (select max(version) from public.qc_form_templates where checkpoint = 'weighing')
  and not exists (select 1 from public.qc_form_templates where checkpoint = 'weighing' and is_active);
delete from supabase_migrations.schema_migrations where version = '202612031000';
commit;
