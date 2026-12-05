/** เทสต์ชุด 14 ค่าใช้จ่าย/เจ้าหนี้: ยอดตัวอย่าง · ตรวจบรรทัด · ไฟล์ค่าใช้จ่าย FlowAccount · การ์ดงานของฉัน */
import { readFileSync } from 'node:fs';
import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import {
  computeExpenseTotals,
  INCOME_TYPES,
  monthRange,
  needsIncomeDescription,
  validateExpenseLine,
} from '../../src/modules/finance/expense-helpers.js';
import {
  buildExpenseWorkbook,
  EXPENSE_COLUMNS,
  expenseCells,
  flowaccountDate,
  percentText,
  validateExpenseRows,
} from '../../src/modules/accounting/flowaccount-expenses.js';
import { buildExpenseTasks } from '../../src/app/my-tasks/expense-tasks.js';

const ROW = {
  expense_id: 'e1',
  expense_date: '2026-11-20',
  credit_days: 30,
  due_date: '2026-12-20',
  reference: 'EXP-2026-0001',
  line_number: 1,
  line_description: 'ค่าขนส่ง',
  account_label: '52031 / ค่าขนส่ง',
  quantity: 1,
  unit: 'เที่ยว',
  unit_price: 1000,
  discount: 0,
  vat_type: '7%',
  supplier_label: 'SP-0001 / บริษัท ขนส่ง จำกัด',
  tax_id: '0105558096348',
  branch_code: '00000',
  supplier_exported: true,
  withholding_form: 'ภงด 53',
  income_type: INCOME_TYPES[12],
  withholding_rate: 1,
};

describe('ยอดค่าใช้จ่าย (สูตรเดียวกับ save_expense_lines)', () => {
  it('ขนส่ง 1,000 VAT 7% หัก 1% → 1,070 / หัก 10 / จ่ายจริง 1,060', () => {
    expect(
      computeExpenseTotals([{ quantity: 1, unit_price: 1000, vat_type: '7%', withholding_rate: 1 }])
    ).toEqual({ subtotal: 1000, vat: 70, total: 1070, withholding: 10, net: 1060 });
  });
  it('หลายบรรทัด + ส่วนลด + ยกเว้นภาษี', () => {
    const totals = computeExpenseTotals([
      { quantity: 2, unit_price: 24250, discount: 0, vat_type: '7%' },
      { quantity: 3, unit_price: 100, discount: 50, vat_type: 'ยกเว้นภาษี' },
    ]);
    expect(totals).toEqual({
      subtotal: 48750,
      vat: 3395,
      total: 52145,
      withholding: 0,
      net: 52145,
    });
  });
});

describe('ตรวจบรรทัดก่อนบันทึก', () => {
  const ok = {
    category_id: 'c',
    description: 'ค่าไฟ',
    quantity: 1,
    unit_price: 100,
    unit: 'เดือน',
  };
  it('บรรทัดถูก → null', () => expect(validateExpenseLine(ok, 0)).toBeNull());
  it.each([
    [{ category_id: '' }, 'เลือกหมวด'],
    [{ description: ' ' }, 'รายละเอียด'],
    [{ unit: 'กิโลกรัมกิโลกรัม' }, '10 ตัวอักษร'],
    [{ discount: 200 }, 'ส่วนลด'],
    [{ withholding_form: 'ภงด 3' }, 'ต้องครบ'],
    [{ withholding_form: 'ภงด 3', income_type: INCOME_TYPES[13], withholding_rate: 3 }, 'คำอธิบาย'],
  ])('%o → %s', (patch, text) => {
    expect(validateExpenseLine({ ...ok, ...patch }, 1)).toContain(text);
  });
  it('ประเภทเงินได้ที่ต้องมีคำอธิบาย: ข้อ 6 · 4(ข)(1.3) · 4(ข)(2.5)', () => {
    expect(
      INCOME_TYPES.filter(needsIncomeDescription).map((text) =>
        text.split(' ').slice(0, 2).join(' ')
      )
    ).toEqual(['4. (ข)(1.3)', '4. (ข)(2.5)', '6. อื่นๆ']);
  });
  it('ประเภทเงินได้ตรงกับฟังก์ชัน flowaccount_income_types() ใน migration', () => {
    const sql = readFileSync(
      new URL('../../supabase/migrations/202612081000_expenses_payables.sql', import.meta.url),
      'utf8'
    );
    for (const text of INCOME_TYPES) expect(sql).toContain(`'${text}'`);
  });
  it('ช่วงเดือน', () => {
    expect(monthRange('2026-02')).toEqual({ start: '2026-02-01', end: '2026-02-28' });
    expect(monthRange('2028-02').end).toBe('2028-02-29');
    expect(monthRange('2026-12').end).toBe('2026-12-31');
  });
});

describe('ไฟล์ค่าใช้จ่าย FlowAccount', () => {
  it('26 คอลัมน์ · วันที่ dd/mm/yyyy · อัตราเป็นข้อความ', () => {
    expect(EXPENSE_COLUMNS).toHaveLength(26);
    expect(flowaccountDate('2026-06-01')).toBe('01/06/2026');
    expect(percentText(0.75)).toBe('0.75%');
    expect(percentText(null)).toBe('');
    const cells = expenseCells(ROW);
    expect(cells).toHaveLength(26);
    expect(cells.slice(0, 4)).toEqual(['20/11/2026', 30, '20/12/2026', 'EXP-2026-0001']);
    expect(cells[13]).toBe('SP-0001 / บริษัท ขนส่ง จำกัด');
    expect(cells[23]).toBe('1%');
  });
  it('แถวถูก → ไม่มีข้อผิด', () => expect(validateExpenseRows([ROW])).toEqual([]));
  it.each([
    [{ supplier_exported: false }, 'ส่งออกผู้ติดต่อก่อน'],
    [{ account_label: '52031' }, 'ผังบัญชี'],
    [{ withholding_rate: null }, 'ต้องครบ'],
    [{ branch_code: '0' }, 'รหัสสาขา'],
    [{ paid_on: '2026-11-21', payment_channel: '' }, 'วิธีชำระ'],
    [{ discount: 5000 }, 'ส่วนลด'],
  ])('%o → %s', (patch, text) => {
    const errors = validateExpenseRows([{ ...ROW, ...patch }]);
    expect(errors[0]).toMatchObject({ rowNumber: 4 });
    expect(errors.map((error) => error.message).join()).toContain(text);
  });
  it('เอกสารเดียวกันต้องมีหมายเหตุ/ผู้จำหน่ายเหมือนกันทุกแถว', () => {
    const errors = validateExpenseRows([ROW, { ...ROW, line_number: 2, notes: 'ต่าง' }]);
    expect(errors).toHaveLength(1);
    expect(errors[0].rowNumber).toBe(5);
  });
  it('เลขอ้างอิงเดียวเกิน 300 แถว', () => {
    const rows = Array.from({ length: 301 }, (_, index) => ({ ...ROW, line_number: index + 1 }));
    expect(validateExpenseRows(rows).at(-1).message).toContain('เกิน 300');
  });
  it('ชีต "เทมเพลตนำเข้า" · หัวคอลัมน์แถว 3 · ข้อมูลแถว 4 · รวมเซลล์ตามแม่แบบ', () => {
    const files = unzipSync(buildExpenseWorkbook([ROW]));
    expect(strFromU8(files['xl/workbook.xml'])).toContain('name="เทมเพลตนำเข้า"');
    const sheet = strFromU8(files['xl/worksheets/sheet1.xml']);
    expect(sheet).toContain(
      '<c r="A3" t="inlineStr" s="1"><is><t xml:space="preserve">วันที่เอกสาร*'
    );
    expect(sheet).toContain('<c r="A4" t="inlineStr"><is><t xml:space="preserve">20/11/2026');
    expect(sheet).toContain('<mergeCell ref="U1:X1"/>');
  });
});

describe('การ์ดงานของฉัน — ค่าใช้จ่าย', () => {
  const expenses = [
    {
      id: 'a',
      status: 'pending_approval',
      payable_state: 'pending_approval',
      created_by: 'u1',
      document_number: 'EXP-1',
      supplier_name: 'ก',
      total_amount: 51895,
    },
    {
      id: 'b',
      status: 'pending_approval',
      payable_state: 'pending_approval',
      created_by: 'me',
      document_number: 'EXP-2',
      supplier_name: 'ข',
      total_amount: 9000,
    },
    {
      id: 'c',
      status: 'approved',
      payable_state: 'overdue',
      outstanding_amount: 1060,
      due_date: '2026-11-01',
      days_until_due: -10,
      document_number: 'EXP-3',
      supplier_name: 'ค',
    },
    {
      id: 'd',
      status: 'partially_paid',
      payable_state: 'due_soon',
      outstanding_amount: 500,
      due_date: '2026-12-05',
      days_until_due: 3,
      document_number: 'GR-1',
      supplier_name: 'ง',
    },
    {
      id: 'e',
      status: 'approved',
      payable_state: 'open',
      outstanding_amount: 2000,
      due_date: '2027-01-30',
      days_until_due: 59,
      document_number: 'EXP-4',
      supplier_name: 'จ',
    },
  ];
  it('ผู้จัดการโรงงาน: อนุมัติเฉพาะของคนอื่น · ไม่เห็นการ์ดค้างจ่าย', () => {
    const keys = buildExpenseTasks('factory_manager', { expenses, profileId: 'me' }).map(
      (task) => task.key
    );
    expect(keys).toEqual(['expense-approve-a']);
  });
  it('การเงิน: ค้างจ่ายรวม + เกินกำหนด + ครบใน 7 วัน · ไม่มีการ์ดอนุมัติ', () => {
    const tasks = buildExpenseTasks('finance', { expenses, profileId: 'x' });
    expect(tasks.map((task) => task.key)).toEqual([
      'expense-outstanding',
      'expense-due-c',
      'expense-due-d',
    ]);
    expect(tasks[1].chip.tone).toBe('red');
    expect(tasks[0].title).toContain('2,000');
  });
  it('ผู้บริหาร: ทั้งอนุมัติและค้างจ่าย · ตำแหน่งอื่นไม่มี', () => {
    expect(buildExpenseTasks('executive', { expenses, profileId: 'x' })).toHaveLength(5);
    expect(buildExpenseTasks('packing', { expenses, profileId: 'x' })).toEqual([]);
  });
});
