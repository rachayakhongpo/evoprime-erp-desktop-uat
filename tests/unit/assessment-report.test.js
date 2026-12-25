// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { renderAssessmentReport } from '../../src/modules/people/assessment-report.js';

it('groups original responses locally and updates when selecting an empty month', async () => {
  const employee = {
    employee_name: 'Employee A',
    self_pct: 80,
    peer_pct: 90,
    peer_count: 1,
    comments: [
      { self: true, strengths: 'ส่งงานตรงเวลา', improvement: 'ระบบช้า' },
      { self: false, strengths: ' ส่งงานตรงเวลา ', improvement: 'แจ้งสถานะงาน' },
    ],
  };
  const container = document.createElement('div');
  const dataService = {
    rpc: vi.fn(async (name, params) => ({
      ok: true,
      data:
        name === 'people_assessment_summary'
          ? [{ active_employees: 2, self_submitted: 1, peer_submitted: 1, peer_reviewers: 1 }]
          : params.report_month === '2026-01-01'
            ? []
            : [
                employee,
                { employee_name: 'Employee B', comments: [{ strengths: 'ช่วยเพื่อนร่วมงาน' }] },
                { employee_name: 'No Answers', comments: [] },
              ],
    })),
    invokeFunction: vi.fn(),
  };
  await renderAssessmentReport(container, {}, { dataService });
  const selector = container.querySelector('select');
  expect([...selector.options].map(({ textContent }) => textContent)).toEqual([
    'เลือกชื่อพนักงาน',
    'Employee A',
    'Employee B',
  ]);
  expect(container.querySelectorAll('.assessment-ai-card')).toHaveLength(0);
  selector.value = '0';
  selector.dispatchEvent(new Event('change'));
  const cards = container.querySelectorAll('.assessment-ai-card');
  expect(cards).toHaveLength(1);
  const strengths = cards[0].querySelectorAll('dd')[0];
  expect(strengths.querySelectorAll('li')).toHaveLength(1);
  expect(strengths.textContent).toContain('ประเมินตนเอง / เพื่อนร่วมงาน');
  expect(cards[0].textContent).toContain('ระบบช้า');
  expect(cards[0].querySelector('details').open).toBe(false);
  cards[0].querySelector('summary').click();
  expect(cards[0].querySelector('details').open).toBe(true);
  expect(dataService.invokeFunction).not.toHaveBeenCalled();

  selector.value = '1';
  selector.dispatchEvent(new Event('change'));
  expect(container.querySelectorAll('.assessment-ai-card')).toHaveLength(1);
  expect(container.querySelector('.assessment-ai-card').textContent).toContain('ช่วยเพื่อนร่วมงาน');
  expect(container.querySelector('.assessment-ai-card').textContent).not.toContain('ระบบช้า');

  container.querySelector('input[type="month"]').value = '2026-01';
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  await vi.waitFor(() => expect(container.textContent).toContain('ยังไม่มีคำตอบปลายเปิดในรอบนี้'));
  expect(container.querySelectorAll('.assessment-ai-card')).toHaveLength(0);
  expect(dataService.invokeFunction).not.toHaveBeenCalled();
});
