// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { rdWorkflowPanel } from '../../src/modules/rd/rd-workflow-page.js';

const contextFor = (positionCode) => ({
  sessionStore: { getState: () => ({ profile: { positionCode } }) },
});
const flow = { project_id: 'rd-1', stage: 'plan_approval' };

it('shows separate team approvals and prevents the same team from approving twice', () => {
  const events = [
    { action: 'plan', actor_role: 'planner', created_at: '2026-12-21T03:00:00Z' },
    { action: 'plan_approve', actor_role: 'production', created_at: '2026-12-21T04:00:00Z' },
  ];
  const production = rdWorkflowPanel(flow, events, [], contextFor('planner'), () => {});
  const rd = rdWorkflowPanel(flow, events, [], contextFor('rd'), () => {});
  const warehouse = rdWorkflowPanel(flow, events, [], contextFor('warehouse'), () => {});
  const canApprove = (panel) =>
    [...panel.querySelectorAll('button')].some(
      ({ textContent }) => textContent === 'อนุมัติแผนผลิต'
    );
  expect(canApprove(production)).toBe(false);
  expect(canApprove(rd)).toBe(true);
  expect(canApprove(warehouse)).toBe(false);
  expect(rd.textContent).toContain('ผลิต · อนุมัติแล้ว');
});

it('shows shortage reporting to warehouse and purchase confirmation to purchasing', () => {
  const warehouse = rdWorkflowPanel(
    { ...flow, stage: 'stock_check' },
    [],
    [],
    contextFor('warehouse'),
    () => {}
  );
  const purchasing = rdWorkflowPanel(
    { ...flow, stage: 'purchasing' },
    [],
    [],
    contextFor('purchasing'),
    () => {}
  );
  expect(warehouse.textContent).toContain('ส่งรายการของขาดให้จัดซื้อ');
  expect(purchasing.textContent).toContain('เลขใบขอซื้อที่มี PO อนุมัติแล้ว');
});
