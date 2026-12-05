/**
 * คู่มือตำแหน่ง "คลังสินค้า" — รับของ → ส่ง QC → จ่ายของตามใบเบิก → คืน/ปรับยอด/ย้ายห้อง → FG → ตัดสต็อก BOM
 */
import { homeChapter, loginChapter, overviewChapter } from './common.js';
import { button, field, firstHref, link, pick } from './helpers.js';

export default {
  code: 'warehouse',
  title: 'คลังสินค้า',
  userId: '00000000-0000-0000-0000-000000000004',
  chapters: [
    overviewChapter({
      summary:
        'ฝ่ายคลังดูแลของทุกชิ้นที่เข้า-ออกโรงงาน · ยอดสต็อกคำนวณจากการเคลื่อนไหวทุกครั้ง (ไม่มีใครแก้ตัวเลขตรง ๆ ได้) ดังนั้นต้องบันทึกทุกครั้งที่ของขยับ',
      duties: [
        '**รับของเข้า** ตามนัดของ PO (ชั่ง/นับจริง · Lot Supplier · วันหมดอายุ · ถ่ายรูป) → ของเข้าห้อง "กักกัน QC" อัตโนมัติ',
        '**รับเข้าไม่มี PO** (ของตัวอย่าง · ซื้อเงินสดด่วน · ยกยอดจากระบบเดิม) → ผู้จัดการอนุมัติ',
        '**จ่ายของตามใบเบิก** ให้ฝ่ายผลิต (ชั่งจริง · เลือก Lot ตาม FIFO · ถ่ายรูป)',
        '**คืนของ / ปรับยอด / ย้ายห้อง / นับ FG สิ้นวัน**',
        'พิมพ์ **ป้าย QR** ติด Lot · ย้อนรอย Lot',
      ],
    }),
    loginChapter(),
    homeChapter(),
    {
      title: 'รับของเข้าตาม PO',
      intro:
        'ของที่จัดซื้อนัดไว้ขึ้นในหน้า **รับของเข้า** · รับแล้วของอยู่ห้องกักกัน QC จนกว่า QC จะกดผ่าน',
      run: async ({ session, step, page }) => {
        await session.go('#/stock');
        await step('เมนูล่าง **สต็อก** → ปุ่มด้านล่าง **รับของเข้า**', {
          tap: link('#/warehouse/receiving'),
        });
        await session.go('#/warehouse/receiving');
        const href = await firstHref(page, '#/warehouse/receiving/');
        await step('รายการนัดส่งของ: แตะรายการของ Supplier ที่มาถึง', {
          tap: href ? link('#/warehouse/receiving/') : link('#/warehouse/non-po/new'),
        });
        if (href) {
          await session.go(href);
          await step(
            'ใส่ **จำนวนถุง** · **น้ำหนักจริง** · **Lot Supplier** · **วันหมดอายุ** ของแต่ละสาร แล้ว **ถ่ายรูป** ฉลาก',
            {
              tap: '#app input[type=number] >> visible=true',
            }
          );
          await step(
            'แตะ **บันทึกรับ** · ระบบสร้าง Lot ใหม่ (เช่น M-0001-2612-001) และส่งการ์ด "รอตรวจ QC"',
            { tap: button('บันทึก') }
          );
        }
      },
    },
    {
      title: 'รับเข้าไม่มี PO',
      intro:
        'ใช้กับของที่ไม่ได้มาจากใบสั่งซื้อ · ต้องเลือกประเภทและให้ผู้จัดการโรงงานอนุมัติก่อนเข้าสต็อก',
      run: async ({ session, step, page }) => {
        await session.go('#/warehouse/receiving');
        await step('หน้ารับของเข้า แตะ **+ รับเข้าไม่มี PO**', {
          tap: link('#/warehouse/non-po/new'),
          click: true,
        });
        await step(
          'เลือก **ประเภท**: ยกยอดตั้งต้น · ตัวอย่างจาก Supplier · ซื้อเงินสดด่วน · คืนจากลูกค้า · อื่น ๆ',
          {
            tap: button('ซื้อเงินสดด่วน'),
            click: true,
          }
        );
        await pick(page, field('สาร'));
        await page.fill(field('จำนวนถุง'), '2').catch(() => {});
        await page.fill(field('น้ำหนัก'), '50').catch(() => {});
        await page.fill(field('Lot Supplier'), 'SUP-LOT-01').catch(() => {});
        await step(
          'เลือก **สาร** · ใส่จำนวนถุง น้ำหนักจริง Lot Supplier วันหมดอายุ · แตะ **📷 ถ่าย/เลือกรูป**',
          { tap: button('ถ่าย/เลือกรูป') }
        );
        await step('แตะ **บันทึก → ส่งผู้จัดการอนุมัติ**', { tap: button('ส่งผู้จัดการอนุมัติ') });
      },
    },
    {
      title: 'จ่ายของตามใบเบิก',
      intro:
        'วางแผนสร้างใบเบิกแล้ว คลังได้การ์ด **รอจ่ายของ** · ระบบเสนอ Lot ตาม FIFO (เข้าก่อน-ออกก่อน) · เปลี่ยน Lot ได้แต่ต้องระบุเหตุผล',
      run: async ({ session, step, page }) => {
        await session.go('#/requisitions');
        const href = await firstHref(page, '#/requisitions/');
        await step('**จ่ายของตามใบเบิก** แท็บ **รอจ่าย**: แตะใบเบิก RQ-…', {
          tap: link('#/requisitions/'),
        });
        if (!href) return;
        await session.go(href);
        await page
          .locator('#app input[type=number] >> visible=true')
          .first()
          .fill('30')
          .catch(() => {});
        await step(
          'ทีละสาร: ชั่งแล้วใส่ **น้ำหนักชั่งจริง** · ตรวจ **Lot ที่จ่ายจริง** (ตามป้าย QR บนถุง)',
          {
            tap: '#app input[type=number] >> visible=true',
          }
        );
        await step('แตะ **📷 ถ่าย/เลือกรูป** ถ่ายหน้าตาชั่ง แล้วแตะ **ยืนยันจ่าย**', {
          tap: '#app button:has-text("ยืนยันจ่าย")',
        });
        await step(
          'จ่ายครบทุกสาร → ใบเบิกเป็น "ส่งมอบแล้ว" · ฝ่ายผลิตได้การ์ด **ของมาถึงแล้ว รอรับ** และกดรับของ',
          {
            tip: 'ชั่งได้ต่างจากใบเบิกเกินเกณฑ์ ระบบเตือนให้ตรวจ · ของไม่พอจ่าย แจ้งวางแผน/จัดซื้อ',
          }
        );
      },
    },
    {
      title: 'สต็อก: ดู Lot · คืนของ · ปรับยอด · ย้ายห้อง',
      intro: 'หน้าสต็อกแยกตามประเภทและห้อง · ทุกตัวเลขคำนวณจากประวัติเข้า-ออก',
      run: async ({ session, step, page }) => {
        await session.go('#/stock');
        await step(
          'เลือกประเภท (วัตถุดิบ / บรรจุภัณฑ์ / FG) และห้อง · พิมพ์ค้นหาสาร หรือแตะ **สแกน QR** ที่ป้าย Lot',
          { tap: button('สแกน QR') }
        );
        const href = await firstHref(page, '#/stock/lots/');
        await step('แตะ Lot เพื่อดูรายละเอียด', { tap: link('#/stock/lots/') });
        if (href) {
          await session.go(href);
          await step(
            'หน้า Lot: ยอดคงเหลือต่อห้อง · รูปตอนรับ · ประวัติ · **พิมพ์ป้าย** / **ย้อนรอย Lot** / **ปรับยอด / นับ** / **ย้ายห้อง**',
            {
              tap: link('#/stock/adjust/transfer/'),
            }
          );
        }
        await session.go('#/stock/adjust');
        await step(
          '**คืนของ / ปรับยอด**: เลือกงาน — คืนจาก WIP → คลัง · ปรับยอด/นับ · ย้ายห้อง · นับ FG สิ้นวัน',
          { tap: link('#/stock/adjust/return') }
        );
        await step(
          'คืนของเหลือจากห้องผลิต: เลือก **ห้อง WIP** → **Lot** → ชั่ง **น้ำหนักจริง** → เหตุผล → ถ่ายรูป → **บันทึกคืน**',
          {
            tap: button('บันทึกคืน'),
            tip: 'ปรับยอดเกินเกณฑ์ที่ตั้งไว้ (ตั้งค่าคลัง) ต้องให้ผู้จัดการโรงงานอนุมัติ',
          }
        );
      },
    },
    {
      title: 'ตัดสต็อก BOM + ป้าย QR',
      intro:
        'งานที่ไม่เบิกเป็นใบเบิก (เช่น บรรจุภัณฑ์) ตัดสต็อกตามสูตรได้ที่ **ตัดสต็อค BOM** · ป้าย QR ใช้สแกนแทนพิมพ์เลข Lot',
      run: async ({ session, step }) => {
        await session.go('#/stock');
        await step('หน้าสต็อก แตะ **ตัดสต็อค BOM** มุมขวาบน', {
          tap: link('#/stock/deductions'),
          click: true,
        });
        await step('รายการตัดสต็อก · แตะ **+** เพื่อตัดตามใบสั่งผลิตและจำนวนที่ผลิตจริง', {
          tap: '#app a[href="#/stock/deductions/new"]',
        });
        await session.go('#/labels/qr');
        await step('**พิมพ์ป้าย QR** หลายป้ายต่อแผ่น: เลือก Lot แล้วพิมพ์ A4 ติดถุง/พาเลท');
      },
    },
  ],
  approvals: [
    ['รับเข้าไม่มี PO', 'คลัง', 'ผู้จัดการโรงงาน'],
    ['ปรับยอดเกินเกณฑ์', 'คลัง', 'ผู้จัดการโรงงาน'],
    ['ของเข้าใช้ผลิตได้', 'คลังรับเข้า', 'QC กดผ่าน'],
    ['ปล่อย FG ออกจากคลัง', 'แพ็ค/ส่ง', 'ผู้จัดการโรงงาน (อนุมัติปล่อยใบส่งของ)'],
  ],
  errors: [
    [
      'จ่ายของไม่ได้ "Lot ยังไม่ผ่าน QC"',
      'Lot ยังอยู่กักกัน → แจ้ง QC ตรวจ หรือเลือก Lot อื่นที่ผ่านแล้ว',
    ],
    [
      'ยอดในระบบไม่ตรงของจริง',
      'ใช้ ปรับยอด / นับสต็อก พร้อมเหตุผลและรูป — ห้ามแก้ตัวเลขด้วยวิธีอื่น',
    ],
    ['สแกน QR ไม่ติด', 'เช็ดป้าย/เพิ่มแสง · หรือพิมพ์เลข Lot ในช่องค้นหาแทน'],
  ],
  glossary: [
    ['FIFO', 'เข้าก่อน-ออกก่อน: ระบบเสนอ Lot ที่รับเข้าก่อนให้จ่ายก่อน'],
    ['WIP', 'ของที่จ่ายเข้าห้องผลิตแล้ว ยังไม่เป็น FG (ห้อง WIP-MO-…)'],
    ['ใบเบิก (RQ)', 'รายการสารที่ผลิตขอจากคลังตามสูตร'],
    ['ตัดสต็อก BOM', 'ตัดของออกตามสูตร × จำนวนที่ผลิตจริง'],
  ],
};
