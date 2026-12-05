/** เทสต์หน้าผลิต (ชุด 8): ขั้นที่กำลังทำ · ส่วนต่างการชั่ง ±1% · บรรจุภัณฑ์ที่ควรตัด · การ์ดงานของฉัน · เมนู */
import { describe, expect, it } from 'vitest';
import {
  activeStep,
  batchTitle,
  describeWeighing,
  expectedPackagingQuantity,
  stepStatusOf,
} from '../../src/modules/production/production-helpers.js';
import { buildProductionTasks } from '../../src/app/my-tasks/inventory-tasks.js';
import { findActiveNavigationItem, navigationItemsFor } from '../../src/app/navigation.js';

describe('ขั้นตอนผลิต (mockup 07)', () => {
  it('ขั้นที่กำลังทำ = ขั้นแรกที่ยังไม่ผ่าน', () => {
    const steps = [
      { id: 'c', step_order: 3, status: 'pending' },
      { id: 'a', step_order: 1, status: 'passed' },
      { id: 'b', step_order: 2, status: 'in_progress' },
    ];
    expect(activeStep(steps).id).toBe('b');
    expect(activeStep(steps.map((step) => ({ ...step, status: 'passed' })))).toBeNull();
  });
  it('ชื่อ Batch', () => {
    expect(
      batchTitle({ batch_number: 'B-2026-0004-2', planned_batch_count: 3, room_code: 'L1' })
    ).toBe('B-2026-0004-2 / 3 · ห้อง L1');
  });
  it('ชั่ง: +1.23% เกินเกณฑ์ ±1% · ยังไม่ชั่ง · ยังขาด', () => {
    expect(
      describeWeighing({ target: 122.4, weighed: 123.9, tolerancePercent: 1, unit: 'kg' })
    ).toMatchObject({
      percent: 1.23,
      outOfTolerance: true,
      text: '+1.23% จากเป้า · เกิน ±1% ต้องใส่เหตุผล',
    });
    expect(
      describeWeighing({ target: 122.4, weighed: 122.5, tolerancePercent: 1, unit: 'kg' }).text
    ).toBe('+0.08% จากเป้า · อยู่ในเกณฑ์');
    expect(
      describeWeighing({ target: 122.4, weighed: 0, tolerancePercent: 1, unit: 'kg' }).text
    ).toBe('เป้า 122.4 kg · ยังไม่ชั่ง');
    expect(
      describeWeighing({ target: 100, weighed: 50, tolerancePercent: 1, unit: 'kg' }).text
    ).toBe('ยังขาด 50 kg (-50%)');
  });
  it('บรรจุภัณฑ์ตัดอัตโนมัติ = ต่อหน่วย × บรรจุได้', () => {
    expect(expectedPackagingQuantity({ quantityPerUnit: 1, filledUnits: 8900 })).toBe(8900);
    expect(expectedPackagingQuantity({ quantityPerUnit: 1 / 30, filledUnits: 9000 })).toBe(300);
  });
  it('ขั้นชั่งเสร็จแสดง "เสร็จ" (ไม่ต้องรอ QC) · ขั้นอื่นแสดง QC ผ่าน', () => {
    expect(stepStatusOf({ step_type: 'weighing', status: 'passed' }).label).toBe('เสร็จ');
    expect(stepStatusOf({ step_type: 'mixing', status: 'passed' }).label).toBe('QC ผ่าน');
  });
});

describe('งานของฉัน — ผลิต', () => {
  const data = {
    batches: [
      { batch_number: 'B-2026-0004-1', status: 'mixing', materials_received: true },
      { batch_number: 'B-2026-0004-2', status: 'waiting', materials_received: true },
      { batch_number: 'B-2026-0005-1', status: 'waiting', materials_received: false },
    ],
    steps: [
      {
        id: 's1',
        batch_id: 'b1',
        batch_number: 'B-2026-0004-1',
        step_type: 'weighing',
        status: 'qc_pending',
      },
      {
        id: 's2',
        batch_id: 'b2',
        batch_number: 'B-2026-0003-1',
        step_type: 'mixing',
        status: 'failed',
        failure_note: 'ความชื้นสูง',
      },
    ],
    issues: [
      {
        id: 'i1',
        batch_id: 'b1',
        batch_number: 'B-2026-0004-1',
        description: 'เครื่องเสีย',
        reported_by_name: 'สมศักดิ์',
      },
    ],
  };
  it('ฝ่ายผลิต: กำลังทำ + พร้อมเริ่ม (เฉพาะที่รับของแล้ว)', () => {
    expect(buildProductionTasks('production', data).map((task) => task.title)).toEqual([
      'Batch กำลังทำ 1',
      'Batch พร้อมเริ่ม 1',
    ]);
  });
  it('QC: การ์ดรอ QC ต่อขั้น', () => {
    expect(buildProductionTasks('qc', data).map((task) => task.title)).toEqual([
      'QC ระหว่างผลิต — B-2026-0004-1 ขั้นชั่ง',
    ]);
  });
  it('ผู้จัดการ: หยุดงาน + ปัญหา (+ ทำงานผลิตได้)', () => {
    expect(buildProductionTasks('factory_manager', data).map((task) => task.key)).toEqual([
      'batches-active',
      'batches-ready',
      'step-failed-s2',
      'issue-i1',
    ]);
  });
  it('คลัง: ไม่มีการ์ดผลิต · หน้า Batch อยู่ช่อง "ใบสั่งผลิต"', () => {
    expect(buildProductionTasks('warehouse', data)).toEqual([]);
    expect(findActiveNavigationItem('/batches/1', navigationItemsFor('production')).label).toBe(
      'ใบสั่งผลิต'
    );
  });
});
