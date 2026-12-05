/**
 * ข้อมูลหลัก: ห้องคลัง (Blueprint 4.7 · 7) — คลังหลัก · กักกัน QC · WIP · รอแพ็ค · คลัง FG · ของเสีย/ทำลาย
 * ตารางที่ใช้: storage_locations · เพิ่ม/แก้: ผู้บริหาร ผู้จัดการโรงงาน คลัง
 * กติกาสำคัญ:
 *  - ชนิดห้องกำหนดพฤติกรรมของระบบ (เช่น ของในห้องชนิด "กักกัน QC" ยังเบิกไม่ได้) จึงเลือกจากรายการคงที่
 *  - WIP สร้างต่อใบสั่งผลิตได้ (ad hoc) — ผูกใบสั่งผลิตไว้ให้การคืนของบันทึกสูญเสียเข้าถูก Batch
 *  - รหัสห้องตั้งเอง เช่น WIP-A1 · ห้องที่ปิดใช้งาน ย้ายของเข้าไม่ได้
 */
import { activeField, defineTableEntity, inactiveChips } from '../entity-defaults.js';
import { LOCATION_TYPE_LABELS } from '../../../warehouse/inventory-helpers.js';

export const LOCATION_TYPE_OPTIONS = Object.entries(LOCATION_TYPE_LABELS).map(([value, label]) => ({
  value,
  label,
}));

export const STORAGE_LOCATIONS_ENTITY = defineTableEntity({
  key: 'storage-locations',
  table: 'storage_locations',
  titlePlural: 'ห้องคลัง',
  titleSingular: 'ห้องคลัง',
  permissionResource: 'storage_locations',
  listSelect: '*, production_orders(document_number)',
  listOrder: [
    ['sort_order', true],
    ['code', true],
  ],
  searchPlaceholder: 'ค้นหารหัส/ชื่อห้อง',
  listItem: (row) => ({
    title: `${row.code} · ${row.name}`,
    meta: [LOCATION_TYPE_LABELS[row.location_type], row.production_orders?.document_number]
      .filter(Boolean)
      .join(' · '),
    chips: inactiveChips(row),
  }),
  searchText: (row) => `${row.code} ${row.name} ${LOCATION_TYPE_LABELS[row.location_type]}`,
  recordTitle: (values) => `${values.code} · ${values.name}`,
  async fields(context, { isNew }) {
    const orders = await context.dataService.list('production_orders', {
      select: 'id, document_number',
      filters: [['status', 'not.in', '(shipped_closed,cancelled)']],
      order: [['created_at', false]],
    });
    return [
      { name: 'code', label: 'รหัสห้อง', required: true, hint: 'เช่น MAIN, QC-HOLD, WIP-A1' },
      { name: 'name', label: 'ชื่อห้อง', required: true },
      {
        name: 'location_type',
        label: 'ชนิดห้อง',
        type: 'select',
        required: true,
        options: LOCATION_TYPE_OPTIONS,
      },
      {
        name: 'production_order_id',
        label: 'ใบสั่งผลิต (เฉพาะห้อง WIP)',
        type: 'select',
        options: (orders.data ?? []).map((order) => ({
          value: order.id,
          label: order.document_number,
        })),
      },
      {
        name: 'sort_order',
        label: 'ลำดับการแสดง',
        type: 'integer',
        min: 0,
        required: true,
        defaultValue: 100,
      },
      { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
      ...activeField(isNew),
    ];
  },
});
