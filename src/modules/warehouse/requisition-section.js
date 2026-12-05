/**
 * ส่วน "ใบเบิก" บนหน้าใบสั่งผลิต — สถานะเบิก (ยังไม่เบิก/บางส่วน/ครบ) · รายการใบเบิก · ปุ่มสร้างใบเบิก / ขอเบิกเสริม
 * ตารางที่ใช้: v_production_order_issue_status, v_material_requisitions + create_requisition_from_order()
 * สิทธิ์: สร้างใบเบิกตามแผน = วางแผน ผู้จัดการ ผู้บริหาร · ขอเบิกเสริม = + ฝ่ายผลิต
 * ถ้ายังไม่ได้รัน MIGRATIONS-06 (view ไม่มี) จะไม่แสดงส่วนนี้
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { ISSUE_STATUSES } from './requisition-helpers.js';
import { requisitionCard } from './requisition-list-page.js';

export async function renderRequisitionSection(order, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const [statusResult, requisitionResult] = await Promise.all([
    dataService.list('v_production_order_issue_status', {
      filters: [['production_order_id', 'eq', order.id]],
    }),
    dataService.list('v_material_requisitions', {
      filters: [['production_order_id', 'eq', order.id]],
      order: [['created_at', true]],
    }),
  ]);
  if (!requisitionResult.ok) return null;
  const issue = statusResult.data?.[0];
  const issueStatus = ISSUE_STATUSES[issue?.issue_status ?? 'none'];
  const requisitions = requisitionResult.data ?? [];
  const closed = ['shipped_closed', 'cancelled'].includes(order.status);
  const hasPlanned = requisitions.some(
    (row) => row.requisition_type === 'planned' && row.status !== 'cancelled'
  );
  const message = createMessage();
  const buttons = [];
  if (!closed && !hasPlanned && canWrite(position, 'requisitions_create')) {
    const createButton = element('button', {
      className: 'button is-accent is-compact',
      text: 'สร้างใบเบิก (BOM × Batch)',
      attributes: { type: 'button' },
    });
    createButton.addEventListener('click', async () => {
      setBusy(createButton, true);
      const result = await dataService.rpc('create_requisition_from_order', {
        target_order_id: order.id,
      });
      setBusy(createButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      await notifyEvent('requisition_created', {
        documentNumber: result.data.document_number,
        link: `#/requisitions/${result.data.id}`,
      });
      window.location.hash = `#/requisitions/${result.data.id}`;
    });
    buttons.push(createButton);
  }
  if (!closed && canWrite(position, 'requisitions_supplementary')) {
    buttons.push(
      element('a', {
        className: 'button is-compact',
        text: 'ขอเบิกเสริม',
        attributes: { href: `#/requisitions/new/${order.id}` },
      })
    );
  }
  return element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('h2', { className: 'card-section-title', text: 'ใบเบิกวัตถุดิบ' }),
      statusChip(
        issue
          ? `${issueStatus.label} (${issue.fully_issued_count}/${issue.material_count} สาร)`
          : issueStatus.label,
        issueStatus.tone
      ),
    ]),
    ...requisitions.map(requisitionCard),
    requisitions.length
      ? null
      : element('div', {
          className: 'muted',
          text: 'ยังไม่มีใบเบิก — ระบบสร้างให้อัตโนมัติเมื่อกิจกรรม "เบิก-ชั่ง" ถึงกำหนด',
        }),
    buttons.length ? element('div', { className: 'button-row' }, buttons) : null,
    message.element,
  ]);
}
