/**
 * แผนจองสาร — วางแผนใช้สารหลายรอบ (Blueprint 4.4)
 * route: #/planning/reservations
 * ลำดับบนหน้า: ยอดสารที่ถูกกันไว้ต่อสาร (จอง + ใบสั่งผลิตที่ยังไม่ผลิต) → สารที่ขาด → สร้างใบขอซื้อ
 *              → ฟอร์มจองใหม่ → การจองแยกรอบ
 * ตารางที่ใช้: v_material_planning_requirements, material_reservations, v_reservation_material_requirements,
 *              convert_reservation_to_production_order()
 * กติกาสำคัญ:
 *  - ยอดพร้อมวางแผน = สต็อกใช้ได้ − ยอดกันไว้ · สต็อกมาในเฟส 2 → ตอนนี้แสดงยอดกันไว้ + วันที่ต้องใช้เร็วสุด
 *  - สารแสดงเป็น Code (วางแผนไม่เห็นชื่อจริง — Blueprint 11.2)
 *  - จอง/แปลง/ยกเลิก: วางแผน ผู้บริหาร · ยกเลิกต้องมีเหตุผล
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { createAction, pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { renderShortageRequestSection } from './shortage-request-section.js';

const RESERVATION_STATUSES = {
  reserved: { label: 'จองอยู่', tone: 'purple' },
  converted: { label: 'เป็นใบสั่งผลิตแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
};

/** จัดกลุ่มการจองตามรอบ (รอบใหม่ขึ้นก่อน) ตัวอย่าง: [{round 1}, {round 2}, {round 1}] → [[2: 1 ใบ], [1: 2 ใบ]] */
export function groupReservationsByRound(reservations) {
  const groups = new Map();
  for (const reservation of reservations) {
    if (!groups.has(reservation.reservation_round)) groups.set(reservation.reservation_round, []);
    groups.get(reservation.reservation_round).push(reservation);
  }
  return [...groups.entries()]
    .sort(([first], [second]) => second - first)
    .map(([round, items]) => ({ round, items }));
}

/** รอบถัดไปที่แนะนำ = รอบล่าสุดที่ยังมีการจองอยู่ หรือ 1 */
export function suggestReservationRound(reservations) {
  const openRounds = reservations
    .filter((reservation) => reservation.status === 'reserved')
    .map((reservation) => reservation.reservation_round);
  return openRounds.length
    ? Math.max(...openRounds)
    : Math.max(0, ...reservations.map((reservation) => reservation.reservation_round)) + 1;
}

export async function renderReservationsPage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'material_reservations'
  );
  const reload = () => {
    container.replaceChildren();
    renderReservationsPage(container, {}, context);
  };
  const [totals, reservationResult, requirementResult] = await Promise.all([
    dataService.list('v_material_planning_requirements', { order: [['material_code', true]] }),
    dataService.list('material_reservations', {
      select: '*, skus(code, name)',
      order: [['created_at', false]],
      limit: 200,
    }),
    dataService.list('v_reservation_material_requirements', {
      filters: [['status', 'eq', 'reserved']],
    }),
  ]);
  const reservations = reservationResult.data ?? [];
  const requirementsByReservation = {};
  for (const row of requirementResult.data ?? [])
    (requirementsByReservation[row.reservation_id] ??= []).push(row);

  const totalsCard = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ยอดสารที่ถูกกันไว้' }),
    element('div', {
      className: 'muted',
      text: 'จอง + ใบสั่งผลิตที่ยังไม่เริ่มผลิต · ยอดพร้อมวางแผน (หักสต็อก) เปิดใช้ในเฟส 2',
    }),
    ...(totals.data ?? []).map((row) =>
      element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
        element('span', { text: row.material_code, style: { 'font-weight': '700' } }),
        element('span', {
          text: `จอง ${formatNumber(row.reserved_quantity)} · ใบสั่ง ${formatNumber(row.production_order_quantity)} ${row.stock_unit}`,
        }),
        element('span', {
          className: 'muted',
          text: row.earliest_needed_by ? `ใช้ ${formatThaiShortDate(row.earliest_needed_by)}` : '',
        }),
      ])
    ),
    (totals.data ?? []).length === 0
      ? element('div', {
          className: 'card-subtitle',
          text: totals.ok ? 'ยังไม่มียอดกันไว้' : totals.errorMessage,
        })
      : null,
  ]);

  const roundSections = groupReservationsByRound(reservations).map((group) =>
    element('section', { className: 'list' }, [
      element('div', { className: 'section-heading' }, [
        element('h2', { className: 'section-heading-title', text: `รอบที่ ${group.round}` }),
      ]),
      ...group.items.map((reservation) =>
        renderReservationCard(
          reservation,
          requirementsByReservation[reservation.id] ?? [],
          writable,
          context,
          reload
        )
      ),
    ])
  );

  const createSection = writable
    ? await renderNewReservationForm(reservations, context, reload)
    : null;
  container.append(
    subHeader({
      title: 'แผนจองสาร',
      eyebrow: 'วางแผน',
      backHref: '#/planning',
      actions: [createSection && createAction('+ จองสารรอบใหม่', createSection)],
    }),
    pageBody([
      totalsCard,
      await renderShortageRequestSection(context),
      createSection,
      ...roundSections,
      reservations.length === 0 ? emptyState('ยังไม่มีการจอง') : null,
    ])
  );
}

function renderReservationCard(reservation, requirements, writable, context, reload) {
  const status = RESERVATION_STATUSES[reservation.status];
  const card = element(
    'div',
    {
      className: 'card',
      dataset: {
        pageSearchText: [reservation.skus?.code, reservation.skus?.name, status.label]
          .filter(Boolean)
          .join(' '),
      },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${reservation.skus?.code} · ${reservation.planned_batch_count} Batch`,
        }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          reservation.skus?.name,
          reservation.needed_by ? `ต้องใช้ ${formatThaiShortDate(reservation.needed_by)}` : null,
          reservation.cancel_reason,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
      ...requirements.map((row) =>
        element('div', {
          className: 'muted',
          text: `${row.material_code} ${formatNumber(row.required_quantity)} ${row.stock_unit}`,
        })
      ),
      reservation.converted_production_order_id
        ? element('a', {
            className: 'card-action-hint',
            text: 'ดูใบสั่งผลิต →',
            attributes: {
              href: `#/production-orders/${reservation.converted_production_order_id}`,
            },
          })
        : null,
    ]
  );
  if (writable && reservation.status === 'reserved') {
    const message = createMessage();
    const convertButton = element('button', {
      className: 'button is-primary is-compact',
      text: 'แปลงเป็นใบสั่งผลิต',
      attributes: { type: 'button' },
    });
    const cancelButton = element('button', {
      className: 'button is-danger is-compact',
      text: 'ยกเลิกการจอง',
      attributes: { type: 'button' },
    });
    convertButton.addEventListener('click', async () => {
      if (!window.confirm('สร้างใบสั่งผลิตจากการจองนี้?')) return;
      setBusy(convertButton, true);
      const result = await context.dataService.rpc('convert_reservation_to_production_order', {
        target_reservation_id: reservation.id,
      });
      setBusy(convertButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      window.location.hash = `#/production-orders/${result.data.id}`;
    });
    cancelButton.addEventListener('click', async () => {
      const reason = window.prompt('เหตุผลการยกเลิกการจอง');
      if (!reason?.trim()) return;
      setBusy(cancelButton, true);
      const result = await context.dataService.update('material_reservations', reservation.id, {
        status: 'cancelled',
        cancel_reason: reason.trim(),
      });
      setBusy(cancelButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    card.append(
      element('div', { className: 'button-row' }, [cancelButton, convertButton]),
      message.element
    );
  }
  return card;
}

async function renderNewReservationForm(reservations, context, reload) {
  const [skus, boms] = await Promise.all([
    context.dataService.list('skus', {
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    context.dataService.list('boms', { filters: [['status', 'eq', 'active']] }),
  ]);
  const bomBySku = Object.fromEntries((boms.data ?? []).map((bom) => [bom.sku_id, bom]));
  const fields = [
    {
      name: 'reservation_round',
      label: 'รอบที่',
      type: 'integer',
      min: 1,
      required: true,
      defaultValue: suggestReservationRound(reservations),
    },
    {
      name: 'sku_id',
      label: 'SKU (ต้องมี BOM ใช้งาน)',
      type: 'select',
      required: true,
      options: (skus.data ?? [])
        .filter((sku) => bomBySku[sku.id])
        .map((sku) => ({ value: sku.id, label: `${sku.code} · ${sku.name}` })),
    },
    {
      name: 'planned_batch_count',
      label: 'จำนวน Batch',
      type: 'integer',
      min: 1,
      required: true,
      defaultValue: 1,
    },
    { name: 'needed_by', label: 'ต้องใช้สารภายใน', type: 'date' },
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
  ];
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true } },
    fields.map((field) => createFormField(field, field.defaultValue))
  );
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary is-compact',
    text: 'จองสาร',
    attributes: { type: 'submit' },
  });
  form.append(message.element, button);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const values = readFormValues(form, fields);
    const errorMessage = validateFieldValues(fields, values);
    if (errorMessage) return message.showError(errorMessage);
    setBusy(button, true);
    const result = await context.dataService.insert('material_reservations', {
      ...values,
      bom_id: bomBySku[values.sku_id].id,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element(
    'section',
    { className: 'card page-create-section', attributes: { hidden: true } },
    [form]
  );
}
