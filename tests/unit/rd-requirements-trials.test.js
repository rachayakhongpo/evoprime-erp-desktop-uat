// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { rdRequirementPanel, rdTrialReviewPanel } from '../../src/modules/rd/rd-requirements.js';
import { createPhotoInput } from '../../src/shared/ui/photo-input.js';

const contextFor = (positionCode) => ({
  sessionStore: { getState: () => ({ profile: { positionCode } }) },
});

it('shows the requested Requirement change only as pending and reserves decisions for executives', () => {
  const requirements = [
    { id: 'old', formula: 'รสส้ม', packaging: 'ซอง', status: 'approved' },
    { id: 'new', formula: 'รสมะนาว', packaging: 'ขวด', status: 'pending' },
  ];
  const render = (position) =>
    rdRequirementPanel(
      { id: 'rd-1' },
      { stage: 'trial' },
      requirements,
      contextFor(position),
      () => {}
    );
  expect(render('rd').textContent).toContain('รสส้ม');
  expect(render('rd').textContent).not.toContain('อนุมัติคำขอ');
  expect(render('executive').textContent).toContain('อนุมัติคำขอ');
});

it('allows an incomplete trial to fail but disables sending it to tasting', () => {
  const panel = rdTrialReviewPanel(
    { id: 'rd-1' },
    [{ id: 'trial-1', round_number: 1, is_complete: false, unlinked_count: 0 }],
    [],
    contextFor('rd'),
    () => {}
  );
  const [pass, fail] = panel.querySelectorAll('button');
  expect(pass.disabled).toBe(true);
  expect(fail.disabled).toBe(false);
});

it('shows file names and keeps multiple selections across picker openings', () => {
  const photos = createPhotoInput({ showSelection: true });
  const input = photos.element.querySelector('input[type=file]');
  for (const name of ['sample-1.png', 'sample-2.png']) {
    Object.defineProperty(input, 'files', {
      configurable: true,
      value: [new File(['test'], name)],
    });
    input.dispatchEvent(new Event('change'));
  }
  expect(input.multiple).toBe(true);
  expect(photos.getFiles().map((file) => file.name)).toEqual(['sample-1.png', 'sample-2.png']);
  expect(photos.element.textContent).toContain('เลือกแล้ว 2 รูป');
  expect(photos.element.textContent).toContain('sample-2.png');
});
