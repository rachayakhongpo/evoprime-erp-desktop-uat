// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { renderQuotationDetailPage } from '../../src/modules/quotations/quotation-detail-page.js';

it('points to price entry before suggesting that a draft be sent', async () => {
  const container = document.createElement('main');
  const quotation = {
    document_number: 'QT-TEST',
    customer_name: 'ลูกค้าทดสอบ',
    status: 'draft',
    effective_status: 'draft',
    quoted_on: '2026-12-06',
    valid_until: '2026-12-31',
    missing_price_count: 1,
  };
  const sessionStore = { getState: () => ({ profile: { positionCode: 'executive' } }) };
  const dataService = {
    getById: async () => ({ ok: true, data: quotation }),
    rpc: async () => ({ ok: true, data: [] }),
  };

  await renderQuotationDetailPage(container, { id: 'quote' }, { sessionStore, dataService });
  expect(container.querySelector('.workflow-next a.quiet-icon-action')).toBeNull();
  expect(container.querySelector('.workflow-next').textContent).toContain('ใส่ราคา');
  expect(container.querySelector('.workflow-next').textContent).not.toContain('ส่งใบเสนอราคา');
});

it('shows permitted document operations without an expandable menu', async () => {
  const container = document.createElement('main');
  const quotation = {
    document_number: 'PI-TEST',
    customer_name: 'ลูกค้าทดสอบ',
    status: 'draft',
    effective_status: 'draft',
    quoted_on: '2026-12-06',
    valid_until: '2026-12-31',
    missing_price_count: 0,
  };
  const sessionStore = { getState: () => ({ profile: { positionCode: 'executive' } }) };
  const dataService = {
    getById: async () => ({ ok: true, data: quotation }),
    rpc: async () => ({ ok: true, data: [] }),
  };
  await renderQuotationDetailPage(container, { id: 'quote' }, { sessionStore, dataService });
  const toolbar = container.querySelector('.quotation-action-bar');
  expect(toolbar.closest('details')).toBeNull();
  expect(toolbar.textContent).toContain('คัดลอกเป็นใบใหม่');
  expect(toolbar.textContent).toContain('พรีวิว / พิมพ์ A4');
  expect(toolbar.textContent).toContain('ยกเลิกเอกสาร');
});
