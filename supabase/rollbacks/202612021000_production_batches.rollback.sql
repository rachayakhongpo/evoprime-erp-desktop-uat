-- ถอย migration 21: ผลิต 3 ขั้น
-- คำเตือน: Batch ขั้นตอน ใบชั่ง การชิม รอบบรรจุ ปัญหาการผลิต และผล QC ระหว่างผลิตจะหาย
--          movement "ใช้ในการผลิต" (consume) ถูกลบด้วย → ยอด WIP กลับเป็นก่อนชั่ง/บรรจุ
--          สถานะใบสั่งผลิต/การ์ดตารางงานที่อัปเดตจากหน้างานไม่ย้อนกลับ
begin;
drop view if exists public.v_production_issues;
drop view if exists public.v_batch_tastings;
drop view if exists public.v_batch_weighings;
drop view if exists public.v_batch_packaging_targets;
drop view if exists public.v_batch_weighing_targets;
drop view if exists public.v_batch_steps;
drop view if exists public.v_production_batches;
drop function if exists public.resolve_production_issue(uuid, text);
drop function if exists public.report_production_issue(uuid, text, text, uuid, text[], text);
drop function if exists public.reopen_batch_step(uuid, text);
drop function if exists public.record_step_qc(uuid, boolean, uuid, jsonb, jsonb, text, text[], text);
drop function if exists public.finish_batch_step(uuid, jsonb, text);
drop function if exists public.record_packaging_use(uuid, uuid, uuid, numeric, text, text);
drop function if exists public.record_fill_round(uuid, integer, integer, numeric, text, text);
drop function if exists public.record_batch_tasting(uuid, text, boolean, text);
drop function if exists public.save_batch_step_parameters(uuid, jsonb);
drop function if exists public.record_batch_weighing(uuid, uuid, uuid, numeric, text, text[], text);
drop function if exists public.start_batch_step(uuid, text, uuid, text);
drop function if exists public.assign_batch_step(uuid, uuid, uuid);
drop function if exists public.create_production_batches(uuid);
drop function if exists public.consume_from_wip(uuid, uuid, uuid, numeric, text, text);
drop function if exists public.require_step_in_progress(uuid, text);
drop function if exists public.sync_plan_activity_status(uuid, text);
drop function if exists public.refresh_batch_status(uuid);
drop function if exists public.batch_weighing_target(uuid, uuid);

delete from public.attachments where entity_type in ('batch_weighing', 'production_issue')
  or (entity_type = 'qc_inspection' and entity_id in (select id from public.qc_inspections where batch_step_id is not null));
alter table public.batch_steps drop constraint if exists batch_steps_qc_inspection_fk;
delete from public.qc_inspection_values where inspection_id in (select id from public.qc_inspections where batch_step_id is not null);
delete from public.qc_inspections where batch_step_id is not null;
alter table public.qc_inspections drop constraint if exists qc_inspections_subject_check;
alter table public.qc_inspections drop column if exists batch_step_id;
alter table public.qc_inspections alter column lot_id set not null;

drop table if exists public.production_issues;
drop table if exists public.batch_packaging_uses;
drop table if exists public.batch_fill_rounds;
drop table if exists public.batch_tastings;
drop table if exists public.batch_step_parameters;
drop table if exists public.batch_weighing_deviations;
drop table if exists public.batch_weighings;
drop table if exists public.batch_steps;
drop table if exists public.production_batches;

alter table public.stock_movements disable trigger stock_movements_protect;
delete from public.stock_movements where movement_type = 'consume';
alter table public.stock_movements enable trigger stock_movements_protect;
alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch', 'receive_non_po', 'non_po_rejected'
));
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick'
));
delete from public.qc_form_fields where template_id in
  (select id from public.qc_form_templates where checkpoint in ('weighing', 'mixing', 'filling'));
delete from public.qc_form_templates where checkpoint in ('weighing', 'mixing', 'filling');
alter table public.qc_form_templates drop constraint qc_form_templates_checkpoint_check;
alter table public.qc_form_templates add constraint qc_form_templates_checkpoint_check
  check (checkpoint in ('receiving', 'fg_release'));
alter table public.inventory_settings drop column if exists weighing_tolerance_percent;
delete from supabase_migrations.schema_migrations where version = '202612021000';
commit;
