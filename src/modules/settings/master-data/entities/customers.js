/**
 * ข้อมูลหลัก: ลูกค้า (Blueprint 4.1 ติดต่อ เครดิต มัดจำ)
 * ตารางที่ใช้: customers (ทุกตำแหน่งเห็น) + customer_finance_terms (เครดิต/มัดจำ — ผู้บริหารเท่านั้น)
 * เพิ่ม/แก้: ผู้บริหาร วางแผน · ช่องเครดิต/มัดจำแสดงเฉพาะผู้บริหาร
 * ตัวอย่างเงื่อนไข: เครดิต 30 วัน มัดจำ 50% → PO 100,000 บาท จ่ายมัดจำ 50,000 ก่อนผลิต
 * ชุด 26: + งวดก่อนส่ง (%) · ค่านี้เป็นค่าเริ่มต้นของ PO ใหม่ (แก้ราย PO ได้ที่หน้า PO ลูกค้า)
 *   ตัวอย่าง: มัดจำ 30% · ก่อนส่ง 20% · ที่เหลือ 50% เครดิต 30 วัน
 */
import { canWrite } from '../../../../shared/constants/write-permissions.js';
import {
  activeField,
  BANK_FIELDS,
  CONTACT_FIELDS,
  defineTableEntity,
  inactiveChips,
} from '../entity-defaults.js';

const FINANCE_FIELDS = [
  { name: 'credit_days', label: 'เครดิต (วัน)', type: 'integer', min: 0, defaultValue: 0 },
  {
    name: 'deposit_percent',
    label: 'มัดจำ (%)',
    type: 'number',
    min: 0,
    defaultValue: 0,
    hint: 'เช่น 50 = จ่ายมัดจำครึ่งหนึ่งก่อนผลิต',
  },
  {
    name: 'pre_delivery_percent',
    label: 'งวดก่อนส่ง (%)',
    type: 'number',
    min: 0,
    defaultValue: 0,
    hint: 'มัดจำ + ก่อนส่ง ไม่เกิน 100% · ที่เหลือเก็บตามใบส่งของ (เครดิต)',
  },
];
const FINANCE_FIELD_NAMES = FINANCE_FIELDS.map((field) => field.name);

const isFinanceViewer = (context) =>
  canWrite(context.sessionStore.getState().profile.positionCode, 'customer_finance_terms');

/** แยกค่าฟอร์มเป็นส่วนลูกค้า กับส่วนเงื่อนไขการเงิน */
export function splitCustomerValues(values) {
  const customer = {};
  const finance = {};
  for (const [name, value] of Object.entries(values)) {
    if (FINANCE_FIELD_NAMES.includes(name)) finance[name] = value ?? 0;
    else customer[name] = value;
  }
  return { customer, finance };
}

export const CUSTOMERS_ENTITY = defineTableEntity({
  key: 'customers',
  table: 'customers',
  titlePlural: 'ลูกค้า',
  titleSingular: 'ลูกค้า',
  permissionResource: 'customers',
  searchPlaceholder: 'ค้นหาชื่อลูกค้า / ผู้ติดต่อ',
  listItem: (row) => ({
    title: row.contact_code ? `${row.contact_code} · ${row.name}` : row.name,
    meta: [row.contact_name, row.phone].filter(Boolean).join(' · '),
    chips: inactiveChips(row),
  }),
  searchText: (row) =>
    `${row.contact_code ?? ''} ${row.name} ${row.contact_name ?? ''} ${row.tax_id ?? ''}`,
  recordTitle: (values) => values.name,
  fields: (context, { isNew }) => [
    { name: 'name', label: 'ชื่อลูกค้า', required: true },
    ...CONTACT_FIELDS,
    ...BANK_FIELDS,
    ...(isFinanceViewer(context) ? FINANCE_FIELDS : []),
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
    ...activeField(isNew),
  ],

  async loadList({ dataService }) {
    const data = [];
    const limit = 200;
    for (let offset = 0; ; offset += limit) {
      const result = await dataService.list('customers', {
        order: [
          ['name', true],
          ['id', true],
        ],
        limit,
        offset,
      });
      if (!result.ok) return result;
      data.push(...result.data);
      if (result.data.length < limit) return { ok: true, data };
    }
  },

  async loadOne(id, context) {
    const customer = await context.dataService.getById('customers', id);
    if (!customer.ok || !customer.data || !isFinanceViewer(context)) return customer;
    const terms = await context.dataService.list('customer_finance_terms', {
      filters: [['customer_id', 'eq', id]],
    });
    const financeRow = terms.ok ? terms.data[0] : null;
    return {
      ok: true,
      data: {
        ...customer.data,
        credit_days: financeRow?.credit_days,
        deposit_percent: financeRow?.deposit_percent,
        pre_delivery_percent: financeRow?.pre_delivery_percent,
      },
      errorMessage: null,
    };
  },

  async save(values, { id, isNew, context }) {
    const { customer, finance } = splitCustomerValues(values);
    const saved = isNew
      ? await context.dataService.insert('customers', customer)
      : await context.dataService.update('customers', id, customer);
    if (!saved.ok || !isFinanceViewer(context)) return saved;

    // เงื่อนไขการเงิน 1 แถวต่อลูกค้า: มีแล้วแก้ · ยังไม่มีเพิ่ม
    const existing = await context.dataService.list('customer_finance_terms', {
      filters: [['customer_id', 'eq', saved.data.id]],
    });
    if (!existing.ok) return existing;
    const financeResult = existing.data[0]
      ? await context.dataService.update('customer_finance_terms', existing.data[0].id, finance)
      : await context.dataService.insert('customer_finance_terms', {
          customer_id: saved.data.id,
          ...finance,
        });
    return financeResult.ok ? saved : financeResult;
  },
});
