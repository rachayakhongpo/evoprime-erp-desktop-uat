/**
 * ตั้งค่าบัญชีโรงงาน — เฟส 3.5 ชุด B
 * route: #/settings/accounting (ผู้บริหาร + หัวหน้าบัญชี แก้ได้ · ตำแหน่งอื่นดูได้ — ชุด 27)
 * ตารางที่ใช้: accounting_settings (1 แถว)
 * กติกาสำคัญ:
 *  - วงเงินค่าใช้จ่าย: ยอดรวม (รวม VAT) เกินวงเงิน → รอผู้จัดการโรงงาน/ผู้บริหารอนุมัติก่อนจ่าย (เริ่มต้น 5,000 บาท)
 *  - ชื่อช่องทางชำระเงินต้องตรงกับที่ตั้งไว้ใน FlowAccount ทุกตัวอักษร (คอลัมน์ "วิธีชำระ" ในไฟล์ค่าใช้จ่าย)
 *    ตัวอย่าง: โอน → "ธนาคารกสิกรไทย บัญชีที่ 1"
 *  - ชุด 26: เปิด/ปิด "มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต" (การ์ดงาน + แถบเตือนใบสั่งผลิต · เตือนเท่านั้น ไม่บล็อก)
 *  - ชุด 27: วงเงินอนุมัติจ่ายของหัวหน้าบัญชี (ต่อบิล ยอดจ่ายสุทธิ) เช่น 50,000 → บิล 64,200 ผู้บริหารอนุมัติเท่านั้น
 *           สวิตช์ "ล็อกเริ่มผลิตจนกว่ามัดจำเข้า" (ค่าเริ่มต้นปิด) — เปิดแล้วใบสั่งผลิตเริ่มผลิตไม่ได้ (ฐานข้อมูลบังคับ)
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';

const FIELDS = [
  ['expense_approval_limit', 'วงเงินค่าใช้จ่ายที่ต้องอนุมัติ (บาท รวม VAT)', 'number'],
  // ชุด 27 — ยังไม่ได้รัน SQL ชุด 27 จะไม่มีคอลัมน์ → ไม่แสดง (ดู optional)
  [
    'payment_approval_limit',
    'วงเงินหัวหน้าบัญชีอนุมัติจ่ายต่อบิล (บาท) — เกินนี้ผู้บริหารอนุมัติ',
    'number',
    { optional: true },
  ],
  ['channel_transfer', 'ช่องทางใน FlowAccount — โอน', 'text'],
  ['channel_cash', 'ช่องทางใน FlowAccount — เงินสด', 'text'],
  ['channel_cheque', 'ช่องทางใน FlowAccount — เช็ค', 'text'],
  ['channel_other', 'ช่องทางใน FlowAccount — อื่น ๆ', 'text'],
];

export async function renderAccountingSettingsPage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'accounting_settings'
  );
  const result = await dataService.list('accounting_settings', { limit: 1 });
  const settings = result.data?.[0];
  if (!settings) {
    container.append(
      subHeader({ title: 'ตั้งค่าบัญชี', backHref: '#/settings' }),
      pageBody([emptyState(result.errorMessage ?? 'ยังไม่ได้รัน SQL ชุด 14')])
    );
    return;
  }
  const message = createMessage();
  const inputs = FIELDS.filter(
    ([key, , , options]) => !options?.optional || Object.hasOwn(settings, key)
  ).map(([key, label, type]) => {
    const input = element('input', {
      attributes: {
        type,
        'aria-label': label,
        disabled: !writable,
        ...(type === 'number' ? { min: '0', step: '0.01', inputmode: 'decimal' } : {}),
      },
    });
    input.value = settings[key] ?? '';
    return { key, type, input, label };
  });
  // สวิตช์เตือนมัดจำ (ชุด 26) — ยังไม่ได้รัน SQL ชุด 26 จะไม่มีคอลัมน์ → ไม่แสดง
  const hasDepositHold = Object.hasOwn(settings, 'deposit_hold_enabled');
  const depositHold = element('input', {
    attributes: { type: 'checkbox', 'aria-label': 'เตือนมัดจำยังไม่เข้า', disabled: !writable },
  });
  depositHold.checked = settings.deposit_hold_enabled !== false;
  // ล็อกเริ่มผลิต (ชุด 27) — มีผลเมื่อเปิดเตือนมัดจำด้วย
  const hasProductionLock = Object.hasOwn(settings, 'deposit_production_lock_enabled');
  const productionLock = element('input', {
    attributes: {
      type: 'checkbox',
      'aria-label': 'ล็อกเริ่มผลิตจนกว่ามัดจำเข้า',
      disabled: !writable,
    },
  });
  productionLock.checked = settings.deposit_production_lock_enabled === true;
  const saveButton = element('button', {
    className: 'button is-primary is-large',
    text: 'บันทึก',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    const values = {};
    for (const { key, type, input, label } of inputs) {
      if (!input.value.trim()) return message.showError(`ใส่ ${label}`);
      values[key] = type === 'number' ? Number(input.value) : input.value.trim();
    }
    if (hasDepositHold) values.deposit_hold_enabled = depositHold.checked;
    if (hasProductionLock) values.deposit_production_lock_enabled = productionLock.checked;
    setBusy(saveButton, true);
    const saved = await dataService.update('accounting_settings', settings.id, values);
    setBusy(saveButton, false);
    if (!saved.ok) return message.showError(saved.errorMessage);
    message.showSuccess('บันทึกแล้ว');
  });
  container.append(
    subHeader({ title: 'ตั้งค่าบัญชี', eyebrow: 'ตั้งค่า · บัญชีโรงงาน', backHref: '#/settings' }),
    pageBody([
      element(
        'section',
        { className: 'card' },
        inputs.map(({ input, label }) =>
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: label }),
            input,
          ])
        )
      ),
      hasDepositHold
        ? element('section', { className: 'card' }, [
            element(
              'label',
              { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
              [
                element('span', { className: 'checkbox-target' }, [depositHold]),
                element('div', { className: 'list-item-main' }, [
                  element('span', {
                    className: 'list-item-title',
                    text: 'มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต',
                  }),
                  element('span', {
                    className: 'list-item-meta',
                    text: 'เปิด: PO ที่มีมัดจำแต่ยังไม่รับเงิน ขึ้นการ์ดในงานของฉัน + แถบเตือนบนใบสั่งผลิต',
                  }),
                ]),
              ]
            ),
            hasProductionLock
              ? element(
                  'label',
                  { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
                  [
                    element('span', { className: 'checkbox-target' }, [productionLock]),
                    element('div', { className: 'list-item-main' }, [
                      element('span', {
                        className: 'list-item-title',
                        text: 'ล็อกเริ่มผลิตจนกว่ามัดจำเข้า',
                      }),
                      element('span', {
                        className: 'list-item-meta',
                        text: 'ปิด (ค่าเริ่มต้น) = แค่เตือน · เปิด = ใบสั่งผลิตของ PO ที่มัดจำยังไม่เข้า กดเริ่มผลิต/เปิด Batch แรกไม่ได้ (ต้องเปิดข้อบนด้วย)',
                      }),
                    ]),
                  ]
                )
              : null,
          ])
        : null,
      element('div', {
        className: 'muted',
        text: 'ชื่อช่องทางชำระเงินต้องตรงกับที่ตั้งไว้ใน FlowAccount ทุกตัวอักษร (ถามสำนักงานบัญชี) — ใช้ในไฟล์ส่งออกค่าใช้จ่ายเมื่อจ่ายครบแล้ว',
      }),
      writable
        ? saveButton
        : element('div', { className: 'muted', text: 'แก้ได้เฉพาะผู้บริหาร/หัวหน้าบัญชี' }),
      message.element,
    ])
  );
}
