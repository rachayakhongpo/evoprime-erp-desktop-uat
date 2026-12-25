/** เทสต์ตารางความลับสูตรฝั่ง UI ให้ตรง Blueprint 11.2 (ฝั่งฐานข้อมูลเทสต์ใน tests/db/) */
import { describe, expect, it } from 'vitest';
import { POSITIONS } from '../../src/shared/constants/positions.js';
import {
  canSeeCosts,
  canSeeFormulaPercentages,
  canSeeMaterialCode,
  canSeeMaterialNames,
  formatMaterialLabel,
} from '../../src/shared/constants/formula-visibility.js';

// [ตำแหน่ง, ชื่อสารจริง, สูตร %, ต้นทุน]
const EXPECTED_MATRIX = [
  [POSITIONS.CUSTOMER_SERVICE, false, false, false],
  [POSITIONS.TECHNICIAN, false, false, false],
  [POSITIONS.DRIVER, false, false, false],
  [POSITIONS.GRAPHIC_DESIGN, false, false, false],
  [POSITIONS.SALES, false, false, false],
  [POSITIONS.EXECUTIVE, true, true, true],
  [POSITIONS.RD, true, true, true],
  [POSITIONS.PURCHASING, true, false, true],
  [POSITIONS.WAREHOUSE, true, false, false],
  [POSITIONS.QC, true, false, false],
  [POSITIONS.PLANNER, false, false, false],
  [POSITIONS.PRODUCTION, false, false, false],
  [POSITIONS.PACKING, false, false, false],
  [POSITIONS.FINANCE, false, false, false],
  [POSITIONS.CHIEF_ACCOUNTANT, false, false, false], // ชุด 27: ต้นทุน/กำไร = ผู้บริหารเท่านั้น
  [POSITIONS.ASSISTANT, false, false, false],
  [POSITIONS.FACTORY_MANAGER, true, false, false],
  [POSITIONS.DEVELOPER, false, false, false], // ชุด 28: ผู้พัฒนาระบบ — ไม่เห็นความลับสูตร (สลับมุมมองก็ไม่เห็น)
];

describe('ความลับสูตร (Blueprint 11.2)', () => {
  it('ครอบคลุมทุกตำแหน่ง', () => {
    expect(EXPECTED_MATRIX.map(([position]) => position).sort()).toEqual(
      Object.values(POSITIONS).sort()
    );
  });

  it.each(EXPECTED_MATRIX)(
    '%s → ชื่อ %s · สูตร %s · ต้นทุน %s',
    (position, name, percent, cost) => {
      expect(canSeeMaterialCode(position)).toBe(true);
      expect(canSeeMaterialNames(position)).toBe(name);
      expect(canSeeFormulaPercentages(position)).toBe(percent);
      expect(canSeeCosts(position)).toBe(cost);
    }
  );

  it('ไม่มีตำแหน่ง / ตำแหน่งแปลก → ไม่เห็นอะไร', () => {
    for (const position of [null, undefined, '', 'admin']) {
      expect(canSeeMaterialCode(position)).toBe(false);
      expect(canSeeMaterialNames(position)).toBe(false);
      expect(canSeeFormulaPercentages(position)).toBe(false);
    }
  });

  it('ป้ายชื่อสาร: ผลิตเห็นแค่ Code แม้มีชื่อหลุดมา', () => {
    expect(formatMaterialLabel(POSITIONS.PRODUCTION, 'M-0001', 'วิตามินซี')).toBe('M-0001');
    expect(formatMaterialLabel(POSITIONS.QC, 'M-0001', 'วิตามินซี')).toBe('M-0001 · วิตามินซี');
    expect(formatMaterialLabel(POSITIONS.QC, 'M-0001', null)).toBe('M-0001');
  });
});
