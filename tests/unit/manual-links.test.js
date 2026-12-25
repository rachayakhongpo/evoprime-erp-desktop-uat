/**
 * เทสต์ลิงก์ "ดาวน์โหลดคู่มือของฉัน" — ตำแหน่งได้คู่มือของตัวเอง · ผู้บริหารเห็นครบทุกเล่ม · ทุกตำแหน่งมีไฟล์ PDF ใน docs/manuals
 */
import { existsSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { MANUAL_POSITION_CODES, manualLinksFor } from '../../src/modules/settings/manual-links.js';
import { POSITIONS } from '../../src/shared/constants/positions.js';

describe('manualLinksFor', () => {
  it('พนักงานคลังได้คู่มือคลัง ไม่เห็นเล่มอื่น', () => {
    const links = manualLinksFor('warehouse');
    expect(links.mine).toEqual({
      code: 'warehouse',
      href: '/manuals/warehouse.pdf',
      label: 'คู่มือคลังสินค้า',
    });
    expect(links.all).toEqual([]);
  });

  it('ผู้บริหารเห็นครบ 13 เล่ม', () => {
    const links = manualLinksFor('executive');
    expect(links.mine.href).toBe('/manuals/executive.pdf');
    expect(links.all).toHaveLength(13);
  });

  it('ผู้บริหารดูในฐานะ QC → คู่มือของฉัน = QC แต่ยังเห็นครบทุกเล่ม', () => {
    const links = manualLinksFor('qc', 'executive');
    expect(links.mine.code).toBe('qc');
    expect(links.all).toHaveLength(13);
  });

  it('ผู้พัฒนาระบบ (ชุด 28) ดูในฐานะผู้บริหาร → คู่มือของฉัน = ผู้บริหาร · เห็นครบทุกเล่ม', () => {
    const links = manualLinksFor('executive', 'developer');
    expect(links.mine.code).toBe('executive');
    expect(links.all).toHaveLength(13);
    expect(manualLinksFor('developer').mine.label).toBe('คู่มือผู้พัฒนาระบบ');
  });

  it('ยังไม่มีตำแหน่ง → ไม่มีลิงก์', () => {
    expect(manualLinksFor(null)).toEqual({ mine: null, all: [] });
  });

  it('ตำแหน่งที่มีคู่มือมีไฟล์ PDF ใน docs/manuals', () => {
    for (const position of [
      POSITIONS.SALES,
      POSITIONS.CUSTOMER_SERVICE,
      POSITIONS.TECHNICIAN,
      POSITIONS.DRIVER,
      POSITIONS.GRAPHIC_DESIGN,
    ]) {
      expect(manualLinksFor(position)).toEqual({ mine: null, all: [] });
    }
    for (const code of MANUAL_POSITION_CODES) {
      expect(existsSync(new URL(`../../docs/manuals/${code}.pdf`, import.meta.url))).toBe(true);
    }
  });
});
