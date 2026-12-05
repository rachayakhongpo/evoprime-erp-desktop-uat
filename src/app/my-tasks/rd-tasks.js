/**
 * การ์ดงาน R&D (ชุด 25) — R&D/ผู้บริหาร
 *  - ขอพัฒนาใหม่ (ยังไม่เริ่ม)
 *  - ใกล้/เลยกำหนดเสร็จ (≤ 3 วัน) และยังไม่อนุมัติ/ปิด
 *  - ลูกค้าอนุมัติแล้ว แต่ BOM ยังเป็นร่าง → ตรวจแล้วเปิดใช้
 */
import { canWrite } from '../../shared/constants/write-permissions.js';

const daysBetween = (fromKey, toKey) =>
  Math.round((new Date(`${toKey}T00:00:00Z`) - new Date(`${fromKey}T00:00:00Z`)) / 864e5);

const listText = (rows) =>
  rows.map((row) => `${row.document_number} ${row.project_name}`).join(' · ');

/**
 * @param {string} positionCode
 * @param {{ projects: object[], todayKey: string }} data แถว v_rd_projects ที่ยังไม่ปิด
 * ตัวอย่าง: วันนี้ 2026-12-03 · งานกำหนด 2026-12-05 สถานะ ทดลอง → การ์ด "ใกล้กำหนด (เหลือ 2 วัน)"
 */
export function buildRdTasks(positionCode, { projects = [], todayKey }) {
  if (!canWrite(positionCode, 'rd_projects')) return [];
  const tasks = [];
  const requested = projects.filter((row) => row.status === 'requested');
  if (requested.length)
    tasks.push({
      key: 'rd-requested',
      title: `งาน R&D ขอพัฒนาใหม่ ${requested.length} งาน`,
      description: listText(requested),
      chip: { text: 'ขอพัฒนา', tone: 'gold' },
      href: requested.length === 1 ? `#/rd/${requested[0].id}` : '#/rd/tab/requested',
      actionText: 'เริ่มงาน →',
    });
  const due = projects.filter(
    (row) =>
      row.due_date &&
      !['customer_approved', 'closed'].includes(row.status) &&
      daysBetween(todayKey, row.due_date) <= 3
  );
  if (due.length)
    tasks.push({
      key: 'rd-due',
      title: `งาน R&D ใกล้/เลยกำหนด ${due.length} งาน`,
      description: due
        .map((row) => {
          const days = daysBetween(todayKey, row.due_date);
          return `${row.document_number} ${row.project_name} (${days < 0 ? `เลย ${-days} วัน` : `เหลือ ${days} วัน`})`;
        })
        .join(' · '),
      chip: { text: 'กำหนดส่ง', tone: 'red' },
      href: due.length === 1 ? `#/rd/${due[0].id}` : '#/rd/tab/open',
      actionText: 'ดูงาน →',
    });
  const draftBoms = projects.filter(
    (row) => row.status === 'customer_approved' && row.bom_status === 'draft'
  );
  if (draftBoms.length)
    tasks.push({
      key: 'rd-draft-bom',
      title: `BOM ร่างจาก R&D รอเปิดใช้ ${draftBoms.length} รายการ`,
      description: draftBoms.map((row) => `${row.sku_code} BOM v${row.bom_version}`).join(' · '),
      chip: { text: 'ตรวจ BOM', tone: 'purple' },
      href: `#/settings/boms/${draftBoms[0].bom_id}`,
      actionText: 'ตรวจแล้วเปิดใช้ →',
    });
  return tasks;
}
