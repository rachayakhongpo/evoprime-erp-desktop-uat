/**
 * หน้าตั้งค่า (ช่องที่ 4 ของเมนูล่าง)
 * ทำอะไร: บัญชีของฉัน + ออกจากระบบ · ทางเข้าข้อมูลหลัก (สาร Supplier ลูกค้า SKU ห้องผลิต) · จัดการผู้ใช้ (ผู้บริหาร)
 * เกี่ยวกับใคร: ทุกคน (แต่ละตำแหน่งเห็นเมนูตามสิทธิ์อ่าน · แก้ได้หรือไม่ ดูในหน้านั้น ๆ)
 */
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { createSignOutButton } from '../../app/auth/no-access-page.js';
import { canUseViewAs, switchViewAs, viewAsChoices } from '../../app/auth/view-as.js';
import { dashboardsFor } from '../dashboard/dashboard-definitions.js';
import { setBusy } from '../../shared/ui/form-helpers.js';
import { POSITIONS } from '../../shared/constants/positions.js';
import { element } from '../../shared/ui/dom.js';
import { ICONS } from '../../shared/ui/icons.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { isEntityVisibleTo, MASTER_DATA_ENTITIES } from './master-data/entity-registry.js';
import { manualLinksFor } from './manual-links.js';

// ตำแหน่งที่ฐานข้อมูลไม่ให้เห็น Supplier (ชื่อ Supplier บอกใบ้ชนิดสาร — DECISIONS ค่าเริ่มต้น #1)
const POSITIONS_WITHOUT_SUPPLIERS = [POSITIONS.PRODUCTION, POSITIONS.PACKING, POSITIONS.ASSISTANT];

/** เมนูข้อมูลหลักที่ตำแหน่งนี้เห็น */
export function visibleMasterDataEntities(positionCode) {
  return MASTER_DATA_ENTITIES.filter(
    (entity) =>
      isEntityVisibleTo(entity, positionCode) &&
      !(entity.key === 'suppliers' && POSITIONS_WITHOUT_SUPPLIERS.includes(positionCode))
  );
}

const menuLinkCard = (href, label) =>
  element('section', { className: 'card' }, [menuLink(href, label)]);

/** การ์ด "ดาวน์โหลดคู่มือของฉัน" (PDF) · ผู้บริหารเห็นคู่มือทุกตำแหน่ง */
function renderManualCard(profile) {
  const { mine, all } = manualLinksFor(
    profile.positionCode,
    profile.realPositionCode ?? profile.positionCode
  );
  if (!mine && !all.length) return null;
  const download = (link, label) =>
    element(
      'a',
      {
        className: 'card-row menu-link',
        attributes: {
          href: link.href,
          download: `${link.code}.pdf`,
          target: '_blank',
          rel: 'noopener',
        },
      },
      [
        element('span', { className: 'list-item-title', text: label }),
        element('span', { iconHtml: ICONS.chevronRight, className: 'muted' }),
      ]
    );
  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'คู่มือการใช้งาน (PDF)' }),
    mine ? download(mine, `📘 ดาวน์โหลดคู่มือของฉัน — ${mine.label}`) : null,
    ...(all.length
      ? [
          element('div', {
            className: 'card-subtitle',
            text: 'คู่มือทุกตำแหน่ง (ผู้บริหาร — ใช้อบรม/ส่งให้พนักงาน)',
          }),
          ...all.map((link) => download(link, link.label)),
        ]
      : []),
  ]);
}

function menuLink(href, label) {
  return element('a', { className: 'card-row menu-link', attributes: { href } }, [
    element('span', { className: 'list-item-title', text: label }),
    element('span', { iconHtml: ICONS.chevronRight, className: 'muted' }),
  ]);
}

/**
 * การ์ด "ดูในฐานะ…" (บัญชีที่ผู้บริหารเปิดสิทธิ์สลับมุมมอง) — แตะตำแหน่ง = สลับทันที (สิทธิ์ฐานข้อมูลเปลี่ยนตาม)
 */
function renderViewAsCard(profile, context) {
  if (!canUseViewAs(profile)) return null;
  const choices = viewAsChoices(profile.realPositionCode);
  const buttons = [
    { value: null, label: `ตัวเอง (${profile.realPositionName ?? '-'})` },
    ...choices,
  ].map((choice) =>
    element('button', {
      className: 'chip-choice',
      text: choice.label,
      attributes: {
        type: 'button',
        'aria-pressed': String((profile.viewingAs ?? null) === choice.value),
      },
      on: {
        click: async (event) => {
          const button = event.currentTarget;
          setBusy(button, true, 'กำลังสลับ...');
          const result = await switchViewAs(context, choice.value);
          setBusy(button, false);
          if (!result.ok) window.alert(result.errorMessage);
        },
      },
    })
  );
  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ดูในฐานะ…' }),
    element('div', {
      className: 'muted',
      text: profile.isReadOnly
        ? 'บัญชีผู้พัฒนาระบบ: สลับแล้วเห็นเมนู หน้าจอ และปุ่มของตำแหน่งที่เลือก แต่ "อ่านอย่างเดียว" ทุกกรณี (กดบันทึก/อนุมัติแล้วระบบปฏิเสธ) · ชื่อสารจริง % สูตร และต้นทุน ถูกปิดเสมอ · การสลับและการกดที่ถูกปฏิเสธบันทึกในบันทึกตรวจสอบ'
        : 'สลับแล้วเมนู งาน และสิทธิ์ในฐานข้อมูล (ชื่อสาร/สูตร/ต้นทุน/การเงิน) เป็นตามตำแหน่งที่เลือกจริง · ทุกการกระทำบันทึกเป็น "ชื่อจริง (ในฐานะ …)" · ผู้อนุมัติ = ชื่อจริง',
    }),
    element('div', { className: 'chip-choices' }, buttons),
  ]);
}

export function renderSettingsPage(container, _params, context) {
  const { session, profile } = context.sessionStore.getState();
  const isExecutive = profile.positionCode === POSITIONS.EXECUTIVE;

  container.append(
    subHeader({ title: 'ตั้งค่า', backHref: '#/' }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'card-title', text: profile.fullName }),
        element('div', {
          className: 'card-subtitle',
          text: `${profile.positionName ?? '-'} · ${session?.user.email ?? ''}`,
        }),
        createSignOutButton(context),
      ]),
      renderManualCard(profile),
      renderViewAsCard(profile, context),
      dashboardsFor(profile.positionCode).length
        ? menuLinkCard('#/dashboard', 'Dashboard ฝ่าย (ตัวเลข · กราฟ · งานค้าง)')
        : null,
      canWrite(profile.positionCode, 'rd_projects')
        ? menuLinkCard('#/rd', 'งานพัฒนาสูตร R&D (รอบทดลอง · ต้นทุน · อนุมัติ → BOM)')
        : null,
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'ข้อมูลหลัก' }),
        ...visibleMasterDataEntities(profile.positionCode).map((entity) =>
          menuLink(
            `#/settings/data/${entity.key}`,
            entity.key === 'materials' ? 'สาร/วัสดุ + Code' : entity.titlePlural
          )
        ),
      ]),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'คลัง / QC' }),
        menuLink(
          '#/settings/inventory',
          'ตั้งค่าคลัง (เกณฑ์ปรับยอด · ใกล้หมดอายุ · Yield · รูปของเสีย · ป้าย FG)'
        ),
        menuLink('#/settings/qc-forms', 'ฟอร์ม QC (แม่แบบต่อจุดตรวจ + เวอร์ชัน)'),
        menuLink('#/settings/company', 'ข้อมูลบริษัท (หัวเอกสาร A4 · โลโก้)'),
        menuLink('#/labels/qr', 'พิมพ์ป้าย QR หลายป้ายต่อแผ่น (Lot / เอกสาร)'),
        menuLink('#/search', 'ค้นหา · สแกน QR · แท็ก'),
        canWrite(profile.positionCode, 'reports_view')
          ? menuLink('#/reports', 'รายงาน (ผลิต · ส่งตรงเวลา · สต็อก · ใช้สารจริง · QC) + Excel')
          : null,
        profile.positionCode === POSITIONS.FACTORY_MANAGER
          ? menuLink('#/settings/notifications/history', 'ประวัติแจ้งเตือน LINE (อ่านอย่างเดียว)')
          : null,
      ]),
      canSeeBilling(profile.positionCode)
        ? element('section', { className: 'card' }, [
            element('h2', { className: 'card-section-title', text: 'บัญชีโรงงาน' }),
            menuLink(
              '#/accounting',
              'ส่งออกให้ FlowAccount (ผู้ติดต่อ · สินค้า · ขาย · ค่าใช้จ่าย)'
            ),
            menuLink('#/accounting/close', 'ปิดเดือน + ไฟล์ FlowAccount ทั้งชุด'),
            menuLink('#/finance/dashboard', 'Dashboard การเงิน'),
            menuLink('#/finance/reports', 'รายงานรับ-จ่าย / ยอดยกมา'),
            menuLink(
              '#/quotations',
              canWrite(profile.positionCode, 'quotations_manage')
                ? 'ใบเสนอราคา (QT) → PO ลูกค้า'
                : 'ใบเสนอราคา (QT) — ดูอย่างเดียว'
            ),
            menuLink('#/billing', 'ใบวางบิล / รับเงิน'),
            menuLink('#/expenses', 'ค่าใช้จ่าย / เจ้าหนี้ (จ่าย Supplier · อายุหนี้)'),
            menuLink('#/settings/expense-categories', 'หมวดค่าใช้จ่าย → ผังบัญชี FlowAccount'),
            menuLink(
              '#/settings/accounting',
              'ตั้งค่าบัญชี (วงเงินอนุมัติ · ช่องทางชำระเงิน FlowAccount)'
            ),
          ])
        : element('section', { className: 'card' }, [
            element('h2', { className: 'card-section-title', text: 'บัญชีโรงงาน' }),
            canWrite(profile.positionCode, 'quotations')
              ? menuLink('#/quotations', 'ใบเสนอราคา (QT) — ทำร่าง')
              : null,
            canWrite(profile.positionCode, 'expenses_record')
              ? menuLink('#/expenses', 'ค่าใช้จ่ายโรงงาน (บันทึก · อนุมัติ)')
              : null,
            menuLink('#/settings/expense-categories', 'หมวดค่าใช้จ่าย → ผังบัญชี (ดูอย่างเดียว)'),
          ]),
      isExecutive
        ? element('section', { className: 'card' }, [
            element('h2', { className: 'card-section-title', text: 'ผู้ดูแลระบบ' }),
            menuLink('#/settings/users', 'ผู้ใช้และตำแหน่ง'),
            menuLink(
              '#/settings/import',
              'นำเข้าข้อมูลตั้งต้นจาก Excel (สาร Supplier ลูกค้า SKU BOM ห้อง ยอดยกมา)'
            ),
            menuLink('#/settings/notifications', 'การแจ้งเตือน LINE (กลุ่ม · เหตุการณ์ · ประวัติ)'),
            menuLink(
              '#/settings/audit',
              'ประวัติการแก้ไข (audit log) — ใคร ทำอะไร เมื่อไร อุปกรณ์ไหน'
            ),
            menuLink(
              '#/settings/drive-archive',
              'เก็บถาวร Google Drive (สำรองข้อมูล · รายงาน · สูตร · ไฟล์แนบ — ไม่แชร์)'
            ),
          ])
        : null,
      element('p', { className: 'muted', text: `ERP 2.0 · เวอร์ชัน ${__APP_VERSION__}` }),
    ])
  );
}
