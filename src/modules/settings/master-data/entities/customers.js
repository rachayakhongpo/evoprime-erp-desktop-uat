/** ข้อมูลทะเบียนลูกค้า เงื่อนไขชำระระบุในใบเสนอราคา */
import {
  activeField,
  BANK_FIELDS,
  CONTACT_FIELDS,
  defineTableEntity,
  inactiveChips,
} from '../entity-defaults.js';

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
  fields: (_context, { isNew }) => [
    { name: 'name', label: 'ชื่อลูกค้า', required: true },
    ...CONTACT_FIELDS,
    ...BANK_FIELDS,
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
});
