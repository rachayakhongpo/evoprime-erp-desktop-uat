/**
 * ลงแผน / แก้ / ย้ายการ์ดกิจกรรม
 * route: #/planning/activities/new/:orderId · #/planning/activities/:id
 * ตารางที่ใช้: plan_activities, production_rooms, v_production_orders
 * กติกาสำคัญ:
 *  - เวลาที่กรอกเป็นเวลาไทยเสมอ (ไม่ขึ้นกับโซนเวลาของเครื่อง)
 *  - ห้องชนกันไม่บล็อกการบันทึก แต่จะขึ้นการ์ดแดง "คิวชน" บนตารางงาน (ค่าเริ่มต้นรอทบทวน)
 *  - แก้ได้เฉพาะวางแผน/ผู้บริหาร · ไม่มีการลบ ใช้สถานะ "ยกเลิก"
 */
import {
  PLAN_ACTIVITY_STATUSES,
  PLAN_ACTIVITY_TYPE_OPTIONS,
} from '../../shared/constants/plan-activity-types.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { thaiDateKey } from '../../shared/utils/thai-format.js';
import { fromThaiTimestamp, toThaiTimestamp } from '../../shared/utils/thai-time.js';

/**
 * ค่าฟอร์ม → แถวที่บันทึก (ตรวจเวลาจบหลังเวลาเริ่ม)
 * ตัวอย่าง: วันที่ 16 พ.ย. 08:00 ถึง 16 พ.ย. 17:00 → planned_start '…T08:00:00+07:00'
 * @returns {{ values: object|null, errorMessage: string|null }}
 */
export function buildActivityValues(formValues) {
  const plannedStart = toThaiTimestamp(formValues.start_date, formValues.start_time);
  const plannedEnd = toThaiTimestamp(
    formValues.end_date ?? formValues.start_date,
    formValues.end_time
  );
  if (!plannedStart || !plannedEnd)
    return { values: null, errorMessage: 'กรอกวันที่และเวลาให้ครบ' };
  if (new Date(plannedEnd) <= new Date(plannedStart))
    return { values: null, errorMessage: 'เวลาจบต้องหลังเวลาเริ่ม' };
  return {
    values: {
      activity_type: formValues.activity_type,
      production_room_id: formValues.production_room_id ?? null,
      planned_start: plannedStart,
      planned_end: plannedEnd,
      notes: formValues.notes ?? null,
      ...(formValues.status ? { status: formValues.status } : {}),
    },
    errorMessage: null,
  };
}

export async function renderPlanActivityFormPage(container, { id, orderId }, context) {
  const { dataService } = context;
  const isNew = id === undefined;
  let activity = null;
  if (!isNew) {
    const result = await dataService.getById('plan_activities', id);
    activity = result.data;
    if (!activity) {
      container.append(
        subHeader({ title: 'การ์ดกิจกรรม', backHref: '#/planning' }),
        pageBody([emptyState(result.errorMessage ?? 'ไม่พบการ์ด')])
      );
      return;
    }
  }
  const productionOrderId = activity?.production_order_id ?? orderId;
  const [orderResult, roomResult] = await Promise.all([
    dataService.getById('v_production_orders', productionOrderId),
    dataService.list('production_rooms', {
      filters: [['is_active', 'eq', true]],
      order: [['sort_order', true]],
    }),
  ]);
  const order = orderResult.data;
  const start = activity
    ? fromThaiTimestamp(activity.planned_start)
    : { date: thaiDateKey(new Date()), time: '08:00' };
  const end = activity
    ? fromThaiTimestamp(activity.planned_end)
    : { date: start.date, time: '17:00' };
  const initial = {
    ...activity,
    start_date: start.date,
    start_time: start.time,
    end_date: end.date,
    end_time: end.time,
  };

  const fields = [
    {
      name: 'activity_type',
      label: 'กิจกรรม',
      type: 'select',
      required: true,
      options: PLAN_ACTIVITY_TYPE_OPTIONS,
    },
    {
      name: 'production_room_id',
      label: 'ห้อง',
      type: 'select',
      options: (roomResult.data ?? []).map((room) => ({
        value: room.id,
        label: `${room.code} · ${room.name}`,
      })),
      hint: 'แพ็ค/ส่ง ไม่ต้องเลือกห้องได้',
    },
    { name: 'start_date', label: 'วันที่เริ่ม', type: 'date', required: true },
    { name: 'start_time', label: 'เวลาเริ่ม', type: 'time', required: true },
    { name: 'end_date', label: 'วันที่จบ', type: 'date', required: true },
    { name: 'end_time', label: 'เวลาจบ', type: 'time', required: true },
    ...(isNew
      ? []
      : [
          {
            name: 'status',
            label: 'สถานะ',
            type: 'select',
            required: true,
            options: Object.entries(PLAN_ACTIVITY_STATUSES).map(([value, status]) => ({
              value,
              label: status.label,
            })),
          },
        ]),
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
  ];
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true, id: 'form-plan-activity' } },
    fields.map((field) => createFormField(field, initial[field.name]))
  );
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: isNew ? 'ลงแผน' : 'บันทึกการแก้ไข',
    attributes: { type: 'submit', form: 'form-plan-activity' },
  });

  container.append(
    subHeader({
      title: isNew ? 'ลงแผนกิจกรรม' : 'แก้/ย้ายการ์ด',
      eyebrow: order ? `${order.document_number} · ${order.sku_name}` : 'ตารางงานรวม',
      backHref: '#/planning',
    }),
    pageBody([element('section', { className: 'card' }, [form, message.element])]),
    element('div', { className: 'action-bar' }, [
      element('a', {
        className: 'button',
        text: 'ดูใบสั่งผลิต',
        attributes: { href: `#/production-orders/${productionOrderId}` },
      }),
      saveButton,
    ])
  );

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const formValues = readFormValues(form, fields);
    const fieldError = validateFieldValues(fields, formValues);
    if (fieldError) return message.showError(fieldError);
    const { values, errorMessage } = buildActivityValues(formValues);
    if (errorMessage) return message.showError(errorMessage);
    setBusy(saveButton, true);
    const result = isNew
      ? await dataService.insert('plan_activities', {
          ...values,
          production_order_id: productionOrderId,
        })
      : await dataService.update('plan_activities', id, values);
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (!result.data) return message.showError('ไม่ได้บันทึก — ตำแหน่งของคุณแก้แผนไม่ได้');
    window.location.hash = '#/planning';
  });
}
