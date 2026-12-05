/**
 * หน้าแก้สูตร BOM แบบระบบเดิม v1.11 (เจ้าของโปรเจกต์ขอ — เข้าใจง่ายกว่าเพิ่มทีละรายการ)
 * route: #/settings/skus/:skuId/formula · ใช้ได้: ผู้บริหาร R&D
 * ลำดับบนหน้า: บอกผลการบันทึก (แก้ทับ/เวอร์ชันใหม่) → วิธีกรอก % / กรัม + น้ำหนักต่อซอง + Batch + Loss
 *              → ตารางส่วนผสม (+ เพิ่มแถว · + เพิ่มสารใหม่เข้าระบบ) → ตารางบรรจุภัณฑ์ต่อหน่วยสินค้า → บันทึกสูตร
 * ตารางที่ใช้: skus, sku_packaging_levels, boms, v_bom_items, v_materials, material_categories,
 *              is_bom_in_use(), save_bom_formula(), create_material()
 * กติกาสำคัญ:
 *  - บันทึกทั้งสูตรครั้งเดียว (ฐานข้อมูลทำในคำสั่งเดียว ล้มทั้งหมดถ้าผิด)
 *  - เวอร์ชันยังไม่เคยใช้ผลิต/จอง → แก้ทับ · เคยใช้แล้ว → สร้างเวอร์ชันใหม่และเปิดใช้ (ใบสั่งผลิตเก่ายังชี้เวอร์ชันเดิม)
 *  - % รวมต้องเท่ากับ 100 (แบบระบบเดิม) ไม่ครบ = บันทึกไม่ได้ · ฐานข้อมูลตรวจซ้ำใน save_bom_formula()
 *  - ความลับสูตร: หน้านี้เปิดได้เฉพาะผู้บริหาร/R&D (เห็น % อยู่แล้ว) — ฐานข้อมูลตรวจซ้ำ
 */
import { element, emptyState } from '../../shared/ui/dom.js';
import { ICONS } from '../../shared/ui/icons.js';
import { createFormField, createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { baseUnitsPerLevel } from '../../shared/utils/packaging-units.js';
import { convertWeight } from '../../shared/utils/weight-units.js';
import {
  allForms,
  buildFormulaItems,
  describePerBaseUnit,
  describeSaveOutcome,
  gramsFromPercent,
  inputFromPercent,
  isWeightUnit,
  outputPerBatch,
  percentFromInput,
  percentFromQuantity,
  round,
} from './bom-formula-math.js';
import { toPackagingLevels } from './sku-packaging.js';
import { openQuickAddMaterialDialog } from './quick-add-material-dialog.js';

const DEFAULT_LOSS_PERCENT = 2;
const INGREDIENT_CATEGORIES = ['raw_material', 'other'];

/** เลือก BOM ที่จะแก้: ใช้งานอยู่ → ร่างล่าสุด → เวอร์ชันล่าสุด (เป็นต้นแบบ) */
export function pickEditingBom(boms) {
  const byVersionDesc = [...boms].sort((first, second) => second.version - first.version);
  return (
    boms.find((bom) => bom.status === 'active') ??
    byVersionDesc.find((bom) => bom.status === 'draft') ??
    byVersionDesc[0] ??
    null
  );
}

export async function renderBomFormulaEditorPage(container, { skuId }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const [skuResult, levelResult, bomResult, materialResult, categoryResult] = await Promise.all([
    dataService.getById('skus', skuId),
    dataService.list('sku_packaging_levels', { filters: [['sku_id', 'eq', skuId]] }),
    dataService.list('boms', { filters: [['sku_id', 'eq', skuId]] }),
    dataService.list('v_materials', {
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    dataService.list('material_categories', {
      filters: [['is_active', 'eq', true]],
      order: [['sort_order', true]],
    }),
  ]);
  const sku = skuResult.data;
  const backHref = `#/settings/skus/${skuId}`;
  if (!sku) {
    container.append(
      subHeader({ title: 'แก้สูตร', backHref }),
      pageBody([emptyState(skuResult.errorMessage ?? 'ไม่พบ SKU')])
    );
    return;
  }
  const levels = toPackagingLevels(levelResult.data ?? []);
  if (levels.length === 0) {
    container.append(
      subHeader({ title: `สูตร ${sku.code}`, eyebrow: 'แก้สูตร BOM', backHref }),
      pageBody([emptyState('ตั้งหน่วยบรรจุของ SKU ก่อน (ใช้คิดจำนวนซองและบรรจุภัณฑ์)')])
    );
    return;
  }
  const boms = bomResult.data ?? [];
  const editingBom = pickEditingBom(boms);
  const [itemResult, inUseResult] = editingBom
    ? await Promise.all([
        dataService.list('v_bom_items', {
          filters: [['bom_id', 'eq', editingBom.id]],
          order: [['sort_order', true]],
        }),
        dataService.rpc('is_bom_in_use', { target_bom_id: editingBom.id }),
      ])
    : [{ data: [] }, { data: false }];
  const nextVersion = boms.reduce((highest, bom) => Math.max(highest, bom.version), 0) + 1;
  const outcome = describeSaveOutcome(editingBom, inUseResult.data === true, nextVersion);
  const baseUnitName = levels[0].unitName;

  const materials = materialResult.data ?? [];
  const materialLabel = (material) =>
    `${material.code} · ${material.material_name ?? ''} (${material.stock_unit})`;
  const ingredientMaterials = materials.filter(
    (material) =>
      INGREDIENT_CATEGORIES.includes(material.category_code) && isWeightUnit(material.stock_unit)
  );
  const packagingMaterials = materials.filter(
    (material) => !INGREDIENT_CATEGORIES.includes(material.category_code)
  );
  const categoryOptions = (categoryResult.data ?? []).map((category) => ({
    value: category.code,
    label: category.name_th,
  }));
  const canAddMaterial = canWrite(position, 'materials');

  // ---------- ส่วนหัวสูตร ----------
  let mode = 'percent';
  const settingFields = [
    {
      name: 'unit_weight_grams',
      label: `น้ำหนัก 1 ${baseUnitName} (กรัม)`,
      type: 'number',
      min: 0,
      required: true,
      hint: 'เช่น 10 — ใช้คิด % ↔ กรัม และจำนวนที่ได้ต่อ Batch',
    },
    {
      name: 'batch_size_kg',
      label: 'ผลิตต่อ 1 Batch (kg)',
      type: 'number',
      min: 0,
      required: true,
      hint: 'เช่น 200',
    },
    {
      name: 'loss_allowance_percent',
      label: 'Loss Allowance (%)',
      type: 'number',
      min: 0,
      required: true,
      hint: 'เพิ่มปริมาณเบิกวัตถุดิบ: 100 kg + 2% = เบิก 102 kg',
    },
  ];
  const initialSettings = {
    unit_weight_grams:
      editingBom?.unit_weight_grams ??
      (editingBom
        ? round((editingBom.batch_size * 1000) / editingBom.output_base_units_per_batch, 4)
        : ''),
    batch_size_kg: editingBom?.batch_unit === 'kg' ? editingBom.batch_size : '',
    loss_allowance_percent: editingBom?.unit_weight_grams
      ? editingBom.loss_allowance_percent
      : DEFAULT_LOSS_PERCENT,
  };
  const settingElements = settingFields.map((field) =>
    createFormField(field, initialSettings[field.name])
  );
  const settingInput = (name) =>
    settingElements[settingFields.findIndex((field) => field.name === name)].querySelector('input');
  const numberOf = (name) => Number(settingInput(name).value);
  const outputLine = element('div', { className: 'card-subtitle' });
  const modeButtons = [
    { key: 'percent', label: 'กรอกแบบ %' },
    { key: 'grams', label: `กรัม/${baseUnitName}` },
    { key: 'milligrams', label: `มิลลิกรัม/${baseUnitName}` },
  ].map((item) =>
    element('button', {
      text: item.label,
      dataset: { mode: item.key },
      attributes: { type: 'button' },
    })
  );

  // ---------- ตารางส่วนผสม ----------
  const ingredientRows = [];
  const ingredientList = element('div', { className: 'list' });
  const percentLine = element('div', { className: 'callout tone-teal' });
  const materialById = Object.fromEntries(materials.map((material) => [material.id, material]));

  const addIngredientRow = (materialId = '', percent = '') => {
    const select = element('select', { attributes: { 'aria-label': 'สาร' } }, [
      element('option', { text: 'เลือกสาร...', attributes: { value: '' } }),
      ...ingredientMaterials.map((material) =>
        element('option', { text: materialLabel(material), attributes: { value: material.id } })
      ),
    ]);
    select.value = materialId;
    const valueInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: 'any',
        min: '0',
        'aria-label': 'ค่า',
      },
    });
    const computed = element('div', { className: 'formula-computed' });
    const row = { select, valueInput, computed, percent: percent === '' ? null : Number(percent) };
    const removeButton = element('button', {
      className: 'icon-button',
      text: '✕',
      attributes: { type: 'button', 'aria-label': 'ลบแถว' },
    });
    const rowElement = element('div', { className: 'formula-row' }, [
      select,
      valueInput,
      removeButton,
      computed,
    ]);
    removeButton.addEventListener('click', () => {
      ingredientRows.splice(ingredientRows.indexOf(row), 1);
      rowElement.remove();
      recompute();
    });
    select.addEventListener('change', recompute);
    valueInput.addEventListener('input', () => {
      row.percent = percentFromInput(mode, Number(valueInput.value), numberOf('unit_weight_grams'));
      recompute();
    });
    row.element = rowElement;
    ingredientRows.push(row);
    ingredientList.append(rowElement);
    showRowValue(row);
    return row;
  };

  // ค่าในช่องตามโหมด (เก็บเป็น % เสมอ แปลงตอนแสดง)
  const showRowValue = (row) => {
    if (row.percent === null || Number.isNaN(row.percent)) return;
    row.valueInput.value = round(
      inputFromPercent(mode, row.percent, numberOf('unit_weight_grams')),
      mode === 'milligrams' ? 2 : 4
    );
  };

  function recompute() {
    const unitWeight = numberOf('unit_weight_grams');
    const batchKilograms = numberOf('batch_size_kg');
    const output = outputPerBatch(batchKilograms, unitWeight);
    outputLine.textContent = output
      ? `Batch ${formatNumber(batchKilograms)} kg ÷ ${formatNumber(unitWeight, 4)} g = ${formatNumber(output, 0)} ${baseUnitName}`
      : 'กรอกน้ำหนักต่อหน่วยและขนาด Batch';
    let percentSum = 0;
    let gramSum = 0;
    for (const row of ingredientRows) {
      const percent = row.percent ?? 0;
      percentSum += percent;
      gramSum += gramsFromPercent(percent, unitWeight);
      const perBatch = batchKilograms > 0 ? (batchKilograms * percent) / 100 : 0;
      // แสดงอีก 2 แบบที่ไม่ได้กรอก + ปริมาณต่อ Batch ในหน่วยของสาร (kg/g/mg)
      const forms = allForms(percent, unitWeight);
      const stockUnit = materialById[row.select.value]?.stock_unit ?? 'kg';
      const perBatchText = isWeightUnit(stockUnit)
        ? `${formatNumber(convertWeight(perBatch, 'kg', stockUnit), 4)} ${stockUnit}/Batch`
        : `${formatNumber(perBatch, 4)} kg/Batch`;
      row.computed.textContent = `= ${[
        mode === 'percent' ? null : `${formatNumber(forms.percent, 4)}%`,
        mode === 'grams' ? null : `${formatNumber(forms.grams, 4)} g`,
        mode === 'milligrams' ? null : `${formatNumber(forms.milligrams, 2)} mg`,
      ]
        .filter(Boolean)
        .join(' · ')}/${baseUnitName} · ${perBatchText}`;
    }
    const difference = round(percentSum - 100);
    const complete = Math.abs(difference) < 0.005;
    percentLine.className = `callout ${complete ? 'tone-teal' : 'tone-red'}`;
    // เตือนเมื่อ % รวม ≠ 100 ทุกโหมด
    percentLine.textContent =
      mode === 'percent'
        ? `รวม ${formatNumber(percentSum, 4)}% ${complete ? '✓ ครบ 100%' : `⚠ ต้องเท่ากับ 100% (ต่าง ${formatNumber(difference, 4)}%)`}`
        : `รวมน้ำหนัก ${mode === 'grams' ? `${formatNumber(gramSum, 4)} g` : `${formatNumber(gramSum * 1000, 2)} mg`} / เป้าหมาย ${mode === 'grams' ? `${formatNumber(unitWeight, 4)} g` : `${formatNumber(unitWeight * 1000, 2)} mg`} ${complete ? '✓ ครบ 100%' : `⚠ % รวม ${formatNumber(percentSum, 2)}% ต้องเท่ากับ 100%`}`;
  }

  const setMode = (nextMode) => {
    mode = nextMode;
    modeButtons.forEach((button) =>
      button.setAttribute('aria-pressed', String(button.dataset.mode === mode))
    );
    ingredientRows.forEach((row) => {
      row.valueInput.placeholder = { percent: '%', grams: 'กรัม', milligrams: 'มิลลิกรัม' }[mode];
      showRowValue(row);
    });
    recompute();
  };
  modeButtons.forEach((button) =>
    button.addEventListener('click', () => setMode(button.dataset.mode))
  );
  // เปลี่ยนน้ำหนักต่อซอง: โหมดกรัม/มิลลิกรัม คงน้ำหนักที่กรอกไว้แล้วคิด % ใหม่ (แบบ v1.11) · โหมด % คง % ไว้
  settingElements.forEach((fieldElement) =>
    fieldElement.querySelector('input').addEventListener('input', () => {
      if (mode !== 'percent') {
        ingredientRows.forEach((row) => {
          if (row.valueInput.value !== '')
            row.percent = percentFromInput(
              mode,
              Number(row.valueInput.value),
              numberOf('unit_weight_grams')
            );
        });
      }
      recompute();
    })
  );

  // ---------- ตารางบรรจุภัณฑ์ ----------
  const packagingRows = [];
  const packagingList = element('div', { className: 'list' });
  const addPackagingRow = (materialId = '', level = 1, quantity = 1) => {
    const select = element('select', { attributes: { 'aria-label': 'บรรจุภัณฑ์' } }, [
      element('option', { text: 'เลือกบรรจุภัณฑ์...', attributes: { value: '' } }),
      ...packagingMaterials.map((material) =>
        element('option', { text: materialLabel(material), attributes: { value: material.id } })
      ),
    ]);
    select.value = materialId;
    const levelSelect = element(
      'select',
      { attributes: { 'aria-label': 'ใช้ต่อ' } },
      levels.map((item) =>
        element('option', {
          text: `ต่อ 1 ${item.unitName}`,
          attributes: { value: String(item.level) },
        })
      )
    );
    levelSelect.value = String(level);
    const quantityInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: 'any',
        min: '0',
        'aria-label': 'จำนวน',
      },
    });
    quantityInput.value = String(quantity);
    const computed = element('div', { className: 'formula-computed' });
    const update = () => {
      const perUnit = describePerBaseUnit(
        Number(quantityInput.value),
        baseUnitsPerLevel(levels, Number(levelSelect.value))
      );
      computed.textContent = `= ${perUnit} ต่อ 1 ${baseUnitName}`;
    };
    [levelSelect, quantityInput].forEach((control) => control.addEventListener('input', update));
    const removeButton = element('button', {
      className: 'icon-button',
      text: '✕',
      attributes: { type: 'button', 'aria-label': 'ลบแถว' },
    });
    const rowElement = element(
      'div',
      { className: 'formula-row', style: { 'grid-template-columns': 'minmax(0, 1fr) 72px 44px' } },
      [
        select,
        quantityInput,
        removeButton,
        element(
          'div',
          {
            className: 'formula-computed',
            style: { display: 'flex', gap: '8px', 'align-items': 'center' },
          },
          [levelSelect, computed]
        ),
      ]
    );
    const row = { select, levelSelect, quantityInput };
    removeButton.addEventListener('click', () => {
      packagingRows.splice(packagingRows.indexOf(row), 1);
      rowElement.remove();
    });
    packagingRows.push(row);
    packagingList.append(rowElement);
    update();
    return row;
  };

  // ค่าตั้งต้นจากสูตรเดิม · ไม่มีสูตร → แถวว่าง 1 แถว + บรรจุภัณฑ์ 1 แถวต่อชั้นบรรจุของ SKU (แบบ v1.11)
  const existingItems = itemResult.data ?? [];
  const existingIngredients = existingItems.filter((item) => item.usage_basis === 'per_batch');
  const existingPackaging = existingItems.filter(
    (item) => item.usage_basis === 'per_packaging_level'
  );
  if (existingIngredients.length === 0) addIngredientRow();
  existingIngredients.forEach((item) =>
    addIngredientRow(
      item.material_id,
      item.formula_percentage ??
        percentFromQuantity(item.quantity, editingBom.batch_size, item.stock_unit)
    )
  );
  if (existingPackaging.length === 0)
    levels.forEach((level) => addPackagingRow('', level.level, 1));
  existingPackaging.forEach((item) =>
    addPackagingRow(item.material_id, item.packaging_level, item.quantity)
  );

  const quickAddButton = (label, defaultCategory, defaultUnit, onCreated) => {
    if (!canAddMaterial) return null;
    const button = element(
      'button',
      { className: 'button is-compact', iconHtml: ICONS.plus, attributes: { type: 'button' } },
      [label]
    );
    button.addEventListener('click', () =>
      openQuickAddMaterialDialog({
        context,
        categoryOptions,
        defaultCategory,
        defaultUnit,
        title: label,
        onCreated,
      })
    );
    return button;
  };
  const addOption = (material, list, selector) => {
    materialById[material.id] = material;
    list.push(material);
    for (const row of selector())
      row.append(
        element('option', { text: materialLabel(material), attributes: { value: material.id } })
      );
  };
  const addIngredientButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มแถว',
    attributes: { type: 'button' },
  });
  addIngredientButton.addEventListener('click', () => addIngredientRow());
  const addPackagingButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มแถว',
    attributes: { type: 'button' },
  });
  addPackagingButton.addEventListener('click', () => addPackagingRow());

  // ---------- บันทึก ----------
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึกสูตร',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    const { items, percentTotal, errorMessage } = buildFormulaItems({
      mode: 'percent',
      unitWeightGrams: numberOf('unit_weight_grams'),
      batchSizeKilograms: numberOf('batch_size_kg'),
      ingredients: ingredientRows.map((row) => ({
        materialId: row.select.value,
        value: row.percent ?? 0,
        stockUnit: materialById[row.select.value]?.stock_unit ?? 'kg',
      })),
      packaging: packagingRows.map((row) => ({
        materialId: row.select.value,
        level: Number(row.levelSelect.value),
        quantity: Number(row.quantityInput.value),
      })),
    });
    if (errorMessage) return message.showError(errorMessage);
    // แบบระบบเดิม v1.11: % รวมต้องเท่ากับ 100.00% (คลาดได้ < 0.005) ไม่ครบ = บันทึกไม่ได้ (ยืนยัน 27 พ.ย. 2569)
    if (!percentTotal.isComplete) {
      const unitWeight = numberOf('unit_weight_grams');
      return message.showError(
        mode === 'grams'
          ? `น้ำหนักรวม (${formatNumber(gramsFromPercent(percentTotal.sum, unitWeight), 4)} g) ต้องเท่ากับน้ำหนัก 1 ${baseUnitName} (${formatNumber(unitWeight, 4)} g)`
          : `% รวมต้องเท่ากับ 100.00% (ตอนนี้ ${formatNumber(percentTotal.sum, 4)}%)`
      );
    }
    setBusy(saveButton, true);
    const result = await dataService.rpc('save_bom_formula', {
      target_sku_id: skuId,
      editing_bom_id: editingBom?.id ?? null,
      batch_size_kg: numberOf('batch_size_kg'),
      unit_weight_grams: numberOf('unit_weight_grams'),
      loss_allowance_percent: numberOf('loss_allowance_percent'),
      formula_items: items,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.hash = `#/settings/boms/${result.data.id}`;
  });

  container.append(
    subHeader({ title: `สูตร ${sku.code} · ${sku.name}`, eyebrow: 'แก้สูตร BOM', backHref }),
    pageBody([
      element('div', { className: `callout tone-${outcome.tone}`, text: outcome.text }),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'วิธีกรอกสูตร' }),
        element('div', { className: 'segmented' }, modeButtons),
        ...settingElements,
        outputLine,
      ]),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'ส่วนผสมวัตถุดิบ' }),
        ingredientList,
        percentLine,
        element('div', { className: 'button-row' }, [
          addIngredientButton,
          quickAddButton('+ เพิ่มสารใหม่เข้าระบบ', 'raw_material', 'kg', (material) => {
            addOption(material, ingredientMaterials, () => ingredientRows.map((row) => row.select));
            addIngredientRow(material.id);
          }),
        ]),
      ]),
      element('section', { className: 'card' }, [
        element('h2', {
          className: 'card-section-title',
          text: `บรรจุภัณฑ์ (จำนวนต่อหน่วยสินค้า)`,
        }),
        element('div', {
          className: 'muted',
          text: `เช่น ซองฟอยล์ 1 ต่อ 1 ${baseUnitName} · กล่อง 1 ต่อ 1 กล่อง · แถวที่ไม่เลือกบรรจุภัณฑ์จะไม่ถูกบันทึก`,
        }),
        packagingList,
        element('div', { className: 'button-row' }, [
          addPackagingButton,
          quickAddButton('+ เพิ่มบรรจุภัณฑ์ใหม่เข้าระบบ', 'packaging', 'pcs', (material) => {
            addOption(material, packagingMaterials, () => packagingRows.map((row) => row.select));
            addPackagingRow(material.id);
          }),
        ]),
      ]),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [
      element('a', { className: 'button', text: 'ยกเลิก', attributes: { href: backHref } }),
      saveButton,
    ])
  );
  setMode('percent');
}
