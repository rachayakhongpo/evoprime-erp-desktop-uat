/**
 * ส่งออกรายการขายให้ FlowAccount (ฟังก์ชันล้วน เทสต์ได้) — ตรงชีต "เทมเพลตนำเข้า"
 * ของ docs/flowaccount/FlowAccount_CashSale_Import_Template.xlsx (เอกสารขายเงินสด)
 *   แถว 1 คำเตือน · แถว 2 กลุ่ม · แถว 3 หัวคอลัมน์ 21 ช่อง (A–U) · ข้อมูลเริ่มแถว 4
 * ทำอะไร: แถวจาก v_sales_export_rows → แถว Excel · ตรวจกติกาชีต "เงื่อนไข" ก่อน (บอกแถวที่ผิด)
 * กติกาสำคัญ (README):
 *  - เลขอ้างอิง = เลขใบแจ้งหนี้ IV-2026-0001 (ชุด 26) · ใบวางบิลเดิมก่อนชุด 26 = BN-… (หลายแถวเลขเดียวกัน = เอกสารเดียว)
 *  - มัดจำ/งวดล่วงหน้าที่หักในใบแจ้งหนี้ตามใบส่งของ → ช่อง "ส่วนลด (บาท)" กระจายตามบรรทัด
 *    ตัวอย่าง: 10,000 ซอง × 5.00 = 50,000 หักมัดจำ 25,000 → ส่วนลด 25,000 (สุทธิ 25,000)
 *  - ใบแจ้งหนี้มัดจำ/งวดก่อนส่ง: ไม่มีรหัสสินค้า · ชื่อ = ข้อความงวด · จำนวน 1 หน่วย "งวด"
 *  - ราคาต่อหน่วยไม่รวม VAT → ตอนนำเข้าเลือก "ราคาไม่รวมภาษี" · ตัวอย่าง: 45,000 ซอง × 4.5000
 *  - สินค้า: รหัส + ชื่อ + หน่วย ส่งครบทั้ง 3 (แถวงวดไม่มีรหัส → ต้องมีชื่อ + หน่วย) · ข้อมูลลูกค้า/หมายเหตุเหมือนกันทุกแถวของใบเดียวกัน
 *  - แม่แบบไม่มีช่องภาษี (FlowAccount ใช้ VAT ตามการตั้งค่าธุรกิจ = 7%) → ใบวางบิล VAT 0% ไม่ใส่ในไฟล์
 *    แยกเป็นรายการ "คีย์เอง" ให้สำนักงานบัญชี
 */
import { buildXlsx } from '../../shared/utils/xlsx-writer.js';
import { flowaccountDate } from './flowaccount-expenses.js';

export const SALES_SHEET_NAME = 'เทมเพลตนำเข้า';
export const SALES_COLUMNS = [
  { header: 'วันที่เอกสาร*', width: 13 },
  { header: 'หมายเลขคำสั่งซื้อ/อ้างอิง\nจากเอกสาร', width: 16 },
  { header: 'รายละเอียดเอกสาร', width: 28 },
  { header: 'โปรเจ็ค', width: 10 },
  { header: 'รหัสสินค้า', width: 12 },
  { header: 'ชื่อสินค้า/บริการ', width: 30 },
  { header: 'รายละเอียดสินค้า', width: 28 },
  { header: 'จำนวน', width: 10 },
  { header: 'หน่วย', width: 8 },
  { header: 'ราคาต่อหน่วย*', width: 12 },
  { header: 'ส่วนลด\n(บาท)', width: 9 },
  { header: 'รายได้อื่นๆ', width: 9 },
  { header: 'วันที่รับชำระ', width: 13 },
  { header: 'วิธีการรับชำระ', width: 18 },
  { header: 'ชื่อลูกค้า', width: 32 },
  { header: 'เลขผู้เสียภาษี', width: 16 },
  { header: 'ที่อยู่', width: 40 },
  { header: 'สาขา', width: 8 },
  { header: 'พนักงานขาย', width: 14 },
  { header: 'หมายเหตุ', width: 24 },
  { header: 'โน้ตภายในบริษัท', width: 28 },
];

const text = (value) => (value === null || value === undefined ? '' : String(value).trim());

/** แยกแถว: ใส่ไฟล์ได้ (VAT 7%) · คีย์เอง (VAT 0%) */
export function splitSalesRows(rows) {
  return {
    included: rows.filter((row) => Number(row.vat_percent) !== 0),
    manual: rows.filter((row) => Number(row.vat_percent) === 0),
  };
}

/** แถว v_sales_export_rows → 21 ช่องตามแม่แบบ */
export function salesCells(row) {
  return [
    flowaccountDate(row.billed_on),
    text(row.reference),
    text(row.document_description),
    '',
    text(row.sku_code),
    text(row.sku_name),
    text(row.line_description),
    Number(row.quantity),
    text(row.unit_name),
    Number(row.unit_price),
    Number(row.discount) > 0 ? Number(row.discount) : '',
    '',
    flowaccountDate(row.paid_on),
    text(row.payment_channel),
    text(row.customer_name),
    text(row.tax_id),
    text(row.billing_address),
    text(row.branch_code),
    '',
    text(row.notes),
    text(row.internal_note),
  ];
}

const decimals = (value) => (String(value).split('.')[1] ?? '').length;

/**
 * ตรวจกติกาชีต "เงื่อนไข" · rowNumber = แถว Excel (ข้อมูลเริ่มแถว 4)
 * @returns {{ rowNumber: number, reference: string, message: string }[]}
 */
export function validateSalesRows(rows) {
  const errors = [];
  const documentFields = new Map();
  rows.forEach((row, index) => {
    const rowNumber = index + 4;
    const push = (message) => errors.push({ rowNumber, reference: text(row.reference), message });
    if (!row.billed_on) push('ไม่มีวันที่เอกสาร');
    if (!(Number(row.unit_price) >= 0) || decimals(row.unit_price) > 4)
      push('ราคาต่อหน่วยต้องไม่ติดลบ ทศนิยมไม่เกิน 4');
    if (!(Number(row.quantity) >= 0) || decimals(row.quantity) > 4)
      push('จำนวนต้องไม่ติดลบ ทศนิยมไม่เกิน 4');
    // แถวสินค้า (มีรหัส) ต้องครบ รหัส ชื่อ หน่วย · แถวงวด (ไม่มีรหัส) ต้องมีชื่อ + หน่วย
    const productParts = [row.sku_code, row.sku_name, row.unit_name].filter((value) =>
      text(value)
    ).length;
    if (text(row.sku_code) ? productParts !== 3 : !text(row.sku_name) || !text(row.unit_name))
      push('สินค้าต้องมีครบ รหัส ชื่อ หน่วย (ตั้งหน่วยเล็กสุดของ SKU)');
    const discount = Number(row.discount || 0);
    if (!(discount >= 0) || discount > Number(row.quantity) * Number(row.unit_price) + 0.005)
      push('ส่วนลดต้องไม่ติดลบ และไม่เกินยอดบรรทัด');
    if ([...text(row.unit_name)].length > 10) push('หน่วยยาวเกิน 10 ตัวอักษร');
    if (!text(row.customer_name)) push('ไม่มีชื่อลูกค้า');
    if (!row.customer_exported) push('ลูกค้ายังไม่ได้ส่งเข้า FlowAccount — ส่งออกผู้ติดต่อก่อน');
    if (text(row.tax_id) && !/^\d{13}$/.test(text(row.tax_id)))
      push('เลขผู้เสียภาษีต้องเป็นตัวเลข 13 หลัก');
    if (text(row.branch_code) && !/^\d{1,5}$/.test(text(row.branch_code)))
      push('สาขาต้องเป็นตัวเลขไม่เกิน 5 หลัก');
    if (row.paid_on && !text(row.payment_channel)) push('มีวันที่รับชำระต้องมีวิธีการรับชำระ');
    if (Number(row.vat_percent) === 0)
      push('เอกสาร VAT 0% — แม่แบบไม่มีช่องภาษี ให้สำนักงานบัญชีคีย์เอง');
    // ใบเดียวกัน: วันที่/ลูกค้า/เลขภาษี/ที่อยู่/สาขา/หมายเหตุ/โน้ต/การรับชำระ ต้องเหมือนกันทุกแถว
    const reference = text(row.reference);
    const signature = [
      row.billed_on,
      row.customer_name,
      row.tax_id,
      row.billing_address,
      row.branch_code,
      row.notes,
      row.internal_note,
      row.paid_on,
      row.payment_channel,
    ]
      .map(text)
      .join('|');
    if (documentFields.has(reference) && documentFields.get(reference) !== signature)
      push(`แถวในใบ ${reference} ต้องมีข้อมูลลูกค้า/หมายเหตุ/การรับชำระเหมือนกันทุกแถว`);
    if (!documentFields.has(reference)) documentFields.set(reference, signature);
  });
  return errors;
}

export function buildSalesWorkbook(rows) {
  const row1 = new Array(21).fill('');
  row1[0] = 'ใส่ "หมายเลขคำสั่งซื้อ/อ้างอิงจากเอกสาร" เดียวกันหลายแถว = รวมเป็นเอกสารใบเดียว';
  row1[4] =
    'ถ้ากรอก "รหัสสินค้า" ต้องกรอก "ชื่อสินค้า/บริการ" ด้วย\n"ส่วนลด(บาท)" ต้องไม่เกินราคารวมของรายการ';
  row1[12] = 'หากกรอก "วันที่รับชำระ" ต้องกรอก "วิธีการรับชำระ" ด้วย';
  row1[14] = 'เว้นว่าง "ชื่อลูกค้า" ระบบจะใส่ "Cash Sale / ขายเงินสด" ให้';
  const row2 = new Array(21).fill('');
  row2[0] = 'ข้อมูลเอกสาร';
  row2[4] = 'รายการสินค้า';
  row2[12] = 'การรับชำระเงิน';
  row2[14] = 'ลูกค้า';
  row2[18] = 'ข้อมูลเพิ่มเติม';
  return buildXlsx([
    {
      name: SALES_SHEET_NAME,
      rows: [row1, row2, SALES_COLUMNS.map((column) => column.header), ...rows.map(salesCells)],
      columnWidths: SALES_COLUMNS.map((column) => column.width),
      boldRows: [2, 3],
      merges: [
        'A1:D1',
        'E1:L1',
        'M1:N1',
        'O1:R1',
        'S1:U1',
        'A2:D2',
        'E2:L2',
        'M2:N2',
        'O2:R2',
        'S2:U2',
      ],
    },
  ]);
}
