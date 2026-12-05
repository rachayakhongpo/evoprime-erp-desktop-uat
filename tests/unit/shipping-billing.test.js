/** เทสต์แพ็ค/ส่ง/การเงิน (ชุด 11 · mockup 09 · v1.11 billing) + รูปของเสียบังคับ (คำตอบ PR #14 ข้อ 2) */
import { describe, expect, it } from 'vitest';
import {
  describePacking,
  fgLabelCodes,
  labelToLotNumber,
  packedBaseUnits,
  pickFifoLots,
} from '../../src/modules/shipping/shipping-helpers.js';
import { billingAmounts, dueDateFrom, dueText } from '../../src/modules/finance/billing-helpers.js';
import { estimateWastePercent } from '../../src/modules/production/batch-close-helpers.js';
import { buildShippingTasks } from '../../src/app/my-tasks/shipping-tasks.js';
import { canSeeBilling } from '../../src/shared/constants/formula-visibility.js';

// SKU ตาม mockup 09: 30 ซอง/กล่อง · 30 กล่อง/ลัง = 900 ซอง/ลัง
const LEVELS = [
  { level: 1, unit_name: 'ซอง', units_per_level_below: 1 },
  { level: 2, unit_name: 'กล่อง', units_per_level_below: 30 },
  { level: 3, unit_name: 'ลัง', units_per_level_below: 30 },
];

describe('แพ็ค', () => {
  it('รวมลัง + เศษเป็นซอง', () => {
    expect(packedBaseUnits(LEVELS, { 3: 66 })).toBe(59400);
    expect(packedBaseUnits(LEVELS, { 3: 8, 2: 0, 1: 690 })).toBe(7890);
    expect(packedBaseUnits(LEVELS, { 3: '' })).toBe(0);
    expect(packedBaseUnits(LEVELS, { 3: -1 })).toBeNull();
    expect(packedBaseUnits(LEVELS, { 3: 1.5 })).toBeNull();
    expect(packedBaseUnits(LEVELS, { 5: 1 })).toBeNull();
  });

  it('เช็คเทียบของรอแพ็ค (mockup: 66 ลัง = 59,400 ✓ ครบ)', () => {
    expect(describePacking(LEVELS, 59400, { 3: 66 })).toMatchObject({
      state: 'complete',
      remaining: 0,
    });
    expect(describePacking(LEVELS, 59400, { 3: 66 }).text).toContain('✓ ครบ');
    expect(describePacking(LEVELS, 59400, { 3: 60 })).toMatchObject({
      state: 'partial',
      remaining: 5400,
    });
    expect(describePacking(LEVELS, 59400, { 3: 67 }).state).toBe('over');
    expect(describePacking(LEVELS, 59400, {}).state).toBe('empty');
  });

  it('ป้าย QR ต่อลัง / ต่อ Lot · สแกนกลับเป็นเลข Lot', () => {
    expect(fgLabelCodes('FG-2611-004-01', 'per_carton', 3)).toEqual([
      'FG-2611-004-01#C01/3',
      'FG-2611-004-01#C02/3',
      'FG-2611-004-01#C03/3',
    ]);
    expect(fgLabelCodes('FG-2611-004-01', 'per_carton', 120)[0]).toBe('FG-2611-004-01#C001/120');
    expect(fgLabelCodes('FG-2611-004-01', 'per_lot', 66)).toEqual(['FG-2611-004-01']);
    expect(fgLabelCodes('FG-2611-004-01', 'per_carton', 0)).toEqual(['FG-2611-004-01']);
    expect(labelToLotNumber('FG-2611-004-01#C12/66')).toBe('FG-2611-004-01');
    expect(labelToLotNumber('M-0017-2611-004')).toBe('M-0017-2611-004');
  });
});

describe('ใบส่งของ: เลือก Lot FIFO', () => {
  const lots = [
    { lot_id: 'b', lot_number: 'FG-B', fifo_rank: 2, available_quantity: 20000 },
    { lot_id: 'a', lot_number: 'FG-A', fifo_rank: 1, available_quantity: 40000 },
  ];
  it('Lot เก่าก่อน · ต่อ Lot ถัดไปเมื่อไม่พอ', () => {
    expect(pickFifoLots(lots, 45000)).toEqual({
      picks: [
        { lot_id: 'a', lot_number: 'FG-A', base_units: 40000 },
        { lot_id: 'b', lot_number: 'FG-B', base_units: 5000 },
      ],
      shortage: 0,
    });
    expect(pickFifoLots(lots, 70000).shortage).toBe(10000);
    expect(pickFifoLots(lots, 0).picks).toEqual([]);
  });
});

describe('การเงิน (v1.11)', () => {
  it('ยอดใบวางบิล + VAT 7% / 0%', () => {
    expect(billingAmounts([{ base_units: 45000, unit_price: 4.5 }], 7)).toEqual({
      subtotal: 202500,
      vat: 14175,
      total: 216675,
      missingPrice: 0,
    });
    expect(billingAmounts([{ base_units: 5000, unit_price: 4.5 }], 0).total).toBe(22500);
    expect(billingAmounts([{ base_units: 3, unit_price: 0.333 }], 7)).toMatchObject({
      subtotal: 1,
      vat: 0.07,
    });
    expect(billingAmounts([{ base_units: 10, unit_price: null }], 7).missingPrice).toBe(1);
  });

  it('ครบกำหนด = วางบิล + เครดิต', () => {
    expect(dueDateFrom('2026-12-01', 30)).toBe('2026-12-31');
    expect(dueDateFrom('2026-12-15', 30)).toBe('2027-01-14');
    expect(dueText(-10)).toBe('เกินกำหนด 10 วัน');
    expect(dueText(0)).toBe('ครบกำหนดวันนี้');
    expect(dueText(5)).toBe('อีก 5 วัน');
  });

  it('ราคา/การเงินเห็นเฉพาะผู้บริหาร + การเงิน', () => {
    expect(canSeeBilling('executive')).toBe(true);
    expect(canSeeBilling('finance')).toBe(true);
    expect(canSeeBilling('packing')).toBe(false);
    expect(canSeeBilling('factory_manager')).toBe(false);
  });
});

describe('รูปของเสียบังคับเมื่อเกินเกณฑ์', () => {
  it('ซอง ÷ บรรจุภัณฑ์ต่อ Batch + ผง ÷ น้ำหนักสูตร', () => {
    const basis = {
      formulaQuantity: 204,
      targetUnits: 20000,
      packagingPerBatchByLot: { foil: 20000 },
    };
    expect(
      estimateWastePercent(
        [
          { wasteType: 'sachet', quantity: 120, lotId: 'foil' },
          { wasteType: 'powder', quantity: 0.3 },
        ],
        basis
      )
    ).toBe(0.75);
    expect(
      estimateWastePercent([{ wasteType: 'sachet', quantity: 300, lotId: 'foil' }], basis)
    ).toBe(1.5);
    expect(estimateWastePercent([{ wasteType: 'other', quantity: 200 }], basis)).toBe(1);
  });
});

describe('การ์ดงานของฉัน (ชุด 11)', () => {
  const notes = [
    {
      id: 'n1',
      document_number: 'DN-1',
      customer_name: 'FitLife',
      status: 'pending_release',
      created_by: 'packer',
      total_base_units: 45000,
      item_count: 1,
    },
    {
      id: 'n2',
      document_number: 'DN-2',
      customer_name: 'Bright',
      status: 'pending_release',
      created_by: 'me',
      total_base_units: 900,
      item_count: 1,
    },
    { id: 'n3', document_number: 'DN-3', customer_name: 'Bright', status: 'in_transit' },
  ];
  it('ผู้จัดการ: อนุมัติปล่อย (ไม่รวมใบตัวเอง) + กำลังส่ง', () => {
    const titles = buildShippingTasks('factory_manager', {
      deliveryNotes: notes,
      profileId: 'me',
    }).map((task) => task.title);
    expect(titles).toEqual(['อนุมัติปล่อย DN-1 · FitLife', 'กำลังส่ง 1 — บันทึกถึงแล้ว']);
  });
  it('แพ็ค: รอแพ็ค · ไม่เห็นการ์ดอนุมัติ/การเงิน', () => {
    const tasks = buildShippingTasks('packing', {
      packingQueue: [{ sku_name: 'Protein', waiting_base_units: 59400 }],
      deliveryNotes: notes,
      bills: [{ id: 'b', payment_state: 'overdue' }],
    });
    expect(tasks.map((task) => task.key)).toEqual(['packing-queue', 'delivery-arrival']);
  });
  it('การเงิน: รอวางบิล · เกินกำหนด (แดง) · ครบใน 7 วัน', () => {
    const tasks = buildShippingTasks('finance', {
      unbilled: [{ document_number: 'DN-1', customer_name: 'FitLife' }],
      bills: [
        {
          id: 'b1',
          document_number: 'BN-1',
          customer_name: 'A',
          payment_state: 'overdue',
          total_amount: 100,
          due_date: '2026-11-20',
          days_until_due: -11,
        },
        {
          id: 'b2',
          document_number: 'BN-2',
          customer_name: 'B',
          payment_state: 'due_soon',
          total_amount: 100,
          due_date: '2026-12-05',
          days_until_due: 4,
        },
      ],
    });
    expect(tasks.map((task) => task.chip.tone)).toEqual(['purple', 'red', 'gold']);
  });
});
