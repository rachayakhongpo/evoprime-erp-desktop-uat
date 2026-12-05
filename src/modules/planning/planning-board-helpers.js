/**
 * ตัวช่วยตารางงานรวม (ฟังก์ชันล้วน เทสต์ได้)
 * ทำอะไร: จัดกลุ่มการ์ดตามวัน (เวลาไทย) และวางการ์ด "คิวชน" ในวันที่เกิด
 * ตัวอย่าง: ช่วง 3 วัน 14-16 พ.ย. · ผสม L1 14 พ.ย. 08:00 · ห้อง L2 ชน 14 พ.ย. → วัน 14 มี 2 การ์ด (ผสม + คิวชน) วัน 15-16 ว่าง
 */
import { thaiDateKey } from '../../shared/utils/thai-format.js';

export const PLANNING_RANGE_OPTIONS = [3, 7, 15];

/**
 * @param {string[]} dateKeys วันในช่วง (YYYY-MM-DD) เรียงแล้ว
 * @param {object[]} activities แถวจาก v_master_schedule
 * @param {object[]} conflicts แถวจาก v_room_schedule_conflicts
 * @param {object[]} [arrivals] แถวจาก v_material_arrivals (นัดของเข้า) — วางตามเวลานัด expected_at
 *   ตัวอย่าง: ของเข้า 14 พ.ย. 10:00 · ผสม 14 พ.ย. 08:00 → วัน 14: ผสม (08:00) แล้วตามด้วยของเข้า (10:00)
 * @returns {{ dateKey: string, items: { kind: 'activity'|'conflict'|'arrival', row: object }[] }[]}
 */
export function groupScheduleByDay(dateKeys, activities, conflicts, arrivals = []) {
  const days = new Map(dateKeys.map((dateKey) => [dateKey, []]));
  const firstDay = dateKeys[0];
  const place = (timestamp, item) => {
    // กิจกรรมที่เริ่มก่อนช่วง (ยังค้างอยู่) แสดงในวันแรกของช่วง
    const key = thaiDateKey(timestamp);
    const target = days.has(key) ? key : key < firstDay ? firstDay : null;
    if (target) days.get(target).push(item);
  };
  // คิวชนขึ้นก่อนในวันนั้น (ต้องแก้ก่อน)
  for (const conflict of conflicts)
    place(laterStart(conflict), { kind: 'conflict', row: conflict });
  // กิจกรรม + ของเข้า เรียงตามเวลาจริง (เทียบเป็นมิลลิวินาที เพราะรูปแบบเวลาอาจต่างกัน)
  const timed = [
    ...activities.map((row) => ({ time: row.planned_start, item: { kind: 'activity', row } })),
    ...arrivals.map((row) => ({ time: row.expected_at, item: { kind: 'arrival', row } })),
  ].sort((first, second) => new Date(first.time) - new Date(second.time));
  for (const entry of timed) place(entry.time, entry.item);
  return [...days.entries()].map(([dateKey, items]) => ({ dateKey, items }));
}

/** เวลาที่เริ่มชน = เวลาเริ่มของการ์ดที่เริ่มทีหลัง */
function laterStart(conflict) {
  return conflict.first_start > conflict.second_start
    ? conflict.first_start
    : conflict.second_start;
}

/** ข้อความคิวชน ตัวอย่าง: "MO-2569-0001 13:00 และ MO-2569-0005 14:00" */
export function describeConflictPair(conflict, formatTime) {
  return `${conflict.first_production_order_number} ${formatTime(conflict.first_start)} และ ${conflict.second_production_order_number} ${formatTime(conflict.second_start)}`;
}
