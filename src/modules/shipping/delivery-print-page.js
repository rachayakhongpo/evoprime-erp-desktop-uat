/**
 * ใบส่งของ A4 พิมพ์ได้ (ยกแบบ printDeliveryNote ระบบเดิม v1.11)
 * route: #/shipping/:id/print
 * เนื้อหา: หัวบริษัท + โลโก้ · ลูกค้า ที่อยู่ ผู้ติดต่อ · เลขที่ DN · วันส่ง · อ้างอิง PO ลูกค้า · ขนส่ง/คนขับ
 *          · ตาราง สินค้า Lot FG จำนวน (ลัง/กล่อง/ซอง) รวม (หน่วยเล็กสุด) · หมายเหตุ · ลายเซ็นผู้ส่ง/ผู้รับ
 * กติกาสำคัญ: ไม่มีราคา (ใบวางบิลแยก) · พิมพ์ซ้ำได้ทุกสถานะ (ใบที่ยังไม่อนุมัติมีคำว่า "ร่าง")
 */
import { element, emptyState } from '../../shared/ui/dom.js';
import {
  documentHeader,
  loadCompanyProfile,
  signatureRow,
} from '../../shared/ui/document-header.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { formatFgQuantity } from '../warehouse/inventory-helpers.js';

export async function renderDeliveryPrintPage(container, { id }, context) {
  const { dataService } = context;
  const [noteResult, itemResult, company] = await Promise.all([
    dataService.getById('v_delivery_notes', id),
    dataService.list('v_delivery_note_items', {
      filters: [['delivery_note_id', 'eq', id]],
      order: [['created_at', true]],
    }),
    loadCompanyProfile(dataService),
  ]);
  const note = noteResult.data;
  if (!note) {
    container.append(
      subHeader({ title: 'พิมพ์ใบส่งของ', backHref: '#/shipping' }),
      pageBody([emptyState(noteResult.errorMessage ?? 'ไม่พบใบส่งของ')])
    );
    return;
  }
  const items = itemResult.data ?? [];
  const skuIds = [...new Set(items.map((item) => item.sku_id))];
  const levelResult = skuIds.length
    ? await dataService.list('sku_packaging_levels', {
        filters: [['sku_id', 'in', `(${skuIds.join(',')})`]],
        order: [['level', true]],
      })
    : { data: [] };
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);
  const isDraft = note.status === 'pending_release' || note.status === 'cancelled';
  const meta = (label, value) =>
    element('div', {}, [
      element('span', { className: 'muted', text: `${label}: ` }),
      element('strong', { text: value ?? '-' }),
    ]);

  const table = element('table', { className: 'a4-table' }, [
    element('thead', {}, [
      element('tr', {}, [
        element('th', { text: 'สินค้า' }),
        element('th', { text: 'Lot FG' }),
        element('th', { text: 'จำนวน' }),
        element('th', { className: 'num', text: 'รวม (หน่วยเล็กสุด)' }),
      ]),
    ]),
    element('tbody', {}, [
      ...items.map((item) =>
        element('tr', {}, [
          element('td', { text: `${item.sku_name} (${item.sku_code})` }),
          element('td', { text: item.lot_number }),
          element('td', {
            text: formatFgQuantity(levelsBySku[item.sku_id], item.base_units).replace(
              / \(.*\)$/,
              ''
            ),
          }),
          element('td', { className: 'num', text: formatNumber(item.base_units, 0) }),
        ])
      ),
      element('tr', {}, [
        element('td', { attributes: { colspan: '3' }, className: 'num', text: 'รวมทั้งสิ้น' }),
        element('td', { className: 'num', text: formatNumber(note.total_base_units, 0) }),
      ]),
    ]),
  ]);

  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());
  container.append(
    subHeader({
      title: `พิมพ์ ${note.document_number}`,
      backHref: `#/shipping/${id}`,
      actions: [printButton],
    }),
    pageBody([
      element('article', { className: 'a4-document' }, [
        documentHeader(
          company,
          `ใบส่งสินค้า Delivery Note${isDraft ? ' (ร่าง)' : ''}`,
          note.document_number
        ),
        element('div', { className: 'a4-meta' }, [
          meta('ลูกค้า', note.customer_name),
          meta(
            'วันที่ส่ง',
            note.planned_ship_date ? formatThaiShortDate(note.planned_ship_date) : null
          ),
          meta('ที่อยู่', note.destination ?? note.customer_address),
          meta('อ้างอิง PO ลูกค้า', note.customer_reference ?? note.customer_po_number),
          meta(
            'ผู้ติดต่อ',
            [note.customer_contact_name, note.customer_phone].filter(Boolean).join(' ') || null
          ),
          meta(
            'ขนส่ง / คนขับ',
            [note.carrier, note.vehicle, note.driver_name].filter(Boolean).join(' · ') || null
          ),
        ]),
        table,
        note.notes ? element('div', { text: `หมายเหตุ: ${note.notes}` }) : null,
        note.released_at
          ? element('div', {
              className: 'muted',
              text: `อนุมัติปล่อยโดย ${note.released_by_name ?? '-'} ${formatThaiDateTime(note.released_at)}`,
            })
          : null,
        signatureRow(['ผู้ส่งสินค้า / วันที่', 'ผู้รับสินค้า / วันที่']),
        element('div', {
          className: 'muted',
          style: { 'font-size': '11px' },
          text: `เอกสารนี้สร้างจากระบบ ERP 2.0 · พิมพ์เมื่อ ${formatThaiDateTime(new Date())}`,
        }),
      ]),
    ])
  );
}
