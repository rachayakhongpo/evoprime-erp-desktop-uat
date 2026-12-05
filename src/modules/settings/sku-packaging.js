/**
 * หน่วยบรรจุของ SKU (ซอง → กล่อง → ลัง) — ส่วนหนึ่งของหน้ารายละเอียด SKU
 * ตารางที่ใช้: sku_packaging_levels · แก้: ผู้บริหาร วางแผน
 * กติกาสำคัญ (Blueprint 4.1, 10):
 *  - สูงสุด 3 ชั้น · ชั้น 1 = หน่วยเล็กสุด มีค่า 1 เสมอ · ชั้นถัดไป = มีกี่หน่วยของชั้นก่อนหน้า
 *  - ตัวอย่าง: ซอง (1) · กล่อง (30 ซอง) · ลัง (30 กล่อง) → 1 ลัง = 900 ซอง
 *  - ลดจำนวนชั้นไม่ได้ (ฐานข้อมูลไม่อนุญาตลบ) — ตั้งให้ถูกตั้งแต่แรก
 */
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { baseUnitsPerLevel, validatePackagingLevels } from '../../shared/utils/packaging-units.js';
import { formatNumber } from '../../shared/utils/thai-format.js';

const MAXIMUM_PACKAGING_LEVELS = 3;
const DEFAULT_UNIT_NAMES = ['ซอง', 'กล่อง', 'ลัง'];

/** แปลงแถวฐานข้อมูล → รูปแบบที่ packaging-units.js ใช้ */
export function toPackagingLevels(rows) {
  return rows
    .map((row) => ({
      level: row.level,
      unitName: row.unit_name,
      unitsPerLevelBelow: row.units_per_level_below,
    }))
    .sort((first, second) => first.level - second.level);
}

/** ข้อความสรุป ตัวอย่าง: "1 กล่อง = 30 ซอง · 1 ลัง = 900 ซอง" */
export function describePackaging(levels) {
  if (levels.length === 0) return 'ยังไม่ได้ตั้งหน่วยบรรจุ';
  try {
    validatePackagingLevels(levels);
  } catch (error) {
    return error.message;
  }
  const baseUnit = levels[0].unitName;
  if (levels.length === 1) return `หน่วยเดียว: ${baseUnit}`;
  return levels
    .slice(1)
    .map(
      (level) =>
        `1 ${level.unitName} = ${formatNumber(baseUnitsPerLevel(levels, level.level))} ${baseUnit}`
    )
    .join(' · ');
}

/**
 * อ่านค่าที่กรอก 3 แถว → รายการชั้นที่จะบันทึก (ข้ามแถวว่างท้าย ๆ)
 * @returns {{ levels: object[], errorMessage: string|null }}
 */
export function collectPackagingInput(rows) {
  const levels = [];
  for (const [index, row] of rows.entries()) {
    const unitName = row.unitName.trim();
    if (unitName === '') break;
    const unitsPerLevelBelow = index === 0 ? 1 : Number.parseInt(row.quantity, 10);
    levels.push({ level: index + 1, unitName, unitsPerLevelBelow });
  }
  if (levels.length === 0) return { levels, errorMessage: 'กรอกอย่างน้อยหน่วยเล็กสุด (ชั้น 1)' };
  try {
    validatePackagingLevels(levels);
  } catch (error) {
    return { levels, errorMessage: error.message };
  }
  return { levels, errorMessage: null };
}

export function renderPackagingSection({ sku, levelRows, writable, context, onSaved }) {
  const levels = toPackagingLevels(levelRows);
  const section = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'หน่วยบรรจุ' }),
    element('div', { className: 'card-subtitle', text: describePackaging(levels) }),
  ]);
  if (!writable) return section;

  const inputRows = Array.from({ length: MAXIMUM_PACKAGING_LEVELS }, (_unused, index) => {
    const existing = levels[index];
    const nameInput = element('input', {
      attributes: {
        type: 'text',
        placeholder: DEFAULT_UNIT_NAMES[index],
        'aria-label': `ชื่อหน่วยชั้น ${index + 1}`,
      },
    });
    nameInput.value = existing?.unitName ?? '';
    // ชั้นที่บันทึกแล้วห้ามลบ (ช่องชื่อเว้นว่างไม่ได้)
    if (existing) nameInput.required = true;
    const quantityInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'numeric',
        min: '1',
        step: '1',
        'aria-label': `จำนวนต่อชั้น ${index + 1}`,
        disabled: index === 0,
      },
    });
    quantityInput.value = index === 0 ? '1' : String(existing?.unitsPerLevelBelow ?? '');
    const label =
      index === 0
        ? 'ชั้น 1 (หน่วยเล็กสุด)'
        : `ชั้น ${index + 1} = กี่${levels[index - 1]?.unitName ?? 'หน่วยชั้นก่อน'}`;
    return {
      element: element('div', { className: 'field-grid' }, [
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: label }),
          nameInput,
        ]),
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: 'จำนวน' }),
          quantityInput,
        ]),
      ]),
      read: () => ({ unitName: nameInput.value, quantity: quantityInput.value }),
    };
  });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-compact',
    text: 'บันทึกหน่วยบรรจุ',
    attributes: { type: 'button' },
  });

  saveButton.addEventListener('click', async () => {
    const { levels: newLevels, errorMessage } = collectPackagingInput(
      inputRows.map((row) => row.read())
    );
    if (errorMessage) return message.showError(errorMessage);
    if (newLevels.length < levels.length)
      return message.showError('ลดจำนวนชั้นที่บันทึกแล้วไม่ได้');
    setBusy(saveButton, true);
    for (const level of newLevels) {
      const existingRow = levelRows.find((row) => row.level === level.level);
      const values = { unit_name: level.unitName, units_per_level_below: level.unitsPerLevelBelow };
      const result = existingRow
        ? await context.dataService.update('sku_packaging_levels', existingRow.id, values)
        : await context.dataService.insert('sku_packaging_levels', {
            sku_id: sku.id,
            level: level.level,
            ...values,
          });
      if (!result.ok) {
        setBusy(saveButton, false);
        return message.showError(result.errorMessage);
      }
    }
    setBusy(saveButton, false);
    onSaved();
  });

  section.append(...inputRows.map((row) => row.element), message.element, saveButton);
  return section;
}
