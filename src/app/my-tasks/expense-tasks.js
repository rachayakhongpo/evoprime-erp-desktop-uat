/**
 * การ์ดงานของฉัน — ค่าใช้จ่าย/เจ้าหนี้ (เฟส 3.5 ชุด B) · ฟังก์ชันล้วน เทสต์ได้
 *  - ผู้จัดการโรงงาน/ผู้บริหาร: ค่าใช้จ่ายรออนุมัติ (ไม่รวมที่ตัวเองบันทึก)
 *  - ผู้บริหาร/การเงิน: ค้างจ่าย Supplier รวม · ครบกำหนดจ่ายใน 7 วัน · เกินกำหนด (ทีละใบ)
 *  - ผู้บริหาร/การเงิน (ชุด 15): คืนของ Supplier รอปรับบิล · เตือนปิดเดือน (ตั้งแต่วันที่ 1 จนกว่าเดือนที่แล้วจะปิด)
 *  - ชุด 27: "รออนุมัติจ่าย" (ทีละใบ) — หัวหน้าบัญชี: บิลไม่เกินวงเงินที่ไม่ได้บันทึกเอง · ผู้บริหาร: ทุกบิล
 *            พนักงานบัญชี: บิลครบกำหนดที่ยังไม่อนุมัติจ่าย → ปุ่ม "ดูสถานะ" แทน "บันทึกจ่าย"
 *            การ์ดบอก ใคร (ผู้รับเงิน) · อะไร (รายการ/หมวด) · เท่าไร · ครบเมื่อไร + ปุ่ม อนุมัติ / ไม่อนุมัติ (ใส่เหตุผล) บนการ์ดเลย
 *            ไม่อนุมัติจ่าย → การ์ด "แก้แล้วส่งใหม่" ให้คนในบัญชี (พร้อมเหตุผล)
 *            ปิดเดือน: หัวหน้าบัญชี/ผู้บริหารกดปิด · พนักงานบัญชีเห็นการ์ด "เตรียมไฟล์"
 */
import { monthToClose, thaiMonthLabel } from '../../modules/finance/finance-dashboard-helpers.js';
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { dueText } from '../../modules/finance/billing-helpers.js';
import {
  canApprovePayment,
  isPaymentRejected,
  needsPaymentApproval,
  paymentPurposeText,
} from '../../modules/finance/expense-helpers.js';
import { formatMoney, formatThaiShortDate } from '../../shared/utils/thai-format.js';

export function buildExpenseTasks(
  positionCode,
  { expenses = [], profileId, returns = [], periods = null, todayKey = null }
) {
  const tasks = [];
  if (canSeeBilling(positionCode) && periods && todayKey) {
    const month = monthToClose(periods, todayKey);
    const closer = canWrite(positionCode, 'month_close');
    if (month)
      tasks.push({
        key: `month-close-${month}`,
        title: closer
          ? `ปิดเดือน ${thaiMonthLabel(month)} และเตรียมไฟล์ FlowAccount`
          : `เตรียมปิดเดือน ${thaiMonthLabel(month)} (หัวหน้าบัญชีกดปิด)`,
        description: closer
          ? 'ตรวจกติกา → ปิดเดือน → ไฟล์ชุดเข้าโฟลเดอร์ FlowAccount/ ให้สำนักงานบัญชี'
          : 'เคลียร์รายการที่ติด (ค่าใช้จ่ายรออนุมัติ ฯลฯ) ให้ครบ แล้วแจ้งหัวหน้าบัญชีปิดเดือน',
        chip: { text: 'ปิดเดือน', tone: 'purple' },
        href: `#/accounting/close/${month}`,
        actionText: closer ? 'ปิดเดือน →' : 'ตรวจกติกา →',
      });
  }
  const pendingReturns = returns.filter((row) => !row.adjusted_at);
  if (canSeeBilling(positionCode) && pendingReturns.length)
    tasks.push({
      key: 'supplier-returns-adjust',
      title: `มีคืนของ Supplier รอปรับบิล ${pendingReturns.length} รายการ`,
      description: pendingReturns
        .slice(0, 3)
        .map((row) => `${row.expense_number} ${row.supplier_name} (${row.material_code})`)
        .join(' · '),
      chip: { text: 'รอปรับบิล', tone: 'gold' },
      href: '#/expenses/tab/returns',
      actionText: 'ปรับบิล →',
    });
  if (canWrite(positionCode, 'stock_manager_actions')) {
    for (const row of expenses.filter(
      (item) => item.status === 'pending_approval' && item.created_by !== profileId
    )) {
      tasks.push({
        key: `expense-approve-${row.id}`,
        title: `อนุมัติค่าใช้จ่าย ${row.document_number} · ${row.supplier_name}`,
        description: `${formatMoney(row.total_amount)} บาท · ${row.category_names ?? ''} · บันทึกโดย ${row.created_by_name ?? '-'}`,
        chip: { text: 'รออนุมัติ', tone: 'gold' },
        href: `#/expenses/${row.id}`,
        actionText: 'ตรวจ/อนุมัติ →',
      });
    }
  }
  // ชุด 27: รออนุมัติจ่าย (บันทึกชื่อ เวลา อุปกรณ์ตอนกดในหน้ารายละเอียด)
  if (canWrite(positionCode, 'payment_approval')) {
    for (const row of expenses.filter(
      (item) => needsPaymentApproval(item) && canApprovePayment(positionCode, item, profileId)
    )) {
      // ตัวอย่าง: "จ่าย ขนส่งตัวอย่าง 3,210.00 บาท" · "ค่าขนส่ง · ครบกำหนด 10 ธ.ค. 69 (อีก 7 วัน) · EXP-2026-0010"
      tasks.push({
        key: `expense-pay-approve-${row.id}`,
        title: `จ่าย ${row.supplier_name} ${formatMoney(row.net_payable)} บาท`,
        description: [
          paymentPurposeText(row),
          `ครบกำหนด ${formatThaiShortDate(row.due_date)} (${dueText(row.days_until_due)})`,
          row.document_number,
          row.payment_approval_level === 'executive' ? 'เกินวงเงินหัวหน้าบัญชี' : null,
        ]
          .filter(Boolean)
          .join(' · '),
        chip: { text: 'รออนุมัติจ่าย', tone: row.payable_state === 'overdue' ? 'red' : 'gold' },
        href: `#/expenses/${row.id}`,
        actions: [
          { type: 'approve-payment', label: 'อนุมัติจ่าย', expenseId: row.id },
          { type: 'reject-payment', label: 'ไม่อนุมัติ', expenseId: row.id },
          { type: 'link', label: 'ดูบิล/รูป', href: `#/expenses/${row.id}` },
        ],
      });
    }
  }
  // ไม่อนุมัติจ่าย → คนในบัญชีแก้แล้วส่งใหม่ (หรือยกเลิกบิล)
  if (canSeeBilling(positionCode))
    for (const row of expenses.filter(isPaymentRejected))
      tasks.push({
        key: `expense-pay-rejected-${row.id}`,
        title: `ไม่อนุมัติจ่าย ${row.document_number} · ${row.supplier_name}`,
        description: `${formatMoney(row.net_payable)} บาท · เหตุผล: ${row.payment_rejection_reason ?? '-'} · โดย ${row.payment_rejected_by_name ?? '-'}`,
        chip: { text: 'ไม่อนุมัติจ่าย', tone: 'red' },
        href: `#/expenses/${row.id}`,
        actionText: 'แก้แล้วส่งใหม่ →',
      });
  if (canSeeBilling(positionCode)) {
    const open = expenses.filter((row) => ['approved', 'partially_paid'].includes(row.status));
    const later = open.filter((row) => row.payable_state === 'open');
    if (later.length)
      tasks.push({
        key: 'expense-outstanding',
        title: `ค้างจ่าย Supplier ${later.length} ใบ · ${formatMoney(later.reduce((sum, row) => sum + Number(row.outstanding_amount), 0))} บาท`,
        description: 'ยังไม่ถึงกำหนด 7 วัน',
        chip: { text: 'ค้างจ่าย', tone: 'purple' },
        href: '#/expenses/tab/open',
        actionText: 'ดูรายการ →',
      });
    for (const row of open.filter((item) => ['overdue', 'due_soon'].includes(item.payable_state))) {
      const overdue = row.payable_state === 'overdue';
      const waiting = needsPaymentApproval(row);
      // ผู้อนุมัติมีการ์ด "อนุมัติจ่าย" ของบิลนี้แล้ว → ไม่ซ้ำ
      if (waiting && canApprovePayment(positionCode, row, profileId)) continue;
      if (isPaymentRejected(row)) continue;
      tasks.push({
        key: `expense-due-${row.id}`,
        title: `${overdue ? 'เกินกำหนดจ่าย' : 'ครบกำหนดจ่ายใน 7 วัน'} — ${row.document_number} · ${row.supplier_name}`,
        description: `${formatMoney(row.outstanding_amount)} บาท · ครบกำหนด ${formatThaiShortDate(row.due_date)} (${dueText(row.days_until_due)})${waiting ? ' · รออนุมัติจ่าย' : ''}`,
        chip: overdue ? { text: 'เกินกำหนด', tone: 'red' } : { text: 'ใกล้ครบกำหนด', tone: 'gold' },
        href: `#/expenses/${row.id}`,
        actionText: waiting ? 'ดูสถานะ →' : 'บันทึกจ่าย →',
      });
    }
  }
  return tasks;
}
