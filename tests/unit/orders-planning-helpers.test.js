/** เทสต์ตัวช่วย PO ลูกค้า · ตารางงาน · แผนจอง · งานของฉัน (ใบสั่งผลิต) — ตัวเลขตาม mockup */
import { describe, expect, it } from 'vitest';
import {
  describeQuantity,
  suggestBatchCount,
  summarizePoItems,
} from '../../src/modules/customers/customer-po-helpers.js';
import {
  groupPackagingBySku,
  readPoItemRows,
} from '../../src/modules/customers/customer-po-item-rows.js';
import {
  describeConflictPair,
  groupScheduleByDay,
} from '../../src/modules/planning/planning-board-helpers.js';
import { buildActivityValues } from '../../src/modules/planning/plan-activity-form-page.js';
import {
  groupReservationsByRound,
  suggestReservationRound,
} from '../../src/modules/planning/reservations-page.js';
import {
  buildOrderStats,
  buildOrderTasks,
  prepareOrderTaskData,
} from '../../src/app/my-tasks/order-tasks.js';
import {
  fromThaiTimestamp,
  listThaiDateKeys,
  planningRange,
  toThaiTimestamp,
} from '../../src/shared/utils/thai-time.js';

const LEVELS = [
  { level: 1, unitName: 'ซอง', unitsPerLevelBelow: 1 },
  { level: 2, unitName: 'กล่อง', unitsPerLevelBelow: 30 },
  { level: 3, unitName: 'ลัง', unitsPerLevelBelow: 30 },
];

describe('PO ลูกค้า', () => {
  it('จำนวน: 45,000 ซอง = 50 ลัง · มีเศษ', () => {
    expect(describeQuantity(45000, LEVELS)).toBe('45,000 ซอง (50 ลัง)');
    expect(describeQuantity(45015, LEVELS)).toBe('45,015 ซอง (50 ลัง 15 ซอง)');
    expect(describeQuantity(15, LEVELS)).toBe('15 ซอง');
    expect(describeQuantity(100, [])).toBe('100 หน่วย');
  });
  it('Batch แนะนำปัดขึ้น: 45,000 ÷ 20,000 = 3', () => {
    expect(suggestBatchCount(45000, 20000)).toBe(3);
    expect(suggestBatchCount(40000, 20000)).toBe(2);
    expect(suggestBatchCount(0, 20000)).toBe(1);
  });
  it('สรุปรายการบนการ์ด', () => {
    expect(
      summarizePoItems([{ ordered_base_units: 45000, skus: { name: 'Protein Vanilla 10g' } }])
    ).toBe('Protein Vanilla 10g · 45,000 หน่วย');
    expect(summarizePoItems([])).toBe('ยังไม่มีรายการ');
  });
  it('อ่านแถวรายการ: ข้ามแถวว่าง · ตรวจจำนวน', () => {
    expect(
      readPoItemRows([
        { skuId: 'a', quantity: '50', level: '3' },
        { skuId: '', quantity: '', level: '' },
      ])
    ).toEqual({
      items: [
        {
          sku_id: 'a',
          ordered_quantity: 50,
          ordered_packaging_level: 3,
          ordered_base_units: 1,
          sort_order: 10,
        },
      ],
      errorMessage: null,
    });
    expect(readPoItemRows([{ skuId: 'a', quantity: '1.5', level: '1' }]).errorMessage).toContain(
      'จำนวนเต็ม'
    );
    expect(readPoItemRows([]).errorMessage).toBe('เพิ่มอย่างน้อย 1 รายการ');
  });
  it('จัดกลุ่มหน่วยบรรจุตาม SKU', () => {
    const grouped = groupPackagingBySku([
      { sku_id: 'a', level: 2, unit_name: 'กล่อง', units_per_level_below: 30 },
      { sku_id: 'a', level: 1, unit_name: 'ซอง', units_per_level_below: 1 },
    ]);
    expect(grouped.a.map((level) => level.unitName)).toEqual(['ซอง', 'กล่อง']);
  });
});

describe('เวลาไทย', () => {
  it('แปลงไป-กลับ', () => {
    expect(toThaiTimestamp('2026-11-16', '08:00')).toBe('2026-11-16T08:00:00+07:00');
    expect(toThaiTimestamp('2026-11-16', '')).toBeNull();
    expect(fromThaiTimestamp('2026-11-16T01:00:00Z')).toEqual({
      date: '2026-11-16',
      time: '08:00',
    });
  });
  it('ช่วง 3 วันเริ่มเที่ยงคืนวันนี้ (ไทย)', () => {
    const range = planningRange(3, new Date('2026-11-13T18:00:00Z')); // = 14 พ.ย. 01:00 ไทย
    expect(listThaiDateKeys(range)).toEqual(['2026-11-14', '2026-11-15', '2026-11-16']);
  });
  it('การ์ดกิจกรรม: เวลาจบต้องหลังเริ่ม', () => {
    const base = {
      activity_type: 'mixing',
      start_date: '2026-11-16',
      start_time: '08:00',
      end_date: '2026-11-16',
    };
    expect(buildActivityValues({ ...base, end_time: '17:00' }).values.planned_end).toBe(
      '2026-11-16T17:00:00+07:00'
    );
    expect(buildActivityValues({ ...base, end_time: '07:00' }).errorMessage).toBe(
      'เวลาจบต้องหลังเวลาเริ่ม'
    );
  });
});

describe('ตารางงานรวม', () => {
  const days = ['2026-11-14', '2026-11-15', '2026-11-16'];
  const activities = [
    { id: 'b', planned_start: '2026-11-14T06:00:00Z' }, // 13:00 ไทย
    { id: 'a', planned_start: '2026-11-14T01:00:00Z' }, // 08:00 ไทย
    { id: 'c', planned_start: '2026-11-13T01:00:00Z' }, // ค้างจากเมื่อวาน → วันแรก
  ];
  const conflicts = [{ first_start: '2026-11-15T06:00:00Z', second_start: '2026-11-15T07:00:00Z' }];
  it('จัดกลุ่มรายวัน เรียงเวลา คิวชนขึ้นก่อน', () => {
    const grouped = groupScheduleByDay(days, activities, conflicts);
    expect(grouped.map((day) => day.items.length)).toEqual([3, 1, 0]);
    expect(grouped[0].items.map((item) => item.row.id)).toEqual(['c', 'a', 'b']);
    expect(grouped[1].items[0].kind).toBe('conflict');
  });
  it('ข้อความคิวชน', () => {
    const text = describeConflictPair(
      {
        first_production_order_number: 'MO-1',
        first_start: 'x',
        second_production_order_number: 'MO-5',
        second_start: 'y',
      },
      (value) => (value === 'x' ? '13:00' : '14:00')
    );
    expect(text).toBe('MO-1 13:00 และ MO-5 14:00');
  });
});

describe('แผนจอง', () => {
  const reservations = [
    { reservation_round: 1, status: 'converted' },
    { reservation_round: 2, status: 'reserved' },
    { reservation_round: 1, status: 'reserved' },
  ];
  it('จัดกลุ่มรอบ (ใหม่ก่อน) และแนะนำรอบ', () => {
    expect(
      groupReservationsByRound(reservations).map((group) => [group.round, group.items.length])
    ).toEqual([
      [2, 1],
      [1, 2],
    ]);
    expect(suggestReservationRound(reservations)).toBe(2);
    expect(suggestReservationRound([{ reservation_round: 3, status: 'converted' }])).toBe(4);
    expect(suggestReservationRound([])).toBe(1);
  });
});

describe('งานของฉัน — ใบสั่งผลิต', () => {
  const data = prepareOrderTaskData({
    progressRows: [
      { customer_po_item_id: 'i1', remaining_base_units: 18000 },
      { customer_po_item_id: 'i2', remaining_base_units: 0 },
    ],
    poItems: [
      {
        id: 'i1',
        skus: { name: 'Protein Vanilla 10g' },
        customer_purchase_orders: {
          status: 'open',
          requested_delivery_date: '2026-11-20',
          customers: { name: 'FitLife' },
        },
      },
      {
        id: 'i2',
        skus: { name: 'X' },
        customer_purchase_orders: { status: 'open', customers: { name: 'B' } },
      },
    ],
    orders: [
      {
        id: 'o1',
        status: 'draft',
        document_number: 'MO-2569-0001',
        sku_name: 'PV',
        planned_batch_count: 3,
      },
      {
        id: 'o2',
        status: 'ready_to_produce',
        document_number: 'MO-2569-0002',
        sku_name: 'CM',
        planned_batch_count: 1,
      },
      { id: 'o3', status: 'in_production' },
    ],
    plannedOrderIds: ['o2'],
  });
  const todayActivities = [
    {
      id: 't1',
      activity_type: 'mixing',
      room_code: 'L1',
      sku_name: 'PV',
      production_order_number: 'MO-1',
      planned_start: '2026-11-24T01:00:00Z',
      planned_end: '2026-11-24T09:00:00Z',
      production_order_id: 'o1',
    },
    {
      id: 't2',
      activity_type: 'packing',
      sku_name: 'CM',
      production_order_number: 'MO-2',
      planned_start: '2026-11-24T01:00:00Z',
      planned_end: '2026-11-24T03:00:00Z',
      production_order_id: 'o2',
    },
  ];
  const keys = (position) =>
    buildOrderTasks(position, { ...data, conflicts: [], todayActivities }).map((task) => task.key);

  it('วางแผน: PO ที่ยังเหลือ + ใบสั่งที่ยังไม่ลงแผน (ไม่เห็นงานหน้างาน)', () => {
    expect(keys('planner')).toEqual(['po-item-i1', 'unplanned-o1']);
  });
  it('ฝ่ายผลิตเห็นผสม · แพ็คเห็นแพ็ค · QC ไม่มี', () => {
    expect(keys('production')).toEqual(['today-t1']);
    expect(keys('packing')).toEqual(['today-t2']);
    expect(keys('qc')).toEqual([]);
  });
  it('การ์ด PO ใหม่ตาม mockup 01', () => {
    const task = buildOrderTasks('planner', { ...data, conflicts: [], todayActivities: [] })[0];
    expect(task.title).toBe('PO ลูกค้าใหม่ — FitLife');
    expect(task.description).toBe(
      'Protein Vanilla 10g · 18,000 หน่วยที่ยังไม่มีใบสั่งผลิต · กำหนดส่ง 20 พ.ย.'
    );
    expect(task.actionText).toBe('แตะเพื่อสร้างใบสั่งผลิต →');
  });
  it('ตัวเลขสรุป: รอวางแผน = PO เหลือ 1 + ร่าง 1 = 2', () => {
    expect(
      buildOrderStats(
        [{ status: 'draft' }, { status: 'waiting_materials' }, { status: 'in_production' }],
        1
      ).map((stat) => stat.value)
    ).toEqual([2, 1, 1]);
  });
});
