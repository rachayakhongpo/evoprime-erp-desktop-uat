/**
 * ส่งออกผู้ติดต่อให้ FlowAccount (ฟังก์ชันล้วน เทสต์ได้) — ตรงชีต "เทมเพลตนำเข้า" ของ
 * docs/flowaccount/FlowAccount_Contact_Import_Template.xlsx (แถว 1-2 คำอธิบาย/กลุ่ม · แถว 3 หัวคอลัมน์ 24 ช่อง · ข้อมูลเริ่มแถว 4)
 * ทำอะไร: แปลงแถวจาก flowaccount_contact_rows() → แถว Excel · ตรวจกติกาชีต "เงื่อนไข" ก่อนส่ง (บอกแถวที่ผิด)
 *         · เก็บ/เทียบข้อมูลที่ส่งไปแล้ว ("แก้ไขหลังส่ง") · แบ่งไฟล์ละ ≤ 500 แถว
 * กติกาสำคัญ (README):
 *  - FlowAccount ไม่อัปเดตรายเดิม (ตรวจซ้ำจากชื่อธุรกิจ + รหัสสาขา) → ส่งเฉพาะรายใหม่
 *  - มีแถวผิดแถวเดียว ทั้งไฟล์ไม่เข้า → ต้องตรวจครบก่อนให้ดาวน์โหลด
 */
import { buildXlsx } from '../../shared/utils/xlsx-writer.js';

export const CONTACT_SHEET_NAME = 'เทมเพลตนำเข้า';
export const MAX_ROWS_PER_FILE = 500;

// หัวคอลัมน์ตามแม่แบบ (ลำดับและชื่อต้องตรง — มี * ตามแม่แบบ) · key = ฟิลด์จาก flowaccount_contact_rows()
export const CONTACT_COLUMNS = [
  { header: 'รหัสผู้ติดต่อ', key: 'contact_code', width: 14 },
  { header: 'ชื่อธุรกิจ*', key: 'business_name', width: 43 },
  { header: 'ประเภทผู้ติดต่อ*', key: 'contact_type', width: 20 },
  { header: 'ประเภทกิจการ*', key: 'business_type', width: 14 },
  { header: 'เลขประจำตัวผู้เสียภาษี', key: 'tax_id', width: 23 },
  { header: 'ชื่อสาขา', key: 'branch_name', width: 20 },
  { header: 'รหัสสาขา', key: 'branch_code', width: 14 },
  { header: 'ที่อยู่ออกใบกำกับ', key: 'billing_address', width: 43 },
  { header: 'รหัสไปรษณีย์', key: 'postal_code', width: 14 },
  { header: 'ที่อยู่จัดส่ง', key: 'shipping_address', width: 43 },
  { header: 'เบอร์สำนักงาน', key: 'office_phone', width: 17 },
  { header: 'แฟกซ์', key: 'fax', width: 14 },
  { header: 'เว็บไซต์', key: 'website', width: 26 },
  { header: 'ชื่อผู้ติดต่อ', key: 'contact_person', width: 20 },
  { header: 'อีเมล', key: 'email', width: 20 },
  { header: 'เบอร์มือถือ', key: 'mobile_phone', width: 14 },
  { header: 'เครดิต (วัน)', key: 'credit_days', width: 12 },
  { header: 'ธนาคาร', key: 'bank_name', width: 20 },
  { header: 'ชื่อบัญชี', key: 'bank_account_name', width: 29 },
  { header: 'เลขที่บัญชี', key: 'bank_account_number', width: 17 },
  { header: 'รหัสสาขาธนาคาร', key: 'bank_branch_code', width: 14 },
  { header: 'ชื่อสาขาธนาคาร', key: 'bank_branch_name', width: 17 },
  { header: 'ประเภทบัญชี', key: 'bank_account_type', width: 14 },
  { header: 'โน้ต', key: 'note', width: 20 },
];

// ชีต "ธนาคาร" ของแม่แบบ (ดาวน์โหลด 1 ธ.ค. 2026) — ชื่อต้องตรงทุกตัวอักษร
export const FLOWACCOUNT_BANKS = [
  'ธนาคารกรุงเทพ',
  'ธนาคารกสิกรไทย',
  'ธนาคารกรุงไทย',
  'ธนาคารทหารไทย',
  'ธนาคารไทยพาณิชย์',
  'ธนาคารสแตนดาร์ดชาร์เตอร์ด',
  'ธนาคารซีไอเอ็มบี ไทย',
  'ธนาคารยูโอบี',
  'ธนาคารกรุงศรีอยุธยา',
  'ธนาคารออมสิน',
  'ธนาคารธนชาต',
  'ธนาคารแลนด์ แอนด์ เฮ้าส์',
  'ธนาคารเกียรตินาคิน',
  'ธนาคารซิตี้แบงก์',
  'ธนาคารทิสโก้',
  'ธนาคารเพื่อการเกษตรและสหกรณ์การเกษตร',
  'ธนาคารเพื่อการส่งออกและนำเข้าแห่งประเทศไทย',
  'ธนาคารอาคารสงเคราะห์',
  'ธนาคารพัฒนาวิสาหกิจขนาดกลางและขนาดย่อมแห่งประเทศไทย',
  'ธนาคารอิสลามแห่งประเทศไทย',
  'ธนาคารแห่งประเทศจีน (ไทย)',
  'ธนาคารไอซีบีซี (ไทย)',
  'ธนาคารเมกะ สากลพาณิชย์',
  'ธนาคารซูมิโตโม มิตซุย แบงกิ้ง คอร์ปอเรชั่น',
  'ธนาคารมิซูโฮ จำกัด (กรุงเทพฯ)',
  'ธนาคารฮ่องกงและเซี่ยงไฮ้แบงกิ้งคอร์ปอเรชั่น',
  'ธนาคารไทยเครดิต เพื่อรายย่อย',
];
export const BANK_ACCOUNT_TYPES = ['ออมทรัพย์', 'กระแสรายวัน'];
const BANK_KEYS = [
  'bank_name',
  'bank_account_name',
  'bank_account_number',
  'bank_branch_name',
  'bank_account_type',
];
const PHONE_KEYS = ['office_phone', 'fax', 'mobile_phone'];

const text = (value) => (value === null || value === undefined ? '' : String(value).trim());
/** เบอร์โทรเป็นตัวเลขล้วนตามแม่แบบ · ตัวอย่าง: '02-111-2222' → '021112222' · '+66 81 234 5678' → '66812345678' */
export const digitsOnly = (value) => text(value).replace(/\D/g, '');

/** แถวจากฐานข้อมูล → ค่าในไฟล์ (ตามลำดับ CONTACT_COLUMNS) · เครดิตเป็นตัวเลข · ที่เหลือเป็นข้อความ */
export function contactCells(row) {
  return CONTACT_COLUMNS.map(({ key }) => {
    if (key === 'credit_days')
      return row.credit_days === null || row.credit_days === undefined
        ? ''
        : Number(row.credit_days);
    if (PHONE_KEYS.includes(key)) return digitsOnly(row[key]);
    if (key === 'branch_code') return text(row.branch_code) || '00000';
    return text(row[key]);
  });
}

/** ข้อมูลที่ส่ง (หัวคอลัมน์ → ค่า) เก็บไว้เทียบ "แก้ไขหลังส่ง" */
export function contactSnapshot(row) {
  const cells = contactCells(row);
  return Object.fromEntries(CONTACT_COLUMNS.map((column, index) => [column.header, cells[index]]));
}

/**
 * ช่องที่เปลี่ยนจากที่ส่งไปแล้ว · ตัวอย่าง: ส่งเบอร์มือถือ 0812345678 แล้วแก้เป็น 0899999999 → [{ field: 'เบอร์มือถือ', before, after }]
 */
export function diffSnapshot(row) {
  if (!row.last_snapshot) return [];
  const current = contactSnapshot(row);
  return Object.keys(current)
    .filter((field) => String(current[field] ?? '') !== String(row.last_snapshot[field] ?? ''))
    .map((field) => ({
      field,
      before: row.last_snapshot[field] ?? '',
      after: current[field] ?? '',
    }));
}

/**
 * ตรวจกติกาชีต "เงื่อนไข" · rowNumber = เลขแถวใน Excel (ข้อมูลเริ่มแถว 4)
 * @param {object[]} rows แถวที่จะส่ง
 * @param {object[]} exportedRows รายที่เคยส่งแล้ว (ใช้ตรวจรหัส/ชื่อ+สาขาซ้ำกับที่มีใน FlowAccount)
 * @returns {{ rowNumber: number, code: string, name: string, message: string }[]}
 */
export function validateContacts(rows, exportedRows = []) {
  const errors = [];
  const codes = new Map(
    exportedRows.map((row) => [text(row.contact_code), 'FlowAccount (ส่งไปแล้ว)'])
  );
  const nameBranches = new Map(
    exportedRows.map((row) => [
      `${text(row.business_name).toLowerCase()}|${text(row.branch_code) || '00000'}`,
      'FlowAccount (ส่งไปแล้ว)',
    ])
  );
  rows.forEach((row, index) => {
    const rowNumber = index + 4;
    const push = (message) =>
      errors.push({
        rowNumber,
        code: text(row.contact_code),
        name: text(row.business_name),
        message,
      });
    const code = text(row.contact_code);
    const name = text(row.business_name);
    const branch = text(row.branch_code) || '00000';
    if (!name) push('ไม่มีชื่อธุรกิจ');
    if (name.length > 255) push('ชื่อธุรกิจยาวเกิน 255 ตัวอักษร');
    if (!['ลูกค้า', 'ผู้จำหน่าย', 'ผู้จำหน่ายและลูกค้า'].includes(text(row.contact_type)))
      push('ประเภทผู้ติดต่อไม่ถูกต้อง');
    if (!['นิติบุคคล', 'บุคคลธรรมดา'].includes(text(row.business_type)))
      push('ประเภทกิจการไม่ถูกต้อง');
    if (code) {
      if (codes.has(code)) push(`รหัสผู้ติดต่อ ${code} ซ้ำกับ ${codes.get(code)}`);
      else codes.set(code, `แถว ${rowNumber}`);
    }
    const nameKey = `${name.toLowerCase()}|${branch}`;
    if (name) {
      if (nameBranches.has(nameKey))
        push(`ชื่อธุรกิจ + รหัสสาขา ซ้ำกับ ${nameBranches.get(nameKey)}`);
      else nameBranches.set(nameKey, `แถว ${rowNumber}`);
    }
    const taxId = text(row.tax_id);
    if (taxId && !/^(\d{10}|\d{13})$/.test(taxId))
      push('เลขประจำตัวผู้เสียภาษีต้องเป็นตัวเลข 10 หรือ 13 หลัก');
    if (!/^\d{5}$/.test(branch)) push('รหัสสาขาต้องเป็นตัวเลข 5 หลัก (สำนักงานใหญ่ 00000)');
    if (text(row.postal_code) && !/^\d{5}$/.test(text(row.postal_code)))
      push('รหัสไปรษณีย์ต้องเป็นตัวเลข 5 หลัก');
    for (const key of PHONE_KEYS)
      if (digitsOnly(row[key]).length > 50) push('เบอร์โทรยาวเกิน 50 หลัก');
    if (text(row.email) && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(text(row.email)))
      push('รูปแบบอีเมลไม่ถูกต้อง');
    if (text(row.website) && !/^(https?:\/\/)?[\w-]+(\.[\w-]+)+(\/\S*)?$/i.test(text(row.website)))
      push('รูปแบบเว็บไซต์ไม่ถูกต้อง');
    if (row.credit_days !== null && row.credit_days !== undefined && row.credit_days !== '') {
      const credit = Number(row.credit_days);
      if (!Number.isInteger(credit) || credit < 0 || credit > 999)
        push('เครดิต (วัน) ต้องเป็นจำนวนเต็ม 0-999');
    }
    // ธนาคาร: กรอกครบทั้งชุดหรือเว้นว่างทั้งชุด · รหัสสาขาธนาคาร/ชื่อสาขาธนาคาร ต้องมาคู่กัน
    const bankFilled = BANK_KEYS.filter((key) => text(row[key]));
    if (bankFilled.length && bankFilled.length < BANK_KEYS.length)
      push(
        'ข้อมูลธนาคารต้องครบทั้งชุด (ธนาคาร ชื่อบัญชี เลขที่บัญชี ชื่อสาขาธนาคาร ประเภทบัญชี) หรือเว้นว่างทั้งหมด'
      );
    if (text(row.bank_name) && !FLOWACCOUNT_BANKS.includes(text(row.bank_name)))
      push(`ชื่อธนาคาร "${text(row.bank_name)}" ไม่ตรงรายชื่อของ FlowAccount`);
    if (text(row.bank_account_type) && !BANK_ACCOUNT_TYPES.includes(text(row.bank_account_type)))
      push('ประเภทบัญชีต้องเป็น ออมทรัพย์ หรือ กระแสรายวัน');
    if (text(row.bank_account_number) && !/^\d{1,20}$/.test(digitsOnly(row.bank_account_number)))
      push('เลขที่บัญชีต้องเป็นตัวเลขไม่เกิน 20 หลัก');
    if (text(row.bank_branch_code) && !/^\d{1,4}$/.test(text(row.bank_branch_code)))
      push('รหัสสาขาธนาคารต้องเป็นตัวเลขไม่เกิน 4 หลัก');
    if (
      Boolean(text(row.bank_branch_code)) !== Boolean(text(row.bank_branch_name)) &&
      text(row.bank_branch_code)
    )
      push('มีรหัสสาขาธนาคาร ต้องมีชื่อสาขาธนาคารด้วย');
  });
  return errors;
}

/** แบ่งรายการเป็นชุดละ ≤ 500 · ตัวอย่าง: 1,200 ราย → 3 ไฟล์ (500, 500, 200) */
export function chunkRows(rows, size = MAX_ROWS_PER_FILE) {
  const chunks = [];
  for (let index = 0; index < rows.length; index += size)
    chunks.push(rows.slice(index, index + size));
  return chunks;
}

/** ไฟล์ผู้ติดต่อ: ชีต "เทมเพลตนำเข้า" แถว 1-2 ตามแม่แบบ แถว 3 หัวคอลัมน์ ข้อมูลเริ่มแถว 4 */
export function buildContactWorkbook(rows) {
  const row1 = new Array(CONTACT_COLUMNS.length).fill('');
  row1[0] = 'รหัสผู้ติดต่อ ต้องไม่ซ้ำกับข้อมูลที่มีอยู่ในระบบและไม่ซ้ำกันเองในไฟล์';
  row1[17] =
    'ธนาคาร ชื่อบัญชี เลขที่บัญชี รหัสสาขาธนาคาร ชื่อสาขาธนาคาร และประเภทบัญชี ต้องกรอกคู่กันเสมอ\nหากกรอกข้อมูลใดข้อมูลหนึ่ง ต้องกรอกให้ครบทุกช่อง';
  const row2 = new Array(CONTACT_COLUMNS.length).fill('');
  row2[0] = 'ข้อมูลธุรกิจ';
  row2[9] = 'ข้อมูลจัดส่ง';
  row2[10] = 'ข้อมูลติดต่อ';
  row2[13] = 'รายละเอียดผู้ติดต่อ';
  row2[16] = 'เงื่อนไขการชำระเงิน';
  row2[17] = 'ข้อมูลธนาคาร';
  row2[23] = 'ข้อมูลเพิ่มเติม';
  return buildXlsx([
    {
      name: CONTACT_SHEET_NAME,
      rows: [row1, row2, CONTACT_COLUMNS.map((column) => column.header), ...rows.map(contactCells)],
      columnWidths: CONTACT_COLUMNS.map((column) => column.width),
      boldRows: [2, 3],
      merges: ['A1:I1', 'K1:M1', 'N1:P1', 'R1:W1', 'A2:I2', 'K2:M2', 'N2:P2', 'R2:W2'],
    },
  ]);
}
