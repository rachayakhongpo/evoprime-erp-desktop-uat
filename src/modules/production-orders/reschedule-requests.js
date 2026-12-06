/**
 * คำขอเลื่อนแผน (Blueprint 4.3 "ฝ่ายอื่นขอเลื่อน") — ส่วนบนหน้าใบสั่งผลิต + ตัวช่วยตัดสิน
 * ทำอะไร:
 *  - คลัง/จัดซื้อ/ผลิต: ฟอร์ม "ขอเลื่อน" (เลือกขั้นที่เริ่มเลื่อน · กี่วัน · เหตุผล)
 *  - วางแผน/ผู้บริหาร: เห็นคำขอที่รอ → "อนุมัติ (เลื่อนทั้งชุด)" หรือ "ไม่อนุมัติ"
 * ตารางที่ใช้: plan_reschedule_requests, v_reschedule_requests, decide_reschedule_request()
 * กติกาสำคัญ: การตัดสินบันทึกชื่อ เวลา อุปกรณ์ (CLAUDE.md ข้อ 5) — อุปกรณ์ = user agent ของเครื่องที่กด
 */
import { PLAN_ACTIVITY_TYPES } from '../../shared/constants/plan-activity-types.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { formatThaiShortDate } from '../../shared/utils/thai-format.js';

const DAY_IN_MILLISECONDS = 24 * 60 * 60 * 1000;
export const REQUEST_STATUSES = {
  pending: { label: 'รอตัดสิน', tone: 'gold' },
  approved: { label: 'อนุมัติแล้ว', tone: 'teal' },
  rejected: { label: 'ไม่อนุมัติ', tone: 'red' },
};

/**
 * ข้อความคำขอ (แบบการ์ด mockup 01)
 * ตัวอย่าง: "วิชัย: เครื่องผสม L2 ซ่อม · ขอเลื่อนผสม MO-2569-0001 +1 วัน ไป 7 พ.ย."
 */
export function describeRescheduleRequest(request) {
  const step = request.from_activity_type
    ? PLAN_ACTIVITY_TYPES[request.from_activity_type].label
    : 'ทั้งชุด';
  const sign = request.shift_days > 0 ? '+' : '';
  const newDate = request.from_activity_start
    ? ` ไป ${formatThaiShortDate(new Date(new Date(request.from_activity_start).getTime() + request.shift_days * DAY_IN_MILLISECONDS))}`
    : '';
  const requester = request.requester_nickname || request.requester_name || 'ไม่ทราบชื่อ';
  return `${requester}: ${request.reason} · ขอเลื่อน${step} ${request.production_order_number} ${sign}${request.shift_days} วัน${newDate}`;
}

/** ตัดสินคำขอ (ส่งอุปกรณ์ที่กดไปบันทึกด้วย) */
export function decideRescheduleRequest(context, requestId, approve, note = null) {
  return context.dataService.rpc('decide_reschedule_request', {
    target_request_id: requestId,
    approve,
    note,
    device: typeof navigator === 'undefined' ? null : navigator.userAgent,
  });
}

/** ส่วนคำขอเลื่อนบนหน้าใบสั่งผลิต */
export function renderRescheduleSection({ order, activities, requests, context, reload }) {
  const profile = context.sessionStore.getState().profile;
  const position = profile.realPositionCode ?? profile.positionCode;
  const canRequest =
    canWrite(position, 'plan_reschedule_requests') &&
    !['shipped_closed', 'cancelled'].includes(order.status);
  const canDecide = canWrite(position, 'reschedule_decision');
  if (!canRequest && requests.length === 0) return null;

  const section = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'คำขอเลื่อนแผน' }),
  ]);
  for (const request of requests) {
    const status = REQUEST_STATUSES[request.status];
    const card = element('div', { className: 'list' }, [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'card-subtitle', text: describeRescheduleRequest(request) }),
        statusChip(status.label, status.tone),
      ]),
    ]);
    if (canDecide && request.status === 'pending') {
      const message = createMessage();
      const approveButton = element('button', {
        className: 'button is-primary is-compact',
        text: 'อนุมัติ (เลื่อนทั้งชุด)',
        attributes: { type: 'button' },
      });
      const rejectButton = element('button', {
        className: 'button is-danger is-compact',
        text: 'ไม่อนุมัติ',
        attributes: { type: 'button' },
      });
      approveButton.addEventListener('click', async () => {
        setBusy(approveButton, true);
        const result = await decideRescheduleRequest(context, request.id, true);
        setBusy(approveButton, false);
        if (!result.ok) return message.showError(result.errorMessage);
        reload();
      });
      rejectButton.addEventListener('click', async () => {
        const note = window.prompt('เหตุผลที่ไม่อนุมัติ (ไม่บังคับ)') ?? null;
        setBusy(rejectButton, true);
        const result = await decideRescheduleRequest(context, request.id, false, note);
        setBusy(rejectButton, false);
        if (!result.ok) return message.showError(result.errorMessage);
        reload();
      });
      card.append(
        element('div', { className: 'button-row' }, [rejectButton, approveButton]),
        message.element
      );
    }
    section.append(card);
  }
  if (canRequest) section.append(renderRequestForm(order, activities, context, reload));
  return section;
}

function renderRequestForm(order, activities, context, reload) {
  const stepSelect = element('select', { attributes: { 'aria-label': 'เริ่มเลื่อนตั้งแต่ขั้น' } }, [
    element('option', { text: 'ทุกขั้นที่ยังไม่เสร็จ', attributes: { value: '' } }),
    ...activities
      .filter((activity) => activity.status === 'planned')
      .map((activity) =>
        element('option', {
          text: `${PLAN_ACTIVITY_TYPES[activity.activity_type].label}${activity.room_code ? ` ห้อง ${activity.room_code}` : ''} · ${formatThaiShortDate(activity.planned_start)}`,
          attributes: { value: activity.id },
        })
      ),
  ]);
  const daysInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'numeric',
      step: '1',
      min: '-60',
      max: '60',
      'aria-label': 'เลื่อนกี่วัน',
    },
  });
  daysInput.value = '1';
  const reasonInput = element('textarea', {
    attributes: { placeholder: 'เหตุผล เช่น เครื่องผสม L2 ซ่อมถึง 15:00', 'aria-label': 'เหตุผล' },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary is-compact',
    text: 'ส่งคำขอเลื่อน',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    const shiftDays = Number.parseInt(daysInput.value, 10);
    if (!Number.isInteger(shiftDays) || shiftDays === 0)
      return message.showError('กรอกจำนวนวันที่ไม่ใช่ 0 (ติดลบ = ขอเร็วขึ้น)');
    if (!reasonInput.value.trim()) return message.showError('กรอกเหตุผล');
    setBusy(button, true);
    const result = await context.dataService.insert('plan_reschedule_requests', {
      production_order_id: order.id,
      from_activity_id: stepSelect.value || null,
      shift_days: shiftDays,
      reason: reasonInput.value.trim(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', {}, [
    element('summary', { className: 'button is-compact', text: 'ขอเลื่อนแผน' }),
    element('div', { className: 'form' }, [
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'เริ่มเลื่อนตั้งแต่ขั้น' }),
        stepSelect,
      ]),
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'เลื่อนกี่วัน' }),
        daysInput,
      ]),
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'เหตุผล' }),
        reasonInput,
      ]),
      message.element,
      button,
    ]),
  ]);
}
