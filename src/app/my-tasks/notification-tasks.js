/**
 * การ์ดงานของฉัน — แจ้งเตือน LINE (เฟส 4) · ฟังก์ชันล้วน เทสต์ได้
 *  - ผู้บริหาร: ส่ง LINE ไม่สำเร็จ (ล้ม) / ข้ามเพราะยังไม่ตั้ง Group ID ใน 3 วันล่าสุด → ไปหน้าประวัติ ส่งใหม่ได้
 */
import { canWrite } from '../../shared/constants/write-permissions.js';

export function buildNotificationTasks(positionCode, { notifications = [] }) {
  if (!canWrite(positionCode, 'line_groups')) return [];
  const failed = notifications.filter((row) => row.status === 'failed');
  const skipped = notifications.filter((row) => row.status === 'skipped');
  const tasks = [];
  if (failed.length)
    tasks.push({
      key: 'line-failed',
      title: `ส่ง LINE ไม่สำเร็จ ${failed.length} ข้อความ`,
      description: failed
        .slice(0, 3)
        .map(
          (row) => `${row.event_description}${row.document_number ? ` ${row.document_number}` : ''}`
        )
        .join(' · '),
      chip: { text: 'LINE ล้ม', tone: 'red' },
      href: '#/settings/notifications/history',
      actionText: 'ดู/ส่งใหม่ →',
    });
  if (skipped.length)
    tasks.push({
      key: 'line-skipped',
      title: `ข้อความ LINE ถูกข้าม ${skipped.length} ข้อความ — ยังไม่ได้ตั้ง Group ID`,
      description: 'ตั้ง Group ID ของกลุ่มปลายทางที่ ตั้งค่า → การแจ้งเตือน',
      chip: { text: 'ตั้งค่า LINE', tone: 'gold' },
      href: '#/settings/notifications/groups',
      actionText: 'ตั้ง Group ID →',
    });
  return tasks;
}
