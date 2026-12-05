/** เทสต์ชุด 12: ตัดสต็อค BOM+FIFO (v1.11) · การ์ดค้างรับ/ตัดสต็อครออนุมัติ · สถานะรับบางส่วน */
import { describe, expect, it } from 'vitest';
import {
  allocateFifo,
  batchFactor,
  requiredQuantities,
} from '../../src/modules/warehouse/bom-deduction-helpers.js';
import { buildShippingTasks } from '../../src/app/my-tasks/shipping-tasks.js';
import { PAYMENT_STATES } from '../../src/modules/finance/billing-helpers.js';

describe('ตัดสต็อค BOM+FIFO', () => {
  it('จำนวน Batch จากซอง/Batch', () => {
    expect(batchFactor(3000, 'base_units', 9000)).toBeCloseTo(1 / 3, 10);
    expect(
      requiredQuantities(
        [
          {
            material_id: 'b',
            material_code: 'M-0003',
            stock_unit: 'pcs',
            quantity_per_batch: 9000,
            usage_basis: 'per_packaging_level',
          },
        ],
        batchFactor(3000, 'base_units', 9000),
        2
      )[0].required
    ).toBe(3000);
    expect(batchFactor(2, 'batches', 9000)).toBe(2);
    expect(batchFactor(0, 'batches', 9000)).toBe(0);
    expect(batchFactor(100, 'base_units', 0)).toBe(0);
  });

  it('ต้องใช้ = สูตร × Batch × Loss (บรรจุภัณฑ์ไม่คูณ Loss)', () => {
    const rows = requiredQuantities(
      [
        {
          material_id: 'a',
          material_code: 'M-0017',
          stock_unit: 'kg',
          quantity_per_batch: 122.4,
          usage_basis: 'per_batch',
        },
        {
          material_id: 'b',
          material_code: 'M-0003',
          stock_unit: 'pcs',
          quantity_per_batch: 9000,
          usage_basis: 'per_packaging_level',
        },
      ],
      1 / 3,
      2
    );
    expect(rows).toEqual([
      { material_id: 'b', material_code: 'M-0003', stock_unit: 'pcs', required: 3000 },
      { material_id: 'a', material_code: 'M-0017', stock_unit: 'kg', required: 41.616 },
    ]);
  });

  it('FIFO: Lot เก่าก่อน · พอ/ไม่พอ', () => {
    const lots = [
      { lot_id: 'b', lot_number: 'M-0017-2611-002', fifo_rank: 2, quantity: 50 },
      { lot_id: 'a', lot_number: 'M-0017-2610-001', fifo_rank: 1, quantity: 30 },
    ];
    expect(allocateFifo(lots, 41.6)).toEqual({
      picks: [
        { lot_id: 'a', lot_number: 'M-0017-2610-001', quantity: 30 },
        { lot_id: 'b', lot_number: 'M-0017-2611-002', quantity: 11.6 },
      ],
      shortage: 0,
      sufficient: true,
    });
    expect(allocateFifo(lots, 100)).toMatchObject({ shortage: 20, sufficient: false });
  });
});

describe('การ์ดงานของฉัน (ชุด 12)', () => {
  it('การเงิน: ค้างรับรวมยอดคงเหลือ (รับบางส่วน)', () => {
    const tasks = buildShippingTasks('finance', {
      bills: [
        {
          id: '1',
          document_number: 'BN-1',
          customer_name: 'A',
          status: 'partially_paid',
          payment_state: 'partially_paid',
          total_amount: 24075,
          outstanding_amount: 14075,
        },
        {
          id: '2',
          document_number: 'BN-2',
          customer_name: 'B',
          status: 'billed',
          payment_state: 'billed',
          total_amount: 1000,
          outstanding_amount: 1000,
        },
      ],
    });
    expect(tasks[0].title).toBe('ค้างรับ 2 ใบ · 15,075.00 บาท');
    expect(tasks[0].description).toContain('(รับบางส่วน)');
  });
  it('ผู้จัดการ: ตัดสต็อค BOM รออนุมัติ (ไม่รวมใบตัวเอง)', () => {
    const tasks = buildShippingTasks('factory_manager', {
      profileId: 'me',
      deductions: [
        {
          id: 'd1',
          document_number: 'SD-2026-0001',
          sku_code: 'SKU-0001',
          base_units: 3000,
          reason: 'R&D',
          created_by: 'rd',
        },
        {
          id: 'd2',
          document_number: 'SD-2026-0002',
          sku_code: 'SKU-0001',
          base_units: 10,
          reason: 'x',
          created_by: 'me',
        },
      ],
    });
    expect(tasks.map((task) => task.href)).toEqual(['#/stock/deductions/d1']);
  });
  it('สถานะรับบางส่วนมีป้าย', () => {
    expect(PAYMENT_STATES.partially_paid.label).toBe('รับบางส่วน');
  });
});
