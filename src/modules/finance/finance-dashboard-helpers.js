/**
 * ตัวช่วย Dashboard การเงิน + รายงาน (ฟังก์ชันล้วน เทสต์ได้) — เฟส 3.5 ชุด C
 * ทำอะไร: จัดกลุ่มยอดขาย (ก่อน VAT) ต่อเดือน/ลูกค้า · อายุลูกหนี้ · ค่าใช้จ่ายตามหมวด · สรุปรับ-จ่าย
 *         · สร้างไฟล์ Excel (Dashboard / รับ-จ่ายรายเดือน / ยอดยกมา)
 * กติกาสำคัญ:
 *  - ยอดขาย = ยอดก่อน VAT ของใบวางบิลที่ไม่ยกเลิก ตามวันวางบิล
 *  - ต้นทุนจริง/กำไรขั้นต้น ส่งมาเฉพาะผู้บริหาร (margins = null → ไม่มีชีตนี้)
 */
import { buildXlsx } from '../../shared/utils/xlsx-writer.js';

const MONTHS_SHORT = [
  'ม.ค.',
  'ก.พ.',
  'มี.ค.',
  'เม.ย.',
  'พ.ค.',
  'มิ.ย.',
  'ก.ค.',
  'ส.ค.',
  'ก.ย.',
  'ต.ค.',
  'พ.ย.',
  'ธ.ค.',
];
const round2 = (value) => Math.round((Number(value) + Number.EPSILON) * 100) / 100;

/** '2026-11' → 'พ.ย. 69' */
export function thaiMonthLabel(month) {
  const [year, monthNumber] = month.split('-').map(Number);
  return `${MONTHS_SHORT[monthNumber - 1]} ${String(year + 543).slice(-2)}`;
}

/** 'YYYY-MM' ย้อนหลัง n เดือนถึงเดือนของ endMonth · ตัวอย่าง: ('2026-02', 3) → ['2025-12','2026-01','2026-02'] */
export function monthsBack(endMonth, count) {
  const [year, month] = endMonth.split('-').map(Number);
  return Array.from({ length: count }, (_, index) => {
    const date = new Date(Date.UTC(year, month - 1 - (count - 1 - index), 1));
    return date.toISOString().slice(0, 7);
  });
}

/** เดือนก่อนหน้า · ตัวอย่าง: '2026-01' → '2025-12' */
export const previousMonth = (month) => monthsBack(month, 2)[0];

const activeBills = (bills) => bills.filter((bill) => bill.status !== 'cancelled');

/** ยอดขายก่อน VAT ต่อเดือน · [{ month, amount, count }] ตามลำดับ months */
export function salesByMonth(bills, months) {
  return months.map((month) => {
    const rows = activeBills(bills).filter((bill) => String(bill.billed_on).startsWith(month));
    return {
      month,
      amount: round2(rows.reduce((sum, bill) => sum + Number(bill.subtotal), 0)),
      count: rows.length,
    };
  });
}

/** ยอดขายตามลูกค้าในช่วง (ก่อน VAT) เรียงมาก→น้อย · เกิน limit รวมเป็น "อื่น ๆ" */
export function salesByCustomer(bills, start, end, limit = 8) {
  const totals = new Map();
  for (const bill of activeBills(bills)) {
    if (bill.billed_on < start || bill.billed_on > end) continue;
    totals.set(bill.customer_name, (totals.get(bill.customer_name) ?? 0) + Number(bill.subtotal));
  }
  const rows = [...totals]
    .map(([name, amount]) => ({ name, amount: round2(amount) }))
    .sort((first, second) => second.amount - first.amount);
  if (rows.length <= limit) return rows;
  const others = rows.slice(limit - 1);
  return [
    ...rows.slice(0, limit - 1),
    {
      name: `อื่น ๆ (${others.length} ราย)`,
      amount: round2(others.reduce((sum, row) => sum + row.amount, 0)),
    },
  ];
}

export const AGING_BUCKETS = [
  { key: 'not_due', label: 'ยังไม่ถึงกำหนด' },
  { key: 'overdue_1_30', label: 'เกิน 1-30 วัน' },
  { key: 'overdue_31_60', label: 'เกิน 31-60 วัน' },
  { key: 'overdue_61_90', label: 'เกิน 61-90 วัน' },
  { key: 'overdue_over_90', label: 'เกิน 90 วัน' },
];

/** ช่องอายุหนี้จากวันถึงกำหนด · ตัวอย่าง: 3 → not_due · -10 → overdue_1_30 · -95 → overdue_over_90 */
export function agingBucket(daysUntilDue) {
  const days = Number(daysUntilDue);
  if (days >= 0) return 'not_due';
  if (days >= -30) return 'overdue_1_30';
  if (days >= -60) return 'overdue_31_60';
  if (days >= -90) return 'overdue_61_90';
  return 'overdue_over_90';
}

/** อายุลูกหนี้ต่อลูกค้า (ใบวางบิลค้างรับ) + รวม */
export function receivableAging(bills) {
  const byCustomer = new Map();
  for (const bill of bills) {
    if (
      !['billed', 'partially_paid'].includes(bill.status) ||
      !(Number(bill.outstanding_amount) > 0)
    )
      continue;
    const row = byCustomer.get(bill.customer_name) ?? {
      name: bill.customer_name,
      document_count: 0,
      outstanding_amount: 0,
      ...Object.fromEntries(AGING_BUCKETS.map((bucket) => [bucket.key, 0])),
    };
    row.document_count += 1;
    row.outstanding_amount = round2(row.outstanding_amount + Number(bill.outstanding_amount));
    const key = agingBucket(bill.days_until_due);
    row[key] = round2(row[key] + Number(bill.outstanding_amount));
    byCustomer.set(bill.customer_name, row);
  }
  return [...byCustomer.values()].sort(
    (first, second) => second.outstanding_amount - first.outstanding_amount
  );
}

/** รวมคอลัมน์ · ตัวอย่าง: sumBy([{a:1},{a:2.5}], 'a') → 3.5 */
export const sumBy = (rows, key) =>
  round2(rows.reduce((sum, row) => sum + Number(row[key] ?? 0), 0));

/** ค่าใช้จ่ายตามหมวดในช่วงเดือน (v_expense_category_totals) เรียงมาก→น้อย */
export function expenseByCategory(rows, startMonth, endMonth) {
  const totals = new Map();
  for (const row of rows) {
    const month = String(row.month).slice(0, 7);
    if (month < startMonth || month > endMonth) continue;
    const key = `${row.account_code} ${row.category_name}`;
    const current = totals.get(key) ?? {
      name: row.category_name,
      account_code: row.account_code,
      amount: 0,
    };
    current.amount = round2(current.amount + Number(row.amount));
    totals.set(key, current);
  }
  return [...totals.values()].sort((first, second) => second.amount - first.amount);
}

export const METHOD_LABELS = { transfer: 'โอน', cash: 'เงินสด', cheque: 'เช็ค', other: 'อื่น ๆ' };

/** สรุปเงินรับ-จ่ายจริงของเดือน (v_cash_movements) */
export function summarizeCashMovements(movements) {
  const received = movements.filter((row) => row.direction === 'in');
  const paid = movements.filter((row) => row.direction === 'out');
  const byMethod = (rows) =>
    Object.keys(METHOD_LABELS)
      .map((method) => ({
        method,
        label: METHOD_LABELS[method],
        amount: sumBy(
          rows.filter((row) => row.payment_method === method),
          'amount'
        ),
      }))
      .filter((row) => row.amount);
  return {
    receivedAmount: sumBy(received, 'amount'),
    withheldAmount: sumBy(received, 'withholding_amount'),
    paidAmount: sumBy(paid, 'amount'),
    netAmount: round2(sumBy(received, 'amount') - sumBy(paid, 'amount')),
    receivedByMethod: byMethod(received),
    paidByMethod: byMethod(paid),
  };
}

const thaiDate = (value) => {
  if (!value) return '';
  const [year, month, day] = String(value).slice(0, 10).split('-');
  return `${day}/${month}/${Number(year) + 543}`;
};

/** ไฟล์รายงานรับ-จ่ายรายเดือน: ชีตสรุป + รายการเงินรับ + รายการเงินจ่าย */
export function buildCashReportWorkbook(month, movements) {
  const summary = summarizeCashMovements(movements);
  const detail = (direction) => [
    [
      'วันที่',
      'เลขเอกสาร',
      'รหัส',
      direction === 'in' ? 'ลูกค้า' : 'ผู้รับเงิน',
      'ยอดเงิน',
      ...(direction === 'in' ? ['หัก ณ ที่จ่าย'] : []),
      'วิธี',
      'หมายเหตุ',
    ],
    ...movements
      .filter((row) => row.direction === direction)
      .sort((first, second) => String(first.paid_on).localeCompare(String(second.paid_on)))
      .map((row) => [
        thaiDate(row.paid_on),
        row.document_number,
        row.party_code ?? '',
        row.party_name,
        Number(row.amount),
        ...(direction === 'in' ? [Number(row.withholding_amount) || ''] : []),
        METHOD_LABELS[row.payment_method] ?? row.payment_method,
        row.note ?? '',
      ]),
  ];
  return buildXlsx([
    {
      name: 'สรุป',
      rows: [
        [`รายงานรับ-จ่ายเงิน เดือน ${thaiMonthLabel(month)}`],
        [],
        ['เงินรับจากลูกค้า', summary.receivedAmount],
        ['ลูกค้าหัก ณ ที่จ่าย', summary.withheldAmount],
        ['เงินจ่าย Supplier/ค่าใช้จ่าย', summary.paidAmount],
        ['สุทธิ (รับ − จ่าย)', summary.netAmount],
        [],
        ['เงินรับตามวิธี', ''],
        ...summary.receivedByMethod.map((row) => [row.label, row.amount]),
        ['เงินจ่ายตามวิธี', ''],
        ...summary.paidByMethod.map((row) => [row.label, row.amount]),
      ],
      columnWidths: [32, 16],
      boldRows: [1, 6],
    },
    {
      name: 'เงินรับ',
      rows: detail('in'),
      columnWidths: [12, 16, 10, 32, 14, 12, 10, 30],
      boldRows: [1],
    },
    {
      name: 'เงินจ่าย',
      rows: detail('out'),
      columnWidths: [12, 16, 10, 32, 14, 10, 30],
      boldRows: [1],
    },
  ]);
}

/** ไฟล์ยอดยกมา (opening_balance_report) — ลูกหนี้ · เจ้าหนี้ · สต็อก (ผู้บริหารเท่านั้น) */
export function buildOpeningBalanceWorkbook(report) {
  const sheets = [
    {
      name: 'ลูกหนี้',
      rows: [
        [`ลูกหนี้คงค้าง ณ ${thaiDate(report.as_of)}`],
        ['เลขใบวางบิล', 'รหัส', 'ลูกค้า', 'วันวางบิล', 'ครบกำหนด', 'ยอดบิล', 'รับแล้ว', 'คงค้าง'],
        ...report.receivables.map((row) => [
          row.document_number,
          row.contact_code ?? '',
          row.customer_name,
          thaiDate(row.billed_on),
          thaiDate(row.due_date),
          Number(row.total_amount),
          Number(row.settled_amount),
          Number(row.outstanding_amount),
        ]),
        ['รวม', '', '', '', '', '', '', sumBy(report.receivables, 'outstanding_amount')],
      ],
      columnWidths: [16, 10, 32, 12, 12, 14, 14, 14],
      boldRows: [1, 2, report.receivables.length + 3],
    },
    {
      name: 'เจ้าหนี้',
      rows: [
        [`เจ้าหนี้คงค้าง ณ ${thaiDate(report.as_of)}`],
        [
          'เลขเอกสาร',
          'รหัส',
          'Supplier/ผู้รับเงิน',
          'วันที่',
          'ครบกำหนด',
          'ยอดจ่ายจริง',
          'จ่ายแล้ว',
          'คงค้าง',
        ],
        ...report.payables.map((row) => [
          row.document_number,
          row.contact_code ?? '',
          row.supplier_name,
          thaiDate(row.expense_date),
          thaiDate(row.due_date),
          Number(row.net_payable),
          Number(row.paid_amount),
          Number(row.outstanding_amount),
        ]),
        ['รวม', '', '', '', '', '', '', sumBy(report.payables, 'outstanding_amount')],
      ],
      columnWidths: [16, 10, 32, 12, 12, 14, 14, 14],
      boldRows: [1, 2, report.payables.length + 3],
    },
  ];
  if (report.stock_visible && report.stock)
    sheets.push({
      name: 'สต็อก',
      rows: [
        [`สต็อกคงเหลือ ณ ${thaiDate(report.as_of)} (มูลค่าตามต้นทุนของแต่ละ Lot)`],
        ['ชนิด', 'รหัส', 'ชื่อ', 'Lot', 'จำนวน', 'หน่วย', 'ต้นทุน/หน่วย', 'มูลค่า'],
        ...report.stock.map((row) => [
          row.lot_kind === 'fg' ? 'สินค้าสำเร็จรูป' : 'วัตถุดิบ/บรรจุภัณฑ์',
          row.item_code,
          row.item_name ?? '',
          row.lot_number,
          Number(row.quantity),
          row.unit,
          row.unit_cost === null ? 'ไม่มีต้นทุน' : Number(row.unit_cost),
          row.value === null ? '' : Number(row.value),
        ]),
        ['รวม', '', '', '', '', '', '', sumBy(report.stock, 'value')],
      ],
      columnWidths: [18, 12, 30, 20, 12, 8, 14, 14],
      boldRows: [1, 2, report.stock.length + 3],
    });
  return buildXlsx(sheets);
}

/**
 * ไฟล์ Dashboard: ชีตสรุป + ชีตข้อมูลแต่ละกราฟ + ชีต "กราฟ" (รูป PNG)
 * @param {{ periodLabel: string, months, customers, receivables, payables, expenses, margins: object[]|null,
 *           charts: { bytes: Uint8Array, width: number, height: number, name: string }[] }} data
 */
export function buildDashboardWorkbook(data) {
  let chartRow = 1;
  const images = data.charts.map((chart) => {
    const image = { ...chart, column: 0, row: chartRow };
    chartRow += Math.ceil(chart.height / 20) + 2;
    return image;
  });
  const sheets = [
    {
      name: 'สรุป',
      rows: [
        [`Dashboard การเงิน ${data.periodLabel}`],
        [],
        ['ยอดขาย (ก่อน VAT) ในช่วง', sumBy(data.months, 'amount')],
        ['ลูกหนี้คงค้าง', sumBy(data.receivables, 'outstanding_amount')],
        ['เจ้าหนี้คงค้าง', sumBy(data.payables, 'outstanding_amount')],
        ['ค่าใช้จ่าย (ก่อน VAT) ในช่วง', sumBy(data.expenses, 'amount')],
        ...(data.margins ? [['กำไรขั้นต้น (ผู้บริหาร)', sumBy(data.margins, 'gross_profit')]] : []),
      ],
      columnWidths: [34, 18],
      boldRows: [1],
    },
    {
      name: 'ยอดขายรายเดือน',
      rows: [
        ['เดือน', 'ยอดขายก่อน VAT', 'จำนวนใบวางบิล'],
        ...data.months.map((row) => [thaiMonthLabel(row.month), row.amount, row.count]),
      ],
      columnWidths: [14, 18, 16],
      boldRows: [1],
    },
    {
      name: 'ยอดขายตามลูกค้า',
      rows: [['ลูกค้า', 'ยอดขายก่อน VAT'], ...data.customers.map((row) => [row.name, row.amount])],
      columnWidths: [36, 18],
      boldRows: [1],
    },
    {
      name: 'ลูกหนี้',
      rows: [
        ['ลูกค้า', 'ใบ', ...AGING_BUCKETS.map((bucket) => bucket.label), 'รวมค้างรับ'],
        ...data.receivables.map((row) => [
          row.name,
          row.document_count,
          ...AGING_BUCKETS.map((bucket) => row[bucket.key]),
          row.outstanding_amount,
        ]),
      ],
      columnWidths: [32, 6, 14, 14, 14, 14, 14, 14],
      boldRows: [1],
    },
    {
      name: 'เจ้าหนี้',
      rows: [
        ['Supplier', 'ใบ', ...AGING_BUCKETS.map((bucket) => bucket.label), 'รวมค้างจ่าย'],
        ...data.payables.map((row) => [
          row.supplier_name,
          Number(row.document_count),
          ...[
            'not_due_amount',
            'overdue_1_30',
            'overdue_31_60',
            'overdue_61_90',
            'overdue_over_90',
          ].map((key) => Number(row[key] ?? 0)),
          Number(row.outstanding_amount),
        ]),
      ],
      columnWidths: [32, 6, 14, 14, 14, 14, 14, 14],
      boldRows: [1],
    },
    {
      name: 'ค่าใช้จ่ายตามหมวด',
      rows: [
        ['หมวด', 'ผังบัญชี', 'ยอดก่อน VAT'],
        ...data.expenses.map((row) => [row.name, row.account_code, row.amount]),
      ],
      columnWidths: [30, 12, 16],
      boldRows: [1],
    },
  ];
  if (data.margins)
    sheets.push({
      name: 'ต้นทุนจริง vs ราคาขาย',
      rows: [
        [
          'รหัส',
          'สินค้า',
          'จำนวนขาย',
          'ยอดขาย',
          'ราคาเฉลี่ย/หน่วย',
          'ต้นทุนจริง/หน่วย',
          'ต้นทุนรวม',
          'กำไรขั้นต้น',
          '% กำไร',
          'หน่วยที่ไม่มีต้นทุน',
        ],
        ...data.margins.map((row) => [
          row.sku_code,
          row.sku_name,
          Number(row.units_sold),
          Number(row.sales_amount),
          Number(row.average_price),
          row.cost_per_unit === null ? '' : Number(row.cost_per_unit),
          Number(row.cost_amount),
          Number(row.gross_profit),
          row.margin_percent === null ? '' : Number(row.margin_percent),
          Number(row.units_without_cost),
        ]),
      ],
      columnWidths: [10, 28, 12, 14, 14, 14, 14, 14, 10, 14],
      boldRows: [1],
    });
  sheets.push({
    name: 'กราฟ',
    rows: [[`กราฟ Dashboard การเงิน ${data.periodLabel}`]],
    boldRows: [1],
    images,
  });
  return buildXlsx(sheets);
}

/**
 * เตือนปิดเดือน: เดือนที่แล้วยังไม่ปิด → การ์ด (ตั้งแต่วันที่ 1 ของเดือนถัดไป)
 * ตัวอย่าง: วันนี้ 2026-12-01 · ยังไม่มีงวด 2026-11 → '2026-11'
 */
export function monthToClose(periods, todayKey) {
  const target = previousMonth(todayKey.slice(0, 7));
  const period = periods.find((row) => String(row.period_month).slice(0, 7) === target);
  return period?.status === 'closed' ? null : target;
}
