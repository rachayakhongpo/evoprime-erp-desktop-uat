/** เทสต์ต้นทุน BOM (Blueprint 11.3) — ใช้ตัวอย่างในหัวไฟล์ bom-cost.js */
import { describe, expect, it } from 'vitest';
import {
  calculateBomCost,
  calculateGrossProfit,
  quantityPerBatch,
} from '../../src/shared/utils/bom-cost.js';

const PACKAGING_LEVELS = [
  { level: 1, unitName: 'ซอง', unitsPerLevelBelow: 1 },
  { level: 2, unitName: 'กล่อง', unitsPerLevelBelow: 30 },
  { level: 3, unitName: 'ลัง', unitsPerLevelBelow: 30 },
];
const OUTPUT_BASE_UNITS_PER_BATCH = 9000;

const ITEMS = [
  { materialId: 'raw-a', itemCategory: 'raw_material', usageBasis: 'per_batch', quantity: 25 },
  { materialId: 'raw-b', itemCategory: 'raw_material', usageBasis: 'per_batch', quantity: 5 },
  {
    materialId: 'foil',
    itemCategory: 'packaging',
    usageBasis: 'per_packaging_level',
    packagingLevel: 1,
    quantity: 1,
  },
  {
    materialId: 'box',
    itemCategory: 'packaging',
    usageBasis: 'per_packaging_level',
    packagingLevel: 2,
    quantity: 1,
  },
  {
    materialId: 'desiccant',
    itemCategory: 'desiccant',
    usageBasis: 'per_packaging_level',
    packagingLevel: 2,
    quantity: 1,
  },
  {
    materialId: 'carton',
    itemCategory: 'packaging',
    usageBasis: 'per_packaging_level',
    packagingLevel: 3,
    quantity: 1,
  },
];

const PRICES = {
  'raw-a': { standard: 120, last_purchase: 130 },
  'raw-b': { standard: 400, last_purchase: 380 },
  foil: { standard: 0.5, last_purchase: 0.5 },
  box: { standard: 3, last_purchase: 3 },
  desiccant: { standard: 0.2, last_purchase: 0.2 },
  carton: { standard: 15, last_purchase: 15 },
};

const BASE_INPUT = {
  items: ITEMS,
  unitPricesByMaterialId: PRICES,
  outputBaseUnitsPerBatch: OUTPUT_BASE_UNITS_PER_BATCH,
  packagingLevels: PACKAGING_LEVELS,
};

describe('ปริมาณต่อ Batch', () => {
  it('กล่อง 1 ใบ/กล่อง ใน Batch 9,000 ซอง = 300 ใบ, ลัง = 10 ใบ', () => {
    const context = { outputBaseUnitsPerBatch: 9000, packagingLevels: PACKAGING_LEVELS };
    expect(quantityPerBatch(ITEMS[3], context)).toBe(300);
    expect(quantityPerBatch(ITEMS[5], context)).toBe(10);
    expect(quantityPerBatch(ITEMS[0], context)).toBe(25);
  });
});

describe('ต้นทุน BOM', () => {
  it('ต้นทุนมาตรฐาน 10,610 บาท/Batch, 1,061 บาท/ลัง', () => {
    const cost = calculateBomCost(BASE_INPUT);
    expect(cost.costPerBatch).toBeCloseTo(10610, 6);
    expect(cost.costPerBaseUnit).toBeCloseTo(10610 / 9000, 9);
    expect(cost.costPerTopLevelUnit).toBeCloseTo(1061, 6);
    expect(cost.costByCategory).toEqual({
      raw_material: 5000,
      packaging: 5550,
      desiccant: 60,
    });
    expect(cost.isComplete).toBe(true);
  });

  it('ราคาซื้อล่าสุด: A 25×130 + B 5×380 = 5,150 + บรรจุ 5,610 = 10,760', () => {
    const cost = calculateBomCost({ ...BASE_INPUT, priceBasis: 'last_purchase' });
    expect(cost.costPerBatch).toBeCloseTo(10760, 6);
  });

  it('ไม่มีราคา → ไม่เดาเป็น 0 แต่แจ้งว่าไม่ครบ', () => {
    const { foil: _foil, ...pricesWithoutFoil } = PRICES;
    const cost = calculateBomCost({ ...BASE_INPUT, unitPricesByMaterialId: pricesWithoutFoil });
    expect(cost.isComplete).toBe(false);
    expect(cost.missingPriceMaterialIds).toEqual(['foil']);
    expect(cost.costPerBatch).toBeCloseTo(6110, 6);
  });

  it('Batch ได้ 0 ซอง → error', () => {
    expect(() => calculateBomCost({ ...BASE_INPUT, outputBaseUnitsPerBatch: 0 })).toThrow();
  });
});

describe('กำไรขั้นต้น', () => {
  it('ขาย 2.50 ต้นทุน 1.1789 → กำไร 1.3211 (52.84%)', () => {
    const result = calculateGrossProfit(2.5, 1.1789);
    expect(result.grossProfit).toBeCloseTo(1.3211, 6);
    expect(result.grossMarginPercent).toBeCloseTo(52.844, 3);
  });
});
