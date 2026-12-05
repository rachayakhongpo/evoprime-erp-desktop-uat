/**
 * แถวกรอกรายการ PO ลูกค้า (SKU × จำนวน × หน่วย) — ใช้ทั้งตอนสร้าง PO และเพิ่มรายการภายหลัง
 * กติกาสำคัญ: หน่วยที่เลือกได้มาจากหน่วยบรรจุของ SKU นั้น · ระบบแปลงเป็นหน่วยเล็กสุดเองที่ฐานข้อมูล
 *   SKU ที่ยังไม่ตั้งหน่วยบรรจุ เลือกไม่ได้ (บอกให้ไปตั้งก่อน)
 */
import { element } from '../../shared/ui/dom.js';
import { toPackagingLevels } from '../settings/sku-packaging.js';

/** จัดกลุ่มหน่วยบรรจุตาม SKU → { skuId: levels[] } */
export function groupPackagingBySku(rows) {
  const grouped = {};
  for (const row of rows) (grouped[row.sku_id] ??= []).push(row);
  return Object.fromEntries(
    Object.entries(grouped).map(([skuId, skuRows]) => [skuId, toPackagingLevels(skuRows)])
  );
}

/**
 * @param {{ skus: object[], packagingBySku: Record<string, object[]> }} options
 * @returns {{ element: HTMLElement, readItems: () => { items: object[], errorMessage: string|null } }}
 */
export function createPoItemRows({ skus, packagingBySku }) {
  const rowsContainer = element('div', { className: 'list' });
  const rows = [];

  const addRow = () => {
    const skuSelect = element('select', { attributes: { 'aria-label': 'SKU' } }, [
      element('option', { text: 'เลือก SKU...', attributes: { value: '' } }),
      ...skus.map((sku) =>
        element('option', {
          text: `${sku.code} · ${sku.name}${packagingBySku[sku.id] ? '' : ' (ยังไม่ตั้งหน่วยบรรจุ)'}`,
          attributes: { value: sku.id, disabled: !packagingBySku[sku.id] },
        })
      ),
    ]);
    const quantityInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'numeric',
        min: '1',
        step: '1',
        'aria-label': 'จำนวน',
      },
    });
    const levelSelect = element('select', { attributes: { 'aria-label': 'หน่วย' } });
    const refreshLevels = () => {
      const levels = packagingBySku[skuSelect.value] ?? [];
      levelSelect.replaceChildren(
        ...[...levels]
          .reverse()
          .map((level) =>
            element('option', { text: level.unitName, attributes: { value: String(level.level) } })
          )
      );
    };
    skuSelect.addEventListener('change', refreshLevels);
    refreshLevels();
    const rowElement = element(
      'div',
      {
        className: 'card',
        style: { 'box-shadow': 'none', border: '1px solid var(--color-border)' },
      },
      [
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: `รายการที่ ${rows.length + 1}` }),
          skuSelect,
        ]),
        element('div', { className: 'field-grid' }, [
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'จำนวน' }),
            quantityInput,
          ]),
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'หน่วย' }),
            levelSelect,
          ]),
        ]),
      ]
    );
    rows.push({ skuSelect, quantityInput, levelSelect });
    rowsContainer.append(rowElement);
  };
  addRow();

  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มรายการ',
    attributes: { type: 'button' },
  });
  addButton.addEventListener('click', addRow);

  return {
    element: element('div', { className: 'form' }, [rowsContainer, addButton]),
    readItems: () =>
      readPoItemRows(
        rows.map((row) => ({
          skuId: row.skuSelect.value,
          quantity: row.quantityInput.value,
          level: row.levelSelect.value,
        }))
      ),
  };
}

/**
 * ตรวจ/แปลงแถวที่กรอก (แถวว่างทั้งแถวข้ามได้)
 * ตัวอย่าง: [{ skuId: 'a', quantity: '50', level: '3' }] → items [{ sku_id: 'a', ordered_quantity: 50, ordered_packaging_level: 3 }]
 */
export function readPoItemRows(rawRows) {
  const items = [];
  for (const [index, row] of rawRows.entries()) {
    if (!row.skuId && !row.quantity) continue;
    const quantity = Number(row.quantity);
    if (!row.skuId) return { items, errorMessage: `รายการที่ ${index + 1}: เลือก SKU` };
    if (!Number.isInteger(quantity) || quantity <= 0) {
      return { items, errorMessage: `รายการที่ ${index + 1}: จำนวนต้องเป็นจำนวนเต็มมากกว่า 0` };
    }
    if (!row.level) return { items, errorMessage: `รายการที่ ${index + 1}: เลือกหน่วย` };
    items.push({
      sku_id: row.skuId,
      ordered_quantity: quantity,
      ordered_packaging_level: Number(row.level),
      // ค่านี้ฐานข้อมูลคำนวณใหม่เสมอ (ส่งไว้เพื่อผ่าน not null เท่านั้น)
      ordered_base_units: 1,
      sort_order: (index + 1) * 10,
    });
  }
  return { items, errorMessage: items.length === 0 ? 'เพิ่มอย่างน้อย 1 รายการ' : null };
}

/** โหลด SKU ที่ใช้งาน + หน่วยบรรจุ (ใช้ร่วมฟอร์ม PO และหน้ารายละเอียด) */
export async function loadSkuOptions(context) {
  const [skus, packaging] = await Promise.all([
    context.dataService.list('skus', {
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    context.dataService.list('sku_packaging_levels'),
  ]);
  return { skus: skus.data ?? [], packagingBySku: groupPackagingBySku(packaging.data ?? []) };
}
