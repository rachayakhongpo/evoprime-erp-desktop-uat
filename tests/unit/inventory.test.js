/** เทสต์คลัง/QC: ป้ายสถานะ Lot · ขาด/เกินตอนรับ · ปรับยอด 2% · คืนจาก WIP · หน่วย FG · พอกี่ Batch · ฟิลเตอร์ · ฟอร์ม QC · งานของฉัน · เมนู */
import { describe, expect, it } from 'vitest';
import {
  batchesPossible,
  describeAdjustment,
  describeLotStatus,
  describeReceiptDifference,
  describeReturn,
  formatFgQuantity,
  matchesStockSearch,
  receivedWithin,
  tabForCategory,
} from '../../src/modules/warehouse/inventory-helpers.js';
import { buildAttachmentPath } from '../../src/shared/api/attachments.js';
import {
  buildTemplateFields,
  describeCriteria,
  isOutOfRange,
} from '../../src/modules/qc/qc-form-helpers.js';
import { buildInventoryTasks } from '../../src/app/my-tasks/inventory-tasks.js';
import { buildPurchasingTasks } from '../../src/app/my-tasks/purchasing-tasks.js';
import { findActiveNavigationItem, navigationItemsFor } from '../../src/app/navigation.js';
import { groupArrivals } from '../../src/modules/warehouse/receiving-list-page.js';

const CARTON_LEVELS = [
  { level: 1, unit_name: 'ซอง', units_per_level_below: 1 },
  { level: 2, unit_name: 'กล่อง', units_per_level_below: 30 },
  { level: 3, unit_name: 'ลัง', units_per_level_below: 40 },
];

describe('สถานะ Lot (mockup 11)', () => {
  it('FIFO ถัดไป / ผ่าน QC / กักกัน / FG', () => {
    expect(
      describeLotStatus({
        status: 'released',
        lot_kind: 'material',
        location_type: 'main',
        fifo_rank: 1,
      }).label
    ).toBe('FIFO ถัดไป');
    expect(
      describeLotStatus({
        status: 'released',
        lot_kind: 'material',
        location_type: 'main',
        fifo_rank: 2,
      }).label
    ).toBe('ผ่าน QC');
    expect(describeLotStatus({ status: 'hold', lot_kind: 'material' })).toEqual({
      label: 'กักกัน QC',
      tone: 'gold',
    });
    expect(describeLotStatus({ status: 'hold', lot_kind: 'fg' }).label).toBe('รอ QC FG');
    expect(describeLotStatus({ status: 'released', lot_kind: 'fg' }).label).toBe('พร้อมส่ง');
    expect(describeLotStatus({ status: 'rejected', lot_kind: 'material' }).tone).toBe('red');
  });
});

describe('รับของ: ขาด/เกินจากที่สั่ง (mockup 10)', () => {
  it('สั่ง 600 รับ 598.5 → ขาด 1.5 kg (0.25%) อยู่ในเกณฑ์', () => {
    const result = describeReceiptDifference({ ordered: 600, receivingNow: 598.5, unit: 'kg' });
    expect(result.text).toBe('ขาด 1.5 kg จากที่สั่ง (0.25%) · อยู่ในเกณฑ์ ไม่ต้องแจ้งจัดซื้อ');
    expect(result.withinTolerance).toBe(true);
  });
  it('รับรอบก่อน 300 + รอบนี้ 330 → เกิน 30 (5%) เกินเกณฑ์', () => {
    const result = describeReceiptDifference({
      ordered: 600,
      receivedBefore: 300,
      receivingNow: 330,
      unit: 'kg',
    });
    expect(result.withinTolerance).toBe(false);
    expect(result.text).toMatch(/^เกิน 30 kg จากที่สั่ง \(5%\)/);
  });
  it('ครบพอดี', () => {
    expect(describeReceiptDifference({ ordered: 10, receivingNow: 10 }).text).toBe('ครบตามที่สั่ง');
  });
});

describe('ปรับยอด (mockup 12 · เกณฑ์ 2%)', () => {
  it('ระบบ 42.0 นับ 40.5 → -1.5 kg (-3.57%) ต้องอนุมัติ', () => {
    const result = describeAdjustment({
      systemQuantity: 42,
      countedQuantity: 40.5,
      thresholdPercent: 2,
      unit: 'kg',
    });
    expect(result.needsApproval).toBe(true);
    expect(result.text).toBe('ส่วนต่าง -1.5 kg (-3.57%) · เกิน 2% → ผู้จัดการอนุมัติ');
  });
  it('ระบบ 148.3 นับ 148 → 0.2% บันทึกได้ทันที', () => {
    const result = describeAdjustment({
      systemQuantity: 148.3,
      countedQuantity: 148,
      thresholdPercent: 2,
      unit: 'kg',
    });
    expect(result.needsApproval).toBe(false);
    expect(result.percent).toBe(0.2);
  });
  it('ระบบ 0 พบของ = 100% · ตรงกัน = ไม่ต้องปรับ', () => {
    expect(
      describeAdjustment({ systemQuantity: 0, countedQuantity: 5, thresholdPercent: 2 }).percent
    ).toBe(100);
    expect(
      describeAdjustment({ systemQuantity: 5, countedQuantity: 5, thresholdPercent: 2 })
        .needsApproval
    ).toBe(false);
  });
});

describe('คืนจาก WIP', () => {
  it('ระบบคาด 7.8 ชั่งได้ 7.6 → สูญเสีย 0.2', () => {
    const result = describeReturn({ expected: 7.8, weighed: 7.6, unit: 'kg' });
    expect(result.loss).toBe(0.2);
    expect(result.text).toBe(
      'ระบบคาด 7.8 kg · ชั่งได้ 7.6 kg → ส่วนต่าง -0.2 kg บันทึกเป็น "สูญเสียระหว่างผลิต" ของ Batch นี้'
    );
  });
  it('ชั่งได้มากกว่าระบบ → ใช้ปรับยอด', () => {
    expect(describeReturn({ expected: 7.8, weighed: 8, unit: 'kg' }).valid).toBe(false);
  });
});

describe('หน่วย FG', () => {
  it('ลังละ 1,200 ซอง: 90,000 → 75 ลัง (90,000 ซอง)', () => {
    expect(formatFgQuantity(CARTON_LEVELS, 90000)).toBe('75 ลัง (90,000 ซอง)');
    expect(formatFgQuantity(CARTON_LEVELS, 90060)).toBe('75 ลัง 2 กล่อง (90,060 ซอง)');
    expect(formatFgQuantity(CARTON_LEVELS, 15)).toBe('15 ซอง');
    expect(formatFgQuantity([], 15)).toBe('15 หน่วย');
  });
});

describe('หน้าสต็อก: ฟิลเตอร์', () => {
  it('พอผลิตกี่ Batch (ติดที่สารที่น้อยสุด)', () => {
    const bom = [
      { material_id: 'a', material_code: 'M-0017', quantity_per_batch: 122.4 },
      { material_id: 'b', material_code: 'M-0042', quantity_per_batch: 30 },
    ];
    expect(batchesPossible(bom, { a: 414.1, b: 180 })).toEqual({
      batches: 3,
      limitingCode: 'M-0017',
    });
    expect(batchesPossible(bom, { a: 414.1 })).toEqual({ batches: 0, limitingCode: 'M-0042' });
  });
  it('แท็บตามประเภทสาร', () => {
    expect(tabForCategory('raw_material')).toBe('raw_material');
    expect(tabForCategory('desiccant')).toBe('packaging');
  });
  it('ของที่เข้ามาช่วง (เวลาไทย)', () => {
    const now = new Date('2026-11-27T05:00:00Z');
    expect(receivedWithin({ kind: 'today' }, now)('2026-11-26T18:00:00Z')).toBe(true); // 27 พ.ย. 01:00 ไทย
    expect(receivedWithin({ kind: '7' }, now)('2026-11-21T03:00:00Z')).toBe(true);
    expect(receivedWithin({ kind: '7' }, now)('2026-11-20T03:00:00Z')).toBe(false);
    expect(
      receivedWithin(
        { kind: 'custom', from: '2026-11-21', to: '2026-11-22' },
        now
      )('2026-11-22T10:00:00Z')
    ).toBe(true);
  });
  it('ค้นหา Code/ชื่อ/เลข Lot', () => {
    const material = { material_code: 'M-0017', material_name: 'Whey' };
    expect(matchesStockSearch('m-0017-2611', material, [{ lot_number: 'M-0017-2611-004' }])).toBe(
      true
    );
    expect(matchesStockSearch('whey', material, [])).toBe(true);
    expect(matchesStockSearch('M-0042', material, [])).toBe(false);
  });
});

describe('ฟอร์ม QC ปรับได้', () => {
  it('ข้อความเกณฑ์ + นอกเกณฑ์', () => {
    const moisture = { field_type: 'number', min_value: null, max_value: 6 };
    expect(describeCriteria(moisture)).toBe(' · เกณฑ์ ≤ 6');
    expect(isOutOfRange(moisture, '6.4')).toBe(true);
    expect(isOutOfRange(moisture, '5.9')).toBe(false);
    expect(isOutOfRange(moisture, '')).toBe(false);
    expect(describeCriteria({ field_type: 'number', min_value: 2, max_value: 4 })).toBe(
      ' · เกณฑ์ 2–4'
    );
  });
  it('แถวแม่แบบ → JSON (ตัวเลือกคั่น , · ตรวจ min ≤ max)', () => {
    const built = buildTemplateFields([
      {
        label: 'ความชื้น',
        fieldType: 'number',
        unit: '%',
        minValue: '',
        maxValue: '6',
        isRequired: true,
      },
      { label: 'สภาพซีล', fieldType: 'choice', optionsText: 'ปกติ, มีรอยย่น, พิมพ์เพี้ยน' },
      { label: 'รูปถ่าย', fieldType: 'photo', isRequired: true },
    ]);
    expect(built.error).toBeNull();
    expect(built.fields[0]).toEqual({
      label: 'ความชื้น',
      field_type: 'number',
      is_required: true,
      unit: '%',
      min_value: null,
      max_value: 6,
    });
    expect(built.fields[1].options).toEqual(['ปกติ', 'มีรอยย่น', 'พิมพ์เพี้ยน']);
    expect(
      buildTemplateFields([{ label: 'x', fieldType: 'choice', optionsText: 'ปกติ' }]).error
    ).toMatch(/อย่างน้อย 2/);
    expect(
      buildTemplateFields([{ label: 'x', fieldType: 'number', minValue: '5', maxValue: '1' }]).error
    ).toMatch(/ต่ำสุดมากกว่า/);
    expect(buildTemplateFields([]).error).toMatch(/อย่างน้อย 1 ช่อง/);
  });
});

describe('งานของฉัน — คลัง/QC', () => {
  const data = {
    userId: 'me',
    qcQueue: [
      { lot_number: 'M-0017-2611-002', lot_kind: 'material' },
      { lot_number: 'FG-2611-004-02', lot_kind: 'fg' },
    ],
    pendingAdjustments: [
      {
        id: 'a1',
        lot_number: 'M-0008-2610-001',
        system_quantity: 42,
        counted_quantity: 40.5,
        difference_quantity: -1.5,
        difference_percent: 3.57,
        stock_unit: 'kg',
        requested_by_name: 'วิชัย',
        created_by: 'other',
      },
      { id: 'a2', lot_number: 'X', created_by: 'me', difference_quantity: 1 },
    ],
    rejectedLots: [
      { lot_id: 'l1', lot_number: 'M-0042-2611-001', quantity: 120, stock_unit: 'kg' },
    ],
    belowReorder: [{ material_code: 'M-0042', available_quantity: 180, stock_unit: 'kg' }],
    fgSummary: [
      {
        sku_id: 's1',
        sku_code: 's0001',
        opening_quantity: 48000,
        in_today: 42000,
        out_today: 0,
        current_quantity: 90000,
      },
    ],
    levelsBySku: { s1: CARTON_LEVELS },
  };
  it('QC: การ์ดรอตรวจรวม', () => {
    const tasks = buildInventoryTasks('qc', data);
    expect(tasks.map((task) => task.title)).toEqual(['รอตรวจ QC — 2 Lot']);
    expect(tasks[0].description).toBe('M-0017-2611-002, FG-2611-004-02 · FG 1 Lot');
  });
  it('ผู้จัดการ: ขอปรับยอด (ไม่รวมของตัวเอง) + ต่ำกว่าจุดสั่ง + สรุป FG', () => {
    const tasks = buildInventoryTasks('factory_manager', data);
    expect(tasks.map((task) => task.key)).toEqual(['adjustment-a1', 'below-reorder', 'fg-summary']);
    expect(tasks[0].description).toBe('ระบบ 42 นับ 40.5 kg (-3.57%) · โดย วิชัย');
    expect(tasks[2].descriptionLines).toEqual([
      's0001 · ยกมา 40 ลัง (48,000 ซอง) · เข้า +35 ลัง (42,000 ซอง) · ออก −0 ซอง · คงเหลือ 75 ลัง (90,000 ซอง)',
    ]);
  });
  it('คลัง: ส่งคืน Supplier + ต่ำกว่าจุดสั่ง + สรุป FG · ฝ่ายผลิต: ไม่มี', () => {
    expect(buildInventoryTasks('warehouse', data).map((task) => task.key)).toEqual([
      'rejected-l1',
      'below-reorder',
      'fg-summary',
    ]);
    expect(buildInventoryTasks('production', data)).toEqual([]);
  });
  it('การ์ดของเข้าวันนี้: คลังแตะแล้วไปหน้ารับของ · วางแผนไปใบสั่งซื้อ', () => {
    const arrivals = {
      todayKey: '2026-11-27',
      orders: [],
      scheduledArrivals: [
        {
          id: 'd1',
          purchase_order_id: 'po1',
          expected_date: '2026-11-27',
          material_codes: 'M-0017',
        },
      ],
    };
    expect(buildPurchasingTasks('warehouse', arrivals)[0].href).toBe('#/warehouse/receiving/d1');
    expect(buildPurchasingTasks('planner', arrivals)[0].href).toBe('#/purchasing/orders/po1');
  });
  it('แบ่งนัดของเข้า วันนี้/เลยกำหนด/ล่วงหน้า', () => {
    const groups = groupArrivals(
      [
        { expected_date: '2026-11-25' },
        { expected_date: '2026-11-27' },
        { expected_date: '2026-11-29' },
      ],
      '2026-11-27'
    );
    expect([groups.overdue.length, groups.today.length, groups.upcoming.length]).toEqual([1, 1, 1]);
  });
});

describe('เมนูล่าง (mockup 10-12)', () => {
  it('คลัง/QC ช่องที่ 3 = สต็อก · ตำแหน่งอื่น = ใบสั่งผลิต', () => {
    expect(navigationItemsFor('warehouse')[2].label).toBe('สต็อก');
    expect(navigationItemsFor('qc')[2].href).toBe('#/stock');
    expect(navigationItemsFor('planner')[2].label).toBe('ใบสั่งผลิต');
    expect(findActiveNavigationItem('/qc/lots/1', navigationItemsFor('qc')).label).toBe('สต็อก');
    expect(findActiveNavigationItem('/stock', navigationItemsFor('executive')).label).toBe(
      'ใบสั่งผลิต'
    );
  });
  it('path รูปแนบ: restricted/ สำหรับรูปสาร · general/ สำหรับ FG', () => {
    expect(buildAttachmentPath('lot', true, new Date(2026, 10, 27), 'abc')).toBe(
      'restricted/lot/2026-11/abc.jpg'
    );
    expect(buildAttachmentPath('lot', false, new Date(2026, 0, 5), 'x')).toBe(
      'general/lot/2026-01/x.jpg'
    );
  });
});
