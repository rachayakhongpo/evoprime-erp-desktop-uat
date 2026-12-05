/** เทสต์ชุด 26: ใบแจ้งหนี้/ใบเสร็จ/มัดจำ · ส่งออก FlowAccount แถวใบแจ้งหนี้ · ใบเสนอราคาของวางแผน · ใบสูตร R&D ฉบับ Code */
import { describe, expect, it } from 'vitest';
import { salesCells, validateSalesRows } from '../../src/modules/accounting/flowaccount-sales.js';
import {
  advanceDeductionPreview,
  allocateOldestFirst,
  bahtText,
  buildDepositHoldTasks,
  depositHoldBanner,
  installmentAmounts,
  invoiceActions,
  paymentTermsText,
  readReceiptRows,
  validatePaymentTerms,
} from '../../src/modules/finance/invoice-helpers.js';
import { buildQuotationTasks } from '../../src/app/my-tasks/quotation-tasks.js';
import { buildShippingTasks } from '../../src/app/my-tasks/shipping-tasks.js';
import { readQuotationRows } from '../../src/modules/quotations/quotation-helpers.js';
import { trialItemLabel } from '../../src/modules/rd/rd-helpers.js';

describe('งวดชำระ', () => {
  it('มัดจำ 30% ของ PO 100,000 = 30,000 + VAT 2,100 = 32,100', () =>
    expect(installmentAmounts(100000, 30)).toEqual({ amount: 30000, vat: 2100, total: 32100 }));
  it('VAT 0%', () => expect(installmentAmounts(100000, 20, 0).total).toBe(20000));
  it('ข้อความเงื่อนไข', () => {
    expect(
      paymentTermsText({ deposit_percent: 30, pre_delivery_percent: 20, credit_days: 30 })
    ).toBe('มัดจำ 30% · ก่อนส่ง 20% · ที่เหลือเครดิต 30 วัน');
    expect(paymentTermsText({ deposit_percent: 0, pre_delivery_percent: 0, credit_days: 0 })).toBe(
      'ชำระทันที'
    );
    expect(paymentTermsText(null)).toBe('ยังไม่ตั้งเงื่อนไขชำระ');
  });
  it('ตรวจเงื่อนไข', () => {
    expect(validatePaymentTerms(30, 20, 30)).toBeNull();
    expect(validatePaymentTerms(60, 50, 30)).toMatch('0–100');
    expect(validatePaymentTerms(10, 0, 1.5)).toMatch('วันเต็ม');
    expect(validatePaymentTerms('', 0, 0)).toBeNull();
    expect(validatePaymentTerms('x', 0, 0)).toBe('กรอกตัวเลขให้ครบ');
  });
});

describe('หักงวดล่วงหน้าในใบแจ้งหนี้ตามใบส่งของ', () => {
  const base = { orderSubtotal: 100000, advanceInvoiced: 50000 };
  it('ส่งครึ่ง PO → หักครึ่งของงวดล่วงหน้า', () =>
    expect(
      advanceDeductionPreview({
        ...base,
        deliveredGoods: 50000,
        advanceDeducted: 0,
        isFinal: false,
      })
    ).toBe(25000));
  it('ใบสุดท้าย → หักที่เหลือทั้งหมด', () =>
    expect(
      advanceDeductionPreview({
        ...base,
        deliveredGoods: 50000,
        advanceDeducted: 30000,
        isFinal: true,
      })
    ).toBe(20000));
  it('หักไม่เกินค่าสินค้า', () =>
    expect(
      advanceDeductionPreview({ ...base, deliveredGoods: 1000, advanceDeducted: 0, isFinal: true })
    ).toBe(1000));
  it('หักครบแล้ว → 0', () =>
    expect(
      advanceDeductionPreview({
        ...base,
        deliveredGoods: 10000,
        advanceDeducted: 50000,
        isFinal: false,
      })
    ).toBe(0));
});

describe('รับเงิน → ใบเสร็จ', () => {
  const invoices = [
    { id: 'b', document_number: 'IV-2026-0002', due_date: '2026-12-31', outstanding_amount: 26750 },
    { id: 'a', document_number: 'IV-2026-0001', due_date: '2026-12-10', outstanding_amount: 21400 },
  ];
  it('ยอดรวม 30,000 → ตัดใบครบกำหนดก่อน', () =>
    expect(allocateOldestFirst(30000, invoices)).toEqual([
      { invoice_id: 'a', amount: 21400 },
      { invoice_id: 'b', amount: 8600 },
    ]));
  it('ยอดเกินคงเหลือรวม → ตัดเท่าที่ค้าง', () =>
    expect(allocateOldestFirst(99999, invoices).map((row) => row.amount)).toEqual([21400, 26750]));
  it('อ่านแถว + หัก ณ ที่จ่ายต้องมีหมายเหตุ', () => {
    const rows = [{ invoice: invoices[0], amount: '26000', withholding: '750' }];
    expect(readReceiptRows(rows).errorMessage).toMatch('หัก ณ ที่จ่าย');
    expect(readReceiptRows(rows, 'หนังสือรับรอง 3%')).toEqual({
      allocations: [{ invoice_id: 'b', amount: 26000, withholding_amount: 750 }],
      total: 26000,
      withheld: 750,
      errorMessage: null,
    });
  });
  it('ยอดเกินคงเหลือ / ติดลบ / ว่าง → ผิด', () => {
    expect(readReceiptRows([{ invoice: invoices[1], amount: '21401' }]).errorMessage).toMatch(
      'เกินคงเหลือ'
    );
    expect(readReceiptRows([{ invoice: invoices[1], amount: '-1' }]).errorMessage).toMatch('ติดลบ');
    expect(readReceiptRows([{ invoice: invoices[1], amount: '' }]).errorMessage).toMatch(
      'อย่างน้อย 1'
    );
  });
  it('ปุ่มใบแจ้งหนี้ตามสถานะ', () => {
    expect(invoiceActions({ status: 'issued' })).toEqual({
      receive: true,
      cancel: true,
      addToBillingNote: true,
    });
    expect(invoiceActions({ status: 'issued', billing_note_id: 'x' })).toEqual({
      receive: true,
      cancel: false,
      addToBillingNote: false,
    });
    expect(invoiceActions({ status: 'issued', flowaccount_export_id: 'e' }).cancel).toBe(false);
    expect(invoiceActions({ status: 'partially_paid' }).cancel).toBe(false);
    expect(invoiceActions({ status: 'paid' })).toEqual({
      receive: false,
      cancel: false,
      addToBillingNote: false,
    });
  });
});

describe('จำนวนเงินเป็นตัวอักษร', () => {
  it.each([
    [32100, 'สามหมื่นสองพันหนึ่งร้อยบาทถ้วน'],
    [26750.5, 'สองหมื่นหกพันเจ็ดร้อยห้าสิบบาทห้าสิบสตางค์'],
    [1000001, 'หนึ่งล้านเอ็ดบาทถ้วน'],
    [21, 'ยี่สิบเอ็ดบาทถ้วน'],
    [0.25, 'ยี่สิบห้าสตางค์'],
  ])('%s → %s', (amount, text) => expect(bahtText(amount)).toBe(text));
});

describe('การ์ดมัดจำยังไม่เข้า', () => {
  const holds = [
    {
      customer_po_id: 'p1',
      customer_po_number: 'CPO-2026-0001',
      customer_name: 'ลูกค้า ก',
      deposit_state: 'not_invoiced',
      production_order_numbers: 'MO-2026-0001',
    },
    {
      customer_po_id: 'p2',
      customer_po_number: 'CPO-2026-0002',
      customer_name: 'ลูกค้า ข',
      deposit_state: 'unpaid',
    },
  ];
  it('ฝ่ายผลิตเห็นการ์ดเตือน (ไม่มียอดเงิน)', () => {
    const tasks = buildDepositHoldTasks('production', holds);
    expect(tasks.map((task) => task.key)).toEqual(['deposit-hold']);
    expect(tasks[0].title).toBe('มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต (2)');
    expect(tasks[0].description).toContain('MO-2026-0001');
    expect(tasks[0].chip.tone).toBe('red');
  });
  it('การเงินมีการ์ดออกใบแจ้งหนี้มัดจำเพิ่ม', () =>
    expect(buildDepositHoldTasks('finance', holds).map((task) => task.key)).toEqual([
      'deposit-hold',
      'deposit-invoice',
    ]));
  it('ตำแหน่งอื่น/ไม่มีรายการ → ไม่มีการ์ด', () => {
    expect(buildDepositHoldTasks('packing', holds)).toEqual([]);
    expect(buildDepositHoldTasks('planner', [])).toEqual([]);
  });
  it('แถบเตือนใบสั่งผลิต', () => {
    expect(depositHoldBanner(holds[1])).toBe(
      'มัดจำยังไม่เข้า (CPO-2026-0002) — ยังไม่เริ่มผลิต รอการเงินยืนยันรับมัดจำ'
    );
    expect(depositHoldBanner(null)).toBeNull();
  });
});

describe('การ์ดค้างรับ (ใบแจ้งหนี้ + ใบวางบิลเดิม)', () => {
  it('ลิงก์ตามชนิดเอกสาร', () => {
    const tasks = buildShippingTasks('finance', {
      bills: [
        {
          id: 'i1',
          document_kind: 'invoice',
          document_number: 'IV-2026-0001',
          customer_name: 'ก',
          status: 'billed',
          payment_state: 'overdue',
          outstanding_amount: 100,
          due_date: '2026-11-01',
          days_until_due: -3,
        },
        {
          id: 'b1',
          document_kind: 'billing_note',
          document_number: 'BN-2026-0001',
          customer_name: 'ข',
          status: 'partially_paid',
          payment_state: 'due_soon',
          outstanding_amount: 50,
          due_date: '2026-12-05',
          days_until_due: 2,
        },
      ],
    });
    expect(tasks.find((task) => task.key === 'billing-due-i1').href).toBe('#/invoices/i1');
    expect(tasks.find((task) => task.key === 'billing-due-b1').href).toBe('#/billing/b1');
    expect(tasks.find((task) => task.key === 'billing-outstanding').href).toBe(
      '#/billing/tab/invoices'
    );
  });
});

describe('ส่งออก FlowAccount: แถวใบแจ้งหนี้', () => {
  const ROW = {
    billed_on: '2026-12-01',
    reference: 'IV-2026-0003',
    sku_code: 'SKU-1',
    sku_name: 'ซองตัวอย่าง',
    unit_name: 'ซอง',
    quantity: 10000,
    unit_price: 5,
    discount: 25000,
    vat_percent: 7,
    customer_name: 'ลูกค้าตัวอย่าง',
    customer_exported: true,
  };
  it('ส่วนลด = ยอดหักมัดจำ (ช่องที่ 11)', () => {
    expect(salesCells(ROW)[10]).toBe(25000);
    expect(salesCells({ ...ROW, discount: 0 })[10]).toBe('');
  });
  it('แถวงวด: ไม่มีรหัส แต่มีชื่อ + หน่วย "งวด" → ผ่าน', () =>
    expect(
      validateSalesRows([
        {
          ...ROW,
          sku_code: null,
          sku_name: 'เงินมัดจำ 30%',
          unit_name: 'งวด',
          quantity: 1,
          unit_price: 30000,
          discount: 0,
        },
      ])
    ).toEqual([]));
  it('แถวงวดไม่มีชื่อ / ส่วนลดเกินยอด → ผิด', () => {
    expect(
      validateSalesRows([{ ...ROW, sku_code: null, sku_name: '', discount: 0 }])[0].message
    ).toMatch('รหัส ชื่อ หน่วย');
    expect(validateSalesRows([{ ...ROW, discount: 60000 }])[0].message).toMatch('ส่วนลด');
  });
});

describe('ใบเสนอราคา: วางแผนไม่เห็นราคา', () => {
  const rows = [
    { skuId: 's1', quantity: '50', level: '3', unitPrice: '', deliveryDate: '2027-01-15' },
  ];
  it('วางแผน: ไม่ต้องกรอกราคา → unit_price = null', () =>
    expect(readQuotationRows(rows, { withPrice: false })).toEqual({
      items: [
        {
          sku_id: 's1',
          quantity: 50,
          packaging_level: 3,
          unit_price: null,
          requested_delivery_date: '2027-01-15',
          notes: null,
        },
      ],
      errorMessage: null,
    }));
  it('การเงิน: ต้องกรอกราคา', () =>
    expect(readQuotationRows(rows).errorMessage).toMatch('กรอกราคา'));
  it('การ์ด "รอใส่ราคา" (การเงิน/ผู้บริหาร)', () => {
    const quotations = [
      {
        id: 'q1',
        document_number: 'QT-2026-0001',
        customer_name: 'ก',
        status: 'draft',
        missing_price_count: 2,
      },
    ];
    expect(
      buildQuotationTasks('chief_accountant', { quotations, todayKey: '2026-12-03' })[0]
    ).toMatchObject({
      key: 'quotation-need-price',
      href: '#/quotations/q1',
    });
    expect(buildQuotationTasks('planner', { quotations, todayKey: '2026-12-03' })).toEqual([]);
    // ชุด 27: พนักงานบัญชีดูใบเสนอราคาได้อย่างเดียว → ไม่มีการ์ด
    expect(buildQuotationTasks('finance', { quotations, todayKey: '2026-12-03' })).toEqual([]);
  });
});

describe('ใบสูตร R&D: ฉบับ Code / ฉบับเต็ม', () => {
  const item = { material_id: 'm', material_code: 'M-0012', display_name: 'สารตัวอย่าง' };
  it('ฉบับ Code ไม่มีชื่อจริง', () => {
    expect(trialItemLabel(item, 'code')).toBe('M-0012');
    expect(trialItemLabel({ material_code: null, display_name: 'สารใหม่' }, 'code', 2)).toBe(
      'สารชั่วคราว 2'
    );
  });
  it('ฉบับเต็ม', () => {
    expect(trialItemLabel(item, 'full')).toBe('M-0012 · สารตัวอย่าง');
    expect(trialItemLabel({ material_code: null, display_name: 'สารใหม่' }, 'full')).toBe(
      'สารใหม่ (ชั่วคราว)'
    );
  });
});
