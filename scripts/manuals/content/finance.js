/**
 * คู่มือตำแหน่ง "พนักงานบัญชี" — มัดจำ · ใบแจ้งหนี้ · รับเงิน · ค่าใช้จ่าย · จ่าย Supplier · FlowAccount
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import {
  accountingErrors,
  accountingGlossary,
  depositChapter,
  expenseChapter,
  flowAccountChapter,
  invoiceChapter,
  payChapter,
  receiveChapter,
} from './accounting-chapters.js';

export default {
  code: 'finance',
  title: 'พนักงานบัญชี',
  userId: '00000000-0000-0000-0000-00000000000c',
  chapters: [
    overviewChapter({
      summary:
        'พนักงานบัญชีดูแลเงินเข้า-ออกของโรงงานในระบบ: เก็บเงินลูกค้า บันทึกค่าใช้จ่าย และส่งข้อมูลให้ FlowAccount · เห็นตัวเลขการเงิน แต่ **ไม่เห็นสูตร/ชื่อสารจริง**',
      duties: [
        'ออก **ใบแจ้งหนี้มัดจำ** และใบแจ้งหนี้จากใบส่งของ',
        'บันทึก **รับเงิน** → ใบเสร็จ · ทำ **ใบวางบิล** · ตามหนี้ที่เกินกำหนด',
        'บันทึก **ค่าใช้จ่าย** พร้อมรูปบิล → ส่งอนุมัติจ่าย → บันทึกจ่ายเงิน',
        '**ส่งออก FlowAccount** รายเดือน (ผู้ติดต่อ · สินค้า · ขาย · ค่าใช้จ่าย)',
      ],
    }),
    loginChapter(),
    homeChapter(),
    depositChapter,
    invoiceChapter,
    receiveChapter,
    expenseChapter,
    payChapter,
    flowAccountChapter,
  ],
  approvals: [
    [
      'อนุมัติจ่ายค่าใช้จ่าย ไม่เกินวงเงินหัวหน้าบัญชี',
      'พนักงานบัญชี',
      'หัวหน้าบัญชี (หรือผู้บริหาร)',
    ],
    ['อนุมัติจ่ายค่าใช้จ่าย เกินวงเงิน', 'พนักงานบัญชี', 'ผู้บริหาร'],
    ['ปิดเดือน', 'หัวหน้าบัญชี', '— (ผู้บริหารเปิดเดือนกลับได้พร้อมเหตุผล)'],
    ['ใบเสนอราคา (ราคาขาย)', 'วางแผนทำร่าง', 'ผู้บริหาร / หัวหน้าบัญชี'],
  ],
  errors: accountingErrors,
  glossary: accountingGlossary,
};
