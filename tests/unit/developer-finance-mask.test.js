/**
 * เทสต์ชุด 29 (คำตอบ PR #36 ข้อ 1-2): ผู้พัฒนาระบบไม่เห็นยอดเงิน + แถบแจ้งความลับแทนหน้าเปล่า
 * ตรวจ: formatMoney เป็น ••• เมื่อซ่อน · หน้าการเงิน/R&D ขึ้นข้อความ · ผู้ใช้อื่นไม่มีแถบ
 */
import { afterEach, describe, expect, it } from 'vitest';
import {
  FINANCE_SECRET_MESSAGE,
  RD_SECRET_MESSAGE,
  secretNoticeFor,
} from '../../src/shared/api/read-only.js';
import { formatMoney, MASKED_MONEY, setMoneyMasked } from '../../src/shared/utils/thai-format.js';

describe('ยอดเงินเป็น ••• (บัญชีผู้พัฒนาระบบ)', () => {
  afterEach(() => setMoneyMasked(false));

  it('ซ่อนแล้วทุกยอดเป็น ••• · ค่าว่างยังเป็น "-"', () => {
    setMoneyMasked(true);
    expect(formatMoney(34282.8)).toBe(MASKED_MONEY);
    expect(formatMoney(0)).toBe('•••');
    expect(formatMoney(null)).toBe('-');
  });

  it('ไม่ซ่อน = แสดงตัวเลขปกติ', () => {
    expect(formatMoney(34282.8)).toBe('34,282.80');
  });
});

describe('แถบแจ้งความลับ', () => {
  it('หน้าการเงินของผู้พัฒนาระบบ → ข้อความการเงิน', () => {
    for (const path of [
      '/billing',
      '/billing/tab/invoices',
      '/invoices/abc',
      '/receipts/abc/print',
      '/expenses',
      '/accounting/close',
      '/finance/dashboard',
      '/quotations/tab/sent',
      '#/settings/accounting',
    ]) {
      expect(secretNoticeFor(path, true), path).toBe(FINANCE_SECRET_MESSAGE);
    }
  });

  it('หน้า R&D ของผู้พัฒนาระบบ → ข้อความ R&D แทนหน้าเปล่า', () => {
    expect(secretNoticeFor('/rd', true)).toBe(RD_SECRET_MESSAGE);
    expect(secretNoticeFor('/rd/tab/active', true)).toBe(
      'ข้อมูล R&D เป็นความลับ ไม่แสดงสำหรับตำแหน่งนี้'
    );
  });

  it('หน้าอื่น หรือผู้ใช้ทั่วไป → ไม่มีแถบ', () => {
    expect(secretNoticeFor('/stock', true)).toBeNull();
    expect(secretNoticeFor('/reports', true)).toBeNull();
    expect(secretNoticeFor('/rdx', true)).toBeNull();
    expect(secretNoticeFor('/billing', false)).toBeNull();
    expect(secretNoticeFor('/rd', undefined)).toBeNull();
  });
});
