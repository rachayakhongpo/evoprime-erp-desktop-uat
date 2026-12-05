/**
 * คู่มือตำแหน่ง "ผลิต" — รับของจากคลัง → Batch ทีละขั้น (ชั่ง/ผสม/บรรจุ) → รายงานปัญหา → ปิด Batch → ขอเลื่อนแผน
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import { button, firstHref, link } from './helpers.js';

export default {
  code: 'production',
  title: 'ผลิต',
  userId: '00000000-0000-0000-0000-000000000007',
  chapters: [
    overviewChapter({
      summary:
        'ฝ่ายผลิตบันทึกงานหน้าห้องผลิตทีละ Batch: รับของจากคลัง → เริ่มขั้น → บันทึกค่าจริง → ปิด Batch · ทุกขั้นระบบเก็บชื่อ เวลา และรูป ใช้ย้อนรอยได้ · ฝ่ายผลิตเห็นสารเป็น Code เท่านั้น',
      duties: [
        '**รับของ** ที่คลังจ่ายตามใบเบิก (ตรงตามใบ / ไม่ตรง → แจ้งผู้จัดการ)',
        'ทำงานใน **Batch** ทีละขั้น: ชั่ง → ผสม → บรรจุ (เริ่มขั้น · บันทึกค่า · จบขั้น)',
        '**รายงานปัญหา** ระหว่างผลิต (เครื่องเสีย · สารไม่พอ · ของเสีย ...) พร้อมรูป',
        '**ขอเบิกเสริม** เมื่อสารไม่พอ · **ขอเลื่อนแผน** เมื่อทำไม่ทัน',
        '**ปิด Batch**: ผลผลิตจริง ของเสีย ของเหลือคืนคลัง → ได้รายงาน Batch',
      ],
    }),
    loginChapter(),
    homeChapter(),
    {
      title: 'รับของจากคลัง',
      intro: 'คลังจ่ายของครบแล้ว คุณได้การ์ด **ของมาถึงแล้ว รอรับ** · ต้องกดรับก่อนเริ่มชั่ง',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const href = await firstHref(page, '#/requisitions/');
        await step('แตะการ์ด **ของมาถึงแล้ว รอรับ — RQ-…**', { tap: link('#/requisitions/') });
        if (!href) return;
        await session.go(href);
        await step(
          'ตรวจของจริงกับรายการในใบ (Code สาร · Lot · น้ำหนัก) แล้วแตะ **รับของ (ตรงตามใบ)**',
          {
            tap: button('รับของ (ตรงตามใบ)'),
            tip: 'ของไม่ครบ/ไม่ตรง: พิมพ์หมายเหตุแล้วแตะ **ไม่ตรง → แจ้งผู้จัดการ** ห้ามรับแทน',
          }
        );
      },
    },
    {
      title: 'ทำงานใน Batch ทีละขั้น',
      intro:
        'การ์ดงานวันนี้ (เช่น "ผสม · ห้อง L1") พาไปที่ใบสั่งผลิต → เลือก Batch · แต่ละขั้นมีปุ่ม **เริ่มขั้น** และ **จบขั้น**',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const href = await page
          .locator('#app a[href^="#/production-orders/"]')
          .first()
          .getAttribute('href', { timeout: 2000 })
          .catch(() => null);
        await step('แตะการ์ดงานวันนี้ เช่น **ผสม · ห้อง L1 · ชื่อสินค้า**', {
          tap: '#app a[href^="#/production-orders/"]',
        });
        if (!href) return;
        await session.go(href);
        const batchLink = await firstHref(page, '#/batches/');
        if (!batchLink) {
          await step(
            'หน้าใบสั่งผลิต ส่วน **Batch การผลิต**: ยังไม่มี Batch → แตะ **สร้าง n Batch**',
            { tap: button('Batch'), click: true }
          );
        }
        await step('แตะ Batch ที่จะทำ (B-ปีเดือน-ลำดับ-รอบ)', { tap: link('#/batches/') });
        const batch = await firstHref(page, '#/batches/');
        if (!batch) return;
        await session.go(batch);
        await step(
          'ขั้น 1 **ชั่ง**: ใส่ชื่อ **เครื่อง** (ตาชั่ง) เลือก **ห้องผลิต** แล้วแตะ **เริ่มขั้นชั่ง**',
          {
            tap: button('เริ่มขั้น'),
            tip: 'ระบบไม่ให้เริ่มถ้ายังไม่กด "รับของ" จากคลัง (มีลิงก์เตือนใต้ปุ่ม)',
          }
        );
        await step(
          'ระหว่างขั้นชั่ง: ชั่งทีละ Code สาร ใส่น้ำหนักจริง เลือก Lot ถ่ายรูปหน้าตาชั่ง → ระบบเตือนถ้าต่างจากสูตรเกินเกณฑ์ · ครบแล้วแตะ **จบขั้น** แล้วไปขั้นผสม/บรรจุแบบเดียวกัน'
        );
      },
    },
    {
      title: 'รายงานปัญหา / ขอเบิกเสริม',
      intro: 'มีปัญหาระหว่างผลิตให้บันทึกที่หน้า Batch ทันที · ผู้จัดการโรงงานได้แจ้งเตือน',
      run: async ({ session, step, page, admin }) => {
        // Batch ที่ยังไม่ปิดก่อน (มีส่วนรายงานปัญหาให้กรอก) · ไม่มีก็ใช้ Batch ล่าสุด
        const rows = await admin(
          "select id from public.production_batches order by (status = 'closed'), created_at desc limit 1"
        );
        if (rows.length) await session.go(`#/batches/${rows[0].id}`);
        await page
          .locator('#app button:has-text("สารไม่พอ")')
          .first()
          .click()
          .catch(() => {});
        await page
          .fill(
            'input[aria-label*="รายละเอียดปัญหา"], input[placeholder*="รายละเอียดปัญหา"]',
            'ตัวอย่าง: สาร M-0002 ไม่พอสำหรับรอบที่ 3'
          )
          .catch(() => {});
        await step(
          'ส่วน **รายงานปัญหาระหว่างผลิต**: เลือกประเภท · พิมพ์รายละเอียด · ถ่ายรูป · แตะ **+ บันทึกปัญหา (แจ้งผู้จัดการ)**',
          {
            tap: button('บันทึกปัญหา'),
          }
        );
        await step(
          'สารไม่พอ: แตะ **ขอเบิกเสริม** → ใส่สาร/จำนวน/เหตุผล → ผู้จัดการอนุมัติ → คลังจ่าย',
          { tap: link('#/requisitions/new/') }
        );
      },
    },
    {
      title: 'ปิด Batch + รายงาน Batch',
      intro:
        'จบทุกขั้นแล้วแตะ **ปิด Batch**: ใส่ผลผลิตจริง ของเสีย และของเหลือที่จะคืนคลัง · ระบบคำนวณ Yield และต้นทุนจริงให้',
      run: async ({ session, step, page, admin }) => {
        const rows = await admin(
          "select id from public.production_batches where status = 'closed' order by created_at desc limit 1"
        );
        if (!rows.length) return;
        await session.go(`#/batches/${rows[0].id}`);
        await step(
          'Batch ที่ปิดแล้ว: ทุกขั้นแสดง ใคร · เวลา · ค่าที่บันทึก · แตะ **เปิดรายงาน Batch**',
          { tap: link(`#/batches/${rows[0].id}/report`), click: true }
        );
        await step(
          '**รายงาน Batch**: ขั้นตอน การชิม ใช้สารจริง vs สูตร ของเสีย ผลผลิต (Lot รอแพ็ค) · แตะ **พิมพ์ A4** แนบแฟ้ม',
          { tap: button('พิมพ์ A4') }
        );
        await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight / 2));
      },
    },
    {
      title: 'ขอเลื่อนแผน',
      intro:
        'ทำไม่ทันตามตาราง ให้ขอเลื่อนจากหน้าใบสั่งผลิต — ฝ่ายวางแผนอนุมัติแล้วตารางเลื่อนให้ทั้งชุด',
      run: async ({ session, step, page }) => {
        await session.go('#/tasks');
        const href = await page
          .locator('#app a[href^="#/production-orders/"]')
          .first()
          .getAttribute('href')
          .catch(() => null);
        if (!href) return;
        await session.go(href);
        await page.fill('input[type=number] >> visible=true', '1').catch(() => {});
        await step(
          'ส่วน **คำขอเลื่อนแผน**: เลือกขั้นที่เริ่มเลื่อน · เลื่อนกี่วัน · เหตุผล → **ส่งคำขอเลื่อน**',
          { tap: button('ส่งคำขอเลื่อน') }
        );
      },
    },
  ],
  approvals: [
    ['ขอเบิกเสริม (เกินสูตร)', 'ผลิต', 'ผู้จัดการโรงงาน'],
    ['ขอเลื่อนแผน', 'ผลิต', 'วางแผนผลิต / ผู้จัดการโรงงาน'],
    ['ตัดเศษเป็นของเสีย', 'ผลิต/แพ็ค', 'ผู้จัดการโรงงาน'],
  ],
  errors: [
    [
      'กด "เริ่มขั้นชั่ง" ไม่ได้',
      'ยังไม่ได้กดรับของจากคลัง → เปิดใบเบิกแล้ว "รับของ (ตรงตามใบ)" ก่อน',
    ],
    [
      'ชั่งแล้วขึ้นเตือนต่างจากสูตร',
      'ชั่งใหม่ให้ตรง · ถ้าตั้งใจ (เช่น ปรับตามความชื้น) ใส่เหตุผลในหมายเหตุ',
    ],
    ['Yield ต่ำกว่าเกณฑ์', 'ผู้จัดการได้การ์ดตรวจ · บันทึกของเสียและเหตุผลให้ครบตอนปิด Batch'],
  ],
  glossary: [
    ['ขั้น (Step)', 'ส่วนของ Batch: ชั่ง · ผสม · บรรจุ — มีเวลาเริ่ม/จบ'],
    ['Yield', 'ผลผลิตจริงเทียบกับที่ควรได้ตามสูตร (%)'],
    ['Lot รอแพ็ค (WF-…)', 'ของที่ผลิตเสร็จ รอฝ่ายแพ็ค'],
    ['ขอเบิกเสริม', 'ใบเบิกเพิ่มเติมนอกเหนือจากสูตร ต้องมีเหตุผล'],
  ],
};
