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
    list: async () => ({ ok: true, data: [] }),
    rpc: async () => ({ ok: true, data: [] }),
  };

  await renderQuotationDetailPage(container, { id: 'quote' }, { sessionStore, dataService });
  expect(container.querySelector('.quotation-workflow-card a.quiet-icon-action')).toBeNull();
  expect(container.querySelector('.quotation-workflow-card').textContent).toContain('ใส่ราคา');
  expect(container.querySelector('.quotation-workflow-card').textContent).not.toContain(
    'ส่งใบเสนอราคา'
  );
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
    price_approval_status: 'approved',
  };
  const sessionStore = { getState: () => ({ profile: { positionCode: 'executive' } }) };
  const dataService = {
    getById: async () => ({ ok: true, data: quotation }),
    list: async () => ({ ok: true, data: [] }),
    rpc: async () => ({ ok: true, data: [] }),
  };
  await renderQuotationDetailPage(container, { id: 'quote' }, { sessionStore, dataService });
  const toolbar = container.querySelector('.quotation-workflow-step');
  expect(toolbar.closest('details')).toBeNull();
  expect(toolbar.textContent).toContain('บันทึกว่าเสนอลูกค้าแล้ว');
  expect(toolbar.textContent).not.toContain('คัดลอกเป็นใบใหม่');
  expect(container.querySelector('.sub-header').textContent).toContain('พรีวิว / พิมพ์ A4');
  expect(toolbar.textContent).not.toContain('ยกเลิกเอกสาร');
});

it('shows the A4 decision preview and only the two approval actions to an executive', async () => {
  const container = document.createElement('main');
  await renderQuotationDetailPage(
    container,
    { id: 'quote' },
    {
      sessionStore: {
        getState: () => ({ profile: { positionCode: 'executive', realPositionCode: 'executive' } }),
      },
      dataService: {
        getById: async () => ({
          ok: true,
          data: {
            document_number: 'QT-TEST',
            customer_name: 'ลูกค้าทดสอบ',
            status: 'draft',
            effective_status: 'draft',
            price_approval_status: 'pending',
            missing_price_count: 0,
            quoted_on: '2026-12-06',
            valid_until: '2026-12-31',
          },
        }),
        list: async () => ({ ok: true, data: [] }),
        rpc: async () => ({ ok: true, data: [] }),
      },
    }
  );
  expect(container.querySelector('article.quotation-paper')).not.toBeNull();
  expect([...container.querySelectorAll('button')].map((button) => button.textContent)).toEqual([
    'อนุมัติ',
    'ไม่อนุมัติ',
  ]);
});
