/**
 * หน่วยน้ำหนัก kg ↔ g ↔ mg (คำตอบ PR #29 ข้อ 4)
 * ทำอะไร: แปลงน้ำหนักระหว่างหน่วย ใช้ในหน้าสูตร BOM และหน้าชั่ง (ฐานข้อมูลเก็บตามหน่วยสต็อกของสารเสมอ)
 * กติกาสำคัญ: หน่วยอื่น (l ml pcs) ไม่ใช่น้ำหนัก → แปลงไม่ได้ (สารเหลวใช้ความหนาแน่น kg/L ภายหลัง)
 */
export const WEIGHT_UNITS = Object.freeze(['kg', 'g', 'mg']);

// จำนวนหน่วยต่อ 1 kg · ตัวอย่าง: 1 kg = 1,000 g = 1,000,000 mg
const PER_KILOGRAM = Object.freeze({ kg: 1, g: 1000, mg: 1000000 });

export const isWeightUnit = (unit) => WEIGHT_UNITS.includes(unit);

/**
 * แปลงน้ำหนัก · ตัวอย่าง: (1.5, 'kg', 'g') → 1500 · (250, 'mg', 'g') → 0.25 · (2, 'g', 'g') → 2
 * @returns {number} (ปัด 6 ตำแหน่งกันเศษทศนิยมลอย)
 */
export function convertWeight(value, fromUnit, toUnit) {
  if (!isWeightUnit(fromUnit) || !isWeightUnit(toUnit))
    throw new Error(`แปลงหน่วย ${fromUnit} → ${toUnit} ไม่ได้ (ต้องเป็น kg g mg)`);
  const result = (Number(value) * PER_KILOGRAM[toUnit]) / PER_KILOGRAM[fromUnit];
  return Math.round(result * 1e6) / 1e6;
}

/** ตัวคูณจาก kg · ตัวอย่าง: 'mg' → 1,000,000 · 'pcs' → null (ตรงกับ weight_factor_from_kg ในฐานข้อมูล) */
export const factorFromKilograms = (unit) => PER_KILOGRAM[unit] ?? null;
