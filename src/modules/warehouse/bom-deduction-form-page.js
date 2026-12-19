/**
 * ขอตัดสต็อค BOM+FIFO (เมนูแยก · Blueprint 4.7 · แบบระบบเดิม v1.11 "สูตร & ตัดสต็อค")
 * route: #/stock/deductions/new
 * ลำดับบนหน้า: SKU (มี BOM ใช้งานอยู่) → จำนวน ซอง/Batch → ประเภทงาน (ด่วน/ทดลอง/R&D/อื่น ๆ) → เหตุผล (บังคับ)
 *              → ปลายทาง (ใช้ไปเลย / ห้อง WIP) → ตัวอย่างรายการสาร (Code) + Lot ตาม FIFO + พอ/ไม่พอ → ส่งขออนุมัติ
 * ตารางที่ใช้: boms (active) + skus, v_bom_item_quantities, bom_items, v_stock_lots (คลังหลัก ผ่าน QC), storage_locations (WIP)
 *              + request_bom_stock_deduction()
 * กติกาสำคัญ:
 *  - ไม่ผ่านใบเบิก/Batch — ใช้กับงานด่วน/งานทดลอง/R&D · ผู้จัดการ/ผู้บริหารอนุมัติก่อนตัดจริง
 *  - ต้องใช้ = สูตรต่อ Batch × จำนวน Batch × (1 + Loss %) · บรรจุภัณฑ์ไม่คูณ Loss
 *  - แสดง Code เท่านั้น (Blueprint 11.2) · ตัวอย่าง Lot อาจเปลี่ยนตอนอนุมัติถ้าสต็อกเปลี่ยน
 */
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import {
  allocateFifo,
  batchFactor,
  DEDUCTION_PURPOSES,
  requiredQuantities,
} from './bom-deduction-helpers.js';
import { quantityText } from './inventory-helpers.js';

const field = (label, control) =>
  element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    control,
  ]);

export async function renderBomDeductionFormPage(container, _params, context) {
  const { dataService } = context;
  const [bomResult, wipResult] = await Promise.all([
    dataService.list('boms', {
      select:
        'id, sku_id, version, output_base_units_per_batch, loss_allowance_percent, skus(code, name)',
      filters: [['status', 'eq', 'active']],
    }),
    dataService.list('storage_locations', {
      filters: [
        ['location_type', 'eq', 'wip'],
        ['is_active', 'eq', true],
      ],
      order: [['code', true]],
    }),
  ]);
  const boms = (bomResult.data ?? []).sort((first, second) =>
    (first.skus?.code ?? '').localeCompare(second.skus?.code ?? '')
  );
  const message = createMessage();
  const skuSelect = element('select', { attributes: { 'aria-label': 'SKU' } }, [
    element('option', { text: 'เลือก SKU...', attributes: { value: '' } }),
    ...boms.map((bom) =>
      element('option', {
        text: `${bom.skus?.code} · ${bom.skus?.name} (BOM v${bom.version})`,
        attributes: { value: bom.id },
      })
    ),
  ]);
  const quantity = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': 'จำนวน',
    },
  });
  let unit = 'base_units';
  const unitButtons = [
    { value: 'base_units', label: 'ซอง (หน่วยเล็กสุด)' },
    { value: 'batches', label: 'Batch' },
  ].map((item) => {
    const button = element('button', { text: item.label, attributes: { type: 'button' } });
    button.addEventListener('click', () => {
      unit = item.value;
      refreshChoices();
      refreshPreview();
    });
    return { item, button };
  });
  let purpose = 'urgent';
  const purposeButtons = DEDUCTION_PURPOSES.map((item) => {
    const button = element('button', {
      className: 'chip-choice',
      text: item.label,
      attributes: { type: 'button' },
    });
    button.addEventListener('click', () => {
      purpose = item.value;
      refreshChoices();
    });
    return { item, button };
  });
  const refreshChoices = () => {
    unitButtons.forEach(({ item, button }) =>
      button.setAttribute('aria-pressed', String(item.value === unit))
    );
    purposeButtons.forEach(({ item, button }) =>
      button.setAttribute('aria-pressed', String(item.value === purpose))
    );
  };
  const reason = element('textarea', {
    attributes: {
      rows: '2',
      'aria-label': 'เหตุผล',
      placeholder: 'เช่น ลูกค้าขอตัวอย่างด่วน 3,000 ซอง',
    },
  });
  const destination = element('select', { attributes: { 'aria-label': 'ปลายทาง' } }, [
    element('option', { text: 'ใช้ไปเลย (ตัดออกจากสต็อก)', attributes: { value: '' } }),
    ...(wipResult.data ?? []).map((location) =>
      element('option', { text: `ย้ายเข้า ${location.code}`, attributes: { value: location.id } })
    ),
  ]);
  const preview = element('section', { className: 'card' });
  let bomLines = [];
  let lotsByMaterial = {};

  const loadBom = async () => {
    bomLines = [];
    lotsByMaterial = {};
    const bom = boms.find((row) => row.id === skuSelect.value);
    if (!bom) return;
    const [quantityResult, itemResult] = await Promise.all([
      dataService.list('v_bom_item_quantities', { filters: [['bom_id', 'eq', bom.id]] }),
      dataService.list('bom_items', {
        select: 'id, usage_basis',
        filters: [['bom_id', 'eq', bom.id]],
      }),
    ]);
    const basisById = Object.fromEntries(
      (itemResult.data ?? []).map((row) => [row.id, row.usage_basis])
    );
    bomLines = (quantityResult.data ?? []).map((row) => ({
      ...row,
      usage_basis: basisById[row.bom_item_id],
    }));
    const materialIds = [...new Set(bomLines.map((row) => row.material_id))];
    if (materialIds.length) {
      const lotResult = await dataService.list('v_stock_lots', {
        filters: [
          ['material_id', 'in', `(${materialIds.join(',')})`],
          ['location_type', 'eq', 'main'],
          ['status', 'eq', 'released'],
        ],
        order: [['fifo_rank', true]],
      });
      for (const lot of lotResult.data ?? []) (lotsByMaterial[lot.material_id] ??= []).push(lot);
    }
  };

  const refreshPreview = () => {
    const bom = boms.find((row) => row.id === skuSelect.value);
    if (!bom) {
      preview.replaceChildren(element('div', { className: 'muted', text: 'เลือก SKU ก่อน' }));
      return;
    }
    const factor = batchFactor(quantity.value, unit, bom.output_base_units_per_batch);
    if (!factor) {
      preview.replaceChildren(element('div', { className: 'muted', text: 'กรอกจำนวน' }));
      return;
    }
    const rows = requiredQuantities(bomLines, factor, bom.loss_allowance_percent);
    const plans = rows.map((row) => ({
      row,
      plan: allocateFifo(lotsByMaterial[row.material_id] ?? [], row.required),
    }));
    const allSufficient = plans.every(({ plan }) => plan.sufficient);
    preview.replaceChildren(
      element('div', { className: 'card-row' }, [
        element('h2', { className: 'card-section-title', text: 'ตัวอย่างรายการที่จะตัด (FIFO)' }),
        statusChip(allSufficient ? 'พอทุกรายการ' : 'มีรายการไม่พอ', allSufficient ? 'teal' : 'red'),
      ]),
      element('div', {
        className: 'muted',
        text: `${formatNumber(factor, 4)} Batch × BOM v${bom.version} · Loss ${formatNumber(bom.loss_allowance_percent)}% · บรรจุภัณฑ์ใช้ Loss ตามรายการ`,
      }),
      ...plans.map(({ row, plan }) =>
        element('div', { className: 'report-step' }, [
          element('div', { className: 'card-row' }, [
            element('strong', {
              text: `${row.material_code} · ต้องใช้ ${quantityText(row.required, row.stock_unit)}`,
            }),
            statusChip(
              plan.sufficient ? 'พอ' : `ขาด ${formatNumber(plan.shortage, 4)}`,
              plan.sufficient ? 'teal' : 'red'
            ),
          ]),
          element('div', {
            className: 'card-subtitle',
            text: plan.picks.length
              ? plan.picks
                  .map((pick) => `${pick.lot_number} ${formatNumber(pick.quantity, 4)}`)
                  .join(' · ')
              : 'ไม่มี Lot ผ่าน QC ในคลังหลัก',
          }),
        ])
      )
    );
  };

  skuSelect.addEventListener('change', async () => {
    await loadBom();
    refreshPreview();
  });
  quantity.addEventListener('input', refreshPreview);
  refreshChoices();
  refreshPreview();

  const submit = element('button', {
    className: 'button is-primary is-large',
    text: 'ส่งขออนุมัติตัดสต็อค',
    attributes: { type: 'button' },
  });
  submit.addEventListener('click', async () => {
    message.clear();
    const bom = boms.find((row) => row.id === skuSelect.value);
    if (!bom) return message.showError('เลือก SKU');
    if (!(Number(quantity.value) > 0)) return message.showError('กรอกจำนวนมากกว่า 0');
    if (!reason.value.trim()) return message.showError('ใส่เหตุผล (บังคับ)');
    setBusy(submit, true);
    const result = await dataService.rpc('request_bom_stock_deduction', {
      target_sku_id: bom.sku_id,
      quantity: Number(quantity.value),
      quantity_unit: unit,
      purpose,
      reason: reason.value.trim(),
      destination_location_id: destination.value || null,
      device: navigator.userAgent,
    });
    setBusy(submit, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.hash = `#/stock/deductions/${result.data.id}`;
  });

  container.append(
    subHeader({
      title: 'ขอตัดสต็อค BOM',
      eyebrow: 'ตัดสต็อค BOM+FIFO',
      backHref: '#/stock/deductions',
    }),
    pageBody([
      boms.length
        ? element('section', { className: 'card' }, [
            field('SKU', skuSelect),
            element(
              'div',
              { className: 'segmented' },
              unitButtons.map(({ button }) => button)
            ),
            field('จำนวน', quantity),
            element('div', { className: 'field' }, [
              element('span', { className: 'field-label', text: 'ประเภทงาน' }),
              element(
                'div',
                { className: 'chip-choices' },
                purposeButtons.map(({ button }) => button)
              ),
            ]),
            field('เหตุผล (บังคับ)', reason),
            field('ปลายทาง', destination),
          ])
        : emptyState(bomResult.ok ? 'ยังไม่มี BOM ที่ใช้งานอยู่' : bomResult.errorMessage),
      preview,
      element('div', {
        className: 'muted',
        text: 'ส่งแล้วรอผู้จัดการ/ผู้บริหารอนุมัติ — ตอนอนุมัติระบบตัด Lot ตาม FIFO จากยอดจริงอีกครั้ง',
      }),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [submit])
  );
}
