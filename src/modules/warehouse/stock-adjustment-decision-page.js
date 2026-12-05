/**
 * อนุมัติคำขอปรับยอด (ส่วนต่างเกินเกณฑ์ เช่น > 2%) — ผู้จัดการโรงงาน / ผู้บริหาร
 * route: #/stock/adjustments/:id
 * ตารางที่ใช้: v_stock_adjustments, attachments + decide_stock_adjustment()
 * กติกาสำคัญ (Blueprint 3): บันทึกชื่อ เวลา อุปกรณ์ · ไม่อนุมัติต้องมีเหตุผล · อนุมัติคำขอของตัวเองไม่ได้
 * ตัวอย่าง: M-0008-2610-001 ระบบ 42.0 นับ 40.5 → −1.5 kg (−3.57%) สาเหตุ "ชั่งคลาดเคลื่อน" + รูป
 */
import { loadAttachmentUrls } from '../../shared/api/attachments.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { photoGallery } from '../../shared/ui/photo-input.js';
import { formatNumber, formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { ADJUSTMENT_REASONS, quantityText } from './inventory-helpers.js';

const STATUS = {
  pending_approval: { label: 'รออนุมัติ', tone: 'gold' },
  applied: { label: 'ปรับแล้ว', tone: 'teal' },
  rejected: { label: 'ไม่อนุมัติ', tone: 'red' },
};

export async function renderStockAdjustmentDecisionPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const userId = context.sessionStore.getState().profile.id;
  const result = await dataService.getById('v_stock_adjustments', id);
  const adjustment = result.data;
  if (!adjustment) {
    container.append(
      subHeader({ title: 'ปรับยอด', backHref: '#/' }),
      pageBody([emptyState(result.errorMessage ?? 'ไม่พบคำขอ')])
    );
    return;
  }
  const photos = await loadAttachmentUrls(dataService, 'stock_adjustment', [id]);
  const unit = adjustment.stock_unit ?? 'หน่วย';
  const sign = adjustment.difference_quantity > 0 ? '+' : '-';
  const canDecide =
    canWrite(position, 'stock_manager_actions') &&
    adjustment.status === 'pending_approval' &&
    adjustment.created_by !== userId;
  const noteInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'หมายเหตุ (ไม่อนุมัติต้องใส่เหตุผล)',
      'aria-label': 'หมายเหตุ',
    },
  });
  const message = createMessage();
  const decide = async (approve, button) => {
    if (!approve && !noteInput.value.trim()) return message.showError('ไม่อนุมัติต้องใส่เหตุผล');
    setBusy(button, true);
    const decision = await dataService.rpc('decide_stock_adjustment', {
      target_adjustment_id: id,
      approve,
      note: noteInput.value.trim() || null,
      device: navigator.userAgent,
    });
    setBusy(button, false);
    if (!decision.ok) return message.showError(decision.errorMessage);
    window.location.hash = '#/';
  };
  const rejectButton = element('button', {
    className: 'button is-danger is-large',
    text: 'ไม่อนุมัติ',
    attributes: { type: 'button' },
  });
  const approveButton = element('button', {
    className: 'button is-teal is-large',
    text: 'อนุมัติปรับยอด',
    attributes: { type: 'button' },
  });
  rejectButton.addEventListener('click', () => decide(false, rejectButton));
  approveButton.addEventListener('click', () => decide(true, approveButton));
  const status = STATUS[adjustment.status];

  container.append(
    subHeader({
      title: `ปรับยอด ${adjustment.lot_number}`,
      eyebrow: adjustment.material_code ?? adjustment.sku_code,
      backHref: '#/',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'card-row' }, [
          element('span', { text: 'ห้อง' }),
          element('strong', { text: adjustment.location_code }),
        ]),
        element('div', { className: 'card-row' }, [
          element('span', { text: 'ระบบ' }),
          element('strong', { text: quantityText(adjustment.system_quantity, unit) }),
        ]),
        element('div', { className: 'card-row' }, [
          element('span', { text: 'นับจริง' }),
          element('strong', { text: quantityText(adjustment.counted_quantity, unit) }),
        ]),
        element('div', {
          className: 'callout tone-gold',
          text: `ส่วนต่าง ${sign}${quantityText(Math.abs(adjustment.difference_quantity), unit)} (${sign}${formatNumber(adjustment.difference_percent)}%)`,
        }),
        element('div', {
          className: 'card-subtitle',
          text: [
            ADJUSTMENT_REASONS.find((reason) => reason.value === adjustment.reason_code)?.label,
            adjustment.note,
            `ขอโดย ${adjustment.requested_by_name ?? '-'} · ${formatThaiDateTime(adjustment.created_at)}`,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        adjustment.decided_at
          ? element('div', {
              className: 'muted',
              text: `${status.label} โดย ${adjustment.decided_by_name ?? '-'} · ${formatThaiDateTime(adjustment.decided_at)}${adjustment.decision_note ? ` · ${adjustment.decision_note}` : ''}`,
            })
          : null,
        photoGallery(photos),
      ]),
      canDecide ? noteInput : null,
      adjustment.status === 'pending_approval' && adjustment.created_by === userId
        ? element('div', {
            className: 'muted',
            text: 'คำขอของคุณเอง — รอผู้จัดการ/ผู้บริหารท่านอื่นอนุมัติ',
          })
        : null,
      message.element,
    ]),
    canDecide ? element('div', { className: 'action-bar' }, [rejectButton, approveButton]) : ''
  );
}
