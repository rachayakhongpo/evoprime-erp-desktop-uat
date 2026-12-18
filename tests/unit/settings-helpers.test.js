/** เทสต์ตัวช่วยหน้าตั้งค่า/ข้อมูลหลัก (ฟอร์ม หน่วยบรรจุ BOM ผู้ใช้ เมนู) */
import { describe, expect, it } from 'vitest';
import { parseFieldValue, validateFieldValues } from '../../src/shared/ui/form-helpers.js';
import { matchesSearch } from '../../src/modules/settings/master-data/entity-list-page.js';
import { CUSTOMERS_ENTITY } from '../../src/modules/settings/master-data/entities/customers.js';
import {
  collectPackagingInput,
  describePackaging,
  toPackagingLevels,
} from '../../src/modules/settings/sku-packaging.js';
import { nextBomVersion } from '../../src/modules/settings/sku-detail-page.js';
import { describeUsageBasis } from '../../src/modules/settings/bom-page.js';
import { sortProfilesForAdmin } from '../../src/modules/settings/users-page.js';
import { visibleMasterDataEntities } from '../../src/modules/settings/settings-page.js';
import { findActiveNavigationItem } from '../../src/app/navigation.js';
import { translateDatabaseError } from '../../src/shared/api/db-errors.js';

describe('ฟอร์ม', () => {
  it('แปลงค่า: ว่าง → null · ตัดช่องว่าง · ตัวเลข · checkbox', () => {
    expect(parseFieldValue({ type: 'text' }, '  ')).toBeNull();
    expect(parseFieldValue({ type: 'text' }, ' L1 ')).toBe('L1');
    expect(parseFieldValue({ type: 'number' }, '12.5')).toBe(12.5);
    expect(parseFieldValue({ type: 'integer' }, '30')).toBe(30);
    expect(parseFieldValue({ type: 'checkbox' }, false)).toBe(false);
  });
  it('ตรวจค่า: ช่องบังคับ · ตัวเลขต่ำกว่า min', () => {
    const fields = [
      { name: 'name', label: 'ชื่อ', required: true },
      { name: 'credit_days', label: 'เครดิต (วัน)', type: 'integer', min: 0 },
    ];
    expect(validateFieldValues(fields, { name: null })).toBe('กรุณากรอก "ชื่อ"');
    expect(validateFieldValues(fields, { name: 'ก', credit_days: -1 })).toBe(
      '"เครดิต (วัน)" ต้องไม่น้อยกว่า 0'
    );
    expect(validateFieldValues(fields, { name: 'ก', credit_days: 30 })).toBeNull();
  });
  it('ค้นหาไม่สนตัวพิมพ์', () => {
    expect(matchesSearch('M-0017 วิตามินซี', 'm-00')).toBe(true);
    expect(matchesSearch('M-0017', 'x')).toBe(false);
    expect(matchesSearch('อะไรก็ได้', '  ')).toBe(true);
  });
});

describe('ลูกค้า', () => {
  it('does not include quotation payment fields in customer registration', () => {
    const names = CUSTOMERS_ENTITY.fields({}, { isNew: false }).map(({ name }) => name);
    expect(names).not.toContain('credit_days');
    expect(names).not.toContain('deposit_percent');
    expect(names).not.toContain('pre_delivery_percent');
  });
});

describe('หน่วยบรรจุ', () => {
  const rows = [
    { level: 2, unit_name: 'กล่อง', units_per_level_below: 30 },
    { level: 1, unit_name: 'ซอง', units_per_level_below: 1 },
    { level: 3, unit_name: 'ลัง', units_per_level_below: 30 },
  ];
  it('สรุป: 1 กล่อง = 30 ซอง · 1 ลัง = 900 ซอง', () => {
    expect(describePackaging(toPackagingLevels(rows))).toBe('1 กล่อง = 30 ซอง · 1 ลัง = 900 ซอง');
    expect(describePackaging([])).toBe('ยังไม่ได้ตั้งหน่วยบรรจุ');
  });
  it('อ่านค่ากรอก: แถวว่างท้ายข้ามได้ · จำนวนผิดแจ้ง error', () => {
    const input = [
      { unitName: 'ขวด', quantity: '1' },
      { unitName: 'ลัง', quantity: '24' },
      { unitName: '', quantity: '' },
    ];
    expect(collectPackagingInput(input)).toEqual({
      levels: [
        { level: 1, unitName: 'ขวด', unitsPerLevelBelow: 1 },
        { level: 2, unitName: 'ลัง', unitsPerLevelBelow: 24 },
      ],
      errorMessage: null,
    });
    expect(collectPackagingInput([{ unitName: '', quantity: '' }]).errorMessage).toContain(
      'ชั้น 1'
    );
    expect(
      collectPackagingInput([{ unitName: 'ซอง' }, { unitName: 'กล่อง', quantity: '0' }])
        .errorMessage
    ).toContain('จำนวนเต็มบวก');
  });
});

describe('BOM', () => {
  it('เวอร์ชันถัดไป', () => {
    expect(nextBomVersion([])).toBe(1);
    expect(nextBomVersion([{ version: 1 }, { version: 3 }])).toBe(4);
  });
  it('คำอธิบายวิธีคิดปริมาณ', () => {
    const levels = [{ level: 2, unitName: 'กล่อง' }];
    expect(describeUsageBasis({ usage_basis: 'per_batch' }, levels)).toBe('ต่อ Batch');
    expect(
      describeUsageBasis({ usage_basis: 'per_packaging_level', packaging_level: 2 }, levels)
    ).toBe('ต่อ 1 กล่อง');
  });
});

describe('ผู้ใช้/เมนู', () => {
  it('รอกำหนดตำแหน่งขึ้นก่อน ปิดใช้งานไว้ท้าย', () => {
    const sorted = sortProfilesForAdmin([
      { full_name: 'ข', position_code: 'qc', is_active: true },
      { full_name: 'ค', position_code: null, is_active: false },
      { full_name: 'ก', position_code: null, is_active: true },
    ]);
    expect(sorted.map((profile) => profile.full_name)).toEqual(['ก', 'ข', 'ค']);
  });
  it('ฝ่ายผลิตไม่เห็นเมนู Supplier', () => {
    expect(visibleMasterDataEntities('production').map((entity) => entity.key)).not.toContain(
      'suppliers'
    );
    expect(visibleMasterDataEntities('purchasing').map((entity) => entity.key)).toContain(
      'suppliers'
    );
  });
  it('เมนูล่างเลือกช่องตาม path', () => {
    expect(findActiveNavigationItem('/').label).toBe('หน้าแรก');
    expect(findActiveNavigationItem('/settings/data/materials').label).toBe('เมนู');
  });
});

describe('ข้อความ error ฐานข้อมูล', () => {
  it('ข้อความไทยจาก migration แสดงตรง · รหัสทั่วไปแปลงเป็นไทย', () => {
    expect(translateDatabaseError({ code: '23514', message: 'ห้ามแก้ Code สาร (M-1 → M-2)' })).toBe(
      'ห้ามแก้ Code สาร (M-1 → M-2)'
    );
    expect(
      translateDatabaseError({
        code: '42501',
        message: 'new row violates row-level security policy',
      })
    ).toBe('ตำแหน่งของคุณไม่มีสิทธิ์ทำรายการนี้');
    expect(translateDatabaseError({ code: '23505', message: 'duplicate key' })).toContain('ซ้ำ');
    expect(translateDatabaseError(null)).toBeNull();
  });
});
