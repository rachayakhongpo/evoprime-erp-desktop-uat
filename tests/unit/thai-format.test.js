/** เทสต์รูปแบบวันที่/ตัวเลขไทย (ปี พ.ศ. · เวลาไทยเสมอ) */
import { describe, expect, it } from 'vitest';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiDayHeading,
  formatThaiLongDate,
  formatThaiShortDate,
  thaiDateKey,
} from '../../src/shared/utils/thai-format.js';

describe('วันที่ไทย', () => {
  it('หัวหน้างานของฉัน: "พุธ 4 พ.ย. 2569" (ตาม mockup 01)', () => {
    expect(formatThaiLongDate('2026-11-04T03:00:00Z')).toBe('พุธ 4 พ.ย. 2569');
  });
  it('ใช้เวลาไทย: 31 ธ.ค. 17:30 UTC = 1 ม.ค. 00:30 ที่ไทย → ปีใหม่แล้ว', () => {
    expect(formatThaiLongDate('2026-12-31T17:30:00Z')).toBe('ศุกร์ 1 ม.ค. 2570');
    expect(thaiDateKey('2026-12-31T17:30:00Z')).toBe('2027-01-01');
  });
  it('หัววันตารางงาน "พฤ 12 พ.ย." · วันสั้น · วันเวลา', () => {
    expect(formatThaiDayHeading('2026-11-12T01:00:00Z')).toBe('พฤ 12 พ.ย.');
    expect(formatThaiShortDate('2026-11-20')).toBe('20 พ.ย.');
    expect(formatThaiDateTime('2026-11-15T02:12:00Z')).toBe('15 พ.ย. 09:12');
  });
});

describe('ตัวเลข', () => {
  it('คั่นหลักพัน ทศนิยมตามต้องการ ค่าว่างเป็น -', () => {
    expect(formatNumber(45000)).toBe('45,000');
    expect(formatNumber(367.2)).toBe('367.2');
    expect(formatNumber(1.17888, 4)).toBe('1.1789');
    expect(formatNumber(null)).toBe('-');
  });
});
