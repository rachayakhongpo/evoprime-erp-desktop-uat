drop trigger rd_project_sync_handoff on public.rd_projects;
drop function public.sync_rd_handoff();
drop function public.advance_rd_handoff(uuid,text,text,uuid,date,integer,text);
drop table public.rd_handoff_events;
drop table public.rd_handoffs;
