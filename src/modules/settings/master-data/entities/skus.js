/**
 * ข้อมูลหลัก: SKU (สินค้าที่ผลิตให้ลูกค้า)
 * ตารางที่ใช้: skus (+ ชื่อลูกค้า) · เพิ่ม/แก้: ผู้บริหาร วางแผน
 * กติกาสำคัญ: กดรายการ → หน้ารายละเอียด SKU (หน่วยบรรจุ BOM ราคาขาย) ไม่ใช่ฟอร์มแก้ตรง ๆ
 */
import { activeField, defineTableEntity, inactiveChips } from '../entity-defaults.js';

export const SKUS_ENTITY = defineTableEntity({
  key: 'skus',
  table: 'skus',
  titlePlural: 'SKU สินค้า',
  titleSingular: 'SKU',
  permissionResource: 'skus',
  listSelect: '*, customers(name)',
  listOrder: [['code', true]],
  searchPlaceholder: 'ค้นหารหัส/ชื่อสินค้า/ลูกค้า',
  async loadList({ dataService }) {
    const data = [];
    const limit = 200;
    for (let offset = 0; ; offset += limit) {
      const result = await dataService.list('skus', {
        select: this.listSelect,
        order: [
          ['code', true],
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
  itemHref: (row) => `#/settings/skus/${row.id}`,
  afterSaveHref: (row) => `#/settings/skus/${row.id}`,
  listItem: (row) => ({
    title: `${row.code} · ${row.name}`,
    meta: row.customers?.name ?? 'ไม่ผูกลูกค้า (ผลิตเก็บได้)',
    chips: inactiveChips(row),
  }),
  searchText: (row) => `${row.code} ${row.name} ${row.customers?.name ?? ''}`,
  recordTitle: (values) => `${values.code} · ${values.name}`,
  async fields(context, { isNew }) {
    const customers = await context.dataService.list('customers', {
      filters: [['is_active', 'eq', true]],
      select: 'id,name,contact_code',
      order: [['name', true]],
    });
    return [
      {
        name: 'code',
        label: 'รหัสสินค้า (SKU)',
        required: true,
        hint: 'รหัสสินค้า FG ใหม่ เช่น FG-A01-001 · สินค้าไม่ได้ผูกลูกค้าใช้ FG-STOCK-001',
      },
      { name: 'name', label: 'ชื่อสินค้า', required: true },
      {
        name: 'customer_id',
        label: 'ลูกค้า',
        type: 'select',
        options: (customers.data ?? []).map((row) => ({
          value: row.id,
          label: row.name,
          code: row.contact_code,
        })),
        hint: 'ว่าง = สินค้าไม่ผูกลูกค้า',
      },
      { name: 'description', label: 'รายละเอียด', type: 'textarea' },
      ...activeField(isNew),
    ];
  },
});
