/**
 * ข้อมูลหลัก: กลุ่มสาร (เช่น "วิตามิน", "สารให้ความหวาน")
 * ตารางที่ใช้: material_groups · เพิ่ม/แก้/ปิดใช้: ผู้บริหาร R&D จัดซื้อ
 * กติกาสำคัญ: ชื่อกลุ่มบอกใบ้สูตรได้ → เห็นเฉพาะตำแหน่งที่เห็นชื่อสารจริง (Blueprint 11.2)
 *   ตำแหน่งอื่นไม่มีเมนูนี้ และฐานข้อมูลไม่ส่งข้อมูลให้อยู่แล้ว (RLS)
 */
import { canSeeMaterialNames } from '../../../../shared/constants/formula-visibility.js';
import { listAllRows } from '../../../../shared/ui/list-pagination.js';
import { activeField, defineTableEntity, inactiveChips } from '../entity-defaults.js';

export const MATERIAL_GROUPS_ENTITY = defineTableEntity({
  key: 'material-groups',
  table: 'material_groups',
  titlePlural: 'กลุ่มสาร',
  titleSingular: 'กลุ่มสาร',
  permissionResource: 'material_groups',
  isVisibleTo: (positionCode) => canSeeMaterialNames(positionCode),
  loadList(context) {
    return listAllRows(context.dataService, 'material_groups', {
      order: [
        ['name', true],
        ['id', true],
      ],
    });
  },
  searchPlaceholder: 'ค้นหาชื่อกลุ่ม',
  listItem: (row) => ({ title: row.name, meta: row.notes, chips: inactiveChips(row) }),
  searchText: (row) => `${row.name} ${row.notes ?? ''}`,
  recordTitle: (values) => values.name,
  fields: (_context, { isNew }) => [
    {
      name: 'name',
      label: 'ชื่อกลุ่มสาร (ลับ)',
      placeholder: 'เช่น สารช่วยไหล หรือสารให้ความหวาน',
      required: true,
    },
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
    ...activeField(isNew),
  ],
});
