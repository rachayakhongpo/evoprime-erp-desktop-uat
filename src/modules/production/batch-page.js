/**
 * ขั้นตอนผลิต Batch — ตาม mockup 07-batch-steps
 * route: #/batches/:id
 * ลำดับบนหน้า: หัว Batch B-… / N · ห้อง → แถบ 3 ขั้น (ชั่ง · ผสม · บรรจุ + สถานะ QC) → ขั้นที่กำลังทำ
 *              (เริ่มขั้น / ชั่ง / ผสม+พารามิเตอร์ / บรรจุเป็นรอบ+ตัดบรรจุภัณฑ์ / QC ขั้นนี้ / หยุดงาน)
 *              → บันทึกการชิม → รายงานปัญหาระหว่างผลิต
 * ตารางที่ใช้: v_production_batches, v_batch_steps, v_batch_weighing_targets, v_batch_weighings, v_stock_lots (WIP),
 *              batch_step_parameters, v_batch_tastings, batch_fill_rounds, v_batch_packaging_targets, qc_form_templates,
 *              v_production_issues, inventory_settings + ฟังก์ชันชุด 8
 * กติกาสำคัญ:
 *  - ฝ่ายผลิตเห็นสารเป็น Code + ปริมาณเท่านั้น (Blueprint 11.2) · ชั่งตัด WIP เป็น "ใช้ในการผลิต"
 *  - ขั้นถัดไปเริ่มได้เมื่อ QC ขั้นก่อนผ่าน · QC ไม่ผ่าน = หยุดงาน ผู้จัดการเปิดให้ทำใหม่
 *  - ชั่งต่างจากเป้าเกิน ± เกณฑ์ (ตั้งค่า ค่าเริ่มต้น 1%) ต้องใส่เหตุผล
 */
import { convertWeight, isWeightUnit, WEIGHT_UNITS } from '../../shared/utils/weight-units.js';
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiTime,
} from '../../shared/utils/thai-format.js';
import { createQcForm } from '../qc/qc-form-renderer.js';
import { quantityText } from '../warehouse/inventory-helpers.js';
import {
  activeStep,
  BATCH_STATUSES,
  batchTitle,
  describeWeighing,
  ISSUE_TYPES,
  STEP_LABELS,
  expectedPackagingQuantity,
  stepStatusOf,
  TASTING_RESULTS,
} from './production-helpers.js';

const deviceText = () => navigator.userAgent;
const field = (label, control) =>
  element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    control,
  ]);
const numberInput = (label, attributes = {}) =>
  element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': label,
      ...attributes,
    },
  });

export async function renderBatchPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderBatchPage(container, { id }, context);
  };
  const batchResult = await dataService.getById('v_production_batches', id);
  const batch = batchResult.data;
  if (!batch) {
    container.append(
      subHeader({ title: 'Batch', backHref: '#/production' }),
      pageBody([emptyState(batchResult.errorMessage ?? 'ไม่พบ Batch')])
    );
    return;
  }
  const [stepResult, roomResult, settingsResult, tastingResult, issueResult] = await Promise.all([
    dataService.list('v_batch_steps', {
      filters: [['batch_id', 'eq', id]],
      order: [['step_order', true]],
    }),
    dataService.list('production_rooms', {
      filters: [['is_active', 'eq', true]],
      order: [['sort_order', true]],
    }),
    dataService.list('inventory_settings'),
    dataService.list('v_batch_tastings', {
      filters: [['batch_id', 'eq', id]],
      order: [['created_at', true]],
    }),
    dataService.list('v_production_issues', {
      filters: [['batch_id', 'eq', id]],
      order: [['created_at', false]],
    }),
  ]);
  const steps = stepResult.data ?? [];
  const current = activeStep(steps);
  const shared = {
    batch,
    steps,
    current,
    context,
    reload,
    position,
    rooms: roomResult.data ?? [],
    settings: settingsResult.data?.[0] ?? { weighing_tolerance_percent: 1 },
  };
  const status = BATCH_STATUSES[batch.status];

  const stepper = element(
    'div',
    { className: 'step-row' },
    steps.map((step) =>
      element('div', { className: `step-chip${step.id === current?.id ? ' is-current' : ''}` }, [
        element('strong', { text: `${step.step_order} ${STEP_LABELS[step.step_type]}` }),
        statusChip(stepStatusOf(step).label, stepStatusOf(step).tone),
      ])
    )
  );

  const mixingStarted = steps.some(
    (step) => step.step_type === 'mixing' && step.status !== 'pending'
  );
  container.append(
    subHeader({
      title: `Batch ${batchTitle(batch)}`,
      eyebrow: `${batch.production_order_number} · ${batch.sku_name}`,
      backHref: `#/production-orders/${batch.production_order_id}`,
      actions: [statusChip(status.label, status.tone)],
      below: [stepper],
    }),
    pageBody([
      current ? await renderCurrentStep(shared) : renderFinishedBatch(batch, position),
      ...steps
        .filter((step) => step.status === 'passed' || step.status === 'qc_pending')
        .map((step) => renderStepSummary(step)),
      mixingStarted ? renderTastings(tastingResult.data ?? [], shared) : null,
      renderIssues(issueResult.data ?? [], shared),
      createTagEditor({
        dataService: context.dataService,
        entityType: 'batch',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ])
  );
}

/** ครบ 3 ขั้น: รอปิด → ปุ่ม "ปิด Batch" · ปิดแล้ว → รายงาน Batch */
function renderFinishedBatch(batch, position) {
  if (batch.status === 'closed') {
    return element('section', { className: 'card' }, [
      element('div', {
        className: 'callout tone-teal',
        text: 'ปิด Batch แล้ว — ผลผลิตอยู่ห้องรอแพ็ค',
      }),
      element('a', {
        className: 'button is-primary',
        text: 'เปิดรายงาน Batch',
        attributes: { href: `#/batches/${batch.id}/report` },
      }),
    ]);
  }
  return element('section', { className: 'card' }, [
    element('div', {
      className: 'callout tone-teal',
      text: 'ครบ 3 ขั้นแล้ว — ปิด Batch: สรุปได้จริง/Yield ของเสีย ใช้สารจริง',
    }),
    canWrite(position, 'production_close')
      ? element('a', {
          className: 'button is-primary is-large',
          text: 'ปิด Batch →',
          attributes: { href: `#/batches/${batch.id}/close` },
        })
      : element('div', { className: 'muted', text: 'รอฝ่ายผลิตปิด Batch' }),
  ]);
}

function renderStepSummary(step) {
  return element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
    element('span', {
      text: `${step.step_order} ${STEP_LABELS[step.step_type]} · ${step.responsible_name ?? step.started_by_name ?? '-'} · ${step.started_at ? formatThaiTime(step.started_at) : ''}${step.finished_at ? `–${formatThaiTime(step.finished_at)}` : ''}${step.machine ? ` · ${step.machine}` : ''}`,
    }),
    statusChip(stepStatusOf(step).label, stepStatusOf(step).tone),
  ]);
}

// ---------------------------------------------------------------------
// ขั้นที่กำลังดำเนินอยู่
// ---------------------------------------------------------------------
async function renderCurrentStep(shared) {
  const { current, batch, position } = shared;
  const heading = element('h2', {
    className: 'card-section-title',
    text: `ขั้น ${current.step_order}: ${STEP_LABELS[current.step_type]}`,
  });
  const meta = element('div', {
    className: 'card-subtitle',
    text: [
      current.started_at ? `เริ่ม ${formatThaiTime(current.started_at)}` : null,
      current.machine ? `เครื่อง ${current.machine}` : null,
      current.room_code ? `ห้อง ${current.room_code}` : null,
      current.responsible_name ? `ผู้รับผิดชอบ ${current.responsible_name}` : null,
    ]
      .filter(Boolean)
      .join(' · '),
  });
  const section = element('section', { className: 'card' }, [heading, meta]);
  const canWork = canWrite(position, 'production_steps');
  if (current.status === 'pending') {
    if (!canWork)
      section.append(element('div', { className: 'muted', text: 'รอฝ่ายผลิตเริ่มขั้นนี้' }));
    else section.append(renderStartForm(shared));
  } else if (current.status === 'in_progress') {
    if (!canWork)
      section.append(element('div', { className: 'muted', text: 'ฝ่ายผลิตกำลังทำขั้นนี้' }));
    else if (current.step_type === 'weighing') section.append(...(await renderWeighing(shared)));
    else if (current.step_type === 'mixing') section.append(...(await renderMixing(shared)));
    else section.append(...(await renderFilling(shared)));
  } else if (current.status === 'qc_pending') {
    section.append(
      element('div', {
        className: 'callout tone-gold',
        text: `${STEP_LABELS[current.step_type]}เสร็จ → รอ QC ตรวจ`,
      })
    );
    if (canWrite(position, 'qc_inspections')) section.append(...(await renderStepQc(shared)));
  } else if (current.status === 'failed') {
    section.append(
      element('div', {
        className: 'callout tone-red',
        text: `QC ไม่ผ่าน — หยุดงาน: ${current.failure_note ?? ''}`,
      })
    );
    if (canWrite(position, 'stock_manager_actions')) section.append(renderReopenForm(shared));
    else
      section.append(
        element('div', { className: 'muted', text: 'รอผู้จัดการตรวจสอบและเปิดให้ทำใหม่' })
      );
  }
  if (batch.status === 'waiting' && !batch.materials_received) {
    section.append(
      element('a', {
        className: 'callout tone-gold',
        text: 'ยังไม่ได้กด "รับของ" จากใบเบิกของใบสั่งผลิตนี้ → เปิดหน้าใบสั่งผลิต',
        attributes: { href: `#/production-orders/${batch.production_order_id}` },
      })
    );
  }
  return section;
}

function renderStartForm({ current, rooms, context, reload, batch }) {
  const machineInput = element('input', {
    attributes: { type: 'text', placeholder: 'เช่น L1-M2', 'aria-label': 'เครื่อง' },
  });
  machineInput.value = current.machine ?? '';
  const roomSelect = element('select', { attributes: { 'aria-label': 'ห้องผลิต' } }, [
    element('option', { text: 'ไม่ระบุ', attributes: { value: '' } }),
    ...rooms.map((room) =>
      element('option', { text: `${room.code} · ${room.name}`, attributes: { value: room.id } })
    ),
  ]);
  roomSelect.value = current.production_room_id ?? '';
  const message = createMessage();
  const button = element('button', {
    className: 'button is-accent is-large',
    text: `เริ่มขั้น${STEP_LABELS[current.step_type]}`,
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    setBusy(button, true);
    const result = await context.dataService.rpc('start_batch_step', {
      target_step_id: current.id,
      machine: machineInput.value.trim() || null,
      room: roomSelect.value || null,
      device: deviceText(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('batch_step_started', {
      documentNumber: batch.batch_number,
      link: `#/batches/${batch.id}`,
      message: `เริ่มขั้น${STEP_LABELS[current.step_type]}`,
    });
    reload();
  });
  return element('div', { className: 'form' }, [
    element('div', { className: 'field-grid' }, [
      field('เครื่อง (ไม่บังคับ)', machineInput),
      field('ห้อง', roomSelect),
    ]),
    button,
    message.element,
  ]);
}

/** ปุ่ม "จบขั้น → ส่ง QC" (ใช้ร่วม 3 ขั้น) */
function finishButton({ current, batch, context, reload }, label, collectReasons = () => ({})) {
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary is-large',
    text: label,
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    setBusy(button, true);
    const result = await context.dataService.rpc('finish_batch_step', {
      target_step_id: current.id,
      deviation_reasons: collectReasons(),
      device: deviceText(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('batch_step_finished', {
      documentNumber: batch.batch_number,
      link: `#/batches/${batch.id}`,
      message: `${STEP_LABELS[current.step_type]}เสร็จ รอ QC`,
    });
    reload();
  });
  return [button, message.element];
}

/** Lot ใน WIP ของใบสั่งผลิต (สารนี้) */
async function loadWipLots(dataService, batch, materialIds) {
  const locations = await dataService.list('storage_locations', {
    select: 'id, code',
    filters: [
      ['production_order_id', 'eq', batch.production_order_id],
      ['location_type', 'eq', 'wip'],
    ],
  });
  const locationIds = (locations.data ?? []).map((row) => row.id);
  if (!locationIds.length || !materialIds.length) return [];
  const lots = await dataService.list('v_stock_lots', {
    filters: [['location_id', 'in', `(${locationIds.join(',')})`]],
  });
  return (lots.data ?? []).filter((lot) => materialIds.includes(lot.material_id));
}

// ---------------------------------------------------------------------
// ขั้นชั่ง
// ---------------------------------------------------------------------
async function renderWeighing(shared) {
  const { current, batch, settings, context, reload } = shared;
  const { dataService } = context;
  const targetResult = await dataService.list('v_batch_weighing_targets', {
    filters: [['batch_step_id', 'eq', current.id]],
    order: [['material_code', true]],
  });
  const targets = targetResult.data ?? [];
  const wipLots = await loadWipLots(
    dataService,
    batch,
    targets.map((target) => target.material_id)
  );
  const tolerance = Number(settings.weighing_tolerance_percent);
  const reasonInputs = {};

  const cards = targets.map((target) => {
    const summary = describeWeighing({
      target: target.target_quantity,
      weighed: target.weighed_quantity,
      tolerancePercent: tolerance,
      unit: target.stock_unit,
    });
    const lots = wipLots.filter((lot) => lot.material_id === target.material_id);
    const card = element(
      'div',
      {
        className: 'card',
        style: {
          'border-left': `4px solid ${summary.outOfTolerance && Number(target.weighed_quantity) ? 'var(--color-red)' : 'var(--color-purple)'}`,
        },
      },
      [
        element('div', { className: 'card-row' }, [
          element('strong', { text: target.material_code }),
          element('span', {
            text: `${formatNumber(target.weighed_quantity, 4)} / ${quantityText(target.target_quantity, target.stock_unit)}`,
          }),
        ]),
        element('div', { className: 'muted', text: summary.text }),
      ]
    );
    if (summary.outOfTolerance && Number(target.weighed_quantity) > 0) {
      const reason = element('input', {
        attributes: {
          type: 'text',
          placeholder: 'เหตุผลชั่งต่างจากเป้า',
          'aria-label': `เหตุผล ${target.material_code}`,
        },
      });
      reasonInputs[target.material_id] = reason;
      card.append(reason);
    }
    if (!lots.length) {
      card.append(
        element('div', { className: 'callout tone-red', text: 'ไม่มีสารนี้ใน WIP — ขอเบิกเสริม' })
      );
      return card;
    }
    const lotSelect = element(
      'select',
      { attributes: { 'aria-label': `Lot ${target.material_code}` } },
      lots.map((lot) =>
        element('option', {
          text: `${lot.lot_number} · ใน WIP ${quantityText(lot.quantity, lot.stock_unit)}`,
          attributes: { value: lot.lot_id },
        })
      )
    );
    const weight = numberInput(`น้ำหนักชั่งจริง ${target.material_code}`);
    if (Number(target.weighed_quantity) === 0)
      weight.value = String(Number(target.target_quantity));
    const deviation = element('input', {
      attributes: {
        type: 'text',
        placeholder: 'เหตุผล (ถ้าเกินเกณฑ์)',
        'aria-label': `เหตุผลเกินเกณฑ์ ${target.material_code}`,
      },
    });
    // หน่วยที่ชั่ง (สารน้ำหนัก): เลือก kg / g / mg ได้ ระบบแปลงเป็นหน่วยสต็อกก่อนบันทึก (คำตอบ PR #29 ข้อ 4)
    //   ตัวอย่าง: สารนับเป็น g ชั่งได้ 250 mg → บันทึก 0.25 g
    const unitSelect = isWeightUnit(target.stock_unit)
      ? element(
          'select',
          { attributes: { 'aria-label': `หน่วยที่ชั่ง ${target.material_code}` } },
          WEIGHT_UNITS.map((unit) => element('option', { text: unit, attributes: { value: unit } }))
        )
      : null;
    if (unitSelect) unitSelect.value = target.stock_unit;
    const weighedInStockUnit = () =>
      unitSelect
        ? convertWeight(Number(weight.value || 0), unitSelect.value, target.stock_unit)
        : Number(weight.value || 0);
    const preview = element('div', { className: 'muted' });
    const updatePreview = () => {
      const result = describeWeighing({
        target: target.target_quantity,
        weighed: Number(target.weighed_quantity) + weighedInStockUnit(),
        tolerancePercent: tolerance,
        unit: target.stock_unit,
      });
      preview.textContent = weight.value
        ? `หลังบันทึก: ${result.text}${unitSelect && unitSelect.value !== target.stock_unit ? ` (= ${formatNumber(weighedInStockUnit(), 6)} ${target.stock_unit})` : ''}`
        : '';
      preview.style.color = result.outOfTolerance && result.percent > 0 ? 'var(--color-red)' : '';
    };
    weight.addEventListener('input', updatePreview);
    unitSelect?.addEventListener('change', updatePreview);
    updatePreview();
    const photos = createPhotoInput({ label: 'รูปตาชั่ง', required: true, multiple: false });
    const message = createMessage();
    const button = element('button', {
      className: 'button is-compact',
      text: `บันทึกชั่ง ${target.material_code}`,
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      message.clear();
      if (!(Number(weight.value) > 0)) return message.showError('กรอกน้ำหนัก');
      if (!photos.getFiles().length) return message.showError('ถ่ายรูปตาชั่ง');
      setBusy(button, true);
      const uploaded = await uploadPhotos(dataService, photos.getFiles(), {
        entityType: 'batch_weighing',
        restricted: false,
      });
      const result = uploaded.ok
        ? await dataService.rpc('record_batch_weighing', {
            target_step_id: current.id,
            target_material_id: target.material_id,
            target_lot_id: lotSelect.value,
            weighed_quantity: weighedInStockUnit(),
            deviation_reason: deviation.value.trim() || null,
            photo_paths: uploaded.paths,
            device: deviceText(),
          })
        : uploaded;
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    card.append(
      element('div', { className: 'form' }, [
        field('Lot ที่ใช้ (จาก WIP)', lotSelect),
        unitSelect
          ? field(
              `น้ำหนักชั่งจริง (เป้า ${quantityText(target.target_quantity, target.stock_unit)})`,
              element('div', { className: 'weight-with-unit' }, [weight, unitSelect])
            )
          : field(`น้ำหนักชั่งจริง (${target.stock_unit})`, weight),
        preview,
        deviation,
        photos.element,
        button,
        message.element,
      ])
    );
    return card;
  });
  const collectReasons = () =>
    Object.fromEntries(
      Object.entries(reasonInputs)
        .filter(([, input]) => input.value.trim())
        .map(([materialId, input]) => [materialId, input.value.trim()])
    );
  return [
    element('div', {
      className: 'muted',
      text: `ใบชั่ง: เป้า = สูตร × 1 Batch (Code + ปริมาณ) · เกณฑ์ ±${formatNumber(tolerance)}% · ชั่งแล้วตัดจาก WIP ทันที`,
    }),
    ...cards,
    ...finishButton(shared, 'ชั่งครบ → ไปขั้นผสม', collectReasons),
  ];
}

// ---------------------------------------------------------------------
// ขั้นผสม
// ---------------------------------------------------------------------
async function renderMixing(shared) {
  const { current, steps, context } = shared;
  const { dataService } = context;
  const weighingStep = steps.find((step) => step.step_type === 'weighing');
  const [weighingResult, parameterResult] = await Promise.all([
    dataService.list('v_batch_weighings', { filters: [['batch_step_id', 'eq', weighingStep.id]] }),
    dataService.list('batch_step_parameters', {
      filters: [['batch_step_id', 'eq', current.id]],
      order: [['sort_order', true]],
    }),
  ]);
  const used = {};
  for (const row of weighingResult.data ?? [])
    used[`${row.material_code}|${row.stock_unit}`] =
      (used[`${row.material_code}|${row.stock_unit}`] ?? 0) + Number(row.weighed_quantity);
  const usedText = Object.entries(used).map(([key, quantity]) => {
    const [code, unit] = key.split('|');
    return `${code} ${quantityText(quantity, unit)}`;
  });
  const elapsed = current.started_at
    ? Math.round((Date.now() - new Date(current.started_at).getTime()) / 60000)
    : 0;
  return [
    element('div', { className: 'stat-tile', style: { 'text-align': 'center' } }, [
      element('div', { className: 'stat-value', text: `${elapsed} นาที` }),
      element('div', { className: 'stat-label', text: 'ตั้งแต่เริ่มผสม' }),
    ]),
    renderParameterEditor(parameterResult.data ?? [], shared),
    element('div', {
      className: 'muted',
      text: `สารที่ใช้ใน Batch นี้: ${usedText.join(' · ') || '-'} — ตามใบชั่งขั้น 1`,
    }),
    ...finishButton(shared, 'ผสมเสร็จ → ส่ง QC ตรวจ'),
  ];
}

/** ค่าที่บันทึกเอง (เวลาผสม รอบ/นาที อุณหภูมิ ฯลฯ) */
function renderParameterEditor(existing, { current, context, reload }) {
  const defaults = existing.length
    ? existing
    : [
        { label: 'เวลาผสม', unit: 'นาที' },
        { label: 'รอบ/นาที', unit: '' },
      ];
  const rows = [];
  const list = element('div', { className: 'list' });
  const addRow = (row = {}) => {
    const label = element('input', {
      attributes: { type: 'text', placeholder: 'ชื่อค่า เช่น อุณหภูมิ', 'aria-label': 'ชื่อค่า' },
    });
    label.value = row.label ?? '';
    const value = element('input', {
      attributes: {
        type: 'text',
        inputmode: 'decimal',
        placeholder: 'ค่า',
        'aria-label': `ค่า ${row.label ?? ''}`,
      },
    });
    value.value = row.value_number ?? row.value_text ?? '';
    const unit = element('input', {
      attributes: { type: 'text', placeholder: 'หน่วย', 'aria-label': 'หน่วย' },
    });
    unit.value = row.unit ?? '';
    rows.push({ label, value, unit });
    list.append(
      element(
        'div',
        {
          className: 'formula-row',
          style: { 'grid-template-columns': 'minmax(0, 1fr) 90px 70px' },
        },
        [label, value, unit]
      )
    );
  };
  defaults.forEach(addRow);
  const message = createMessage();
  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มค่า',
    attributes: { type: 'button' },
  });
  addButton.addEventListener('click', () => addRow());
  const saveButton = element('button', {
    className: 'button is-compact',
    text: 'บันทึกค่า',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    setBusy(saveButton, true);
    const result = await context.dataService.rpc('save_batch_step_parameters', {
      target_step_id: current.id,
      parameters: rows
        .filter((row) => row.label.value.trim() && row.value.value.trim())
        .map((row) => {
          const numeric = Number(row.value.value);
          return Number.isNaN(numeric)
            ? {
                label: row.label.value.trim(),
                value_text: row.value.value.trim(),
                unit: row.unit.value.trim() || null,
              }
            : {
                label: row.label.value.trim(),
                value_number: numeric,
                unit: row.unit.value.trim() || null,
              };
        }),
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('div', { className: 'field' }, [
    element('span', { className: 'field-label', text: 'ค่าที่บันทึก (ตั้งเองได้)' }),
    list,
    element('div', { className: 'button-row' }, [addButton, saveButton]),
    message.element,
  ]);
}

// ---------------------------------------------------------------------
// ขั้นบรรจุ
// ---------------------------------------------------------------------
async function renderFilling(shared) {
  const { current, batch, context, reload } = shared;
  const { dataService } = context;
  const [roundResult, packagingResult] = await Promise.all([
    dataService.list('batch_fill_rounds', {
      filters: [['batch_step_id', 'eq', current.id]],
      order: [['round_number', true]],
    }),
    dataService.list('v_batch_packaging_targets', {
      filters: [['batch_step_id', 'eq', current.id]],
      order: [['material_code', true]],
    }),
  ]);
  const rounds = roundResult.data ?? [];
  const filledTotal = rounds.reduce((sum, round) => sum + Number(round.filled_units), 0);
  const packaging = packagingResult.data ?? [];
  const wipLots = await loadWipLots(
    dataService,
    batch,
    packaging.map((row) => row.material_id)
  );

  const filled = numberInput('จำนวนที่บรรจุได้ (ซอง)', { step: '1' });
  const wasteUnits = numberInput('ซองเสีย', { step: '1' });
  const wastePowder = numberInput('ผงเสีย (kg)');
  const note = element('input', {
    attributes: { type: 'text', placeholder: 'หมายเหตุรอบนี้', 'aria-label': 'หมายเหตุรอบ' },
  });
  const message = createMessage();
  const roundButton = element('button', {
    className: 'button is-accent',
    text: `บันทึกรอบที่ ${rounds.length + 1}`,
    attributes: { type: 'button' },
  });
  roundButton.addEventListener('click', async () => {
    if (!(Number(filled.value) > 0) && !(Number(wasteUnits.value) > 0))
      return message.showError('กรอกจำนวนที่บรรจุได้');
    setBusy(roundButton, true);
    const result = await dataService.rpc('record_fill_round', {
      target_step_id: current.id,
      filled_units: Number(filled.value || 0),
      waste_units: Number(wasteUnits.value || 0),
      waste_powder_quantity: Number(wastePowder.value || 0),
      note: note.value.trim() || null,
      device: deviceText(),
    });
    setBusy(roundButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });

  const packagingCards = packaging.map((row) => {
    const lots = wipLots.filter((lot) => lot.material_id === row.material_id);
    // ตัดอัตโนมัติทุกรอบตามจำนวนที่บรรจุได้ (คำตอบ PR #12 ข้อ 4) · ปุ่มนี้ไว้ตัดเพิ่ม Loss/ซองเสีย
    const expected = expectedPackagingQuantity({
      quantityPerUnit: row.quantity_per_unit,
      filledUnits: filledTotal,
    });
    const card = element(
      'div',
      { className: 'card-row', style: { 'flex-wrap': 'wrap', gap: '8px' } },
      [
        element('span', {
          text: `${row.material_code} · ตัดแล้ว ${quantityText(row.used_quantity, row.stock_unit)} (ตามจำนวนบรรจุ ${quantityText(expected, row.stock_unit)} + ตัดเพิ่ม ${quantityText(Math.max(Number(row.used_quantity) - expected, 0), row.stock_unit)})`,
        }),
      ]
    );
    if (!lots.length) return card;
    const lotSelect = element(
      'select',
      { attributes: { 'aria-label': `Lot ${row.material_code}` } },
      lots.map((lot) =>
        element('option', {
          text: `${lot.lot_number} · ${quantityText(lot.quantity, lot.stock_unit)}`,
          attributes: { value: lot.lot_id },
        })
      )
    );
    const quantity = numberInput(`จำนวนตัด ${row.material_code}`);
    quantity.placeholder = 'Loss/ซองเสีย';
    const button = element('button', {
      className: 'button is-compact',
      text: 'ตัดเพิ่ม (Loss)',
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      if (!(Number(quantity.value) > 0)) return message.showError('กรอกจำนวนที่ตัดเพิ่ม');
      setBusy(button, true);
      const result = await dataService.rpc('record_packaging_use', {
        target_step_id: current.id,
        target_material_id: row.material_id,
        target_lot_id: lotSelect.value,
        used_quantity: Number(quantity.value),
        note: 'ตัดเพิ่ม Loss/ซองเสีย',
        device: deviceText(),
      });
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    card.append(lotSelect, quantity, button);
    return card;
  });

  return [
    element('div', { className: 'stat-tile', style: { 'text-align': 'center' } }, [
      element('div', { className: 'stat-value', text: formatNumber(filledTotal, 0) }),
      element('div', {
        className: 'stat-label',
        text: `บรรจุได้แล้ว (หน่วยเล็กสุด) · ${rounds.length} รอบ`,
      }),
    ]),
    ...rounds.map((round) =>
      element('div', {
        className: 'muted',
        text: `รอบ ${round.round_number}: ${formatNumber(round.filled_units, 0)} · เสีย ${formatNumber(round.waste_units, 0)} ซอง${Number(round.waste_powder_quantity) ? ` · ผงเสีย ${formatNumber(round.waste_powder_quantity, 4)} kg` : ''}${round.note ? ` · ${round.note}` : ''}`,
      })
    ),
    element('div', { className: 'field-grid' }, [
      field('บรรจุได้ (ซอง)', filled),
      field('ซองเสีย', wasteUnits),
    ]),
    element('div', { className: 'field-grid' }, [
      field('ผงเสีย (kg)', wastePowder),
      field('หมายเหตุ', note),
    ]),
    roundButton,
    packaging.length
      ? element('h3', {
          className: 'card-section-title',
          text: 'บรรจุภัณฑ์ (ตัดจาก WIP อัตโนมัติตามจำนวนบรรจุ)',
        })
      : null,
    ...packagingCards,
    message.element,
    ...finishButton(shared, 'บรรจุเสร็จ → ส่ง QC ตรวจ'),
  ];
}

// ---------------------------------------------------------------------
// QC ขั้นนี้ · เปิดทำใหม่
// ---------------------------------------------------------------------
async function renderStepQc({ current, batch, context, reload }) {
  const templateResult = await context.dataService.list('qc_form_templates', {
    select: '*, qc_form_fields(*)',
    filters: [
      ['checkpoint', 'eq', current.step_type],
      ['is_active', 'eq', true],
    ],
  });
  const template = templateResult.data?.[0];
  if (!template) return [emptyState('ยังไม่มีแบบฟอร์ม QC ของขั้นนี้ (ตั้งค่า → ฟอร์ม QC)')];
  const fields = [...(template.qc_form_fields ?? [])].sort(
    (first, second) => first.sort_order - second.sort_order
  );
  const form = createQcForm({
    fields,
    passText:
      current.step_type === 'filling'
        ? 'ผ่าน → รอปิด Batch'
        : `ผ่าน → ไปขั้น${STEP_LABELS[current.step_type === 'weighing' ? 'mixing' : 'filling']}`,
    failText: 'ไม่ผ่าน — หยุดงาน',
    onSubmit: async ({ passed, values, extraValues, note, photoFiles }) => {
      const uploaded = photoFiles.length
        ? await uploadPhotos(context.dataService, photoFiles, {
            entityType: 'qc_inspection',
            restricted: false,
          })
        : { ok: true, paths: [] };
      const result = uploaded.ok
        ? await context.dataService.rpc('record_step_qc', {
            target_step_id: current.id,
            passed,
            template_id: template.id,
            field_values: values,
            extra_values: extraValues,
            note,
            photo_paths: uploaded.paths,
            device: deviceText(),
          })
        : uploaded;
      if (!result.ok) return result;
      if (!passed) {
        await notifyEvent('production_qc_failed', {
          documentNumber: batch.batch_number,
          link: `#/batches/${batch.id}`,
          message: `${STEP_LABELS[current.step_type]}: ${note}`,
        });
      }
      reload();
      return result;
    },
  });
  return [
    element('div', { className: 'muted', text: `ฟอร์ม "${template.name} v${template.version}"` }),
    ...form.elements,
  ];
}

function renderReopenForm({ current, context, reload }) {
  const note = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'วิธีแก้ไข เช่น อบไล่ความชื้นแล้วผสมใหม่',
      'aria-label': 'วิธีแก้ไข',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary',
    text: 'เปิดให้ทำขั้นนี้ใหม่',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!note.value.trim()) return message.showError('ใส่วิธีแก้ไข');
    setBusy(button, true);
    const result = await context.dataService.rpc('reopen_batch_step', {
      target_step_id: current.id,
      note: note.value.trim(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('div', { className: 'form' }, [note, button, message.element]);
}

// ---------------------------------------------------------------------
// บันทึกการชิม (mockup 07) — หลายคนต่อ Batch
// ---------------------------------------------------------------------
function renderTastings(tastings, { batch, position, context, reload }) {
  const section = element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('h2', { className: 'card-section-title', text: 'บันทึกการชิม (Batch นี้)' }),
      statusChip(`ชิมแล้ว ${tastings.length} คน`, 'purple'),
    ]),
    ...tastings.map((tasting) =>
      element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
        element('span', {
          text: `${tasting.taster_name ?? '-'} · ${formatThaiTime(tasting.created_at)}`,
        }),
        element('span', {
          text: `${tasting.passed ? 'ผ่าน' : 'ไม่ผ่าน'} — ${tasting.note ?? TASTING_RESULTS.find((result) => result.value === tasting.result)?.label}`,
          style: {
            color: tasting.passed ? 'var(--color-teal)' : 'var(--color-red)',
            'font-weight': '700',
          },
        }),
      ])
    ),
  ]);
  if (!canWrite(position, 'production_tasting') || batch.status === 'closed') return section;
  let result = 'normal';
  const passed = element('input', {
    attributes: { type: 'checkbox', 'aria-label': 'ยอมรับได้ (ผ่าน)' },
  });
  passed.checked = true;
  const chips = TASTING_RESULTS.map((option) =>
    element('button', {
      className: 'chip-choice',
      text: option.label,
      attributes: { type: 'button', 'aria-pressed': String(option.value === result) },
    })
  );
  chips.forEach((chip, index) =>
    chip.addEventListener('click', () => {
      result = TASTING_RESULTS[index].value;
      passed.checked = result === 'normal';
      chips.forEach((other, otherIndex) =>
        other.setAttribute('aria-pressed', String(otherIndex === index))
      );
    })
  );
  const note = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'หมายเหตุ (อื่น ๆ ต้องระบุ)',
      'aria-label': 'หมายเหตุการชิม',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-compact',
    text: '+ บันทึกว่าฉันชิมแล้ว',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (result === 'other' && !note.value.trim()) return message.showError('ระบุผลชิม');
    setBusy(button, true);
    const saved = await context.dataService.rpc('record_batch_tasting', {
      target_batch_id: batch.id,
      result,
      passed: passed.checked,
      note: note.value.trim() || null,
    });
    setBusy(button, false);
    if (!saved.ok) return message.showError(saved.errorMessage);
    reload();
  });
  section.append(
    element('div', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'ผลชิมของฉัน' }),
      element('div', { className: 'chip-choices' }, chips),
    ]),
    element(
      'label',
      { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
      [
        element('span', { className: 'checkbox-target' }, [passed]),
        element('span', { text: 'ยอมรับได้ (ผ่าน)' }),
      ]
    ),
    field('หมายเหตุ', note),
    button,
    message.element
  );
  return section;
}

// ---------------------------------------------------------------------
// รายงานปัญหาระหว่างผลิต
// ---------------------------------------------------------------------
function renderIssues(issues, { batch, position, context, reload }) {
  const list = element('div', { className: 'list' });
  replaceChildren(
    list,
    issues.map((issue) =>
      element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
        element('span', {
          text: `${ISSUE_TYPES.find((type) => type.value === issue.issue_type)?.label} · ${issue.description} · ${issue.reported_by_name ?? '-'} ${formatThaiDateTime(issue.created_at)}${issue.resolution_note ? ` → ${issue.resolution_note}` : ''}`,
        }),
        issue.status === 'open' && canWrite(position, 'stock_manager_actions')
          ? element('button', {
              className: 'button is-compact',
              text: 'ปิดเรื่อง',
              attributes: { type: 'button' },
              on: {
                click: async () => {
                  const note = window.prompt('วิธีแก้ไข (บังคับ)');
                  if (!note?.trim()) return;
                  const result = await context.dataService.rpc('resolve_production_issue', {
                    target_issue_id: issue.id,
                    note: note.trim(),
                  });
                  if (result.ok) reload();
                  else window.alert(result.errorMessage);
                },
              },
            })
          : statusChip(
              issue.status === 'open' ? 'รอผู้จัดการ' : 'แก้แล้ว',
              issue.status === 'open' ? 'red' : 'teal'
            ),
      ])
    )
  );
  const section = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'รายงานปัญหาระหว่างผลิต' }),
    element('div', {
      className: 'muted',
      text: 'เครื่องเสีย / สารไม่พอ / หยุดรอ → แจ้งผู้จัดการทันที',
    }),
    list,
    element('a', {
      className: 'button is-compact',
      text: 'ขอเบิกเสริม (สารไม่พอ)',
      attributes: { href: `#/requisitions/new/${batch.production_order_id}` },
    }),
  ]);
  if (!canWrite(position, 'production_issues_report')) return section;
  let type = 'machine_down';
  const chips = ISSUE_TYPES.map((option) =>
    element('button', {
      className: 'chip-choice',
      text: option.label,
      attributes: { type: 'button', 'aria-pressed': String(option.value === type) },
    })
  );
  chips.forEach((chip, index) =>
    chip.addEventListener('click', () => {
      type = ISSUE_TYPES[index].value;
      chips.forEach((other, otherIndex) =>
        other.setAttribute('aria-pressed', String(otherIndex === index))
      );
    })
  );
  const description = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เกิดอะไรขึ้น เช่น เครื่องผสม L1-M2 มีเสียงดัง',
      'aria-label': 'รายละเอียดปัญหา',
    },
  });
  const photos = createPhotoInput({ label: 'รูป (ไม่บังคับ)' });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-danger',
    text: '+ บันทึกปัญหา (แจ้งผู้จัดการ)',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!description.value.trim()) return message.showError('ใส่รายละเอียด');
    setBusy(button, true);
    const uploaded = photos.getFiles().length
      ? await uploadPhotos(context.dataService, photos.getFiles(), {
          entityType: 'production_issue',
          restricted: false,
        })
      : { ok: true, paths: [] };
    const result = uploaded.ok
      ? await context.dataService.rpc('report_production_issue', {
          target_order_id: batch.production_order_id,
          issue_type: type,
          description: description.value.trim(),
          target_batch_id: batch.id,
          photo_paths: uploaded.paths,
          device: deviceText(),
        })
      : uploaded;
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('production_issue_reported', {
      documentNumber: batch.batch_number,
      link: `#/batches/${batch.id}`,
      message: description.value.trim(),
    });
    reload();
  });
  section.append(
    element('details', {}, [
      element('summary', { className: 'button is-compact', text: '+ บันทึกปัญหา (พร้อมรูป)' }),
      element('div', { className: 'form' }, [
        element('div', { className: 'chip-choices' }, chips),
        description,
        photos.element,
        button,
        message.element,
      ]),
    ])
  );
  return section;
}
