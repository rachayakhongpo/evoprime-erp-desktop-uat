/**
 * ส่งออกค่าใช้จ่ายให้ FlowAccount (ฟังก์ชันล้วน เทสต์ได้) — ตรงชีต "เทมเพลตนำเข้า" ของ docs/flowaccount/Template-Import-Expense.xlsx
 *   แถว 1 คำเตือน · แถว 2 กลุ่ม · แถว 3 หัวคอลัมน์ 26 ช่อง (A–Z) · ข้อมูลเริ่มแถว 4
 * ทำอะไร: แถวจาก v_expense_export_rows → แถว Excel · ตรวจกติกาชีต "เงื่อนไข" ก่อน (บอกแถวที่ผิด)
 * กติกาสำคัญ (README):
 *  - วันที่เป็นข้อความ dd/mm/yyyy (ค.ศ.) เหมือนตัวอย่างในแม่แบบ · ภาษี/อัตราหักเป็นข้อความ "7%" "1%"
 *  - เลขอ้างอิงเดียวกันหลายแถว = เอกสารเดียว (≤ 300 แถว/เลขอ้างอิง) · ≤ 500 แถว/ไฟล์
 *  - ผู้จำหน่ายต้องนำเข้า FlowAccount ก่อน (ไฟล์นี้ไม่สร้างผู้ติดต่อใหม่)
 */
import { buildXlsx } from '../../shared/utils/xlsx-writer.js';
import {
  INCOME_TYPES,
  needsIncomeDescription,
  WITHHOLDING_RATES,
} from '../finance/expense-helpers.js';

export const EXPENSE_SHEET_NAME = 'เทมเพลตนำเข้า';
export const MAX_ROWS_PER_REFERENCE = 300;

export const EXPENSE_COLUMNS = [
  { header: 'วันที่เอกสาร*', width: 13 },
  { header: 'เครดิต (วัน)', width: 10 },
  { header: 'วันครบกำหนด', width: 13 },
  { header: 'หมายเลขคำสั่งซื้อ/อ้างอิง', width: 18 },
  { header: 'โปรเจ็ค', width: 10 },
  { header: 'รายละเอียดเอกสาร', width: 30 },
  { header: 'รายละเอียดค่าใช้จ่าย*', width: 40 },
  { header: 'ผังบัญชี*', width: 34 },
  { header: 'จำนวน', width: 9 },
  { header: 'หน่วย', width: 9 },
  { header: 'ราคาต่อหน่วย*', width: 13 },
  { header: 'ส่วนลด\n(บาท)', width: 10 },
  { header: 'ภาษี', width: 10 },
  { header: 'ผู้จำหน่าย*', width: 36 },
  { header: 'เลขผู้เสียภาษี', width: 16 },
  { header: 'รหัสสาขา', width: 9 },
  { header: 'ที่อยู่', width: 36 },
  { header: 'รหัสไปรษณีย์', width: 11 },
  { header: 'วันที่ชำระ', width: 13 },
  { header: 'วิธีชำระ', width: 18 },
  { header: 'แบบฟอร์ม (ภงด)', width: 12 },
  { header: 'ประเภทเงินได้', width: 36 },
  { header: 'คำอธิบาย\nประเภทเงินได้', width: 20 },
  { header: 'อัตราภาษีหัก %', width: 11 },
  { header: 'หมายเหตุ', width: 24 },
  { header: 'โน้ตภายในบริษัท', width: 24 },
];

/** วันที่ (yyyy-mm-dd) → dd/mm/yyyy ค.ศ. · ตัวอย่าง: '2026-06-01' → '01/06/2026' */
export function flowaccountDate(value) {
  if (!value) return '';
  const [year, month, day] = String(value).slice(0, 10).split('-');
  return `${day}/${month}/${year}`;
}

/** อัตรา → ข้อความ · ตัวอย่าง: 0.75 → '0.75%' · 1 → '1%' */
export const percentText = (rate) =>
  rate === null || rate === undefined || rate === '' ? '' : `${Number(rate)}%`;

const text = (value) => (value === null || value === undefined ? '' : String(value).trim());

/** แถว v_expense_export_rows → 26 ช่องตามแม่แบบ */
export function expenseCells(row) {
  return [
    flowaccountDate(row.expense_date),
    Number(row.credit_days ?? 0),
    flowaccountDate(row.due_date),
    text(row.reference),
    '',
    text(row.document_description),
    text(row.line_description),
    text(row.account_label),
    Number(row.quantity ?? 1),
    text(row.unit),
    Number(row.unit_price),
    Number(row.discount) ? Number(row.discount) : '',
    text(row.vat_type),
    text(row.supplier_label),
    text(row.tax_id),
    text(row.branch_code),
    text(row.billing_address),
    text(row.postal_code),
    flowaccountDate(row.paid_on),
    text(row.payment_channel),
    text(row.withholding_form),
    text(row.income_type),
    text(row.income_type_description),
    percentText(row.withholding_rate),
    text(row.notes),
    text(row.internal_note),
  ];
}

/**
 * ตรวจกติกาชีต "เงื่อนไข" · rowNumber = แถว Excel (ข้อมูลเริ่มแถว 4)
 * @returns {{ rowNumber: number, reference: string, message: string }[]}
 */
export function validateExpenseRows(rows) {
  const errors = [];
  const perReference = new Map();
  const documentFields = new Map();
  rows.forEach((row, index) => {
    const rowNumber = index + 4;
    const push = (message) => errors.push({ rowNumber, reference: text(row.reference), message });
    if (!row.expense_date) push('ไม่มีวันที่เอกสาร');
    if (!text(row.line_description)) push('ไม่มีรายละเอียดค่าใช้จ่าย');
    if ([...text(row.line_description)].length > 1500)
      push('รายละเอียดค่าใช้จ่ายยาวเกิน 1,500 ตัวอักษร');
    if (!/^\S+ \/ .+/.test(text(row.account_label))) push('ผังบัญชีต้องเป็น "รหัส / ชื่อบัญชี"');
    if (!/^\S+ \/ .+/.test(text(row.supplier_label))) push('ผู้จำหน่ายต้องเป็น "รหัส / ชื่อ"');
    if (!row.supplier_exported)
      push('ผู้จำหน่ายยังไม่ได้ส่งเข้า FlowAccount — ส่งออกผู้ติดต่อก่อน');
    if (!(Number(row.unit_price) >= 0)) push('ราคาต่อหน่วยต้องไม่ติดลบ');
    if (Number(row.quantity) < 0) push('จำนวนห้ามติดลบ');
    if ([...text(row.unit)].length > 10) push('หน่วยยาวเกิน 10 ตัวอักษร');
    if (
      Number(row.discount || 0) >
      Math.round(Number(row.quantity) * Number(row.unit_price) * 100) / 100
    )
      push('ส่วนลดเกินราคารวมของรายการ');
    if (!['7%', '0%', 'ยกเว้นภาษี'].includes(text(row.vat_type)))
      push('ภาษีต้องเป็น 7% / 0% / ยกเว้นภาษี');
    if (text(row.tax_id) && !/^\d{10,13}$/.test(text(row.tax_id)))
      push('เลขผู้เสียภาษีต้องเป็นตัวเลข 10–13 หลัก');
    if (text(row.branch_code) && !/^\d{5}$/.test(text(row.branch_code)))
      push('รหัสสาขาต้อง 5 หลัก');
    if (text(row.postal_code) && !/^\d{5}$/.test(text(row.postal_code)))
      push('รหัสไปรษณีย์ต้อง 5 หลัก');
    if (row.paid_on && !text(row.payment_channel)) push('มีวันที่ชำระต้องมีวิธีชำระ');
    const withholdingParts = [row.withholding_form, row.income_type, row.withholding_rate].filter(
      (value) => value !== null && value !== undefined && value !== ''
    ).length;
    if (withholdingParts && withholdingParts < 3)
      push('หัก ณ ที่จ่ายต้องครบ แบบฟอร์ม ประเภทเงินได้ อัตรา');
    if (row.withholding_form && !['ภงด 3', 'ภงด 53'].includes(text(row.withholding_form)))
      push('แบบฟอร์มต้องเป็น ภงด 3 / ภงด 53');
    if (row.income_type && !INCOME_TYPES.includes(text(row.income_type)))
      push('ประเภทเงินได้ไม่ตรงรายการ');
    if (needsIncomeDescription(row.income_type) && !text(row.income_type_description))
      push('ประเภทเงินได้นี้ต้องมีคำอธิบาย');
    if (row.withholding_rate && !WITHHOLDING_RATES.includes(Number(row.withholding_rate)))
      push('อัตราหักไม่อยู่ในตัวเลือก');
    // เอกสารเดียวกัน (เลขอ้างอิงเดียวกัน): ≤ 300 แถว · หมายเหตุ/โน้ต/วันที่/ผู้จำหน่ายต้องเหมือนกันทุกแถว
    const reference = text(row.reference);
    perReference.set(reference, (perReference.get(reference) ?? 0) + 1);
    const signature = [
      row.expense_date,
      row.supplier_label,
      row.notes,
      row.internal_note,
      row.paid_on,
    ]
      .map(text)
      .join('|');
    if (documentFields.has(reference) && documentFields.get(reference) !== signature)
      push(`แถวในเอกสาร ${reference} ต้องมีวันที่/ผู้จำหน่าย/หมายเหตุ/การชำระเหมือนกันทุกแถว`);
    documentFields.set(reference, documentFields.get(reference) ?? signature);
  });
  for (const [reference, count] of perReference)
    if (count > MAX_ROWS_PER_REFERENCE)
      errors.push({
        rowNumber: 0,
        reference,
        message: `เลขอ้างอิง ${reference} มี ${count} แถว เกิน 300`,
      });
  return errors;
}

export function buildExpenseWorkbook(rows) {
  const row1 = new Array(26).fill('');
  row1[0] = 'ถ้ากรอกทั้ง "เครดิต (วัน)" และ "วันครบกำหนด" สองช่องต้องสัมพันธ์กัน';
  row1[6] = '"ส่วนลด" ต้องไม่เกินราคารวมของรายการ';
  row1[18] = 'หากกรอก "วันที่ชำระ" ต้องกรอก "วิธีชำระ" ด้วย';
  row1[20] =
    'หากกรอกช่องใดช่องหนึ่ง ต้องกรอก "แบบฟอร์ม ประเภทเงินได้ และอัตราภาษีหัก" ให้ครบ\nเลือกประเภทเงินได้ข้อ 4(ข)(1.3) 4(ข)(2.5) หรือข้อ 6 ต้องกรอก "คำอธิบาย"';
  const row2 = new Array(26).fill('');
  row2[0] = 'ข้อมูลเอกสาร';
  row2[6] = 'รายการค่าใช้จ่าย';
  row2[13] = 'ผู้จำหน่าย';
  row2[18] = 'การชำระเงิน';
  row2[20] = 'หัก ณ ที่จ่าย';
  row2[24] = 'เพิ่มเติม';
  return buildXlsx([
    {
      name: EXPENSE_SHEET_NAME,
      rows: [row1, row2, EXPENSE_COLUMNS.map((column) => column.header), ...rows.map(expenseCells)],
      columnWidths: EXPENSE_COLUMNS.map((column) => column.width),
      boldRows: [2, 3],
      merges: [
        'A1:F1',
        'G1:M1',
        'S1:T1',
        'U1:X1',
        'A2:F2',
        'G2:M2',
        'N2:R2',
        'S2:T2',
        'U2:X2',
        'Y2:Z2',
      ],
    },
  ]);
}
