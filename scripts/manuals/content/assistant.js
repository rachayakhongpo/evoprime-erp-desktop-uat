/**
 * คู่มือตำแหน่ง "ผู้ช่วยทั่วไป" — ดูอย่างเดียว: ตารางงาน · ใบสั่งผลิต · สต็อก · ค้นหา/สแกน QR (ไม่เห็นราคา)
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import { button, firstHref } from './helpers.js';

export default {
  code: 'assistant',
  title: 'ผู้ช่วยทั่วไป',
  userId: '00000000-0000-0000-0000-000000000009',
  chapters: [
    overviewChapter({
      summary:
        'ผู้ช่วยทั่วไปช่วยงานได้ทุกฝ่ายตามที่หัวหน้ามอบหมาย · ในระบบ **ดูข้อมูลได้แต่ไม่บันทึก** (ไม่เห็นราคา/ต้นทุน และไม่เห็นชื่อสารจริง) · งานที่ต้องบันทึก ให้หัวหน้าฝ่ายนั้นบันทึก',
      duties: [
        'ดู **ตารางงาน** ว่าวันนี้ห้องไหนทำอะไร',
        'ดู **ใบสั่งผลิต** และสถานะงาน',
        'ดู **สต็อก/Lot** · **ค้นหา** และ **สแกน QR** ป้าย Lot เพื่อหาของ',
      ],
    }),
    loginChapter(),
    homeChapter({ hasDashboard: false }),
    {
      title: 'ดูตารางงาน / ใบสั่งผลิต',
      intro: 'เมนูล่างมี 4 ช่อง: หน้าแรก · ตารางงาน · ใบสั่งผลิต · ตั้งค่า',
      run: async ({ session, step }) => {
        await session.go('#/planning');
        await step('**ตารางงาน**: งานแยกตามวันและห้อง · แตะงานเพื่อดูรายละเอียด', {
          tap: button('3 วัน'),
        });
        await session.go('#/production-orders');
        await step(
          '**ใบสั่งผลิต**: แท็บ ยังไม่ผลิต / กำลังผลิต/แพ็ค / ปิด · แตะใบเพื่อดูกำหนดการ',
          {
            tap: '#app a[href^="#/production-orders/"]',
          }
        );
      },
    },
    {
      title: 'ค้นหาของ: สต็อก + สแกน QR',
      intro: 'หาของในคลังด้วยการค้นหาหรือสแกนป้าย QR บนถุง/ลัง',
      run: async ({ session, step, page }) => {
        await session.go('#/stock');
        await step('หน้าสต็อก (เมนู ใบสั่งผลิต → สต็อก): เลือกประเภท/ห้อง · พิมพ์ Code สาร', {
          tap: 'input[type=search]',
        });
        await step('แตะ **สแกน QR** แล้วส่องกล้องที่ป้าย → เปิดหน้า Lot ทันที', {
          tap: button('สแกน QR'),
        });
        const href = await firstHref(page, '#/stock/lots/');
        if (href) {
          await session.go(href);
          await step('หน้า Lot: อยู่ห้องไหน เหลือเท่าไร รับเข้าเมื่อไร (ดูอย่างเดียว)');
        }
      },
    },
  ],
  approvals: [['ทุกเรื่อง', 'หัวหน้าฝ่ายที่ผู้ช่วยไปช่วย', 'ตามตำแหน่งของหัวหน้าฝ่ายนั้น']],
  errors: [['ไม่เห็นปุ่มบันทึก/แก้ไข', 'ตำแหน่งผู้ช่วยดูได้อย่างเดียว — ให้หัวหน้าฝ่ายบันทึก']],
  glossary: [['ดูอย่างเดียว', 'เปิดหน้าได้แต่ไม่มีปุ่มบันทึก']],
};
