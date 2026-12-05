/**
 * ส่วน "นัดของเข้า" บนหน้าใบสั่งซื้อที่อนุมัติแล้ว
 * ทำอะไร: แสดงนัดที่มี · จัดซื้อ/ผู้บริหารนัดใหม่ หรือเลื่อนนัดเมื่อ Supplier เลื่อน (วันที่คาดรับ + เวลา + หมายเหตุ)
 * ฟังก์ชันฐานข้อมูล: schedule_purchase_delivery() — เลื่อนนัดบันทึกประวัติ "เลื่อนนัด 01/12/2569 → 03/12/2569"
 * ตัวอย่าง: PO-2569-0001 นัด 3 ธ.ค. 10:00 "คลังรับ" → การ์ด "ของเข้า" ในตารางงานรวมวันที่ 3 ธ.ค.
 * แจ้งเตือน LINE: นัด/เลื่อนนัดเป็น "วันนี้" → เรียก delivery_today (งานประจำวันเช้าจะเรียกซ้ำเมื่อเปิดระบบแจ้งเตือนจริง)
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { formatThaiShortDate, thaiDateKey } from '../../shared/utils/thai-format.js';

export function renderDeliverySection({ order, deliveries, context, reload }) {
  const position = context.sessionStore.getState().profile.positionCode;
  const active = deliveries.filter((delivery) => delivery.status === 'scheduled');
  const editable = canWrite(position, 'purchase_deliveries');
  const section = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'นัดของเข้า' }),
    active.length === 0
      ? element('div', { className: 'muted', text: 'ยังไม่ได้นัดวันของเข้า' })
      : null,
    ...active.map((delivery) =>
      element('div', { className: 'card-row' }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: `${formatThaiShortDate(delivery.expected_date)}${delivery.expected_time ? ` · ${delivery.expected_time.slice(0, 5)} น.` : ''}`,
          }),
          delivery.notes
            ? element('span', { className: 'list-item-meta', text: delivery.notes })
            : null,
        ]),
        editable
          ? element('button', {
              className: 'button is-compact',
              text: 'เลื่อนนัด',
              attributes: { type: 'button' },
              on: { click: () => openForm(delivery) },
            })
          : null,
      ])
    ),
  ]);
  if (!editable) return section;

  const formHolder = element('div');
  const openForm = (delivery = null) => {
    formHolder.replaceChildren(buildForm({ order, delivery, context, reload }));
  };
  section.append(
    active.length === 0
      ? element('button', {
          className: 'button is-accent',
          text: 'นัดวันของเข้า',
          attributes: { type: 'button' },
          on: { click: () => openForm() },
        })
      : null,
    formHolder
  );
  if (active.length === 0) openForm();
  return section;
}

function buildForm({ order, delivery, context, reload }) {
  const dateInput = element('input', {
    attributes: { type: 'date', 'aria-label': 'วันที่คาดรับ', required: true },
  });
  dateInput.value = delivery?.expected_date ?? order.required_by ?? thaiDateKey(new Date());
  const timeInput = element('input', {
    attributes: { type: 'time', 'aria-label': 'เวลา (ไม่บังคับ)' },
  });
  timeInput.value = delivery?.expected_time?.slice(0, 5) ?? '';
  const notesInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: delivery ? 'เช่น Supplier เลื่อนเพราะรถติด' : 'เช่น คลังรับ ประตู 2',
      'aria-label': 'หมายเหตุ',
    },
  });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: delivery ? 'บันทึกเลื่อนนัด' : 'บันทึกนัด',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    if (!dateInput.value) return message.showError('เลือกวันที่คาดรับ');
    setBusy(saveButton, true);
    const result = await context.dataService.rpc('schedule_purchase_delivery', {
      target_order_id: order.id,
      expected_date: dateInput.value,
      expected_time: timeInput.value || null,
      notes: notesInput.value.trim() || null,
      target_delivery_id: delivery?.id ?? null,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (dateInput.value === thaiDateKey(new Date())) {
      await notifyEvent('delivery_today', {
        documentNumber: order.document_number,
        link: `#/purchasing/orders/${order.id}`,
      });
    }
    reload();
  });
  return element('div', { className: 'form' }, [
    element('div', { className: 'field-grid' }, [
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'วันที่คาดรับ' }),
        dateInput,
      ]),
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'เวลา (ไม่บังคับ)' }),
        timeInput,
      ]),
    ]),
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'หมายเหตุ' }),
      notesInput,
    ]),
    saveButton,
    message.element,
  ]);
}
