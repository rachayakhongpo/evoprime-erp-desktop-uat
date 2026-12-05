/**
 * รายละเอียดใบส่งของ + งานทีละขั้น: อนุมัติปล่อย → ออกรถ (รูป) → ถึงแล้ว (ผู้รับ + รูป/ลายเซ็น)
 * route: #/shipping/:id
 * ตารางที่ใช้: v_delivery_notes, v_delivery_note_items, sku_packaging_levels, attachments
 *              + decide_delivery_release() · record_delivery_dispatch() · record_delivery_arrival() · cancel_delivery_note()
 * กติกาสำคัญ:
 *  - อนุมัติปล่อย = ผู้จัดการ/ผู้บริหาร ไม่ใช่ใบของตัวเอง (บันทึกชื่อ เวลา อุปกรณ์) → ตัด FG ออกจากคลัง
 *  - ไม่อนุมัติ/ยกเลิก ต้องมีเหตุผล · ออกรถ/ถึงแล้ว รูปบังคับ
 */
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { loadAttachmentUrls, uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput, photoGallery } from '../../shared/ui/photo-input.js';
import { formatThaiDateTime, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { formatFgQuantity } from '../warehouse/inventory-helpers.js';
import { DELIVERY_STATUSES } from './shipping-helpers.js';

const line = (label, value) =>
  element('div', { className: 'card-row', style: { 'font-size': '14px' } }, [
    element('span', { className: 'muted', text: label }),
    element('strong', { text: value ?? '-' }),
  ]);
const textInput = (label, placeholder = '') =>
  element('input', { attributes: { type: 'text', 'aria-label': label, placeholder } });

export async function renderDeliveryDetailPage(container, { id }, context) {
  const { dataService } = context;
  const profile = context.sessionStore.getState().profile;
  const position = profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderDeliveryDetailPage(container, { id }, context);
  };
  const [noteResult, itemResult, dispatchPhotos, arrivalPhotos] = await Promise.all([
    dataService.getById('v_delivery_notes', id),
    dataService.list('v_delivery_note_items', {
      filters: [['delivery_note_id', 'eq', id]],
      order: [['created_at', true]],
    }),
    loadAttachmentUrls(dataService, 'delivery_dispatch', [id]),
    loadAttachmentUrls(dataService, 'delivery_arrival', [id]),
  ]);
  const note = noteResult.data;
  if (!note) {
    container.append(
      subHeader({ title: 'ใบส่งของ', backHref: '#/shipping' }),
      pageBody([emptyState(noteResult.errorMessage ?? 'ไม่พบใบส่งของ')])
    );
    return;
  }
  const items = itemResult.data ?? [];
  const skuIds = [...new Set(items.map((item) => item.sku_id))];
  const levelResult = skuIds.length
    ? await dataService.list('sku_packaging_levels', {
        filters: [['sku_id', 'in', `(${skuIds.join(',')})`]],
        order: [['level', true]],
      })
    : { data: [] };
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);
  const status = DELIVERY_STATUSES[note.status];
  const message = createMessage();

  const summary = element('section', { className: 'card' }, [
    line('ลูกค้า', note.customer_name),
    line(
      'PO ลูกค้า',
      [note.customer_po_number, note.customer_reference].filter(Boolean).join(' · ') || '-'
    ),
    line('วันส่ง', note.planned_ship_date ? formatThaiShortDate(note.planned_ship_date) : '-'),
    line('ขนส่ง / รถ', [note.carrier, note.vehicle].filter(Boolean).join(' · ') || '-'),
    line('คนขับ', note.driver_name),
    line('ปลายทาง', note.destination),
    note.notes ? line('หมายเหตุ', note.notes) : null,
  ]);
  const itemSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: `รายการ (${items.length} Lot)` }),
    ...items.map((item) =>
      element('div', { className: 'card-row', style: { 'font-size': '14px' } }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: `${item.sku_code} · ${item.sku_name}`,
          }),
          element('span', {
            className: 'list-item-meta',
            text: `Lot ${item.lot_number}${item.production_order_number ? ` · ${item.production_order_number}` : ''}`,
          }),
        ]),
        element('strong', { text: formatFgQuantity(levelsBySku[item.sku_id], item.base_units) }),
      ])
    ),
  ]);
  const timeline = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ขั้นตอน' }),
    line('สร้าง', `${note.created_by_name ?? '-'} ${formatThaiDateTime(note.created_at)}`),
    note.released_at
      ? line(
          'อนุมัติปล่อย',
          `${note.released_by_name ?? '-'} ${formatThaiDateTime(note.released_at)}`
        )
      : null,
    note.release_note ? line('หมายเหตุอนุมัติ', note.release_note) : null,
    note.dispatched_at
      ? line('ออกรถ', `${note.dispatched_by_name ?? '-'} ${formatThaiDateTime(note.dispatched_at)}`)
      : null,
    photoGallery(dispatchPhotos),
    note.delivered_at
      ? line('ถึงแล้ว', `${note.receiver_name} ${formatThaiDateTime(note.delivered_at)}`)
      : null,
    note.delivery_note ? line('หมายเหตุส่งมอบ', note.delivery_note) : null,
    photoGallery(arrivalPhotos),
    note.status === 'cancelled'
      ? element('div', { className: 'callout tone-red', text: note.cancel_reason })
      : null,
  ]);

  const actions = element('section', { className: 'card' });
  const run = async (button, rpcName, args, onDone) => {
    message.clear();
    setBusy(button, true);
    const result = await dataService.rpc(rpcName, args);
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (onDone) await onDone(result.data);
    reload();
  };
  if (note.status === 'pending_release') {
    const isManager = canWrite(position, 'stock_manager_actions');
    const isOwn = note.created_by === profile.id;
    const noteInput = textInput('หมายเหตุ/เหตุผล', 'หมายเหตุ (ไม่อนุมัติ/ยกเลิก ต้องใส่เหตุผล)');
    const approve = element('button', {
      className: 'button is-teal is-large',
      text: 'อนุมัติปล่อย',
      attributes: { type: 'button' },
    });
    const reject = element('button', {
      className: 'button is-danger',
      text: 'ไม่อนุมัติ',
      attributes: { type: 'button' },
    });
    const cancel = element('button', {
      className: 'button',
      text: 'ยกเลิกใบส่งของ',
      attributes: { type: 'button' },
    });
    approve.addEventListener('click', () =>
      run(
        approve,
        'decide_delivery_release',
        {
          target_note_id: id,
          approve: true,
          note: noteInput.value || null,
          device: navigator.userAgent,
        },
        () =>
          notifyEvent('delivery_released', {
            documentNumber: note.document_number,
            link: `#/shipping/${id}`,
          })
      )
    );
    reject.addEventListener('click', () => {
      if (!noteInput.value.trim()) return message.showError('ใส่เหตุผลที่ไม่อนุมัติ');
      run(reject, 'decide_delivery_release', {
        target_note_id: id,
        approve: false,
        note: noteInput.value,
        device: navigator.userAgent,
      });
    });
    cancel.addEventListener('click', () => {
      if (!noteInput.value.trim()) return message.showError('ใส่เหตุผลการยกเลิก');
      run(cancel, 'cancel_delivery_note', { target_note_id: id, reason: noteInput.value });
    });
    actions.append(
      element('h2', { className: 'card-section-title', text: 'อนุมัติปล่อย' }),
      isManager && !isOwn
        ? element('div', {
            className: 'muted',
            text: 'อนุมัติแล้วระบบตัด FG ออกจากคลังทันที (บันทึกชื่อ เวลา อุปกรณ์)',
          })
        : element('div', {
            className: 'muted',
            text:
              isOwn && isManager
                ? 'ใบนี้คุณสร้างเอง — ให้ผู้จัดการ/ผู้บริหารอีกคนอนุมัติ'
                : 'รอผู้จัดการโรงงาน/ผู้บริหารอนุมัติปล่อย',
          }),
      noteInput,
      isManager && !isOwn ? approve : null,
      isManager && !isOwn ? reject : null,
      isOwn || isManager ? cancel : null
    );
  } else if (note.status === 'released' && canWrite(position, 'delivery_transport')) {
    const photos = createPhotoInput({
      label: 'รูปตอนออกรถ (บังคับ)',
      required: true,
      multiple: true,
    });
    const driver = textInput('คนขับ', 'คนขับ');
    driver.value = note.driver_name ?? '';
    const vehicle = textInput('ทะเบียนรถ', 'ทะเบียนรถ');
    vehicle.value = note.vehicle ?? '';
    const button = element('button', {
      className: 'button is-primary is-large',
      text: 'ออกรถแล้ว',
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      const files = photos.getFiles();
      if (!files.length) return message.showError('ถ่ายรูปตอนออกรถอย่างน้อย 1 รูป');
      setBusy(button, true);
      const uploaded = await uploadPhotos(dataService, files, {
        entityType: 'delivery_dispatch',
        restricted: false,
      });
      setBusy(button, false);
      if (!uploaded.ok) return message.showError(uploaded.errorMessage);
      run(button, 'record_delivery_dispatch', {
        target_note_id: id,
        photo_paths: uploaded.paths,
        driver_name: driver.value,
        vehicle: vehicle.value,
        device: navigator.userAgent,
      });
    });
    actions.append(
      element('h2', { className: 'card-section-title', text: 'ออกรถ' }),
      element('div', { className: 'field-grid' }, [driver, vehicle]),
      photos.element,
      button
    );
  } else if (note.status === 'in_transit' && canWrite(position, 'delivery_transport')) {
    const receiver = textInput('ชื่อผู้รับ', 'ชื่อผู้รับ');
    const remark = textInput('หมายเหตุส่งมอบ', 'หมายเหตุ (ถ้ามี)');
    const photos = createPhotoInput({
      label: 'รูปส่งมอบ / ลายเซ็นรับ (บังคับ)',
      required: true,
      multiple: true,
    });
    const button = element('button', {
      className: 'button is-teal is-large',
      text: 'ถึงแล้ว — บันทึกเวลา + รูปส่งมอบ',
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      if (!receiver.value.trim()) return message.showError('กรอกชื่อผู้รับ');
      const files = photos.getFiles();
      if (!files.length) return message.showError('ถ่ายรูปส่งมอบ/ลายเซ็นรับอย่างน้อย 1 รูป');
      setBusy(button, true);
      const uploaded = await uploadPhotos(dataService, files, {
        entityType: 'delivery_arrival',
        restricted: false,
      });
      setBusy(button, false);
      if (!uploaded.ok) return message.showError(uploaded.errorMessage);
      run(
        button,
        'record_delivery_arrival',
        {
          target_note_id: id,
          receiver_name: receiver.value,
          photo_paths: uploaded.paths,
          note: remark.value || null,
          device: navigator.userAgent,
        },
        () =>
          notifyEvent('delivery_delivered', {
            documentNumber: note.document_number,
            link: `#/shipping/${id}`,
            message: `ผู้รับ ${receiver.value}`,
          })
      );
    });
    actions.append(
      element('h2', { className: 'card-section-title', text: 'ส่งถึงลูกค้า' }),
      receiver,
      remark,
      photos.element,
      button
    );
  }

  container.append(
    subHeader({
      title: note.document_number,
      eyebrow: `ใบส่งของ · ${note.customer_name}`,
      backHref: '#/shipping',
      actions: [
        statusChip(status.label, status.tone),
        element('a', {
          className: 'button is-compact',
          text: 'พิมพ์',
          attributes: { href: `#/shipping/${id}/print` },
        }),
      ],
    }),
    pageBody([
      summary,
      itemSection,
      timeline,
      actions.childElementCount ? actions : null,
      message.element,
      createTagEditor({
        dataService: context.dataService,
        entityType: 'delivery_note',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ])
  );
}
