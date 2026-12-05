/**
 * รับของเข้า — รายการนัดของเข้า (mockup 10 ส่วนบน)
 * route: #/warehouse/receiving
 * ตารางที่ใช้: v_material_arrivals (นัดที่ยังรอ), goods_receipts (ใบที่กำลังรับ), inventory_settings (ปุ่ม FG ชั่วคราว)
 * ทำอะไร: "ของเข้าวันนี้ N PO" ขึ้นก่อน → นัดเลยกำหนด → นัดล่วงหน้า 7 วัน · แตะการ์ด = เริ่ม/ทำต่อการรับ
 *         ปุ่ม "รับเข้าไม่มี PO" (ชุด 6 — ต้องผู้จัดการอนุมัติก่อน QC) · "รับ FG จากแพ็ค" (ชั่วคราวจนหน้าแพ็คเฟส 3 มา)
 *         ใบรับเข้าไม่มี PO ล่าสุด (v_non_po_receipts)
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { APPROVAL_STATUSES, NON_PO_REASONS } from './requisition-helpers.js';
import {
  formatThaiShortDate,
  formatThaiTime,
  thaiDateKey,
} from '../../shared/utils/thai-format.js';

/** แบ่งนัดเป็น วันนี้ / เลยกำหนด / ล่วงหน้า ตัวอย่าง: วันนี้ 27 พ.ย. นัด 25 → เลยกำหนด */
export function groupArrivals(arrivals, today = thaiDateKey(new Date())) {
  return {
    today: arrivals.filter((arrival) => arrival.expected_date === today),
    overdue: arrivals.filter((arrival) => arrival.expected_date < today),
    upcoming: arrivals.filter((arrival) => arrival.expected_date > today),
  };
}

export async function renderReceivingListPage(container, _params, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const weekAhead = thaiDateKey(new Date(Date.now() + 7 * 86400000));
  const [arrivalResult, receiptResult, settingsResult, nonPoResult] = await Promise.all([
    dataService.list('v_material_arrivals', {
      filters: [
        ['status', 'eq', 'scheduled'],
        ['expected_date', 'lte', weekAhead],
      ],
      order: [['expected_at', true]],
    }),
    dataService.list('goods_receipts', { filters: [['status', 'eq', 'receiving']] }),
    dataService.list('inventory_settings'),
    dataService.list('v_non_po_receipts', { order: [['created_at', false]], limit: 20 }),
  ]);
  const receivingDeliveryIds = new Set(
    (receiptResult.data ?? []).map((receipt) => receipt.purchase_order_delivery_id)
  );
  const groups = groupArrivals(arrivalResult.data ?? []);
  const fgEnabled = settingsResult.data?.[0]?.manual_fg_enabled && canWrite(position, 'fg_manual');

  const card = (arrival) =>
    element(
      'a',
      {
        className: 'card is-accent',
        style: { '--card-accent': 'var(--color-teal)' },
        attributes: { href: `#/warehouse/receiving/${arrival.id}` },
      },
      [
        element('div', { className: 'card-row' }, [
          element('div', {
            className: 'card-title',
            text: `${arrival.purchase_order_number} · ${arrival.supplier_name ?? 'Supplier'}`,
          }),
          receivingDeliveryIds.has(arrival.id)
            ? statusChip('กำลังรับ', 'solid-teal')
            : statusChip(formatThaiShortDate(arrival.expected_date), 'teal'),
        ]),
        element('div', {
          className: 'card-subtitle',
          text: [
            arrival.expected_time ? `นัด ${formatThaiTime(arrival.expected_at)}` : 'นัดทั้งวัน',
            arrival.material_codes,
            arrival.notes,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        element('div', {
          className: 'card-action-hint',
          text: receivingDeliveryIds.has(arrival.id) ? 'รับต่อ →' : 'แตะเพื่อรับของ →',
        }),
      ]
    );
  const section = (title, rows) =>
    rows.length
      ? element('section', { className: 'list' }, [
          element('div', { className: 'section-heading' }, [
            element('h2', { className: 'section-heading-title', text: title }),
          ]),
          ...rows.map(card),
        ])
      : null;

  container.append(
    subHeader({
      title: 'รับของเข้า',
      eyebrow: `ของเข้าวันนี้ ${groups.today.length} PO`,
      backHref: '#/',
      actions: [
        element('a', {
          className: 'button is-compact',
          text: 'สต็อก',
          attributes: { href: '#/stock' },
        }),
      ],
    }),
    pageBody([
      element('div', { className: 'button-row' }, [
        canWrite(position, 'non_po_receipts')
          ? element('a', {
              className: 'button',
              text: '+ รับเข้าไม่มี PO',
              attributes: { href: '#/warehouse/non-po/new' },
            })
          : null,
        fgEnabled
          ? element('a', {
              className: 'button',
              text: '+ รับ FG จากแพ็ค (ชั่วคราว)',
              attributes: { href: '#/warehouse/fg/receive' },
            })
          : null,
      ]),
      renderNonPoSection(nonPoResult.data ?? []),
      section('วันนี้', groups.today),
      section('เลยกำหนด', groups.overdue),
      section('ล่วงหน้า 7 วัน', groups.upcoming),
      (arrivalResult.data ?? []).length === 0
        ? emptyState(arrivalResult.ok ? 'ยังไม่มีนัดของเข้า' : arrivalResult.errorMessage)
        : null,
    ])
  );
}

/** ใบรับเข้าไม่มี PO ที่รออนุมัติ + ล่าสุด (สูงสุด 5 ใบ) */
function renderNonPoSection(receipts) {
  const visible = receipts.filter(
    (receipt, index) => receipt.status === 'pending_approval' || index < 5
  );
  if (!visible.length) return null;
  return element('section', { className: 'list' }, [
    element('div', { className: 'section-heading' }, [
      element('h2', { className: 'section-heading-title', text: 'รับเข้าไม่มี PO' }),
    ]),
    ...visible.map((receipt) =>
      element(
        'a',
        { className: 'card', attributes: { href: `#/warehouse/non-po/${receipt.id}` } },
        [
          element('div', { className: 'card-row' }, [
            element('div', { className: 'card-title', text: receipt.document_number }),
            statusChip(
              APPROVAL_STATUSES[receipt.status].label,
              APPROVAL_STATUSES[receipt.status].tone
            ),
          ]),
          element('div', {
            className: 'card-subtitle',
            text: [
              NON_PO_REASONS.find((reason) => reason.value === receipt.reason_code)?.label,
              `${receipt.line_count} รายการ`,
              formatThaiShortDate(receipt.created_at),
            ].join(' · '),
          }),
        ]
      )
    ),
  ]);
}
