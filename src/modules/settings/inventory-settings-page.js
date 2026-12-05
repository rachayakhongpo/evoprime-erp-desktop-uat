/**
 * ตั้งค่าคลัง — ตั้งค่า → ตั้งค่าคลัง (แก้ได้เฉพาะผู้บริหาร · ตำแหน่งอื่นดูได้)
 * route: #/settings/inventory
 * ตาราง: inventory_settings (แถวเดียว)
 *  - เกณฑ์ปรับยอดที่คลังบันทึกเองได้ (%) ค่าเริ่มต้น 2 · เกิน = ผู้จัดการ/ผู้บริหารอนุมัติ
 *  - สร้างใบเบิกอัตโนมัติล่วงหน้า (วันทำการ 0-3) ค่าเริ่มต้น 1 (ชุด 7 · ไม่นับวันอาทิตย์)
 *  - เกณฑ์ชั่งต่างจากเป้า ± % ค่าเริ่มต้น 1 (ชุด 8 ผลิต)
 *  - เตือนใกล้หมดอายุล่วงหน้า (วัน) ค่าเริ่มต้น 60
 *  - ปุ่ม FG ชั่วคราว (รับ FG จากแพ็ค / ส่งออก FG) — ปิดเมื่อหน้าแพ็ค/ใบส่งของเฟส 3 มา
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';

const FIELDS = [
  {
    name: 'adjustment_auto_approve_percent',
    label: 'ปรับยอด: ส่วนต่างที่คลังบันทึกเองได้ (%)',
    type: 'number',
    min: 0,
    required: true,
    hint: 'เช่น 2 → ระบบ 42.0 นับ 41.5 (1.19%) คลังบันทึกเองได้ · นับ 40.5 (3.57%) ต้องอนุมัติ',
  },
  {
    name: 'requisition_lead_days',
    label: 'สร้างใบเบิกอัตโนมัติล่วงหน้า (วันทำการ 0-3)',
    type: 'integer',
    min: 0,
    required: true,
    hint: '1 = สร้างวันก่อนงาน "เบิก-ชั่ง" (ไม่นับวันอาทิตย์) · 0 = วันเดียวกัน',
  },
  {
    name: 'weighing_tolerance_percent',
    label: 'ชั่ง: ต่างจากเป้าได้ ± (%) ไม่ต้องใส่เหตุผล',
    type: 'number',
    min: 0,
    required: true,
    hint: 'เช่น 1 → เป้า 122.4 kg ชั่ง 123.9 (+1.23%) ต้องใส่เหตุผล',
  },
  {
    name: 'yield_alert_percent',
    label: 'ปิด Batch: แจ้งเตือนเมื่อ Yield ต่ำกว่า (%)',
    type: 'number',
    min: 0,
    required: true,
    hint: 'เช่น 95 → ได้ 18,800 จากเป้า 20,000 (94%) แจ้งไลน์ "Yield ต่ำกว่าเกณฑ์"',
  },
  {
    name: 'usage_variance_alert_percent',
    label: 'รายงานใช้สารจริง vs สูตร: เตือนเมื่อต่างเกิน ± (%)',
    type: 'number',
    min: 0.1,
    required: true,
    hint: 'เช่น 2 → สูตร 100 kg ใช้จริง 102.5 kg (+2.5%) ขึ้นสีแดงในรายงาน',
  },
  {
    name: 'waste_photo_threshold_percent',
    label: 'ปิด Batch: ของเสียรวมเกิน (%) ต้องมีรูปทุกรายการ',
    type: 'number',
    min: 0,
    required: true,
    hint: 'เช่น 1 → ซองเสีย 300 จาก 20,000 (1.5%) ต้องถ่ายรูปของเสีย',
  },
  {
    name: 'fg_label_mode',
    label: 'ป้าย QR สินค้า FG',
    type: 'select',
    required: true,
    options: [
      { value: 'per_carton', label: 'ต่อลัง (1 ป้ายต่อลัง)' },
      { value: 'per_lot', label: 'ต่อ Lot (1 ป้ายต่อ Lot)' },
    ],
  },
  {
    name: 'near_expiry_days',
    label: 'เตือนใกล้หมดอายุล่วงหน้า (วัน)',
    type: 'integer',
    min: 0,
    required: true,
  },
  {
    name: 'manual_fg_enabled',
    label: 'เปิดปุ่ม FG ชั่วคราว (รับ FG / ส่งออก FG ด้วยมือ) — ปกติปิด ใช้หน้าแพ็ค/ใบส่งของแทน',
    type: 'checkbox',
  },
];

export async function renderInventorySettingsPage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'inventory_settings'
  );
  const result = await dataService.list('inventory_settings');
  const settings = result.data?.[0];
  if (!settings) {
    container.append(
      subHeader({ title: 'ตั้งค่าคลัง', backHref: '#/settings' }),
      pageBody([emptyState(result.errorMessage ?? 'ยังไม่ได้รัน MIGRATIONS-05')])
    );
    return;
  }
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true } },
    FIELDS.map((field) => createFormField({ ...field, readOnly: !writable }, settings[field.name]))
  );
  if (!writable) form.querySelectorAll('input').forEach((input) => (input.disabled = true));
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึก',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    const values = readFormValues(form, FIELDS);
    const error = validateFieldValues(FIELDS, values);
    if (error) return message.showError(error);
    if (values.waste_photo_threshold_percent > 100)
      return message.showError('เกณฑ์รูปของเสียต้องไม่เกิน 100%');
    if (values.yield_alert_percent > 100) return message.showError('เกณฑ์ Yield ต้องไม่เกิน 100%');
    if (values.adjustment_auto_approve_percent > 100)
      return message.showError('เกณฑ์ต้องไม่เกิน 100%');
    if (values.requisition_lead_days > 3)
      return message.showError('สร้างใบเบิกล่วงหน้าได้ไม่เกิน 3 วันทำการ');
    setBusy(saveButton, true);
    const saved = await dataService.update('inventory_settings', settings.id, values);
    setBusy(saveButton, false);
    if (!saved.ok) return message.showError(saved.errorMessage);
    message.showSuccess('บันทึกแล้ว');
  });
  container.append(
    subHeader({ title: 'ตั้งค่าคลัง', eyebrow: 'ตั้งค่า', backHref: '#/settings' }),
    pageBody([
      element('section', { className: 'card' }, [form]),
      writable ? null : element('div', { className: 'muted', text: 'แก้ได้เฉพาะผู้บริหาร' }),
      message.element,
    ]),
    writable ? element('div', { className: 'action-bar' }, [saveButton]) : ''
  );
}
