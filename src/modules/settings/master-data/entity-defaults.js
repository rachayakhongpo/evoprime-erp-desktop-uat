/**
 * ค่าเริ่มต้นของข้อมูลหลักแบบตารางเดียว (อ่าน/เพิ่ม/แก้ตาราง table ตรง ๆ)
 * ข้อมูลที่ซับซ้อนกว่า (สาร ลูกค้า) เขียนทับ loadList/loadOne/save เองในไฟล์ของตัวเอง
 */

import { BANK_ACCOUNT_TYPES, FLOWACCOUNT_BANKS } from '../../accounting/flowaccount-contacts.js';

/**
 * @param {object} config ต้องมี key, table, titlePlural, titleSingular, permissionResource,
 *                        listItem(row), searchText(row), recordTitle(values), fields(context, { isNew })
 */
export function defineTableEntity(config) {
  return {
    listSelect: '*',
    listOrder: [['name', true]],
    itemHref: (row) => `#/settings/data/${config.key}/${row.id}`,
    loadList(context) {
      return context.dataService.list(config.listRelation ?? config.table, {
        select: this.listSelect,
        order: this.listOrder,
      });
    },
    loadOne(id, context) {
      return context.dataService.getById(config.table, id);
    },
    save(values, { id, isNew, context }) {
      return isNew
        ? context.dataService.insert(config.table, values)
        : context.dataService.update(config.table, id, values);
    },
    ...config,
  };
}

/** ป้าย "ปิดใช้งาน" สำหรับแถวที่ is_active = false */
export function inactiveChips(row) {
  return row.is_active === false ? [{ text: 'ปิดใช้งาน', tone: 'red' }] : [];
}

/** ช่อง "ใช้งานอยู่" แสดงเฉพาะตอนแก้ (ตอนเพิ่มใหม่ใช้งานเสมอ) */
export function activeField(isNew) {
  return isNew
    ? []
    : [{ name: 'is_active', label: 'ใช้งานอยู่ (ไม่ติ๊ก = ซ่อนจากรายการเลือก)', type: 'checkbox' }];
}

/**
 * ช่องติดต่อที่ใช้ร่วม (Supplier / ลูกค้า) — ชุด 13 เพิ่มฟิลด์ที่ FlowAccount ใช้ (docs/flowaccount/README.md)
 * ตัวอย่าง: นิติบุคคล · สำนักงานใหญ่ 00000 · เลขภาษี 13 หลัก · ที่อยู่ออกใบกำกับแยกจากที่อยู่จัดส่ง
 */
export const CONTACT_FIELDS = [
  {
    name: 'business_type',
    label: 'ประเภทกิจการ',
    type: 'select',
    required: true,
    defaultValue: 'juristic',
    options: [
      { value: 'juristic', label: 'นิติบุคคล (บริษัท/ห้างหุ้นส่วน)' },
      { value: 'individual', label: 'บุคคลธรรมดา' },
    ],
  },
  {
    name: 'tax_id',
    label: 'เลขประจำตัวผู้เสียภาษี (10 หรือ 13 หลัก)',
    placeholder: '0105558096348',
  },
  { name: 'branch_name', label: 'ชื่อสาขา', required: true, defaultValue: 'สำนักงานใหญ่' },
  {
    name: 'branch_code',
    label: 'รหัสสาขา (5 หลัก)',
    required: true,
    defaultValue: '00000',
    hint: 'สำนักงานใหญ่ = 00000',
  },
  { name: 'contact_name', label: 'ผู้ติดต่อ' },
  { name: 'phone', label: 'เบอร์สำนักงาน', type: 'tel' },
  { name: 'mobile_phone', label: 'เบอร์มือถือ', type: 'tel' },
  { name: 'fax', label: 'แฟกซ์', type: 'tel' },
  { name: 'email', label: 'อีเมล', type: 'email' },
  { name: 'website', label: 'เว็บไซต์', placeholder: 'www.example.com' },
  { name: 'line_id', label: 'LINE ID' },
  {
    name: 'billing_address',
    label: 'ที่อยู่ออกใบกำกับภาษี',
    type: 'textarea',
    hint: 'ว่าง = ใช้ที่อยู่จัดส่ง',
  },
  { name: 'postal_code', label: 'รหัสไปรษณีย์ (5 หลัก)', placeholder: '10500' },
  { name: 'address', label: 'ที่อยู่จัดส่ง', type: 'textarea' },
];

/** ข้อมูลธนาคาร — กรอกครบทั้งชุดหรือเว้นว่างทั้งชุด (กติกา FlowAccount) */
export const BANK_FIELDS = [
  {
    name: 'bank_name',
    label: 'ธนาคาร',
    type: 'select',
    options: FLOWACCOUNT_BANKS.map((bank) => ({ value: bank, label: bank })),
  },
  { name: 'bank_account_name', label: 'ชื่อบัญชี' },
  { name: 'bank_account_number', label: 'เลขที่บัญชี (ตัวเลข)' },
  { name: 'bank_branch_code', label: 'รหัสสาขาธนาคาร (ไม่เกิน 4 หลัก)' },
  { name: 'bank_branch_name', label: 'ชื่อสาขาธนาคาร' },
  {
    name: 'bank_account_type',
    label: 'ประเภทบัญชี',
    type: 'select',
    options: BANK_ACCOUNT_TYPES.map((type) => ({ value: type, label: type })),
  },
];
