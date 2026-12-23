// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { renderQuotationPrintPage } from '../../src/modules/quotations/quotation-detail-page.js';

it('renders A4 header, customer and terms columns, total and signature blocks', async () => {
  const view = document.createElement('main');
  const quotation = {
    document_number: 'QT-TEST',
    customer_legal_name: 'ลูกค้าทดสอบ',
    status: 'draft',
    quoted_on: '2026-12-06',
    valid_until: '2026-12-31',
    payment_terms: 'มัดจำ 30%\nชำระส่วนที่เหลือก่อนส่ง',
    subtotal: 100,
    vat_amount: 7,
    vat_percent: 7,
    total_amount: 107,
  };
  await renderQuotationPrintPage(
    view,
    { id: 'q1' },
    {
      sessionStore: { getState: () => ({ profile: { positionCode: 'executive' } }) },
      dataService: {
        list: async () => ({ ok: true, data: [{ name: 'EVO Prime' }] }),
        getById: async () => ({ ok: true, data: quotation }),
        rpc: async () => ({ ok: true, data: [] }),
      },
    }
  );
  const paper = view.querySelector('.quotation-paper');
  const [customer, dates] = paper.querySelectorAll('.quotation-paper-column');
  expect(customer.textContent).toContain('ลูกค้าทดสอบ');
  expect(dates.textContent).toContain(quotation.payment_terms);
  expect(paper.querySelector('img').getAttribute('src')).toBe('/evo-prime-logo-v45.webp');
  expect(paper.querySelector('.a4-doctype').textContent).toContain('QT-TEST');
  expect(paper.querySelector('.quotation-totals').textContent).toContain('107.00');
  expect(paper.querySelectorAll('.a4-sign-box')).toHaveLength(2);
});
