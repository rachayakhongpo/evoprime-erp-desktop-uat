/**
 * คืนของ / ปรับยอด / ย้ายห้อง / นับ FG สิ้นวัน (mockup 12)
 * route: #/stock/adjust · #/stock/adjust/:mode · #/stock/adjust/:mode/:lotId
 *   mode: return = คืนจาก WIP → คลัง · count = ปรับยอด/นับสต็อก · transfer = ย้ายห้อง · fg-count = นับ FG สิ้นวัน
 * ตารางที่ใช้: v_stock_lots, storage_locations, inventory_settings, v_material_stock, v_fg_stock_summary,
 *              sku_packaging_levels, v_fg_stock_confirmations + ฟังก์ชัน return_from_wip / request_stock_adjustment /
 *              transfer_stock / confirm_fg_count
 * กติกาสำคัญ:
 *  - คืนจาก WIP: Lot เดิม ชั่งจริง · ส่วนต่าง = "สูญเสียระหว่างผลิต" ของ Batch · รูปบังคับ · เหตุผล
 *  - ปรับยอด: ส่วนต่าง ≤ เกณฑ์ (ตั้งค่า 2%) คลังบันทึกเองได้ · เกิน → ผู้จัดการ/ผู้บริหารอนุมัติ (การ์ดในงานของฉัน)
 *  - ย้าย WIP → WIP / ทิ้งเป็นของเสีย = ผู้จัดการหรือผู้บริหาร (Blueprint 3, 4.7)
 *  - นับ FG: ตรงทุก SKU → "ยืนยันยอดสิ้นวัน" (ไม่สร้าง movement) · ไม่ตรง → ปรับยอดตามกติกาเดียวกัน
 *  - ทุกการปรับเป็น movement ใหม่ ระบุผู้ทำ เวลา เหตุผล รูป — ย้อนดูได้ตลอด ไม่ทับยอดเดิม
 */
import { uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { formatThaiDateTime } from '../../shared/utils/thai-format.js';
import {
  ADJUSTMENT_REASONS,
  describeAdjustment,
  describeReturn,
  formatFgQuantity,
  LOCATION_TYPE_LABELS,
  quantityText,
  RETURN_REASONS,
} from './inventory-helpers.js';

const MODES = [
  { key: 'return', label: 'คืนจาก WIP → คลัง' },
  { key: 'count', label: 'ปรับยอด / นับสต็อก' },
  { key: 'transfer', label: 'ย้ายห้อง' },
  { key: 'fg-count', label: 'นับ FG สิ้นวัน' },
];

export async function renderStockAdjustPage(container, { mode = 'return', lotId }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const [lotResult, locationResult, settingsResult] = await Promise.all([
    dataService.list('v_stock_lots', { order: [['lot_number', true]] }),
    dataService.list('storage_locations', {
      filters: [['is_active', 'eq', true]],
      order: [['sort_order', true]],
    }),
    dataService.list('inventory_settings'),
  ]);
  const shared = {
    context,
    position,
    lots: lotResult.data ?? [],
    locations: locationResult.data ?? [],
    settings: settingsResult.data?.[0] ?? { adjustment_auto_approve_percent: 2 },
    lotId,
  };
  const modeLinks = MODES.map((item) =>
    element('a', {
      text: item.label,
      attributes: {
        href: `#/stock/adjust/${item.key}`,
        role: 'button',
        'aria-pressed': String(item.key === mode),
      },
    })
  );
  const builders = {
    return: renderReturnForm,
    count: renderCountForm,
    transfer: renderTransferForm,
    'fg-count': renderFgCountForm,
  };
  const body = await (builders[mode] ?? renderReturnForm)(shared);
  container.append(
    subHeader({
      title: 'คืนของ / ปรับยอด',
      eyebrow: 'คลังสินค้า',
      backHref: '#/stock',
      below: [element('div', { className: 'segmented' }, modeLinks)],
    }),
    pageBody([
      body,
      element('div', {
        className: 'muted',
        text: 'ทุกการปรับยอดเป็นรายการ movement ใหม่ ระบุผู้ทำ เวลา เหตุผล รูป — ย้อนดูได้ตลอด ไม่ทับยอดเดิม',
      }),
    ])
  );
}

// ---------------------------------------------------------------------
// ชิ้นส่วนร่วม
// ---------------------------------------------------------------------
function chipChoices(options, { initial = null, onChange = () => {} } = {}) {
  let value = initial;
  const buttons = options.map((option) =>
    element('button', {
      className: 'chip-choice',
      text: option.label,
      attributes: { type: 'button', 'aria-pressed': String(option.value === value) },
      on: {
        click: () => {
          value = option.value;
          buttons.forEach((button, index) =>
            button.setAttribute('aria-pressed', String(options[index].value === value))
          );
          onChange(value);
        },
      },
    })
  );
  return { element: element('div', { className: 'chip-choices' }, buttons), getValue: () => value };
}

const field = (label, control) =>
  element('div', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    control,
  ]);
const lotLabel = (lot) =>
  `${lot.lot_number} · ${lot.location_code} ${quantityText(lot.quantity, lot.stock_unit ?? '')}`;
const deviceText = () => navigator.userAgent;

async function uploadThen(dataService, photos, restricted, call) {
  const uploaded = photos.getFiles().length
    ? await uploadPhotos(dataService, photos.getFiles(), {
        entityType: 'stock_movement',
        restricted,
      })
    : { ok: true, paths: [] };
  return uploaded.ok ? call(uploaded.paths) : uploaded;
}

/** หลังยอดลด: สารต่ำกว่าจุดสั่ง → แจ้งจัดซื้อ (จุดเรียก LINE) */
async function notifyIfBelowReorder(dataService, lot) {
  if (!lot?.material_id) return;
  const result = await dataService.list('v_material_stock', {
    filters: [['material_id', 'eq', lot.material_id]],
  });
  const material = result.data?.[0];
  if (material?.is_below_reorder) {
    await notifyEvent('stock_below_reorder', {
      documentNumber: material.material_code,
      link: '#/stock',
      message: `ใช้ได้ ${material.available_quantity} ${material.stock_unit}`,
    });
  }
}

// ---------------------------------------------------------------------
// คืนจาก WIP → คลัง
// ---------------------------------------------------------------------
function renderReturnForm({ context, position, lots, locations, lotId }) {
  const { dataService } = context;
  const wipLots = lots.filter((lot) => lot.location_type === 'wip' && lot.lot_kind === 'material');
  if (!canWrite(position, 'stock_operations')) return emptyState('ตำแหน่งนี้คืนของไม่ได้');
  if (!wipLots.length) return emptyState('ไม่มีของค้างใน WIP');
  const managerActions = canWrite(position, 'stock_manager_actions');
  const preselected = wipLots.find((lot) => lot.lot_id === lotId) ?? wipLots[0];
  const wipRooms = [...new Map(wipLots.map((lot) => [lot.location_id, lot])).values()];
  let fromId = preselected.location_id;

  const lotSelect = element('select', { attributes: { 'aria-label': 'Lot' } });
  const weighedInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': 'น้ำหนักชั่งจริง',
    },
  });
  const preview = element('div', { className: 'callout tone-teal' });
  const noteInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'ระบุเหตุผลเพิ่ม (บังคับเมื่อเลือก "อื่น ๆ")',
      'aria-label': 'หมายเหตุ',
    },
  });
  const photos = createPhotoInput({ label: 'รูปถุง/ป้าย Lot ก่อนเก็บเข้าชั้น', required: true });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-accent is-large',
    attributes: { type: 'button' },
  });
  const selectedLot = () =>
    wipLots.find((lot) => lot.lot_id === lotSelect.value && lot.location_id === fromId);

  const destinations = locations.filter(
    (location) =>
      location.location_type === 'main' ||
      (managerActions && ['wip', 'scrap'].includes(location.location_type))
  );
  const toChoice = chipChoices(
    destinations.map((location) => ({
      value: location.id,
      label: location.location_type === 'wip' ? location.code : location.name,
    })),
    {
      initial: destinations.find((location) => location.location_type === 'main')?.id ?? null,
      onChange: () => update(),
    }
  );
  const reasonChoice = chipChoices(
    RETURN_REASONS.map((reason) => ({ value: reason, label: reason })),
    { initial: RETURN_REASONS[0] }
  );

  const fillLots = () => {
    replaceChildren(
      lotSelect,
      wipLots
        .filter((lot) => lot.location_id === fromId)
        .map((lot) =>
          element('option', {
            text: `${lot.lot_number} · ใน WIP ${quantityText(lot.quantity, lot.stock_unit)}`,
            attributes: { value: lot.lot_id },
          })
        )
    );
    if (fromId === preselected.location_id) lotSelect.value = preselected.lot_id;
  };
  const update = () => {
    const lot = selectedLot();
    if (!lot) return;
    const weighed = weighedInput.value === '' ? Number(lot.quantity) : Number(weighedInput.value);
    const result = describeReturn({
      expected: Number(lot.quantity),
      weighed,
      unit: lot.stock_unit,
    });
    preview.textContent = result.text;
    preview.className = `callout ${result.valid ? 'tone-teal' : 'tone-red'}`;
    const destination = locations.find((location) => location.id === toChoice.getValue());
    saveButton.textContent = `บันทึกคืน ${quantityText(weighed, lot.stock_unit)} เข้า${destination?.name ?? ''}`;
  };
  const fromChoice = chipChoices(
    wipRooms.map((lot) => ({
      value: lot.location_id,
      label: `${lot.location_code}${lot.production_order_number ? ` (${lot.production_order_number})` : ''}`,
    })),
    {
      initial: fromId,
      onChange: (value) => {
        fromId = value;
        fillLots();
        update();
      },
    }
  );
  fillLots();
  lotSelect.addEventListener('change', update);
  weighedInput.addEventListener('input', update);
  update();

  saveButton.addEventListener('click', async () => {
    message.clear();
    const lot = selectedLot();
    if (!lot || weighedInput.value === '')
      return message.showError('เลือก Lot และกรอกน้ำหนักชั่งจริง');
    const reason = reasonChoice.getValue();
    if (reason === 'อื่น ๆ (ระบุ)' && !noteInput.value.trim())
      return message.showError('ระบุเหตุผล');
    if (!photos.getFiles().length) return message.showError('ถ่ายรูปถุง/ป้าย Lot (บังคับ)');
    setBusy(saveButton, true);
    const result = await uploadThen(dataService, photos, true, (paths) =>
      dataService.rpc('return_from_wip', {
        target_lot_id: lot.lot_id,
        source_location_id: fromId,
        destination_location_id: toChoice.getValue(),
        weighed_quantity: Number(weighedInput.value),
        reason: reason === 'อื่น ๆ (ระบุ)' ? noteInput.value.trim() : reason,
        note: noteInput.value.trim() || null,
        photo_paths: paths,
        device: deviceText(),
      })
    );
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.hash = `#/stock/lots/${lot.lot_id}`;
  });

  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'คืนของเหลือจากห้องผลิต' }),
    element('div', {
      className: 'muted',
      text: 'ปิด Batch แล้วของเหลือใน WIP ต้องคืนเข้าคลังหลัก (ยังเป็น Lot เดิม) หรือย้ายไป WIP ของสินค้าอื่นที่ใช้สารเดียวกัน',
    }),
    field('จากห้อง', fromChoice.element),
    field('ไปห้อง', toChoice.element),
    managerActions
      ? null
      : element('div', {
          className: 'muted',
          text: 'ย้ายไป WIP อื่น / ของเสีย: ผู้จัดการหรือผู้บริหาร',
        }),
    field('Lot (สแกน QR ได้จากหน้าสต็อก)', lotSelect),
    field('น้ำหนักชั่งจริง', weighedInput),
    preview,
    field('เหตุผล', reasonChoice.element),
    noteInput,
    photos.element,
    message.element,
    saveButton,
  ]);
}

// ---------------------------------------------------------------------
// ปรับยอด / นับสต็อก
// ---------------------------------------------------------------------
function renderCountForm({ context, position, lots, settings, lotId }) {
  const { dataService } = context;
  if (!canWrite(position, 'stock_operations')) return emptyState('ตำแหน่งนี้ปรับยอดไม่ได้');
  const countable = lots.filter((lot) => lot.location_type !== 'scrap');
  if (!countable.length) return emptyState('ยังไม่มี Lot ในคลัง');
  const threshold = Number(settings.adjustment_auto_approve_percent);
  const lotSelect = element(
    'select',
    { attributes: { 'aria-label': 'Lot และห้อง' } },
    countable.map((lot, index) =>
      element('option', { text: lotLabel(lot), attributes: { value: String(index) } })
    )
  );
  const preselectedIndex = countable.findIndex((lot) => lot.lot_id === lotId);
  if (preselectedIndex >= 0) lotSelect.value = String(preselectedIndex);
  const systemLine = element('div', { className: 'card-row' });
  const countedInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': 'นับจริง',
    },
  });
  const preview = element('div', { className: 'callout tone-teal', attributes: { hidden: true } });
  const reasonChoice = chipChoices(ADJUSTMENT_REASONS, { initial: 'weighing_error' });
  const noteInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'หมายเหตุ (บังคับเมื่อเลือก "อื่น ๆ")',
      'aria-label': 'หมายเหตุ',
    },
  });
  const photos = createPhotoInput({ label: 'รูปประกอบการนับ', required: true });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary is-large',
    text: 'บันทึกปรับยอด',
    attributes: { type: 'button' },
  });
  const selected = () => countable[Number(lotSelect.value)];
  const unitOf = (lot) => lot.stock_unit ?? 'หน่วย';

  const update = () => {
    const lot = selected();
    replaceChildren(systemLine, [
      element('strong', { text: lot.lot_number }),
      element('span', {
        text: `ระบบ ${quantityText(lot.quantity, unitOf(lot))} · ${lot.location_name}`,
      }),
    ]);
    if (countedInput.value === '') {
      preview.hidden = true;
      saveButton.textContent = 'บันทึกปรับยอด';
      return;
    }
    const result = describeAdjustment({
      systemQuantity: Number(lot.quantity),
      countedQuantity: Number(countedInput.value),
      thresholdPercent: threshold,
      unit: unitOf(lot),
    });
    preview.hidden = false;
    preview.textContent = result.text;
    preview.className = `callout ${result.needsApproval ? 'tone-gold' : 'tone-teal'}`;
    saveButton.textContent = result.needsApproval ? 'ส่งขออนุมัติปรับยอด' : 'บันทึกปรับยอด';
  };
  lotSelect.addEventListener('change', update);
  countedInput.addEventListener('input', update);
  update();

  saveButton.addEventListener('click', async () => {
    message.clear();
    const lot = selected();
    if (countedInput.value === '') return message.showError('กรอกยอดนับจริง');
    if (Number(countedInput.value) === Number(lot.quantity))
      return message.showError('นับได้ตรงกับระบบ ไม่ต้องปรับยอด');
    if (reasonChoice.getValue() === 'other' && !noteInput.value.trim())
      return message.showError('ระบุสาเหตุ');
    if (!photos.getFiles().length) return message.showError('ถ่ายรูปอย่างน้อย 1 รูป');
    setBusy(saveButton, true);
    const uploaded = await uploadPhotos(dataService, photos.getFiles(), {
      entityType: 'stock_adjustment',
      restricted: lot.lot_kind === 'material',
    });
    const result = uploaded.ok
      ? await dataService.rpc('request_stock_adjustment', {
          target_lot_id: lot.lot_id,
          target_location_id: lot.location_id,
          counted_quantity: Number(countedInput.value),
          reason_code: reasonChoice.getValue(),
          note: noteInput.value.trim() || null,
          photo_paths: uploaded.paths,
          device: deviceText(),
        })
      : uploaded;
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (result.data.status === 'pending_approval') {
      await notifyEvent('stock_adjustment_pending', {
        documentNumber: lot.lot_number,
        link: `#/stock/adjustments/${result.data.id}`,
        message: `ส่วนต่าง ${result.data.difference_percent}%`,
      });
      window.alert('ส่งขออนุมัติแล้ว — ยอดจะเปลี่ยนเมื่อผู้จัดการ/ผู้บริหารอนุมัติ');
    } else if (result.data.difference_quantity < 0) await notifyIfBelowReorder(dataService, lot);
    window.location.hash = `#/stock/lots/${lot.lot_id}`;
  });

  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ปรับยอด / นับสต็อก' }),
    field('Lot (เลือกห้องที่นับ)', lotSelect),
    systemLine,
    field('นับจริง', countedInput),
    preview,
    field('สาเหตุ', reasonChoice.element),
    noteInput,
    photos.element,
    element('div', {
      className: 'muted',
      text: `ส่วนต่างไม่เกิน ${threshold}% คลังบันทึกเองได้ · เกินต้องผู้จัดการ/ผู้บริหารอนุมัติ (การ์ดในงานของฉัน)`,
    }),
    message.element,
    saveButton,
  ]);
}

// ---------------------------------------------------------------------
// ย้ายห้อง
// ---------------------------------------------------------------------
function renderTransferForm({ context, position, lots, locations, lotId }) {
  const { dataService } = context;
  if (!canWrite(position, 'stock_operations')) return emptyState('ตำแหน่งนี้ย้ายห้องไม่ได้');
  const movable = lots.filter(
    (lot) =>
      lot.status === 'released' &&
      ['main', 'wip', 'fg', 'awaiting_packing'].includes(lot.location_type)
  );
  if (!movable.length) return emptyState('ไม่มี Lot ที่ย้ายได้ (ต้องผ่าน QC แล้ว)');
  const managerActions = canWrite(position, 'stock_manager_actions');
  const lotSelect = element(
    'select',
    { attributes: { 'aria-label': 'Lot และห้องต้นทาง' } },
    movable.map((lot, index) =>
      element('option', { text: lotLabel(lot), attributes: { value: String(index) } })
    )
  );
  const preselectedIndex = movable.findIndex((lot) => lot.lot_id === lotId);
  if (preselectedIndex >= 0) lotSelect.value = String(preselectedIndex);
  const destinationSelect = element('select', { attributes: { 'aria-label': 'ไปห้อง' } });
  const quantityInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': 'จำนวน',
    },
  });
  const reasonInput = element('input', {
    attributes: { type: 'text', placeholder: 'เหตุผล เช่น จัดชั้นใหม่', 'aria-label': 'เหตุผล' },
  });
  const photos = createPhotoInput({ label: 'รูป (ไม่บังคับ)' });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary is-large',
    text: 'บันทึกย้ายห้อง',
    attributes: { type: 'button' },
  });
  const selected = () => movable[Number(lotSelect.value)];
  const fillDestinations = () => {
    const lot = selected();
    const allowedTypes = lot.lot_kind === 'fg' ? ['fg', 'awaiting_packing'] : ['main', 'wip'];
    if (managerActions) allowedTypes.push('scrap');
    const options = locations.filter(
      (location) =>
        location.id !== lot.location_id &&
        allowedTypes.includes(location.location_type) &&
        (managerActions || !(lot.location_type === 'wip' && location.location_type === 'wip'))
    );
    replaceChildren(
      destinationSelect,
      options.map((location) =>
        element('option', {
          text: `${location.name} (${LOCATION_TYPE_LABELS[location.location_type]})`,
          attributes: { value: location.id },
        })
      )
    );
    quantityInput.value = String(Number(lot.quantity));
  };
  lotSelect.addEventListener('change', fillDestinations);
  fillDestinations();

  saveButton.addEventListener('click', async () => {
    message.clear();
    const lot = selected();
    if (!destinationSelect.value) return message.showError('เลือกห้องปลายทาง');
    if (!(Number(quantityInput.value) > 0)) return message.showError('กรอกจำนวน');
    if (!reasonInput.value.trim()) return message.showError('ใส่เหตุผลการย้าย');
    setBusy(saveButton, true);
    const result = await uploadThen(dataService, photos, lot.lot_kind === 'material', (paths) =>
      dataService.rpc('transfer_stock', {
        target_lot_id: lot.lot_id,
        source_location_id: lot.location_id,
        destination_location_id: destinationSelect.value,
        moved_quantity: Number(quantityInput.value),
        reason: reasonInput.value.trim(),
        note: null,
        photo_paths: paths,
        device: deviceText(),
      })
    );
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (lot.location_type === 'main') await notifyIfBelowReorder(dataService, lot);
    window.location.hash = `#/stock/lots/${lot.lot_id}`;
  });

  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ย้ายห้อง' }),
    field('Lot · ห้องต้นทาง', lotSelect),
    field('ไปห้อง', destinationSelect),
    field('จำนวน', quantityInput),
    reasonInput,
    photos.element,
    managerActions
      ? null
      : element('div', {
          className: 'muted',
          text: 'ย้าย WIP → WIP และทิ้งเป็นของเสีย: ผู้จัดการหรือผู้บริหาร',
        }),
    message.element,
    saveButton,
  ]);
}

// ---------------------------------------------------------------------
// นับ FG สิ้นวัน
// ---------------------------------------------------------------------
async function renderFgCountForm({ context, position, lots }) {
  const { dataService } = context;
  const [summaryResult, levelResult, historyResult] = await Promise.all([
    dataService.list('v_fg_stock_summary', { order: [['sku_code', true]] }),
    dataService.list('sku_packaging_levels'),
    dataService.list('v_fg_stock_confirmations', { order: [['created_at', false]], limit: 30 }),
  ]);
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);
  const summaries = (summaryResult.data ?? []).filter((row) => row.current_quantity > 0);
  const writable = canWrite(position, 'stock_operations');
  const message = createMessage();
  const confirmButton = element('button', {
    className: 'button is-teal is-large',
    text: 'ยืนยันยอดสิ้นวัน',
    attributes: { type: 'button' },
  });

  const rows = summaries.map((summary) => {
    const levels = [...(levelsBySku[summary.sku_id] ?? [])].sort(
      (first, second) => first.level - second.level
    );
    const top = levels.at(-1);
    const perTop = levels.reduce((product, level) => product * level.units_per_level_below, 1);
    const topInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'numeric',
        min: '0',
        step: '1',
        'aria-label': `${summary.sku_code} ${top?.unit_name ?? ''}`,
      },
    });
    const baseInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'numeric',
        min: '0',
        step: '1',
        'aria-label': `${summary.sku_code} ${levels[0]?.unit_name ?? 'หน่วย'}`,
      },
    });
    const status = element('div', { className: 'muted' });
    const counted = () =>
      topInput.value === '' && baseInput.value === ''
        ? null
        : Number(topInput.value || 0) * (top ? perTop : 1) + Number(baseInput.value || 0);
    const adjustLot = lots.find(
      (lot) => lot.sku_id === summary.sku_id && lot.location_type === 'fg'
    );
    const update = () => {
      const value = counted();
      if (value === null) {
        status.textContent = 'ยังไม่ได้นับ';
        status.style.color = '';
        return;
      }
      const difference = value - Number(summary.current_quantity);
      status.textContent =
        difference === 0
          ? 'ตรงกับระบบ ✓'
          : `ไม่ตรง (ต่าง ${difference > 0 ? '+' : ''}${difference}) — ปรับยอดตาม Lot ก่อน`;
      status.style.color = difference === 0 ? 'var(--color-teal)' : 'var(--color-red)';
    };
    [topInput, baseInput].forEach((input) => input.addEventListener('input', update));
    update();
    const element_ = element('div', { className: 'card' }, [
      element('div', { className: 'list-item-main' }, [
        element('strong', { text: `${summary.sku_code} ${summary.sku_name}` }),
        element('span', {
          className: 'muted',
          text: `ระบบ ${formatFgQuantity(levels, summary.current_quantity)}`,
        }),
      ]),
      element('div', { className: 'field-grid' }, [
        top && levels.length > 1 ? field(`นับจริง (${top.unit_name})`, topInput) : null,
        field(`เศษ (${levels[0]?.unit_name ?? 'หน่วย'})`, baseInput),
      ]),
      status,
      adjustLot && writable
        ? element('a', {
            className: 'button is-compact',
            text: 'ปรับยอด Lot FG',
            attributes: { href: `#/stock/adjust/count/${adjustLot.lot_id}` },
          })
        : null,
    ]);
    return { summary, counted, element: element_ };
  });

  confirmButton.addEventListener('click', async () => {
    message.clear();
    const entries = rows.map((row) => ({ row, value: row.counted() }));
    if (entries.some((entry) => entry.value === null))
      return message.showError('นับให้ครบทุก SKU ก่อนยืนยัน');
    const mismatch = entries.find(
      (entry) => entry.value !== Number(entry.row.summary.current_quantity)
    );
    if (mismatch)
      return message.showError(`${mismatch.row.summary.sku_code} ไม่ตรงระบบ — บันทึกปรับยอดก่อน`);
    setBusy(confirmButton, true);
    const result = await dataService.rpc('confirm_fg_count', {
      counts: entries.map((entry) => ({
        sku_id: entry.row.summary.sku_id,
        counted_base_units: entry.value,
      })),
      note: null,
      device: deviceText(),
    });
    setBusy(confirmButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.reload();
  });

  return element('div', { className: 'list' }, [
    element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'นับสต็อก FG สิ้นวัน' }),
      element('div', {
        className: 'muted',
        text: 'กรอกยอดนับจริงต่อ SKU · ตรงทุกตัว → ยืนยัน (บันทึกผู้ยืนยัน+เวลา ไม่สร้าง movement) · ไม่ตรง → ปรับยอดตามกติกา 2%',
      }),
    ]),
    ...(rows.length
      ? rows.map((row) => row.element)
      : [emptyState(summaryResult.ok ? 'ไม่มีสินค้า FG ในคลัง' : summaryResult.errorMessage)]),
    message.element,
    writable && rows.length ? confirmButton : null,
    element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'ประวัติการยืนยันยอด' }),
      ...((historyResult.data ?? []).length
        ? historyResult.data.map((row) =>
            element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
              element('span', {
                text: `${row.sku_code} · ${formatFgQuantity(levelsBySku[row.sku_id], row.counted_base_units)}`,
              }),
              element('span', {
                className: 'muted',
                text: `${row.confirmed_by_name ?? ''} · ${formatThaiDateTime(row.created_at)}`,
              }),
            ])
          )
        : [element('div', { className: 'muted', text: 'ยังไม่เคยยืนยัน' })]),
    ]),
  ]);
}
