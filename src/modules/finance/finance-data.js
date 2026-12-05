/**
 * โหลดข้อมูล Dashboard การเงิน (ใช้ทั้งหน้า Dashboard และชุดไฟล์ปิดเดือน)
 * ตารางที่ใช้: v_receivable_documents (ใบวางบิลเดิม + ใบแจ้งหนี้ ชุด 26) · v_ap_aging · v_expense_category_totals · finance_sku_margins() (ผู้บริหารเท่านั้น)
 * กติกาสำคัญ: includeMargins = true เฉพาะผู้บริหาร — ไฟล์ปิดเดือนไม่ใส่ต้นทุน/กำไร (การเงินเปิดไฟล์ได้)
 */
import { monthRange } from './expense-helpers.js';
import {
  expenseByCategory,
  monthsBack,
  receivableAging,
  salesByCustomer,
  salesByMonth,
  thaiMonthLabel,
} from './finance-dashboard-helpers.js';

/**
 * @param {{ endMonth: string, monthCount: number, includeMargins: boolean }} options
 */
export async function loadDashboard(dataService, { endMonth, monthCount, includeMargins }) {
  const months = monthsBack(endMonth, monthCount);
  const start = monthRange(months[0]).start;
  const end = monthRange(endMonth).end;
  const [billResult, payableResult, expenseResult, marginResult] = await Promise.all([
    dataService.list('v_receivable_documents', {
      select: 'id, billed_on, status, subtotal, customer_name, outstanding_amount, days_until_due',
      order: [['billed_on', true]],
      limit: 5000,
    }),
    dataService.list('v_ap_aging', { order: [['outstanding_amount', false]] }),
    dataService.list('v_expense_category_totals', {
      filters: [
        ['month', 'gte', start],
        ['month', 'lte', end],
      ],
    }),
    includeMargins
      ? dataService.rpc('finance_sku_margins', { period_start: start, period_end: end })
      : Promise.resolve({ ok: true, data: null }),
  ]);
  const bills = billResult.data ?? [];
  return {
    errorMessage: [billResult, payableResult, expenseResult, marginResult].find(
      (result) => !result.ok
    )?.errorMessage,
    periodLabel:
      monthCount === 1
        ? thaiMonthLabel(endMonth)
        : `${thaiMonthLabel(months[0])} – ${thaiMonthLabel(endMonth)}`,
    months: salesByMonth(bills, months),
    customers: salesByCustomer(bills, start, end),
    receivables: receivableAging(bills),
    payables: payableResult.data ?? [],
    expenses: expenseByCategory(expenseResult.data ?? [], months[0], endMonth),
    margins: includeMargins ? (marginResult.data ?? []) : null,
  };
}
