/**
 * หน้า BOM 1 เวอร์ชัน (ดูอย่างเดียว): ส่วนผสม (Code + ปริมาณต่อ Batch + ปริมาณเบิกรวม Loss) · % สูตร (ผู้บริหาร/R&D)
 *   · บรรจุภัณฑ์ต่อหน่วยสินค้า · ต้นทุน (ผู้เห็นต้นทุน) · ปุ่ม "แก้สูตร" (ผู้บริหาร/R&D → หน้าแก้สูตรแบบ v1.11)
 * route: #/settings/boms/:id
 * ตารางที่ใช้: boms, v_bom_items, v_bom_item_quantities, sku_packaging_levels, v_bom_costs, v_bom_cost_by_category
 * กติกาสำคัญ: ชื่อสาร/% สูตร/ต้นทุน ฐานข้อมูลส่งมาเฉพาะตำแหน่งที่มีสิทธิ์ (Blueprint 11.2) — หน้านี้ไม่ซ่อนเอง
 */
import {
  canSeeCosts,
  canSeeFormulaPercentages,
  formatMaterialLabel,
} from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { baseUnitsPerLevel } from '../../shared/utils/packaging-units.js';
import { describePerBaseUnit } from './bom-formula-math.js';
import { toPackagingLevels } from './sku-packaging.js';

export const BOM_STATUS_CHIPS = {
  draft: { text: 'ร่าง', tone: 'gold' },
  active: { text: 'ใช้งานอยู่', tone: 'teal' },
  archived: { text: 'เก็บแล้ว', tone: 'neutral' },
};

/** ตัวอย่าง: per_batch → "ต่อ Batch" · per_packaging_level ชั้น 2 (กล่อง) → "ต่อ 1 กล่อง" */
export function describeUsageBasis(item, levels) {
  if (item.usage_basis === 'per_batch') return 'ต่อ Batch';
  const unitName =
    levels.find((level) => level.level === item.packaging_level)?.unitName ??
    `ชั้น ${item.packaging_level}`;
  return `ต่อ 1 ${unitName}`;
}

export async function renderBomPage(container, { id }, context) {
  const { dataService, sessionStore } = context;
  const position = sessionStore.getState().profile.positionCode;
  const bomResult = await dataService.getById('boms', id, '*, skus(id, code, name)');
  const bom = bomResult.data;
  if (!bom) {
    container.append(
      subHeader({ title: 'BOM', backHref: '#/settings/data/skus' }),
      pageBody([emptyState(bomResult.errorMessage ?? 'ไม่พบ BOM')])
    );
    return;
  }
  const [itemResult, quantityResult, levelResult] = await Promise.all([
    dataService.list('v_bom_items', {
      filters: [['bom_id', 'eq', id]],
      order: [
        ['sort_order', true],
        ['material_code', true],
      ],
    }),
    dataService.list('v_bom_item_quantities', { filters: [['bom_id', 'eq', id]] }),
    dataService.list('sku_packaging_levels', { filters: [['sku_id', 'eq', bom.sku_id]] }),
  ]);
  const items = itemResult.data ?? [];
  const issueByItem = Object.fromEntries(
    (quantityResult.data ?? []).map((row) => [row.bom_item_id, row])
  );
  const levels = toPackagingLevels(levelResult.data ?? []);
  const baseUnitName = levels[0]?.unitName ?? 'หน่วย';
  const statusChipInfo = BOM_STATUS_CHIPS[bom.status];
  const ingredients = items.filter((item) => item.usage_basis === 'per_batch');
  const packaging = items.filter((item) => item.usage_basis !== 'per_batch');

  const summary = element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('div', { className: 'card-subtitle', text: `${bom.skus.code} · ${bom.skus.name}` }),
      statusChip(statusChipInfo.text, statusChipInfo.tone),
    ]),
    element('div', { className: 'key-values' }, [
      keyValue('ขนาด Batch', `${formatNumber(bom.batch_size)} ${bom.batch_unit}`),
      keyValue(
        'ได้ต่อ Batch',
        `${formatNumber(bom.output_base_units_per_batch, 0)} ${baseUnitName}`
      ),
      keyValue('Loss', `${formatNumber(bom.loss_allowance_percent ?? 0)}%`),
    ]),
    bom.unit_weight_grams
      ? element('div', {
          className: 'muted',
          text: `น้ำหนัก 1 ${baseUnitName} = ${formatNumber(bom.unit_weight_grams, 4)} g`,
        })
      : null,
    canWrite(position, 'bom_formula')
      ? element('a', {
          className: 'button is-primary is-compact',
          text: 'แก้สูตร (แบบตาราง)',
          attributes: { href: `#/settings/skus/${bom.sku_id}/formula` },
        })
      : null,
  ]);

  const ingredientSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ส่วนผสมวัตถุดิบ (ต่อ Batch)' }),
    ingredients.length === 0
      ? element('div', { className: 'card-subtitle', text: 'ยังไม่มีรายการ' })
      : null,
    ...ingredients.map((item) => {
      const issue = issueByItem[item.id]?.issue_quantity_per_batch;
      const percentText =
        item.formula_percentage === null || item.formula_percentage === undefined
          ? ''
          : ` · ${formatNumber(item.formula_percentage, 4)}%`;
      return element('div', { className: 'card-row' }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: formatMaterialLabel(position, item.material_code, item.material_name),
          }),
          element('span', {
            className: 'list-item-meta',
            text: `สูตร ${formatNumber(item.quantity, 4)} ${item.stock_unit}${percentText} · เบิก (รวม Loss) ${formatNumber(issue, 4)} ${item.stock_unit}`,
          }),
        ]),
      ]);
    }),
    canSeeFormulaPercentages(position)
      ? null
      : element('div', {
          className: 'muted',
          text: 'ตำแหน่งของคุณเห็นเป็น Code และปริมาณ (ไม่เห็น % สูตร)',
        }),
  ]);

  const packagingSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'บรรจุภัณฑ์ (ต่อหน่วยสินค้า)' }),
    packaging.length === 0 ? element('div', { className: 'card-subtitle', text: 'ไม่มี' }) : null,
    ...packaging.map((item) =>
      element('div', { className: 'card-row' }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: formatMaterialLabel(position, item.material_code, item.material_name),
          }),
          element('span', {
            className: 'list-item-meta',
            text: `${formatNumber(item.quantity, 4)} ${item.stock_unit} ${describeUsageBasis(item, levels)} (= ${levels.length ? describePerBaseUnit(Number(item.quantity), baseUnitsPerLevel(levels, item.packaging_level)) : '-'} ต่อ ${baseUnitName}) · Loss ${formatNumber(item.scrap_percent ?? 0)}% · เบิกต่อ Batch ${formatNumber(issueByItem[item.id]?.issue_quantity_per_batch, 4)} ${item.stock_unit}`,
          }),
        ]),
      ])
    ),
  ]);

  container.append(
    subHeader({
      title: `BOM เวอร์ชัน ${bom.version}`,
      eyebrow: 'สูตรการผลิต',
      backHref: `#/settings/skus/${bom.sku_id}`,
    }),
    pageBody([
      summary,
      ingredientSection,
      packagingSection,
      canSeeCosts(position) ? await renderCostSection(id, context) : null,
    ])
  );
}

function keyValue(label, value) {
  return element('div', { className: 'key-value' }, [
    element('span', { className: 'key-value-label', text: label }),
    element('span', { className: 'key-value-value', text: value }),
  ]);
}

async function renderCostSection(bomId, context) {
  const [costResult, categoryResult] = await Promise.all([
    context.dataService.list('v_bom_costs', { filters: [['bom_id', 'eq', bomId]] }),
    context.dataService.list('v_bom_cost_by_category', { filters: [['bom_id', 'eq', bomId]] }),
  ]);
  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ต้นทุน (ไม่รวมค่าแรง/โสหุ้ย)' }),
    ...renderCostLines(costResult.data?.[0] ?? null, categoryResult.data ?? []),
  ]);
}

/** บรรทัดต้นทุน ตัวอย่าง: "มาตรฐาน 10,610 บาท/Batch · 1.1789 บาท/หน่วย · 1,061 บาท/ชั้นบนสุด" */
export function renderCostLines(cost, categories) {
  if (!cost) return [element('div', { className: 'card-subtitle', text: 'ยังคำนวณไม่ได้' })];
  const line = (label, perBatch, perUnit, perTop, missing) =>
    element('div', {
      className: 'card-subtitle',
      text:
        missing > 0
          ? `${label}: ยังไม่ครบ (ขาดราคา ${missing} รายการ)`
          : `${label}: ${formatNumber(perBatch)} บาท/Batch · ${formatNumber(perUnit, 4)} บาท/หน่วย · ${formatNumber(perTop)} บาท/หน่วยใหญ่สุด`,
    });
  return [
    line(
      'ต้นทุนมาตรฐาน',
      cost.standard_cost_per_batch,
      cost.standard_cost_per_base_unit,
      cost.standard_cost_per_top_level_unit,
      cost.missing_standard_price_count
    ),
    line(
      'ราคาซื้อล่าสุด',
      cost.last_purchase_cost_per_batch,
      cost.last_purchase_cost_per_base_unit,
      cost.last_purchase_cost_per_top_level_unit,
      cost.missing_last_purchase_price_count
    ),
    ...categories.map((category) =>
      element('div', {
        className: 'muted',
        text: `${category.category_code}: ${formatNumber(category.standard_cost_per_batch)} บาท/Batch (มาตรฐาน)`,
      })
    ),
  ];
}
