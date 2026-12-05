/** เทสต์นำเข้าข้อมูลตั้งต้นจาก Excel (ชุด 23): อ่าน xlsx · แม่แบบ v2 (docs/import) · แปลงแถว/วันที่ · ผู้ใช้งาน · สรุปผล — ข้อมูลตัวอย่างเท่านั้น */
import { strToU8, zipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import {
  errorLines,
  IMPORT_SHEETS,
  normalizeDate,
  parseImportWorkbook,
  sourceFilePath,
  summaryRows,
  USER_POSITIONS,
  USERS_SHEET,
  validateUsers,
} from '../../src/modules/settings/initial-import/import-template.js';
import { columnIndex, excelSerialToDate, readXlsx } from '../../src/shared/utils/xlsx-reader.js';
import { buildXlsx } from '../../src/shared/utils/xlsx-writer.js';

describe('อ่านไฟล์ Excel', () => {
  it('อ่านไฟล์ที่ระบบเขียน (inline) กลับได้ครบ · ช่องว่างกลางแถว', () => {
    const bytes = buildXlsx([
      {
        name: 'สาร',
        rows: [
          ['ชื่อ', 'จำนวน', 'หมายเหตุ'],
          ['สาร ก & ข <1>', 12.5, null, 'D'],
        ],
      },
    ]);
    const [sheet] = readXlsx(bytes);
    expect(sheet.name).toBe('สาร');
    expect(sheet.rows).toEqual([
      ['ชื่อ', 'จำนวน', 'หมายเหตุ'],
      ['สาร ก & ข <1>', 12.5, null, 'D'],
    ]);
  });
  it('ไฟล์จาก Excel จริง: sharedStrings · rich text · สูตร · TRUE/FALSE · แถวเว้น', () => {
    const files = {
      'xl/workbook.xml': strToU8(
        '<workbook xmlns:r="r"><sheets><sheet name="ห้อง" sheetId="1" r:id="rId3"/></sheets></workbook>'
      ),
      'xl/_rels/workbook.xml.rels': strToU8(
        '<Relationships><Relationship Id="rId3" Type="x" Target="worksheets/sheet9.xml"/></Relationships>'
      ),
      'xl/sharedStrings.xml': strToU8(
        '<sst><si><t>รหัสห้อง</t></si><si><r><t>ห้อง</t></r><r><t xml:space="preserve"> ผสม</t></r></si></sst>'
      ),
      'xl/worksheets/sheet9.xml': strToU8(
        '<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c></row>' +
          '<row r="3"><c r="B3" t="s"><v>1</v></c><c r="C3"><f>1+1</f><v>2</v></c><c r="D3" t="b"><v>1</v></c><c r="E3" t="str"><v>x&amp;y</v></c></row></sheetData></worksheet>'
      ),
    };
    const [sheet] = readXlsx(zipSync(files));
    expect(sheet.rows[0]).toEqual(['รหัสห้อง']);
    expect(sheet.rows[1]).toEqual([]);
    expect(sheet.rows[2]).toEqual([null, 'ห้อง ผสม', 2, true, 'x&y']);
  });
  it('ไม่ใช่ไฟล์ xlsx → ข้อความไทย · คอลัมน์ · วันที่ Excel', () => {
    expect(() => readXlsx(new Uint8Array([1, 2, 3]))).toThrow('ไม่ใช่ Excel');
    expect(columnIndex('A')).toBe(0);
    expect(columnIndex('AA')).toBe(26);
    expect(excelSerialToDate(46600)).toBe('2027-08-01');
    expect(excelSerialToDate(0)).toBeNull();
  });
});

describe('แม่แบบ v2 (docs/import)', () => {
  const template = readXlsx(
    new Uint8Array(readFileSync('docs/import/ERP2-import-template-v2.xlsx'))
  );

  it('หัวคอลัมน์ทุกชีตตรงแม่แบบ v2 · แถวตัวอย่างสีม่วงข้ามให้ · ห้องคลังมาตรฐานนำเข้าได้', () => {
    for (const definition of [...IMPORT_SHEETS, USERS_SHEET]) {
      const sheet = template.find((item) => item.name === definition.name);
      expect(sheet, definition.name).toBeTruthy();
      const headers = sheet.rows[0].map((value) => String(value).replace(/\s+/g, ''));
      for (const column of definition.columns)
        expect(headers, `${definition.name}: ${column.header}`).toContain(
          column.header.replace(/\s+/g, '')
        );
    }
    const parsed = parseImportWorkbook(template);
    expect(parsed.problems).toEqual([]);
    expect(parsed.skippedExamples).toContain('วัตถุดิบและบรรจุภัณฑ์ แถว 2');
    expect(parsed.skippedExamples).toContain('สูตร BOM แถว 5');
    expect(parsed.skippedExamples).toContain('ยอดสต็อกยกมา แถว 2');
    expect(parsed.payload.materials).toBeUndefined();
    expect(parsed.payload.warehouse_rooms.map((row) => row.code)).toContain('QC-HOLD');
  });

  it('ลำดับนำเข้าตาม README', () => {
    expect(IMPORT_SHEETS.map((sheet) => sheet.key)).toEqual([
      'rooms',
      'warehouse_rooms',
      'materials',
      'suppliers',
      'customers',
      'skus',
      'boms',
      'opening_stock',
      'fg_opening',
    ]);
  });

  it('แปลงแถว: เลขแถว Excel · ตัวเลข → ข้อความ · วันที่ วว/ดด/ปปปป และวันที่ Excel · ข้ามคอลัมน์คำนวณ', () => {
    const materialsHeader = template.find((sheet) => sheet.name === 'วัตถุดิบและบรรจุภัณฑ์')
      .rows[0];
    const stockHeader = template.find((sheet) => sheet.name === 'ยอดสต็อกยกมา').rows[0];
    const skuHeader = template.find((sheet) => sheet.name === 'สินค้า (SKU)').rows[0];
    const parsed = parseImportWorkbook([
      {
        name: 'วัตถุดิบและบรรจุภัณฑ์',
        rows: [materialsHeader, [], ['สารตัวอย่าง ก', 'วัตถุดิบ', 'kg', null, null, 50, 120.5]],
      },
      {
        name: 'ยอดสต็อกยกมา',
        rows: [
          stockHeader,
          ['สารตัวอย่าง ก', 'SL-1', 548.5, 'kg', '30/08/2027', null, null, 'คลังหลัก', 46600],
        ],
      },
      { name: 'สินค้า (SKU)', rows: [skuHeader, [null, null, null, null, null, null, 0]] },
      { name: 'ชีตอื่น', rows: [['x'], ['y']] },
    ]);
    expect(parsed.problems).toEqual([]);
    expect(parsed.payload.materials).toEqual([
      {
        _row: 3,
        name: 'สารตัวอย่าง ก',
        category: 'วัตถุดิบ',
        stock_unit: 'kg',
        reorder_point: '50',
        standard_price: '120.5',
      },
    ]);
    expect(parsed.payload.opening_stock[0]).toMatchObject({
      _row: 2,
      quantity: '548.5',
      expiry_date: '2027-08-30',
      location: 'คลังหลัก',
      counted_on: '2027-08-01',
    });
    expect(parsed.payload.skus).toBeUndefined();
  });

  it('หัวคอลัมน์บังคับหาย = แจ้งก่อนส่ง · ไม่มีข้อมูล = แจ้ง', () => {
    const parsed = parseImportWorkbook([
      { name: 'สินค้า (SKU)', rows: [['ชื่อสินค้า'], ['สินค้าตัวอย่าง']] },
    ]);
    expect(parsed.problems[0]).toContain('"รหัส SKU"');
    expect(parseImportWorkbook([]).problems[0]).toContain('ไม่พบข้อมูล');
    expect(normalizeDate('1/8/2570')).toBe('2027-08-01');
    expect(normalizeDate('2027-08-01')).toBe('2027-08-01');
    expect(normalizeDate('พรุ่งนี้')).toBe('พรุ่งนี้');
  });

  it('ผู้ใช้งาน: ตำแหน่งตามรายชื่อ · อีเมล · ซ้ำในไฟล์', () => {
    const { invites, errors } = validateUsers([
      {
        _row: 3,
        full_name: 'ผู้ใช้ ตัวอย่าง',
        nickname: 'ตัวอย่าง',
        email: 'A@Example.com',
        position: 'คลังสินค้า',
      },
      { _row: 4, full_name: 'ผู้ใช้ สอง', email: 'a@example.com', position: 'QC' },
      { _row: 5, full_name: 'ผู้ใช้ สาม', email: 'bad', position: 'QC' },
      { _row: 6, full_name: 'ผู้ใช้ สี่', email: 'd@example.com', position: 'ช่างซ่อม' },
    ]);
    expect(invites).toEqual([
      {
        _row: 3,
        full_name: 'ผู้ใช้ ตัวอย่าง',
        nickname: 'ตัวอย่าง',
        email: 'a@example.com',
        position_code: 'warehouse',
      },
    ]);
    expect(errors.map((error) => error.row)).toEqual([4, 5, 6]);
    expect(errors[0].message).toBe('อีเมลซ้ำในไฟล์');
    expect(errors[1].message).toBe('อีเมลไม่ถูกต้อง');
    expect(errors[2].message).toContain('ตำแหน่ง "ช่างซ่อม" ไม่มีในระบบ');
    expect(USER_POSITIONS['การเงิน/บัญชี']).toBe('finance');
  });

  it('ที่เก็บไฟล์ต้นฉบับ: restricted/<เดือนไทย>/ ชื่อ ASCII', () => {
    expect(sourceFilePath(new Date('2026-12-02T17:30:12Z'), 0.5)).toBe(
      'restricted/2026-12/20261203-003012-7fff.xlsx'
    );
  });
});

describe('สรุปผลจากฐานข้อมูล', () => {
  it('เรียงตามลำดับนำเข้า · บอกชีต+แถว+สาเหตุ', () => {
    expect(summaryRows({ fg_opening: { create: 1 }, materials: { create: 2, error: 1 } })).toEqual([
      { key: 'materials', label: 'วัตถุดิบและบรรจุภัณฑ์', create: 2, update: 0, skip: 0, error: 1 },
      { key: 'fg_opening', label: 'FG ยกมา', create: 1, update: 0, skip: 0, error: 0 },
    ]);
    expect(
      errorLines([
        { sheet: 'opening_stock', row: 3, action: 'error', key: 'M-0001', message: 'หน่วยไม่ตรง' },
        { sheet: 'materials', row: 7, action: 'error', message: 'กรอกช่อง "ประเภท"' },
        { sheet: 'users', row: 4, action: 'error', message: 'อีเมลไม่ถูกต้อง' },
        { sheet: 'materials', row: 3, action: 'create' },
      ])
    ).toEqual([
      'วัตถุดิบและบรรจุภัณฑ์ แถว 7: กรอกช่อง "ประเภท"',
      'ยอดสต็อกยกมา แถว 3 (M-0001): หน่วยไม่ตรง',
      'ผู้ใช้งาน แถว 4: อีเมลไม่ถูกต้อง',
    ]);
  });
});
