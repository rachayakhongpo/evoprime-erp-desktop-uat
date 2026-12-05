/** เทสต์การคำนวณหน้าแก้สูตร BOM (แบบ v1.11) — ตัวเลขตัวอย่าง: Batch 200 kg · ซองละ 10 g */
import { describe, expect, it } from 'vitest';
import {
  buildFormulaItems,
  checkPercentTotal,
  describePerBaseUnit,
  describeSaveOutcome,
  gramsFromPercent,
  ingredientQuantityPerBatch,
  outputPerBatch,
  percentFromGrams,
  percentFromQuantity,
} from '../../src/modules/settings/bom-formula-math.js';

describe('แปลง % ↔ กรัม', () => {
  it('ซอง 10 g: 7.5 g = 75% · 25% = 2.5 g', () => {
    expect(percentFromGrams(7.5, 10)).toBe(75);
    expect(gramsFromPercent(25, 10)).toBe(2.5);
    expect(percentFromGrams(5, 0)).toBe(0);
  });
  it('% รวม: 75 + 25 = 100 ครบ · 74.99 + 25 ไม่ครบ (ต่าง -0.01)', () => {
    expect(checkPercentTotal([75, 25])).toEqual({ sum: 100, difference: 0, isComplete: true });
    expect(checkPercentTotal([74.99, 25])).toEqual({
      sum: 99.99,
      difference: -0.01,
      isComplete: false,
    });
    expect(checkPercentTotal([33.3333, 33.3333, 33.3334]).isComplete).toBe(true);
  });
});

describe('ปริมาณ', () => {
  it('ได้ต่อ Batch: 200 kg ÷ 10 g = 20,000 ซอง · ปัดลง', () => {
    expect(outputPerBatch(200, 10)).toBe(20000);
    expect(outputPerBatch(200, 3.33)).toBe(60060);
    expect(outputPerBatch(0, 10)).toBe(0);
  });
  it('ปริมาณต่อ Batch ตามหน่วยสาร: 75% ของ 200 kg = 150 kg = 150,000 g', () => {
    expect(ingredientQuantityPerBatch(75, 200, 'kg')).toBe(150);
    expect(ingredientQuantityPerBatch(75, 200, 'g')).toBe(150000);
    expect(() => ingredientQuantityPerBatch(75, 200, 'pcs')).toThrow('kg g หรือ mg');
  });
  it('% จากปริมาณเดิม: 150 kg ใน 200 kg = 75%', () => {
    expect(percentFromQuantity(150, 200, 'kg')).toBe(75);
    expect(percentFromQuantity(150000, 200, 'g')).toBe(75);
  });
  it('บรรจุภัณฑ์ต่อซอง: กล่อง 1/12 · ลัง 1/1200 · ซอง 1', () => {
    expect(describePerBaseUnit(1, 12)).toBe('1/12');
    expect(describePerBaseUnit(1, 1200)).toBe('1/1200');
    expect(describePerBaseUnit(1, 1)).toBe('1');
  });
});

describe('buildFormulaItems', () => {
  const base = {
    batchSizeKilograms: 200,
    unitWeightGrams: 10,
    packaging: [
      { materialId: 'foil', level: 1, quantity: 1 },
      { materialId: '', level: 2, quantity: 1 },
    ],
  };
  it('แบบกรัม: 7.5 g + 2.5 g → 75%/25% → 150 kg/50 kg + ซองฟอยล์ (แถวว่างข้าม)', () => {
    const result = buildFormulaItems({
      ...base,
      mode: 'grams',
      ingredients: [
        { materialId: 'whey', value: 7.5, stockUnit: 'kg' },
        { materialId: 'malto', value: 2.5, stockUnit: 'kg' },
        { materialId: '', value: 0, stockUnit: 'kg' },
      ],
    });
    expect(result.errorMessage).toBeNull();
    expect(
      result.items.map((item) => [
        item.material_id,
        item.quantity,
        item.percentage,
        item.usage_basis,
      ])
    ).toEqual([
      ['whey', 150, 75, 'per_batch'],
      ['malto', 50, 25, 'per_batch'],
      ['foil', 1, null, 'per_packaging_level'],
    ]);
    expect(result.percentTotal.isComplete).toBe(true);
  });
  it('แบบ % รวมไม่ครบ 100 → บอกผลต่าง (หน้าจอเตือนก่อนบันทึก)', () => {
    const result = buildFormulaItems({
      ...base,
      mode: 'percent',
      ingredients: [{ materialId: 'whey', value: 98, stockUnit: 'kg' }],
    });
    expect(result.percentTotal).toEqual({ sum: 98, difference: -2, isComplete: false });
  });
  it('ข้อมูลไม่ครบ → ข้อความไทย', () => {
    expect(
      buildFormulaItems({ ...base, mode: 'percent', unitWeightGrams: 0, ingredients: [] })
        .errorMessage
    ).toBe('กรอกน้ำหนัก 1 หน่วย (กรัม)');
    expect(buildFormulaItems({ ...base, mode: 'percent', ingredients: [] }).errorMessage).toBe(
      'เพิ่มวัตถุดิบอย่างน้อย 1 แถว'
    );
    expect(
      buildFormulaItems({
        ...base,
        mode: 'percent',
        ingredients: [{ materialId: '', value: 5, stockUnit: 'kg' }],
      }).errorMessage
    ).toContain('เลือกสาร');
    expect(
      buildFormulaItems({
        ...base,
        mode: 'percent',
        ingredients: [{ materialId: 'x', value: 5, stockUnit: 'pcs' }],
      }).errorMessage
    ).toContain('kg g หรือ mg');
  });
});

describe('ข้อความผลการบันทึก', () => {
  it('ยังไม่เคยใช้ → แก้ทับ · เคยใช้ → เวอร์ชันใหม่ · ไม่มี → v1', () => {
    expect(describeSaveOutcome({ version: 3, status: 'active' }, false, 4).text).toContain(
      'แก้ทับเวอร์ชัน 3'
    );
    expect(describeSaveOutcome({ version: 3, status: 'active' }, true, 4).text).toContain(
      'สร้างเวอร์ชัน 4 ใหม่'
    );
    expect(describeSaveOutcome(null, false, 1).text).toContain('สร้างเวอร์ชัน 1');
  });
});
