/**
 * ใบรับเข้าไม่มี PO — รายละเอียด + อนุมัติ (ผู้จัดการ/ผู้บริหาร ที่ไม่ใช่ผู้บันทึก)
 * route: #/warehouse/non-po/:id
 * ตารางที่ใช้: v_non_po_receipts, v_non_po_receipt_lines + decide_non_po_receipt()
 * กติกาสำคัญ: อนุมัติ → QC เห็นการ์ดรอตรวจ · ไม่อนุมัติ (ต้องมีเหตุผล) → ยอดออกจากกักกัน Lot เป็น "ไม่ผ่าน"
 *             บันทึกชื่อ เวลา อุปกรณ์ · ต้นทุนเห็นเฉพาะผู้บริหาร R&D จัดซื้อ
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { quantityText } from './inventory-helpers.js';
import { APPROVAL_STATUSES, NON_PO_REASONS } from './requisition-helpers.js';

export async function renderNonPoReceiptPage(container, { id }, context) {
  const { dataService } = context;
  const { profile } = context.sessionStore.getState();
  const receiptResult = await dataService.getById('v_non_po_receipts', id);
  const receipt = receiptResult.data;
  if (!receipt) {
    container.append(
      subHeader({ title: 'รับเข้าไม่มี PO', backHref: '#/warehouse/receiving' }),
      pageBody([emptyState(receiptResult.errorMessage ?? 'ไม่พบใบรับ')])
    );
    return;
  }
  const lineResult = await dataService.list('v_non_po_receipt_lines', {
    filters: [['receipt_id', 'eq', id]],
    order: [['sort_order', true]],
  });
  const status = APPROVAL_STATUSES[receipt.status];
  const canDecide =
    canWrite(profile.positionCode, 'stock_manager_actions') &&
    receipt.status === 'pending_approval' &&
    receipt.created_by !== profile.id;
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
    const result = await dataService.rpc('decide_non_po_receipt', {
      target_receipt_id: id,
      approve,
      note: noteInput.value.trim() || null,
      device: navigator.userAgent,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.hash = '#/';
  };
  const rejectButton = element('button', {
    className: 'button is-danger is-large',
    text: 'ไม่อนุมัติ',
    attributes: { type: 'button' },
  });
  const approveButton = element('button', {
    className: 'button is-teal is-large',
    text: 'อนุมัติรับเข้า',
    attributes: { type: 'button' },
  });
  rejectButton.addEventListener('click', () => decide(false, rejectButton));
  approveButton.addEventListener('click', () => decide(true, approveButton));

  container.append(
    subHeader({
      title: `รับเข้าไม่มี PO ${receipt.document_number}`,
      eyebrow: NON_PO_REASONS.find((reason) => reason.value === receipt.reason_code)?.label,
      backHref: '#/warehouse/receiving',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', {
          className: 'card-subtitle',
          text: [
            receipt.reason_note,
            receipt.supplier_name,
            receipt.notes,
            `บันทึกโดย ${receipt.requested_by_name ?? '-'} · ${formatThaiDateTime(receipt.created_at)}`,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        receipt.decided_at
          ? element('div', {
              className: 'muted',
              text: `${status.label} โดย ${receipt.decided_by_name ?? '-'} · ${formatThaiDateTime(receipt.decided_at)}${receipt.decision_note ? ` · ${receipt.decision_note}` : ''}`,
            })
          : null,
      ]),
      ...(lineResult.data ?? []).map((line) =>
        element('a', { className: 'card', attributes: { href: `#/stock/lots/${line.lot_id}` } }, [
          element('div', { className: 'card-row' }, [
            element('strong', {
              text: line.material_name
                ? `${line.material_code} · ${line.material_name}`
                : line.material_code,
            }),
            element('strong', { text: quantityText(line.quantity, line.stock_unit) }),
          ]),
          element('div', {
            className: 'card-subtitle',
            text: [
              `Lot ${line.lot_number}`,
              line.container_count ? `${line.container_count} ถุง` : null,
              line.supplier_lot_number ? `Lot Supplier ${line.supplier_lot_number}` : null,
              line.expiry_date ? `หมดอายุ ${formatThaiShortDate(line.expiry_date)}` : null,
              line.unit_cost === null || line.unit_cost === undefined
                ? null
                : `ต้นทุน ${formatNumber(line.unit_cost, 4)} บาท/${line.stock_unit}`,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
        ])
      ),
      receipt.status === 'pending_approval' && receipt.created_by === profile.id
        ? element('div', {
            className: 'muted',
            text: 'รอผู้จัดการ/ผู้บริหารอนุมัติ (อนุมัติใบของตัวเองไม่ได้)',
          })
        : null,
      canDecide ? noteInput : null,
      message.element,
    ]),
    canDecide ? element('div', { className: 'action-bar' }, [rejectButton, approveButton]) : ''
  );
}
