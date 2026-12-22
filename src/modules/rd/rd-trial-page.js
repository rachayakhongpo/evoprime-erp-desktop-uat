import { rdActionAllowed } from './rd-requirements.js';
import { editIcon } from '../../shared/ui/icon-actions.js';
/**
 * รอบทดลอง R&D — ดูสูตร/ผลชิม/รูป · เบิกสารทดลอง · พิมพ์ใบสูตร A4 · R&D/ผู้บริหาร
 * route: #/rd/:id/trials/:trialId · #/rd/:id/trials/:trialId/print
 * เบิกสารทดลอง: จำนวนซอง × กรัม × (1 + Loss%) → ใบตัดสต็อค (SD) แบบงานด่วน FIFO
 *               → ผู้จัดการโรงงาน/ผู้บริหารอนุมัติที่เมนูตัดสต็อค (request_rd_trial_deduction)
 * พิมพ์ A4: มีชื่อจริงของสาร — เก็บเป็นความลับ (เฉพาะ R&D/ผู้บริหาร)
 */
import { loadAttachmentUrls } from '../../shared/api/attachments.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { photoGallery } from '../../shared/ui/photo-input.js';
import {
  formatMoney,
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { deviceText, field, input, select } from './rd-form-ui.js';
import { deductionGrams, PRINT_NAME_MODES, TRIAL_GROUPS, trialItemLabel } from './rd-helpers.js';

async function loadTrial(dataService, trialId) {
  const [trialResult, itemResult] = await Promise.all([
    dataService.getById('v_rd_trials', trialId),
    dataService.list('v_rd_trial_items', {
      filters: [['trial_id', 'eq', trialId]],
      order: [['sort_order', true]],
    }),
  ]);
  return {
    trial: trialResult.data,
    items: itemResult.data ?? [],
    errorMessage: trialResult.errorMessage ?? itemResult.errorMessage,
  };
}

/** ตารางสูตรแยกกลุ่ม Active/Inactive/Flavor (แบบ v1) */
function formulaTable(trial, items, nameMode = 'full') {
  // สารชั่วคราว (ยังไม่มี Code) นับเลขลำดับ เพื่อใช้ในฉบับ Code
  const temporaryNumbers = new Map(
    items.filter((item) => !item.material_code).map((item, index) => [item, index + 1])
  );
  const header = ['สาร', 'g/ซอง', '%', 'บาท/kg', 'บาท/ซอง'];
  const rows = [];
  for (const group of TRIAL_GROUPS) {
    const groupItems = items.filter((item) => item.group_name === group);
    if (!groupItems.length) continue;
    rows.push(
      element('tr', {}, [element('th', { text: group, attributes: { colspan: '5' } })]),
      ...groupItems.map((item) =>
        element('tr', {}, [
          element('td', { text: trialItemLabel(item, nameMode, temporaryNumbers.get(item)) }),
          element('td', { className: 'num', text: formatNumber(item.grams_per_sachet, 4) }),
          element('td', { className: 'num', text: formatNumber(item.percent, 4) }),
          element('td', {
            className: 'num',
            text: item.price_per_kg === null ? '-' : formatMoney(item.price_per_kg),
          }),
          element('td', {
            className: 'num',
            text: item.price_per_kg === null ? '-' : formatMoney(item.cost_per_sachet),
          }),
        ])
      )
    );
  }
  rows.push(
    element('tr', {}, [
      element('th', { text: 'รวม' }),
      element('th', { className: 'num', text: formatNumber(trial.total_grams, 4) }),
      element('th', { className: 'num', text: formatNumber(trial.percent_total, 4) }),
      element('th', {}),
      element('th', { className: 'num', text: formatMoney(trial.cost_per_sachet) }),
    ])
  );
  return element('div', { style: { 'overflow-x': 'auto' } }, [
    element('table', { className: 'a4-table' }, [
      element('thead', {}, [
        element(
          'tr',
          {},
          header.map((text, index) => element('th', { className: index ? 'num' : '', text }))
        ),
      ]),
      element('tbody', {}, rows),
    ]),
  ]);
}

function summaryLines(trial) {
  return [
    `ซอง ${formatNumber(trial.sachet_size_g, 4)} g · รวม ${formatNumber(trial.percent_total, 4)}%${trial.is_complete ? ' ✓' : ` (ขาด ${formatNumber(trial.missing_grams, 4)} g)`}`,
    `ต้นทุน ${formatMoney(trial.cost_per_sachet)} บาท/ซอง · Markup ${formatNumber(trial.markup_percent)}% → ${formatMoney(trial.price_per_sachet)} บาท/ซอง${trial.missing_price_count ? ` · ไม่มีราคา ${trial.missing_price_count} รายการ` : ''}`,
    `ผลิต ${formatNumber(trial.produce_quantity, 0)} ซอง · Loss ${formatNumber(trial.loss_percent)}% → ใช้สาร ${formatNumber(trial.total_produce_grams / 1000, 4)} kg · ต้นทุนรวม ${formatMoney(trial.total_cost)} บาท`,
  ];
}

function deductionForm(trial, items, locations, { dataService, message }) {
  const sachetInput = input('number', '', {
    min: '1',
    step: '1',
    inputmode: 'numeric',
    'aria-label': 'จำนวนซองที่จะทดลอง',
  });
  const reasonInput = input('text', '', {
    placeholder: 'เช่น ทำตัวอย่างส่งลูกค้า 2 กล่อง',
    'aria-label': 'เหตุผล',
  });
  const destinationSelect = select(
    [
      { value: '', label: 'ใช้ไปเลย (ตัดออกจากคลัง)' },
      ...locations.map((location) => ({
        value: location.id,
        label: `ย้ายไป ${location.code} ${location.name ?? ''}`.trim(),
      })),
    ],
    '',
    { 'aria-label': 'ปลายทาง' }
  );
  const preview = element('div', { className: 'card-subtitle' });
  const refresh = () => {
    const sachets = Number(sachetInput.value);
    preview.textContent =
      sachets > 0
        ? items
            .map(
              (item) =>
                `${item.material_code ?? item.display_name} ${formatNumber(deductionGrams(item.grams_per_sachet, sachets, trial.loss_percent), 4)} g`
            )
            .join(' · ')
        : '';
  };
  sachetInput.addEventListener('input', refresh);
  const requestButton = element('button', {
    className: 'button is-primary',
    text: 'ขอเบิกสาร (รออนุมัติ)',
    attributes: { type: 'button' },
  });
  requestButton.addEventListener('click', async () => {
    message.clear();
    if (!(Number(sachetInput.value) > 0)) return message.showError('กรอกจำนวนซองมากกว่า 0');
    if (!reasonInput.value.trim()) return message.showError('ใส่เหตุผล (บังคับ)');
    setBusy(requestButton, true);
    const result = await dataService.rpc('request_rd_trial_deduction', {
      target_trial_id: trial.id,
      sachets: Number(sachetInput.value),
      reason: reasonInput.value,
      destination_location_id: destinationSelect.value || null,
      device: deviceText(),
    });
    setBusy(requestButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.hash = `#/stock/deductions/${result.data.id}`;
  });
  return element('section', { className: 'card form' }, [
    element('h2', { className: 'card-section-title', text: 'เบิกสารสำหรับทดลอง' }),
    field(
      'จำนวนซอง',
      sachetInput,
      `รวม Loss ${formatNumber(trial.loss_percent)}% · FIFO จากคลังหลัก`
    ),
    preview,
    field('เหตุผล *', reasonInput),
    field('ปลายทาง', destinationSelect),
    requestButton,
    element('div', {
      className: 'muted',
      text: 'ผู้จัดการโรงงาน/ผู้บริหารอนุมัติก่อนตัดจริง (คลังเห็นเฉพาะ Code สาร)',
    }),
  ]);
}

export async function renderRdTrialPage(container, { id, trialId }, context) {
  const { dataService } = context;
  const [{ trial, items, errorMessage }, photos, locationResult, reviewResult, flowResult] =
    await Promise.all([
      loadTrial(dataService, trialId),
      loadAttachmentUrls(dataService, 'rd_trial', [trialId]),
      dataService.list('storage_locations', {
        filters: [
          ['location_type', 'eq', 'wip'],
          ['is_active', 'eq', true],
        ],
        order: [['code', true]],
      }),
      dataService.list('rd_trial_reviews', { filters: [['trial_id', 'eq', trialId]], limit: 1 }),
      dataService.list('rd_handoffs', { filters: [['project_id', 'eq', id]], limit: 1 }),
    ]);
  if (!trial || trial.project_id !== id) {
    container.append(
      subHeader({ title: 'รอบทดลอง', backHref: `#/rd/${id}` }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบรอบทดลอง (เฉพาะ R&D/ผู้บริหาร)')])
    );
    return;
  }
  const open = !['customer_approved', 'closed'].includes(trial.project_status);
  const review = reviewResult.data?.[0];
  const canEdit =
    open &&
    flowResult.data?.[0]?.stage === 'trial' &&
    rdActionAllowed(context.sessionStore.getState().profile, 'trial_write');
  const message = createMessage();
  const linked = Number(trial.unlinked_count) === 0;
  const meta = (label, value) =>
    value
      ? element('div', { className: 'card-row' }, [
          element('span', { className: 'muted', text: label }),
          element('span', { text: value }),
        ])
      : null;
  const links = [
    canEdit && reviewResult.ok && !review
      ? editIcon(`#/rd/${id}/trials/${trialId}/edit`, `แก้ไขรอบทดลอง`)
      : null,
    canEdit
      ? element('a', {
          className: 'button',
          text: 'คัดลอกเป็นรอบใหม่',
          attributes: { href: `#/rd/${id}/trials/new/${trialId}` },
        })
      : null,
    element('a', {
      className: 'button',
      text: 'พิมพ์ใบสูตร A4',
      attributes: { href: `#/rd/${id}/trials/${trialId}/print` },
    }),
  ].filter(Boolean);

  container.append(
    subHeader({
      title: `รอบ ${trial.round_number}`,
      eyebrow: `${trial.project_number} · ${trial.project_name}`,
      backHref: `#/rd/${id}`,
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'card-row' }, [
          element('div', {
            className: 'card-title',
            text: `ทดลอง ${formatThaiShortDate(trial.trial_date)}`,
          }),
          trial.is_approved_trial
            ? statusChip('ลูกค้าอนุมัติ', 'teal')
            : statusChip(
                trial.is_complete ? 'ครบ 100%' : 'ไม่ครบ',
                trial.is_complete ? 'purple' : 'gold'
              ),
        ]),
        ...summaryLines(trial).map((text) => element('div', { className: 'card-subtitle', text })),
        meta('ผลชิม', trial.tasting_result),
        meta('คะแนน', trial.tasting_score ? '★'.repeat(trial.tasting_score) : null),
        meta('หมายเหตุ', trial.notes),
        meta('ผลประเมินรอบ', review ? (review.passed ? 'ผ่าน' : 'ไม่ผ่าน') : null),
        meta('ความคิดเห็นและสิ่งที่ต้องปรับ', review?.comment),
        linked
          ? null
          : element('div', {
              className: 'callout tone-gold',
              text: `มีสารชั่วคราว ${trial.unlinked_count} รายการ — เพิ่มสารในระบบ (ได้ Code M-xxxx) แล้วแก้รอบนี้ให้เลือกสารนั้น ก่อนเบิก/ทำ BOM`,
            }),
      ]),
      element('section', { className: 'card' }, [formulaTable(trial, items)]),
      photoGallery(photos),
      element('div', { className: 'button-row' }, links),
      linked && trial.project_status !== 'closed'
        ? deductionForm(trial, items, locationResult.data ?? [], { dataService, message })
        : null,
      message.element,
    ])
  );
}

/** ใบสูตรทดลอง A4 (ลับ — มีชื่อจริงของสาร) */
export async function renderRdTrialPrintPage(container, { id, trialId }, context) {
  const { trial, items, errorMessage } = await loadTrial(context.dataService, trialId);
  if (!trial) {
    container.append(
      subHeader({ title: 'พิมพ์ใบสูตร', backHref: `#/rd/${id}` }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบรอบทดลอง')])
    );
    return;
  }
  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์',
    attributes: { type: 'button' },
    on: { click: () => window.print() },
  });
  // เลือกฉบับก่อนพิมพ์: Code (ค่าเริ่มต้น) / เต็ม (ชื่อจริง)
  let nameMode = 'code';
  const tableHolder = element('div');
  const modeTitle = element('div', { className: 'muted' });
  const modeButtons = PRINT_NAME_MODES.map((mode) =>
    element('button', {
      className: 'chip-choice',
      text: mode.label,
      attributes: { type: 'button' },
    })
  );
  const renderMode = () => {
    modeButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(PRINT_NAME_MODES[index].value === nameMode))
    );
    modeTitle.textContent =
      nameMode === 'code'
        ? 'ฉบับ Code — แสดงเฉพาะรหัสสาร'
        : 'ฉบับเต็ม — มีชื่อสารจริง (ความลับสูงสุด)';
    tableHolder.replaceChildren(formulaTable(trial, items, nameMode));
  };
  modeButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      nameMode = PRINT_NAME_MODES[index].value;
      renderMode();
    })
  );
  renderMode();
  container.append(
    subHeader({
      title: 'ใบสูตรทดลอง',
      backHref: `#/rd/${id}/trials/${trialId}`,
      actions: [printButton],
      below: [element('div', { className: 'chip-choices no-print' }, modeButtons)],
    }),
    pageBody([
      element('article', { className: 'a4-document' }, [
        element('h2', { text: 'ใบสูตรทดลอง R&D — ลับ (ห้ามเผยแพร่)' }),
        element('div', {
          text: `${trial.project_number} · ${trial.project_name} · รอบ ${trial.round_number} · ${formatThaiShortDate(trial.trial_date)}`,
        }),
        ...summaryLines(trial).map((text) => element('div', { text })),
        modeTitle,
        tableHolder,
        trial.tasting_result ? element('p', { text: `ผลชิม: ${trial.tasting_result}` }) : null,
        trial.notes ? element('p', { text: `หมายเหตุ: ${trial.notes}` }) : null,
        element('div', {
          className: 'muted',
          style: { 'font-size': '11px' },
          text: `เอกสารนี้สร้างจากระบบ ERP 2.0 · พิมพ์เมื่อ ${formatThaiDateTime(new Date())}`,
        }),
      ]),
    ])
  );
}
