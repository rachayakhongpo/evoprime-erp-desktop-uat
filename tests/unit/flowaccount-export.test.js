/** เทสต์ส่งออก FlowAccount ชุด A: เขียน xlsx · กติกาผู้ติดต่อ (ชีต "เงื่อนไข") · แก้ไขหลังส่ง · สินค้า */
import { describe, expect, it } from 'vitest';
import { strFromU8, unzipSync } from 'fflate';
import { buildXlsx, columnLetter, escapeXml } from '../../src/shared/utils/xlsx-writer.js';
import {
  buildContactWorkbook,
  chunkRows,
  CONTACT_COLUMNS,
  contactCells,
  contactSnapshot,
  diffSnapshot,
  digitsOnly,
  validateContacts,
} from '../../src/modules/accounting/flowaccount-contacts.js';
import { validateProducts } from '../../src/modules/accounting/flowaccount-products.js';

const BASE = {
  contact_kind: 'customer',
  contact_id: 'c1',
  contact_code: 'CU-0001',
  business_name: 'บริษัท ฟิตไลฟ์ จำกัด',
  contact_type: 'ลูกค้า',
  business_type: 'นิติบุคคล',
  tax_id: '0105558096348',
  branch_name: 'สำนักงานใหญ่',
  branch_code: '00000',
  postal_code: '10500',
  office_phone: '02-111-2222',
  credit_days: 30,
};
const messagesOf = (rows, exported) =>
  validateContacts(rows, exported).map((error) => error.message);

describe('เขียนไฟล์ xlsx', () => {
  it('คอลัมน์ A..Z..AA · escape XML', () => {
    expect([columnLetter(0), columnLetter(25), columnLetter(26), columnLetter(27)]).toEqual([
      'A',
      'Z',
      'AA',
      'AB',
    ]);
    expect(escapeXml('A & <B>\u0001')).toBe('A &amp; &lt;B&gt;');
  });
  it('ชีตชื่อไทย · ข้อความเก็บเป็น inline string (เลข 0 นำหน้าไม่หาย) · merge', () => {
    const files = unzipSync(
      buildXlsx([
        {
          name: 'เทมเพลตนำเข้า',
          rows: [['รหัสสาขา'], ['00000', 30]],
          merges: ['A1:B1'],
          boldRows: [1],
        },
      ])
    );
    expect(strFromU8(files['xl/workbook.xml'])).toContain('name="เทมเพลตนำเข้า"');
    const sheet = strFromU8(files['xl/worksheets/sheet1.xml']);
    expect(sheet).toContain('<t xml:space="preserve">00000</t>');
    expect(sheet).toContain('<c r="B2"><v>30</v></c>');
    expect(sheet).toContain('<mergeCell ref="A1:B1"/>');
  });
  it('ไฟล์ผู้ติดต่อ: แถว 3 = หัวคอลัมน์ 24 ช่องตามแม่แบบ · ข้อมูลเริ่มแถว 4', () => {
    const sheet = strFromU8(unzipSync(buildContactWorkbook([BASE]))['xl/worksheets/sheet1.xml']);
    expect(CONTACT_COLUMNS).toHaveLength(24);
    expect(sheet).toContain(
      '<c r="B3" t="inlineStr" s="1"><is><t xml:space="preserve">ชื่อธุรกิจ*</t>'
    );
    expect(sheet).toContain('<c r="A4" t="inlineStr"><is><t xml:space="preserve">CU-0001</t>');
    expect(sheet).toContain('<c r="K4" t="inlineStr"><is><t xml:space="preserve">021112222</t>');
  });
});

describe('กติกาผู้ติดต่อ', () => {
  it('แถวถูกต้อง = ไม่มีข้อผิดพลาด · เบอร์เป็นตัวเลขล้วน · สาขาว่าง = 00000', () => {
    expect(validateContacts([BASE])).toEqual([]);
    expect(digitsOnly('+66 81-234 5678')).toBe('66812345678');
    expect(contactCells({ ...BASE, branch_code: '' })[6]).toBe('00000');
  });
  it('เลขภาษี 10/13 หลัก · รหัสสาขา/ไปรษณีย์ 5 หลัก · เครดิตจำนวนเต็ม · อีเมล/เว็บ', () => {
    expect(messagesOf([{ ...BASE, tax_id: '12345' }])).toEqual([
      'เลขประจำตัวผู้เสียภาษีต้องเป็นตัวเลข 10 หรือ 13 หลัก',
    ]);
    expect(validateContacts([{ ...BASE, tax_id: '1234567890' }])).toEqual([]);
    expect(messagesOf([{ ...BASE, branch_code: '1' }])[0]).toMatch('รหัสสาขา');
    expect(messagesOf([{ ...BASE, postal_code: '105' }])[0]).toMatch('รหัสไปรษณีย์');
    expect(messagesOf([{ ...BASE, credit_days: 1.5 }])[0]).toMatch('เครดิต');
    expect(messagesOf([{ ...BASE, email: 'a@b' }])[0]).toMatch('อีเมล');
    expect(messagesOf([{ ...BASE, website: 'not a site' }])[0]).toMatch('เว็บไซต์');
  });
  it('ธนาคารครบชุดหรือว่างทั้งชุด · ชื่อธนาคารตรงรายชื่อ', () => {
    const bank = {
      bank_name: 'ธนาคารกสิกรไทย',
      bank_account_name: 'บริษัท ฟิตไลฟ์ จำกัด',
      bank_account_number: '1234567890',
      bank_branch_code: '0001',
      bank_branch_name: 'สีลม',
      bank_account_type: 'ออมทรัพย์',
    };
    expect(validateContacts([{ ...BASE, ...bank }])).toEqual([]);
    expect(messagesOf([{ ...BASE, ...bank, bank_branch_name: '' }])[0]).toMatch('ครบทั้งชุด');
    expect(messagesOf([{ ...BASE, ...bank, bank_name: 'ธนาคารกสิกร' }])[0]).toMatch(
      'ไม่ตรงรายชื่อ'
    );
  });
  it('รหัสซ้ำ / ชื่อ+สาขาซ้ำ ในไฟล์และกับที่ส่งไปแล้ว · บอกเลขแถว Excel', () => {
    const errors = validateContacts(
      [BASE, { ...BASE, contact_id: 'c2' }],
      [{ contact_code: 'CU-0009', business_name: 'บริษัท เก่า จำกัด', branch_code: '00000' }]
    );
    expect(errors.map((error) => error.rowNumber)).toEqual([5, 5]);
    expect(
      messagesOf(
        [{ ...BASE, contact_code: 'CU-0009' }],
        [{ contact_code: 'CU-0009', business_name: 'x' }]
      )[0]
    ).toMatch('ส่งไปแล้ว');
    expect(
      messagesOf([BASE], [{ contact_code: 'CU-0002', business_name: 'บริษัท ฟิตไลฟ์ จำกัด' }])[0]
    ).toMatch('ชื่อธุรกิจ');
  });
  it('แบ่งไฟล์ละ ≤ 500 แถว', () => {
    expect(
      chunkRows(Array.from({ length: 1200 }, (_, index) => index)).map((chunk) => chunk.length)
    ).toEqual([500, 500, 200]);
  });
  it('แก้ไขหลังส่ง: บอกช่องที่เปลี่ยน ค่าเดิม → ค่าใหม่', () => {
    const snapshot = contactSnapshot(BASE);
    expect(diffSnapshot({ ...BASE, last_snapshot: snapshot })).toEqual([]);
    expect(diffSnapshot({ ...BASE, mobile_phone: '0899999999', last_snapshot: snapshot })).toEqual([
      { field: 'เบอร์มือถือ', before: '', after: '0899999999' },
    ]);
    expect(diffSnapshot({ ...BASE, last_snapshot: null })).toEqual([]);
  });
});

describe('สินค้า', () => {
  it('หน่วย ≤ 7 ตัวอักษร · รหัสซ้ำ · ไม่มีราคา = เตือน', () => {
    const result = validateProducts([
      { sku_code: 'SKU-1', sku_name: 'โปรตีน', unit_name: 'ซอง', unit_price: 4.5 },
      { sku_code: 'SKU-1', sku_name: 'ซ้ำ', unit_name: 'กระสอบใหญ่มาก', unit_price: null },
    ]);
    expect(result.errors.map((error) => error.message)).toEqual([
      'รหัสสินค้าซ้ำ',
      'หน่วย "กระสอบใหญ่มาก" ยาวเกิน 7 ตัวอักษร',
    ]);
    expect(result.warnings).toHaveLength(1);
  });
});
