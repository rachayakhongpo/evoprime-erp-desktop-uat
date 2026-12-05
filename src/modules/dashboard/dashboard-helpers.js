/**
 * ตัวช่วยของหน้า Dashboard (ไม่แตะหน้าจอ/ฐานข้อมูล → เทสต์ได้)
 * ทำอะไร: คำนวณช่วงวันที่ (วันนี้ / 7 วัน / เดือนนี้ / กำหนดเอง) · แปลงผลจากฐานข้อมูลเป็นแถวกราฟ · สร้างไฟล์ Excel
 */
import { buildXlsx } from '../../shared/utils/xlsx-writer.js';
import { DEPARTMENTS, formatValue } from './dashboard-definitions.js';

export const RANGE_OPTIONS = Object.freeze([
  { key: 'today', label: 'วันนี้' },
  { key: '7d', label: '7 วัน' },
  { key: 'month', label: 'เดือนนี้' },
  { key: 'custom', label: 'กำหนดเอง' },
]);

/** วันที่ไทยวันนี้ 'YYYY-MM-DD' (UTC+7) */
export const thaiTodayKey = (now = new Date()) =>
  new Date(now.getTime() + 7 * 36e5).toISOString().slice(0, 10);

const addDays = (dateKey, days) => {
  const date = new Date(`${dateKey}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
};

const isDateKey = (value) => /^\d{4}-\d{2}-\d{2}$/.test(String(value ?? ''));

/**
 * ช่วงวันที่ของตัวเลือก (รวมวันเริ่ม-วันจบ)
 * ตัวอย่าง (วันนี้ 2026-12-02):
 *   today → 02-02 · 7d → 2026-11-26 ถึง 12-02 · month → 2026-12-01 ถึง 12-02
 *   custom {start: '2026-11-01', end: '2026-11-30'} → ตามที่เลือก (กลับด้าน = สลับให้ · ไม่ครบ = 7 วัน)
 * @returns {{ start: string, end: string }}
 */
export function dateRangeFor(rangeKey, todayKey, custom = {}) {
  if (rangeKey === 'today') return { start: todayKey, end: todayKey };
  if (rangeKey === 'month') return { start: `${todayKey.slice(0, 8)}01`, end: todayKey };
  if (rangeKey === 'custom' && isDateKey(custom.start) && isDateKey(custom.end)) {
    return custom.start <= custom.end
      ? { start: custom.start, end: custom.end }
      : { start: custom.end, end: custom.start };
  }
  return { start: addDays(todayKey, -6), end: todayKey };
}

/** จำนวนวันในช่วง · ตัวอย่าง: 2026-11-26 ถึง 2026-12-02 → 7 */
export const dayCount = ({ start, end }) =>
  Math.round((new Date(`${end}T00:00:00Z`) - new Date(`${start}T00:00:00Z`)) / 864e5) + 1;

/** ป้ายช่วงวันที่ · ตัวอย่าง: {2026-12-02, 2026-12-02} → "2/12/2569" · ช่วง → "26/11/2569 – 2/12/2569" */
export function rangeLabel({ start, end }) {
  const thai = (key) => {
    const [year, month, day] = key.split('-').map(Number);
    return `${day}/${month}/${year + 543}`;
  };
  return start === end ? thai(start) : `${thai(start)} – ${thai(end)}`;
}

/**
 * ตัวเลขใหญ่ที่แสดง (ซ่อนตัวที่ hideWhenNull แล้วฐานข้อมูลคืน null = ไม่มีสิทธิ์ เช่น กำไรของผู้จัดการ)
 * @returns {{ key, label, value, text, tone, href, isAlert }[]}
 */
export function kpiTiles(departmentKey, data) {
  const definition = DEPARTMENTS[departmentKey];
  const values = data?.kpis ?? {};
  return definition.kpis
    .filter(
      (kpi) => !(kpi.hideWhenNull && (values[kpi.key] === null || values[kpi.key] === undefined))
    )
    .map((kpi) => {
      const value = values[kpi.key] ?? null;
      return {
        key: kpi.key,
        label: kpi.label,
        value,
        text: formatValue(value, kpi.format),
        tone: kpi.tone ?? null,
        href: kpi.href ?? null,
        // งานค้าง/ปัญหา (มี tone) ที่มากกว่า 0 = เน้นสี
        isAlert: Boolean(kpi.tone) && Number(value) > 0,
      };
    });
}

/**
 * กราฟของฝ่าย: แปลง [{key, value}] จากฐานข้อมูล → [{label, value}] พร้อมรูปแบบตัวเลข
 * ตัวอย่าง: orders_by_status [{key:'draft', value:2}] → [{label:'ร่าง', value:2}]
 */
export function chartBlocks(departmentKey, data) {
  const definition = DEPARTMENTS[departmentKey];
  const charts = data?.charts ?? {};
  return definition.charts
    .map((chart) => ({
      key: chart.key,
      title: chart.title,
      format: chart.format,
      rows: (charts[chart.key] ?? []).map((row) => ({
        label: chart.labelFor ? chart.labelFor(row.key) : String(row.key ?? '-'),
        value: Number(row.value ?? 0),
      })),
      hideWhenEmpty: Boolean(chart.hideWhenEmpty),
    }))
    .filter((chart) => !(chart.hideWhenEmpty && chart.rows.length === 0));
}

/**
 * ไฟล์ Excel ของ Dashboard: ชีตสรุป (ตัวเลขใหญ่) + ชีตข้อมูลต่อกราฟ + ชีต "กราฟ" (รูป) + ชีตงานค้าง
 * @param {{ title: string, periodLabel: string, viewerName: string, tiles, charts, tasks: {title, description}[],
 *           chartImages?: { bytes, width, height, name }[] }} input
 */
export function buildDashboardWorkbook({
  title,
  periodLabel,
  viewerName,
  tiles,
  charts,
  tasks,
  chartImages = [],
}) {
  const sheets = [
    {
      name: 'สรุป',
      rows: [
        [`Dashboard ${title}`],
        [`ช่วง: ${periodLabel}`, '', `ออกรายงานโดย: ${viewerName}`],
        [],
        ['ตัวชี้วัด', 'ค่า', 'ข้อความ'],
        ...tiles.map((tile) => [
          tile.label,
          tile.value === null ? '' : Number(tile.value),
          tile.text,
        ]),
      ],
      columnWidths: [34, 16, 22],
      boldRows: [1, 4],
    },
    ...charts.map((chart, index) => ({
      name: `${index + 1} ${chart.title}`.replace(/[\\/?*[\]:]/g, ' ').slice(0, 31),
      rows: [[chart.title], ['รายการ', 'ค่า'], ...chart.rows.map((row) => [row.label, row.value])],
      columnWidths: [30, 16],
      boldRows: [1, 2],
    })),
  ];
  if (chartImages.length) {
    let row = 1;
    sheets.push({
      name: 'กราฟ',
      rows: [[`กราฟ ${title} · ${periodLabel}`]],
      images: chartImages.map((image) => {
        const placed = { ...image, column: 0, row };
        row += Math.ceil(image.height / 20) + 2;
        return placed;
      }),
    });
  }
  sheets.push({
    name: 'งานค้าง',
    rows: [
      ['งานค้าง', 'รายละเอียด'],
      ...(tasks.length
        ? tasks.map((task) => [task.title, task.description ?? ''])
        : [['ไม่มีงานค้าง', '']]),
    ],
    columnWidths: [44, 60],
    boldRows: [1],
  });
  return buildXlsx(sheets);
}
