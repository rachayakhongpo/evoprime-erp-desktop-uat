/**
 * คำนวณต้นทุน BOM (Blueprint 11.3)
 * ทำอะไร: รวมต้นทุนของที่จับต้องได้ทั้งหมด (วัตถุดิบ บรรจุภัณฑ์ กันชื้น ฉลาก อื่น ๆ) ต่อ Batch / ต่อหน่วยเล็กสุด / ต่อลัง
 * เกี่ยวกับใคร: ผู้บริหาร, R&D, จัดซื้อ (ตำแหน่งอื่นฐานข้อมูลไม่ส่งราคามาให้)
 * ตารางที่ใช้: boms, bom_items, material_prices, sku_packaging_levels (view v_bom_costs ในฐานข้อมูลคิดแบบเดียวกัน)
 * กติกาสำคัญ:
 *  - ไม่รวมค่าแรง/โสหุ้ย (DECISIONS 2569-10-27)
 *  - เลือกฐานราคาได้ 2 แบบ: 'standard' = ต้นทุนมาตรฐาน, 'last_purchase' = ราคาซื้อล่าสุด
 *  - รายการคิดได้ 2 แบบ:
 *      per_batch           ใช้ต่อ 1 Batch เช่น วัตถุดิบ 25 kg/Batch
 *      per_packaging_level ใช้ต่อ 1 หน่วยของชั้นบรรจุ เช่น ซองฟอยล์ 1 ใบ/ซอง, ลัง 1 ใบ/ลัง
 *  - ถ้ารายการใดไม่มีราคา จะไม่เดาเป็น 0 แต่ใส่ในรายการ missingPriceMaterialIds และ isComplete = false
 *
 * ตัวอย่าง (เทสต์ใน tests/unit/bom-cost.test.js):
 *   Batch ได้ 9,000 ซอง · กล่อง = 30 ซอง · ลัง = 30 กล่อง (900 ซอง) → 300 กล่อง, 10 ลัง ต่อ Batch
 *   วัตถุดิบ A 25 kg × 120 = 3,000 · วัตถุดิบ B 5 kg × 400 = 2,000
 *   ซองฟอยล์ 9,000 × 0.50 = 4,500 · กล่อง 300 × 3 = 900 · กันชื้น 300 × 0.20 = 60 · ลัง 10 × 15 = 150
 *   รวม 10,610 บาท/Batch → 1.1789 บาท/ซอง → 1,061 บาท/ลัง
 */
import { baseUnitsPerLevel } from './packaging-units.js';

export const USAGE_BASIS = Object.freeze({
  PER_BATCH: 'per_batch',
  PER_PACKAGING_LEVEL: 'per_packaging_level',
});

export const PRICE_BASIS = Object.freeze({
  STANDARD: 'standard',
  LAST_PURCHASE: 'last_purchase',
});

/**
 * จำนวนที่ใช้ต่อ 1 Batch ของรายการ BOM
 * ตัวอย่าง: กล่อง 1 ใบ/กล่อง, Batch 9,000 ซอง, กล่อง = 30 ซอง → 9,000 / 30 = 300 ใบ
 */
export function quantityPerBatch(bomItem, { outputBaseUnitsPerBatch, packagingLevels }) {
  if (bomItem.usageBasis === USAGE_BASIS.PER_BATCH) return bomItem.quantity;
  if (bomItem.usageBasis === USAGE_BASIS.PER_PACKAGING_LEVEL) {
    const levelUnitsPerBatch =
      outputBaseUnitsPerBatch / baseUnitsPerLevel(packagingLevels, bomItem.packagingLevel);
    return bomItem.quantity * levelUnitsPerBatch;
  }
  throw new Error(`ไม่รู้จักวิธีคิดปริมาณ "${bomItem.usageBasis}"`);
}

/**
 * @param {object} input
 * @param {{ materialId: string, itemCategory: string, usageBasis: string, quantity: number, packagingLevel?: number }[]} input.items
 * @param {Record<string, { standard?: number, last_purchase?: number }>} input.unitPricesByMaterialId ราคาต่อหน่วยของสาร
 * @param {number} input.outputBaseUnitsPerBatch จำนวนหน่วยเล็กสุด (ซอง) ที่ได้ต่อ Batch ตามทฤษฎี
 * @param {object[]} input.packagingLevels หน่วยบรรจุของ SKU
 * @param {string} [input.priceBasis]
 */
export function calculateBomCost({
  items,
  unitPricesByMaterialId,
  outputBaseUnitsPerBatch,
  packagingLevels,
  priceBasis = PRICE_BASIS.STANDARD,
}) {
  if (!(outputBaseUnitsPerBatch > 0)) {
    throw new Error('จำนวนที่ได้ต่อ Batch ต้องมากกว่า 0');
  }

  const costByCategory = {};
  const missingPriceMaterialIds = [];
  let costPerBatch = 0;

  for (const item of items) {
    const unitPrice = unitPricesByMaterialId[item.materialId]?.[priceBasis];
    if (unitPrice === undefined || unitPrice === null) {
      missingPriceMaterialIds.push(item.materialId);
      continue;
    }
    const lineCost =
      quantityPerBatch(item, { outputBaseUnitsPerBatch, packagingLevels }) * unitPrice;
    costPerBatch += lineCost;
    costByCategory[item.itemCategory] = (costByCategory[item.itemCategory] ?? 0) + lineCost;
  }

  const costPerBaseUnit = costPerBatch / outputBaseUnitsPerBatch;
  const topLevel = packagingLevels.length;

  return {
    priceBasis,
    costPerBatch,
    costPerBaseUnit,
    costPerTopLevelUnit: costPerBaseUnit * baseUnitsPerLevel(packagingLevels, topLevel),
    costByCategory,
    missingPriceMaterialIds,
    isComplete: missingPriceMaterialIds.length === 0,
  };
}

/**
 * กำไรขั้นต้นต่อหน่วย (เฉพาะผู้บริหาร) = ราคาขาย − ต้นทุน
 * ตัวอย่าง: ขายซองละ 2.50 ต้นทุน 1.1789 → กำไร 1.3211 บาท = 52.84%
 */
export function calculateGrossProfit(salePricePerUnit, costPerUnit) {
  const grossProfit = salePricePerUnit - costPerUnit;
  return {
    grossProfit,
    grossMarginPercent: salePricePerUnit > 0 ? (grossProfit / salePricePerUnit) * 100 : null,
  };
}
