/** เทสต์ Code สาร M-0001 (CLAUDE.md ข้อ 4) */
import { describe, expect, it } from 'vitest';
import { formatMaterialCode, isValidMaterialCode } from '../../src/shared/utils/material-code.js';

describe('Code สาร', () => {
  it('เติมศูนย์ให้ครบ 4 หลัก', () => {
    expect(formatMaterialCode(1)).toBe('M-0001');
    expect(formatMaterialCode(42)).toBe('M-0042');
    expect(formatMaterialCode(9999)).toBe('M-9999');
  });

  it('เกิน 4 หลักไม่ตัดทิ้ง', () => {
    expect(formatMaterialCode(10000)).toBe('M-10000');
  });

  it('ปฏิเสธเลขที่ไม่ใช่จำนวนเต็มบวก', () => {
    expect(() => formatMaterialCode(0)).toThrow();
    expect(() => formatMaterialCode(1.5)).toThrow();
  });

  it('ตรวจรูปแบบ', () => {
    expect(isValidMaterialCode('M-0001')).toBe(true);
    expect(isValidMaterialCode('M-12345')).toBe(true);
    expect(isValidMaterialCode('M-001')).toBe(false);
    expect(isValidMaterialCode('VIT-0001')).toBe(false);
    expect(isValidMaterialCode(null)).toBe(false);
  });
});
