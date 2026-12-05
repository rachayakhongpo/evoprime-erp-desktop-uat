/**
 * ฟอร์ม "เปิดกลับ" สำหรับเอกสารที่ระบบปิดอัตโนมัติ (ชุด 12) — ผู้บริหารเท่านั้น + เหตุผลบังคับ
 * ใช้กับ: PO ลูกค้า (reopen_customer_po) · ใบสั่งผลิต (reopen_production_order) · งาน R&D ที่ปิดแล้ว (reopen_rd_project ชุด 26)
 * กติกาสำคัญ: เหตุผลลงไทม์ไลน์ + audit ที่ฐานข้อมูล · ฐานข้อมูลตรวจสิทธิ์ซ้ำ
 */
import { element } from './dom.js';
import { createMessage, setBusy } from './form-helpers.js';

/**
 * @param {{ title: string, buttonText: string, rpcName: string, buildArgs: (reason: string) => object, context: object, reload: () => void }} options
 */
export function reopenForm({ title, buttonText, rpcName, buildArgs, context, reload }) {
  const message = createMessage();
  const reason = element('input', {
    attributes: { type: 'text', 'aria-label': 'เหตุผลเปิดกลับ', placeholder: 'เหตุผล (บังคับ)' },
  });
  const button = element('button', {
    className: 'button is-compact',
    text: buttonText,
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!reason.value.trim()) return message.showError('ใส่เหตุผลการเปิดกลับ');
    setBusy(button, true);
    const result = await context.dataService.rpc(rpcName, buildArgs(reason.value.trim()));
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'button is-compact', text: title }),
    element('div', { className: 'form' }, [reason, button, message.element]),
  ]);
}
