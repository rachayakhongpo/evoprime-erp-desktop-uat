// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import * as confirmation from '../../src/shared/ui/save-confirmation.js';
import { renderEmployeeAssessments } from '../../src/modules/people/employee-assessments.js';

it('allows a developer to submit a complete self assessment and separate open answers', async () => {
  const container = document.createElement('div');
  const confirm = vi.spyOn(confirmation, 'showSaveConfirmation').mockImplementation(() => {});
  document.body.append(container);
  const dataService = {
    list: vi.fn(async () => ({ ok: true, data: [] })),
    rpc: vi.fn(async () => ({ ok: true })),
  };
  const sessionStore = {
    getState: () => ({
      profile: { id: 'dev', fullName: 'Developer', realPositionCode: 'developer' },
    }),
  };
  await renderEmployeeAssessments(container, { kind: 'self' }, { dataService, sessionStore });
  const groups = container.querySelectorAll('[role="radiogroup"]');
  expect(groups).toHaveLength(5);
  groups.forEach((group, index) => {
    const radios = group.querySelectorAll('input[type="radio"]');
    expect(radios).toHaveLength(5);
    radios[index].checked = true;
  });
  const answers = container.querySelectorAll('textarea');
  answers[0].value = 'Work completed';
  answers[1].value = 'Tools needed';
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  expect(dataService.rpc).toHaveBeenCalledWith('save_employee_assessment_response', {
    target_employee: 'dev',
    answers: {
      accuracy: 1,
      deadline: 2,
      discipline: 3,
      confidentiality: 4,
      problem_solving: 5,
    },
    strengths_note: 'Work completed',
    support_note: 'Tools needed',
  });
  await vi.waitFor(() =>
    expect(confirm).toHaveBeenCalledWith(
      container,
      'คุณดำเนินการประเมินตนเองเรียบร้อยแล้ว',
      expect.any(Function),
      { compact: true }
    )
  );
  expect(container.querySelector('button[type="submit"]').disabled).toBe(true);
  confirm.mock.calls[0][2]();
  expect(location.hash).toBe('#/');
  confirm.mockRestore();
  container.remove();
});

it('keeps a previously submitted self assessment locked', async () => {
  const container = document.createElement('div');
  const dataService = {
    list: vi.fn(async (table) => ({
      ok: true,
      data: table === 'employee_self_checklists' ? [{ reviewer_id: 'dev' }] : [],
    })),
    rpc: vi.fn(),
  };
  const sessionStore = {
    getState: () => ({ profile: { id: 'dev', fullName: 'Developer' } }),
  };
  await renderEmployeeAssessments(container, { kind: 'self' }, { dataService, sessionStore });
  expect(container.querySelector('button[type="submit"]').disabled).toBe(true);
  expect(container.querySelector('textarea').disabled).toBe(true);
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  expect(dataService.rpc).not.toHaveBeenCalled();
});
