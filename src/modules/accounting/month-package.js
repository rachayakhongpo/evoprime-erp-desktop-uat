/**
 * ชุดไฟล์ปิดเดือน FlowAccount — เฟส 3.5 ชุด C
 * ทำอะไร: รวมข้อมูลของเดือน → ตรวจกติกา → สร้างไฟล์ทั้งชุด (ยังไม่อัปโหลด)
 *   1) ผู้ติดต่อใหม่ (ถ้ามี) 2) ค่าใช้จ่าย 3) รายการขาย 4) รายงานรับ-จ่าย 5) ยอดยกมา ณ สิ้นเดือน 6) Dashboard
 * กติกาสำคัญ:
 *  - ค่าใช้จ่าย/รายการขาย: ตามวันที่เอกสารในเดือน · เฉพาะที่ยังไม่เคยส่ง (ส่งเองที่หน้าบัญชีแล้วไม่ส่งซ้ำ)
 *  - ผู้ติดต่อในไฟล์ชุดเดียวกันนับว่า "ส่งแล้ว" ตอนตรวจไฟล์ค่าใช้จ่าย/ขาย (สำนักงานบัญชีนำเข้าผู้ติดต่อก่อน)
 *  - ไฟล์ชุดนี้ไม่มีต้นทุน/กำไร/มูลค่าสต็อก แม้ผู้บริหารเป็นคนปิด (การเงินเปิดไฟล์ในโฟลเดอร์ได้ — DECISIONS)
 *  - มีจุดผิดแม้จุดเดียว = ปิดเดือนไม่ได้ (FlowAccount ไม่รับทั้งไฟล์)
 */
import {
  MAX_ROWS_PER_FILE,
  buildContactWorkbook,
  validateContacts,
} from './flowaccount-contacts.js';
import { buildExpenseWorkbook, validateExpenseRows } from './flowaccount-expenses.js';
import { buildSalesWorkbook, splitSalesRows, validateSalesRows } from './flowaccount-sales.js';
import { monthRange } from '../finance/expense-helpers.js';
import {
  buildCashReportWorkbook,
  buildDashboardWorkbook,
  buildOpeningBalanceWorkbook,
  thaiMonthLabel,
} from '../finance/finance-dashboard-helpers.js';
import { loadDashboard } from '../finance/finance-data.js';

/** โฟลเดอร์ใน Storage · ตัวอย่าง: ('2026-11', 1) → 'FlowAccount/2026-11/' · รอบ 2 → 'FlowAccount/2026-11/round-2/' */
export const monthFolder = (month, round = 1) =>
  `FlowAccount/${month}/${round > 1 ? `round-${round}/` : ''}`;

/** แถวที่มีรหัสผู้ติดต่อในชุดนี้ → นับว่าส่งแล้ว · ตัวอย่าง: supplier_label 'SP-0003 / ...' + SP-0003 อยู่ในไฟล์ผู้ติดต่อ */
export function markContactsInPackage(rows, codes, codeOf, flag) {
  return rows.map((row) => (codes.has(codeOf(row)) ? { ...row, [flag]: true } : row));
}

/**
 * @param {(chart: object) => Promise<object>} renderChart วาดกราฟเป็น PNG (เบราว์เซอร์) — เทสต์ส่งตัวปลอมได้
 * @returns {Promise<{ files, errors, expenseIds, billingNoteIds, freshContacts, manualSales, pendingApprovals, loadError }>}
 */
export async function buildMonthPackage(dataService, month, renderChart) {
  const { start, end } = monthRange(month);
  const [
    contactResult,
    expenseResult,
    salesResult,
    cashResult,
    openingResult,
    pendingResult,
    dashboard,
  ] = await Promise.all([
    dataService.rpc('flowaccount_contact_rows'),
    dataService.list('v_expense_export_rows', {
      filters: [
        ['expense_date', 'gte', start],
        ['expense_date', 'lte', end],
        ['flowaccount_export_id', 'is', null],
      ],
      order: [
        ['expense_date', true],
        ['reference', true],
        ['line_number', true],
      ],
    }),
    dataService.list('v_sales_export_rows', {
      filters: [
        ['billed_on', 'gte', start],
        ['billed_on', 'lte', end],
        ['flowaccount_export_id', 'is', null],
      ],
      order: [
        ['billed_on', true],
        ['reference', true],
        ['line_number', true],
      ],
    }),
    dataService.list('v_cash_movements', {
      filters: [
        ['paid_on', 'gte', start],
        ['paid_on', 'lte', end],
      ],
      order: [['paid_on', true]],
    }),
    dataService.rpc('opening_balance_report', { as_of: end }),
    dataService.count('expenses', [
      ['status', 'eq', 'pending_approval'],
      ['expense_date', 'gte', start],
      ['expense_date', 'lte', end],
    ]),
    loadDashboard(dataService, { endMonth: month, monthCount: 1, includeMargins: false }),
  ]);
  const loadError = [contactResult, expenseResult, salesResult, cashResult, openingResult].find(
    (result) => !result.ok
  )?.errorMessage;
  if (loadError) return { loadError, files: [], errors: [] };

  const files = [];
  const errors = [];
  // 1) ผู้ติดต่อใหม่
  const contacts = contactResult.data ?? [];
  const exported = contacts.filter((row) => row.last_exported_at);
  const freshContacts = contacts.filter((row) => !row.last_exported_at && row.is_active);
  for (const error of validateContacts(freshContacts, exported))
    errors.push({ file: 'ผู้ติดต่อ', ...error, reference: `${error.code} ${error.name}` });
  if (freshContacts.length > MAX_ROWS_PER_FILE)
    errors.push({
      file: 'ผู้ติดต่อ',
      rowNumber: 0,
      reference: '',
      message: `ผู้ติดต่อใหม่เกิน ${MAX_ROWS_PER_FILE} ราย — ส่งออกที่หน้าบัญชีก่อน`,
    });
  if (freshContacts.length)
    files.push({
      file_kind: 'contacts',
      file_name: `FlowAccount-Contacts-${month}.xlsx`,
      row_count: freshContacts.length,
      bytes: buildContactWorkbook(freshContacts),
    });
  const freshCodes = new Set(freshContacts.map((row) => row.contact_code));

  // 2) ค่าใช้จ่าย
  const expenseRows = markContactsInPackage(
    expenseResult.data ?? [],
    freshCodes,
    (row) => String(row.supplier_label ?? '').split(' / ')[0],
    'supplier_exported'
  );
  for (const error of validateExpenseRows(expenseRows))
    errors.push({ file: 'ค่าใช้จ่าย', ...error });
  if (expenseRows.length > MAX_ROWS_PER_FILE)
    errors.push({
      file: 'ค่าใช้จ่าย',
      rowNumber: 0,
      reference: '',
      message: `เกิน ${MAX_ROWS_PER_FILE} แถว — ส่งออกบางส่วนที่หน้าบัญชีก่อน`,
    });
  if (expenseRows.length)
    files.push({
      file_kind: 'expenses',
      file_name: `FlowAccount-Expenses-${month}.xlsx`,
      row_count: expenseRows.length,
      bytes: buildExpenseWorkbook(expenseRows),
    });

  // 3) รายการขาย (VAT 0% แยกให้คีย์เอง)
  const { included, manual } = splitSalesRows(
    markContactsInPackage(
      salesResult.data ?? [],
      freshCodes,
      (row) => row.customer_code,
      'customer_exported'
    )
  );
  for (const error of validateSalesRows(included)) errors.push({ file: 'รายการขาย', ...error });
  if (included.length > MAX_ROWS_PER_FILE)
    errors.push({
      file: 'รายการขาย',
      rowNumber: 0,
      reference: '',
      message: `เกิน ${MAX_ROWS_PER_FILE} แถว — ส่งออกบางส่วนที่หน้าบัญชีก่อน`,
    });
  if (included.length)
    files.push({
      file_kind: 'sales',
      file_name: `FlowAccount-Sales-${month}.xlsx`,
      row_count: included.length,
      bytes: buildSalesWorkbook(included),
    });

  // 4) รายงานรับ-จ่าย · 5) ยอดยกมา ณ สิ้นเดือน (ไม่มีมูลค่าสต็อก)
  const movements = cashResult.data ?? [];
  files.push({
    file_kind: 'cash_report',
    file_name: `Report-Cash-${month}.xlsx`,
    row_count: movements.length,
    bytes: buildCashReportWorkbook(month, movements),
  });
  const opening = { ...openingResult.data, stock: null, stock_visible: false };
  files.push({
    file_kind: 'opening_balance',
    file_name: `Report-Balance-${end}.xlsx`,
    row_count: opening.receivables.length + opening.payables.length,
    bytes: buildOpeningBalanceWorkbook(opening),
  });

  // 6) Dashboard ของเดือน (ไม่มีต้นทุน/กำไร)
  const charts = await renderDashboardCharts(dashboard, renderChart);
  files.push({
    file_kind: 'dashboard',
    file_name: `Dashboard-${month}.xlsx`,
    row_count: dashboard.customers.length,
    bytes: buildDashboardWorkbook({ ...dashboard, margins: null, charts }),
  });

  return {
    files,
    errors,
    expenseIds: [...new Set(expenseRows.map((row) => row.expense_id))],
    // ชุด 26: id เอกสาร (ใบแจ้งหนี้ IV หรือใบวางบิลเดิม) — close_accounting_period ผูกไฟล์ขายทั้งสองชนิด
    billingNoteIds: [...new Set(included.map((row) => row.document_id))],
    freshContacts,
    manualSales: [...new Map(manual.map((row) => [row.document_id, row])).values()],
    pendingApprovals: pendingResult.data ?? 0,
    label: thaiMonthLabel(month),
  };
}

/** กราฟของ Dashboard ที่ใส่ในชีต "กราฟ" (ลำดับเดียวกับหน้าจอ) */
export async function renderDashboardCharts(dashboard, renderChart) {
  const money = (value) => Number(value).toLocaleString('en-US', { maximumFractionDigits: 0 });
  const definitions = [
    {
      title: `ยอดขายก่อน VAT ต่อเดือน (บาท) ${dashboard.periodLabel}`,
      rows: dashboard.months.map((row) => ({
        label: thaiMonthLabel(row.month),
        value: row.amount,
      })),
    },
    {
      title: 'ยอดขายตามลูกค้า (บาท)',
      rows: dashboard.customers.map((row) => ({ label: row.name, value: row.amount })),
    },
    {
      title: 'ค่าใช้จ่ายตามหมวด ก่อน VAT (บาท)',
      rows: dashboard.expenses.map((row) => ({ label: row.name, value: row.amount })),
    },
  ].filter((definition) => definition.rows.length);
  const charts = [];
  for (const definition of definitions)
    charts.push(await renderChart({ ...definition, format: money }));
  return charts;
}
