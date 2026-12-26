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
  expect(groups).toHaveLength(37);
  groups.forEach((group, index) => {
    const radios = group.querySelectorAll('input[type="radio"]');
    expect(radios).toHaveLength(6);
    radios[index % 6].checked = true;
  });
  const sectionNotes = container.querySelectorAll('.assessment-criteria textarea');
  expect(sectionNotes).toHaveLength(8);
  sectionNotes[0].value = 'ตัวอย่างของหมวดแรก';
  const sections = container.querySelectorAll('.assessment-criteria details');
  expect(sections[0].open).toBe(true);
  const nextSummary = sections[1].querySelector('summary');
  nextSummary.scrollIntoView = vi.fn();
  nextSummary.click();
  expect(sections[0].open).toBe(false);
  expect(sections[1].open).toBe(true);
  await vi.waitFor(() =>
    expect(nextSummary.scrollIntoView).toHaveBeenCalledWith({
      block: 'start',
      inline: 'nearest',
      behavior: 'instant',
    })
  );
  sections[0].querySelector('summary').click();
  expect(sections[1].open).toBe(false);
  expect(sectionNotes[0].value).toBe('ตัวอย่างของหมวดแรก');
  const answers = container.querySelectorAll('.assessment-questions textarea');
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  expect(dataService.rpc).not.toHaveBeenCalled();
  expect(answers[0].getAttribute('aria-invalid')).toBe('true');
  answers.forEach((answer) => {
    answer.value = 'N/A';
  });
  answers[0].value = 'Work completed';
  answers[1].value = 'Tools needed';
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  expect(dataService.rpc).toHaveBeenCalledWith('save_employee_assessment_360', {
    target_employee: 'dev',
    answers: Object.fromEntries(
      Array.from({ length: 37 }, (_, i) => [`common_${i + 1}`, i % 6 === 5 ? null : (i % 6) + 1])
    ),
    notes: {
      ...Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`open_${i + 1}`, 'N/A'])),
      section_common_1: 'ตัวอย่างของหมวดแรก',
      open_1: 'Work completed',
      open_2: 'Tools needed',
    },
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
