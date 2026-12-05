/**
 * การ์ดงานของฉัน — แพ็ค/ส่ง/การเงิน (เฟส 3 ชุด C)
 * ทำอะไร: แปลงข้อมูลจาก load-my-tasks เป็นการ์ด (ฟังก์ชันล้วน เทสต์ได้)
 *  - แพ็ค: ของรอแพ็คต่อใบสั่งผลิต
 *  - ผู้จัดการ/ผู้บริหาร: ใบส่งของรออนุมัติปล่อย (ไม่รวมใบที่ตัวเองสร้าง)
 *  - แพ็ค/คลัง: ใบส่งของอนุมัติแล้วรอออกรถ · กำลังส่ง (บันทึกถึงแล้ว)
 *  - ผู้บริหาร/การเงิน: รอวางบิล · ค้างรับรวม (ชุด 12 รับหลายงวด) · ครบกำหนดใน 7 วัน · เกินกำหนด
 */
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { formatMoney, formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { dueText } from '../../modules/finance/billing-helpers.js';
import { deductionSourceLabel } from '../../modules/warehouse/bom-deduction-helpers.js';

const summarize = (texts, limit = 3) =>
  texts.length > limit
    ? `${texts.slice(0, limit).join(' · ')} และอีก ${texts.length - limit}`
    : texts.join(' · ');

export function buildShippingTasks(positionCode, data) {
  const tasks = [];
  const queue = data.packingQueue ?? [];
  if (canWrite(positionCode, 'packing') && queue.length) {
    tasks.push({
      key: 'packing-queue',
      title: `รอแพ็ค ${queue.length} ใบสั่งผลิต`,
      description: summarize(
        queue.map((row) => `${row.sku_name} ${formatNumber(row.waiting_base_units, 0)}`)
      ),
      chip: { text: 'รอแพ็ค', tone: 'purple' },
      href: '#/packing',
      actionText: 'แพ็คเข้าคลัง FG →',
    });
  }
  const notes = data.deliveryNotes ?? [];
  if (canWrite(positionCode, 'stock_manager_actions')) {
    for (const note of notes.filter(
      (row) => row.status === 'pending_release' && row.created_by !== data.profileId
    )) {
      tasks.push({
        key: `delivery-release-${note.id}`,
        title: `อนุมัติปล่อย ${note.document_number} · ${note.customer_name}`,
        description: `${formatNumber(note.total_base_units, 0)} หน่วย (${note.item_count} Lot) · ขอโดย ${note.created_by_name ?? '-'}`,
        chip: { text: 'รออนุมัติ', tone: 'gold' },
        href: `#/shipping/${note.id}`,
        actionText: 'ตรวจ/อนุมัติปล่อย →',
      });
    }
  }
  if (canWrite(positionCode, 'delivery_transport')) {
    const waiting = notes.filter((row) => row.status === 'released');
    const moving = notes.filter((row) => row.status === 'in_transit');
    if (waiting.length)
      tasks.push({
        key: 'delivery-dispatch',
        title: `ใบส่งของรอออกรถ ${waiting.length}`,
        description: summarize(waiting.map((row) => `${row.document_number} ${row.customer_name}`)),
        chip: { text: 'รอออกรถ', tone: 'purple' },
        href: '#/shipping/tab/released',
        actionText: 'ถ่ายรูปออกรถ →',
      });
    if (moving.length)
      tasks.push({
        key: 'delivery-arrival',
        title: `กำลังส่ง ${moving.length} — บันทึกถึงแล้ว`,
        description: summarize(moving.map((row) => `${row.document_number} ${row.customer_name}`)),
        chip: { text: 'กำลังส่ง', tone: 'teal' },
        href: '#/shipping/tab/in_transit',
        actionText: 'บันทึกผู้รับ + รูป →',
      });
  }
  // ตัดสต็อค BOM รออนุมัติ (ชุด 12) — ผู้จัดการ/ผู้บริหาร ไม่รวมใบที่ตัวเองขอ
  if (canWrite(positionCode, 'stock_manager_actions')) {
    for (const row of (data.deductions ?? []).filter(
      (item) => item.created_by !== data.profileId
    )) {
      tasks.push({
        key: `deduction-${row.id}`,
        title: `อนุมัติตัดสต็อค BOM ${row.document_number} · ${deductionSourceLabel(row, { withName: false })}`,
        description: `${formatNumber(row.base_units, 0)} หน่วย · ${row.reason} · ขอโดย ${row.created_by_name ?? '-'}`,
        chip: { text: 'รออนุมัติ', tone: 'gold' },
        href: `#/stock/deductions/${row.id}`,
        actionText: 'ตรวจ/อนุมัติ →',
      });
    }
  }
  if (canSeeBilling(positionCode)) {
    const unbilled = data.unbilled ?? [];
    if (unbilled.length)
      tasks.push({
        key: 'billing-unbilled',
        title: `ใบส่งของรอออกใบแจ้งหนี้ ${unbilled.length}`,
        description: summarize(
          unbilled.map((row) => `${row.document_number} ${row.customer_name}`)
        ),
        chip: { text: 'รอออกใบแจ้งหนี้', tone: 'purple' },
        href: '#/billing',
        actionText: 'ออกใบแจ้งหนี้ →',
      });
    // ค้างรับ: ใบแจ้งหนี้ + ใบวางบิลเดิมที่ยังรับไม่ครบ (v_receivable_documents ชุด 26) รวมยอดคงเหลือ
    const documentHref = (row) =>
      row.document_kind === 'invoice' ? `#/invoices/${row.id}` : `#/billing/${row.id}`;
    const open = (data.bills ?? []).filter((row) =>
      ['billed', 'partially_paid'].includes(row.status)
    );
    if (open.length)
      tasks.push({
        key: 'billing-outstanding',
        title: `ค้างรับ ${open.length} ใบ · ${formatMoney(open.reduce((sum, row) => sum + Number(row.outstanding_amount ?? row.total_amount), 0))} บาท`,
        description: summarize(
          open.map(
            (row) =>
              `${row.document_number} ${row.customer_name}${row.status === 'partially_paid' ? ' (รับบางส่วน)' : ''}`
          )
        ),
        chip: { text: 'ค้างรับ', tone: 'purple' },
        href: '#/billing/tab/invoices',
        actionText: 'ดู/บันทึกรับเงิน →',
      });
    for (const bill of (data.bills ?? []).filter((row) =>
      ['overdue', 'due_soon'].includes(row.payment_state)
    )) {
      const overdue = bill.payment_state === 'overdue';
      tasks.push({
        key: `billing-due-${bill.id}`,
        title: `${overdue ? 'เกินกำหนดชำระ' : 'ครบกำหนดใน 7 วัน'} — ${bill.document_number} · ${bill.customer_name}`,
        description: `${formatMoney(bill.outstanding_amount ?? bill.total_amount)} บาท · ครบกำหนด ${formatThaiShortDate(bill.due_date)} (${dueText(bill.days_until_due)})`,
        chip: overdue ? { text: 'เกินกำหนด', tone: 'red' } : { text: 'ใกล้ครบกำหนด', tone: 'gold' },
        href: documentHref(bill),
        actionText: 'บันทึกรับเงิน →',
      });
    }
  }
  return tasks;
}
