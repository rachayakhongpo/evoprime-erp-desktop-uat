/**
 * รายงานการเงิน — เฟส 3.5 ชุด C
 * route: #/finance/reports (ผู้บริหาร + การเงิน)
 * 1) รายงานรับ-จ่ายรายเดือน: เงินรับจากลูกค้า (ตามงวดรับเงิน) · เงินจ่าย Supplier/ค่าใช้จ่าย (ตามงวดจ่าย) · แยกตามวิธี
 * 2) รายงานยอดยกมา ณ วันที่: ลูกหนี้คงค้าง · เจ้าหนี้คงค้าง · สต็อกคงเหลือ + มูลค่า (มูลค่า = ต้นทุน → ผู้บริหารเท่านั้น)
 *    ให้สำนักงานบัญชีคีย์ยอดยกมาเอง (ไม่ส่งออกแม่แบบ JV — docs/flowaccount/README.md)
 * ตารางที่ใช้: v_cash_movements · opening_balance_report()
 */
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { createMessage } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { downloadBytes } from '../../shared/utils/xlsx-writer.js';
import { monthRange } from './expense-helpers.js';
import {
  buildCashReportWorkbook,
  buildOpeningBalanceWorkbook,
  METHOD_LABELS,
  sumBy,
  summarizeCashMovements,
  thaiMonthLabel,
} from './finance-dashboard-helpers.js';

const today = () => new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
const section = (title, children) =>
  element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: title }),
    ...children,
  ]);
const line = (left, right, strong = false) =>
  element(
    'div',
    {
      className: 'card-row',
      style: { 'font-size': '14px', ...(strong ? { 'font-weight': '700' } : {}) },
    },
    [element('span', { text: left }), element('span', { text: right })]
  );

export async function renderFinanceReportsPage(container, _params, context) {
  const { dataService } = context;
  const message = createMessage();

  // ---------------- 1) รับ-จ่ายรายเดือน ----------------
  const monthInput = element('input', { attributes: { type: 'month', 'aria-label': 'เดือน' } });
  monthInput.value = today().slice(0, 7);
  const cashBody = element('div', { className: 'list' });
  let movements = [];
  const cashButton = element('button', {
    className: 'button',
    text: 'ดาวน์โหลด Excel รับ-จ่าย',
    attributes: { type: 'button' },
  });
  cashButton.addEventListener('click', () =>
    downloadBytes(
      `Report-Cash-${monthInput.value}.xlsx`,
      buildCashReportWorkbook(monthInput.value, movements)
    )
  );
  const loadCash = async () => {
    const { start, end } = monthRange(monthInput.value || today().slice(0, 7));
    const result = await dataService.list('v_cash_movements', {
      filters: [
        ['paid_on', 'gte', start],
        ['paid_on', 'lte', end],
      ],
      order: [['paid_on', true]],
    });
    if (!result.ok) return replaceChildren(cashBody, [emptyState(result.errorMessage)]);
    movements = result.data ?? [];
    const summary = summarizeCashMovements(movements);
    const rowsOf = (direction) =>
      movements
        .filter((row) => row.direction === direction)
        .map((row) =>
          element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
            element('span', {
              text: `${formatThaiShortDate(row.paid_on)} · ${row.document_number} · ${row.party_name}`,
            }),
            element('span', {
              text: `${formatMoney(row.amount)} ${METHOD_LABELS[row.payment_method] ?? ''}`,
            }),
          ])
        );
    replaceChildren(cashBody, [
      line('เงินรับจากลูกค้า', formatMoney(summary.receivedAmount)),
      summary.withheldAmount
        ? line('ลูกค้าหัก ณ ที่จ่าย', formatMoney(summary.withheldAmount))
        : null,
      line('เงินจ่าย Supplier/ค่าใช้จ่าย', formatMoney(summary.paidAmount)),
      line('สุทธิ (รับ − จ่าย)', formatMoney(summary.netAmount), true),
      element('details', {}, [
        element('summary', { text: `รายการเงินรับ (${rowsOf('in').length})` }),
        ...rowsOf('in'),
      ]),
      element('details', {}, [
        element('summary', { text: `รายการเงินจ่าย (${rowsOf('out').length})` }),
        ...rowsOf('out'),
      ]),
    ]);
  };
  monthInput.addEventListener('change', loadCash);

  // ---------------- 2) ยอดยกมา ----------------
  const asOfInput = element('input', { attributes: { type: 'date', 'aria-label': 'ณ วันที่' } });
  asOfInput.value = today();
  const openingBody = element('div', { className: 'list' });
  let report = null;
  const openingButton = element('button', {
    className: 'button',
    text: 'ดาวน์โหลด Excel ยอดยกมา',
    attributes: { type: 'button' },
  });
  openingButton.addEventListener('click', () => {
    if (report)
      downloadBytes(`Report-Balance-${report.as_of}.xlsx`, buildOpeningBalanceWorkbook(report));
  });
  const loadOpening = async () => {
    const result = await dataService.rpc('opening_balance_report', {
      as_of: asOfInput.value || today(),
    });
    if (!result.ok) return replaceChildren(openingBody, [emptyState(result.errorMessage)]);
    report = result.data;
    replaceChildren(openingBody, [
      line(
        `ลูกหนี้คงค้าง (${report.receivables.length} ใบ)`,
        formatMoney(sumBy(report.receivables, 'outstanding_amount'))
      ),
      line(
        `เจ้าหนี้คงค้าง (${report.payables.length} ใบ)`,
        formatMoney(sumBy(report.payables, 'outstanding_amount'))
      ),
      report.stock_visible
        ? line(
            `สต็อกคงเหลือ (${report.stock?.length ?? 0} Lot) มูลค่าตามต้นทุน`,
            formatMoney(sumBy(report.stock ?? [], 'value'))
          )
        : element('div', { className: 'muted', text: 'มูลค่าสต็อก (ต้นทุน) ดูได้เฉพาะผู้บริหาร' }),
      report.stock_visible && (report.stock ?? []).some((row) => row.unit_cost === null)
        ? element('div', {
            className: 'callout tone-gold',
            text: `${report.stock.filter((row) => row.unit_cost === null).length} Lot ยังไม่มีต้นทุน (ไม่นับในมูลค่า)`,
          })
        : null,
      element('details', {}, [
        element('summary', { text: 'ลูกหนี้รายใบ' }),
        ...report.receivables.map((row) =>
          line(`${row.document_number} · ${row.customer_name}`, formatMoney(row.outstanding_amount))
        ),
      ]),
      element('details', {}, [
        element('summary', { text: 'เจ้าหนี้รายใบ' }),
        ...report.payables.map((row) =>
          line(`${row.document_number} · ${row.supplier_name}`, formatMoney(row.outstanding_amount))
        ),
      ]),
      report.stock_visible
        ? element('details', {}, [
            element('summary', { text: 'สต็อกราย Lot' }),
            ...(report.stock ?? []).map((row) =>
              line(
                `${row.item_code} ${row.item_name ?? ''} · ${row.lot_number} · ${formatNumber(row.quantity, 4)} ${row.unit}`,
                row.value === null ? 'ไม่มีต้นทุน' : formatMoney(row.value)
              )
            ),
          ])
        : null,
    ]);
  };
  asOfInput.addEventListener('change', loadOpening);

  container.append(
    subHeader({ title: 'รายงานการเงิน', eyebrow: 'บัญชีโรงงาน', backHref: '#/accounting' }),
    pageBody([
      section('รายงานรับ-จ่ายรายเดือน', [
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: 'เดือน' }),
          monthInput,
        ]),
        cashBody,
        cashButton,
      ]),
      section('รายงานยอดยกมา (ให้สำนักงานบัญชีคีย์เอง)', [
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: 'ณ สิ้นวันที่' }),
          asOfInput,
        ]),
        openingBody,
        openingButton,
      ]),
      element('div', {
        className: 'muted',
        text: `เดือนที่ปิดแล้วมีไฟล์รายงานในชุดปิดเดือนด้วย · เดือนนี้ ${thaiMonthLabel(today().slice(0, 7))}`,
      }),
      message.element,
    ])
  );
  await Promise.all([loadCash(), loadOpening()]);
}
