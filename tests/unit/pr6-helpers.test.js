/** เทสต์งานชุด PR #6: ขั้นลงแผน 5 ขั้น · การ์ดคำขอเลื่อน · เลือก BOM ที่จะแก้ · สิทธิ์เห็นกลุ่มสาร */
import { describe, expect, it } from 'vitest';
import {
  describeMissingSteps,
  missingPlanSteps,
  PLAN_STEPS_HELP,
} from '../../src/modules/production-orders/plan-steps.js';
import { describeRescheduleRequest } from '../../src/modules/production-orders/reschedule-requests.js';
import { buildRescheduleTasks } from '../../src/app/my-tasks/order-tasks.js';
import { pickEditingBom } from '../../src/modules/settings/bom-formula-editor-page.js';
import { visibleMasterDataEntities } from '../../src/modules/settings/settings-page.js';

describe('ลงแผน 5 ขั้น', () => {
  it('ข้อความช่วย', () => {
    expect(PLAN_STEPS_HELP).toBe('ลงแผนให้ครบ 5 ขั้น: เบิก+ชั่ง → ผสม → บรรจุ → แพ็ค → ส่ง');
  });
  it('ขั้นที่ยังไม่ลง (การ์ดยกเลิกไม่นับ)', () => {
    const activities = [
      { activity_type: 'dispense_weigh', status: 'done' },
      { activity_type: 'mixing', status: 'planned' },
      { activity_type: 'filling', status: 'cancelled' },
    ];
    expect(missingPlanSteps(activities)).toEqual(['filling', 'packing', 'shipping']);
    expect(describeMissingSteps(missingPlanSteps(activities))).toBe('ยังไม่ลง: บรรจุ, แพ็ค, ส่ง');
    expect(describeMissingSteps([])).toBe('ลงแผนครบ 5 ขั้นแล้ว');
  });
});

describe('คำขอเลื่อนแผน', () => {
  const request = {
    id: 'r1',
    status: 'pending',
    reason: 'เครื่องผสม L2 ซ่อม',
    requester_nickname: 'วิชัย',
    requester_position_code: 'production',
    production_order_number: 'MO-2569-0001',
    from_activity_type: 'mixing',
    from_activity_start: '2026-11-06T01:00:00Z',
    shift_days: 1,
    room_code: 'L2',
  };
  it('ข้อความแบบ mockup 01', () => {
    expect(describeRescheduleRequest(request)).toBe(
      'วิชัย: เครื่องผสม L2 ซ่อม · ขอเลื่อนผสม MO-2569-0001 +1 วัน ไป 7 พ.ย.'
    );
    expect(
      describeRescheduleRequest({
        ...request,
        from_activity_type: null,
        from_activity_start: null,
        shift_days: -2,
      })
    ).toBe('วิชัย: เครื่องผสม L2 ซ่อม · ขอเลื่อนทั้งชุด MO-2569-0001 -2 วัน');
  });
  it('การ์ด: วางแผน/ผู้บริหารเห็นพร้อมปุ่ม · ฝ่ายอื่นไม่เห็น · ตัดสินแล้วไม่ขึ้น', () => {
    const tasks = buildRescheduleTasks(
      'planner',
      [request, { ...request, id: 'r2', status: 'approved' }],
      () => 'x'
    );
    expect(tasks).toHaveLength(1);
    expect(tasks[0].title).toBe('ขอเลื่อนผลิต — ห้อง L2');
    expect(tasks[0].chip.text).toBe('จากฝ่ายผลิต');
    expect(tasks[0].actions.map((action) => action.label)).toEqual(['เลื่อนทั้งชุด', 'ดูตารางงาน']);
    expect(buildRescheduleTasks('production', [request], () => 'x')).toEqual([]);
  });
});

describe('หน้าแก้สูตร: เลือก BOM ที่จะแก้', () => {
  it('ใช้งานอยู่ก่อน → ร่างล่าสุด → เวอร์ชันล่าสุด → ไม่มี', () => {
    expect(
      pickEditingBom([
        { version: 1, status: 'archived' },
        { version: 2, status: 'active' },
        { version: 3, status: 'draft' },
      ]).version
    ).toBe(2);
    expect(
      pickEditingBom([
        { version: 1, status: 'draft' },
        { version: 2, status: 'draft' },
      ]).version
    ).toBe(2);
    expect(
      pickEditingBom([
        { version: 1, status: 'archived' },
        { version: 4, status: 'archived' },
      ]).version
    ).toBe(4);
    expect(pickEditingBom([])).toBeNull();
  });
});

describe('กลุ่มสาร', () => {
  it('เห็นเฉพาะตำแหน่งที่เห็นชื่อสารจริง', () => {
    const keys = (position) => visibleMasterDataEntities(position).map((entity) => entity.key);
    expect(keys('purchasing')).toContain('material-groups');
    expect(keys('qc')).toContain('material-groups');
    expect(keys('planner')).not.toContain('material-groups');
    expect(keys('production')).not.toContain('material-groups');
  });
});
