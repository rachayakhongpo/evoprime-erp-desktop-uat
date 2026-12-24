// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { rdWorkflowPanel } from '../../src/modules/rd/rd-workflow-page.js';

it('only exposes the pre-tasting decision to an executive and calls the gate RPC', async () => {
  const flow = { project_id: 'project-1', stage: 'tasting_approval' };
  const rpc = vi.fn(async () => ({ ok: true }));
  const reload = vi.fn();
  const render = (realPositionCode, positionCode = realPositionCode) =>
    rdWorkflowPanel(
      flow,
      [],
      [],
      {
        sessionStore: { getState: () => ({ profile: { realPositionCode, positionCode } }) },
        dataService: { rpc },
      },
      reload
    );
  expect(render('rd').querySelector('button')).toBeNull();
  expect(render('developer', 'executive').querySelector('button')).toBeNull();
  const executive = render('executive');
  const approve = [...executive.querySelectorAll('button')].find(
    ({ textContent }) => textContent === 'อนุมัติส่งทีมชิม'
  );
  approve.click();
  expect(rpc).toHaveBeenCalledWith('decide_rd_tasting_gate', {
    target_project: 'project-1',
    approve: true,
    note: null,
  });
  await vi.waitFor(() => expect(reload).toHaveBeenCalledOnce());
});
