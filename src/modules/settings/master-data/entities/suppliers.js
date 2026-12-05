/**
 * ข้อมูลหลัก: Supplier (ผู้ขายวัตถุดิบ/บรรจุภัณฑ์)
 * ตารางที่ใช้: suppliers · เพิ่ม/แก้: ผู้บริหาร จัดซื้อ การเงิน · ผลิต/แพ็ค/ผู้ช่วยมองไม่เห็น (RLS)
 * ประเภท (ชุด 15): Supplier วัตถุดิบ/บรรจุภัณฑ์ · ผู้รับเงินทั่วไป (การไฟฟ้า ช่างซ่อม ฯลฯ)
 *   ผู้จัดการโรงงานเพิ่มผู้รับเงินทั่วไปได้ที่หน้าบันทึกค่าใช้จ่าย (RLS บังคับประเภท)
 */
export const SUPPLIER_KIND_OPTIONS = [
  { value: 'material', label: 'Supplier วัตถุดิบ/บรรจุภัณฑ์' },
  { value: 'general_payee', label: 'ผู้รับเงินทั่วไป (ค่าไฟ ค่าซ่อม ฯลฯ)' },
];
import {
  activeField,
  BANK_FIELDS,
  CONTACT_FIELDS,
  defineTableEntity,
  inactiveChips,
} from '../entity-defaults.js';

export const SUPPLIERS_ENTITY = defineTableEntity({
  key: 'suppliers',
  table: 'suppliers',
  titlePlural: 'Supplier',
  titleSingular: 'Supplier',
  permissionResource: 'suppliers',
  searchPlaceholder: 'ค้นหาชื่อ Supplier / ผู้ติดต่อ',
  listItem: (row) => ({
    title: row.contact_code ? `${row.contact_code} · ${row.name}` : row.name,
    meta: [
      row.supplier_kind === 'general_payee' ? 'ผู้รับเงินทั่วไป' : null,
      row.contact_name,
      row.phone,
      row.payment_terms_days ? `เครดิต ${row.payment_terms_days} วัน` : null,
    ]
      .filter(Boolean)
      .join(' · '),
    chips: inactiveChips(row),
  }),
  searchText: (row) =>
    `${row.contact_code ?? ''} ${row.name} ${row.contact_name ?? ''} ${row.tax_id ?? ''}`,
  recordTitle: (values) => values.name,
  fields: (_context, { isNew }) => [
    { name: 'name', label: 'ชื่อ Supplier', required: true },
    {
      name: 'supplier_kind',
      label: 'ประเภท',
      type: 'select',
      required: true,
      options: SUPPLIER_KIND_OPTIONS,
      defaultValue: 'material',
    },
    ...CONTACT_FIELDS,
    ...BANK_FIELDS,
    { name: 'payment_terms_days', label: 'เครดิต (วัน)', type: 'integer', min: 0 },
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
    ...activeField(isNew),
  ],
});
