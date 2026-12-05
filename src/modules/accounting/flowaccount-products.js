/**
 * ส่งออกสินค้า + รายงาน "ผู้ติดต่อที่แก้ไขหลังส่งแล้ว" (ฟังก์ชันล้วน เทสต์ได้)
 * ทำอะไร:
 *  - สินค้า: รหัส SKU · ชื่อ · หน่วยขาย (หน่วยเล็กสุด ≤ 7 ตัวอักษร) · ราคาขายก่อน VAT · VAT 7%
 *    ให้สำนักงานบัญชีสร้างสินค้าใน FlowAccount แบบ "ไม่นับสต็อก/บริการ" (สต็อกจริงอยู่ ERP — README)
 *  - รายงานแก้ไขหลังส่ง: FlowAccount ไม่อัปเดตผู้ติดต่อเดิม → ส่งรายการช่องที่เปลี่ยนให้สำนักงานแก้เอง
 * กติกาสำคัญ: แม่แบบนำเข้าสินค้าของ FlowAccount ไม่ได้อยู่ใน docs/flowaccount → ไฟล์สินค้าเป็นตารางอ่านง่าย (ดู PR #19)
 */
import { buildXlsx } from '../../shared/utils/xlsx-writer.js';

export const PRODUCT_COLUMNS = [
  { header: 'รหัสสินค้า', width: 16 },
  { header: 'ชื่อสินค้า/บริการ', width: 40 },
  { header: 'หน่วย', width: 10 },
  { header: 'ราคาขายต่อหน่วย (ไม่รวมภาษี)', width: 22 },
  { header: 'ภาษี', width: 8 },
  { header: 'ประเภทสินค้า', width: 22 },
  { header: 'ลูกค้า', width: 30 },
];

/**
 * ตรวจสินค้า · errors = ส่งไม่ได้ · warnings = ส่งได้แต่ควรแก้ (ไม่มีราคา)
 * ตัวอย่าง: หน่วย "กระสอบใหญ่" (10 ตัวอักษร) → ผิด (FlowAccount รับ ≤ 7)
 */
export function validateProducts(rows) {
  const errors = [];
  const warnings = [];
  const codes = new Set();
  rows.forEach((row, index) => {
    const rowNumber = index + 2;
    const code = String(row.sku_code ?? '').trim();
    if (!code) errors.push({ rowNumber, code, message: 'ไม่มีรหัสสินค้า' });
    else if (codes.has(code)) errors.push({ rowNumber, code, message: 'รหัสสินค้าซ้ำ' });
    codes.add(code);
    if (!String(row.sku_name ?? '').trim())
      errors.push({ rowNumber, code, message: 'ไม่มีชื่อสินค้า' });
    const unit = String(row.unit_name ?? '').trim();
    if (!unit)
      errors.push({ rowNumber, code, message: 'ยังไม่ตั้งหน่วยบรรจุชั้นเล็กสุด (เช่น ซอง)' });
    else if ([...unit].length > 7)
      errors.push({ rowNumber, code, message: `หน่วย "${unit}" ยาวเกิน 7 ตัวอักษร` });
    if (row.unit_price === null || row.unit_price === undefined)
      warnings.push({
        rowNumber,
        code,
        message: 'ยังไม่มีราคาขาย (ส่งได้ ใส่ราคาทีหลังใน FlowAccount)',
      });
  });
  return { errors, warnings };
}

export function buildProductWorkbook(rows) {
  return buildXlsx([
    {
      name: 'สินค้า',
      rows: [
        PRODUCT_COLUMNS.map((column) => column.header),
        ...rows.map((row) => [
          row.sku_code,
          row.sku_name,
          row.unit_name ?? '',
          row.unit_price === null || row.unit_price === undefined ? '' : Number(row.unit_price),
          '7%',
          'ไม่นับสต็อก/บริการ',
          row.customer_name ?? '',
        ]),
      ],
      columnWidths: PRODUCT_COLUMNS.map((column) => column.width),
      boldRows: [1],
    },
  ]);
}

/**
 * รายงานแก้ไขหลังส่ง · changes = [{ contact_code, business_name, exported_at, fields: [{ field, before, after }] }]
 * 1 แถว = 1 ช่องที่เปลี่ยน
 */
export function buildContactChangesWorkbook(changes) {
  return buildXlsx([
    {
      name: 'แก้ไขหลังส่ง',
      rows: [
        [
          'รหัสผู้ติดต่อ',
          'ชื่อธุรกิจ',
          'ช่องที่เปลี่ยน',
          'ค่าที่ส่งไปแล้ว',
          'ค่าใหม่ (แก้ใน FlowAccount)',
          'ส่งไปเมื่อ',
        ],
        ...changes.flatMap((change) =>
          change.fields.map((field) => [
            change.contact_code,
            change.business_name,
            field.field,
            field.before === '' ? '(ว่าง)' : field.before,
            field.after === '' ? '(ว่าง)' : field.after,
            change.exported_at ?? '',
          ])
        ),
      ],
      columnWidths: [14, 40, 22, 40, 40, 20],
      boldRows: [1],
    },
  ]);
}
