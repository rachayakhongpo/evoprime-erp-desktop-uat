/**
 * เทสต์ชุด 27: ตำแหน่งบัญชี 3 ระดับ + อนุมัติจ่าย (ฝั่งหน้าจอ — ฐานข้อมูลเทสต์ใน tests/db/99zz-*)
 * ตัวอย่างหลัก: วงเงินหัวหน้าบัญชี 50,000 → บิล 3,210 หัวหน้าอนุมัติได้ · บิล 64,200 ผู้บริหารเท่านั้น
 */
import { describe, expect, it } from 'vitest';
import { buildExpenseTasks } from '../../src/app/my-tasks/expense-tasks.js';
import {
  dashboardsFor,
  taskPositionFor,
} from '../../src/modules/dashboard/dashboard-definitions.js';
import {
  canApprovePayment,
  isPaymentRejected,
  needsPaymentApproval,
  paymentApprovalText,
  paymentPurposeText,
} from '../../src/modules/finance/expense-helpers.js';
import { buildDepositHoldTasks } from '../../src/modules/finance/invoice-helpers.js';
import { quotationActions } from '../../src/modules/quotations/quotation-helpers.js';
import { ENTITY_LABELS } from '../../src/modules/search/search-helpers.js';
import { USER_POSITIONS } from '../../src/modules/settings/initial-import/import-template.js';
import { canSeeBilling, canSeeCosts } from '../../src/shared/constants/formula-visibility.js';
import { POSITION_NAMES_TH, POSITIONS } from '../../src/shared/constants/positions.js';
import { canWrite } from '../../src/shared/constants/write-permissions.js';

const STAFF = 'finance';
const CHIEF = 'chief_accountant';
const EXECUTIVE = 'executive';
const CHIEF_ID = 'chief-1';

const bill = (overrides = {}) => ({
  id: 'e1',
  document_number: 'EXP-2026-0010',
  supplier_name: 'ขนส่งตัวอย่าง',
  status: 'approved',
  source: 'manual',
  created_by: 'staff-1',
  net_payable: 3210,
  outstanding_amount: 3210,
  total_amount: 3210,
  due_date: '2026-12-10',
  days_until_due: 7,
  payable_state: 'due_soon',
  payment_approved_at: null,
  payment_approval_level: 'chief_accountant',
  payment_rejected_at: null,
  description: null,
  category_names: 'ค่าขนส่ง',
  ...overrides,
});

describe('ตำแหน่งบัญชี 3 ระดับ', () => {
  it('ชื่อตำแหน่ง: finance = พนักงานบัญชี · chief_accountant = หัวหน้าบัญชี', () => {
    expect(POSITIONS.CHIEF_ACCOUNTANT).toBe('chief_accountant');
    expect(POSITION_NAMES_TH.finance).toBe('พนักงานบัญชี');
    expect(POSITION_NAMES_TH.chief_accountant).toBe('หัวหน้าบัญชี');
  });

  it('พนักงานบัญชี: บันทึก/ออกเอกสาร/ส่งออก · ไม่อนุมัติจ่าย ไม่ปิดเดือน ไม่แก้ตั้งค่า', () => {
    for (const resource of ['billing', 'accounting_export', 'expenses_record', 'customers'])
      expect(canWrite(STAFF, resource), resource).toBe(true);
    for (const resource of [
      'payment_approval',
      'month_close',
      'accounting_settings',
      'quotations',
      'quotations_manage',
    ])
      expect(canWrite(STAFF, resource), resource).toBe(false);
    // ใบเสนอราคา: เปิดดูได้อย่างเดียว (ไม่มีปุ่มแก้/ส่ง/คัดลอก)
    expect(canWrite(STAFF, 'quotations_view')).toBe(true);
    expect(
      quotationActions(
        { status: 'draft' },
        { isExecutive: false, canManage: false, canDraft: false }
      )
    ).toMatchObject({ edit: false, send: false, cancel: false, copy: false, print: true });
  });

  it('หัวหน้าบัญชี: ทุกอย่างของพนักงานบัญชี + อนุมัติจ่าย ปิดเดือน ตั้งค่าบัญชี · ไม่เห็นต้นทุน', () => {
    for (const resource of [
      'billing',
      'accounting_export',
      'expenses_record',
      'quotations_manage',
      'payment_approval',
      'month_close',
      'accounting_settings',
    ])
      expect(canWrite(CHIEF, resource), resource).toBe(true);
    expect(canSeeBilling(CHIEF)).toBe(true);
    expect(canSeeCosts(CHIEF)).toBe(false);
  });

  it('ผู้บริหารทำได้ทุกขั้น', () => {
    for (const resource of ['payment_approval', 'month_close', 'accounting_settings'])
      expect(canWrite(EXECUTIVE, resource)).toBe(true);
  });

  it('Dashboard: หัวหน้าบัญชีใช้แท็บการเงิน + งานค้างของตัวเอง', () => {
    expect(dashboardsFor(CHIEF)).toEqual(['finance']);
    expect(taskPositionFor('finance', CHIEF)).toBe(CHIEF);
    expect(taskPositionFor('finance', EXECUTIVE)).toBe('finance');
  });

  it('นำเข้าผู้ใช้: ชื่อใหม่ + ชื่อเดิม "การเงิน/บัญชี" ยังรับได้', () => {
    expect(USER_POSITIONS['พนักงานบัญชี']).toBe('finance');
    expect(USER_POSITIONS['หัวหน้าบัญชี']).toBe('chief_accountant');
    expect(USER_POSITIONS['การเงิน/บัญชี']).toBe('finance');
  });

  it('หัวหน้าบัญชีเห็นการ์ดออกใบแจ้งหนี้มัดจำ', () => {
    const tasks = buildDepositHoldTasks(CHIEF, [
      { customer_po_id: 'p1', customer_po_number: 'CPO-1', deposit_state: 'not_invoiced' },
    ]);
    expect(tasks.map((task) => task.key)).toEqual(['deposit-hold', 'deposit-invoice']);
  });

  it('ค้นหากลางมีกลุ่มใบแจ้งหนี้/ใบเสร็จ', () => {
    expect(ENTITY_LABELS.invoice).toBe('ใบแจ้งหนี้');
    expect(ENTITY_LABELS.receipt).toBe('ใบเสร็จรับเงิน');
  });
});

describe('อนุมัติจ่าย', () => {
  it('รออนุมัติจ่าย = ค้างจ่าย/จ่ายบางส่วน ที่ยังไม่มีผู้อนุมัติ', () => {
    expect(needsPaymentApproval(bill())).toBe(true);
    expect(needsPaymentApproval(bill({ status: 'partially_paid' }))).toBe(true);
    expect(needsPaymentApproval(bill({ payment_approved_at: '2026-12-03T07:00:00Z' }))).toBe(false);
    expect(needsPaymentApproval(bill({ status: 'pending_approval' }))).toBe(false);
    // ยังไม่ได้รัน SQL ชุด 27 (ไม่มีคอลัมน์) → ไม่ถือว่ารอ
    expect(needsPaymentApproval(bill({ payment_approved_at: undefined }))).toBe(false);
  });

  it('ใครอนุมัติได้: ผู้บริหารทุกบิล · หัวหน้าบัญชีในวงเงินและไม่ใช่บิลตัวเอง · พนักงานบัญชีไม่ได้', () => {
    expect(canApprovePayment(EXECUTIVE, bill({ payment_approval_level: 'executive' }))).toBe(true);
    expect(canApprovePayment(CHIEF, bill(), CHIEF_ID)).toBe(true);
    expect(canApprovePayment(CHIEF, bill({ payment_approval_level: 'executive' }), CHIEF_ID)).toBe(
      false
    );
    expect(canApprovePayment(CHIEF, bill({ created_by: CHIEF_ID }), CHIEF_ID)).toBe(false);
    // บิลซื้ออัตโนมัติจาก PO ไม่นับว่า "บันทึกเอง"
    expect(
      canApprovePayment(CHIEF, bill({ created_by: CHIEF_ID, source: 'purchase_order' }), CHIEF_ID)
    ).toBe(true);
    expect(canApprovePayment(STAFF, bill(), 'staff-2')).toBe(false);
  });

  it('ไม่อนุมัติจ่าย: ไม่นับเป็นรอ · แสดงผู้ตัดสิน + เหตุผล', () => {
    const rejected = bill({
      payment_rejected_at: 'T',
      payment_rejected_by_name: 'สมศรี',
      payment_rejection_reason: 'ยอดไม่ตรงใบกำกับ',
    });
    expect(needsPaymentApproval(rejected)).toBe(false);
    expect(isPaymentRejected(rejected)).toBe(true);
    expect(isPaymentRejected(bill())).toBe(false);
    expect(paymentApprovalText(rejected, (value) => `เวลา ${value}`)).toBe(
      'ไม่อนุมัติจ่ายโดย สมศรี เวลา T · เหตุผล: ยอดไม่ตรงใบกำกับ'
    );
  });

  it('จ่ายค่าอะไร: คำอธิบายบิลก่อน · ไม่มีใช้ชื่อหมวด', () => {
    expect(paymentPurposeText(bill())).toBe('ค่าขนส่ง');
    expect(paymentPurposeText(bill({ description: 'ค่าขนส่งสาร ธ.ค.' }))).toBe('ค่าขนส่งสาร ธ.ค.');
    expect(paymentPurposeText(bill({ category_names: null }))).toBe('ไม่ระบุรายการ');
  });

  it('ข้อความสถานะ', () => {
    expect(paymentApprovalText(bill(), String)).toBe(
      'รออนุมัติจ่าย — หัวหน้าบัญชีหรือผู้บริหารอนุมัติ'
    );
    expect(paymentApprovalText(bill({ payment_approval_level: 'executive' }), String)).toContain(
      'ผู้บริหารอนุมัติเท่านั้น'
    );
    expect(
      paymentApprovalText(
        bill({
          payment_approved_at: 'T',
          payment_approved_by_name: 'สมศรี',
          payment_approval_device: 'มือถือ',
        }),
        (value) => `เวลา ${value}`
      )
    ).toBe('อนุมัติจ่ายโดย สมศรี เวลา T · มือถือ');
    expect(paymentApprovalText(bill({ status: 'paid', payment_approved_at: null }), String)).toBe(
      null
    );
  });
});

describe('การ์ดงานของฉัน — รออนุมัติจ่าย', () => {
  const expenses = [
    bill(),
    bill({
      id: 'e2',
      document_number: 'EXP-2026-0011',
      net_payable: 64200,
      payment_approval_level: 'executive',
    }),
    bill({ id: 'e3', document_number: 'EXP-2026-0012', created_by: CHIEF_ID }),
    bill({ id: 'e4', document_number: 'EXP-2026-0013', payment_approved_at: 'T' }),
  ];
  const keys = (position, profileId) =>
    buildExpenseTasks(position, { expenses, profileId }).map((task) => task.key);

  it('หัวหน้าบัญชี: การ์ดอนุมัติจ่ายเฉพาะในวงเงินและไม่ใช่บิลตัวเอง', () => {
    const result = keys(CHIEF, CHIEF_ID);
    expect(result.filter((key) => key.startsWith('expense-pay-approve'))).toEqual([
      'expense-pay-approve-e1',
    ]);
    // บิลที่มีการ์ดอนุมัติแล้ว ไม่ขึ้นการ์ดครบกำหนดซ้ำ · บิลอื่นยังขึ้นครบกำหนด
    expect(result).not.toContain('expense-due-e1');
    expect(result).toContain('expense-due-e2');
    expect(result).toContain('expense-due-e4');
  });

  it('การ์ดบอก ใคร/อะไร/เท่าไร/ครบเมื่อไร + ปุ่มอนุมัติ/ไม่อนุมัติบนการ์ด', () => {
    const card = buildExpenseTasks(CHIEF, { expenses, profileId: CHIEF_ID }).find(
      (task) => task.key === 'expense-pay-approve-e1'
    );
    expect(card.title).toBe('จ่าย ขนส่งตัวอย่าง 3,210.00 บาท');
    expect(card.description).toContain('ค่าขนส่ง');
    expect(card.description).toContain('ครบกำหนด');
    expect(card.description).toContain('EXP-2026-0010');
    expect(card.actions.map((action) => action.type)).toEqual([
      'approve-payment',
      'reject-payment',
      'link',
    ]);
  });

  it('ไม่อนุมัติจ่าย → การ์ด "แก้แล้วส่งใหม่" ให้คนในบัญชี (ไม่ขึ้นการ์ดครบกำหนด/อนุมัติซ้ำ)', () => {
    const rejected = [
      bill({
        id: 'r1',
        payment_rejected_at: 'T',
        payment_rejection_reason: 'ยอดไม่ตรง',
        payment_rejected_by_name: 'สมศรี',
      }),
    ];
    const staffKeys = buildExpenseTasks(STAFF, { expenses: rejected, profileId: 'staff-1' }).map(
      (task) => task.key
    );
    expect(staffKeys).toEqual(['expense-pay-rejected-r1']);
    const chiefKeys = buildExpenseTasks(CHIEF, { expenses: rejected, profileId: CHIEF_ID }).map(
      (task) => task.key
    );
    expect(chiefKeys).toEqual(['expense-pay-rejected-r1']);
  });

  it('ผู้บริหาร: การ์ดอนุมัติจ่ายทุกบิลที่รอ (รวมเกินวงเงิน)', () => {
    expect(
      keys(EXECUTIVE, 'exec-1').filter((key) => key.startsWith('expense-pay-approve'))
    ).toEqual(['expense-pay-approve-e1', 'expense-pay-approve-e2', 'expense-pay-approve-e3']);
  });

  it('พนักงานบัญชี: ไม่มีการ์ดอนุมัติ · บิลที่รอ = "ดูสถานะ" แทน "บันทึกจ่าย"', () => {
    const tasks = buildExpenseTasks(STAFF, { expenses, profileId: 'staff-1' });
    expect(tasks.some((task) => task.key.startsWith('expense-pay-approve'))).toBe(false);
    const waiting = tasks.find((task) => task.key === 'expense-due-e1');
    expect(waiting.actionText).toBe('ดูสถานะ →');
    expect(waiting.description).toContain('รออนุมัติจ่าย');
    expect(tasks.find((task) => task.key === 'expense-due-e4').actionText).toBe('บันทึกจ่าย →');
  });

  it('เตือนปิดเดือน: หัวหน้าบัญชีกดปิด · พนักงานบัญชีเตรียมไฟล์', () => {
    const options = { expenses: [], periods: [], todayKey: '2026-12-03' };
    const chiefCard = buildExpenseTasks(CHIEF, options).find((task) =>
      task.key.startsWith('month-close')
    );
    const staffCard = buildExpenseTasks(STAFF, options).find((task) =>
      task.key.startsWith('month-close')
    );
    expect(chiefCard.actionText).toBe('ปิดเดือน →');
    expect(staffCard.title).toContain('หัวหน้าบัญชีกดปิด');
    expect(staffCard.actionText).toBe('ตรวจกติกา →');
  });
});
