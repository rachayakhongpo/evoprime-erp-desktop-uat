/**
 * ย้อนรอย Lot ไป-กลับ (เฟส 4) — 1 หน้า พิมพ์ A4 ได้
 * route: #/trace/lots/:lotId (ทุกตำแหน่ง — เห็นตามสิทธิ์ของตัวเอง)
 * แสดง: Lot นี้ · ที่มา (PO/Supplier/ใบรับของ หรือ ใบสั่งผลิต) · QC · Batch ที่เกี่ยวข้อง
 *       · ย้อนกลับ: Lot วัตถุดิบ/บรรจุภัณฑ์ที่ใช้ (Supplier · PO · ใบรับของ · QC)
 *       · ไปข้างหน้า: Lot FG ที่ทำจาก Lot นี้ · ส่งลูกค้าไหน (ใบส่งของ) · เส้นเวลาเรียงตามเวลา
 * ตารางที่ใช้: trace_lot() (security invoker — ไม่มีสิทธิ์เห็นชื่อสาร = เห็นแค่รหัส M-0001)
 * กติกาสำคัญ: ใช้ตอนลูกค้าร้องเรียน/เรียกคืนสินค้า → ต้องตอบได้ใน 1 หน้าว่า Lot นี้มาจากไหน ไปที่ไหน
 */
import { documentHeader, loadCompanyProfile } from '../../shared/ui/document-header.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatDocumentDate,
} from '../../shared/utils/thai-format.js';

const LOT_STATUS = {
  hold: ['รอ QC', 'gold'],
  released: ['ผ่าน QC', 'teal'],
  rejected: ['ไม่ผ่าน QC', 'red'],
};
const DELIVERY_STATUS = {
  pending_release: 'รออนุมัติปล่อย',
  released: 'รอออกรถ',
  in_transit: 'กำลังส่ง',
  delivered: 'ส่งถึงแล้ว',
};
const section = (title, children) =>
  element('section', { className: 'trace-section' }, [
    element('h2', { className: 'card-section-title', text: title }),
    ...children,
  ]);
const table = (headers, rows) =>
  element('table', { className: 'a4-table' }, [
    element('thead', {}, [
      element(
        'tr',
        {},
        headers.map((header) => element('th', { text: header }))
      ),
    ]),
    element(
      'tbody',
      {},
      rows.map((cells) =>
        element(
          'tr',
          {},
          cells.map((cell) =>
            element('td', {}, [cell instanceof Node ? cell : document.createTextNode(cell ?? '-')])
          )
        )
      )
    ),
  ]);
const traceLink = (lotId, text) =>
  element('a', { text, attributes: { href: `#/trace/lots/${lotId}` } });

export async function renderLotTracePage(container, { lotId }, context) {
  const { dataService } = context;
  const [result, company] = await Promise.all([
    dataService.rpc('trace_lot', { target_lot_id: lotId }),
    loadCompanyProfile(dataService),
  ]);
  if (!result.ok || !result.data) {
    container.append(
      subHeader({ title: 'ย้อนรอย Lot', backHref: '#/stock' }),
      pageBody([emptyState(result.errorMessage ?? 'ไม่พบ Lot')])
    );
    return;
  }
  const trace = result.data;
  const lot = trace.lot;
  const origin = trace.origin ?? {};
  const [statusText, statusTone] = LOT_STATUS[lot.status] ?? [lot.status, 'neutral'];
  const itemText = `${lot.item_code ?? ''}${lot.item_name ? ` ${lot.item_name}` : ''}`;
  const meta = (label, value) =>
    element('div', {}, [
      element('span', { className: 'muted', text: `${label}: ` }),
      element('strong', { text: value || '-' }),
    ]);

  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์ A4',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());

  container.append(
    subHeader({
      title: `ย้อนรอย ${lot.lot_number}`,
      eyebrow:
        lot.lot_kind === 'fg'
          ? 'Lot FG → Batch → วัตถุดิบ → ลูกค้า'
          : 'Lot วัตถุดิบ → Batch → FG → ลูกค้า',
      backHref: `#/stock/lots/${lot.id}`,
      actions: [printButton],
    }),
    pageBody([
      element('article', { className: 'a4-document trace-document' }, [
        documentHeader(company, 'รายงานย้อนรอย Lot (Traceability)', lot.lot_number),
        element('div', { className: 'a4-meta' }, [
          meta('Lot', lot.lot_number),
          element('div', {}, [statusChip(statusText, statusTone)]),
          meta(lot.lot_kind === 'fg' ? 'สินค้า' : 'สาร/วัสดุ', itemText),
          meta('รับเข้า', lot.received_at ? formatDocumentDate(lot.received_at) : null),
          lot.manufactured_on ? meta('วันที่ผลิต', formatDocumentDate(lot.manufactured_on)) : null,
          lot.supplier_lot_number ? meta('Lot ของ Supplier', lot.supplier_lot_number) : null,
          lot.expiry_date ? meta('หมดอายุ', formatDocumentDate(lot.expiry_date)) : null,
          origin.purchase_order_number ? meta('PO ซื้อ', origin.purchase_order_number) : null,
          origin.supplier_name ? meta('Supplier', origin.supplier_name) : null,
          origin.goods_receipt_number ? meta('ใบรับของ', origin.goods_receipt_number) : null,
          origin.production_order_number
            ? meta('ใบสั่งผลิต', origin.production_order_number)
            : null,
        ]),
        trace.qc.length
          ? section(
              'ผลตรวจ QC',
              trace.qc.map((row) =>
                element('div', {
                  text: `${formatThaiDateTime(row.at)} · ${row.result === 'passed' ? 'ผ่าน' : 'ไม่ผ่าน'}${row.note ? ` · ${row.note}` : ''} · ${row.by ?? '-'}`,
                })
              )
            )
          : null,
        trace.batches.length
          ? section('Batch ที่เกี่ยวข้อง', [
              table(
                ['Batch', 'ใบสั่งผลิต', 'ผลิตได้', 'Yield', 'ปิด'],
                trace.batches.map((batch) => [
                  element('a', {
                    text: batch.batch_number,
                    attributes: { href: `#/batches/${batch.id}` },
                  }),
                  batch.production_order_number,
                  batch.produced_units === null ? '-' : formatNumber(batch.produced_units, 0),
                  batch.yield_percent === null ? '-' : `${formatNumber(batch.yield_percent)}%`,
                  batch.closed_at ? formatDocumentDate(batch.closed_at) : 'ยังไม่ปิด',
                ])
              ),
            ])
          : null,
        trace.inputs.length
          ? section('ย้อนกลับ: วัตถุดิบ/บรรจุภัณฑ์ที่ใช้', [
              table(
                ['Batch', 'สาร', 'Lot', 'ใช้', 'Supplier · PO · ใบรับของ', 'QC'],
                trace.inputs.map((row) => [
                  row.batch_number,
                  `${row.material_code}${row.material_name ? ` ${row.material_name}` : ''} (${row.usage_kind})`,
                  row.lot_id ? traceLink(row.lot_id, row.lot_number) : '-',
                  `${formatNumber(row.quantity, 4)} ${row.unit ?? ''}`,
                  [row.supplier_name, row.purchase_order_number, row.goods_receipt_number]
                    .filter(Boolean)
                    .join(' · ') || '-',
                  row.qc_result === 'passed'
                    ? 'ผ่าน'
                    : row.qc_result === 'failed'
                      ? 'ไม่ผ่าน'
                      : '-',
                ])
              ),
            ])
          : null,
        trace.outputs.length
          ? section('ไปข้างหน้า: Lot FG ที่ทำจาก Lot นี้', [
              table(
                ['Lot FG', 'สินค้า', 'รับเข้า', 'สถานะ'],
                trace.outputs.map((row) => [
                  traceLink(row.lot_id, row.lot_number),
                  `${row.sku_code} ${row.sku_name}`,
                  formatDocumentDate(row.received_at),
                  LOT_STATUS[row.status]?.[0] ?? row.status,
                ])
              ),
            ])
          : null,
        section('ส่งลูกค้า', [
          trace.deliveries.length
            ? table(
                ['ใบส่งของ', 'ลูกค้า', 'Lot FG', 'จำนวน', 'สถานะ'],
                trace.deliveries.map((row) => [
                  element('a', {
                    text: row.document_number,
                    attributes: { href: `#/shipping/${row.delivery_note_id}` },
                  }),
                  row.customer_name,
                  row.lot_number,
                  formatNumber(row.base_units, 0),
                  `${DELIVERY_STATUS[row.status] ?? row.status}${row.delivered_at ? ` ${formatDocumentDate(row.delivered_at)}` : row.dispatched_at ? ` ${formatDocumentDate(row.dispatched_at)}` : ''}`,
                ])
              )
            : element('div', { className: 'muted', text: 'ยังไม่ได้ส่งลูกค้า' }),
        ]),
        section(
          'เส้นเวลา',
          trace.timeline.length
            ? trace.timeline.map((event) =>
                element(
                  'div',
                  {
                    className: 'card-row',
                    style: { 'font-size': '13px', 'justify-content': 'flex-start', gap: '10px' },
                  },
                  [
                    element('span', {
                      className: 'muted',
                      text: formatThaiDateTime(event.at),
                      style: { 'min-width': '92px' },
                    }),
                    element('span', { text: event.text }),
                  ]
                )
              )
            : [element('div', { className: 'muted', text: 'ไม่มีเหตุการณ์' })]
        ),
        element('div', {
          className: 'muted',
          style: { 'font-size': '11px' },
          text: `รายงานจากระบบ ERP 2.0 · พิมพ์เมื่อ ${formatThaiDateTime(new Date())} · ชื่อสารแสดงตามสิทธิ์ผู้พิมพ์`,
        }),
      ]),
    ])
  );
}
