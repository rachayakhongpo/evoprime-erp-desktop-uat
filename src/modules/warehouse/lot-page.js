/**
 * รายละเอียด Lot — ป้าย QR · ยอดต่อห้อง · ประวัติเข้า-ออก · รูป · ปุ่มทำงานต่อ
 * route: #/stock/lots/:lotId
 * ตารางที่ใช้: lots, v_stock_lots, v_stock_movements, v_materials, skus, sku_packaging_levels, attachments, inventory_settings
 * ทำอะไร:
 *  - ป้าย Lot (QR = เลข Lot + Code · ไม่มีชื่อสาร — Blueprint 11.2 ฉลาก = Code) พิมพ์ได้
 *  - ปุ่ม: ย้ายห้อง / ปรับยอด / คืนจาก WIP (คลัง ผู้จัดการ ผู้บริหาร) · ตรวจ QC (Lot รอ QC)
 *  - Lot ไม่ผ่าน QC: "ส่งคืน Supplier" (จัดซื้อ คลัง ผู้บริหาร) = movement ออกจากกักกัน
 *  - Lot FG พร้อมส่ง: "ขอส่งออก FG" ชั่วคราว (ส่งลูกค้า/ตัวอย่าง/ของเสีย) → ผู้จัดการ/ผู้บริหารอนุมัติก่อนตัด (ชุด 6)
 */
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { loadAttachmentUrls, uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput, photoGallery } from '../../shared/ui/photo-input.js';
import { qrCodeElement } from '../../shared/ui/qr-code.js';
import { formatThaiDateTime, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { baseUnitsPerLevel } from '../../shared/utils/packaging-units.js';
import {
  describeLotStatus,
  FG_DISPATCH_REASONS,
  formatFgQuantity,
  LOCATION_TYPE_LABELS,
  MOVEMENT_LABELS,
  quantityText,
} from './inventory-helpers.js';

export async function renderLotPage(container, { lotId }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderLotPage(container, { lotId }, context);
  };
  const lotResult = await dataService.getById('lots', lotId);
  const lot = lotResult.data;
  if (!lot) {
    container.append(
      subHeader({ title: 'Lot', backHref: '#/stock' }),
      pageBody([emptyState(lotResult.errorMessage ?? 'ไม่พบ Lot')])
    );
    return;
  }
  const [
    balanceResult,
    movementResult,
    materialResult,
    skuResult,
    levelResult,
    photos,
    settingsResult,
  ] = await Promise.all([
    dataService.list('v_stock_lots', { filters: [['lot_id', 'eq', lotId]] }),
    dataService.list('v_stock_movements', {
      filters: [['lot_id', 'eq', lotId]],
      order: [['created_at', false]],
    }),
    lot.material_id
      ? dataService.getById('v_materials', lot.material_id)
      : Promise.resolve({ data: null }),
    lot.sku_id ? dataService.getById('skus', lot.sku_id) : Promise.resolve({ data: null }),
    lot.sku_id
      ? dataService.list('sku_packaging_levels', {
          filters: [['sku_id', 'eq', lot.sku_id]],
          order: [['level', true]],
        })
      : Promise.resolve({ data: [] }),
    loadAttachmentUrls(dataService, 'lot', [lotId]),
    dataService.list('inventory_settings'),
  ]);
  const balances = balanceResult.data ?? [];
  const material = materialResult.data;
  const sku = skuResult.data;
  const levels = levelResult.data ?? [];
  const unit = material?.stock_unit;
  const amount = (quantity) =>
    lot.lot_kind === 'material' ? quantityText(quantity, unit) : formatFgQuantity(levels, quantity);
  const itemCode = material?.code ?? sku?.code ?? '';
  const itemName = material ? material.material_name : sku?.name;
  const status = describeLotStatus({
    ...lot,
    location_type: balances[0]?.location_type,
    fifo_rank: balances.find((row) => row.fifo_rank)?.fifo_rank,
  });

  const label = element('section', { className: 'card lot-label' }, [
    qrCodeElement(lot.lot_number),
    element('div', { className: 'list-item-main' }, [
      element('strong', { text: lot.lot_number, style: { 'font-size': '18px' } }),
      element('span', { text: itemCode, style: { 'font-weight': '700' } }),
      element('span', {
        className: 'muted',
        text: `รับ ${formatThaiShortDate(lot.received_at)}${lot.expiry_date ? ` · หมดอายุ ${formatThaiShortDate(lot.expiry_date)}` : ''}`,
      }),
      lot.batch_reference
        ? element('span', { className: 'muted', text: `Batch ${lot.batch_reference}` })
        : null,
      element(
        'div',
        {
          className: 'card-row no-print',
          style: { 'justify-content': 'flex-start', gap: '8px', 'flex-wrap': 'wrap' },
        },
        [
          element('button', {
            className: 'button is-compact',
            text: 'พิมพ์ป้าย',
            attributes: { type: 'button' },
            on: { click: () => window.print() },
          }),
          // เฟส 4: ป้าย QR หลายป้ายต่อแผ่น · ย้อนรอยไป-กลับ
          element('a', {
            className: 'button is-compact',
            text: 'ป้าย QR หลายแผ่น',
            attributes: { href: `#/labels/qr/${lot.id}` },
          }),
          element('a', {
            className: 'button is-compact',
            text: 'ย้อนรอย Lot',
            attributes: { href: `#/trace/lots/${lot.id}` },
          }),
        ]
      ),
    ]),
  ]);

  const balanceSection = element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: 'ยอดคงเหลือต่อห้อง (คำนวณจาก movements)',
    }),
    ...(balances.length
      ? balances.map((row) =>
          element('div', { className: 'card-row' }, [
            element('span', {
              text: `${row.location_name} (${LOCATION_TYPE_LABELS[row.location_type] ?? row.location_type})`,
            }),
            element('strong', { text: amount(row.quantity) }),
          ])
        )
      : [element('div', { className: 'muted', text: 'Lot นี้ใช้/ส่งออกหมดแล้ว (ยอด 0)' })]),
  ]);

  const actions = [];
  // Lot WIP-FG (ผลผลิตจากปิด Batch) → ย้อนดูรายงาน Batch
  if (lot.production_batch_id)
    actions.push(
      element('a', {
        className: 'button is-compact',
        text: 'รายงาน Batch',
        attributes: { href: `#/batches/${lot.production_batch_id}/report` },
      })
    );
  if (canWrite(position, 'stock_operations') && balances.length) {
    actions.push(
      element('a', {
        className: 'button is-compact',
        text: 'ปรับยอด / นับ',
        attributes: { href: `#/stock/adjust/count/${lotId}` },
      })
    );
    if (lot.status === 'released' && lot.lot_kind !== 'wip_fg')
      actions.push(
        element('a', {
          className: 'button is-compact',
          text: 'ย้ายห้อง',
          attributes: { href: `#/stock/adjust/transfer/${lotId}` },
        })
      );
    if (balances.some((row) => row.location_type === 'wip'))
      actions.push(
        element('a', {
          className: 'button is-compact',
          text: 'คืนจาก WIP',
          attributes: { href: `#/stock/adjust/return/${lotId}` },
        })
      );
  }
  if (lot.status === 'hold' && canWrite(position, 'qc_inspections'))
    actions.push(
      element('a', {
        className: 'button is-teal is-compact',
        text: 'ตรวจ QC →',
        attributes: { href: `#/qc/lots/${lotId}` },
      })
    );

  const history = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ประวัติเข้า-ออก' }),
    ...(movementResult.data ?? []).map((movement) =>
      element(
        'div',
        {
          style: {
            'border-top': '1px solid var(--color-border)',
            'padding-top': '6px',
            'font-size': '13px',
          },
        },
        [
          element('div', { className: 'card-row' }, [
            element('strong', {
              text: MOVEMENT_LABELS[movement.movement_type] ?? movement.movement_type,
            }),
            element('strong', {
              text: `${movement.to_location_id && !movement.from_location_id ? '+' : movement.from_location_id && !movement.to_location_id ? '−' : ''}${amount(movement.quantity)}`,
            }),
          ]),
          element('div', {
            className: 'muted',
            text: [
              `${movement.from_location_code ?? 'นอกโรงงาน'} → ${movement.to_location_code ?? 'ออก'}`,
              movement.reason,
              movement.note,
              movement.created_by_name,
              formatThaiDateTime(movement.created_at),
            ]
              .filter(Boolean)
              .join(' · '),
          }),
        ]
      )
    ),
  ]);

  const manualFg = settingsResult.data?.[0]?.manual_fg_enabled;
  container.append(
    subHeader({
      title: lot.lot_number,
      eyebrow: itemName ? `${itemCode} · ${itemName}` : itemCode,
      backHref: lot.lot_kind === 'material' ? '#/stock' : '#/stock/fg',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      label,
      balanceSection,
      actions.length ? element('div', { className: 'button-row no-print' }, actions) : null,
      lot.lot_kind === 'fg' &&
      manualFg &&
      canWrite(position, 'fg_manual') &&
      balances.some((row) => row.location_type === 'fg')
        ? renderFgDispatch({ lot, levels, balances, context, reload })
        : null,
      lot.status === 'rejected' &&
      canWrite(position, 'supplier_returns') &&
      balances.some((row) => row.location_type === 'quarantine')
        ? renderSupplierReturn({ lot, context, reload })
        : null,
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'รูปตอนรับ' }),
        photoGallery(photos) ??
          element('div', {
            className: 'muted',
            text: 'ไม่มีรูป (หรือตำแหน่งนี้ไม่มีสิทธิ์ดูรูปที่อาจเห็นชื่อสาร)',
          }),
      ]),
      history,
      createTagEditor({
        dataService: context.dataService,
        entityType: 'lot',
        entityId: lotId,
        profile: context.sessionStore.getState().profile,
      }),
    ])
  );
}

function renderFgDispatch({ lot, levels, balances, context, reload }) {
  const available = balances
    .filter((row) => row.location_type === 'fg')
    .reduce((sum, row) => sum + Number(row.quantity), 0);
  const levelSelect = element(
    'select',
    { attributes: { 'aria-label': 'หน่วย' } },
    levels.map((row) =>
      element('option', { text: row.unit_name, attributes: { value: String(row.level) } })
    )
  );
  levelSelect.value = String(levels.at(-1)?.level ?? 1);
  const quantityInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': 'จำนวน',
    },
  });
  const reasonSelect = element(
    'select',
    { attributes: { 'aria-label': 'เหตุผล' } },
    FG_DISPATCH_REASONS.map((reason) =>
      element('option', { text: reason.label, attributes: { value: reason.value } })
    )
  );
  const noteInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'หมายเหตุ เช่น ลูกค้า/ทะเบียนรถ',
      'aria-label': 'หมายเหตุ',
    },
  });
  const photos = createPhotoInput({ label: 'รูปตอนส่ง' });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-accent',
    text: 'ส่งขออนุมัติส่งออก FG',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    const baseQuantity = levels.length
      ? Number(quantityInput.value) *
        baseUnitsPerLevel(
          levels.map((row) => ({
            level: row.level,
            unitName: row.unit_name,
            unitsPerLevelBelow: row.units_per_level_below,
          })),
          Number(levelSelect.value)
        )
      : Number(quantityInput.value);
    if (!(baseQuantity > 0)) return message.showError('กรอกจำนวน');
    if (baseQuantity > available)
      return message.showError(`เกินยอดในคลัง FG (${formatFgQuantity(levels, available)})`);
    if (reasonSelect.value !== 'waste' && lot.status !== 'released')
      return message.showError('Lot นี้ยังไม่ผ่าน QC FG');
    setBusy(button, true);
    const uploaded = photos.getFiles().length
      ? await uploadPhotos(context.dataService, photos.getFiles(), {
          entityType: 'fg_dispatch_request',
          restricted: false,
        })
      : { ok: true, paths: [] };
    const result = uploaded.ok
      ? await context.dataService.rpc('request_fg_dispatch', {
          target_lot_id: lot.id,
          base_quantity: baseQuantity,
          reason: reasonSelect.value,
          note: noteInput.value.trim() || null,
          photo_paths: uploaded.paths,
          device: navigator.userAgent,
        })
      : uploaded;
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('fg_dispatch_pending', {
      documentNumber: lot.lot_number,
      link: `#/stock/fg-dispatches/${result.data.id}`,
    });
    window.alert('ส่งขออนุมัติแล้ว — ยอด FG จะตัดเมื่อผู้จัดการ/ผู้บริหารอนุมัติ');
    reload();
  });
  return element('details', { className: 'card no-print' }, [
    element('summary', { className: 'button is-compact', text: 'ส่งออกจากคลัง FG (ชั่วคราว)' }),
    element('div', { className: 'form' }, [
      element(
        'div',
        { className: 'formula-row', style: { 'grid-template-columns': 'minmax(0, 1fr) 110px' } },
        [quantityInput, levelSelect]
      ),
      reasonSelect,
      noteInput,
      photos.element,
      element('div', {
        className: 'muted',
        text: 'ต้องผู้จัดการ/ผู้บริหารอนุมัติก่อนตัดสต็อก · ชั่วคราวจนกว่าใบส่งของเฟส 3 จะมา · ของเสียย้ายเข้าห้องของเสีย/ทำลาย',
      }),
      button,
      message.element,
    ]),
  ]);
}

function renderSupplierReturn({ lot, context, reload }) {
  const noteInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เลขใบคืน / ผู้มารับ (บังคับ)',
      'aria-label': 'หมายเหตุการส่งคืน',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-danger',
    text: 'บันทึกส่งคืน Supplier',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!noteInput.value.trim()) return message.showError('ใส่เลขใบคืน/ผู้มารับ');
    setBusy(button, true);
    const result = await context.dataService.rpc('return_lot_to_supplier', {
      target_lot_id: lot.id,
      note: noteInput.value.trim(),
      device: navigator.userAgent,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('section', { className: 'card no-print' }, [
    element('div', {
      className: 'callout tone-red',
      text: 'Lot นี้ QC ไม่ผ่าน ค้างอยู่ห้องกักกัน — ส่งคืน Supplier แล้วบันทึกที่นี่',
    }),
    noteInput,
    button,
    message.element,
  ]);
}
