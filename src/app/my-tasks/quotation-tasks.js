/**
 * การ์ดงานใบเสนอราคา (ชุด 24) — ผู้บริหาร/หัวหน้าบัญชี (ชุด 27: พนักงานบัญชีดูอย่างเดียว ไม่มีการ์ด)
 *  - ผู้บริหาร: รออนุมัติราคา (ราคาต่ำกว่าราคาตกลง/ยังไม่มีราคาตกลง)
 *  - ผู้บริหาร/การเงิน: ร่างที่วางแผนกรอก (ยังไม่มีราคา) → ใส่ราคาแล้วส่ง (ชุด 26)
 *  - ผู้บริหาร/การเงิน: ส่งแล้ว ใกล้หมดอายุ (≤ 3 วัน) — ตามลูกค้าให้ยืนยัน · ไม่อนุมัติราคา → แก้ราคา
 */
import { POSITIONS } from '../../shared/constants/positions.js';
import { canWrite } from '../../shared/constants/write-permissions.js';

const daysBetween = (fromKey, toKey) =>
  Math.round((new Date(`${toKey}T00:00:00Z`) - new Date(`${fromKey}T00:00:00Z`)) / 864e5);

/**
 * @param {string} positionCode
 * @param {{ quotations: object[], todayKey: string }} data แถว v_quotations สถานะร่าง/ส่งแล้ว
 */
export function buildQuotationTasks(positionCode, { quotations = [], todayKey }) {
  if (!canWrite(positionCode, 'quotations_manage')) return [];
  const tasks = [];
  const needPrice = quotations.filter(
    (row) => row.status === 'draft' && Number(row.missing_price_count) > 0
  );
  if (needPrice.length)
    tasks.push({
      key: 'quotation-need-price',
      title: `ใบเสนอราคารอใส่ราคา ${needPrice.length} ใบ`,
      description: needPrice
        .map((row) => `${row.document_number} ${row.customer_name}`)
        .join(' · '),
      chip: { text: 'รอใส่ราคา', tone: 'gold' },
      href: needPrice.length === 1 ? `#/quotations/${needPrice[0].id}` : '#/quotations/tab/draft',
      actionText: 'ใส่ราคาแล้วส่ง →',
    });
  const pending = quotations.filter(
    (row) => row.status === 'draft' && row.price_approval_status === 'pending'
  );
  if (positionCode === POSITIONS.EXECUTIVE && pending.length)
    tasks.push({
      key: 'quotation-price-approval',
      title: `อนุมัติราคาใบเสนอราคา ${pending.length} ใบ`,
      description: pending.map((row) => `${row.document_number} ${row.customer_name}`).join(' · '),
      chip: { text: 'รออนุมัติ', tone: 'gold' },
      href: pending.length === 1 ? `#/quotations/${pending[0].id}` : '#/quotations/tab/draft',
      actionText: 'ดูราคาแล้วอนุมัติ →',
    });
  const rejected = quotations.filter(
    (row) => row.status === 'draft' && row.price_approval_status === 'rejected'
  );
  if (rejected.length)
    tasks.push({
      key: 'quotation-price-rejected',
      title: `ใบเสนอราคาไม่อนุมัติราคา ${rejected.length} ใบ — แก้ราคา`,
      description: rejected.map((row) => row.document_number).join(' · '),
      chip: { text: 'แก้ราคา', tone: 'red' },
      href: rejected.length === 1 ? `#/quotations/${rejected[0].id}` : '#/quotations/tab/draft',
      actionText: 'แก้ใบเสนอราคา →',
    });
  const expiring = quotations.filter(
    (row) =>
      row.status === 'sent' &&
      daysBetween(todayKey, row.valid_until) >= 0 &&
      daysBetween(todayKey, row.valid_until) <= 3
  );
  if (expiring.length)
    tasks.push({
      key: 'quotation-expiring',
      title: `ใบเสนอราคาใกล้หมดอายุ ${expiring.length} ใบ`,
      description: expiring
        .map(
          (row) =>
            `${row.document_number} ${row.customer_name} (เหลือ ${daysBetween(todayKey, row.valid_until)} วัน)`
        )
        .join(' · '),
      chip: { text: 'ตามลูกค้า', tone: 'gold' },
      href: '#/quotations/tab/sent',
      actionText: 'ตามลูกค้ายืนยัน →',
    });
  return tasks;
}
