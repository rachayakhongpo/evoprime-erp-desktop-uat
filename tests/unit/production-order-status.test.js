/** เทสต์สถานะใบสั่งผลิตฝั่งหน้าจอ ให้ตรงกับฟังก์ชัน allowed_next_production_statuses() ใน migration */
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  ALLOWED_NEXT_STATUSES,
  availableStatusActions,
  primaryStatusAction,
  PRODUCTION_ORDER_STATUSES,
} from '../../src/shared/constants/production-order-status.js';
import { describeTimelineEvent } from '../../src/modules/production-orders/production-order-detail-page.js';
import { filterOrdersByGroup } from '../../src/modules/production-orders/production-order-list-page.js';

const migration = readFileSync(
  new URL('../../supabase/migrations/202611241010_production_orders.sql', import.meta.url),
  'utf8'
);

describe('ลำดับสถานะตรงกับ migration', () => {
  const sqlTransitions = Object.fromEntries(
    [...migration.matchAll(/when '(\w+)' then array\[([^\]]*)\]/g)].map((match) => [
      match[1],
      [...match[2].matchAll(/'(\w+)'/g)].map((item) => item[1]),
    ])
  );
  it.each(Object.keys(sqlTransitions))('%s', (status) => {
    expect(ALLOWED_NEXT_STATUSES[status]).toEqual(sqlTransitions[status]);
  });
  it('สถานะจบ (ส่งแล้ว/ยกเลิก) ไม่มีทางไปต่อ และทุกสถานะใน check constraint มีชื่อไทย', () => {
    expect(ALLOWED_NEXT_STATUSES.shipped_closed).toEqual([]);
    expect(ALLOWED_NEXT_STATUSES.cancelled).toEqual([]);
    const checkList = migration.match(
      /status text not null default 'draft' check \(status in \(([\s\S]*?)\)\)/
    )[1];
    for (const [, status] of checkList.matchAll(/'(\w+)'/g))
      expect(PRODUCTION_ORDER_STATUSES[status]).toBeDefined();
  });
});

describe('ปุ่มเปลี่ยนสถานะตามสิทธิ์', () => {
  it('ร่าง + วางแผน: รอสาร/พร้อมผลิต (ยกเลิกไม่ได้)', () => {
    expect(
      availableStatusActions('draft', { canChangeStatus: true, canCancel: false }).map(
        (action) => action.status
      )
    ).toEqual(['waiting_materials', 'ready_to_produce']);
  });
  it('พร้อมผลิต + ผู้จัดการ: มีปุ่มเริ่มผลิตและยกเลิก', () => {
    const actions = availableStatusActions('ready_to_produce', {
      canChangeStatus: true,
      canCancel: true,
    });
    expect(actions.find((action) => action.status === 'in_production').label).toBe('เริ่มผลิต');
    expect(actions.find((action) => action.isCancel)).toBeDefined();
  });
  it('ปุ่มหลัก = ก้าวไปข้างหน้าไกลสุด (ไม่ใช่ถอยไปรอสาร/ยกเลิก)', () => {
    const all = { canChangeStatus: true, canCancel: true };
    expect(primaryStatusAction(availableStatusActions('ready_to_produce', all)).label).toBe(
      'เริ่มผลิต'
    );
    expect(primaryStatusAction(availableStatusActions('draft', all)).label).toBe('พร้อมผลิต');
    expect(primaryStatusAction(availableStatusActions('shipped_closed', all))).toBeNull();
  });
  it('ฝ่ายผลิต (ไม่มีสิทธิ์): ไม่มีปุ่ม', () => {
    expect(availableStatusActions('draft', { canChangeStatus: false, canCancel: false })).toEqual(
      []
    );
  });
});

describe('ไทม์ไลน์และตัวกรอง', () => {
  it('ข้อความไทม์ไลน์', () => {
    expect(describeTimelineEvent({ event_type: 'created' })).toBe('สร้างใบสั่งผลิต');
    expect(
      describeTimelineEvent({
        event_type: 'status_changed',
        from_status: 'ready_to_produce',
        to_status: 'in_production',
      })
    ).toBe('เปลี่ยนสถานะ: พร้อมผลิต → กำลังผลิต');
    expect(describeTimelineEvent({ event_type: 'cancelled', note: 'ลูกค้าเลื่อน' })).toBe(
      'ยกเลิก: ลูกค้าเลื่อน'
    );
    expect(describeTimelineEvent({ event_type: 'note', note: 'เครื่องผสมเสียงดัง' })).toBe(
      'เครื่องผสมเสียงดัง'
    );
  });
  it('กรองกลุ่มสถานะ', () => {
    const orders = [{ status: 'draft' }, { status: 'in_production' }, { status: 'cancelled' }];
    expect(filterOrdersByGroup(orders, 'open')).toEqual([{ status: 'draft' }]);
    expect(filterOrdersByGroup(orders, 'closed')).toEqual([{ status: 'cancelled' }]);
  });
});
