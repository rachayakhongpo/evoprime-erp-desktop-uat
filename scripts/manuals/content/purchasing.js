/**
 * คู่มือตำแหน่ง "จัดซื้อ" — สารที่ขาด → ใบขอซื้อ (PR) → ใบสั่งซื้อ (PO) → อนุมัติ → นัดของเข้า → ติดตามรับของ
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import { button, dateAfter, field, firstHref, link, pick } from './helpers.js';

export default {
  code: 'purchasing',
  title: 'จัดซื้อ',
  userId: '00000000-0000-0000-0000-000000000003',
  chapters: [
    overviewChapter({
      summary:
        'ฝ่ายจัดซื้อดูแลให้มีวัตถุดิบ/บรรจุภัณฑ์พอผลิตตามแผน: ดูสารที่ขาด ทำใบขอซื้อ/ใบสั่งซื้อ นัดวันของเข้า และดูแลข้อมูล Supplier + ชื่อสารจริง (จัดซื้อเห็นชื่อสารจริงเพื่อสั่งซื้อได้)',
      duties: [
        'ดู **สารที่ขาด** (จากใบเบิก/การจองสาร) และ **สารต่ำกว่าจุดสั่ง**',
        'ทำ **ใบขอซื้อ (PR)** และแปลงเป็น **ใบสั่งซื้อ (PO)** ต่อ Supplier',
        'ส่ง PO ขออนุมัติตามวงเงิน (ผู้บริหาร) → ส่ง Supplier',
        '**นัดวันของเข้า** ให้คลังเตรียมรับ · ติดตามของค้างส่ง',
        'ดูแลข้อมูลหลัก: สาร/วัสดุ + Code · กลุ่มสาร · Supplier · ต้นทุนมาตรฐาน',
      ],
    }),
    loginChapter(),
    homeChapter(),
    {
      title: 'ดูสารที่ขาด / ต่ำกว่าจุดสั่ง',
      intro:
        'เริ่มวันด้วยการดูการ์ดใน "งานของฉัน" และหน้า **สารที่ขาด** — ระบบคำนวณจากใบเบิกที่ยังไม่มีของ + การจองสาร หักสต็อกที่ผ่าน QC',
      run: async ({ session, step }) => {
        await session.go('#/tasks');
        await step(
          'การ์ด **ต่ำกว่าจุดสั่ง** = สารที่เหลือน้อยกว่าจุดสั่งซื้อที่ตั้งไว้ · แตะเพื่อดูในหน้าสต็อก',
          { tap: link('#/stock') }
        );
        await session.go('#/purchasing');
        await step('เมนู **ใบสั่งผลิต → จัดซื้อ** (หรือแตะการ์ด) · แตะ **สารที่ขาด** มุมขวาบน', {
          tap: link('#/planning/reservations'),
        });
        await session.go('#/planning/reservations');
        await step(
          'หน้าสารที่ขาด: Code สาร จำนวนที่ขาด และงานที่ต้องใช้ · ใช้เป็นตัวตั้งทำใบขอซื้อ',
          { fullPage: false }
        );
      },
    },
    {
      title: 'ทำใบขอซื้อ (PR)',
      intro:
        'ใบขอซื้อ = รายการสารที่ต้องซื้อ (ยังไม่ระบุ Supplier/ราคา) · ใช้รวบรวมความต้องการก่อนทำใบสั่งซื้อ',
      run: async ({ session, step, page }) => {
        await session.go('#/purchasing');
        await step('หน้า **จัดซื้อ** แตะ **+ ใบขอซื้อ**', {
          tap: link('#/purchasing/requests/new'),
          click: true,
        });
        await pick(page, '#app select');
        await page
          .locator('#app input[type=number] >> visible=true')
          .first()
          .fill('200')
          .catch(() => {});
        await step('เลือก **สาร** · ใส่ **จำนวน** · วันที่ต้องการ · เพิ่มแถวได้หลายสาร', {
          tap: '#app select >> visible=true',
        });
        await step('แตะปุ่ม **บันทึกใบขอซื้อ** ที่ด้านล่าง → ได้เลข PR-ปี-ลำดับ', {
          tap: button('บันทึกใบขอซื้อ'),
        });
      },
    },
    {
      title: 'ทำใบสั่งซื้อ (PO) จากใบขอซื้อ',
      intro:
        'ใบขอซื้อที่ยังไม่ได้สั่งจะขึ้นการ์ด **ใบขอซื้อรอทำ PO** · 1 PO = 1 Supplier · ราคาใส่ก่อน VAT',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const href = await firstHref(page, '#/purchasing/requests/');
        await step('แตะการ์ด **ใบขอซื้อรอทำ PO — PR-…**', { tap: link('#/purchasing/requests/') });
        if (!href) return;
        await session.go(href);
        await step('หน้าใบขอซื้อ: ตรวจรายการสาร แล้วแตะ **ทำใบสั่งซื้อ**', {
          tap: link('#/purchasing/orders/new/'),
          click: true,
        });
        await pick(page, '#app select');
        await page
          .locator('#app input[type=date] >> visible=true')
          .first()
          .fill(dateAfter(7))
          .catch(() => {});
        await step('เลือก **Supplier** · **วันที่ต้องการของ** · **VAT 7% / ไม่มี VAT**', {
          tap: '#app select >> visible=true',
        });
        const numbers = page.locator('#app input[type=number] >> visible=true');
        if ((await numbers.count()) > 1)
          await numbers
            .nth(1)
            .fill('85')
            .catch(() => {});
        await step(
          'รายการสาร (ดึงมาจากใบขอซื้อ): ตรวจ **จำนวน** ใส่ **ราคาต่อหน่วย** (ก่อน VAT) · ระบบรวมยอดให้',
          {
            tap: field('ราคาต่อหน่วย'),
          }
        );
        await step('แตะ **บันทึกเป็นร่าง** → เปิดใบสั่งซื้อ ตรวจอีกครั้งแล้วแตะ **ส่งขออนุมัติ**', {
          tap: button('บันทึกเป็นร่าง'),
          tip: 'PO เกินวงเงินที่ตั้งไว้ ผู้บริหารต้องอนุมัติก่อน (ได้การ์ด + LINE) · อนุมัติแล้วพิมพ์/ส่ง PDF ให้ Supplier ได้',
        });
      },
    },
    {
      title: 'นัดวันของเข้า + ติดตามรับของ',
      intro:
        'PO ที่อนุมัติแล้วขึ้นการ์ด **นัดของเข้า** · นัดวันแล้วฝ่ายคลังเห็นในตารางรับของ และได้การ์ดตอนถึงวัน',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const href = await firstHref(page, '#/purchasing/orders/');
        await step('แตะการ์ด **นัดของเข้า — ชื่อ Supplier**', {
          tap: link('#/purchasing/orders/'),
        });
        if (!href) return;
        await session.go(href);
        await step(
          'หน้า PO: รายการ (จัดซื้อเห็นชื่อสารจริง) · ประวัติ · เอกสารแนบ · แตะ **นัดวันของเข้า**',
          {
            tap: button('นัดวันของเข้า'),
            click: true,
          }
        );
        await page.fill(field('วันที่คาดรับ'), dateAfter(3)).catch(() => {});
        await page.fill('input[type=time] >> visible=true', '10:00').catch(() => {});
        await step('ใส่ **วันที่คาดรับ** · **เวลา** (ไม่บังคับ) · หมายเหตุ แล้วแตะ **บันทึกนัด**', {
          tap: button('บันทึกนัด'),
          click: true,
        });
        await step(
          'Supplier ส่งไม่ครบ: คลังรับตามจริง ยอดค้างยังอยู่ใน PO · นัดรอบใหม่ได้อีก · ยกเลิก PO ต้องใส่เหตุผล',
          {
            tap: button('ยกเลิกใบสั่งซื้อ'),
          }
        );
        await session.go('#/purchasing');
        await step('หน้าจัดซื้อ แท็บ **นัดของเข้า**: รายการนัดทั้งหมดเรียงตามวัน', {
          tap: button('นัดของเข้า'),
          click: true,
        });
      },
    },
    {
      title: 'ข้อมูลหลัก: สาร / Supplier / ต้นทุนมาตรฐาน',
      intro:
        'สารใหม่ได้ Code M-xxxx อัตโนมัติ (เลขรันล้วน) · ชื่อสารจริงเก็บแยกในส่วนลับ เห็นเฉพาะตำแหน่งที่กำหนด',
      run: async ({ session, step }) => {
        await session.go('#/settings');
        await step('เมนูล่าง **ตั้งค่า** → **สาร/วัสดุ + Code**', {
          tap: link('#/settings/data/materials'),
          click: true,
        });
        await step(
          'รายการสาร: ค้นหา/แตะเพื่อแก้ · **+ เพิ่ม** สารใหม่ · ใส่ต้นทุนมาตรฐานให้ครบ (การ์ด "สารยังไม่มีต้นทุนมาตรฐาน")',
          {
            tap: '#app a[href$="/new"]',
          }
        );
        await session.go('#/settings/data/suppliers');
        await step(
          '**Supplier**: ชื่อ เลขผู้เสียภาษี ที่อยู่ เครดิต (วัน) — ใช้ในใบสั่งซื้อและฝ่ายบัญชี',
          { tap: '#app a[href$="/new"]' }
        );
      },
    },
  ],
  approvals: [
    ['ใบสั่งซื้อ (PO)', 'จัดซื้อ', 'ผู้บริหาร (ตามวงเงิน)'],
    ['รับของเข้า', 'คลัง', 'ไม่ต้องอนุมัติ — แต่ต้องผ่าน QC ก่อนใช้'],
    ['รับเข้าไม่มี PO', 'คลัง', 'ผู้จัดการโรงงาน'],
    ['จ่ายเงิน Supplier', 'บัญชีบันทึก', 'หัวหน้าบัญชี / ผู้บริหาร ตามวงเงิน'],
  ],
  errors: [
    ['ไม่เห็นปุ่ม "ทำใบสั่งซื้อ"', 'ใบขอซื้อนั้นถูกสั่งครบแล้วหรือยกเลิก — ดูสถานะบนหัวเอกสาร'],
    ['เลือก Supplier ไม่เจอ', 'ยังไม่มีในข้อมูลหลัก → ตั้งค่า → Supplier → + เพิ่ม'],
    [
      'PO ส่งขออนุมัติแล้วเงียบ',
      'ดูประวัติใน PO ว่าผู้บริหารเห็นแล้วหรือยัง · ผู้บริหารได้ LINE + การ์ดทันทีที่ส่ง',
    ],
  ],
  glossary: [
    ['PR (ใบขอซื้อ)', 'รายการสารที่ต้องซื้อ ยังไม่ผูก Supplier'],
    ['PO (ใบสั่งซื้อ)', 'คำสั่งซื้อถึง Supplier 1 ราย พร้อมราคา'],
    ['จุดสั่งซื้อ', 'ปริมาณขั้นต่ำของสาร ถ้าต่ำกว่านี้ระบบเตือน'],
    ['ต้นทุนมาตรฐาน', 'ราคาต่อหน่วยที่ใช้คำนวณต้นทุนสูตร/ใบเสนอราคา'],
  ],
};
