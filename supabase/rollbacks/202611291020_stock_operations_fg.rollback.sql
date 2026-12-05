-- ถอย migration 15: ย้ายห้อง · คืนจาก WIP · ปรับยอด · FG ชั่วคราว
-- คำเตือน: คำขอปรับยอดและประวัติยืนยันยอด FG จะหาย (movement ที่สร้างไปแล้วยังอยู่จนถอย migration 13)
begin;
drop view if exists public.v_fg_stock_confirmations;
drop view if exists public.v_fg_stock_summary;
drop view if exists public.v_stock_adjustments;
drop function if exists public.confirm_fg_count(jsonb, text, text);
drop function if exists public.dispatch_fg(uuid, numeric, text, text, text[], text);
drop function if exists public.receive_fg_lot(uuid, smallint, numeric, uuid, text, text, text[], text);
drop function if exists public.require_manual_fg_enabled();
drop function if exists public.decide_stock_adjustment(uuid, boolean, text, text);
drop function if exists public.request_stock_adjustment(uuid, uuid, numeric, text, text, text[], text);
drop function if exists public.apply_stock_adjustment(public.stock_adjustments, text);
drop function if exists public.return_from_wip(uuid, uuid, uuid, numeric, text, text, text[], text);
drop function if exists public.transfer_stock(uuid, uuid, uuid, numeric, text, text, text[], text);
alter table public.stock_movements drop constraint if exists stock_movements_adjustment_fk;
drop table if exists public.fg_stock_confirmations;
drop table if exists public.stock_adjustments;
delete from supabase_migrations.schema_migrations where version = '202611291020';
commit;
