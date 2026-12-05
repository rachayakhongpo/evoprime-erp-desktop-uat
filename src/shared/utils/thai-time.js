/**
 * แปลงวันที่+เวลาที่กรอก (เวลาไทย) ↔ timestamp ที่เก็บในฐานข้อมูล
 * กติกาสำคัญ: ช่องกรอกเป็นเวลาไทยเสมอ ไม่ขึ้นกับเขตเวลาของเครื่อง (แท็บเล็ตตั้งผิดโซนก็ไม่เพี้ยน)
 * ตัวอย่าง: ('2026-11-16', '08:00') → '2026-11-16T08:00:00+07:00'
 */
import { formatThaiTime, thaiDateKey } from './thai-format.js';

const THAI_UTC_OFFSET = '+07:00';
const DAY_IN_MILLISECONDS = 24 * 60 * 60 * 1000;

export function toThaiTimestamp(dateText, timeText) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateText ?? '') || !/^\d{2}:\d{2}$/.test(timeText ?? ''))
    return null;
  return `${dateText}T${timeText}:00${THAI_UTC_OFFSET}`;
}

/** timestamp → { date: 'YYYY-MM-DD', time: 'HH:MM' } ตามเวลาไทย (ใช้เติมฟอร์มแก้) */
export function fromThaiTimestamp(timestamp) {
  return { date: thaiDateKey(timestamp), time: formatThaiTime(timestamp) };
}

/** เที่ยงคืนวันนี้ตามเวลาไทย เช่น 2026-11-24T00:00:00+07:00 */
export function startOfThaiDay(date = new Date()) {
  return new Date(`${thaiDateKey(date)}T00:00:00${THAI_UTC_OFFSET}`);
}

/**
 * ช่วงวันของตารางงาน: วันนี้ 00:00 ถึงอีก N วัน (ไม่รวม)
 * ตัวอย่าง: วันนี้ 14 พ.ย. ช่วง 3 วัน → 14 พ.ย. 00:00 ถึง 17 พ.ย. 00:00 (แสดง 14, 15, 16)
 */
export function planningRange(dayCount, today = new Date()) {
  const start = startOfThaiDay(today);
  return { start, end: new Date(start.getTime() + dayCount * DAY_IN_MILLISECONDS) };
}

/** วันที่ (YYYY-MM-DD) ทุกวันในช่วง สำหรับวาดหัววันแม้ไม่มีกิจกรรม */
export function listThaiDateKeys({ start, end }) {
  const keys = [];
  for (let time = start.getTime(); time < end.getTime(); time += DAY_IN_MILLISECONDS)
    keys.push(thaiDateKey(time));
  return keys;
}
