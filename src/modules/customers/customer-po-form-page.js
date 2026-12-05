/**
 * สร้าง PO ลูกค้าใหม่ (หัว + รายการ)
 * route: #/customer-pos/new · เพิ่มได้: ผู้บริหาร วางแผน
 * ตารางที่ใช้: customer_purchase_orders, customer_po_items
 * กติกาสำคัญ:
 *  - เลข CPO-ปีพ.ศ.-0001 ฐานข้อมูลออกให้ · เก็บเลข PO ของลูกค้าไว้ช่อง "เลขอ้างอิงลูกค้า"
 *  - บันทึกหัวก่อนแล้วรายการ — ถ้ารายการล้ม หัวยังอยู่ ไปเพิ่มรายการต่อในหน้ารายละเอียดได้
 *  - แจ้งเตือน "PO ลูกค้าใหม่ → วางแผน+ผู้บริหาร" (Blueprint 4.1) ผ่านจุดเรียก LINE (เฟส 4)
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { element } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { thaiDateKey } from '../../shared/utils/thai-format.js';
import { createPoItemRows, loadSkuOptions } from './customer-po-item-rows.js';

export async function renderCustomerPoFormPage(container, _params, context) {
  const [customers, skuOptions] = await Promise.all([
    context.dataService.list('customers', {
      filters: [['is_active', 'eq', true]],
      order: [['name', true]],
    }),
    loadSkuOptions(context),
  ]);
  const fields = [
    {
      name: 'customer_id',
      label: 'ลูกค้า',
      type: 'select',
      required: true,
      options: (customers.data ?? []).map((row) => ({ value: row.id, label: row.name })),
    },
    { name: 'customer_reference', label: 'เลขอ้างอิงลูกค้า (เลข PO ของลูกค้า)' },
    {
      name: 'received_on',
      label: 'วันที่ได้รับ PO',
      type: 'date',
      required: true,
      defaultValue: thaiDateKey(new Date()),
    },
    { name: 'requested_delivery_date', label: 'กำหนดส่ง', type: 'date' },
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
  ];
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true, id: 'form-customer-po' } },
    fields.map((field) => createFormField(field, field.defaultValue))
  );
  const itemRows = createPoItemRows(skuOptions);
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึก PO ลูกค้า',
    attributes: { type: 'submit', form: 'form-customer-po' },
  });

  container.append(
    subHeader({ title: 'PO ลูกค้าใหม่', eyebrow: 'ลูกค้า', backHref: '#/customer-pos' }),
    pageBody([
      element('section', { className: 'card' }, [form]),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'รายการสินค้า' }),
        itemRows.element,
      ]),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [saveButton])
  );

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    message.clear();
    const values = readFormValues(form, fields);
    const fieldError = validateFieldValues(fields, values);
    const { items, errorMessage: itemError } = itemRows.readItems();
    if (fieldError || itemError) return message.showError(fieldError ?? itemError);

    setBusy(saveButton, true);
    const header = await context.dataService.insert('customer_purchase_orders', values);
    if (!header.ok) {
      setBusy(saveButton, false);
      return message.showError(header.errorMessage);
    }
    const inserted = await context.dataService.insertMany(
      'customer_po_items',
      items.map((item) => ({ ...item, customer_po_id: header.data.id }))
    );
    setBusy(saveButton, false);
    await notifyEvent('customer_po_created', {
      documentNumber: header.data.document_number,
      link: `#/customer-pos/${header.data.id}`,
    });
    if (!inserted.ok) {
      window.alert(
        `บันทึกหัว PO แล้ว (${header.data.document_number}) แต่รายการไม่สำเร็จ: ${inserted.errorMessage}\nเพิ่มรายการต่อในหน้ารายละเอียด`
      );
    }
    window.location.hash = `#/customer-pos/${header.data.id}`;
  });
}
