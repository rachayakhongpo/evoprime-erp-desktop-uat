/** เทสต์ปิด Batch (ชุด 10 · mockup 08): Yield · แปลงหน่วยบรรจุ · ตรวจของเสีย · ส่วนต่างใช้สาร · เวลา · ต้นทุน · การ์ดงานของฉัน */
import { describe, expect, it } from 'vitest';
import {
  computeYield,
  describeCost,
  describeUsageDifference,
  durationText,
  levelQuantityToBaseUnits,
  validateWasteRows,
  wasteTypeOf,
} from '../../src/modules/production/batch-close-helpers.js';
import { buildProductionTasks } from '../../src/app/my-tasks/inventory-tasks.js';
import { describeLotStatus } from '../../src/modules/warehouse/inventory-helpers.js';

// SKU ตาม mockup: 30 ซอง/กล่อง · 30 กล่อง/ลัง
const LEVELS = [
  { level: 1, unit_name: 'ซอง', units_per_level_below: 1 },
  { level: 2, unit_name: 'กล่อง', units_per_level_below: 30 },
  { level: 3, unit_name: 'ลัง', units_per_level_below: 30 },
];

describe('Yield และหน่วยบรรจุ', () => {
  it('Yield = ได้จริง ÷ เป้า (mockup: 19,640 จาก 20,000 = 98.2%)', () => {
    expect(computeYield(19640, 20000)).toEqual({
      percent: 98.2,
      belowAlert: false,
      difference: -360,
    });
    expect(computeYield(18800, 20000).belowAlert).toBe(true);
    expect(computeYield(18800, 20000, 90).belowAlert).toBe(false);
    expect(computeYield(10, 0).percent).toBe(0);
  });

  it('แปลงกล่อง/ลัง → ซอง', () => {
    expect(levelQuantityToBaseUnits(LEVELS, 654, 2)).toBe(19620);
    expect(levelQuantityToBaseUnits(LEVELS, 21, 3)).toBe(18900);
    expect(levelQuantityToBaseUnits(LEVELS, 19640, 1)).toBe(19640);
    expect(levelQuantityToBaseUnits([], 50, 1)).toBe(50);
    expect(levelQuantityToBaseUnits([], 50, 2)).toBeNull();
    expect(levelQuantityToBaseUnits(LEVELS, 1, 4)).toBeNull();
  });
});

describe('ของเสีย', () => {
  it('"ไม่มีของเสีย" ไม่ต้องกรอกรายการ · ยังไม่เลือก = เตือน', () => {
    expect(validateWasteRows(true, [])).toBeNull();
    expect(validateWasteRows(null, [])).toMatch('เลือก');
    expect(validateWasteRows(false, [])).toMatch('อย่างน้อย 1');
  });

  it('ซอง/กล่องต้องเลือก Lot · ผงไม่ต้อง · จำนวน > 0 · ต้องมีสาเหตุ', () => {
    const powder = { wasteType: 'powder', quantity: '0.3', cause: 'ตกค้างในเครื่อง' };
    expect(validateWasteRows(false, [powder])).toBeNull();
    expect(validateWasteRows(false, [{ ...powder, wasteType: 'sachet' }])).toMatch('Lot');
    expect(
      validateWasteRows(false, [{ ...powder, wasteType: 'sachet', lotId: 'lot-1' }])
    ).toBeNull();
    expect(validateWasteRows(false, [{ ...powder, quantity: '0' }])).toMatch('มากกว่า 0');
    expect(validateWasteRows(false, [{ ...powder, cause: ' ' }])).toMatch('สาเหตุ');
    expect(validateWasteRows(false, [{ ...powder, wasteType: 'x' }])).toMatch('ชนิด');
    expect(wasteTypeOf('sachet').causes).toContain('ซีลไม่สนิท');
  });
});

describe('รายงาน Batch', () => {
  it('ส่วนต่างใช้สารจริง (mockup: M-0017 +1.4% · M-0042 −0.1%)', () => {
    expect(describeUsageDifference({ difference_percent: 1.39 }, 1)).toEqual({
      text: '+1.39%',
      tone: 'gold',
    });
    expect(describeUsageDifference({ difference_percent: -0.12 }, 1)).toEqual({
      text: '−0.12%',
      tone: 'teal',
    });
    expect(describeUsageDifference({ difference_percent: null }).text).toBe('-');
  });

  it('เวลาแต่ละขั้น', () => {
    expect(durationText('2026-11-27T08:10:00+07:00', '2026-11-27T09:55:00+07:00')).toBe(
      '1 ชม. 45 นาที'
    );
    expect(durationText('2026-11-27T08:10:00+07:00', '2026-11-27T08:40:00+07:00')).toBe('30 นาที');
    expect(durationText('2026-11-27T08:10:00+07:00', null)).toBeNull();
  });

  it('ต้นทุนต่อ Batch/ซอง/ลัง เทียบมาตรฐาน', () => {
    const cost = describeCost({
      total_cost: 11015,
      cost_per_base_unit: 1.2376,
      cost_per_top_level_unit: 1113.88,
      standard_cost_per_base_unit: 1.1789,
      difference_percent: 4.98,
      missing_cost_count: 0,
    });
    expect(cost.perUnit).toBe('1.2376 บาท/ซอง');
    expect(cost.perTopLevel).toMatch('บาท/ลัง');
    expect(cost.differenceText).toBe('+4.98%');
    expect(cost.differenceTone).toBe('red');
    expect(cost.incomplete).toBe(false);
    expect(describeCost(null)).toBeNull();
  });

  it('Lot WIP-FG แสดงเป็น "รอแพ็ค"', () => {
    expect(describeLotStatus({ status: 'released', lot_kind: 'wip_fg' }).label).toBe(
      'รอแพ็ค (WIP-FG)'
    );
  });
});

describe('การ์ดงานของฉัน (ชุด 10)', () => {
  it('ฝ่ายผลิต: Batch รอปิด → การ์ด "ปิด Batch"', () => {
    const tasks = buildProductionTasks('production', {
      batches: [
        {
          id: 'b1',
          batch_number: 'B-2611-004-2',
          status: 'awaiting_close',
          production_order_number: 'MO-2026-0004',
          filled_units: 19640,
        },
      ],
    });
    expect(tasks.map((task) => [task.title, task.href])).toEqual([
      ['ปิด Batch B-2611-004-2', '#/batches/b1/close'],
    ]);
  });

  it('ผู้จัดการ: รายงานรอรับทราบ (ไม่รวมที่ตัวเองปิด) · Yield ต่ำ = แดง · WIP ค้าง', () => {
    const tasks = buildProductionTasks('factory_manager', {
      profileId: 'me',
      closures: [
        {
          batch_id: 'b1',
          batch_number: 'B-1',
          closed_by: 'someone',
          yield_percent: 98.2,
          yield_below_alert: false,
        },
        {
          batch_id: 'b2',
          batch_number: 'B-2',
          closed_by: 'someone',
          yield_percent: 90,
          yield_below_alert: true,
        },
        {
          batch_id: 'b3',
          batch_number: 'B-3',
          closed_by: 'me',
          yield_percent: 99,
          yield_below_alert: false,
        },
      ],
      wipLeftovers: [{ production_order_id: 'mo1' }],
    });
    const reportTasks = tasks.filter((task) => task.key.startsWith('batch-report'));
    expect(reportTasks.map((task) => task.title)).toEqual([
      'รายงาน Batch รอรับทราบ — B-1',
      'Yield ต่ำกว่าเกณฑ์ — B-2',
    ]);
    expect(reportTasks[1].chip.tone).toBe('red');
    expect(tasks.find((task) => task.key === 'wip-leftover-mo1').href).toBe(
      '#/production-orders/mo1'
    );
  });
});
