/**
 * หน่วยบรรจุของ SKU (ซอง → กล่อง → ลัง)
 * ทำอะไร: แปลงจำนวนระหว่างชั้นบรรจุ ใช้ทั้ง PO ลูกค้า, ปิด Batch, แพ็ค FG
 * ตารางที่ใช้: sku_packaging_levels (level, unit_name, units_per_level_below)
 * กติกาสำคัญ (Blueprint 4.1, 10: บรรจุ 3 ชั้น ตั้งได้ต่อ SKU):
 *  - ชั้น 1 = หน่วยเล็กสุด (ซอง) units_per_level_below ต้องเป็น 1
 *  - ชั้นถัดไปบอกว่า "มีกี่หน่วยของชั้นก่อนหน้า" เช่น กล่อง = 30 ซอง, ลัง = 30 กล่อง
 *  - ตัวอย่าง: 50 ลัง × 30 กล่อง × 30 ซอง = 45,000 ซอง
 */

/**
 * ตรวจโครงหน่วยบรรจุ: ชั้นเรียง 1,2,3... ต่อเนื่อง ชั้น 1 = 1 และทุกชั้นเป็นจำนวนเต็มบวก
 * @param {{ level: number, unitName: string, unitsPerLevelBelow: number }[]} levels
 */
export function validatePackagingLevels(levels) {
  if (!Array.isArray(levels) || levels.length === 0) {
    throw new Error('ต้องมีหน่วยบรรจุอย่างน้อย 1 ชั้น');
  }
  const sorted = [...levels].sort((first, second) => first.level - second.level);
  sorted.forEach((packagingLevel, index) => {
    if (packagingLevel.level !== index + 1) {
      throw new Error(`ชั้นบรรจุต้องเรียงต่อเนื่องจาก 1 (ขาดชั้นที่ ${index + 1})`);
    }
    if (
      !Number.isInteger(packagingLevel.unitsPerLevelBelow) ||
      packagingLevel.unitsPerLevelBelow < 1
    ) {
      throw new Error(`จำนวนต่อชั้นของ "${packagingLevel.unitName}" ต้องเป็นจำนวนเต็มบวก`);
    }
  });
  if (sorted[0].unitsPerLevelBelow !== 1) {
    throw new Error('ชั้นที่ 1 (หน่วยเล็กสุด) ต้องมีค่า 1');
  }
  return sorted;
}

/**
 * จำนวนหน่วยเล็กสุดใน 1 หน่วยของชั้นที่ระบุ
 * ตัวอย่าง: ซอง=1, กล่อง=30, ลัง=30 → ชั้น 3 (ลัง) = 30 × 30 = 900 ซอง
 */
export function baseUnitsPerLevel(levels, targetLevel) {
  const sorted = validatePackagingLevels(levels);
  if (targetLevel < 1 || targetLevel > sorted.length) {
    throw new Error(`ไม่มีชั้นบรรจุที่ ${targetLevel}`);
  }
  return sorted
    .slice(0, targetLevel)
    .reduce((product, packagingLevel) => product * packagingLevel.unitsPerLevelBelow, 1);
}

/** แปลงจำนวนในชั้นใด ๆ เป็นหน่วยเล็กสุด · ตัวอย่าง: 50 ลัง → 45,000 ซอง */
export function convertToBaseUnits(levels, quantity, fromLevel) {
  return quantity * baseUnitsPerLevel(levels, fromLevel);
}

/**
 * แตกจำนวนหน่วยเล็กสุดเป็นชั้นใหญ่ → เล็ก (ใช้แสดงผลแพ็ค)
 * ตัวอย่าง: 45,015 ซอง → { ลัง: 50, กล่อง: 0, ซอง: 15 }
 * @returns {{ level: number, unitName: string, quantity: number }[]} เรียงจากชั้นใหญ่สุด
 */
export function splitBaseUnits(levels, totalBaseUnits) {
  if (!Number.isInteger(totalBaseUnits) || totalBaseUnits < 0) {
    throw new Error('จำนวนหน่วยเล็กสุดต้องเป็นจำนวนเต็มไม่ติดลบ');
  }
  const sorted = validatePackagingLevels(levels);
  let remaining = totalBaseUnits;
  const result = [];
  for (let index = sorted.length - 1; index >= 0; index -= 1) {
    const unitsPerThisLevel = baseUnitsPerLevel(sorted, index + 1);
    const quantity = Math.floor(remaining / unitsPerThisLevel);
    remaining -= quantity * unitsPerThisLevel;
    result.push({ level: index + 1, unitName: sorted[index].unitName, quantity });
  }
  return result;
}
