/**
 * บันทึกรอบทดลอง R&D (สูตรทดลอง + ผลชิม + รูป) — R&D/ผู้บริหาร · แบบหน้าสูตร v1.11
 * route: #/rd/:id/trials/new · #/rd/:id/trials/new/:fromTrialId (คัดลอกจากรอบเดิม) · #/rd/:id/trials/:trialId/edit
 * ทำอะไร:
 *  - น้ำหนักต่อซอง · จำนวนผลิต · Loss% · Markup%
 *  - รายการสาร: กลุ่ม (Active/Inactive/Flavor) · สารในระบบ (M-0001 + ชื่อจริง) หรือชื่อชั่วคราว
 *    · ปริมาณกรอกได้ 3 แบบสลับกัน (กรัม/ซอง · % · mg/ซอง) · ราคา/kg (เติมราคาล่าสุดให้ แก้ได้)
 *  - สรุปสด: รวม % · ขาด/เกินกี่กรัม · ต้นทุน/ซอง · ราคาแนะนำ · ใช้สารรวม · ต้นทุนรวม
 *  - ผลชิม · คะแนน 1-5 · หมายเหตุ · ถ่ายรูป (เก็บ restricted/ — เห็นเฉพาะ R&D/ผู้บริหาร)
 * ตารางที่ใช้: rd_projects · v_rd_trials · v_rd_trial_items · v_materials · v_material_latest_prices · save_rd_trial()
 */
import { listAllRows } from '../../shared/ui/list-pagination.js';
import { rdActionAllowed } from './rd-requirements.js';
import { uploadPhotos } from '../../shared/api/attachments.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { formatMoney, formatNumber } from '../../shared/utils/thai-format.js';
import { field, input, select, todayKey } from './rd-form-ui.js';
import {
  gramsFromInput,
  inputFromGrams,
  pricePerKgFromStockUnit,
  readTrialRows,
  TRIAL_GROUPS,
  TRIAL_INPUT_MODES,
  trialRowCalc,
  trialSummary,
} from './rd-helpers.js';

const FREE_NAME_VALUE = '__free__';

async function loadSourceTrial(dataService, trialId) {
  if (!trialId) return { trial: null, items: [] };
  const [trialResult, itemResult] = await Promise.all([
    dataService.getById('v_rd_trials', trialId),
    dataService.list('v_rd_trial_items', {
      filters: [['trial_id', 'eq', trialId]],
      order: [['sort_order', true]],
    }),
  ]);
  return { trial: trialResult.data, items: itemResult.data ?? [] };
}

export async function renderRdTrialFormPage(container, { id, trialId, fromTrialId }, context) {
  const { dataService } = context;
  const [
    projectResult,
    source,
    materialResult,
    priceResult,
    densityResult,
    supplierResult,
    flowResult,
    reviewResult,
  ] = await Promise.all([
    dataService.getById('v_rd_projects', id),
    loadSourceTrial(dataService, trialId ?? fromTrialId),
    dataService.list('v_materials', {
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    dataService.list('v_material_latest_prices'),
    dataService.list('materials', { select: 'id, density_kg_per_l' }),
    listAllRows(dataService, 'suppliers', {
      select: 'id,name',
      filters: [['is_active', 'eq', true]],
      order: [
        ['name', true],
        ['id', true],
      ],
    }),
    dataService.list('rd_handoffs', { filters: [['project_id', 'eq', id]], limit: 1 }),
    trialId
      ? dataService.list('rd_trial_reviews', { filters: [['trial_id', 'eq', trialId]], limit: 1 })
      : { ok: true, data: [] },
  ]);
  const project = projectResult.data;
  const backHref = trialId ? `#/rd/${id}/trials/${trialId}` : `#/rd/${id}`;
  if (!project || ['customer_approved', 'closed'].includes(project.status)) {
    container.append(
      subHeader({ title: 'รอบทดลอง', backHref }),
      pageBody([
        emptyState(
          project
            ? 'งานนี้ลูกค้าอนุมัติ/ปิดแล้ว เพิ่มหรือแก้รอบทดลองไม่ได้'
            : (projectResult.errorMessage ?? 'ไม่พบงาน R&D (เฉพาะ R&D/ผู้บริหาร)')
        ),
      ])
    );
    return;
  }
  if (
    !rdActionAllowed(context.sessionStore.getState().profile, 'trial_write') ||
    flowResult.data?.[0]?.stage !== 'trial' ||
    !reviewResult.ok ||
    reviewResult.data?.length ||
    ((trialId || fromTrialId) && source.trial?.project_id !== id)
  ) {
    container.append(
      subHeader({ title: 'รอบทดลอง', backHref }),
      pageBody([
        emptyState('บันทึกสูตรได้เฉพาะขั้นทดลอง และต้องคัดลอกรอบที่ประเมินแล้วเป็นรอบใหม่'),
      ])
    );
    return;
  }
  const sourceTrial = source.trial;
  const supplierNames = [...new Set((supplierResult.data ?? []).map(({ name }) => name))];
  const materials = materialResult.data ?? [];
  const materialById = Object.fromEntries(materials.map((material) => [material.id, material]));
  const densityById = Object.fromEntries(
    (densityResult.data ?? []).map((row) => [row.id, row.density_kg_per_l])
  );
  // ราคาล่าสุด: ซื้อล่าสุดก่อน → มาตรฐาน
  const latestPrice = {};
  for (const price of priceResult.data ?? []) {
    if (!latestPrice[price.material_id] || price.price_type === 'last_purchase')
      latestPrice[price.material_id] = price.unit_price;
  }
  const defaultPricePerKg = (materialId) => {
    const material = materialById[materialId];
    if (!material) return null;
    return pricePerKgFromStockUnit(
      latestPrice[materialId],
      material.stock_unit,
      densityById[materialId]
    );
  };

  // ---------- หัวรอบ ----------
  const dateInput = input('date', trialId ? sourceTrial?.trial_date : todayKey(), {
    'aria-label': 'วันที่ทดลอง',
  });
  const sachetInput = input('number', sourceTrial?.sachet_size_g ?? 10, {
    min: '0',
    step: 'any',
    inputmode: 'decimal',
    'aria-label': 'น้ำหนักต่อซอง',
  });
  const produceInput = input('number', sourceTrial?.produce_quantity ?? 100, {
    min: '1',
    step: '1',
    inputmode: 'numeric',
    'aria-label': 'จำนวนผลิต',
  });
  const lossInput = input('number', sourceTrial?.loss_percent ?? 0, {
    min: '0',
    max: '50',
    step: 'any',
    inputmode: 'decimal',
    'aria-label': 'Loss',
  });
  const markupInput = input('number', sourceTrial?.markup_percent ?? 20, {
    min: '0',
    step: 'any',
    inputmode: 'decimal',
    'aria-label': 'Markup',
  });
  const modeSelect = select(
    TRIAL_INPUT_MODES.map((mode) => ({ value: mode.value, label: mode.label })),
    'g',
    { 'aria-label': 'กรอกปริมาณเป็น' }
  );
  const tastingInput = element('textarea', {
    attributes: { rows: '2', 'aria-label': 'ผลชิม', placeholder: 'เช่น หวานไป กลิ่นส้มอ่อน' },
  });
  tastingInput.value = trialId ? (sourceTrial?.tasting_result ?? '') : '';
  const scoreSelect = select(
    [
      { value: '', label: '-' },
      ...[1, 2, 3, 4, 5].map((score) => ({ value: String(score), label: '★'.repeat(score) })),
    ],
    trialId && sourceTrial?.tasting_score ? String(sourceTrial.tasting_score) : '',
    { 'aria-label': 'คะแนนชิม' }
  );
  const notesInput = element('textarea', { attributes: { rows: '2', 'aria-label': 'หมายเหตุ' } });
  notesInput.value = trialId
    ? (sourceTrial?.notes ?? '')
    : fromTrialId && sourceTrial
      ? `ปรับจากรอบ ${sourceTrial.round_number}`
      : '';
  const photos = createPhotoInput({
    label: 'แนบไฟล์ตัวอย่าง',
    multiple: true,
    showSelection: true,
  });

  // ---------- รายการสาร ----------
  const rows = [];
  const rowList = element('div', { className: 'list' });
  const summaryBox = element('div', { className: 'callout tone-teal' });
  const materialOptions = [
    { value: '', label: 'เลือกสาร...' },
    { value: FREE_NAME_VALUE, label: '— สารใหม่ (ยังไม่มีในระบบ) พิมพ์ชื่อ —' },
    ...materials.map((material) => ({
      value: material.id,
      label: `${material.code} · ${material.material_name ?? '-'}`,
    })),
  ];
  const mode = () => modeSelect.value;
  const sachet = () => Number(sachetInput.value) || 0;

  const recompute = () => {
    for (const row of rows) {
      const calc = trialRowCalc({ grams: row.grams, pricePerKg: row.priceInput.value }, sachet());
      row.info.textContent =
        row.grams > 0
          ? `${formatNumber(row.grams, 4)} g · ${formatNumber(calc.percent, 4)}% · ${calc.missingPrice ? 'ไม่มีราคา' : `${formatMoney(calc.costPerSachet)} บาท/ซอง`}`
          : '';
    }
    const summary = trialSummary(
      rows.map((row) => ({
        grams: row.grams,
        pricePerKg: row.priceInput.value,
        group: row.groupSelect.value,
      })),
      {
        sachetGrams: sachet(),
        produceQuantity: produceInput.value,
        lossPercent: lossInput.value,
        markupPercent: markupInput.value,
      }
    );
    summaryBox.className = `callout ${summary.isComplete ? 'tone-teal' : 'tone-gold'}`;
    summaryBox.replaceChildren(
      element('strong', {
        text: `รวม ${formatNumber(summary.percentTotal, 4)}% (${formatNumber(summary.totalGrams, 4)} g)${
          summary.isComplete
            ? ' ✓ ครบ 100%'
            : summary.missingGrams > 0
              ? ` · ขาด ${formatNumber(summary.missingGrams, 4)} g`
              : ` · เกิน ${formatNumber(-summary.missingGrams, 4)} g`
        }`,
      }),
      element('div', {
        text: `ต้นทุน ${formatMoney(summary.costPerSachet)} บาท/ซอง · ราคาแนะนำ (Markup ${formatNumber(markupInput.value || 0)}%) ${formatMoney(summary.pricePerSachet)} บาท/ซอง${summary.missingPriceCount ? ` · ไม่มีราคา ${summary.missingPriceCount} รายการ` : ''}`,
      }),
      element('div', {
        text: `ผลิต ${formatNumber(produceInput.value || 0, 0)} ซอง (Loss ${formatNumber(lossInput.value || 0)}%) → ใช้สารรวม ${formatNumber(summary.totalProduceGrams / 1000, 4)} kg · ต้นทุนรวม ${formatMoney(summary.totalCost)} บาท`,
      }),
      element('div', {
        className: 'muted',
        text: TRIAL_GROUPS.map(
          (group) => `${group} ${formatNumber(summary.groupGrams[group] ?? 0, 4)} g`
        ).join(' · '),
      })
    );
  };

  const addRow = (item = {}) => {
    const groupSelect = select(
      TRIAL_GROUPS.map((group) => ({ value: group, label: group })),
      item.group_name ?? 'Active',
      { 'aria-label': 'กลุ่ม' }
    );
    const materialSelect = select(
      materialOptions,
      item.material_id ?? (item.free_name ? FREE_NAME_VALUE : ''),
      { 'aria-label': 'สาร' }
    );
    const freeNameInput = input('text', item.free_name, {
      placeholder: 'ชื่อสารชั่วคราว (ผูก Code ก่อนทำ BOM)',
      'aria-label': 'ชื่อชั่วคราว',
    });
    const amountInput = input('number', '', {
      min: '0',
      step: 'any',
      inputmode: 'decimal',
      'aria-label': 'ปริมาณ',
    });
    const priceInput = input('number', item.price_per_kg, {
      min: '0',
      step: 'any',
      inputmode: 'decimal',
      'aria-label': 'ราคา/kg',
      placeholder: 'บาท/kg',
    });
    const previousSupplier = item.supplier_name;
    const supplierInput = select(
      [
        { value: '', label: 'ไม่ระบุ Supplier' },
        ...supplierNames.map((name) => ({ value: name, label: name })),
        ...(previousSupplier && !supplierNames.includes(previousSupplier)
          ? [{ value: previousSupplier, label: `${previousSupplier} (จากรอบเดิม)` }]
          : []),
      ],
      previousSupplier,
      { 'aria-label': 'Supplier' }
    );
    const info = element('div', { className: 'card-subtitle' });
    const row = {
      groupSelect,
      materialSelect,
      freeNameInput,
      amountInput,
      priceInput,
      supplierInput,
      info,
      grams: Number(item.grams_per_sachet) || 0,
    };
    const freeField = field('ชื่อสารชั่วคราว', freeNameInput);
    const refreshFree = () => {
      freeField.hidden = materialSelect.value !== FREE_NAME_VALUE;
    };
    const showAmount = () => {
      amountInput.value = row.grams ? String(inputFromGrams(row.grams, mode(), sachet())) : '';
    };
    row.showAmount = showAmount;
    showAmount();
    refreshFree();
    materialSelect.addEventListener('change', () => {
      refreshFree();
      if (priceInput.value === '' && materialById[materialSelect.value]) {
        const price = defaultPricePerKg(materialSelect.value);
        if (price !== null) priceInput.value = String(price);
      }
      recompute();
    });
    amountInput.addEventListener('input', () => {
      row.grams = gramsFromInput(amountInput.value, mode(), sachet()) ?? 0;
      recompute();
    });
    [priceInput, groupSelect].forEach((control) => control.addEventListener('input', recompute));

    const rowElement = element('div', { className: 'card rd-trial-ingredient' }, [
      element('div', { className: 'quotation-row-grid' }, [
        field('กลุ่ม', groupSelect),
        field('ปริมาณ', amountInput),
        field('ราคา/kg', priceInput),
      ]),
      field('สาร', materialSelect),
      freeField,
      field('Supplier', supplierInput),
      info,
      element('button', {
        className: 'quiet-icon-action rd-remove-ingredient',
        text: '×',
        attributes: { type: 'button', 'aria-label': 'ลบแถวสาร', title: 'ลบแถวสาร' },
        on: {
          click: () => {
            rows.splice(rows.indexOf(row), 1);
            rowElement.remove();
            recompute();
          },
        },
      }),
    ]);

    rows.push(row);
    rowList.append(rowElement);
  };

  // เปลี่ยนโหมด/น้ำหนักซอง: เก็บกรัมเดิม แสดงค่าใหม่ (เปลี่ยนน้ำหนักซอง % จะเปลี่ยนตาม)
  modeSelect.addEventListener('change', () => rows.forEach((row) => row.showAmount()));
  sachetInput.addEventListener('input', () => {
    rows.forEach((row) => row.showAmount());
    recompute();
  });
  [produceInput, lossInput, markupInput].forEach((control) =>
    control.addEventListener('input', recompute)
  );
  (source.items.length ? source.items : [{}]).forEach(addRow);
  recompute();

  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มสาร',
    attributes: { type: 'button' },
    on: {
      click: () => {
        addRow();
        recompute();
      },
    },
  });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: trialId ? 'บันทึกการแก้ไข' : 'บันทึกรอบทดลอง',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    if (!(sachet() > 0)) return message.showError('กรอกน้ำหนักต่อซอง (กรัม)');
    const { items, errorMessage } = readTrialRows(
      rows.map((row) => ({
        group: row.groupSelect.value,
        materialId: materialById[row.materialSelect.value] ? row.materialSelect.value : null,
        freeName: row.materialSelect.value === FREE_NAME_VALUE ? row.freeNameInput.value : '',
        grams: row.grams,
        pricePerKg: row.priceInput.value,
        supplierName: row.supplierInput.value,
      }))
    );
    if (errorMessage) return message.showError(errorMessage);
    setBusy(saveButton, true);
    const upload = await uploadPhotos(dataService, photos.getFiles(), {
      entityType: 'rd_trial',
      restricted: true,
    });
    if (!upload.ok) {
      setBusy(saveButton, false);
      return message.showError(upload.errorMessage);
    }
    const result = await dataService.rpc('save_rd_trial', {
      target_project_id: id,
      target_trial_id: trialId ?? null,
      trial: {
        trial_date: dateInput.value || null,
        sachet_size_g: sachet(),
        produce_quantity: Number(produceInput.value) || 100,
        loss_percent: Number(lossInput.value) || 0,
        markup_percent: Number(markupInput.value) || 0,
        tasting_result: tastingInput.value,
        tasting_score: scoreSelect.value ? Number(scoreSelect.value) : null,
        notes: notesInput.value,
      },
      items,
      photo_paths: upload.paths,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (context.onEditSaved) return context.onEditSaved();
    window.location.hash = `#/rd/${id}/trials/${result.data.id}`;
  });

  const title = trialId
    ? `แก้รอบ ${sourceTrial?.round_number ?? ''}`
    : fromTrialId && sourceTrial
      ? `รอบใหม่ (จากรอบ ${sourceTrial.round_number})`
      : 'รอบทดลองใหม่';
  container.append(
    subHeader({
      title,
      eyebrow: `${project.document_number} · ${project.project_name}`,
      backHref,
    }),
    pageBody([
      element('section', { className: 'card form' }, [
        element('div', { className: 'quotation-row-grid' }, [
          field('วันที่ทดลอง', dateInput),
          field('น้ำหนัก/ซอง (g) *', sachetInput),
          field('จำนวนผลิต (ซอง)', produceInput),
        ]),
        element('div', { className: 'quotation-row-grid' }, [
          field('Loss (%)', lossInput),
          field('Markup (%)', markupInput),
          field('กรอกปริมาณเป็น', modeSelect),
        ]),
      ]),
      element('h2', { className: 'section-heading-title', text: 'สูตรทดลอง' }),
      rowList,
      addButton,
      supplierResult.ok
        ? null
        : element('p', { className: 'muted', text: 'โหลดทะเบียน Supplier ไม่สำเร็จ' }),
      summaryBox,
      element('section', { className: 'card form' }, [
        field('ผลชิม', tastingInput),
        field('คะแนน', scoreSelect),
        field('หมายเหตุ', notesInput),
        photos.element,
      ]),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [saveButton])
  );
}
