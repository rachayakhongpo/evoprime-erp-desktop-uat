/**
 * ข้อมูลหลัก: ห้องผลิต (Blueprint 4.3: L1-L4 ใหญ่ S1-S4 เล็ก แก้ได้ · DECISIONS: วางแผนตั้ง ID เอง)
 * ตารางที่ใช้: production_rooms · เพิ่ม/แก้: ผู้บริหาร ผู้จัดการโรงงาน วางแผน
 * กติกาสำคัญ: ห้องที่ปิดใช้งาน ลงแผนใหม่ไม่ได้ (ฐานข้อมูลตรวจ)
 */
import { activeField, defineTableEntity, inactiveChips } from '../entity-defaults.js';

export const ROOM_SIZE_OPTIONS = [
  { value: 'large', label: 'ห้องใหญ่' },
  { value: 'small', label: 'ห้องเล็ก' },
];

export const PRODUCTION_ROOMS_ENTITY = defineTableEntity({
  key: 'production-rooms',
  table: 'production_rooms',
  titlePlural: 'ห้องผลิต',
  titleSingular: 'ห้องผลิต',
  permissionResource: 'production_rooms',
  listOrder: [
    ['sort_order', true],
    ['code', true],
  ],
  searchPlaceholder: 'ค้นหารหัส/ชื่อห้อง',
  listItem: (row) => ({
    title: `${row.code} · ${row.name}`,
    meta: ROOM_SIZE_OPTIONS.find((option) => option.value === row.room_size)?.label,
    chips: inactiveChips(row),
  }),
  searchText: (row) => `${row.code} ${row.name}`,
  recordTitle: (values) => `${values.code} · ${values.name}`,
  fields: (_context, { isNew }) => [
    { name: 'code', label: 'รหัสห้อง', required: true, hint: 'เช่น L1, S2 — ใช้บนกระดานแผน' },
    { name: 'name', label: 'ชื่อห้อง', required: true },
    {
      name: 'room_size',
      label: 'ขนาด',
      type: 'select',
      required: true,
      options: ROOM_SIZE_OPTIONS,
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
  ],
});
