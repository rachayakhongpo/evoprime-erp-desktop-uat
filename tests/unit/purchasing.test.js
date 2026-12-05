/** เทสต์จัดซื้อ: ยอดเงิน PO · ข้อความการ์ด · คิวอนุมัติ · สารที่ขาด → ใบขอซื้อ · งานของฉัน · การ์ดของเข้า — ตัวเลขตาม mockup 04 */
import { describe, expect, it } from 'vitest';
import {
  buildRequestItemsFromShortages,
  calculatePurchaseTotals,
  describeApprovalQueue,
  describePurchaseLine,
  describeRequester,
  nextPendingId,
} from '../../src/modules/purchasing/purchasing-helpers.js';
import { buildPurchasingTasks } from '../../src/app/my-tasks/purchasing-tasks.js';
import { groupScheduleByDay } from '../../src/modules/planning/planning-board-helpers.js';
import { findActiveNavigationItem } from '../../src/app/navigation.js';

describe('ยอดเงินใบสั่งซื้อ', () => {
  it('150 × 180 + 120 × 42 = 32,040 · VAT 7% 2,242.80 · รวม 34,282.80 (ตรงกับ view)', () => {
    const items = [
      { quantity: 150, unitPrice: 180 },
      { quantity: 120, unitPrice: 42 },
    ];
    expect(calculatePurchaseTotals(items, 7)).toEqual({
      subtotal: 32040,
      vatAmount: 2242.8,
      total: 34282.8,
    });
    expect(calculatePurchaseTotals(items, 0).total).toBe(32040);
  });
  it('ปัด 2 ตำแหน่ง: 3 × 0.335 = 1.005 → VAT 7% 0.07', () => {
    expect(calculatePurchaseTotals([{ quantity: 3, unitPrice: 0.335 }], 7).vatAmount).toBe(0.07);
  });
});

describe('ข้อความบนหน้าอนุมัติ', () => {
  it('รายการ + ราคาซื้อล่าสุด', () => {
    expect(
      describePurchaseLine({
        code: 'M-0017',
        quantity: 150,
        stockUnit: 'kg',
        unitPrice: 180,
        lastPurchasePrice: 175,
      })
    ).toBe('M-0017 · 150 kg × 180 บาท · ราคาซื้อล่าสุด 175');
    expect(describePurchaseLine({ code: 'M-0017', quantity: 150, stockUnit: 'kg' })).toBe(
      'M-0017 · 150 kg'
    );
  });
  it('ผู้ขอ', () => {
    expect(describeRequester('ปรีชา', 'จัดซื้อ')).toBe('คุณปรีชา (จัดซื้อ)');
    expect(describeRequester(null, 'จัดซื้อ')).toBe('-');
  });
  it('คิวอนุมัติ 2 จาก 4 → อนุมัติแล้วไปใบถัดไป', () => {
    const pending = ['a', 'b', 'c', 'd'];
    expect(describeApprovalQueue(pending, 'b')).toBe('รออนุมัติ · 2 จาก 4 รายการ');
    expect(describeApprovalQueue(pending, 'x')).toBeNull();
    expect(nextPendingId(pending, 'b')).toBe('c');
    expect(nextPendingId(pending, 'd')).toBe('c');
    expect(nextPendingId(['a'], 'a')).toBeNull();
  });
});

describe('สารที่ขาด → ใบขอซื้อ', () => {
  it('ข้ามแถวที่ไม่เลือก/จำนวน 0 · ระบบใส่จำนวนขาดให้แก้ได้', () => {
    expect(
      buildRequestItemsFromShortages([
        { materialId: 'm1', selected: true, quantity: '334.4' },
        { materialId: 'm2', selected: false, quantity: '50' },
        { materialId: 'm3', selected: true, quantity: '0' },
      ])
    ).toEqual([{ material_id: 'm1', quantity: 334.4 }]);
  });
});

describe('งานของฉัน — จัดซื้อ', () => {
  const data = {
    todayKey: '2026-11-27',
    orders: [
      {
        id: 'p2',
        status: 'pending_approval',
        submitted_at: '2026-11-27T03:00:00Z',
        document_number: 'PO-2569-0002',
        supplier_name: 'บริษัท สารดี',
        item_count: 2,
        total_amount: 34282.8,
      },
      {
        id: 'p1',
        status: 'pending_approval',
        submitted_at: '2026-11-26T03:00:00Z',
        document_number: 'PO-2569-0001',
        supplier_name: 'บริษัท เอ',
        item_count: 1,
        total_amount: null,
      },
      {
        id: 'd1',
        status: 'draft',
        returned_reason: 'ต่อรองราคา',
        document_number: 'PO-2569-0003',
        item_count: 1,
      },
      { id: 'a1', status: 'approved', document_number: 'PO-2569-0004', item_count: 1 },
      { id: 'a2', status: 'approved', document_number: 'PO-2569-0005', item_count: 1 },
    ],
    openRequests: [{ id: 'r1', document_number: 'PR-2569-0001', purchase_request_items: [{}] }],
    scheduledArrivals: [
      {
        id: 'v1',
        purchase_order_id: 'a2',
        expected_date: '2026-11-27',
        expected_time: '10:00:00',
        expected_at: '2026-11-27T03:00:00Z',
        material_codes: 'M-0001',
        purchase_order_number: 'PO-2569-0005',
      },
    ],
  };
  it('ผู้บริหาร: PO รออนุมัติ (ส่งก่อนขึ้นก่อน) แตะเพื่ออนุมัติ', () => {
    const tasks = buildPurchasingTasks('executive', data);
    const approvals = tasks.filter((task) => task.key.startsWith('po-approve'));
    expect(approvals.map((task) => task.title)).toEqual([
      'PO รออนุมัติ — บริษัท เอ',
      'PO รออนุมัติ — บริษัท สารดี',
    ]);
    expect(approvals[1].description).toBe('PO-2569-0002 · 2 รายการ · 34,282.80 บาท');
    expect(approvals[0].href).toBe('#/purchasing/orders/p1');
  });
  it('จัดซื้อ: ตีกลับ · ใบขอซื้อรอทำ PO · อนุมัติแล้วยังไม่นัด · ของเข้าวันนี้ — ไม่มีการ์ดอนุมัติ', () => {
    const keys = buildPurchasingTasks('purchasing', data).map((task) => task.key);
    expect(keys).toEqual(['po-returned-d1', 'pr-open-r1', 'po-schedule-a1', 'arrival-v1']);
  });
  it('คลัง: เห็นแค่ของเข้าวันนี้ · ฝ่ายผลิต: ไม่มีงานจัดซื้อ', () => {
    const warehouse = buildPurchasingTasks('warehouse', data);
    expect(warehouse.map((task) => task.title)).toEqual(['ของเข้าวันนี้ — M-0001']);
    expect(buildPurchasingTasks('production', data)).toEqual([]);
  });
});

describe('ตารางงานรวม — การ์ดของเข้า', () => {
  it('วางตามเวลานัด ปนกับกิจกรรม', () => {
    const grouped = groupScheduleByDay(
      ['2026-11-27', '2026-11-28'],
      [{ id: 'mix', planned_start: '2026-11-27T01:00:00Z' }],
      [],
      [{ id: 'in', expected_at: '2026-11-27T03:00:00Z' }]
    );
    expect(grouped[0].items.map((item) => `${item.kind}:${item.row.id}`)).toEqual([
      'activity:mix',
      'arrival:in',
    ]);
  });
  it('หน้าจัดซื้ออยู่ในช่องเมนู "ใบสั่งผลิต"', () => {
    expect(findActiveNavigationItem('/purchasing/orders/1').label).toBe('ใบสั่งผลิต');
  });
});
