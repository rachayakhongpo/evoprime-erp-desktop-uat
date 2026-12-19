/** เทสต์ชุด 6: ใบเบิก (เกิน/ขาด · Lot FIFO ที่หยิบได้ · ปุ่มส่งมอบ) · รับเข้าไม่มี PO · การ์ดงานของฉัน · เมนู */
import { describe, expect, it } from 'vitest';
import {
  allowsMultipleItems,
  deliverButtonText,
  describePickBalance,
  pickableLots,
} from '../../src/modules/warehouse/requisition-helpers.js';
import { buildRequisitionTasks } from '../../src/app/my-tasks/inventory-tasks.js';
import { findActiveNavigationItem, navigationItemsFor } from '../../src/app/navigation.js';

describe('ใบเบิก (mockup 06)', () => {
  it('เบิกเต็มถุง: ต้องการ 367.2 จ่าย 375 → เกิน 7.8 อยู่ใน WIP', () => {
    const result = describePickBalance({
      required: 367.2,
      pickingNow: 375,
      unit: 'kg',
      wipCode: 'WIP-MO-2026-0004',
    });
    expect(result.difference).toBe(7.8);
    expect(result.text).toBe('เบิกเกิน 7.8 kg (เต็มถุง) · ส่วนเกินจะอยู่ใน WIP-MO-2026-0004');
  });
  it('จ่ายไม่ครบ / ครบพอดี', () => {
    expect(
      describePickBalance({ required: 367.2, pickedBefore: 200, pickingNow: 100, unit: 'kg' }).text
    ).toBe('ยังขาด 67.2 kg (จ่ายเพิ่มจาก Lot ถัดไปได้)');
    expect(describePickBalance({ required: 60000, pickingNow: 60000, unit: 'pcs' }).tone).toBe(
      'teal'
    );
  });
  it('Lot ที่หยิบได้ = ยอดคลังหลัก − ที่จ่ายค้างส่งมอบ · เรียงวันรับ → วันหมดอายุ · ตัด Lot รอ QC/WIP', () => {
    const stock = [
      {
        lot_id: 'b',
        lot_number: 'M-0017-2611-003',
        material_id: 'm',
        status: 'released',
        location_type: 'main',
        location_id: 'L',
        quantity: 548.5,
        received_at: '2026-11-20',
        expiry_date: '2027-08-01',
      },
      {
        lot_id: 'a',
        lot_number: 'M-0017-2611-002',
        material_id: 'm',
        status: 'released',
        location_type: 'main',
        location_id: 'L',
        quantity: 600,
        received_at: '2026-11-14',
        expiry_date: '2027-03-01',
      },
      {
        lot_id: 'c',
        lot_number: 'M-0017-2611-004',
        material_id: 'm',
        status: 'hold',
        location_type: 'quarantine',
        location_id: 'Q',
        quantity: 598.5,
        received_at: '2026-11-27',
      },
      {
        lot_id: 'd',
        lot_number: 'M-0017-2611-001',
        material_id: 'm',
        status: 'released',
        location_type: 'wip',
        location_id: 'W',
        quantity: 7.8,
        received_at: '2026-11-01',
      },
    ];
    const lots = pickableLots(
      stock,
      [
        { lot_id: 'a', source_location_id: 'L', quantity: 600 },
        { lot_id: 'b', source_location_id: 'L', quantity: 48.5 },
      ],
      'm'
    );
    expect(lots.map((lot) => [lot.lot_number, lot.free_quantity])).toEqual([
      ['M-0017-2611-003', 500],
    ]);
  });
  it('suggests FEFO, skips expired stock, and places undated stock last', () => {
    const lot = (lot_number, received_at, expiry_date) => ({
      lot_number,
      received_at,
      expiry_date,
      status: 'released',
      location_type: 'main',
      material_id: 'm',
      quantity: 10,
      lot_id: lot_number,
      location_id: 'L',
    });
    const rows = [
      lot('later-exp', '2027-01-01', '2027-03-01'),
      lot('first-exp', '2027-01-10', '2027-02-01'),
      lot('expired', '2026-01-01', '2026-12-31'),
      lot('undated', '2026-02-01', null),
    ];
    expect(pickableLots(rows, [], 'm', '2027-01-15').map((row) => row.lot_number)).toEqual([
      'first-exp',
      'later-exp',
      'undated',
    ]);
  });
  it('ปุ่มส่งมอบบอกรอบ + รายการที่ยังค้างจ่าย', () => {
    expect(deliverButtonText([{ picked_quantity: 0, required_quantity: 1 }], 2)).toBe(
      'ส่งมอบรอบ 2 (ยังค้างจ่าย 1 รายการ)'
    );
    expect(
      deliverButtonText([
        { picked_quantity: 375, required_quantity: 367.2 },
        { picked_quantity: 0, required_quantity: 10 },
      ])
    ).toBe('ส่งมอบรอบ 1 (ยังค้างจ่าย 1 รายการ)');
    expect(deliverButtonText([{ picked_quantity: 10, required_quantity: 10 }])).toBe(
      'ส่งมอบรอบ 1 (ครบทั้งใบ)'
    );
  });
  it('รับเข้าไม่มี PO: หลายรายการได้เฉพาะยกยอดตั้งต้น', () => {
    expect(allowsMultipleItems('opening_balance')).toBe(true);
    expect(allowsMultipleItems('cash_purchase')).toBe(false);
  });
});

describe('งานของฉัน — ชุด 6', () => {
  const data = {
    userId: 'me',
    requisitions: [
      {
        id: 'r1',
        document_number: 'RQ-2026-0001',
        production_order_number: 'MO-2026-0004',
        status: 'requested',
      },
      {
        id: 'r2',
        document_number: 'RQ-2026-0002',
        production_order_number: 'MO-2026-0005',
        status: 'requested',
      },
      {
        id: 'r3',
        document_number: 'RQ-2026-0003',
        production_order_number: 'MO-2026-0006',
        sku_name: 'Ping',
        wip_location_code: 'WIP-MO-2026-0006',
        status: 'delivered',
      },
      {
        id: 'r4',
        document_number: 'RQ-2026-0004',
        production_order_number: 'MO-2026-0007',
        receipt_note: 'ขาด 1 ถุง',
        status: 'disputed',
      },
    ],
    nonPoPending: [
      {
        id: 'n1',
        document_number: 'NR-2026-0001',
        reason_code: 'opening_balance',
        line_count: 12,
        requested_by_name: 'วิชัย',
        created_by: 'other',
      },
      {
        id: 'n2',
        document_number: 'NR-2026-0002',
        reason_code: 'cash_purchase',
        line_count: 1,
        created_by: 'me',
      },
    ],
    fgDispatchPending: [
      {
        id: 'f1',
        lot_number: 'FG-2611-004-01',
        sku_id: 's',
        sku_code: 's0001',
        reason: 'customer',
        base_quantity: 24000,
        requested_by_name: 'วิชัย',
        created_by: 'other',
      },
    ],
    levelsBySku: {
      s: [
        { level: 1, unit_name: 'ซอง', units_per_level_below: 1 },
        { level: 2, unit_name: 'ลัง', units_per_level_below: 1200 },
      ],
    },
  };
  it('คลัง: "รอจ่ายของ 2 ใบ"', () => {
    const tasks = buildRequisitionTasks('warehouse', data);
    expect(tasks.map((task) => task.title)).toEqual(['รอจ่ายของ 2 ใบ']);
    expect(tasks[0].description).toBe('RQ-2026-0001 (MO-2026-0004), RQ-2026-0002 (MO-2026-0005)');
  });
  it('ผลิต: "ของมาถึงแล้ว รอรับ" ต่อใบ', () => {
    const tasks = buildRequisitionTasks('production', data);
    expect(tasks.map((task) => task.title)).toEqual(['ของมาถึงแล้ว รอรับ — RQ-2026-0003']);
    expect(tasks[0].href).toBe('#/requisitions/r3');
  });
  it('ผู้จัดการ: รอจ่าย + รอรับ + รับไม่ตรง + รับเข้าไม่มี PO (ไม่รวมของตัวเอง) + ขอส่งออก FG', () => {
    const keys = buildRequisitionTasks('factory_manager', data).map((task) => task.key);
    expect(keys).toEqual([
      'requisitions-waiting',
      'requisition-receive-r3',
      'requisition-dispute-r4',
      'non-po-n1',
      'fg-dispatch-f1',
    ]);
    const fg = buildRequisitionTasks('factory_manager', data).at(-1);
    expect(fg.description).toBe('s0001 · ส่งลูกค้า · 20 ลัง (24,000 ซอง) · โดย วิชัย');
  });
  it('ส่งมอบบางส่วน: คลังเห็น "ค้างจ่าย" · ผลิตรับรอบที่ส่งแล้วได้เลย', () => {
    const partial = {
      requisitions: [
        {
          id: 'p',
          document_number: 'RQ-2026-0009',
          production_order_number: 'MO-2026-0010',
          status: 'partially_delivered',
          pending_receipt_round_count: 1,
        },
      ],
    };
    expect(buildRequisitionTasks('warehouse', partial)[0].description).toBe(
      'RQ-2026-0009 (MO-2026-0010) ค้างจ่าย'
    );
    expect(buildRequisitionTasks('production', partial).map((task) => task.key)).toEqual([
      'requisition-receive-p',
    ]);
  });
  it('วางแผน/QC: ไม่มีการ์ดใบเบิก', () => {
    expect(buildRequisitionTasks('planner', data)).toEqual([]);
    expect(buildRequisitionTasks('qc', data)).toEqual([]);
  });
  it('หน้าใบเบิกอยู่ช่อง "สต็อก" ของคลัง', () => {
    expect(findActiveNavigationItem('/requisitions/1', navigationItemsFor('warehouse')).label).toBe(
      'สต็อก'
    );
  });
});
