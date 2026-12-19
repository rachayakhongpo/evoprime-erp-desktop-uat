// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { renderStockPage } from '../../src/modules/warehouse/stock-page.js';

it.each(['raw_material', 'wip', 'packaging', 'fg'])(
  'paginates and searches the %s stock list',
  async (tab) => {
    const data = Array.from({ length: 11 }, (_, index) => {
      const code = `TEST-${String(index + 1).padStart(2, '0')}`;
      return {
        material_id: code,
        material_code: code,
        material_name: code,
        category_code: tab === 'packaging' ? 'packaging' : 'raw_material',
        stock_unit: 'kg',
        sku_id: code,
        sku_code: code,
        sku_name: code,
        current_quantity: 1,
      };
    });
    const relations = {
      v_material_stock: data,
      v_fg_stock_summary: data,
      v_stock_lots:
        tab === 'wip'
          ? data.map((row) => ({
              ...row,
              lot_kind: 'material',
              lot_id: row.material_id,
              lot_number: row.material_id,
              received_at: '2026-12-19T08:00:00Z',
              location_type: 'wip',
              status: 'released',
              quantity: 1,
            }))
          : [],
    };
    const container = document.createElement('main');
    await renderStockPage(
      container,
      { tab },
      {
        sessionStore: { getState: () => ({ profile: { positionCode: 'warehouse' } }) },
        dataService: { list: async (relation) => ({ ok: true, data: relations[relation] ?? [] }) },
      }
    );
    expect(container.querySelectorAll('.stock-record')).toHaveLength(10);
    expect(container.querySelector('.customer-pagination').textContent).toContain('11 รายการ');
    container.querySelector('button[aria-label="ถัดไป"]').click();
    expect(container.querySelectorAll('.stock-record')).toHaveLength(1);
    expect(container.querySelector('.stock-record').textContent).toContain('TEST-11');
    const search = container.querySelector('input[type="search"]');
    search.value = 'TEST-01';
    search.dispatchEvent(new Event('input'));
    expect(container.querySelector('.stock-record').textContent).toContain('TEST-01');
    expect(container.querySelector('button[aria-label="ก่อนหน้า"]').disabled).toBe(true);
  }
);
