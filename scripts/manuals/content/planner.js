/**
 * คู่มือตำแหน่ง "วางแผนผลิต" — รับ PO ลูกค้า → ใบสั่งผลิต → ลงตารางงาน → ใบเบิก → Batch → เผยแพร่แผน
 * ถ่ายเป็นเล่มแรก: ขั้นที่บันทึกจริงในเล่มนี้ (PO ลูกค้าตัวอย่าง) จะกลายเป็นงานของตำแหน่งถัดไป
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import { button, dateAfter, firstHref, link, pick } from './helpers.js';

export default {
  code: 'planner',
  title: 'วางแผนผลิต',
  userId: '00000000-0000-0000-0000-000000000006',
  chapters: [
    overviewChapter({
      summary:
        'ฝ่ายวางแผนเป็นจุดเริ่มของงานผลิตทุกงาน: รับ PO ลูกค้าเข้าระบบ แตกเป็นใบสั่งผลิต (MO) ลงตารางงานทีละขั้น และสร้างใบเบิกวัตถุดิบตามสูตร · ฝ่ายวางแผนเห็นสูตรเป็น Code สาร (M-0001) ไม่เห็นชื่อสารจริง',
      duties: [
        '**บันทึก PO ลูกค้า** (หรือแปลงจากใบเสนอราคาที่ลูกค้ายืนยัน) — ระบุ SKU จำนวน และวันส่ง',
        '**สร้างใบสั่งผลิต (MO)** จาก PO ลูกค้า 1 รายการ = 1 MO · หรือ "ผลิตเก็บ" (ไม่มีลูกค้า)',
        '**ลงตารางงาน** ทีละกิจกรรม: เบิก + ชั่ง → ผสม → บรรจุ → แพ็ค → FG/ส่ง พร้อมห้องและเวลา',
        '**สร้างใบเบิก** ตาม BOM × จำนวน Batch (ระบบคิด Loss ให้) และ **สร้าง Batch** ให้ฝ่ายผลิต',
        '**จองสาร** ล่วงหน้าสำหรับงานที่ยังไม่มี PO และดูสารที่ขาดให้ฝ่ายจัดซื้อ',
        '**เผยแพร่แผน** เข้ากลุ่ม LINE ทุกเย็น · ตอบคำขอเลื่อนแผนจากหน้างาน',
        'ทำร่างใบเสนอราคา (ไม่เห็นราคาขาย — ผู้บริหาร/หัวหน้าบัญชีใส่ราคา)',
      ],
    }),
    loginChapter(),
    homeChapter(),
    {
      title: 'บันทึก PO ลูกค้า',
      intro:
        'เมื่อได้ใบสั่งซื้อจากลูกค้า (อีเมล/ไลน์/กระดาษ) ให้บันทึกเข้าระบบทันที · 1 PO มีได้หลาย SKU · บันทึกแล้วแต่ละรายการจะขึ้นเป็นการ์ด "PO ลูกค้าใหม่" ให้สร้างใบสั่งผลิต',
      run: async ({ session, step, page }) => {
        await session.go('#/production-orders');
        await step('แตะเมนูล่าง **ใบสั่งผลิต** → หน้ารวมใบสั่งผลิต · ดูสถานะได้จากแท็บด้านบน', {
          tap: 'nav a[href="#/production-orders"], a[href="#/production-orders"]',
        });
        await session.go('#/customer-pos');
        await step('ไปที่ **PO ลูกค้า** แล้วแตะ **PO ใหม่**', {
          tap: link('#/customer-pos/new'),
          click: true,
        });
        await pick(page, 'main select, #app select');
        await step(
          'เลือก **ลูกค้า** จากรายการ (ลูกค้าใหม่ → ให้ผู้บริหาร/จัดซื้อเพิ่มที่ ตั้งค่า → ลูกค้า ก่อน)',
          {
            tap: '#app select',
          }
        );
        const textInputs = page.locator('#app input[type=text]');
        if (await textInputs.count()) await textInputs.first().fill('PO-ลูกค้า-ตัวอย่าง-001');
        const dates = page.locator('#app input[type=date]');
        if (await dates.count()) await dates.first().fill(dateAfter(30));
        await step(
          'กรอก **เลขที่ PO ของลูกค้า** และ **วันที่ต้องส่ง** (ใช้คำนวณงานล่าช้า/ส่งตรงเวลา)',
          {
            tap: '#app input[type=date]',
          }
        );
        const selects = page.locator('#app select');
        if ((await selects.count()) > 1) await selects.nth(1).selectOption({ index: 1 });
        const quantity = page.locator('#app input[type=number]');
        if (await quantity.count()) await quantity.first().fill('10000');
        if ((await selects.count()) > 2)
          await selects
            .nth(2)
            .selectOption({ index: 1 })
            .catch(() => {});
        await step(
          'รายการสินค้า: เลือก **SKU** · ใส่ **จำนวน** · เลือก **หน่วย** (ซอง/กล่อง/ลัง — ระบบแปลงเป็นหน่วยย่อยให้) · มีหลาย SKU แตะ **+ เพิ่มรายการ**',
          {
            tap: '#app input[type=number]',
          }
        );
        await step('ตรวจครบแล้วแตะ **บันทึก PO ลูกค้า**', {
          tap: button('บันทึก PO ลูกค้า'),
          click: true,
          tip: 'PO ที่มีเงื่อนไขมัดจำ: ฝ่ายบัญชีออกใบแจ้งหนี้มัดจำ · ถ้าตั้ง "ล็อกเริ่มผลิตจนกว่ามัดจำเข้า" ไว้ จะเริ่มผลิตไม่ได้จนบัญชีบันทึกรับเงิน',
        });
        await step(
          'บันทึกแล้วเปิดหน้า PO ลูกค้า: เห็นเงื่อนไขชำระ ยอดค้าง และใบสั่งผลิตของ PO นี้'
        );
      },
    },
    {
      title: 'สร้างใบสั่งผลิต (MO) จาก PO ลูกค้า',
      intro:
        'ทุกรายการใน PO ลูกค้าที่ยังไม่มีใบสั่งผลิต จะเป็นการ์ด **PO ลูกค้าใหม่** ใน "งานของฉัน" · 1 รายการ = 1 ใบสั่งผลิต = 1 สูตร',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const href = await firstHref(page, '#/production-orders/new/');
        await step('ที่ **งานของฉัน** แตะการ์ด **PO ลูกค้าใหม่ — ชื่อลูกค้า**', {
          tap: link('#/production-orders/new/'),
        });
        if (!href) return;
        await session.go(href);
        await page
          .locator('#app input[type=number]')
          .first()
          .fill('3')
          .catch(() => {});
        await step(
          'ใส่ **จำนวน Batch** (ระบบเสนอให้ตามขนาด Batch ของสูตร) และวันที่ต้องเสร็จ · หมายเหตุถึงหน้างาน (ถ้ามี)',
          {
            tap: '#app input[type=number]',
            tip: 'SKU ที่ยังไม่มี BOM ใช้งาน จะสร้างใบสั่งผลิตไม่ได้ — แจ้ง R&D/ผู้บริหารเปิดใช้ BOM ก่อน',
          }
        );
        await step('แตะ **สร้างใบสั่งผลิต** · ได้เลข MO-ปี-ลำดับ อัตโนมัติ', {
          tap: button('สร้างใบสั่งผลิต'),
          click: true,
        });
        await step(
          'หน้าใบสั่งผลิตที่สร้างแล้ว: สถานะ **รอวางแผน** · ขั้นต่อไปคือ ลงแผน และ สร้างใบเบิก'
        );
        await session.go('#/production-orders');
        await step('ผลิตเก็บ (ไม่มีลูกค้า): หน้า **ใบสั่งผลิต** แตะ **+ ใบสั่งผลิตแบบผลิตเก็บ**', {
          tap: link('#/production-orders/new'),
        });
      },
    },
    {
      title: 'ลงตารางงาน (ทีละกิจกรรม)',
      intro:
        'ใบสั่งผลิต 1 ใบ ลงแผนเป็นกิจกรรมตามลำดับ: **เบิก + ชั่ง → ผสม → บรรจุ → แพ็ค → FG/ส่ง** · แต่ละกิจกรรมมีห้องและวันเวลา · ฝ่ายผลิต/คลังเห็นงานในตารางงานและการ์ดของตัวเองทันที',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const href = await firstHref(page, '#/planning/activities/new/');
        await step('การ์ด **MO-… รอลงแผน** ใน "งานของฉัน" → แตะเพื่อลงแผน', {
          tap: link('#/planning/activities/new/'),
        });
        if (!href) return;
        await session.go(href);
        await pick(page, '#app select');
        await step('เลือก **กิจกรรม** (เริ่มจาก "เบิก + ชั่ง")', { tap: '#app select' });
        const selects = page.locator('#app select');
        if ((await selects.count()) > 1)
          await selects
            .nth(1)
            .selectOption({ index: 1 })
            .catch(() => {});
        await page
          .locator('#app input[type=date]')
          .first()
          .fill(dateAfter(1))
          .catch(() => {});
        await page
          .locator('#app input[type=time]')
          .first()
          .fill('08:00')
          .catch(() => {});
        await step(
          'เลือก **ห้อง** · **วันที่** · **เวลาเริ่ม** · ระบบเตือนถ้าห้องนั้นมีงานชนเวลา',
          {
            tap: '#app input[type=date]',
          }
        );
        await step('แตะ **ลงแผน** · ทำซ้ำสำหรับกิจกรรมถัดไป (ผสม, บรรจุ, แพ็ค ...)', {
          tap: button('ลงแผน'),
          click: true,
        });
      },
    },
    {
      title: 'หน้าใบสั่งผลิต: ใบเบิก + Batch + สถานะ',
      intro:
        'หน้ารายละเอียดใบสั่งผลิตรวมทุกอย่างของงานนั้น: กำหนดการ วัตถุดิบตาม BOM ใบเบิก Batch ไทม์ไลน์ และแท็ก',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const planHref = await firstHref(page, '#/planning/activities/new/');
        await session.go('#/production-orders');
        await step('หน้า **ใบสั่งผลิต**: แตะใบที่ต้องการ', {
          tap: '#app a[href^="#/production-orders/"]:not([href*="/new"])',
        });
        if (!planHref) return;
        await session.go(`#/production-orders/${planHref.split('/').pop()}`);
        await step('ส่วนบน: สถานะ กำหนดการในตารางงาน · แตะ **+ ลงแผน** เพื่อเพิ่มกิจกรรม', {
          tap: button('ลงแผน'),
        });
        await step(
          '**สร้างใบเบิก (BOM × Batch)**: ระบบคำนวณปริมาณสารทุกตัวรวม Loss ให้เอง → ฝ่ายคลังได้การ์ด "รอจ่ายของ"',
          {
            tap: button('สร้างใบเบิก'),
            tip: 'ของไม่พอ: ระบบแจ้งสารที่ขาด → ฝ่ายจัดซื้อเห็นใน "สารที่ขาด" · ต้องการเพิ่มระหว่างผลิต ใช้ **ขอเบิกเสริม**',
          }
        );
        await step('**สร้าง Batch** ตามจำนวนในใบสั่งผลิต — ฝ่ายผลิตใช้บันทึกผลแต่ละรอบ', {
          tap: button('Batch'),
        });
        await step(
          'ตั้งสถานะ **รอสาร** / **พร้อมผลิต** · เพิ่มหมายเหตุและ **แท็ก** (เช่น #ด่วน) ให้ค้นหาง่าย',
          {
            tap: button('+ แท็ก'),
          }
        );
      },
    },
    {
      title: 'ตารางงานรวม + เผยแพร่แผนเข้า LINE',
      viewport: 'tablet',
      intro:
        'ตารางงานดูง่ายสุดบนแท็บเล็ต · ทุกเย็นแตะ **เผยแพร่แผน → ไลน์** ให้ทุกฝ่ายเห็นงานพรุ่งนี้',
      run: async ({ session, step }) => {
        await session.go('#/planning');
        await step('เมนูล่าง **ตารางงาน**: งานแยกตามวันและห้อง · เลือกช่วง 3 / 7 / 15 วัน', {
          tap: button('7 วัน'),
        });
        await step('แตะ **เผยแพร่แผน → ไลน์** ส่งสรุปแผนเข้ากลุ่ม LINE ฝ่ายผลิต/คลัง', {
          tap: button('เผยแพร่แผน'),
        });
        await step('แตะกิจกรรมในตาราง เพื่อแก้ห้อง/เวลา หรือดูใบสั่งผลิต', {
          tap: '#app a[href^="#/planning/activities/"]',
        });
      },
    },
    {
      title: 'จองสาร / สารที่ขาด / คำขอเลื่อนแผน',
      intro:
        'จองสารล่วงหน้าเมื่อลูกค้าแจ้งว่าจะสั่ง (ยังไม่มี PO) เพื่อกันไม่ให้สารถูกใช้งานอื่น · แปลงเป็นใบสั่งผลิตได้เมื่อ PO มา',
      run: async ({ session, step, page }) => {
        await session.go('#/planning/reservations');
        await pick(page, '#app select');
        await page
          .locator('#app input[type=number]')
          .first()
          .fill('5000')
          .catch(() => {});
        await page
          .locator('#app input[type=date]')
          .first()
          .fill(dateAfter(20))
          .catch(() => {});
        await step('หน้า **แผนจองสาร**: เลือก SKU ใส่จำนวนและวันที่ต้องการ แล้วแตะ **จองสาร**', {
          tap: button('จองสาร'),
        });
        await step(
          'รายการที่จองไว้: **แปลงเป็นใบสั่งผลิต** เมื่อได้ PO · **ยกเลิกการจอง** ถ้าลูกค้าไม่สั่ง',
          {
            tap: button('แปลงเป็นใบสั่งผลิต'),
          }
        );
        await session.go('#/production-orders');
        await step(
          'ฝ่ายผลิตขอเลื่อนแผน → ได้การ์ด **คำขอเลื่อนแผน** ใน "งานของฉัน" · เปิดแล้วอนุมัติ/ไม่อนุมัติ ระบบเลื่อนกิจกรรมถัดไปให้ทั้งชุด'
        );
      },
    },
  ],
  approvals: [
    ['PO ลูกค้า / ใบสั่งผลิต', 'วางแผนผลิต', 'ไม่ต้องอนุมัติ (บันทึกแล้วใช้ได้ทันที)'],
    ['เริ่มผลิตงานที่มีมัดจำ', 'วางแผน/ผลิต', 'ฝ่ายบัญชีบันทึกรับมัดจำก่อน (ถ้าเปิดล็อกไว้)'],
    ['คำขอเลื่อนแผน', 'ฝ่ายผลิต/คลัง', 'วางแผนผลิต หรือ ผู้จัดการโรงงาน'],
    ['ขอเบิกเสริม (เกินสูตร)', 'วางแผน/ผลิต', 'ผู้จัดการโรงงาน'],
    ['ใบเสนอราคา (ราคาขาย)', 'วางแผนทำร่าง', 'ผู้บริหาร / หัวหน้าบัญชี ใส่ราคาและส่ง'],
  ],
  errors: [
    [
      'สร้างใบสั่งผลิตไม่ได้ "SKU ยังไม่มี BOM ใช้งาน"',
      'สูตรยังเป็นร่าง → แจ้ง R&D/ผู้บริหารเปิดใช้ BOM (การ์ด "BOM ร่างรอเปิดใช้")',
    ],
    [
      'สร้างใบเบิกแล้วขึ้น "สารไม่พอ"',
      'ดูสารที่ขาดใน จัดซื้อ → สารที่ขาด แล้วแจ้งจัดซื้อ · ตั้งใบสั่งผลิตเป็น "รอสาร" ไว้ก่อน',
    ],
    ['ลงแผนแล้วขึ้นเตือน "ห้องชนเวลา"', 'ห้องนั้นมีงานอื่นช่วงเดียวกัน → เปลี่ยนห้องหรือเวลา'],
    [
      'การ์ด "SKU ยังไม่ตั้งหน่วยบรรจุ"',
      'แจ้งผู้บริหารตั้งหน่วย (ซอง/กล่อง/ลัง) ใน ตั้งค่า → SKU ก่อนรับ PO ด้วยหน่วยกล่อง/ลัง',
    ],
  ],
  glossary: [
    [
      'รอวางแผน / รอสาร / พร้อมผลิต / กำลังผลิต',
      'สถานะใบสั่งผลิต — ตัวเลขบนหน้าแรกแตะเพื่อดูรายการ',
    ],
    ['กิจกรรม', 'ขั้นงานในตาราง: เบิก + ชั่ง · ผสม · บรรจุ · แพ็ค → FG · ส่ง'],
    ['Loss', 'เปอร์เซ็นต์สูญเสียของสาร ระบบบวกเพิ่มตอนคำนวณใบเบิก'],
    ['ผลิตเก็บ', 'ใบสั่งผลิตที่ไม่มี PO ลูกค้า (ผลิตเข้าคลัง FG)'],
    ['จองสาร', 'กันสารไว้ล่วงหน้าสำหรับงานที่คาดว่าจะได้ PO'],
  ],
};
