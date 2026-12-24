update public.rd_handoffs set stage = 'trial', trial_id = null, trial_updated_at = null
where stage = 'tasting_approval';
drop trigger rd_tasting_approval_queue on public.rd_trial_reviews;
drop function public.queue_rd_tasting_approval();
drop function public.decide_rd_tasting_gate(uuid,boolean,text);
drop function public.save_employee_assessment(uuid,smallint,smallint,smallint,text);
drop table public.employee_assessments;
notify pgrst, 'reload schema';
