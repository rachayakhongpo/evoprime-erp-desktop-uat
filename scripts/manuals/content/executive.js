/**
 * คู่มือตำแหน่ง "ผู้บริหาร" — อนุมัติทั้งหมด + ตั้งค่าระบบ · ผู้ใช้/ตำแหน่ง · สลับมุมมอง · ปิดเดือน/FlowAccount · Google Drive · audit · รายงาน
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import { button, field, firstHref, link } from './helpers.js';
import {
  approvePaymentChapter,
  financeDashboardChapter,
  monthCloseChapter,
  quotationChapter,
} from './chief_accountant.js';
import { flowAccountChapter } from './accounting-chapters.js';

export default {
  code: 'executive',
  title: 'ผู้บริหาร',
  userId: '00000000-0000-0000-0000-000000000001',
  chapters: [
    overviewChapter({
      summary:
        'ผู้บริหารเห็นทุกอย่างในระบบ (รวมชื่อสารจริง % สูตร ราคา ต้นทุน) และเป็นผู้ตั้งค่าระบบ ผู้ใช้ และผู้อนุมัติเรื่องสำคัญ · ทุกการกระทำของผู้บริหารถูกบันทึกใน audit เช่นเดียวกับทุกคน',
      duties: [
        '**อนุมัติ**: ใบสั่งซื้อ · จ่ายเงินเกินวงเงิน · เปิดใช้ BOM · ใบเสนอราคา · เปิดเดือนกลับ',
        '**ผู้ใช้และตำแหน่ง**: เชิญพนักงาน กำหนดตำแหน่ง ปิดบัญชีคนลาออก',
        '**สลับมุมมอง** ดูหน้าจอแบบตำแหน่งอื่น (ตรวจว่าเห็นอะไร)',
        '**ตั้งค่าระบบ**: ข้อมูลบริษัท คลัง QC บัญชี แจ้งเตือน LINE',
        '**ปิดเดือน / FlowAccount** · **Google Drive** เก็บถาวร · **audit** · **รายงาน/Dashboard**',
      ],
    }),
    loginChapter(),
    homeChapter(),
    {
      title: 'Dashboard ภาพรวมโรงงาน',
      viewport: 'tablet',
      intro: 'ภาพรวมทุกฝ่ายในหน้าเดียว · แนะนำดูบนแท็บเล็ต/คอมพิวเตอร์',
      run: async ({ session, step }) => {
        await session.go('#/dashboard');
        await step(
          '**Dashboard ฝ่าย**: เลือกฝ่ายจากแถบด้านบน (ภาพรวม · วางแผน · จัดซื้อ · คลัง · QC · ผลิต · แพ็ค · การเงิน · R&D)',
          {
            tap: link('#/dashboard/production/'),
          }
        );
        await step(
          'เลือกช่วง **วันนี้ / 7 วัน / เดือนนี้ / กำหนดเอง** · แตะตัวเลขเพื่อเปิดรายงาน · ส่งออก **Excel** / **พิมพ์ A4**',
          {
            tap: button('เดือนนี้'),
          }
        );
      },
    },
    {
      title: 'อนุมัติใบสั่งซื้อ / เปิดใช้ BOM',
      intro: 'งานรออนุมัติทุกเรื่องขึ้นเป็นการ์ดใน "งานของฉัน" และส่ง LINE กลุ่มผู้บริหาร',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const po = await firstHref(page, '#/purchasing/orders/');
        await step('การ์ด **PO รออนุมัติ / นัดของเข้า** (จากฝ่ายจัดซื้อ) → แตะเพื่อเปิด', {
          tap: po ? link('#/purchasing/orders/') : null,
        });
        if (po) {
          await session.go(po);
          await step(
            'ตรวจ Supplier รายการ ราคา (เห็นชื่อสารจริง) แล้วแตะ **อนุมัติ** หรือ **ไม่อนุมัติ** พร้อมเหตุผล',
            {
              tap: '#app button:has-text("อนุมัติ"), #app button:has-text("นัดวันของเข้า")',
            }
          );
        }
        await session.go('#/tasks');
        const bom = await firstHref(page, '#/settings/boms/');
        await step('การ์ด **BOM ร่างรอเปิดใช้** (จาก R&D)', { tap: link('#/settings/boms/') });
        if (bom) {
          await session.go(bom);
          await step(
            'ตรวจสูตร (ชื่อจริง + Code · ปริมาณ · บรรจุภัณฑ์ · ต้นทุน) · แตะ **แก้สูตร** เพื่อปรับและ **เปิดใช้** — ฝ่ายวางแผนสร้างใบสั่งผลิตได้ทันที',
            {
              tap: '#app a[href$="/formula"]',
            }
          );
        }
      },
    },
    approvePaymentChapter,
    quotationChapter,
    {
      title: 'ผู้ใช้และตำแหน่ง',
      intro:
        'พนักงานใหม่: เชิญด้วยอีเมล → พนักงานตั้งรหัสผ่านเอง → กำหนดตำแหน่ง · คนลาออก: ปิดใช้งาน (ข้อมูลและประวัติยังอยู่)',
      run: async ({ session, step, page }) => {
        await session.go('#/settings');
        await step('**ตั้งค่า → ผู้ดูแลระบบ → ผู้ใช้และตำแหน่ง**', {
          tap: link('#/settings/users'),
          click: true,
        });
        const inputs = page.locator('#app input[type=text]');
        await inputs
          .first()
          .fill('พนักงาน ตัวอย่าง')
          .catch(() => {});
        await page.fill('#app input[type=email]', 'new.staff@example.com').catch(() => {});
        await page
          .locator('#app select')
          .first()
          .selectOption({ index: 3 })
          .catch(() => {});
        await step('เชิญพนักงาน: **ชื่อ** · **อีเมล** · **ตำแหน่ง** → แตะ **ส่งอีเมลเชิญ**', {
          tap: button('ส่งอีเมลเชิญ'),
        });
        await step('รายชื่อผู้ใช้: แตะชื่อเพื่อแก้ตำแหน่ง เบอร์โทร หรือปิดใช้งาน', {
          tap: '#app a[href^="#/settings/users/"]',
        });
        const href = await firstHref(page, '#/settings/users/');
        if (href) {
          await session.go(href);
          await step(
            'หน้าผู้ใช้: เปลี่ยน **ตำแหน่ง** · ติ๊ก/เอาติ๊กออก **ใช้งาน** · สิทธิ์สลับมุมมอง (ผู้บริหาร) → **บันทึก** · ตำแหน่ง **ผู้พัฒนาระบบ** = บัญชีผู้ดูแลระบบ ดูได้ทุกหน้า (สลับมุมมองได้เสมอ) แต่แก้ไขไม่ได้ และไม่เห็นชื่อสารจริง/% สูตร/ต้นทุน',
            { tap: button('บันทึก') }
          );
        }
      },
    },
    {
      title: 'สลับมุมมอง (ดูในฐานะตำแหน่งอื่น)',
      intro:
        'ใช้ตรวจว่าแต่ละตำแหน่งเห็นอะไร หรือช่วยพนักงานตอบคำถาม · ข้อมูลที่เห็นถูกจำกัดจริงตามตำแหน่งนั้น (รวมความลับสูตร)',
      run: async ({ session, step }) => {
        await session.go('#/settings');
        await step('**ตั้งค่า → ดูในฐานะ…** แตะตำแหน่งที่ต้องการ เช่น **คลังสินค้า**', {
          tap: '#app button:has-text("คลังสินค้า")',
          click: true,
        });
        await session.go('#/');
        await step('มีแถบแจ้ง "กำลังดูในฐานะ…" ด้านบนตลอด · เมนูและการ์ดเป็นของตำแหน่งนั้น', {
          tap: '.view-as-banner, [class*="view-as"]',
        });
        await session.go('#/settings');
        await step('กลับเป็นตัวเอง: **ตั้งค่า → ตัวเอง (ผู้บริหาร)** หรือแตะปุ่มในแถบแจ้ง', {
          tap: '#app button:has-text("ตัวเอง")',
          click: true,
        });
      },
    },
    {
      title: 'ตั้งค่าระบบ + แจ้งเตือน LINE',
      intro: 'ค่าตั้งต้นของทั้งโรงงาน — เปลี่ยนแล้วมีผลกับทุกคนทันที (มีประวัติ audit)',
      run: async ({ session, step }) => {
        await session.go('#/settings');
        await step(
          'ส่วน **ข้อมูลหลัก** (สาร Supplier ลูกค้า SKU ห้อง) และ **คลัง / QC / บัญชี** — แตะเพื่อตั้งค่า',
          { tap: link('#/settings/company') }
        );
        await session.go('#/settings/company');
        await step(
          '**ข้อมูลบริษัท**: ชื่อ ที่อยู่ เลขผู้เสียภาษี โลโก้ — ใช้เป็นหัวเอกสาร A4 ทุกใบ'
        );
        await session.go('#/settings/notifications');
        await step(
          '**การแจ้งเตือน LINE → กลุ่ม**: ใส่ Group ID ของแต่ละกลุ่ม · ติ๊กใช้งาน · **ทดสอบส่ง**',
          { tap: button('ทดสอบส่ง') }
        );
        await session.go('#/settings/notifications/rules');
        await step(
          'แท็บ **เหตุการณ์**: เลือกว่าเหตุการณ์ไหนส่งเข้ากลุ่มไหน (เปิด/ปิดได้ทีละเหตุการณ์)'
        );
        await session.go('#/settings/notifications/history');
        await step(
          'แท็บ **ประวัติ**: ข้อความที่ส่งแล้ว/ส่งไม่สำเร็จ ใช้ตรวจเมื่อมีคนบอกว่าไม่ได้รับ'
        );
      },
    },
    monthCloseChapter,
    flowAccountChapter,
    {
      title: 'Google Drive: เก็บถาวรรายเดือน',
      intro:
        'ทุกต้นเดือนระบบสำรองข้อมูล รูปแนบ รายงาน และ BOM ของเดือนก่อนไปที่ Google Drive ของบริษัทอัตโนมัติ (โฟลเดอร์ไม่แชร์)',
      run: async ({ session, step }) => {
        await session.go('#/settings/drive-archive');
        await step('**ตั้งค่า → เก็บถาวร Google Drive**: รายการไฟล์รายเดือนและรูปแนบที่เก็บแล้ว', {
          tap: field('เดือน'),
        });
        await step('ต้องการเก็บย้อนหลัง: เลือก **เดือน** แล้วแตะ **เก็บถาวรตอนนี้**', {
          tap: button('เก็บถาวรตอนนี้'),
        });
      },
    },
    {
      title: 'ประวัติการแก้ไข (audit)',
      intro: 'ทุกการเพิ่ม/แก้/ลบ/อนุมัติ บันทึกว่าใคร ทำอะไร เมื่อไร จากอุปกรณ์ไหน — ไม่มีใครลบได้',
      run: async ({ session, step }) => {
        await session.go('#/settings/audit');
        await step(
          '**ตั้งค่า → ประวัติการแก้ไข**: ค้นด้วยข้อความ · ตาราง · การกระทำ · ผู้ทำ · ช่วงวันที่',
          { tap: field('ค้นข้อความ') }
        );
        await step(
          '**อายุเก็บ (ปี)**: เก่ากว่านี้ย้ายเป็นไฟล์ (เก็บถาวร) และอัปโหลดเข้า Google Drive ได้',
          { tap: button('บันทึกอายุเก็บ') }
        );
      },
    },
    {
      title: 'รายงาน',
      intro: 'รายงานทุกชุดส่งออก Excel ได้',
      run: async ({ session, step }) => {
        await session.go('#/reports');
        await step(
          '**รายงาน**: ผลิต/Yield · ส่งตรงเวลา · สต็อกเคลื่อนไหว · ใช้สารจริง vs สูตร · QC ไม่ผ่าน · เลือกช่วงวันที่ → **ส่งออก Excel**',
          {
            tap: button('ส่งออก Excel'),
          }
        );
      },
    },
    financeDashboardChapter,
  ],
  approvals: [
    ['ใบสั่งซื้อ (PO)', 'จัดซื้อ', 'ผู้บริหาร'],
    ['จ่ายค่าใช้จ่าย เกินวงเงินหัวหน้าบัญชี', 'พนักงานบัญชี', 'ผู้บริหาร'],
    ['เปิดใช้ BOM', 'R&D', 'ผู้บริหาร'],
    ['ใบเสนอราคา', 'วางแผนทำร่าง', 'ผู้บริหาร / หัวหน้าบัญชี'],
    ['เปิดเดือนที่ปิดแล้ว', 'หัวหน้าบัญชี', 'ผู้บริหาร'],
    [
      'ปล่อยใบส่งของ · ปรับยอด · รับไม่มี PO · เบิกเสริม',
      'หน้างาน',
      'ผู้จัดการโรงงาน (ผู้บริหารอนุมัติแทนได้)',
    ],
  ],
  errors: [
    ['พนักงานไม่ได้รับอีเมลเชิญ', 'ให้ดูในถังขยะ/สแปม · ส่งเชิญใหม่ได้จากหน้าผู้ใช้'],
    [
      'LINE ไม่ส่งเข้ากลุ่ม',
      'ตรวจ Group ID + ติ๊กใช้งาน + เหตุการณ์เปิดอยู่ · กด "ทดสอบส่ง" · ดูแท็บประวัติ',
    ],
    ['ลืมกลับจาก "ดูในฐานะ…"', 'แถบด้านบนยังขึ้นอยู่ → ตั้งค่า → ตัวเอง (ผู้บริหาร)'],
    [
      'เก็บถาวร Drive ไม่สำเร็จ',
      'การเชื่อม Google หมดอายุ → เชื่อมใหม่ที่หน้าเก็บถาวร แล้วกด "เก็บถาวรตอนนี้"',
    ],
  ],
  glossary: [
    ['ดูในฐานะ', 'สลับมุมมองเป็นตำแหน่งอื่นชั่วคราว (เห็นเท่าที่ตำแหน่งนั้นเห็น)'],
    ['เก็บถาวร', 'สำรองข้อมูลรายเดือนไป Google Drive'],
    ['ปิดเดือน', 'ล็อกเอกสารการเงินของเดือนนั้น'],
    ['กฎการแจ้งเตือน', 'เหตุการณ์ → กลุ่ม LINE ที่รับข้อความ'],
  ],
};
