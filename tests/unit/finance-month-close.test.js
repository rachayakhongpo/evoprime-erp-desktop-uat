/** เทสต์ชุด 15: ไฟล์รายการขาย FlowAccount · Dashboard/รายงาน · ชุดไฟล์ปิดเดือน · การ์ดคืนของ/ปิดเดือน · รูปใน xlsx */
import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import {
  buildSalesWorkbook,
  SALES_COLUMNS,
  salesCells,
  splitSalesRows,
  validateSalesRows,
} from '../../src/modules/accounting/flowaccount-sales.js';
import {
  agingBucket,
  buildCashReportWorkbook,
  buildDashboardWorkbook,
  buildOpeningBalanceWorkbook,
  expenseByCategory,
  monthsBack,
  monthToClose,
  previousMonth,
  receivableAging,
  salesByCustomer,
  salesByMonth,
  summarizeCashMovements,
  thaiMonthLabel,
} from '../../src/modules/finance/finance-dashboard-helpers.js';
import {
  buildMonthPackage,
  markContactsInPackage,
  monthFolder,
} from '../../src/modules/accounting/month-package.js';
import { buildExpenseTasks } from '../../src/app/my-tasks/expense-tasks.js';
import { buildXlsx } from '../../src/shared/utils/xlsx-writer.js';

const SALE = {
  billing_note_id: 'b1',
  document_id: 'b1',
  billed_on: '2026-11-20',
  vat_percent: 7,
  reference: 'BN-2026-0001',
  document_description: 'ใบส่งของ DN-2026-0001',
  line_number: 1,
  sku_code: 'PV-10',
  sku_name: 'Protein Vanilla 10g',
  unit_name: 'ซอง',
  line_description: 'Lot FG-2611-001-01 · DN-2026-0001',
  quantity: 45000,
  unit_price: 4.5,
  amount: 202500,
  customer_code: 'CU-0001',
  customer_name: 'บริษัท ฟิตไลฟ์ จำกัด',
  tax_id: '0105558096348',
  billing_address: 'กรุงเทพฯ 10500',
  branch_code: '00000',
  customer_exported: true,
  paid_on: '2026-11-30',
  payment_channel: 'โอนเงิน',
  internal_note: 'ERP BN-2026-0001',
};

describe('ไฟล์รายการขาย (เอกสารขายเงินสด)', () => {
  it('21 คอลัมน์ · ราคาไม่รวม VAT · วันที่ dd/mm/yyyy', () => {
    expect(SALES_COLUMNS).toHaveLength(21);
    const cells = salesCells(SALE);
    expect(cells).toHaveLength(21);
    expect(cells.slice(0, 2)).toEqual(['20/11/2026', 'BN-2026-0001']);
    expect(cells.slice(4, 10)).toEqual([
      'PV-10',
      'Protein Vanilla 10g',
      SALE.line_description,
      45000,
      'ซอง',
      4.5,
    ]);
    expect(cells.slice(12, 15)).toEqual(['30/11/2026', 'โอนเงิน', 'บริษัท ฟิตไลฟ์ จำกัด']);
  });
  it('แถวถูก → ไม่มีข้อผิด', () => expect(validateSalesRows([SALE])).toEqual([]));
  it.each([
    [{ unit_name: '' }, 'รหัส ชื่อ หน่วย'],
    [{ customer_exported: false }, 'ส่งออกผู้ติดต่อก่อน'],
    [{ tax_id: '12345' }, '13 หลัก'],
    [{ paid_on: '2026-11-30', payment_channel: '' }, 'วิธีการรับชำระ'],
    [{ unit_price: 4.12345 }, 'ทศนิยม'],
  ])('%o → %s', (patch, text) => {
    const errors = validateSalesRows([{ ...SALE, ...patch }]);
    expect(errors[0].rowNumber).toBe(4);
    expect(errors.map((error) => error.message).join()).toContain(text);
  });
  it('ใบเดียวกันต้องมีข้อมูลลูกค้า/หมายเหตุเหมือนกันทุกแถว', () => {
    const errors = validateSalesRows([SALE, { ...SALE, line_number: 2, notes: 'ต่าง' }]);
    expect(errors).toHaveLength(1);
    expect(errors[0].rowNumber).toBe(5);
  });
  it('VAT 0% แยกออกให้คีย์เอง', () => {
    const { included, manual } = splitSalesRows([
      SALE,
      { ...SALE, billing_note_id: 'b2', vat_percent: 0 },
    ]);
    expect(included).toHaveLength(1);
    expect(manual[0].billing_note_id).toBe('b2');
  });
  it('ชีต "เทมเพลตนำเข้า" · หัวคอลัมน์แถว 3 · รวมเซลล์ตามแม่แบบ', () => {
    const files = unzipSync(buildSalesWorkbook([SALE]));
    const sheet = strFromU8(files['xl/worksheets/sheet1.xml']);
    expect(strFromU8(files['xl/workbook.xml'])).toContain('name="เทมเพลตนำเข้า"');
    expect(sheet).toContain(
      '<c r="J3" t="inlineStr" s="1"><is><t xml:space="preserve">ราคาต่อหน่วย*'
    );
    expect(sheet).toContain('<c r="J4"><v>4.5</v></c>');
    expect(sheet).toContain('<mergeCell ref="O2:R2"/>');
  });
});

describe('Dashboard / รายงาน', () => {
  const bills = [
    { billed_on: '2026-10-05', status: 'paid', subtotal: 1000, customer_name: 'ก' },
    {
      billed_on: '2026-11-02',
      status: 'billed',
      subtotal: 2000,
      customer_name: 'ข',
      outstanding_amount: 2140,
      days_until_due: -40,
    },
    {
      billed_on: '2026-11-20',
      status: 'partially_paid',
      subtotal: 500,
      customer_name: 'ก',
      outstanding_amount: 300,
      days_until_due: 5,
    },
    { billed_on: '2026-11-21', status: 'cancelled', subtotal: 9999, customer_name: 'ค' },
  ];
  it('เดือน: ป้ายไทย · ย้อนหลัง · เดือนก่อน', () => {
    expect(thaiMonthLabel('2026-11')).toBe('พ.ย. 69');
    expect(monthsBack('2026-02', 3)).toEqual(['2025-12', '2026-01', '2026-02']);
    expect(previousMonth('2026-01')).toBe('2025-12');
  });
  it('ยอดขายก่อน VAT ต่อเดือน/ลูกค้า ไม่นับใบยกเลิก', () => {
    expect(salesByMonth(bills, ['2026-10', '2026-11'])).toEqual([
      { month: '2026-10', amount: 1000, count: 1 },
      { month: '2026-11', amount: 2500, count: 2 },
    ]);
    expect(salesByCustomer(bills, '2026-10-01', '2026-11-30')).toEqual([
      { name: 'ข', amount: 2000 },
      { name: 'ก', amount: 1500 },
    ]);
    const many = Array.from({ length: 10 }, (_, index) => ({
      billed_on: '2026-11-01',
      status: 'billed',
      subtotal: 10 - index,
      customer_name: `c${index}`,
    }));
    expect(salesByCustomer(many, '2026-11-01', '2026-11-30', 4).at(-1)).toEqual({
      name: 'อื่น ๆ (7 ราย)',
      amount: 28,
    });
  });
  it('อายุลูกหนี้', () => {
    expect([3, 0, -1, -31, -61, -91].map(agingBucket)).toEqual([
      'not_due',
      'not_due',
      'overdue_1_30',
      'overdue_31_60',
      'overdue_61_90',
      'overdue_over_90',
    ]);
    const aging = receivableAging(bills);
    expect(aging[0]).toMatchObject({ name: 'ข', outstanding_amount: 2140, overdue_31_60: 2140 });
    expect(aging[1]).toMatchObject({ name: 'ก', not_due: 300 });
  });
  it('ค่าใช้จ่ายตามหมวดในช่วงเดือน', () => {
    const rows = [
      { month: '2026-10-01', category_name: 'ค่าไฟฟ้า', account_code: '53031.01', amount: 100 },
      { month: '2026-11-01', category_name: 'ค่าไฟฟ้า', account_code: '53031.01', amount: 250 },
      { month: '2026-11-01', category_name: 'ค่าขนส่ง', account_code: '52031', amount: 300 },
    ];
    expect(expenseByCategory(rows, '2026-11', '2026-11')).toEqual([
      { name: 'ค่าขนส่ง', account_code: '52031', amount: 300 },
      { name: 'ค่าไฟฟ้า', account_code: '53031.01', amount: 250 },
    ]);
  });
  it('สรุปรับ-จ่าย', () => {
    const summary = summarizeCashMovements([
      { direction: 'in', amount: 10000, withholding_amount: 300, payment_method: 'transfer' },
      { direction: 'out', amount: 1060, payment_method: 'cash' },
    ]);
    expect(summary).toMatchObject({
      receivedAmount: 10000,
      withheldAmount: 300,
      paidAmount: 1060,
      netAmount: 8940,
    });
    expect(summary.receivedByMethod).toEqual([{ method: 'transfer', label: 'โอน', amount: 10000 }]);
  });
  it('ไฟล์รายงาน: รับ-จ่าย 3 ชีต · ยอดยกมาไม่มีชีตสต็อกเมื่อไม่ใช่ผู้บริหาร', () => {
    const cash = unzipSync(buildCashReportWorkbook('2026-11', []));
    expect(strFromU8(cash['xl/workbook.xml'])).toContain('name="เงินจ่าย"');
    const report = {
      as_of: '2026-11-30',
      receivables: [],
      payables: [],
      stock: null,
      stock_visible: false,
    };
    expect(
      strFromU8(unzipSync(buildOpeningBalanceWorkbook(report))['xl/workbook.xml'])
    ).not.toContain('สต็อก');
    const withStock = {
      ...report,
      stock_visible: true,
      stock: [
        {
          lot_kind: 'fg',
          item_code: 'PV-10',
          lot_number: 'FG-1',
          quantity: 10,
          unit: 'ซอง',
          unit_cost: 2,
          value: 20,
        },
      ],
    };
    expect(
      strFromU8(unzipSync(buildOpeningBalanceWorkbook(withStock))['xl/workbook.xml'])
    ).toContain('name="สต็อก"');
  });
  it('Dashboard Excel: ชีตกราฟมีรูป · ไม่มีชีตกำไรเมื่อ margins = null', () => {
    const png = new Uint8Array([137, 80, 78, 71]);
    const data = {
      periodLabel: 'พ.ย. 69',
      months: [],
      customers: [],
      receivables: [],
      payables: [],
      expenses: [],
      margins: null,
      charts: [{ bytes: png, width: 400, height: 200, name: 'กราฟ' }],
    };
    const files = unzipSync(buildDashboardWorkbook(data));
    expect(Object.keys(files)).toContain('xl/media/image1.png');
    expect(strFromU8(files['xl/workbook.xml'])).not.toContain('ต้นทุนจริง');
    expect(strFromU8(files['[Content_Types].xml'])).toContain('drawing+xml');
    const lastSheet = Object.keys(files).filter((path) => /sheet\d+\.xml$/.test(path)).length;
    expect(strFromU8(files[`xl/worksheets/sheet${lastSheet}.xml`])).toContain(
      '<drawing r:id="rId1"/>'
    );
    expect(
      strFromU8(unzipSync(buildDashboardWorkbook({ ...data, margins: [] }))['xl/workbook.xml'])
    ).toContain('ต้นทุนจริง');
  });
  it('xlsx ไม่มีรูป → ไม่มีส่วน drawing', () => {
    const files = unzipSync(buildXlsx([{ name: 'a', rows: [['x']] }]));
    expect(Object.keys(files).some((path) => path.includes('drawing'))).toBe(false);
  });
});

describe('ปิดเดือน', () => {
  it('โฟลเดอร์ + รอบ', () => {
    expect(monthFolder('2026-11')).toBe('FlowAccount/2026-11/');
    expect(monthFolder('2026-11', 2)).toBe('FlowAccount/2026-11/round-2/');
  });
  it('เตือนปิดเดือน: เดือนที่แล้วยังไม่ปิด', () => {
    expect(monthToClose([], '2026-12-01')).toBe('2026-11');
    expect(
      monthToClose([{ period_month: '2026-11-01', status: 'closed' }], '2026-12-15')
    ).toBeNull();
    expect(monthToClose([{ period_month: '2026-11-01', status: 'reopened' }], '2026-12-15')).toBe(
      '2026-11'
    );
    expect(monthToClose([], '2027-01-01')).toBe('2026-12');
  });
  it('ผู้ติดต่อในชุดเดียวกันนับว่าส่งแล้ว', () => {
    const rows = markContactsInPackage(
      [
        { supplier_label: 'SP-0003 / ก', supplier_exported: false },
        { supplier_label: 'SP-0009 / ข', supplier_exported: false },
      ],
      new Set(['SP-0003']),
      (row) => row.supplier_label.split(' / ')[0],
      'supplier_exported'
    );
    expect(rows.map((row) => row.supplier_exported)).toEqual([true, false]);
  });
  it('ชุดไฟล์: ผู้ติดต่อใหม่ + ค่าใช้จ่าย + ขาย + รายงาน + Dashboard · VAT 0% แยก · ไม่มีสต็อก', async () => {
    const contact = {
      contact_kind: 'customer',
      contact_id: 'c1',
      contact_code: 'CU-0001',
      business_name: 'บริษัท ฟิตไลฟ์ จำกัด',
      contact_type: 'ลูกค้า',
      business_type: 'นิติบุคคล',
      tax_id: '0105558096348',
      branch_name: 'สำนักงานใหญ่',
      branch_code: '00000',
      credit_days: 30,
      is_active: true,
      last_exported_at: null,
    };
    const results = {
      flowaccount_contact_rows: [contact],
      v_expense_export_rows: [],
      v_sales_export_rows: [
        { ...SALE, customer_exported: false },
        {
          ...SALE,
          billing_note_id: 'b2',
          document_id: 'b2',
          reference: 'BN-2026-0002',
          vat_percent: 0,
        },
      ],
      v_cash_movements: [
        {
          direction: 'in',
          amount: 10,
          withholding_amount: 0,
          payment_method: 'cash',
          paid_on: '2026-11-30',
          document_number: 'BN-1',
          party_name: 'ก',
        },
      ],
      opening_balance_report: {
        as_of: '2026-11-30',
        receivables: [],
        payables: [],
        stock: [{ value: 1 }],
        stock_visible: true,
      },
      v_billing_notes: [],
      v_ap_aging: [],
      v_expense_category_totals: [],
    };
    const dataService = {
      rpc: async (name) => ({ ok: true, data: results[name] }),
      list: async (name) => ({ ok: true, data: results[name] ?? [] }),
      count: async () => ({ ok: true, data: 0 }),
    };
    const fakeChart = async ({ title }) => ({
      bytes: new Uint8Array([1]),
      width: 10,
      height: 10,
      name: title,
    });
    const result = await buildMonthPackage(dataService, '2026-11', fakeChart);
    expect(result.errors).toEqual([]);
    expect(result.files.map((file) => file.file_kind)).toEqual([
      'contacts',
      'sales',
      'cash_report',
      'opening_balance',
      'dashboard',
    ]);
    expect(result.billingNoteIds).toEqual(['b1']);
    expect(result.manualSales.map((row) => row.reference)).toEqual(['BN-2026-0002']);
    const balance = unzipSync(
      result.files.find((file) => file.file_kind === 'opening_balance').bytes
    );
    expect(strFromU8(balance['xl/workbook.xml'])).not.toContain('สต็อก');
  });
});

describe('การ์ดงานของฉัน — ชุด 15', () => {
  const returns = [
    {
      adjusted_at: null,
      expense_number: 'EXP-2026-0003',
      supplier_name: 'Thai Bio',
      material_code: 'M-0002',
    },
    {
      adjusted_at: '2026-12-01',
      expense_number: 'EXP-2026-0004',
      supplier_name: 'Thai Bio',
      material_code: 'M-0001',
    },
  ];
  it('การเงิน: เตือนปิดเดือน + คืนของรอปรับบิล', () => {
    const tasks = buildExpenseTasks('finance', { returns, periods: [], todayKey: '2026-12-01' });
    expect(tasks.map((task) => task.key)).toEqual([
      'month-close-2026-11',
      'supplier-returns-adjust',
    ]);
    expect(tasks[0].title).toContain('พ.ย. 69');
    expect(tasks[1].title).toContain('1 รายการ');
  });
  it('ปิดแล้ว/ยังไม่รัน SQL ชุด 15 → ไม่เตือน · ผู้จัดการไม่เห็น', () => {
    expect(
      buildExpenseTasks('finance', {
        periods: [{ period_month: '2026-11-01', status: 'closed' }],
        todayKey: '2026-12-01',
      })
    ).toEqual([]);
    expect(buildExpenseTasks('finance', { periods: null, todayKey: '2026-12-01' })).toEqual([]);
    expect(
      buildExpenseTasks('factory_manager', { returns, periods: [], todayKey: '2026-12-01' })
    ).toEqual([]);
  });
});
