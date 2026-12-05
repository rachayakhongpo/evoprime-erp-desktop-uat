/**
 * คู่มือตำแหน่ง "หัวหน้าบัญชี" — งานพนักงานบัญชีทั้งหมด + อนุมัติจ่าย · ใบเสนอราคา · ปิดเดือน · ตั้งค่าบัญชี · Dashboard การเงิน
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import { button, field, firstHref, link } from './helpers.js';
import {
  accountingErrors,
  accountingGlossary,
  depositChapter,
  expenseChapter,
  flowAccountChapter,
  invoiceChapter,
  receiveChapter,
} from './accounting-chapters.js';

export const approvePaymentChapter = {
  title: 'อนุมัติจ่าย / ไม่อนุมัติ (จากการ์ด)',
  intro:
    'ค่าใช้จ่ายที่รออนุมัติขึ้นเป็นการ์ดพร้อมปุ่มในตัว · หัวหน้าบัญชีอนุมัติได้ไม่เกินวงเงินที่ตั้งไว้ เกินกว่านั้นผู้บริหารอนุมัติ',
  run: async ({ session, step }) => {
    await session.go('#/tasks');
    await step('การ์ด **รออนุมัติจ่าย**: แตะ **ดูบิล/รูป** เพื่อตรวจบิลก่อน', {
      tap: link('#/expenses/'),
    });
    await step(
      'ถูกต้องแตะ **อนุมัติจ่าย** (บันทึกชื่อ เวลา อุปกรณ์) · ไม่ถูกต้องแตะ **ไม่อนุมัติ** แล้วพิมพ์เหตุผล — พนักงานบัญชีได้แจ้งเตือนให้แก้',
      {
        tap: button('อนุมัติจ่าย'),
        click: true,
      }
    );
  },
};

export const quotationChapter = {
  title: 'ใบเสนอราคา (QT) → PO ลูกค้า',
  intro:
    'ฝ่ายวางแผนทำร่าง (สินค้า จำนวน) → หัวหน้าบัญชี/ผู้บริหาร **ใส่ราคาและส่ง** → ลูกค้ายืนยัน → แปลงเป็น PO ลูกค้า',
  run: async ({ session, step, page }) => {
    await session.go('#/tasks');
    const href = await firstHref(page, '#/quotations/');
    await step('การ์ด **ใบเสนอราคารอใส่ราคา**', { tap: link('#/quotations/') });
    if (!href) return;
    await session.go(href);
    await step(
      'แตะ **แก้ไข** ใส่ราคาต่อหน่วย (เห็นต้นทุนสูตรประกอบ) · แล้วแตะ **ส่งใบเสนอราคา** · **พิมพ์ A4** ส่งลูกค้า',
      {
        tap: button('ส่งใบเสนอราคา'),
      }
    );
    await session.go('#/quotations');
    await step(
      'หน้ารวม **ใบเสนอราคา**: ลูกค้ายืนยันแล้วเปิดใบ → **แปลงเป็น PO ลูกค้า** (ฝ่ายวางแผนได้การ์ดสร้างใบสั่งผลิต)'
    );
  },
};

export const monthCloseChapter = {
  title: 'ปิดเดือน + ไฟล์ FlowAccount ทั้งชุด',
  intro:
    'ต้นเดือนถัดไป หลังตรวจเอกสารครบ: ปิดเดือน = ล็อกเอกสารเดือนนั้น + เตรียมไฟล์ส่ง FlowAccount ครบชุด',
  run: async ({ session, step }) => {
    await session.go('#/accounting/close');
    await step('**บัญชี → ปิดเดือน**: เลือกเดือน (🔒 = ปิดแล้ว)', {
      tap: '#app button:has-text("🔒")',
    });
    await step(
      'ตรวจไฟล์ชุดเดือนนั้น (**ดูไฟล์**) แล้วแตะ **ปิดเดือน … และเตรียมไฟล์ FlowAccount**',
      {
        tap: button('ปิดเดือน'),
        tip: 'ปิดแล้วทุกคนแก้เอกสารเดือนนั้นไม่ได้ · ต้องแก้จริง ผู้บริหารเปิดเดือนกลับได้พร้อมเหตุผล (มีประวัติ)',
      }
    );
  },
};

export const financeDashboardChapter = {
  title: 'Dashboard การเงิน + รายงาน',
  viewport: 'tablet',
  intro:
    'ภาพรวมการเงินดูบนแท็บเล็ต/คอมพิวเตอร์: ยอดขาย ลูกหนี้ เจ้าหนี้ ค่าใช้จ่าย และกำไรขั้นต้นต่อ SKU',
  run: async ({ session, step }) => {
    await session.go('#/finance/dashboard');
    await step(
      '**Dashboard การเงิน**: เลือกช่วง 1/3/6/12 เดือน · ส่งออก **Excel** หรือ **PDF/พิมพ์**',
      { tap: button('3 เดือน') }
    );
    await session.go('#/finance/reports');
    await step('**รายงานรับ-จ่าย / ยอดยกมา**: รายงานเงินเข้า-ออกตามช่วงวันที่');
  },
};

export const accountingSettingsChapter = {
  title: 'ตั้งค่าบัญชี',
  intro: 'ค่าที่หัวหน้าบัญชี/ผู้บริหารตั้งได้ — มีผลกับการอนุมัติและการเตือนทั้งระบบ',
  run: async ({ session, step }) => {
    await session.go('#/settings/accounting');
    await step(
      '**วงเงินค่าใช้จ่ายที่ต้องอนุมัติ** · **วงเงินหัวหน้าบัญชีอนุมัติจ่ายต่อใบ** (เกินนี้ผู้บริหารอนุมัติ)',
      { tap: field('วงเงินค่าใช้จ่าย') }
    );
    await step(
      'ชื่อช่องทางรับเงินใน FlowAccount · **เตือนมัดจำยังไม่เข้า** · **ล็อกเริ่มผลิตจนกว่ามัดจำเข้า** → **บันทึก**',
      { tap: button('บันทึก') }
    );
  },
};

export default {
  code: 'chief_accountant',
  title: 'หัวหน้าบัญชี',
  userId: '00000000-0000-0000-0000-00000000000d',
  chapters: [
    overviewChapter({
      summary:
        'หัวหน้าบัญชีทำงานบัญชีได้ทุกอย่างเหมือนพนักงานบัญชี และเพิ่ม: **อนุมัติจ่าย** (ไม่เกินวงเงิน) · ใส่ราคา/ส่ง **ใบเสนอราคา** · **ปิดเดือน** · ตั้งค่าบัญชี · ไม่เห็นสูตร/ชื่อสารจริง',
      duties: [
        '**อนุมัติจ่าย / ไม่อนุมัติ** ค่าใช้จ่ายไม่เกินวงเงินหัวหน้าบัญชี (จากการ์ดได้เลย)',
        '**ใบเสนอราคา**: ใส่ราคา ส่งลูกค้า แปลงเป็น PO ลูกค้า',
        '**ปิดเดือน** และเตรียมไฟล์ FlowAccount ทั้งชุด',
        'ดู **Dashboard การเงิน** และรายงาน · ตั้งค่าวงเงิน/การเตือนมัดจำ',
        'งานพนักงานบัญชีทั้งหมด (ใบแจ้งหนี้ รับเงิน ค่าใช้จ่าย FlowAccount)',
      ],
    }),
    loginChapter(),
    homeChapter(),
    approvePaymentChapter,
    quotationChapter,
    depositChapter,
    invoiceChapter,
    receiveChapter,
    expenseChapter,
    flowAccountChapter,
    monthCloseChapter,
    financeDashboardChapter,
    accountingSettingsChapter,
  ],
  approvals: [
    ['อนุมัติจ่ายค่าใช้จ่าย ไม่เกินวงเงินหัวหน้าบัญชี', 'พนักงานบัญชี', 'หัวหน้าบัญชี (คุณ)'],
    ['อนุมัติจ่ายค่าใช้จ่าย เกินวงเงิน', 'พนักงานบัญชี', 'ผู้บริหาร'],
    ['ใบเสนอราคา', 'วางแผนทำร่าง', 'หัวหน้าบัญชี / ผู้บริหาร ใส่ราคาและส่ง'],
    ['เปิดเดือนที่ปิดแล้ว', 'หัวหน้าบัญชีขอ', 'ผู้บริหาร'],
  ],
  errors: [
    ...accountingErrors,
    ['ไม่เห็นปุ่ม "อนุมัติจ่าย" ในการ์ด', 'ยอดเกินวงเงินหัวหน้าบัญชี → ผู้บริหารเป็นผู้อนุมัติ'],
    ['ปิดเดือนไม่ได้', 'ยังมีเอกสารค้าง (เช่น ค่าใช้จ่ายรออนุมัติ) — ระบบแสดงรายการให้จัดการก่อน'],
  ],
  glossary: [
    ...accountingGlossary,
    ['QT (ใบเสนอราคา)', 'เอกสารเสนอราคาให้ลูกค้า ก่อนเป็น PO ลูกค้า'],
    ['วงเงินอนุมัติ', 'ยอดต่อใบที่หัวหน้าบัญชีอนุมัติได้เอง'],
  ],
};
