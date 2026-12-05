/**
 * แม่แบบนำเข้าข้อมูลตั้งต้น v2 (docs/import/ERP2-import-template-v2.xlsx · กติกา docs/import/README.md)
 * ทำอะไร:
 *  - IMPORT_SHEETS: ชื่อชีต/หัวคอลัมน์แถวที่ 1 ตรงกับแม่แบบ v2 → key ที่ฐานข้อมูลใช้ (import_initial_data ชุด 23)
 *  - parseImportWorkbook(): ไฟล์ที่กรอก → { payload, users, rowCounts, problems, skippedExamples }
 *  - USER_POSITIONS / validateUsers(): ชีตผู้ใช้งาน (ไม่ส่งฐานข้อมูล — หน้าเว็บส่งอีเมลเชิญทีละคนผ่าน invite-employee)
 * กติกาสำคัญ:
 *  - แถวที่ 1 = หัวตาราง · แถวที่ 2 สีม่วง = ตัวอย่างของแม่แบบ → ข้ามให้อัตโนมัติ (แจ้งในหน้าจอ) · แถวว่างข้าม
 *  - ทุกแถวจำเลขแถว Excel (_row) ไว้บอกตำแหน่งที่ผิด · วันที่: วันที่ Excel / วว/ดด/ปปปป (พ.ศ. แปลงให้) / YYYY-MM-DD
 *  - ตรวจจริงทั้งหมดที่ฐานข้อมูล (หน้านี้ตรวจแค่ชีต/หัวคอลัมน์บังคับ และชีตผู้ใช้งาน)
 */
import { POSITION_NAMES_TH } from '../../../shared/constants/positions.js';
import { excelSerialToDate } from '../../../shared/utils/xlsx-reader.js';

export const TEMPLATE_FILE_NAME = 'ERP2-import-template-v2.xlsx';
export const MAX_ROWS_PER_SHEET = 5000;

const FLOWACCOUNT_COLUMNS = (billingHeader) => [
  { key: 'legal_name', header: 'ชื่อจดทะเบียน (ตามใบกำกับ)' },
  { key: 'tax_id', header: 'เลขผู้เสียภาษี 13 หลัก' },
  { key: 'business_type', header: 'ประเภทกิจการ (นิติบุคคล/บุคคลธรรมดา)' },
  { key: 'branch_code', header: 'รหัสสาขา (สำนักงานใหญ่=00000)' },
  { key: 'billing_address', header: billingHeader },
  { key: 'postal_code', header: 'รหัสไปรษณีย์' },
];

/**
 * ชีตในแม่แบบ v2 · ลำดับ = ลำดับที่ฐานข้อมูลนำเข้า (README): ห้อง → วัตถุดิบ → Supplier → ลูกค้า → SKU → BOM → ยอดยกมา → FG ยกมา
 * required = หัวคอลัมน์ที่ต้องมีในไฟล์ (ค่าว่างในแถวฐานข้อมูลตรวจเอง) · example = ค่า 2 ช่องแรกของแถวตัวอย่างสีม่วง
 */
export const IMPORT_SHEETS = Object.freeze([
  {
    key: 'rooms',
    name: 'ห้องผลิต',
    columns: [
      { key: 'code', header: 'รหัสห้อง', required: true },
      { key: 'name', header: 'ชื่อห้อง', required: true },
      { key: 'room_size', header: 'ขนาด ▼', required: true },
      { key: 'room_use', header: 'ใช้สำหรับ ▼' },
      { key: 'daily_capacity', header: 'กำลังผลิตต่อวัน (Batch)' },
      { key: 'status', header: 'สถานะ ▼' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    example: ['L1', 'ห้องผสมใหญ่ 1'],
  },
  {
    key: 'warehouse_rooms',
    name: 'ห้องคลัง',
    columns: [
      { key: 'code', header: 'รหัสห้อง', required: true },
      { key: 'name', header: 'ชื่อห้อง', required: true },
      {
        key: 'location_type',
        header: 'ชนิด (คลังหลัก/กักกัน QC/WIP/คลัง FG/ของเสีย/รอแพ็ค)',
        required: true,
      },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
  },
  {
    key: 'materials',
    name: 'วัตถุดิบและบรรจุภัณฑ์',
    columns: [
      { key: 'name', header: 'ชื่อสาร/บรรจุภัณฑ์ (ชื่อจริง)', required: true },
      { key: 'category', header: 'ประเภท ▼', required: true },
      { key: 'stock_unit', header: 'หน่วยนับ ▼', required: true },
      { key: 'group', header: 'กลุ่มสาร' },
      { key: 'supplier', header: 'Supplier หลัก (ชื่อตามชีต Supplier)' },
      { key: 'reorder_point', header: 'จุดสั่งซื้อ (reorder)' },
      { key: 'standard_price', header: 'ต้นทุนมาตรฐาน (บาท/หน่วย)' },
      { key: 'internal_code', header: 'Code ภายใน (ถ้ามี)' },
      { key: 'shelf_life_months', header: 'อายุการเก็บ (เดือน)' },
      { key: 'storage_hint', header: 'เก็บที่ (โซน/ชั้น)' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    example: ['Whey Protein Isolate 90%', 'วัตถุดิบ'],
  },
  {
    key: 'suppliers',
    name: 'Supplier',
    columns: [
      { key: 'name', header: 'ชื่อ Supplier', required: true },
      { key: 'contact_name', header: 'ผู้ติดต่อ' },
      { key: 'phone', header: 'เบอร์โทร' },
      { key: 'email', header: 'อีเมล' },
      { key: 'address', header: 'ที่อยู่' },
      { key: 'payment_terms_days', header: 'เงื่อนไขชำระ (วัน)' },
      { key: 'lead_time_days', header: 'เวลาส่งของปกติ (วัน)' },
      ...FLOWACCOUNT_COLUMNS('ที่อยู่ออกใบกำกับ (ถ้าต่างจากที่อยู่)'),
      { key: 'supplier_kind', header: 'ประเภท (Supplier วัตถุดิบ/ผู้รับเงินทั่วไป)' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    example: ['Thai Bio Ingredients Co.', 'คุณสมศักดิ์'],
  },
  {
    key: 'customers',
    name: 'ลูกค้า',
    columns: [
      { key: 'name', header: 'ชื่อลูกค้า/แบรนด์', required: true },
      { key: 'contact_name', header: 'ผู้ติดต่อ' },
      { key: 'phone', header: 'เบอร์โทร' },
      { key: 'email', header: 'อีเมล' },
      { key: 'address', header: 'ที่อยู่ส่งสินค้า (หลัก)' },
      { key: 'credit_days', header: 'เครดิตมาตรฐาน (วัน)' },
      { key: 'deposit_percent', header: 'มัดจำมาตรฐาน (%)' },
      ...FLOWACCOUNT_COLUMNS('ที่อยู่ออกใบกำกับ (ถ้าต่างจากที่อยู่ส่ง)'),
      { key: 'is_supplier', header: 'เป็น Supplier ด้วย (ใช่/ไม่)' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    example: ['FitLife Brand Co.', 'คุณสมชาย'],
  },
  {
    key: 'skus',
    name: 'สินค้า (SKU)',
    columns: [
      { key: 'name', header: 'ชื่อสินค้า', required: true },
      { key: 'code', header: 'รหัส SKU', required: true },
      { key: 'customer', header: 'ลูกค้า (ชื่อตามชีตลูกค้า)' },
      { key: 'sachet_grams', header: 'ขนาดซอง (กรัม)' },
      { key: 'sachets_per_box', header: 'ซอง/กล่อง' },
      { key: 'boxes_per_case', header: 'กล่อง/ลัง' },
      { key: 'price_per_sachet', header: 'ราคาตกลง (บาท/ซอง)' },
      { key: 'bom_name', header: 'สูตร BOM ที่ใช้ (ชื่อตามชีต BOM)' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    example: ['Protein Vanilla 10g', 'VAN10'],
  },
  {
    key: 'boms',
    name: 'สูตร BOM',
    columns: [
      { key: 'recipe', header: 'ชื่อสูตร (BOM)', required: true },
      { key: 'customer', header: 'ลูกค้า (ถ้าผูก)' },
      { key: 'sachet_grams', header: 'ขนาดซอง (กรัม)' },
      { key: 'batch_kg', header: 'ผลิตต่อ 1 Batch (kg)', required: true },
      { key: 'loss_percent', header: 'Loss (%)' },
      { key: 'sort_order', header: 'ลำดับ' },
      { key: 'material', header: 'รายการ (ชื่อตามชีตวัตถุดิบ)', required: true },
      { key: 'item_type', header: 'ประเภทรายการ ▼' },
      { key: 'percent', header: 'สัดส่วน (%) — เฉพาะวัตถุดิบ' },
      { key: 'per_sachet', header: 'ปริมาณต่อ 1 ซอง (ชิ้น) — บรรจุภัณฑ์/กันชื้น/ฉลาก' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    example: ['Protein Vanilla v1', 'FitLife Brand Co.'],
  },
  {
    key: 'opening_stock',
    name: 'ยอดสต็อกยกมา',
    columns: [
      { key: 'material', header: 'รายการ (ชื่อตามชีตวัตถุดิบ)', required: true },
      { key: 'supplier_lot_number', header: 'Lot ของ Supplier (ถ้ามี)' },
      { key: 'quantity', header: 'จำนวนคงเหลือ', required: true },
      { key: 'unit', header: 'หน่วย (ตามชีตวัตถุดิบ)' },
      { key: 'expiry_date', header: 'วันหมดอายุ (วว/ดด/ปปปป)', type: 'date' },
      { key: 'unit_cost', header: 'ต้นทุนต่อหน่วย (บาท) ถ้าทราบ' },
      { key: 'supplier', header: 'Supplier (ถ้าทราบ)' },
      { key: 'location', header: 'ห้องที่เก็บ (คลังหลัก/WIP-xx)', required: true },
      { key: 'counted_on', header: 'วันที่นับ', type: 'date' },
      { key: 'counted_by', header: 'ผู้นับ' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    examplePrefix: 'ตัวอย่าง',
  },
  {
    key: 'fg_opening',
    name: 'FG ยกมา',
    columns: [
      { key: 'sku', header: 'สินค้า (รหัส SKU ตามชีตสินค้า)', required: true },
      { key: 'cases', header: 'จำนวน (ลัง)' },
      { key: 'boxes', header: 'จำนวน (กระสอบ/กล่อง)' },
      { key: 'sachets', header: 'จำนวน (ซอง)' },
      { key: 'batch_reference', header: 'Batch/Lot อ้างอิง (ถ้ามี)' },
      { key: 'produced_on', header: 'วันผลิต', type: 'date' },
      { key: 'status', header: 'สถานะ (พร้อมส่ง/รอ QC)', required: true },
      { key: 'reserved_customer', header: 'ลูกค้าที่จองไว้ (ถ้ามี)' },
      { key: 'notes', header: 'หมายเหตุ' },
    ],
    examplePrefix: 'ตัวอย่าง',
  },
]);

/** ชีตผู้ใช้งาน (หน้าเว็บส่งอีเมลเชิญผ่าน invite-employee — ไม่สร้าง login ตรง) */
export const USERS_SHEET = Object.freeze({
  key: 'users',
  name: 'ผู้ใช้งาน',
  columns: [
    { key: 'full_name', header: 'ชื่อ-นามสกุล', required: true },
    { key: 'nickname', header: 'ชื่อที่แสดงในระบบ' },
    { key: 'email', header: 'อีเมล (ใช้ login)', required: true },
    { key: 'mobile', header: 'เบอร์มือถือ' },
    { key: 'position', header: 'ตำแหน่ง ▼', required: true },
    { key: 'department', header: 'ฝ่าย' },
    { key: 'is_head', header: 'หัวหน้าฝ่าย (ใช่/ไม่)' },
    { key: 'line', header: 'LINE (ชื่อในไลน์)' },
    { key: 'notes', header: 'หมายเหตุ' },
  ],
  example: ['สมชาย ใจดี', 'สมชาย'],
});

const ALL_SHEETS = [...IMPORT_SHEETS, USERS_SHEET];

const normalize = (text) =>
  String(text ?? '')
    .replace(/[*▼]/g, '')
    .replace(/\s+/g, '')
    .toLowerCase();

/**
 * แปลงวันที่ในเซลล์ → 'YYYY-MM-DD'
 * ตัวอย่าง: 46600 → '2027-08-01' · '30/08/2027' → '2027-08-30' · '1/8/2570' → '2027-08-01' · 'พรุ่งนี้' → 'พรุ่งนี้' (ฐานข้อมูลแจ้งผิด)
 */
export function normalizeDate(value) {
  if (value === null || value === undefined || value === '') return null;
  if (typeof value === 'number') return excelSerialToDate(value);
  const text = String(value).trim();
  const thai = text.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})$/);
  if (thai) {
    const year = Number(thai[3]) > 2400 ? Number(thai[3]) - 543 : Number(thai[3]);
    return `${year}-${thai[2].padStart(2, '0')}-${thai[1].padStart(2, '0')}`;
  }
  return text;
}

const cellText = (value) => {
  if (value === null || value === undefined) return null;
  if (typeof value === 'number') return String(Math.round(value * 1e6) / 1e6);
  if (typeof value === 'boolean') return value ? 'TRUE' : 'FALSE';
  const text = String(value).trim();
  return text === '' ? null : text;
};

/** แถวตัวอย่างสีม่วงของแม่แบบ (ไม่นำเข้า) · ตัวอย่าง: วัตถุดิบ ['Whey Protein Isolate 90%', 'วัตถุดิบ', …] */
export function isExampleRow(definition, record) {
  const values = definition.columns.map((column) => record[column.key] ?? null);
  if (definition.examplePrefix && String(values[0] ?? '').startsWith(definition.examplePrefix))
    return true;
  return Boolean(
    definition.example && definition.example.every((value, index) => values[index] === value)
  );
}

/**
 * ไฟล์ที่กรอก → ข้อมูลส่งฐานข้อมูล
 * @param {{ name: string, rows: any[][] }[]} sheets ผลจาก readXlsx()
 * @returns {{ payload: Record<string, object[]>, users: object[], rowCounts: Record<string, number>,
 *             problems: string[], skippedExamples: string[] }}
 *   problems = ปัญหาระดับไฟล์ (หัวคอลัมน์บังคับหาย/แถวเกิน/ไม่มีข้อมูล) — มี = ยังไม่ส่งตรวจ
 */
export function parseImportWorkbook(sheets) {
  const payload = {};
  const rowCounts = {};
  const problems = [];
  const skippedExamples = [];
  let users = [];
  for (const definition of ALL_SHEETS) {
    const sheet = sheets.find((item) => normalize(item.name) === normalize(definition.name));
    if (!sheet || !sheet.rows.length) continue;
    const headers = (sheet.rows[0] ?? []).map(normalize);
    const positions = definition.columns.map((column) => ({
      column,
      index: headers.indexOf(normalize(column.header)),
    }));
    const missing = positions.filter(({ column, index }) => column.required && index < 0);
    const rows = [];
    sheet.rows.slice(1).forEach((row, offset) => {
      const record = { _row: offset + 2 };
      let hasValue = false;
      for (const { column, index } of positions) {
        if (index < 0) continue;
        const value = column.type === 'date' ? normalizeDate(row[index]) : cellText(row[index]);
        if (value !== null) {
          record[column.key] = value;
          hasValue = true;
        }
      }
      if (!hasValue) return;
      if (isExampleRow(definition, record)) {
        skippedExamples.push(`${definition.name} แถว ${record._row}`);
        return;
      }
      rows.push(record);
    });
    if (!rows.length) continue;
    if (missing.length) {
      problems.push(
        `ชีต "${sheet.name}": ไม่พบหัวคอลัมน์ ${missing.map(({ column }) => `"${column.header}"`).join(', ')} (อย่าแก้แถวที่ 1 ของแม่แบบ)`
      );
      continue;
    }
    if (rows.length > MAX_ROWS_PER_SHEET) {
      problems.push(
        `ชีต "${sheet.name}" มี ${rows.length} แถว (เกิน ${MAX_ROWS_PER_SHEET}) — แบ่งเป็นหลายไฟล์`
      );
      continue;
    }
    rowCounts[definition.key] = rows.length;
    if (definition.key === 'users') users = rows;
    else payload[definition.key] = rows;
  }
  if (!Object.keys(rowCounts).length && !problems.length)
    problems.push(`ไม่พบข้อมูลในไฟล์ — ใช้แม่แบบ ${TEMPLATE_FILE_NAME} (แถวที่ 1 = หัวตาราง)`);
  return { payload, users, rowCounts, problems, skippedExamples };
}

/**
 * ตำแหน่งในแม่แบบ → รหัส · ตัวอย่าง: 'คลังสินค้า' → 'warehouse' · 'พนักงานบัญชี' → 'finance'
 * ชุด 27: ชื่อเดิม 'การเงิน/บัญชี' (แม่แบบที่กรอกไว้ก่อน) ยังรับได้ = พนักงานบัญชี
 */
export const USER_POSITIONS = Object.freeze({
  ...Object.fromEntries(Object.entries(POSITION_NAMES_TH).map(([code, name]) => [name, code])),
  'การเงิน/บัญชี': 'finance',
});

/**
 * ตรวจชีตผู้ใช้งาน (ก่อนส่งอีเมลเชิญ)
 * @returns {{ invites: { _row, full_name, nickname, email, position_code }[], errors: { sheet, row, action, key, message }[] }}
 */
export function validateUsers(users) {
  const invites = [];
  const errors = [];
  const seen = new Set();
  for (const user of users) {
    const email = String(user.email ?? '').toLowerCase();
    const positionCode = USER_POSITIONS[user.position];
    let message = null;
    if (!user.full_name) message = 'กรอกช่อง "ชื่อ-นามสกุล"';
    else if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) message = 'อีเมลไม่ถูกต้อง';
    else if (!positionCode)
      message = `ตำแหน่ง "${user.position ?? ''}" ไม่มีในระบบ (ใช้ได้: ${Object.keys(USER_POSITIONS).join(' / ')})`;
    else if (seen.has(email)) message = 'อีเมลซ้ำในไฟล์';
    seen.add(email);
    if (message)
      errors.push({
        sheet: 'users',
        row: user._row,
        action: 'error',
        key: user.full_name,
        message,
      });
    else
      invites.push({
        _row: user._row,
        full_name: user.full_name,
        nickname: user.nickname ?? null,
        email,
        position_code: positionCode,
      });
  }
  return { invites, errors };
}

/** ชื่อชีตภาษาไทยจาก key · ตัวอย่าง: 'opening_stock' → 'ยอดสต็อกยกมา' */
export const sheetLabel = (key) => ALL_SHEETS.find((sheet) => sheet.key === key)?.name ?? key;

export const ACTION_LABELS = Object.freeze({
  create: 'เพิ่มใหม่',
  update: 'อัปเดต',
  skip: 'ข้าม (มีแล้ว)',
  error: 'ผิด',
});

/**
 * สรุปผลจากฐานข้อมูลเป็นแถวแสดงผล (เรียงตามลำดับนำเข้า)
 * ตัวอย่าง: { materials: { create: 2, error: 1 } } → [{ key:'materials', label:'วัตถุดิบและบรรจุภัณฑ์', create:2, update:0, skip:0, error:1 }]
 */
export function summaryRows(summary = {}) {
  return ALL_SHEETS.filter((sheet) => summary[sheet.key]).map((sheet) => ({
    key: sheet.key,
    label: sheet.name,
    create: summary[sheet.key].create ?? 0,
    update: summary[sheet.key].update ?? 0,
    skip: summary[sheet.key].skip ?? 0,
    error: summary[sheet.key].error ?? 0,
  }));
}

/** แถวที่ผิด เรียงตามลำดับชีตแล้วเลขแถว · ตัวอย่าง: "วัตถุดิบและบรรจุภัณฑ์ แถว 3: หน่วยไม่ตรง…" */
export function errorLines(results = []) {
  const order = ALL_SHEETS.map((sheet) => sheet.key);
  return results
    .filter((item) => item.action === 'error')
    .sort(
      (first, second) =>
        order.indexOf(first.sheet) - order.indexOf(second.sheet) || first.row - second.row
    )
    .map(
      (item) =>
        `${sheetLabel(item.sheet)} แถว ${item.row}${item.key ? ` (${item.key})` : ''}: ${item.message}`
    );
}

/** ที่เก็บไฟล์ต้นฉบับ (bucket initial-imports) · ตัวอย่าง: restricted/2026-12/20261202-153012-a1b2.xlsx */
export function sourceFilePath(now = new Date(), random = Math.random()) {
  const thai = new Date(now.getTime() + 7 * 36e5).toISOString();
  const stamp = `${thai.slice(0, 10).replace(/-/g, '')}-${thai.slice(11, 19).replace(/:/g, '')}`;
  return `restricted/${thai.slice(0, 7)}/${stamp}-${Math.floor(random * 0xffff)
    .toString(16)
    .padStart(4, '0')}.xlsx`;
}
