/**
 * ปิด Batch — รายงานผลผลิต (mockup 08-batch-report · ยืนยัน 24 พ.ย.)
 * route: #/batches/:id/close (ฝ่ายผลิต ผู้จัดการ ผู้บริหาร)
 * ลำดับบนหน้า: ปริมาณที่ผลิตได้ (ซอง/กล่อง/ลัง → Yield) → ของเสีย (ไม่มี / มี + รายการ) → ใช้สารจริง vs สูตร (Code)
 *              → ปัญหา/หมายเหตุ → ปุ่ม "ปิด Batch → ส่งรอแพ็ค"
 * ตารางที่ใช้: v_production_batches, v_production_orders, sku_packaging_levels, v_batch_steps, batch_fill_rounds,
 *              v_batch_material_usage, v_stock_lots (WIP), inventory_settings, v_production_issues
 *              + close_production_batch()
 * กติกาสำคัญ:
 *  - ปิดได้เมื่อขั้นบรรจุผ่าน QC แล้ว · Yield = ได้จริง ÷ เป้า (ซองต่อ Batch ของ BOM)
 *  - ได้จริงต่างจากรอบบรรจุรวม → ต้องใส่เหตุผล · "ไม่มีของเสีย" ไม่ต้องกรอกรายการ
 *  - ของเสียที่เลือก Lot → ตัดจาก WIP เข้าห้องของเสีย · ผงผสมแล้วไม่ต้องเลือก Lot (ตัดสต็อกไปตอนชั่งแล้ว)
 *  - ผลผลิต → Lot WIP-FG ในห้องรอแพ็ค · ส่วนเกินที่เหลือยังอยู่ใน WIP (คืนคลังจากหน้าใบสั่งผลิต)
 *  - ฝ่ายผลิตเห็น Code + ปริมาณเท่านั้น (Blueprint 11.2)
 */
import { uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { formatFgQuantity, quantityText } from '../warehouse/inventory-helpers.js';
import {
  computeYield,
  DEFAULT_YIELD_ALERT_PERCENT,
  describeUsageDifference,
  estimateWastePercent,
  levelQuantityToBaseUnits,
  validateWasteRows,
  WASTE_TYPES,
  wasteTypeOf,
} from './batch-close-helpers.js';

const field = (label, control) =>
  element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    control,
  ]);

export async function renderBatchClosePage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const batchResult = await dataService.getById('v_production_batches', id);
  const batch = batchResult.data;
  const back = `#/batches/${id}`;
  if (!batch) {
    container.append(
      subHeader({ title: 'ปิด Batch', backHref: '#/production' }),
      pageBody([emptyState(batchResult.errorMessage ?? 'ไม่พบ Batch')])
    );
    return;
  }
  if (batch.status !== 'awaiting_close' || !canWrite(position, 'production_close')) {
    container.append(
      subHeader({ title: `ปิด Batch ${batch.batch_number}`, backHref: back }),
      pageBody([
        emptyState(
          batch.status === 'closed'
            ? 'Batch นี้ปิดแล้ว — ดูรายงาน Batch'
            : !canWrite(position, 'production_close')
              ? 'ปิด Batch ได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร'
              : 'ปิด Batch ได้เมื่อขั้นบรรจุผ่าน QC แล้ว'
        ),
        batch.status === 'closed'
          ? element('a', {
              className: 'button is-primary',
              text: 'เปิดรายงาน Batch',
              attributes: { href: `#/batches/${id}/report` },
            })
          : null,
      ])
    );
    return;
  }

  const [orderResult, levelResult, stepResult, usageResult, settingsResult, issueResult, wipLots] =
    await Promise.all([
      dataService.getById('v_production_orders', batch.production_order_id),
      dataService.list('sku_packaging_levels', {
        filters: [['sku_id', 'eq', batch.sku_id]],
        order: [['level', true]],
      }),
      dataService.list('v_batch_steps', { filters: [['batch_id', 'eq', id]] }),
      dataService.list('v_batch_material_usage', {
        filters: [['batch_id', 'eq', id]],
        order: [['material_code', true]],
      }),
      dataService.list('inventory_settings'),
      dataService.list('v_production_issues', { filters: [['batch_id', 'eq', id]] }),
      loadWipLots(dataService, batch.production_order_id),
    ]);
  const order = orderResult.data;
  const levels = levelResult.data ?? [];
  const settings = settingsResult.data?.[0] ?? {};
  const alertPercent = settings.yield_alert_percent ?? DEFAULT_YIELD_ALERT_PERCENT;
  const target = order ? Number(order.planned_base_units) / Number(order.planned_batch_count) : 0;
  const fillingStep = (stepResult.data ?? []).find((step) => step.step_type === 'filling');
  const fillResult = fillingStep
    ? await dataService.list('batch_fill_rounds', {
        filters: [['batch_step_id', 'eq', fillingStep.id]],
      })
    : { data: [] };
  const fills = fillResult.data ?? [];
  const recorded = fills.reduce((sum, fill) => sum + Number(fill.filled_units), 0);
  const recordedWasteUnits = fills.reduce((sum, fill) => sum + Number(fill.waste_units), 0);
  const recordedWastePowder = fills.reduce(
    (sum, fill) => sum + Number(fill.waste_powder_quantity),
    0
  );
  const usage = usageResult.data ?? [];
  const packagingMaterialIds = usage
    .filter((row) => row.usage_kind === 'packaging')
    .map((row) => row.material_id);
  const formulaMaterialIds = usage
    .filter((row) => row.usage_kind === 'formula')
    .map((row) => row.material_id);
  const message = createMessage();

  // ---------------- ปริมาณที่ผลิตได้ ----------------
  const sortedLevels = [...levels].sort((first, second) => first.level - second.level);
  const unitChoices = sortedLevels.length
    ? sortedLevels.map((row) => ({ level: row.level, name: row.unit_name }))
    : [{ level: 1, name: 'หน่วย' }];
  let selectedLevel = 1;
  const quantityInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'numeric',
      min: '0',
      step: '1',
      'aria-label': 'จำนวนที่ได้',
    },
  });
  quantityInput.value = String(recorded);
  const unitButtons = unitChoices.map((choice) =>
    element('button', { text: choice.name, attributes: { type: 'button' } })
  );
  const quantityLabel = element('span', { className: 'field-label' });
  const conversionText = element('div', { className: 'card-subtitle' });
  const yieldChip = element('span');
  const differenceInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เช่น นับซ้ำได้น้อยกว่ารอบบรรจุ',
      'aria-label': 'เหตุผลที่ต่างจากรอบบรรจุ',
    },
  });
  const differenceField = field('ต่างจากรอบบรรจุรวม — เหตุผล (บังคับ)', differenceInput);
  const producedUnits = () =>
    levelQuantityToBaseUnits(levels, Number(quantityInput.value || 0), selectedLevel);
  const refreshQuantity = () => {
    unitButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(unitChoices[index].level === selectedLevel))
    );
    const unitName = unitChoices.find((choice) => choice.level === selectedLevel)?.name;
    quantityLabel.textContent = `จำนวน${unitName}ที่ได้`;
    const base = producedUnits();
    const result = computeYield(base ?? 0, target, alertPercent);
    conversionText.textContent =
      base === null
        ? 'ตั้งหน่วยบรรจุของ SKU ให้ครบก่อน'
        : `= ${formatFgQuantity(levels, base)} · เป้า ${formatNumber(target, 0)} → Yield ${formatNumber(result.percent)}%`;
    yieldChip.replaceChildren(
      statusChip(
        `Yield ${formatNumber(result.percent)}%${result.belowAlert ? ` ต่ำกว่า ${formatNumber(alertPercent)}%` : ''}`,
        result.belowAlert ? 'red' : 'teal'
      )
    );
    differenceField.hidden = base === recorded;
  };
  unitButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      const base = producedUnits();
      selectedLevel = unitChoices[index].level;
      // แปลงค่าที่กรอกไว้ไปหน่วยใหม่ (ปัดลง) — ตัวอย่าง 19,640 ซอง → 21 ลัง
      const perUnit = levelQuantityToBaseUnits(levels, 1, selectedLevel) || 1;
      if (base !== null) quantityInput.value = String(Math.floor(base / perUnit));
      refreshQuantity();
    })
  );
  quantityInput.addEventListener('input', refreshQuantity);

  const quantitySection = element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('h2', { className: 'card-section-title', text: 'ปริมาณที่ผลิตได้' }),
      yieldChip,
    ]),
    unitChoices.length > 1 ? element('div', { className: 'segmented' }, unitButtons) : null,
    element('label', { className: 'field' }, [quantityLabel, quantityInput]),
    conversionText,
    element('div', {
      className: 'muted',
      text: `รอบบรรจุรวม ${formatNumber(recorded, 0)} (${fills.length} รอบ)`,
    }),
    differenceField,
  ]);

  // ---------------- ของเสีย ----------------
  let noWaste = null;
  const wasteRows = [];
  const wasteList = element('div', { className: 'list' });
  const noneButton = element('button', {
    className: 'chip-choice',
    text: 'ไม่มีของเสีย',
    attributes: { type: 'button' },
  });
  const someButton = element('button', {
    className: 'chip-choice',
    text: 'มีของเสีย — กรอกรายการ',
    attributes: { type: 'button' },
  });
  const addWasteButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มรายการของเสีย',
    attributes: { type: 'button' },
  });
  const wasteBody = element('div', { className: 'list' }, [wasteList, addWasteButton]);
  const refreshWasteChoice = () => {
    noneButton.setAttribute('aria-pressed', String(noWaste === true));
    someButton.setAttribute('aria-pressed', String(noWaste === false));
    wasteBody.hidden = noWaste !== false;
  };
  const addWasteRow = (initial = {}) => {
    const row = createWasteRow(initial, {
      wipLots,
      packagingMaterialIds,
      formulaMaterialIds,
      onRemove: () => {
        wasteRows.splice(wasteRows.indexOf(row), 1);
        row.element.remove();
      },
    });
    wasteRows.push(row);
    wasteList.append(row.element);
  };
  noneButton.addEventListener('click', () => {
    noWaste = true;
    refreshWasteChoice();
  });
  someButton.addEventListener('click', () => {
    noWaste = false;
    if (!wasteRows.length) {
      // ตั้งต้นจากที่บันทึกไว้ตอนบรรจุ (แก้ได้)
      if (recordedWasteUnits > 0)
        addWasteRow({ wasteType: 'sachet', quantity: recordedWasteUnits });
      if (recordedWastePowder > 0)
        addWasteRow({ wasteType: 'powder', quantity: recordedWastePowder });
      if (!wasteRows.length) addWasteRow();
    }
    refreshWasteChoice();
  });
  addWasteButton.addEventListener('click', () => addWasteRow());
  refreshWasteChoice();

  const wasteSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ของเสีย' }),
    element('div', { className: 'chip-choices' }, [noneButton, someButton]),
    element('div', {
      className: 'muted',
      text:
        recordedWasteUnits || recordedWastePowder
          ? `ตอนบรรจุบันทึกไว้: ซองเสีย ${formatNumber(recordedWasteUnits, 0)} · ผงเสีย ${formatNumber(recordedWastePowder, 4)} kg`
          : 'เลือก "ไม่มีของเสีย" ได้เลย ไม่ต้องกรอกด้านล่าง',
    }),
    wasteBody,
  ]);

  // ---------------- ใช้สารจริง vs สูตร ----------------
  const tolerance = settings.weighing_tolerance_percent ?? 1;
  const wipCode = wipLots[0]?.location_code;
  const usageSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'สรุปการใช้สารจริง vs สูตร' }),
    ...(usage.length
      ? usage.map((row) => usageRow(row, tolerance))
      : [element('div', { className: 'muted', text: usageResult.errorMessage ?? 'ไม่มีข้อมูล' })]),
    element('div', {
      className: 'callout tone-teal',
      text: `ส่วนเกินที่เหลือยังอยู่ใน ${wipCode ?? 'WIP ของใบสั่งผลิต'} (คืนคลังจากหน้าใบสั่งผลิต) · ต้นทุนจริง Batch นี้คำนวณอัตโนมัติ (ผู้เห็นต้นทุนดูในรายงาน)`,
    }),
  ]);

  // ---------------- ปัญหา / หมายเหตุ ----------------
  const openIssues = (issueResult.data ?? []).filter((issue) => issue.status === 'open');
  const notesInput = element('textarea', {
    attributes: { rows: '3', 'aria-label': 'หมายเหตุ', placeholder: 'เช่น เครื่องผสมหยุด 15 นาที' },
  });
  const notesSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ปัญหาระหว่างผลิต / หมายเหตุ' }),
    openIssues.length
      ? element('div', {
          className: 'callout tone-gold',
          text: `ปัญหาที่ยังไม่ปิด ${openIssues.length} เรื่อง (ผู้จัดการปิดเรื่องได้ภายหลัง)`,
        })
      : null,
    notesInput,
  ]);

  // ---------------- ส่ง ----------------
  const submitButton = element('button', {
    className: 'button is-primary is-large',
    text: 'ปิด Batch → ส่งรอแพ็ค',
    attributes: { type: 'button' },
  });
  submitButton.addEventListener('click', async () => {
    message.clear();
    const base = producedUnits();
    if (base === null || !(base >= 0) || !Number.isInteger(base))
      return message.showError('กรอกจำนวนที่ผลิตได้');
    if (base !== recorded && !differenceInput.value.trim())
      return message.showError(
        `จำนวนต่างจากรอบบรรจุรวม (${formatNumber(recorded, 0)}) — ใส่เหตุผล`
      );
    const rows = wasteRows.map((row) => row.getValue());
    const wasteError = validateWasteRows(noWaste, rows);
    if (wasteError) return message.showError(wasteError);
    // ของเสียรวมเกินเกณฑ์ (ตั้งค่าคลัง ค่าเริ่มต้น 1%) → ทุกรายการต้องมีรูป (ฐานข้อมูลตรวจซ้ำ)
    const photoThreshold = Number(settings.waste_photo_threshold_percent ?? 1);
    if (!noWaste) {
      const packagingPerBatchByLot = {};
      for (const lot of wipLots) {
        const packagingRow = usage.find(
          (row) => row.usage_kind === 'packaging' && row.material_id === lot.material_id
        );
        if (packagingRow && recorded > 0)
          packagingPerBatchByLot[lot.lot_id] =
            (Number(packagingRow.target_quantity) / recorded) * target;
      }
      const wastePercent = estimateWastePercent(rows, {
        formulaQuantity: usage
          .filter((row) => row.usage_kind === 'formula')
          .reduce((sum, row) => sum + Number(row.target_quantity), 0),
        targetUnits: target,
        packagingPerBatchByLot,
      });
      if (wastePercent > photoThreshold && wasteRows.some((row) => !row.getFiles().length))
        return message.showError(
          `ของเสียรวม ${formatNumber(wastePercent)}% เกินเกณฑ์ ${formatNumber(photoThreshold)}% — ถ่ายรูปของเสียทุกรายการ`
        );
    }
    const yieldResult = computeYield(base, target, alertPercent);
    if (
      !window.confirm(
        `ปิด Batch ${batch.batch_number}? ได้ ${formatNumber(base, 0)} · Yield ${formatNumber(yieldResult.percent)}% — ปิดแล้วแก้ไม่ได้`
      )
    )
      return;
    setBusy(submitButton, true);
    const items = [];
    for (const [index, row] of rows.entries()) {
      const files = wasteRows[index].getFiles();
      const uploaded = files.length
        ? await uploadPhotos(dataService, files, { entityType: 'batch_waste', restricted: false })
        : { ok: true, paths: [] };
      if (!uploaded.ok) {
        setBusy(submitButton, false);
        return message.showError(uploaded.errorMessage);
      }
      items.push({
        waste_type: row.wasteType,
        quantity: Number(row.quantity),
        cause: row.cause.trim(),
        lot_id: row.lotId || null,
        note: row.note || null,
        photo_paths: uploaded.paths,
      });
    }
    const result = await dataService.rpc('close_production_batch', {
      target_batch_id: id,
      produced_units: base,
      no_waste: noWaste === true,
      waste_items: noWaste ? [] : items,
      difference_note: differenceInput.value.trim() || null,
      notes: notesInput.value.trim() || null,
      device: navigator.userAgent,
    });
    setBusy(submitButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    const closed = result.data ?? {};
    await notifyEvent('batch_closed', {
      documentNumber: batch.batch_number,
      link: `#/batches/${id}/report`,
      message: `Yield ${formatNumber(closed.yield_percent)}%`,
    });
    if (closed.yield_below_alert) {
      await notifyEvent('batch_yield_low', {
        documentNumber: batch.batch_number,
        link: `#/batches/${id}/report`,
        message: `Yield ${formatNumber(closed.yield_percent)}% ต่ำกว่าเกณฑ์ ${formatNumber(alertPercent)}%`,
      });
    }
    if (closed.production_order_completed) {
      await notifyEvent('production_order_completed', {
        documentNumber: closed.production_order_number,
        link: `#/production-orders/${batch.production_order_id}`,
        message: 'ผลิตครบทุก Batch + WIP ว่าง → รอแพ็ค',
      });
    }
    window.location.hash = `#/batches/${id}/report`;
  });

  container.append(
    subHeader({
      title: `ปิด Batch ${batch.batch_number}`,
      eyebrow: `${batch.production_order_number} · ${batch.sku_name}`,
      backHref: back,
      actions: [statusChip('ขั้น 3 เสร็จ', 'teal')],
    }),
    pageBody([quantitySection, wasteSection, usageSection, notesSection, message.element]),
    element('div', { className: 'action-bar' }, [submitButton])
  );
  refreshQuantity();
}

/** Lot ทุกชนิดใน WIP ของใบสั่งผลิต (Code เท่านั้น) */
export async function loadWipLots(dataService, productionOrderId) {
  const locations = await dataService.list('storage_locations', {
    select: 'id, code',
    filters: [
      ['production_order_id', 'eq', productionOrderId],
      ['location_type', 'eq', 'wip'],
    ],
  });
  const locationIds = (locations.data ?? []).map((row) => row.id);
  if (!locationIds.length) return [];
  const lots = await dataService.list('v_stock_lots', {
    filters: [['location_id', 'in', `(${locationIds.join(',')})`]],
    order: [['material_code', true]],
  });
  return (lots.data ?? []).filter((lot) => Number(lot.quantity) > 0);
}

/** แถวใช้จริง vs สูตร ตัวอย่าง: "M-0017 · สูตร 122.4 · ใช้จริง 124.1 kg   +1.39%" */
export function usageRow(row, tolerance) {
  const difference = describeUsageDifference(row, tolerance);
  return element('div', { className: 'card-row', style: { 'font-size': '14px' } }, [
    element('div', { className: 'list-item-main' }, [
      element('span', {
        className: 'list-item-title',
        text: `${row.material_code}${row.usage_kind === 'packaging' ? ' (บรรจุภัณฑ์)' : ''}`,
      }),
      element('span', {
        className: 'list-item-meta',
        text: [
          `สูตร ${formatNumber(row.target_quantity, 4)}`,
          `ใช้จริง ${quantityText(row.used_quantity, row.stock_unit)}`,
          Number(row.waste_quantity) ? `เสีย ${formatNumber(row.waste_quantity, 4)}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]),
    statusChip(difference.text, difference.tone),
  ]);
}

/** แถวของเสีย 1 รายการ: ชนิด · จำนวน · สาเหตุ · Lot ใน WIP · รูป */
function createWasteRow(initial, { wipLots, packagingMaterialIds, formulaMaterialIds, onRemove }) {
  let wasteType = initial.wasteType ?? 'powder';
  let cause = '';
  const typeButtons = WASTE_TYPES.map((type) =>
    element('button', {
      className: 'chip-choice',
      text: type.label,
      attributes: { type: 'button' },
    })
  );
  const quantityInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': 'จำนวนของเสีย',
    },
  });
  if (initial.quantity) quantityInput.value = String(initial.quantity);
  const quantityLabel = element('span', { className: 'field-label' });
  const causeChips = element('div', { className: 'chip-choices' });
  const causeInput = element('input', {
    attributes: { type: 'text', placeholder: 'สาเหตุอื่น (พิมพ์)', 'aria-label': 'สาเหตุ' },
  });
  const lotSelect = element('select', { attributes: { 'aria-label': 'Lot ใน WIP' } });
  const lotLabel = element('span', { className: 'field-label' });
  const noteInput = element('input', {
    attributes: { type: 'text', placeholder: 'หมายเหตุ (ถ้ามี)', 'aria-label': 'หมายเหตุของเสีย' },
  });
  const photos = createPhotoInput({ label: 'รูปของเสีย', multiple: true });
  const removeButton = element('button', {
    className: 'icon-button',
    text: '✕',
    attributes: { type: 'button', 'aria-label': 'ลบรายการของเสีย' },
  });

  const refresh = () => {
    const type = wasteTypeOf(wasteType);
    typeButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(WASTE_TYPES[index].value === wasteType))
    );
    // ซอง/กล่อง → Lot บรรจุภัณฑ์ · ผง → Lot สารในสูตร (ไม่เลือกได้) · อื่น ๆ → ทุก Lot (ไม่เลือกได้)
    const allowedIds =
      wasteType === 'sachet' || wasteType === 'box'
        ? packagingMaterialIds
        : wasteType === 'powder'
          ? formulaMaterialIds
          : null;
    const lots = wipLots.filter((lot) => !allowedIds || allowedIds.includes(lot.material_id));
    const previous = lotSelect.value;
    lotSelect.replaceChildren(
      element('option', {
        text: type.lotRequired
          ? '— เลือก Lot —'
          : wasteType === 'powder'
            ? 'ผงผสมแล้ว (ตัดสต็อกไปตอนชั่งแล้ว — ไม่เลือก Lot)'
            : '— ไม่ตัดสต็อก —',
        attributes: { value: '' },
      }),
      ...lots.map((lot) =>
        element('option', {
          text: `${lot.material_code} · ${lot.lot_number} · เหลือ ${quantityText(lot.quantity, lot.stock_unit)}`,
          attributes: { value: lot.lot_id },
        })
      )
    );
    if (lots.some((lot) => lot.lot_id === previous)) lotSelect.value = previous;
    else if (type.lotRequired && lots.length === 1) lotSelect.value = lots[0].lot_id;
    lotLabel.textContent = type.lotRequired ? 'ตัดจาก Lot ใน WIP (บังคับ)' : 'ตัดจาก Lot ใน WIP';
    const selectedLot = wipLots.find((lot) => lot.lot_id === lotSelect.value);
    quantityLabel.textContent = `จำนวน (${selectedLot?.stock_unit ?? type.unitHint})`;
    causeChips.replaceChildren(
      ...type.causes.map((text) => {
        const chip = element('button', {
          className: 'chip-choice',
          text,
          attributes: { type: 'button', 'aria-pressed': String(cause === text) },
        });
        chip.addEventListener('click', () => {
          cause = text;
          causeInput.value = '';
          refresh();
        });
        return chip;
      })
    );
  };
  typeButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      wasteType = WASTE_TYPES[index].value;
      cause = '';
      refresh();
    })
  );
  causeInput.addEventListener('input', () => {
    if (causeInput.value.trim()) cause = '';
    causeChips
      .querySelectorAll('button')
      .forEach((chip) => chip.setAttribute('aria-pressed', 'false'));
  });
  lotSelect.addEventListener('change', refresh);
  removeButton.addEventListener('click', onRemove);
  refresh();

  return {
    element: element('div', { className: 'card', style: { gap: '8px' } }, [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'chip-scroll' }, typeButtons),
        removeButton,
      ]),
      element('label', { className: 'field' }, [lotLabel, lotSelect]),
      element('label', { className: 'field' }, [quantityLabel, quantityInput]),
      element('div', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'สาเหตุ' }),
        causeChips,
        causeInput,
      ]),
      noteInput,
      photos.element,
    ]),
    getValue: () => ({
      wasteType,
      quantity: quantityInput.value,
      cause: causeInput.value.trim() || cause,
      lotId: lotSelect.value,
      note: noteInput.value.trim(),
    }),
    getFiles: () => photos.getFiles(),
  };
}
