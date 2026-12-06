/** เทสต์ชุด 24: หน่วย mg + กรอกสูตร 3 แบบ · จอง FG · ใบเสนอราคา (ยอด/ราคาตกลง/ปุ่ม/งาน) — ข้อมูลตัวอย่าง */
import { describe, expect, it } from 'vitest';
import { buildQuotationTasks } from '../../src/app/my-tasks/quotation-tasks.js';
import {
  allForms,
  buildFormulaItems,
  ingredientQuantityPerBatch,
  inputFromPercent,
  percentFromInput,
} from '../../src/modules/settings/bom-formula-math.js';
import {
  checkPrice,
  defaultValidUntil,
  lineTotals,
  quotationActions,
  quotationTotals,
  readQuotationRows,
} from '../../src/modules/quotations/quotation-helpers.js';
import { isLotUsableForPo } from '../../src/modules/shipping/shipping-helpers.js';
import {
  convertWeight,
  factorFromKilograms,
  isWeightUnit,
} from '../../src/shared/utils/weight-units.js';

describe('หน่วย mg (คำตอบ PR #29 ข้อ 4)', () => {
  it('แปลง kg ↔ g ↔ mg', () => {
    expect(convertWeight(1.5, 'kg', 'g')).toBe(1500);
    expect(convertWeight(250, 'mg', 'g')).toBe(0.25);
    expect(convertWeight(0.5, 'kg', 'mg')).toBe(500000);
    expect(convertWeight(2, 'g', 'g')).toBe(2);
    expect(() => convertWeight(1, 'ml', 'g')).toThrow('kg g mg');
    expect(isWeightUnit('mg')).toBe(true);
    expect(isWeightUnit('pcs')).toBe(false);
    expect(factorFromKilograms('mg')).toBe(1000000);
  });

  it('สูตรกรอก 3 แบบ: % · กรัม/ซอง · มิลลิกรัม/ซอง (ซอง 10 g)', () => {
    expect(percentFromInput('percent', 75, 10)).toBe(75);
    expect(percentFromInput('grams', 7.5, 10)).toBe(75);
    expect(percentFromInput('milligrams', 50, 10)).toBeCloseTo(0.5);
    expect(inputFromPercent('milligrams', 0.5, 10)).toBeCloseTo(50);
    expect(inputFromPercent('grams', 75, 10)).toBe(7.5);
    const forms = allForms(0.5, 10);
    expect(forms.grams).toBeCloseTo(0.05);
    expect(forms.milligrams).toBeCloseTo(50);
  });

  it('ปริมาณต่อ Batch สารหน่วย mg · บันทึกจากโหมด mg', () => {
    expect(ingredientQuantityPerBatch(0.5, 200, 'mg')).toBe(1000000);
    const { items, percentTotal, errorMessage } = buildFormulaItems({
      mode: 'milligrams',
      unitWeightGrams: 10,
      batchSizeKilograms: 200,
      ingredients: [
        { materialId: 'm1', value: 9950, stockUnit: 'kg' },
        { materialId: 'm2', value: 50, stockUnit: 'mg' },
      ],
      packaging: [],
    });
    expect(errorMessage).toBeNull();
    expect(items.map((item) => [item.quantity, item.percentage])).toEqual([
      [199, 99.5],
      [1000000, 0.5],
    ]);
    expect(percentTotal.isComplete).toBe(true);
  });
});

describe('จอง FG ยกมา (ข้อ 3)', () => {
  it('Lot ที่จองใช้ได้เฉพาะใบส่งของของ PO นั้น', () => {
    expect(isLotUsableForPo({ reserved_customer_po_id: null }, 'po-b')).toBe(true);
    expect(isLotUsableForPo({ reserved_customer_po_id: 'po-a' }, 'po-a')).toBe(true);
    expect(isLotUsableForPo({ reserved_customer_po_id: 'po-a' }, 'po-b')).toBe(false);
    expect(isLotUsableForPo({ reserved_customer_po_id: 'po-a' }, null)).toBe(false);
  });
});

describe('ใบเสนอราคา', () => {
  it('ยอดต่อรายการ + รวม VAT · ราคาเก็บต่อซอง', () => {
    expect(lineTotals({ quantity: 50, baseUnitsPerLevel: 900, unitPrice: 4.2 })).toEqual({
      baseUnits: 45000,
      pricePerLevel: 3780,
      amount: 189000,
    });
    expect(quotationTotals([189000], 7)).toEqual({ subtotal: 189000, vat: 13230, total: 202230 });
    expect(quotationTotals([100.005, 0.004], 0).subtotal).toBe(100.01);
    expect(defaultValidUntil('2026-12-02')).toBe('2027-01-01');
  });

  it('เทียบราคาตกลง: ต่ำกว่า/ไม่มีราคา = ผู้บริหารอนุมัติ', () => {
    expect(checkPrice(4.5, 4.5).needsApproval).toBe(false);
    expect(checkPrice(5, 4.5).needsApproval).toBe(false);
    expect(checkPrice(4.2, 4.5)).toMatchObject({ needsApproval: true });
    expect(checkPrice(4.2, 4.5).text).toContain('6.67%');
    expect(checkPrice(4, null).text).toContain('ยังไม่มีราคาตกลง');
  });

  it('อ่านแถว: ข้ามแถวว่าง · ตรวจ SKU/จำนวน/หน่วย/ราคา', () => {
    expect(
      readQuotationRows([
        { skuId: 'a', quantity: '50', level: '3', unitPrice: '4.2' },
        { skuId: '', quantity: '', unitPrice: '' },
      ])
    ).toEqual({
      items: [
        {
          sku_id: 'a',
          quantity: 50,
          packaging_level: 3,
          unit_price: 4.2,
          requested_delivery_date: null,
          notes: null,
        },
      ],
      errorMessage: null,
    });
    expect(
      readQuotationRows([{ skuId: 'a', quantity: '1.5', level: '1', unitPrice: '1' }]).errorMessage
    ).toContain('จำนวนเต็ม');
    expect(
      readQuotationRows([{ skuId: 'a', quantity: '1', level: '1', unitPrice: '' }]).errorMessage
    ).toContain('ราคาต่อซอง');
    expect(readQuotationRows([]).errorMessage).toContain('อย่างน้อย 1');
  });

  it('ปุ่มตามสถานะ/ตำแหน่ง', () => {
    const draft = {
      status: 'draft',
      effective_status: 'draft',
      price_approval_status: 'not_required',
    };
    expect(quotationActions(draft, { isExecutive: false })).toMatchObject({
      edit: true,
      send: false,
      submit: true,
      confirm: false,
    });
    expect(quotationActions({ ...draft, price_approval_status: 'approved' }, {}).send).toBe(true);
    expect(quotationActions({ ...draft, price_approval_status: 'rejected' }, {})).toMatchObject({
      edit: true,
      submit: false,
      send: false,
    });
    const pending = { ...draft, price_approval_status: 'pending' };
    expect(quotationActions(pending, { isExecutive: false })).toMatchObject({
      send: false,
      decidePrice: false,
      edit: false,
      submit: false,
    });
    expect(quotationActions(pending, { isExecutive: true }).decidePrice).toBe(true);
    expect(
      quotationActions({ status: 'sent', effective_status: 'sent' }, { isExecutive: false })
    ).toMatchObject({
      confirm: true,
      edit: false,
      cancel: true,
    });
    expect(
      quotationActions({ status: 'sent', effective_status: 'expired' }, { isExecutive: false })
        .confirm
    ).toBe(false);
    expect(
      quotationActions({ status: 'confirmed', effective_status: 'confirmed' }, {}).cancel
    ).toBe(false);
  });

  it('การ์ดงาน: ผู้บริหารรออนุมัติ · ใกล้หมดอายุ · วางแผนไม่เห็น', () => {
    const quotations = [
      {
        id: '1',
        document_number: 'QT-2026-0001',
        customer_name: 'ลูกค้า ก',
        status: 'draft',
        price_approval_status: 'pending',
        valid_until: '2026-12-30',
      },
      {
        id: '2',
        document_number: 'QT-2026-0002',
        customer_name: 'ลูกค้า ข',
        status: 'sent',
        price_approval_status: 'approved',
        valid_until: '2026-12-04',
      },
      {
        id: '3',
        document_number: 'QT-2026-0003',
        customer_name: 'ลูกค้า ค',
        status: 'sent',
        price_approval_status: 'not_required',
        valid_until: '2026-12-20',
      },
    ];
    const executive = buildQuotationTasks('executive', { quotations, todayKey: '2026-12-02' });
    expect(executive.map((task) => task.key)).toEqual([
      'quotation-price-approval',
      'quotation-expiring',
    ]);
    expect(executive[1].description).toContain('เหลือ 2 วัน');
    expect(
      buildQuotationTasks('chief_accountant', { quotations, todayKey: '2026-12-02' }).map(
        (task) => task.key
      )
    ).toEqual(['quotation-expiring']);
    expect(buildQuotationTasks('planner', { quotations, todayKey: '2026-12-02' })).toEqual([]);
  });
});
