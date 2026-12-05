/**
 * ตัวช่วยค้นหากลาง + สแกน QR (ฟังก์ชันล้วน เทสต์ได้) — เฟส 4
 * ทำอะไร: ชื่อกลุ่มผลค้นหา · แปลงข้อความจาก QR → คำค้น หรือ ลิงก์ในระบบ
 */
export const ENTITY_LABELS = Object.freeze({
  lot: 'Lot',
  production_order: 'ใบสั่งผลิต',
  batch: 'Batch',
  customer_po: 'PO ลูกค้า',
  purchase_request: 'ใบขอซื้อ',
  purchase_order: 'PO ซื้อ',
  goods_receipt: 'ใบรับของ',
  non_po_receipt: 'รับเข้าไม่มี PO',
  requisition: 'ใบเบิก',
  delivery_note: 'ใบส่งของ',
  billing_note: 'ใบวางบิล',
  invoice: 'ใบแจ้งหนี้', // ชุด 27 — เห็นเฉพาะผู้บริหาร/บัญชี (RLS)
  receipt: 'ใบเสร็จรับเงิน',
  expense: 'ค่าใช้จ่าย',
  customer: 'ลูกค้า',
  sku: 'SKU',
  material: 'สาร/วัสดุ',
  supplier: 'Supplier',
});

/** จัดกลุ่มผลค้นหาตามชนิด (ลำดับตาม ENTITY_LABELS) · [{ type, label, rows }] */
export function groupResults(rows) {
  return Object.keys(ENTITY_LABELS)
    .map((type) => ({
      type,
      label: ENTITY_LABELS[type],
      rows: rows.filter((row) => row.entity_type === type),
    }))
    .filter((group) => group.rows.length);
}

/**
 * ข้อความจาก QR → { hash } (ลิงก์ในระบบ) หรือ { query } (คำค้น)
 * ตัวอย่าง: 'https://erp.x/#/stock/lots/abc' → { hash: '#/stock/lots/abc' }
 *           'FG-2611-004-01#C12/66' (ป้ายรายลัง) → { query: 'FG-2611-004-01' }
 *           ' M-0017-2611-004 ' → { query: 'M-0017-2611-004' }
 */
export function parseScannedText(text) {
  const value = String(text ?? '').trim();
  const hashIndex = value.indexOf('#/');
  if (/^https?:\/\//i.test(value) && hashIndex >= 0) return { hash: value.slice(hashIndex) };
  if (value.startsWith('#/')) return { hash: value };
  return { query: value.replace(/#C\d+\/\d+$/, '').trim() };
}

/** ผลค้นหาที่ตรงทั้งคำรายการเดียว → เปิดเลย · ไม่งั้นแสดงรายการให้เลือก */
export function exactSingleMatch(rows) {
  const exact = rows.filter((row) => row.match_rank === 0);
  return exact.length === 1 ? exact[0] : null;
}
