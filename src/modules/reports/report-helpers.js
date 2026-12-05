/**
 * ตัวช่วยหน้ารายงาน (ฟังก์ชันล้วน เทสต์ได้) — เฟส 4 PR #24
 * ทำอะไร: สรุปแถวจากฟังก์ชันรายงานในฐานข้อมูล → ตารางสรุป + ไฟล์ Excel (ชีตสรุป + ชีตรายละเอียด)
 * กติกาสำคัญ: ทุกรายงานเลือกช่วงวันที่ · ชื่อสารมาจากฐานข้อมูลตามสิทธิ์ผู้ดู (ไม่มีสิทธิ์ = ว่าง เห็นแค่รหัส)
 */
import { buildXlsx } from '../../shared/utils/xlsx-writer.js';

const round = (value, digits = 2) =>
  Math.round((Number(value) + Number.EPSILON) * 10 ** digits) / 10 ** digits;
const thaiDate = (value) => {
  if (!value) return '';
  const [year, month, day] = String(value).slice(0, 10).split('-');
  return `${day}/${month}/${Number(year) + 543}`;
};

export const MOVEMENT_LABELS = Object.freeze({
  receive: 'รับเข้า',
  qc_release: 'QC ผ่าน → คลัง',
  return_to_supplier: 'คืน Supplier',
  transfer: 'ย้ายห้อง',
  issue: 'จ่ายเข้า WIP',
  return: 'คืนจาก WIP',
  production_loss: 'สูญเสียระหว่างผลิต',
  adjust_in: 'ปรับเพิ่ม',
  adjust_out: 'ปรับลด',
  scrap: 'ทิ้ง/ของเสีย',
  fg_receive: 'รับ FG',
  fg_dispatch: 'ส่งออก FG',
});

/** ผลิตต่อเดือน · ตัวอย่าง: 2 Batch เป้า 30,000 ผลิตได้ 29,550 → Yield 98.5% */
export function summarizeProduction(batches) {
  const byMonth = new Map();
  for (const batch of batches) {
    const month = String(batch.closed_at).slice(0, 7);
    const row = byMonth.get(month) ?? {
      month,
      batch_count: 0,
      target_units: 0,
      produced_units: 0,
      waste_lines: 0,
    };
    row.batch_count += 1;
    row.target_units += Number(batch.target_units ?? 0);
    row.produced_units += Number(batch.produced_units ?? 0);
    row.waste_lines += Number(batch.waste_line_count ?? 0);
    byMonth.set(month, row);
  }
  return [...byMonth.values()]
    .sort((first, second) => first.month.localeCompare(second.month))
    .map((row) => ({
      ...row,
      yield_percent: row.target_units ? round((row.produced_units / row.target_units) * 100) : null,
    }));
}

/** ส่งตรงเวลาต่อลูกค้า · ตรงเวลา = ออกรถไม่เกินวันนัด (late_days 0) · เรียง % ตรงเวลาน้อย → มาก */
export function summarizeOnTime(deliveries) {
  const byCustomer = new Map();
  for (const delivery of deliveries) {
    const row = byCustomer.get(delivery.customer_name) ?? {
      customer_name: delivery.customer_name,
      delivered: 0,
      on_time: 0,
      late: 0,
      late_days_total: 0,
    };
    row.delivered += 1;
    if (Number(delivery.late_days) > 0) {
      row.late += 1;
      row.late_days_total += Number(delivery.late_days);
    } else row.on_time += 1;
    byCustomer.set(delivery.customer_name, row);
  }
  return [...byCustomer.values()]
    .map((row) => ({
      ...row,
      on_time_percent: round((row.on_time / row.delivered) * 100, 1),
      average_late_days: row.late ? round(row.late_days_total / row.late, 1) : 0,
    }))
    .sort(
      (first, second) =>
        first.on_time_percent - second.on_time_percent ||
        first.customer_name.localeCompare(second.customer_name)
    );
}

/** สต็อกเคลื่อนไหวต่อรายการ (รหัส+หน่วย) แยกตามชนิดการเคลื่อนไหว */
export function summarizeMovements(movements) {
  const byItem = new Map();
  for (const movement of movements) {
    const key = `${movement.item_code}|${movement.unit}`;
    const row = byItem.get(key) ?? {
      item_code: movement.item_code,
      item_name: movement.item_name,
      unit: movement.unit,
      by_type: {},
      count: 0,
    };
    row.by_type[movement.movement_type] = round(
      (row.by_type[movement.movement_type] ?? 0) + Number(movement.quantity),
      4
    );
    row.count += 1;
    byItem.set(key, row);
  }
  return [...byItem.values()].sort((first, second) =>
    String(first.item_code).localeCompare(String(second.item_code))
  );
}

/** ใช้สารจริง vs สูตร รวมต่อสาร · ต่างเกิน ±tolerance% = ต้องดู */
export function summarizeUsage(rows, tolerancePercent = 2) {
  const byMaterial = new Map();
  for (const row of rows) {
    const key = `${row.material_code}|${row.unit}`;
    const item = byMaterial.get(key) ?? {
      material_code: row.material_code,
      material_name: row.material_name,
      unit: row.unit,
      batches: 0,
      target_quantity: 0,
      actual_quantity: 0,
    };
    item.batches += 1;
    item.target_quantity = round(item.target_quantity + Number(row.target_quantity), 4);
    item.actual_quantity = round(item.actual_quantity + Number(row.actual_quantity), 4);
    byMaterial.set(key, item);
  }
  return [...byMaterial.values()]
    .map((item) => {
      const difference = round(item.actual_quantity - item.target_quantity, 4);
      const difference_percent = item.target_quantity
        ? round((difference / item.target_quantity) * 100)
        : null;
      return {
        ...item,
        difference,
        difference_percent,
        needs_review: Math.abs(difference_percent ?? 0) > tolerancePercent,
      };
    })
    .sort(
      (first, second) =>
        Math.abs(second.difference_percent ?? 0) - Math.abs(first.difference_percent ?? 0)
    );
}

/** QC ไม่ผ่านตามสาเหตุ (หัวข้อที่ไม่ผ่าน) · ไม่มีหัวข้อ = "อื่น ๆ (ดูหมายเหตุ)" · 1 ครั้งนับได้หลายสาเหตุ */
export function summarizeQcCauses(failures) {
  const counts = new Map();
  for (const failure of failures) {
    const causes = failure.failed_items?.length ? failure.failed_items : ['อื่น ๆ (ดูหมายเหตุ)'];
    for (const cause of causes) counts.set(cause, (counts.get(cause) ?? 0) + 1);
  }
  return [...counts]
    .map(([cause, count]) => ({ cause, count }))
    .sort((first, second) => second.count - first.count || first.cause.localeCompare(second.cause));
}

const sheet = (name, rows, columnWidths) => ({ name, rows, columnWidths, boldRows: [1] });

/** ไฟล์ Excel ของแต่ละรายงาน (ชีตสรุป + รายละเอียด) */
export function buildReportWorkbook(kind, data, range) {
  const title = `${thaiDate(range.start)} – ${thaiDate(range.end)}`;
  switch (kind) {
    case 'production':
      return buildXlsx([
        sheet(
          'สรุปต่อเดือน',
          [
            ['เดือน', 'Batch', 'เป้า (หน่วย)', 'ผลิตได้', 'Yield %', 'รายการของเสีย'],
            ...summarizeProduction(data.batches).map((row) => [
              row.month,
              row.batch_count,
              row.target_units,
              row.produced_units,
              row.yield_percent ?? '',
              row.waste_lines,
            ]),
          ],
          [10, 8, 14, 14, 10, 14]
        ),
        sheet(
          'Batch',
          [
            ['Batch', 'ใบสั่งผลิต', 'SKU', 'ปิด', 'เป้า', 'ผลิตได้', 'Yield %', 'ของเสีย'],
            ...data.batches.map((row) => [
              row.batch_number,
              row.production_order_number,
              `${row.sku_code ?? ''} ${row.sku_name ?? ''}`.trim(),
              thaiDate(row.closed_at),
              Number(row.target_units),
              Number(row.produced_units),
              Number(row.yield_percent),
              Number(row.waste_line_count),
            ]),
          ],
          [16, 16, 30, 12, 10, 10, 9, 9]
        ),
        sheet(
          'ของเสีย',
          [
            ['ชนิด', 'สาเหตุ', 'รหัส', 'จำนวน', 'หน่วย', 'ครั้ง'],
            ...data.waste.map((row) => [
              row.waste_type,
              row.cause,
              row.item_code,
              Number(row.total_quantity),
              row.unit,
              Number(row.line_count),
            ]),
          ],
          [14, 26, 10, 12, 8, 8]
        ),
        sheet('ช่วงเวลา', [['รายงานผลิต', title]], [16, 30]),
      ]);
    case 'delivery':
      return buildXlsx([
        sheet(
          'ตรงเวลาต่อลูกค้า',
          [
            ['ลูกค้า', 'ออกรถ (ใบ)', 'ตรงเวลา', 'ช้า', '% ตรงเวลา', 'ช้าเฉลี่ย (วัน)'],
            ...summarizeOnTime(data.deliveries).map((row) => [
              row.customer_name,
              row.delivered,
              row.on_time,
              row.late,
              row.on_time_percent,
              row.average_late_days,
            ]),
          ],
          [32, 8, 9, 6, 11, 14]
        ),
        sheet(
          'ใบส่งของ',
          [
            ['ใบส่งของ', 'ลูกค้า', 'PO ลูกค้า', 'นัดส่ง', 'ออกรถ', 'ส่งถึง', 'ช้า (วัน)'],
            ...data.deliveries.map((row) => [
              row.document_number,
              row.customer_name,
              row.customer_po_number ?? '',
              thaiDate(row.promised_date),
              thaiDate(row.dispatched_date),
              thaiDate(row.delivered_date),
              Number(row.late_days),
            ]),
          ],
          [16, 32, 16, 12, 12, 9]
        ),
        sheet('ช่วงเวลา', [['รายงานส่งตรงเวลา', title]], [18, 30]),
      ]);
    case 'stock': {
      const types = Object.keys(MOVEMENT_LABELS);
      return buildXlsx([
        sheet(
          'สรุปต่อรายการ',
          [
            ['รหัส', 'ชื่อ', 'หน่วย', ...types.map((type) => MOVEMENT_LABELS[type])],
            ...summarizeMovements(data.movements).map((row) => [
              row.item_code,
              row.item_name ?? '',
              row.unit,
              ...types.map((type) => row.by_type[type] ?? ''),
            ]),
          ],
          [10, 26, 7, ...types.map(() => 11)]
        ),
        sheet(
          'รายการเคลื่อนไหว',
          [
            ['เวลา', 'ชนิด', 'Lot', 'รหัส', 'จำนวน', 'หน่วย', 'จาก', 'ไป', 'เหตุผล', 'ผู้ทำ'],
            ...data.movements.map((row) => [
              thaiDate(row.created_at),
              MOVEMENT_LABELS[row.movement_type] ?? row.movement_type,
              row.lot_number,
              row.item_code,
              Number(row.quantity),
              row.unit,
              row.from_location_code ?? '',
              row.to_location_code ?? '',
              row.reason ?? '',
              row.created_by_name ?? '',
            ]),
          ],
          [12, 16, 20, 10, 10, 7, 10, 10, 24, 14]
        ),
        sheet('ช่วงเวลา', [['รายงานสต็อกเคลื่อนไหว', title]], [20, 30]),
      ]);
    }
    case 'usage':
      return buildXlsx([
        sheet(
          'สรุปต่อสาร',
          [
            ['รหัส', 'ชื่อ', 'หน่วย', 'Batch', 'ตามสูตร', 'ใช้จริง', 'ต่าง', 'ต่าง %'],
            ...summarizeUsage(data.usage, data.usageAlertPercent).map((row) => [
              row.material_code,
              row.material_name ?? '',
              row.unit,
              row.batches,
              row.target_quantity,
              row.actual_quantity,
              row.difference,
              row.difference_percent ?? '',
            ]),
          ],
          [10, 26, 7, 7, 12, 12, 10, 9]
        ),
        sheet(
          'ต่อ Batch',
          [
            ['Batch', 'ปิด', 'รหัส', 'ชื่อ', 'หน่วย', 'ตามสูตร', 'ใช้จริง', 'ต่าง', 'ต่าง %'],
            ...data.usage.map((row) => [
              row.batch_number,
              thaiDate(row.closed_at),
              row.material_code,
              row.material_name ?? '',
              row.unit,
              Number(row.target_quantity),
              Number(row.actual_quantity),
              Number(row.difference),
              row.difference_percent === null ? '' : Number(row.difference_percent),
            ]),
          ],
          [16, 12, 10, 26, 7, 11, 11, 10, 9]
        ),
        sheet('ช่วงเวลา', [['รายงานใช้สารจริง vs สูตร', title]], [22, 30]),
      ]);
    case 'qc':
      return buildXlsx([
        sheet(
          'ตามสาเหตุ',
          [
            ['สาเหตุ (หัวข้อที่ไม่ผ่าน)', 'ครั้ง'],
            ...summarizeQcCauses(data.failures).map((row) => [row.cause, row.count]),
          ],
          [36, 8]
        ),
        sheet(
          'รายการ',
          [
            ['เวลา', 'จุดตรวจ', 'Lot/Batch', 'รหัส', 'หัวข้อที่ไม่ผ่าน', 'หมายเหตุ', 'ผู้ตรวจ'],
            ...data.failures.map((row) => [
              thaiDate(row.inspected_at),
              row.checkpoint ?? '',
              row.reference ?? '',
              row.item_code ?? '',
              (row.failed_items ?? []).join(', '),
              row.note ?? '',
              row.inspector_name ?? '',
            ]),
          ],
          [12, 14, 20, 10, 30, 30, 14]
        ),
        sheet('ช่วงเวลา', [['รายงาน QC ไม่ผ่าน', title]], [18, 30]),
      ]);
    default:
      throw new Error(`ไม่รู้จักรายงาน ${kind}`);
  }
}

/** ช่วงวันที่เริ่มต้น: ต้นเดือนนี้ – วันนี้ · ตัวอย่าง: '2026-12-02' → { start: '2026-12-01', end: '2026-12-02' } */
export const defaultRange = (todayKey) => ({ start: `${todayKey.slice(0, 7)}-01`, end: todayKey });
