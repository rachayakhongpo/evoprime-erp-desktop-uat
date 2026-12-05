/**
 * ปุ่ม/ฟอร์มบนหน้าใบสั่งผลิต (แยกจาก production-order-detail-page.js ให้ไฟล์ไม่ยาวเกิน)
 * ทำอะไร: เปลี่ยนสถานะ (+ยกเลิกพร้อมเหตุผล) · เลื่อนทั้งชุด N วัน · เพิ่มหมายเหตุในไทม์ไลน์
 * กติกาสำคัญ: สถานะเปลี่ยนผ่าน change_production_order_status() เท่านั้น · เรียกจุดแจ้งเตือน LINE ทุกครั้ง
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import {
  PRODUCTION_ORDER_STATUSES,
  statusLabel,
} from '../../shared/constants/production-order-status.js';
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';

export async function changeStatus(order, action, reason, button, context, reload) {
  const confirmText = action.isCancel
    ? `ยกเลิก ${order.document_number}?`
    : `เปลี่ยน ${order.document_number} เป็น "${PRODUCTION_ORDER_STATUSES[action.status].label}"?`;
  if (!window.confirm(confirmText)) return;
  setBusy(button, true);
  const result = await context.dataService.rpc('change_production_order_status', {
    target_order_id: order.id,
    new_status: action.status,
    reason,
  });
  setBusy(button, false);
  if (!result.ok) return window.alert(result.errorMessage);
  await notifyEvent(
    action.isCancel ? 'production_order_cancelled' : 'production_order_status_changed',
    {
      documentNumber: order.document_number,
      link: `#/production-orders/${order.id}`,
      message: `${statusLabel(order.status)} → ${statusLabel(action.status)}`,
    }
  );
  reload();
}

export function renderOtherActions(order, actions, context, reload) {
  const reasonInput = element('textarea', {
    attributes: { placeholder: 'เหตุผล (บังคับเมื่อยกเลิก)', 'aria-label': 'เหตุผล' },
  });
  const message = createMessage();
  const buttons = actions.map((action) => {
    const button = element('button', {
      className: action.isCancel ? 'button is-danger is-compact' : 'button is-compact',
      text: action.label,
      attributes: { type: 'button' },
    });
    button.addEventListener('click', () => {
      if (action.isCancel && !reasonInput.value.trim())
        return message.showError('กรอกเหตุผลการยกเลิกก่อน');
      changeStatus(order, action, reasonInput.value.trim() || null, button, context, reload);
    });
    return button;
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'button is-compact', text: 'เปลี่ยนสถานะอื่น / ยกเลิก' }),
    element('div', { className: 'form' }, [
      element('label', { className: 'field' }, [reasonInput]),
      ...buttons,
      message.element,
    ]),
  ]);
}

export function renderShiftControl(orderId, context, reload) {
  const daysInput = element('input', {
    attributes: { type: 'number', inputmode: 'numeric', step: '1', 'aria-label': 'เลื่อนกี่วัน' },
  });
  daysInput.value = '1';
  const button = element('button', {
    className: 'button is-compact',
    text: 'เลื่อนทั้งชุด',
    attributes: { type: 'button' },
  });
  const message = createMessage();
  button.addEventListener('click', async () => {
    const days = Number.parseInt(daysInput.value, 10);
    if (!Number.isInteger(days) || days === 0)
      return message.showError('กรอกจำนวนวัน (ติดลบ = เลื่อนเร็วขึ้น)');
    setBusy(button, true);
    const result = await context.dataService.rpc('shift_production_order_activities', {
      target_order_id: orderId,
      shift_by: `${days} days`,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('div', { className: 'field-grid' }, [
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'เลื่อนการ์ดที่ยังไม่เสร็จ (วัน)' }),
      daysInput,
    ]),
    element('div', { className: 'field', style: { 'justify-content': 'flex-end' } }, [button]),
    message.element,
  ]);
}

export function renderNoteForm(orderId, context, reload) {
  const noteInput = element('input', {
    attributes: { type: 'text', placeholder: 'เพิ่มหมายเหตุในไทม์ไลน์', 'aria-label': 'หมายเหตุ' },
  });
  const button = element('button', {
    className: 'button is-compact',
    text: 'บันทึก',
    attributes: { type: 'button' },
  });
  const message = createMessage();
  button.addEventListener('click', async () => {
    if (!noteInput.value.trim()) return;
    setBusy(button, true);
    const result = await context.dataService.insert('production_order_events', {
      production_order_id: orderId,
      event_type: 'note',
      note: noteInput.value.trim(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('div', { className: 'form' }, [
    element('div', { className: 'field-grid', style: { 'grid-template-columns': '1fr auto' } }, [
      element('label', { className: 'field' }, [noteInput]),
      button,
    ]),
    message.element,
  ]);
}
