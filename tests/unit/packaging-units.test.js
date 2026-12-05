/** เทสต์หน่วยบรรจุ ซอง → กล่อง → ลัง (ตัวเลขจากโรงงานจริง) */
import { describe, expect, it } from 'vitest';
import {
  baseUnitsPerLevel,
  convertToBaseUnits,
  splitBaseUnits,
  validatePackagingLevels,
} from '../../src/shared/utils/packaging-units.js';

const SACHET_BOX_CARTON = [
  { level: 1, unitName: 'ซอง', unitsPerLevelBelow: 1 },
  { level: 2, unitName: 'กล่อง', unitsPerLevelBelow: 30 },
  { level: 3, unitName: 'ลัง', unitsPerLevelBelow: 30 },
];

describe('หน่วยบรรจุ', () => {
  it('50 ลัง × 30 กล่อง × 30 ซอง = 45,000 ซอง', () => {
    expect(convertToBaseUnits(SACHET_BOX_CARTON, 50, 3)).toBe(45000);
  });

  it('1 ลัง = 900 ซอง, 1 กล่อง = 30 ซอง', () => {
    expect(baseUnitsPerLevel(SACHET_BOX_CARTON, 3)).toBe(900);
    expect(baseUnitsPerLevel(SACHET_BOX_CARTON, 2)).toBe(30);
    expect(baseUnitsPerLevel(SACHET_BOX_CARTON, 1)).toBe(1);
  });

  it('แตก 45,015 ซอง เป็น 50 ลัง 0 กล่อง 15 ซอง', () => {
    expect(splitBaseUnits(SACHET_BOX_CARTON, 45015)).toEqual([
      { level: 3, unitName: 'ลัง', quantity: 50 },
      { level: 2, unitName: 'กล่อง', quantity: 0 },
      { level: 1, unitName: 'ซอง', quantity: 15 },
    ]);
  });

  it('รับชั้นที่ส่งมาไม่เรียงได้', () => {
    expect(convertToBaseUnits([...SACHET_BOX_CARTON].reverse(), 2, 2)).toBe(60);
  });

  it('ปฏิเสธโครงที่ผิด', () => {
    expect(() => validatePackagingLevels([])).toThrow();
    expect(() =>
      validatePackagingLevels([{ level: 1, unitName: 'ซอง', unitsPerLevelBelow: 2 }])
    ).toThrow('ชั้นที่ 1');
    expect(() =>
      validatePackagingLevels([
        { level: 1, unitName: 'ซอง', unitsPerLevelBelow: 1 },
        { level: 3, unitName: 'ลัง', unitsPerLevelBelow: 30 },
      ])
    ).toThrow('ต่อเนื่อง');
    expect(() =>
      validatePackagingLevels([
        { level: 1, unitName: 'ซอง', unitsPerLevelBelow: 1 },
        { level: 2, unitName: 'กล่อง', unitsPerLevelBelow: 2.5 },
      ])
    ).toThrow('จำนวนเต็มบวก');
    expect(() => baseUnitsPerLevel(SACHET_BOX_CARTON, 4)).toThrow();
  });
});
