/**
 * Dashboard การเงิน — เฟส 3.5 ชุด C
 * route: #/finance/dashboard (ผู้บริหาร + การเงิน)
 * แสดง: ยอดขายต่อเดือน · ยอดขายตามลูกค้า · ลูกหนี้ + อายุหนี้ · เจ้าหนี้ + อายุหนี้ · ค่าใช้จ่ายตามหมวด
 *       · ต้นทุนจริง vs ราคาขาย + กำไรขั้นต้น (ผู้บริหารเท่านั้น — ฐานข้อมูลบังคับ)
 * ส่งออก: Excel (ชีตข้อมูล + ชีตกราฟ) · PDF = พิมพ์หน้านี้เป็น A4 1-2 หน้า (เลือก "บันทึกเป็น PDF")
 * กติกาสำคัญ: ยอดขาย/ค่าใช้จ่ายเป็นยอดก่อน VAT · ลูกหนี้/เจ้าหนี้เป็นยอดคงค้าง ณ วันนี้
 */
import { chartPng, barList } from '../../shared/ui/bar-chart.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatNumber } from '../../shared/utils/thai-format.js';
import { downloadBytes } from '../../shared/utils/xlsx-writer.js';
import { renderDashboardCharts } from '../accounting/month-package.js';
import { loadDashboard } from './finance-data.js';
import {
  AGING_BUCKETS,
  buildDashboardWorkbook,
  sumBy,
  thaiMonthLabel,
} from './finance-dashboard-helpers.js';

const RANGES = [
  { count: 1, label: '1 เดือน' },
  { count: 3, label: '3 เดือน' },
  { count: 6, label: '6 เดือน' },
  { count: 12, label: '12 เดือน' },
];
const PAYABLE_KEYS = [
  'not_due_amount',
  'overdue_1_30',
  'overdue_31_60',
  'overdue_61_90',
  'overdue_over_90',
];
const money = (value) => formatMoney(value);
const section = (title, children) =>
  element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: title }),
    ...children,
  ]);
const stat = (label, value, color) =>
  element('div', { className: 'stat-tile' }, [
    element('span', { className: 'stat-label', text: label }),
    element('span', {
      className: 'stat-value',
      text: value,
      style: { 'font-size': '17px', ...(color ? { color } : {}) },
    }),
  ]);
/** ตารางข้อมูลคู่กราฟ (อ่านค่าละเอียด/ผู้ใช้ที่ไม่ดูสี) */
const table = (headers, rows) =>
  element('div', { style: { 'overflow-x': 'auto' } }, [
    element('table', { className: 'a4-table' }, [
      element('thead', {}, [
        element(
          'tr',
          {},
          headers.map((header, index) =>
            element('th', { className: index ? 'num' : '', text: header })
          )
        ),
      ]),
      element(
        'tbody',
        {},
        rows.map((row) =>
          element(
            'tr',
            {},
            row.map((cell, index) => element('td', { className: index ? 'num' : '', text: cell }))
          )
        )
      ),
    ]),
  ]);

export async function renderFinanceDashboardPage(container, { month, range }, context) {
  const { dataService } = context;
  const isExecutive = context.sessionStore.getState().profile.positionCode === 'executive';
  const currentMonth = new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 7);
  const endMonth = /^\d{4}-\d{2}$/.test(month ?? '') ? month : currentMonth;
  const monthCount = RANGES.some((item) => item.count === Number(range)) ? Number(range) : 6;
  const go = (nextMonth, nextRange) => {
    window.location.hash = `#/finance/dashboard/${nextMonth}/${nextRange}`;
  };
  const data = await loadDashboard(dataService, {
    endMonth,
    monthCount,
    includeMargins: isExecutive,
  });
  const message = createMessage();
  if (data.errorMessage) message.showError(data.errorMessage);

  const monthInput = element('input', { attributes: { type: 'month', 'aria-label': 'ถึงเดือน' } });
  monthInput.value = endMonth;
  monthInput.addEventListener('change', () => monthInput.value && go(monthInput.value, monthCount));
  const rangeButtons = RANGES.map((item) => {
    const button = element('button', {
      className: 'chip-choice',
      text: item.label,
      attributes: { type: 'button', 'aria-pressed': String(item.count === monthCount) },
    });
    button.addEventListener('click', () => go(endMonth, item.count));
    return button;
  });

  const receivableTotal = sumBy(data.receivables, 'outstanding_amount');
  const payableTotal = sumBy(data.payables, 'outstanding_amount');
  const stats = element('div', { className: 'stat-grid' }, [
    stat('ยอดขาย (ก่อน VAT)', money(sumBy(data.months, 'amount'))),
    stat('ลูกหนี้คงค้าง', money(receivableTotal)),
    stat('เจ้าหนี้คงค้าง', money(payableTotal)),
    stat('ค่าใช้จ่าย (ก่อน VAT)', money(sumBy(data.expenses, 'amount'))),
    data.margins
      ? stat('กำไรขั้นต้น', money(sumBy(data.margins, 'gross_profit')), 'var(--color-teal)')
      : null,
  ]);

  const agingTotals = (rows, keys) =>
    AGING_BUCKETS.map((bucket, index) => ({
      label: bucket.label,
      value: sumBy(rows, keys[index]),
    }));

  const sections = [
    section(`ยอดขายต่อเดือน (ก่อน VAT) · ${data.periodLabel}`, [
      barList({
        rows: data.months.map((row) => ({ label: thaiMonthLabel(row.month), value: row.amount })),
        format: money,
        ariaLabel: 'ยอดขายต่อเดือน',
        emptyText: 'ยังไม่มียอดขายในช่วงนี้',
      }),
    ]),
    section('ยอดขายตามลูกค้า (ก่อน VAT)', [
      barList({
        rows: data.customers.map((row) => ({ label: row.name, value: row.amount })),
        format: money,
        ariaLabel: 'ยอดขายตามลูกค้า',
        emptyText: 'ยังไม่มียอดขายในช่วงนี้',
      }),
    ]),
    section(`ลูกหนี้คงค้าง ${money(receivableTotal)} บาท · อายุหนี้`, [
      barList({
        rows: agingTotals(
          data.receivables,
          AGING_BUCKETS.map((bucket) => bucket.key)
        ),
        format: money,
        ariaLabel: 'อายุลูกหนี้',
        emptyText: 'ไม่มีลูกหนี้คงค้าง',
      }),
      data.receivables.length
        ? table(
            ['ลูกค้า', 'ใบ', 'ยังไม่ถึง', 'เกินกำหนด', 'รวม'],
            data.receivables.map((row) => [
              row.name,
              String(row.document_count),
              money(row.not_due),
              money(row.outstanding_amount - row.not_due),
              money(row.outstanding_amount),
            ])
          )
        : null,
    ]),
    section(`เจ้าหนี้คงค้าง ${money(payableTotal)} บาท · อายุหนี้`, [
      barList({
        rows: agingTotals(data.payables, PAYABLE_KEYS),
        format: money,
        ariaLabel: 'อายุเจ้าหนี้',
        emptyText: 'ไม่มีเจ้าหนี้คงค้าง',
      }),
      data.payables.length
        ? table(
            ['Supplier', 'ใบ', 'ยังไม่ถึง', 'เกินกำหนด', 'รวม'],
            data.payables.map((row) => [
              row.supplier_name,
              String(row.document_count),
              money(row.not_due_amount ?? 0),
              money(Number(row.outstanding_amount) - Number(row.not_due_amount ?? 0)),
              money(row.outstanding_amount),
            ])
          )
        : null,
    ]),
    section('ค่าใช้จ่ายตามหมวด (ก่อน VAT)', [
      barList({
        rows: data.expenses.map((row) => ({
          label: `${row.name} (${row.account_code})`,
          value: row.amount,
        })),
        format: money,
        ariaLabel: 'ค่าใช้จ่ายตามหมวด',
        emptyText: 'ยังไม่มีค่าใช้จ่ายในช่วงนี้',
      }),
    ]),
    data.margins
      ? section('ต้นทุนจริง vs ราคาขาย · กำไรขั้นต้น (ผู้บริหาร)', [
          data.margins.length
            ? table(
                ['สินค้า', 'ขาย (หน่วย)', 'ราคาเฉลี่ย', 'ต้นทุนจริง', 'กำไรขั้นต้น', '%'],
                data.margins.map((row) => [
                  `${row.sku_code} ${row.sku_name}`,
                  formatNumber(row.units_sold, 0),
                  formatNumber(row.average_price, 4),
                  row.cost_per_unit === null ? 'ไม่มีต้นทุน' : formatNumber(row.cost_per_unit, 4),
                  money(row.gross_profit),
                  row.margin_percent === null ? '-' : `${formatNumber(row.margin_percent, 1)}%`,
                ])
              )
            : element('div', { className: 'muted', text: 'ยังไม่มียอดขายในช่วงนี้' }),
          element('div', {
            className: 'muted',
            text: 'ต้นทุนจริง = ต้นทุน Batch ของใบสั่งผลิตที่ผลิต Lot ที่ส่ง ÷ จำนวนที่ผลิตได้ (ยังไม่รวมค่าแรง/โสหุ้ย) · หน่วยที่ไม่มีต้นทุนไม่นับในกำไร',
          }),
        ])
      : null,
  ];

  const excelButton = element('button', {
    className: 'button is-compact',
    text: 'Excel',
    attributes: { type: 'button' },
  });
  excelButton.addEventListener('click', async () => {
    setBusy(excelButton, true, 'กำลังสร้าง…');
    try {
      const charts = await renderDashboardCharts(data, chartPng);
      downloadBytes(
        `Dashboard-${endMonth}-${monthCount}m.xlsx`,
        buildDashboardWorkbook({ ...data, charts })
      );
    } catch (error) {
      message.showError(`สร้างไฟล์ไม่สำเร็จ: ${error.message}`);
    }
    setBusy(excelButton, false);
  });
  const printButton = element('button', {
    className: 'button is-compact',
    text: 'PDF/พิมพ์',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());

  container.append(
    subHeader({
      title: 'Dashboard การเงิน',
      eyebrow: `บัญชีโรงงาน · ${data.periodLabel}`,
      backHref: '#/accounting',
      actions: [excelButton, printButton],
    }),
    pageBody([
      element('div', { className: 'card no-print' }, [
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: 'ถึงเดือน' }),
          monthInput,
        ]),
        element('div', { className: 'chip-choices' }, rangeButtons),
      ]),
      element('div', { className: 'print-only', text: `Dashboard การเงิน ${data.periodLabel}` }),
      element('div', { className: 'dashboard-print list' }, [stats, ...sections]),
      data.customers.length || data.receivables.length || data.payables.length
        ? null
        : emptyState('ยังไม่มีข้อมูลการเงิน'),
      element('div', {
        className: 'muted',
        text: 'PDF: กด "PDF/พิมพ์" แล้วเลือกปลายทาง "บันทึกเป็น PDF" (A4 1-2 หน้า)',
      }),
      message.element,
    ])
  );
}
