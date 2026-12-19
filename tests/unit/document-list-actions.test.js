// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { quotationCard } from '../../src/modules/quotations/quotation-list-page.js';

it('keeps the pencil slot disabled and displays a single status for a pending QT', () => {
  const quote = {
    id: 'qt',
    document_number: 'QT-01',
    customer_name: 'ทดสอบ',
    effective_status: 'draft',
    price_approval_status: 'pending',
    valid_until: '2027-01-01',
  };
  const card = quotationCard(quote);
  const actions = card.querySelector('.record-list-actions');
  expect(actions.children.length).toBe(2);
  expect(actions.firstElementChild.getAttribute('href')).toBe('#/quotations/qt');
  expect(actions.lastElementChild.disabled).toBe(true);
  expect(card.querySelector('.document-list-status').textContent).toBe('รอผู้บริหารอนุมัติ');
  expect(card.querySelectorAll('.chip').length).toBe(1);
  expect(
    quotationCard(quote, true)
      .querySelector('.record-list-actions a:last-child')
      .getAttribute('href')
  ).toBe('#/quotations/qt/edit');
});
