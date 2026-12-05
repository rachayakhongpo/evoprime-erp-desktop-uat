/**
 * หน้ารายงาน (เฟส 4 PR #24 · Blueprint 4.13 "รายงานตามช่วง + Excel")
 * route: #/reports · #/reports/:kind (production | delivery | stock | usage | qc)
 * รายงาน: ผลิตต่อเดือน (Batch/Yield/ของเสีย) · ส่งตรงเวลาต่อลูกค้า · สต็อกเคลื่อนไหว · ใช้สารจริง vs สูตร · QC ไม่ผ่านตามสาเหตุ
 * ทุกรายงาน: เลือกช่วงวันที่ (ค่าเริ่มต้น ต้นเดือน – วันนี้) + ส่งออก Excel (ชีตสรุป + รายละเอียด)
 * ตารางที่ใช้: report_production_batches · report_waste · report_deliveries · v_stock_movement_report
 *              · report_material_usage · report_qc_failures (security invoker — เห็นตามสิทธิ์ ชื่อสารเฉพาะผู้เห็นชื่อ)
 */
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { downloadBytes } from '../../shared/utils/xlsx-writer.js';
import {
  buildReportWorkbook,
  defaultRange,
  MOVEMENT_LABELS,
  summarizeMovements,
  summarizeOnTime,
  summarizeProduction,
  summarizeQcCauses,
  summarizeUsage,
} from './report-helpers.js';

export const REPORTS = [
  { key: 'production', label: 'ผลิต/Yield' },
  { key: 'delivery', label: 'ส่งตรงเวลา' },
  { key: 'stock', label: 'สต็อกเคลื่อนไหว' },
  { key: 'usage', label: 'ใช้สารจริง vs สูตร' },
  { key: 'qc', label: 'QC ไม่ผ่าน' },
];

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
        rows.map((cells) =>
          element(
            'tr',
            {},
            cells.map((cell, index) =>
              element('td', { className: index ? 'num' : '' }, [
                cell instanceof Node ? cell : document.createTextNode(cell ?? '-'),
              ])
            )
          )
        )
      ),
    ]),
  ]);

/** โหลดข้อมูลของรายงาน */
async function loadReport(dataService, kind, range) {
  const args = { period_start: range.start, period_end: range.end };
  if (kind === 'production') {
    const [batches, waste] = await Promise.all([
      dataService.rpc('report_production_batches', args),
      dataService.rpc('report_waste', args),
    ]);
    return {
      errorMessage: batches.errorMessage ?? waste.errorMessage,
      batches: batches.data ?? [],
      waste: waste.data ?? [],
    };
  }
  if (kind === 'delivery') {
    const result = await dataService.rpc('report_deliveries', args);
    return { errorMessage: result.errorMessage, deliveries: result.data ?? [] };
  }
  if (kind === 'stock') {
    const result = await dataService.list('v_stock_movement_report', {
      filters: [
        ['created_at', 'gte', `${range.start}T00:00:00+07:00`],
        ['created_at', 'lte', `${range.end}T23:59:59+07:00`],
      ],
      order: [['created_at', true]],
      limit: 5000,
    });
    return { errorMessage: result.errorMessage, movements: result.data ?? [] };
  }
  if (kind === 'usage') {
    // เกณฑ์เตือนตั้งค่าได้ (ตั้งค่า → คลัง · ค่าเริ่มต้น 2%)
    const [result, settings] = await Promise.all([
      dataService.rpc('report_material_usage', args),
      dataService.list('inventory_settings', { select: 'usage_variance_alert_percent', limit: 1 }),
    ]);
    return {
      errorMessage: result.errorMessage,
      usage: result.data ?? [],
      usageAlertPercent: Number(settings.data?.[0]?.usage_variance_alert_percent ?? 2),
    };
  }
  const result = await dataService.rpc('report_qc_failures', args);
  return { errorMessage: result.errorMessage, failures: result.data ?? [] };
}

/** สรุปบนหน้าจอ (Excel มีรายละเอียดครบ) */
function renderSummary(kind, data) {
  if (kind === 'production') {
    const months = summarizeProduction(data.batches);
    if (!months.length) return [emptyState('ไม่มี Batch ที่ปิดในช่วงนี้')];
    return [
      table(
        ['เดือน', 'Batch', 'เป้า', 'ผลิตได้', 'Yield', 'ของเสีย'],
        months.map((row) => [
          row.month,
          String(row.batch_count),
          formatNumber(row.target_units, 0),
          formatNumber(row.produced_units, 0),
          row.yield_percent === null ? '-' : `${formatNumber(row.yield_percent)}%`,
          String(row.waste_lines),
        ])
      ),
      data.waste.length
        ? element('div', {
            className: 'muted',
            text: `ของเสีย ${data.waste.length} กลุ่ม (ชนิด/สาเหตุ/รหัส) — ดูใน Excel ชีต "ของเสีย"`,
          })
        : null,
    ];
  }
  if (kind === 'delivery') {
    const customers = summarizeOnTime(data.deliveries);
    if (!customers.length) return [emptyState('ไม่มีใบส่งของที่ออกรถในช่วงนี้')];
    return [
      table(
        ['ลูกค้า', 'ออกรถ', 'ตรงเวลา', 'ช้า', '% ตรงเวลา', 'ช้าเฉลี่ย'],
        customers.map((row) => [
          row.customer_name,
          String(row.delivered),
          String(row.on_time),
          String(row.late),
          statusChip(
            `${formatNumber(row.on_time_percent, 1)}%`,
            row.on_time_percent >= 95 ? 'teal' : row.on_time_percent >= 80 ? 'gold' : 'red'
          ),
          row.late ? `${formatNumber(row.average_late_days, 1)} วัน` : '-',
        ])
      ),
      element('div', {
        className: 'muted',
        text: 'ตรงเวลา = ออกรถไม่เกินวันที่ลูกค้าขอใน PO (ไม่มี = วันที่วางแผนส่งในใบส่งของ)',
      }),
    ];
  }
  if (kind === 'stock') {
    const items = summarizeMovements(data.movements);
    if (!items.length) return [emptyState('ไม่มีการเคลื่อนไหวในช่วงนี้')];
    const types = Object.keys(MOVEMENT_LABELS).filter((type) =>
      items.some((row) => row.by_type[type])
    );
    return [
      element('div', {
        className: 'muted',
        text: `${data.movements.length} รายการเคลื่อนไหว · ${items.length} รายการสินค้า/สาร`,
      }),
      table(
        ['รหัส', ...types.map((type) => MOVEMENT_LABELS[type])],
        items.map((row) => [
          `${row.item_code}${row.item_name ? ` ${row.item_name}` : ''} (${row.unit})`,
          ...types.map((type) => (row.by_type[type] ? formatNumber(row.by_type[type], 4) : '-')),
        ])
      ),
    ];
  }
  if (kind === 'usage') {
    const materials = summarizeUsage(data.usage, data.usageAlertPercent);
    if (!materials.length) return [emptyState('ไม่มี Batch ที่ปิดในช่วงนี้')];
    return [
      table(
        ['สาร', 'Batch', 'ตามสูตร', 'ใช้จริง', 'ต่าง %'],
        materials.map((row) => [
          `${row.material_code}${row.material_name ? ` ${row.material_name}` : ''}`,
          String(row.batches),
          `${formatNumber(row.target_quantity, 4)} ${row.unit}`,
          `${formatNumber(row.actual_quantity, 4)} ${row.unit}`,
          row.difference_percent === null
            ? '-'
            : statusChip(
                `${row.difference_percent > 0 ? '+' : ''}${formatNumber(row.difference_percent)}%`,
                row.needs_review ? 'red' : 'teal'
              ),
        ])
      ),
      element('div', {
        className: 'muted',
        text: `ตามสูตร = สูตร × จำนวน Batch จากใบชั่ง · ต่างเกิน ±${formatNumber(data.usageAlertPercent)}% ขึ้นสีแดง (ตั้งค่า → คลัง)`,
      }),
    ];
  }
  const causes = summarizeQcCauses(data.failures);
  if (!causes.length) return [emptyState('ไม่มี QC ไม่ผ่านในช่วงนี้')];
  return [
    element('div', { className: 'muted', text: `QC ไม่ผ่าน ${data.failures.length} ครั้ง` }),
    table(
      ['สาเหตุ (หัวข้อที่ไม่ผ่าน)', 'ครั้ง'],
      causes.map((row) => [row.cause, String(row.count)])
    ),
  ];
}

export async function renderReportsPage(container, { kind: initialKind }, context) {
  const { dataService } = context;
  const kind = REPORTS.some((report) => report.key === initialKind) ? initialKind : 'production';
  const todayKey = new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
  const range = defaultRange(todayKey);
  const message = createMessage();
  const startInput = element('input', { attributes: { type: 'date', 'aria-label': 'ตั้งแต่' } });
  const endInput = element('input', { attributes: { type: 'date', 'aria-label': 'ถึง' } });
  startInput.value = range.start;
  endInput.value = range.end;
  const body = element('div', { className: 'list' });
  let data = null;

  const excelButton = element('button', {
    className: 'button',
    text: 'ส่งออก Excel',
    attributes: { type: 'button' },
  });
  excelButton.addEventListener('click', () => {
    if (!data) return;
    downloadBytes(
      `Report-${kind}-${startInput.value}-${endInput.value}.xlsx`,
      buildReportWorkbook(kind, data, { start: startInput.value, end: endInput.value })
    );
  });
  const load = async () => {
    if (!startInput.value || !endInput.value || startInput.value > endInput.value)
      return message.showError('เลือกช่วงวันที่ให้ถูก (ตั้งแต่ ≤ ถึง)');
    replaceChildren(body, [element('div', { className: 'muted', text: 'กำลังโหลด…' })]);
    setBusy(excelButton, true, 'กำลังโหลด…');
    data = await loadReport(dataService, kind, { start: startInput.value, end: endInput.value });
    setBusy(excelButton, false);
    if (data.errorMessage) {
      const errorMessage = data.errorMessage;
      data = null;
      return replaceChildren(body, [emptyState(errorMessage)]);
    }
    replaceChildren(body, renderSummary(kind, data));
  };
  startInput.addEventListener('change', load);
  endInput.addEventListener('change', load);

  container.append(
    subHeader({
      title: 'รายงาน',
      eyebrow: REPORTS.find((report) => report.key === kind).label,
      backHref: '#/',
      below: [
        element(
          'div',
          { className: 'chip-scroll segmented' },
          REPORTS.map((report) =>
            element('a', {
              text: report.label,
              attributes: {
                href: `#/reports/${report.key}`,
                role: 'button',
                'aria-pressed': String(report.key === kind),
              },
            })
          )
        ),
      ],
    }),
    pageBody([
      element('section', { className: 'card', style: { gap: '8px' } }, [
        element('div', { className: 'field-grid' }, [
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'ตั้งแต่' }),
            startInput,
          ]),
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'ถึง' }),
            endInput,
          ]),
        ]),
        excelButton,
      ]),
      element('section', { className: 'card' }, [body]),
      message.element,
    ])
  );
  await load();
}
