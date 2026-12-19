/**
 * รับของเข้าตามนัด (mockup 10)
 * route: #/warehouse/receiving/:deliveryId
 * ลำดับบนหน้า: หัว PO · Supplier · นัด → รูปใบส่งของ / COA → การ์ดต่อรายการ (สั่ง · รับแล้ว · ฟอร์มรับ) → ปิดการรับ → ส่ง QC
 * ตารางที่ใช้: purchase_order_deliveries, v_purchase_orders, v_purchase_order_receipt_progress, goods_receipts, lots,
 *              stock_movements, attachments + ฟังก์ชัน start_goods_receipt / attach_receipt_documents /
 *              receive_purchase_lot / close_goods_receipt
 * กติกาสำคัญ:
 *  - ใบรับของ (GR-2569-0001) สร้างตอนบันทึกครั้งแรก ไม่ใช่ตอนเปิดหน้า
 *  - ต่อรายการ: จำนวนถุง · น้ำหนักรับจริง · Lot Supplier · วันหมดอายุ · รูป (บังคับ) → ระบบออก Lot M-0017-2611-004 + QR
 *  - ของทุก Lot อยู่ "กักกัน QC" ยังไม่นับเป็นสต็อกใช้ได้ จนกว่า QC ผ่าน · รับบางส่วนได้ (ขาด/เกินแสดงเป็น %)
 *  - รูปถุง/ใบส่งของ/COA อาจเห็นชื่อสารจริง → เก็บ restricted/ (Blueprint 11.2)
 */
import { loadAttachmentUrls, uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput, photoGallery } from '../../shared/ui/photo-input.js';
import { formatThaiShortDate, formatThaiTime } from '../../shared/utils/thai-format.js';
import { describeReceiptDifference, quantityText } from './inventory-helpers.js';

const deviceText = () => navigator.userAgent;

export async function renderReceiptPage(container, { deliveryId }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderReceiptPage(container, { deliveryId }, context);
  };
  const deliveryResult = await dataService.getById('purchase_order_deliveries', deliveryId);
  const delivery = deliveryResult.data;
  if (!delivery) {
    container.append(
      subHeader({ title: 'รับของเข้า', backHref: '#/warehouse/receiving' }),
      pageBody([emptyState(deliveryResult.errorMessage ?? 'ไม่พบนัดของเข้า')])
    );
    return;
  }
  const [orderResult, progressResult, receiptResult] = await Promise.all([
    dataService.getById('v_purchase_orders', delivery.purchase_order_id),
    dataService.list('v_purchase_order_receipt_progress', {
      filters: [['purchase_order_id', 'eq', delivery.purchase_order_id]],
      order: [['sort_order', true]],
    }),
    dataService.list('goods_receipts', {
      filters: [['purchase_order_delivery_id', 'eq', deliveryId]],
      order: [['created_at', false]],
    }),
  ]);
  const order = orderResult.data ?? {};
  let receipt = (receiptResult.data ?? []).find((row) => row.status === 'receiving') ?? null;
  const lotResult = receipt
    ? await dataService.list('lots', {
        filters: [['goods_receipt_id', 'eq', receipt.id]],
        order: [['created_at', true]],
      })
    : { data: [] };
  const lots = lotResult.data ?? [];
  const movementResult = lots.length
    ? await dataService.list('stock_movements', {
        filters: [
          ['lot_id', 'in', `(${lots.map((lot) => lot.id).join(',')})`],
          ['movement_type', 'eq', 'receive'],
        ],
      })
    : { data: [] };
  const quantityByLot = Object.fromEntries(
    (movementResult.data ?? []).map((movement) => [movement.lot_id, Number(movement.quantity)])
  );
  const documents = receipt
    ? await loadAttachmentUrls(dataService, 'goods_receipt', [receipt.id])
    : [];
  const writable = canWrite(position, 'goods_receipts') && delivery.status === 'scheduled';

  // ใบรับของสร้างตอนบันทึกครั้งแรก
  const ensureReceipt = async () => {
    if (receipt) return { ok: true, data: receipt };
    const result = await dataService.rpc('start_goods_receipt', { target_delivery_id: deliveryId });
    if (result.ok) receipt = result.data;
    return result;
  };

  // ---------- รูปใบส่งของ / COA ----------
  const documentSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ใบส่งของ · COA / ใบรับรอง' }),
    photoGallery(documents) ?? element('div', { className: 'muted', text: 'ยังไม่มีรูปเอกสาร' }),
  ]);
  if (writable) {
    const deliveryNotePhotos = createPhotoInput({ label: 'ใบส่งของ' });
    const certificatePhotos = createPhotoInput({ label: 'COA / ใบรับรอง' });
    const message = createMessage();
    const saveButton = element('button', {
      className: 'button is-compact',
      text: 'บันทึกรูปเอกสาร',
      attributes: { type: 'button' },
    });
    saveButton.addEventListener('click', async () => {
      const groups = [
        { files: deliveryNotePhotos.getFiles(), caption: 'ใบส่งของ' },
        { files: certificatePhotos.getFiles(), caption: 'COA / ใบรับรอง' },
      ].filter((group) => group.files.length);
      if (!groups.length) return message.showError('ถ่ายรูปใบส่งของหรือ COA ก่อน');
      setBusy(saveButton, true);
      const started = await ensureReceipt();
      for (const group of started.ok ? groups : []) {
        const uploaded = await uploadPhotos(dataService, group.files, {
          entityType: 'goods_receipt',
          restricted: true,
        });
        const attached = uploaded.ok
          ? await dataService.rpc('attach_receipt_documents', {
              target_receipt_id: receipt.id,
              paths: uploaded.paths,
              caption: group.caption,
            })
          : uploaded;
        if (!attached.ok) {
          setBusy(saveButton, false);
          return message.showError(attached.errorMessage);
        }
      }
      setBusy(saveButton, false);
      if (!started.ok) return message.showError(started.errorMessage);
      reload();
    });
    documentSection.append(
      deliveryNotePhotos.element,
      certificatePhotos.element,
      saveButton,
      message.element
    );
  }

  // ---------- ต่อรายการ ----------
  const items = progressResult.data ?? [];
  const itemSections = items.map((item, index) => {
    const itemLots = lots.filter(
      (lot) => lot.purchase_order_item_id === item.purchase_order_item_id
    );
    const fullyReceived = item.received_quantity >= item.ordered_quantity;
    const section = element(
      'section',
      { className: 'card is-accent', style: { '--card-accent': 'var(--color-teal)' } },
      [
        element('div', { className: 'card-row' }, [
          element('div', { className: 'list-item-main' }, [
            element('span', {
              className: 'list-item-title',
              text: item.material_name
                ? `${item.material_code} · ${item.material_name}`
                : item.material_code,
            }),
            element('span', {
              className: 'list-item-meta',
              text: `สั่ง ${quantityText(item.ordered_quantity, item.stock_unit)} · รับแล้ว ${quantityText(item.received_quantity, item.stock_unit)}`,
            }),
          ]),
          statusChip(`รายการ ${index + 1}/${items.length}`, fullyReceived ? 'teal' : 'gold'),
        ]),
        ...itemLots.map((lot) =>
          element(
            'a',
            {
              className: 'card-row',
              attributes: { href: `#/stock/lots/${lot.id}` },
              style: { 'font-size': '13px' },
            },
            [
              element('span', {
                text: `Lot ระบบ: ${lot.lot_number}`,
                style: { 'font-weight': '700' },
              }),
              element('span', {
                className: 'muted',
                text: `${quantityText(quantityByLot[lot.id], item.stock_unit)} · ป้าย QR →`,
              }),
            ]
          )
        ),
      ]
    );
    if (writable)
      section.append(
        renderLotForm(item, { ensureReceipt, getReceipt: () => receipt, dataService, reload })
      );
    return section;
  });

  // ---------- ปิดการรับ ----------
  const closeMessage = createMessage();
  const closeButton = element('button', {
    className: 'button is-accent is-large',
    text: 'ปิดการรับ PO นี้ → ส่ง QC',
    attributes: { type: 'button' },
  });
  closeButton.addEventListener('click', async () => {
    if (!lots.length) return closeMessage.showError('ยังไม่ได้บันทึกรับรายการใด');
    if (
      !window.confirm(
        `ปิดการรับ ${order.document_number}? (รายการที่ยังไม่ครบ จัดซื้อนัดรอบใหม่ได้)`
      )
    )
      return;
    setBusy(closeButton, true);
    const result = await dataService.rpc('close_goods_receipt', {
      target_receipt_id: receipt.id,
      note: null,
    });
    setBusy(closeButton, false);
    if (!result.ok) return closeMessage.showError(result.errorMessage);
    await notifyEvent('goods_received_awaiting_qc', {
      documentNumber: result.data.document_number,
      link: '#/qc',
      message: `${order.document_number} · ${lots.length} Lot รอ QC`,
    });
    window.location.hash = '#/warehouse/receiving';
  });

  container.append(
    subHeader({
      title: `${order.document_number ?? 'PO'} · ${order.supplier_name ?? 'Supplier'}`,
      eyebrow: receipt ? `กำลังรับ · ${receipt.document_number}` : 'รับของเข้า',
      backHref: '#/warehouse/receiving',
      actions: [
        statusChip(
          delivery.status === 'received' ? 'รับแล้ว' : receipt ? 'กำลังรับ' : 'รอรับ',
          delivery.status === 'received' ? 'teal' : 'gold'
        ),
      ],
    }),
    pageBody([
      element('div', {
        className: 'card-subtitle',
        text: [
          `นัด ${formatThaiShortDate(delivery.expected_date)}${delivery.expected_time ? ` ${formatThaiTime(`${delivery.expected_date}T${delivery.expected_time}+07:00`)}` : ''}`,
          `${items.length} รายการ`,
          order.production_order_number ? `สำหรับ ${order.production_order_number}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
      documentSection,
      ...itemSections,
      writable
        ? element('div', {
            className: 'callout tone-teal',
            text: 'บันทึกครบ → ของทุก Lot อยู่ "ห้องกักกัน QC" ยังไม่นับเป็นสต็อกใช้ได้ · QC เห็นการ์ดตรวจรับเข้าทันที · ผ่านแล้วจึงย้ายเข้าคลังหลัก',
          })
        : null,
      closeMessage.element,
    ]),
    writable && receipt ? element('div', { className: 'action-bar' }, [closeButton]) : ''
  );
}

/** ฟอร์มรับ 1 รายการ → Lot ใหม่ */
function renderLotForm(item, { ensureReceipt, getReceipt, dataService, reload }) {
  const input = (label, attributes) => {
    const field = element('input', { attributes: { 'aria-label': label, ...attributes } });
    return {
      field,
      wrapper: element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: label }),
        field,
      ]),
    };
  };
  const containers = input('จำนวนถุง/ภาชนะ', {
    type: 'number',
    inputmode: 'numeric',
    min: '0',
    step: '1',
  });
  const quantity = input(`น้ำหนัก/จำนวนรับจริงรวม (${item.stock_unit})`, {
    type: 'number',
    inputmode: 'decimal',
    min: '0',
    step: 'any',
  });
  const supplierLot = input('Lot ของ Supplier', { type: 'text' });
  const expiry = input('วันหมดอายุ (EXP)', { type: 'date' });
  const manufactured = input('วันที่ผลิต (MFG)', { type: 'date' });
  const notes = input('หมายเหตุ (รับบางส่วน/มีปัญหา)', { type: 'text' });
  const photos = createPhotoInput({ label: 'รูปถุง/ป้าย', required: true });
  const differenceLine = element('div', { className: 'callout tone-teal' });
  const updateDifference = () => {
    const now = Number(quantity.field.value || 0);
    if (!now) return (differenceLine.hidden = true);
    const result = describeReceiptDifference({
      ordered: Number(item.ordered_quantity),
      receivedBefore: Number(item.received_quantity),
      receivingNow: now,
      unit: item.stock_unit,
    });
    differenceLine.hidden = false;
    differenceLine.className = `callout ${result.withinTolerance ? 'tone-teal' : 'tone-gold'}`;
    differenceLine.textContent = result.text;
  };
  quantity.field.addEventListener('input', updateDifference);
  updateDifference();
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: `บันทึกรับ ${item.material_code}`,
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    if (!(Number(quantity.field.value) > 0)) return message.showError('กรอกน้ำหนัก/จำนวนรับจริง');
    if (!photos.getFiles().length) return message.showError('ถ่ายรูปถุง/ป้ายอย่างน้อย 1 รูป');
    setBusy(saveButton, true);
    const started = await ensureReceipt();
    const uploaded = started.ok
      ? await uploadPhotos(dataService, photos.getFiles(), { entityType: 'lot', restricted: true })
      : started;
    const result = uploaded.ok
      ? await dataService.rpc('receive_purchase_lot_dated', {
          target_receipt_id: getReceipt().id,
          target_order_item_id: item.purchase_order_item_id,
          received_quantity: Number(quantity.field.value),
          container_count: containers.field.value === '' ? null : Number(containers.field.value),
          supplier_lot_number: supplierLot.field.value.trim() || null,
          manufactured_on: manufactured.field.value || null,
          expiry_date: expiry.field.value || null,
          notes: notes.field.value.trim() || null,
          photo_paths: uploaded.paths,
          device: deviceText(),
        })
      : uploaded;
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('div', { className: 'form' }, [
    element('div', { className: 'field-grid' }, [containers.wrapper, quantity.wrapper]),
    element('div', { className: 'field-grid' }, [
      supplierLot.wrapper,
      manufactured.wrapper,
      expiry.wrapper,
    ]),
    differenceLine,
    element('div', {
      className: 'muted',
      text: 'Lot ระบบออกให้อัตโนมัติ (เช่น M-0017-2611-004) · ติดป้าย QR ได้จากหน้า Lot',
    }),
    photos.element,
    notes.wrapper,
    saveButton,
    message.element,
  ]);
}
