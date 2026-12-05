/**
 * กราฟแท่งแนวนอนแบบง่าย (1 ชุดข้อมูล) — ใช้ใน Dashboard การเงิน
 * ทำอะไร:
 *  - barList(): กราฟบนหน้าจอเป็น HTML (อ่านง่ายบนมือถือ · แตะ/ชี้ที่แท่งเห็นค่า · มีตารางข้อมูลคู่กันในหน้า)
 *  - chartPng(): วาดกราฟเดียวกันบน canvas → PNG สำหรับชีต "กราฟ" ในไฟล์ Excel
 * กติกา: 1 ชุดข้อมูล = สีเดียว (ม่วงของระบบ) ไม่มีคำอธิบายสี · ตัวเลขใช้สีตัวอักษรปกติ · แท่งเริ่มที่ 0 เสมอ
 */
import { element } from './dom.js';

const BAR_COLOR = '#7c5fb0';
const TEXT_COLOR = '#1c2240';
const MUTED_COLOR = '#5d6380';
const GRID_COLOR = '#e3e6f0';

/**
 * @param {{ rows: { label: string, value: number }[], format: (value: number) => string, emptyText?: string, ariaLabel: string }} options
 */
export function barList({ rows, format, emptyText = 'ยังไม่มีข้อมูล', ariaLabel }) {
  if (!rows.length || rows.every((row) => !Number(row.value)))
    return element('div', { className: 'muted', text: emptyText });
  const max = Math.max(...rows.map((row) => Math.abs(Number(row.value))), 1);
  return element(
    'div',
    { className: 'bar-list', attributes: { role: 'list', 'aria-label': ariaLabel } },
    rows.map((row) =>
      element(
        'div',
        {
          className: 'bar-row',
          attributes: { role: 'listitem', title: `${row.label}: ${format(row.value)}` },
        },
        [
          element('span', { className: 'bar-label', text: row.label }),
          element('span', { className: 'bar-track' }, [
            element('span', {
              className: 'bar-fill',
              style: {
                width: `${Math.max((Math.abs(Number(row.value)) / max) * 100, Number(row.value) ? 1 : 0)}%`,
              },
            }),
          ]),
          element('span', { className: 'bar-value', text: format(row.value) }),
        ]
      )
    )
  );
}

/**
 * วาดกราฟแท่งแนวนอนเป็น PNG (เบราว์เซอร์เท่านั้น)
 * @returns {Promise<{ bytes: Uint8Array, width: number, height: number, name: string }>}
 */
export async function chartPng({ title, rows, format, width = 760 }) {
  const rowHeight = 30;
  const top = 48;
  const height = top + Math.max(rows.length, 1) * rowHeight + 16;
  const scale = 2;
  const canvas = document.createElement('canvas');
  canvas.width = width * scale;
  canvas.height = height * scale;
  const context = canvas.getContext('2d');
  context.scale(scale, scale);
  context.fillStyle = '#ffffff';
  context.fillRect(0, 0, width, height);
  const font = '"Noto Sans Thai", "Sarabun", Tahoma, sans-serif';
  context.fillStyle = TEXT_COLOR;
  context.font = `600 16px ${font}`;
  context.textBaseline = 'middle';
  context.fillText(title, 12, 22);
  const labelWidth = 200;
  const valueWidth = 120;
  const plotLeft = labelWidth + 16;
  const plotWidth = width - plotLeft - valueWidth - 12;
  const max = Math.max(...rows.map((row) => Math.abs(Number(row.value))), 1);
  context.strokeStyle = GRID_COLOR;
  context.beginPath();
  context.moveTo(plotLeft, top - 6);
  context.lineTo(plotLeft, height - 10);
  context.stroke();
  rows.forEach((row, index) => {
    const middle = top + index * rowHeight + rowHeight / 2;
    context.font = `13px ${font}`;
    context.fillStyle = MUTED_COLOR;
    context.textAlign = 'right';
    const label = row.label.length > 28 ? `${row.label.slice(0, 27)}…` : row.label;
    context.fillText(label, labelWidth + 8, middle);
    const barWidth = (Math.abs(Number(row.value)) / max) * plotWidth;
    context.fillStyle = BAR_COLOR;
    context.beginPath();
    const radius = Math.min(4, barWidth / 2);
    context.roundRect(plotLeft, middle - 8, barWidth, 16, [0, radius, radius, 0]);
    context.fill();
    context.fillStyle = TEXT_COLOR;
    context.textAlign = 'left';
    context.fillText(format(row.value), plotLeft + barWidth + 6, middle);
  });
  const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
  return { bytes: new Uint8Array(await blob.arrayBuffer()), width, height, name: title };
}
