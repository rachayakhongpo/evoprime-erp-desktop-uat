/**
 * อนุมัติคำขอส่งออก FG ด้วยมือ (ชั่วคราวจนใบส่งของเฟส 3) — ผู้จัดการโรงงาน / ผู้บริหาร (คำตอบ PR #9 ข้อ 3)
 * route: #/stock/fg-dispatches/:id
 * ตารางที่ใช้: v_fg_dispatch_requests, sku_packaging_levels, attachments + decide_fg_dispatch()
 * กติกาสำคัญ: อนุมัติแล้วระบบตัด FG ทันที · ไม่อนุมัติต้องมีเหตุผล · ห้ามอนุมัติคำขอของตัวเอง · บันทึกชื่อ เวลา อุปกรณ์
 */
import { loadAttachmentUrls } from '../../shared/api/attachments.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { photoGallery } from '../../shared/ui/photo-input.js';
import { formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { FG_DISPATCH_REASONS, formatFgQuantity } from './inventory-helpers.js';
import { APPROVAL_STATUSES } from './requisition-helpers.js';

export async function renderFgDispatchDecisionPage(container, { id }, context) {
  const { dataService } = context;
  const { profile } = context.sessionStore.getState();
  const result = await dataService.getById('v_fg_dispatch_requests', id);
  const request = result.data;
  if (!request) {
    container.append(
      subHeader({ title: 'ขอส่งออก FG', backHref: '#/' }),
      pageBody([emptyState(result.errorMessage ?? 'ไม่พบคำขอ')])
    );
    return;
  }
  const [levelResult, photos] = await Promise.all([
    dataService.list('sku_packaging_levels', { filters: [['sku_id', 'eq', request.sku_id]] }),
    loadAttachmentUrls(dataService, 'fg_dispatch_request', [id]),
  ]);
  const status = APPROVAL_STATUSES[request.status];
  const canDecide =
    canWrite(profile.positionCode, 'stock_manager_actions') &&
    request.status === 'pending_approval' &&
    request.created_by !== profile.id;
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
    const decision = await dataService.rpc('decide_fg_dispatch', {
      target_request_id: id,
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
    text: 'อนุมัติส่งออก',
    attributes: { type: 'button' },
  });
  rejectButton.addEventListener('click', () => decide(false, rejectButton));
  approveButton.addEventListener('click', () => decide(true, approveButton));
  container.append(
    subHeader({
      title: `ขอส่งออก FG ${request.lot_number}`,
      eyebrow: `${request.sku_code} · ${request.sku_name}`,
      backHref: '#/',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'card-row' }, [
          element('span', {
            text: FG_DISPATCH_REASONS.find((reason) => reason.value === request.reason)?.label,
          }),
          element('strong', {
            text: formatFgQuantity(levelResult.data ?? [], request.base_quantity),
          }),
        ]),
        element('div', {
          className: 'card-subtitle',
          text: [
            request.note,
            `ขอโดย ${request.requested_by_name ?? '-'} · ${formatThaiDateTime(request.created_at)}`,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        request.decided_at
          ? element('div', {
              className: 'muted',
              text: `${status.label} โดย ${request.decided_by_name ?? '-'} · ${formatThaiDateTime(request.decided_at)}${request.decision_note ? ` · ${request.decision_note}` : ''}`,
            })
          : null,
        photoGallery(photos),
      ]),
      request.status === 'pending_approval' && request.created_by === profile.id
        ? element('div', {
            className: 'muted',
            text: 'คำขอของคุณเอง — รอผู้จัดการ/ผู้บริหารท่านอื่นอนุมัติ',
          })
        : null,
      canDecide ? noteInput : null,
      message.element,
    ]),
    canDecide ? element('div', { className: 'action-bar' }, [rejectButton, approveButton]) : ''
  );
}
