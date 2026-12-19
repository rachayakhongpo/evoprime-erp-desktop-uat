/**
 * การคำนวณของหน้าแก้สูตร BOM (แบบระบบเดิม v1.11) — ฟังก์ชันล้วน เทสต์ได้
 * กติกาสำคัญ:
 *  - กรอกได้ 3 แบบสลับกัน (คำตอบ PR #29 ข้อ 4): % ของสูตร · กรัมต่อซอง · มิลลิกรัมต่อซอง — แปลงหากันด้วยน้ำหนักต่อซอง
 *    ตัวอย่าง: ซองละ 10 g · Whey 7.5 g = 7,500 mg → 75% · วิตามิน 50 mg = 0.05 g → 0.5%
 *  - % รวมต้อง = 100 (แบบ v1.11 ยอมให้คลาดเคลื่อน < 0.005) ไม่ครบ = บันทึกไม่ได้
 *  - ปริมาณต่อ Batch (หน่วยของสาร) = Batch kg × % ÷ 100 → kg (สารหน่วย g คูณ 1,000 · mg คูณ 1,000,000)
 *    ตัวอย่าง: Batch 200 kg × 75% = 150 kg · ถ้าสารนับเป็น g = 150,000 g · 0.5% ของ 200 kg = 1,000,000 mg
 *  - ได้ต่อ Batch = ปัดลง(Batch kg × 1,000 ÷ น้ำหนักต่อซอง g) เช่น 200 kg ÷ 10 g = 20,000 ซอง
 *  - Loss ใช้ตอนเบิกเท่านั้น (ฐานข้อมูลคิด) ไม่เปลี่ยน % สูตร
 */
import { factorFromKilograms, isWeightUnit as isWeight } from '../../shared/utils/weight-units.js';

const PERCENT_TOLERANCE = 0.005;
const GRAMS_PER_KILOGRAM = 1000;
const MILLIGRAMS_PER_GRAM = 1000;

export function round(value, digits = 4) {
  const factor = 10 ** digits;
  return Math.round(value * factor) / factor;
}

export function isWeightUnit(stockUnit) {
  return isWeight(stockUnit);
}

/**
 * ค่าที่กรอกตามโหมด → % · ตัวอย่าง (ซอง 10 g): ('percent', 75) → 75 · ('grams', 7.5) → 75 · ('milligrams', 50) → 0.5
 */
export function percentFromInput(mode, value, unitWeightGrams) {
  if (mode === 'grams') return percentFromGrams(value, unitWeightGrams);
  if (mode === 'milligrams') return percentFromGrams(value / MILLIGRAMS_PER_GRAM, unitWeightGrams);
  return value;
}

/** % → ค่าที่แสดงตามโหมด · ตัวอย่าง (ซอง 10 g): ('milligrams', 0.5) → 50 */
export function inputFromPercent(mode, percent, unitWeightGrams) {
  if (mode === 'grams') return gramsFromPercent(percent, unitWeightGrams);
  if (mode === 'milligrams')
    return gramsFromPercent(percent, unitWeightGrams) * MILLIGRAMS_PER_GRAM;
  return percent;
}

/** ค่าทั้ง 3 แบบจาก % · ตัวอย่าง: (0.5%, ซอง 10 g) → { percent: 0.5, grams: 0.05, milligrams: 50 } */
export function allForms(percent, unitWeightGrams) {
  const grams = gramsFromPercent(percent, unitWeightGrams);
  return { percent, grams, milligrams: grams * MILLIGRAMS_PER_GRAM };
}

/** กรัม → % ตัวอย่าง: 7.5 g ของซอง 10 g → 75 */
export function percentFromGrams(grams, unitWeightGrams) {
  return unitWeightGrams > 0 ? (grams / unitWeightGrams) * 100 : 0;
}

/** % → กรัม ตัวอย่าง: 75% ของซอง 10 g → 7.5 */
export function gramsFromPercent(percent, unitWeightGrams) {
  return (percent * unitWeightGrams) / 100;
}

/** ตรวจ % รวม ตัวอย่าง: [75, 25] → { sum: 100, isComplete: true, difference: 0 } */
export function checkPercentTotal(percentages) {
  const sum = round(percentages.reduce((total, value) => total + (Number(value) || 0), 0));
  const difference = round(sum - 100);
  return { sum, difference, isComplete: Math.abs(difference) < PERCENT_TOLERANCE };
}

/** ได้ต่อ Batch (หน่วยเล็กสุด) ตัวอย่าง: (200, 10) → 20,000 · ข้อมูลไม่ครบ → 0 */
export function outputPerBatch(batchSizeKilograms, unitWeightGrams) {
  if (!(batchSizeKilograms > 0) || !(unitWeightGrams > 0)) return 0;
  return Math.floor((batchSizeKilograms * GRAMS_PER_KILOGRAM) / unitWeightGrams);
}

/** ปริมาณต่อ Batch ในหน่วยของสาร ตัวอย่าง: (75%, 200 kg, 'kg') → 150 · (75%, 200 kg, 'g') → 150,000 · (0.5%, 200 kg, 'mg') → 1,000,000 */
export function ingredientQuantityPerBatch(percent, batchSizeKilograms, stockUnit) {
  const factor = factorFromKilograms(stockUnit);
  if (!factor)
    throw new Error(`สารหน่วย ${stockUnit} ใส่ในตารางส่วนผสมไม่ได้ (ต้องเป็น kg g หรือ mg)`);
  return round((batchSizeKilograms * percent * factor) / 100, 6);
}

/** % จากปริมาณเดิม (BOM เก่าที่ไม่มี % เก็บไว้) ตัวอย่าง: 150 kg ใน Batch 200 kg → 75 */
export function percentFromQuantity(quantity, batchSizeKilograms, stockUnit) {
  const factor = factorFromKilograms(stockUnit) ?? 1;
  return batchSizeKilograms > 0 ? round((quantity / factor / batchSizeKilograms) * 100) : 0;
}

/**
 * บรรจุภัณฑ์ต่อ 1 หน่วยเล็กสุด แสดงเป็นเศษส่วน (แบบ v1.11 "กล่อง 1/12")
 * ตัวอย่าง: 1 ใบต่อกล่อง (กล่อง = 12 ซอง) → "1/12" · 1 ใบต่อซอง → "1" · 2 ใบต่อลัง 1,200 ซอง → "2/1200"
 */
export function describePerBaseUnit(quantity, baseUnitsInLevel) {
  if (!(baseUnitsInLevel > 0)) return '-';
  if (baseUnitsInLevel === 1) return String(round(quantity, 4));
  return `${round(quantity, 4)}/${baseUnitsInLevel}`;
}

/**
 * แถวที่กรอก → รายการสำหรับ save_bom_formula()
 * @param {{ mode: 'percent'|'grams'|'milligrams', unitWeightGrams: number, batchSizeKilograms: number,
 *   ingredients: { materialId: string, value: number, stockUnit: string }[],
 *   packaging: { materialId: string, level: number, quantity: number }[] }} input
 * @returns {{ items: object[], percentTotal: object, errorMessage: string|null }}
 */
export function buildFormulaItems({
  mode,
  unitWeightGrams,
  batchSizeKilograms,
  ingredients,
  packaging,
}) {
  if (!(batchSizeKilograms > 0))
    return { items: [], percentTotal: null, errorMessage: 'กรอกขนาด Batch (kg)' };
  if (!(unitWeightGrams > 0))
    return { items: [], percentTotal: null, errorMessage: 'กรอกน้ำหนัก 1 หน่วย (กรัม)' };

  const filledIngredients = ingredients.filter((row) => row.materialId || row.value);
  if (filledIngredients.length === 0)
    return { items: [], percentTotal: null, errorMessage: 'เพิ่มวัตถุดิบอย่างน้อย 1 แถว' };
  const items = [];
  for (const [index, row] of filledIngredients.entries()) {
    if (!row.materialId)
      return {
        items: [],
        percentTotal: null,
        errorMessage: `ส่วนผสมแถวที่ ${index + 1}: เลือกสาร`,
      };
    if (!(row.value > 0))
      return {
        items: [],
        percentTotal: null,
        errorMessage: `ส่วนผสมแถวที่ ${index + 1}: กรอกค่ามากกว่า 0`,
      };
    if (!isWeightUnit(row.stockUnit)) {
      return {
        items: [],
        percentTotal: null,
        errorMessage: `ส่วนผสมแถวที่ ${index + 1}: สารต้องนับเป็น kg g หรือ mg`,
      };
    }
    const percent = percentFromInput(mode, row.value, unitWeightGrams);
    items.push({
      material_id: row.materialId,
      usage_basis: 'per_batch',
      packaging_level: null,
      quantity: ingredientQuantityPerBatch(percent, batchSizeKilograms, row.stockUnit),
      percentage: round(percent, 6),
      sort_order: (index + 1) * 10,
    });
  }

  for (const [index, row] of packaging.filter((item) => item.materialId).entries()) {
    if (!(row.quantity > 0))
      return {
        items: [],
        percentTotal: null,
        errorMessage: `บรรจุภัณฑ์แถวที่ ${index + 1}: จำนวนต้องมากกว่า 0`,
      };
    const scrap = row.scrap ?? 0;
    if (!(scrap >= 0 && scrap <= 100))
      return {
        items: [],
        percentTotal: null,
        errorMessage: `บรรจุภัณฑ์แถวที่ ${index + 1}: Loss ต้องอยู่ระหว่าง 0–100%`,
      };
    items.push({
      material_id: row.materialId,
      usage_basis: 'per_packaging_level',
      ...(scrap ? { scrap_percent: scrap } : {}),
      packaging_level: row.level,
      quantity: row.quantity,
      percentage: null,
      sort_order: 500 + (index + 1) * 10,
    });
  }

  const percentTotal = checkPercentTotal(
    items.filter((item) => item.percentage !== null).map((item) => item.percentage)
  );
  return { items, percentTotal, errorMessage: null };
}

/**
 * ข้อความบอกผลการบันทึก (แบบ v1.11)
 * ตัวอย่าง: BOM v3 ยังไม่เคยใช้ → "แก้ทับเวอร์ชัน 3" · เคยใช้แล้ว → "สร้างเวอร์ชัน 4 ใหม่"
 */
export function describeSaveOutcome(bom, isInUse, nextVersion) {
  if (!bom)
    return {
      tone: 'teal',
      text: `ยังไม่มีสูตร — บันทึกจะสร้างเวอร์ชัน ${nextVersion} และเปิดใช้ทันที`,
    };
  if (bom.status === 'archived' || isInUse) {
    return {
      tone: 'gold',
      text: `เวอร์ชัน ${bom.version} เคยถูกใช้ผลิต/จองแล้ว — บันทึกจะสร้างเวอร์ชัน ${nextVersion} ใหม่และเปิดใช้ (ใบสั่งผลิตเก่ายังใช้เวอร์ชัน ${bom.version})`,
    };
  }
  return {
    tone: 'teal',
    text: `เวอร์ชัน ${bom.version} ยังไม่เคยใช้ผลิต — บันทึกจะแก้ทับเวอร์ชัน ${bom.version}`,
  };
}
