/**
 * ป้าย QR FG + ย้อนรอย (หลังแพ็ค)
 * route: #/packing/labels/:lotId
 * ลำดับบนหน้า: Lot FG สถานะ จำนวน → ป้าย QR (ต่อลัง หรือ ต่อ Lot ตามตั้งค่าคลัง) พิมพ์ได้ → ย้อนรอย Batch → Lot วัตถุดิบ (Code)
 * ตารางที่ใช้: lots, v_packing_runs, sku_packaging_levels, inventory_settings (fg_label_mode), v_fg_lot_trace
 * กติกาสำคัญ: ป้ายมีเลข Lot + SKU + ลังที่ n/รวม เท่านั้น (ไม่มีชื่อสาร) · QR ต่อลัง = "FG-2611-004-01#C01/66"
 */
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { qrCodeElement } from '../../shared/ui/qr-code.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { describeLotStatus, formatFgQuantity } from '../warehouse/inventory-helpers.js';
import { fgLabelCodes } from './shipping-helpers.js';

export async function renderFgLabelsPage(container, { lotId }, context) {
  const { dataService } = context;
  const [lotResult, runResult, settingsResult, traceResult] = await Promise.all([
    dataService.getById('lots', lotId),
    dataService.list('v_packing_runs', { filters: [['fg_lot_id', 'eq', lotId]] }),
    dataService.list('inventory_settings'),
    dataService.list('v_fg_lot_trace', {
      filters: [['fg_lot_id', 'eq', lotId]],
      order: [['batch_number', true]],
    }),
  ]);
  const lot = lotResult.data;
  const run = runResult.data?.[0];
  if (!lot || !run) {
    container.append(
      subHeader({ title: 'ป้าย FG', backHref: '#/packing' }),
      pageBody([emptyState(lotResult.errorMessage ?? 'ไม่พบ Lot FG จากการแพ็ค')])
    );
    return;
  }
  const levelResult = await dataService.list('sku_packaging_levels', {
    filters: [['sku_id', 'eq', run.sku_id]],
    order: [['level', true]],
  });
  const levels = levelResult.data ?? [];
  const topName = levels.at(-1)?.unit_name ?? 'ลัง';
  const perTop = levels.reduce((product, row) => product * row.units_per_level_below, 1);
  const mode = settingsResult.data?.[0]?.fg_label_mode ?? 'per_carton';
  const codes = fgLabelCodes(lot.lot_number, mode, run.top_level_units);
  const status = describeLotStatus({ ...lot, location_type: 'fg' });
  const looseUnits = Number(run.base_units) - Number(run.top_level_units) * perTop;

  const labels = element(
    'div',
    { className: 'fg-label-grid' },
    codes.map((code, index) =>
      element('div', { className: 'fg-label' }, [
        qrCodeElement(code),
        element('div', { className: 'list-item-main' }, [
          element('strong', { text: lot.lot_number }),
          element('span', { text: `${run.sku_code} · ${run.sku_name}` }),
          element('span', {
            text:
              mode === 'per_carton' && run.top_level_units > 0
                ? `${topName}ที่ ${index + 1}/${run.top_level_units} · ${formatNumber(perTop, 0)} ${levels[0]?.unit_name ?? ''}`
                : formatFgQuantity(levels, run.base_units),
          }),
          element('span', {
            text: `${run.production_order_number} · ${lot.batch_reference ?? ''}`,
          }),
        ]),
      ])
    )
  );

  const batches = [...new Map((traceResult.data ?? []).map((row) => [row.batch_id, row])).values()];
  const traceSection = element('section', { className: 'card no-print' }, [
    element('h2', {
      className: 'card-section-title',
      text: 'ย้อนรอย Lot FG → Batch → Lot วัตถุดิบ',
    }),
    ...batches.map((batch) =>
      element('div', { className: 'report-step' }, [
        element('a', {
          className: 'list-item-title',
          text: `${batch.batch_number ?? '-'} · WIP-FG ${batch.wip_fg_lot_number} (${formatNumber(batch.packed_base_units, 0)})`,
          attributes: { href: batch.batch_id ? `#/batches/${batch.batch_id}/report` : '#/packing' },
        }),
        element('div', {
          className: 'card-subtitle',
          text: (traceResult.data ?? [])
            .filter((row) => row.batch_id === batch.batch_id && row.material_lot_number)
            .map(
              (row) =>
                `${row.material_code} ${row.material_lot_number} (${formatNumber(row.quantity, 4)} ${row.stock_unit ?? ''})`
            )
            .join(' · '),
        }),
      ])
    ),
  ]);

  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์ป้าย',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());
  container.append(
    subHeader({
      title: `ป้าย ${lot.lot_number}`,
      eyebrow: `แพ็ค ${run.production_order_number}`,
      backHref: '#/packing',
      actions: [statusChip(status.label, status.tone), printButton],
    }),
    pageBody([
      element('div', {
        className: 'callout tone-teal no-print',
        text: `${formatFgQuantity(levels, run.base_units)}${looseUnits > 0 ? ` (เศษ ${formatNumber(looseUnits, 0)})` : ''} · เข้าคลัง FG แล้ว "รอ QC FG" → QC ผ่าน = พร้อมส่ง · ป้าย${mode === 'per_carton' ? `ต่อ${topName} ${codes.length} ป้าย` : 'ต่อ Lot'}`,
      }),
      labels,
      traceSection,
      element('a', {
        className: 'button no-print',
        text: 'เปิดหน้า Lot (ประวัติเข้า-ออก)',
        attributes: { href: `#/stock/lots/${lot.id}` },
      }),
    ])
  );
}
