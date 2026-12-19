import {
  customerPoDocumentStatus,
  salesDocumentUpload,
  salesFileLink,
} from '../sales/sales-documents.js';
/**
 * รายละเอียด PO ลูกค้า: หัว · รายการ + ความคืบหน้า (สั่ง vs มีใบสั่งผลิตแล้ว) · ใบสั่งผลิตที่ผูก · ปิด/ยกเลิก PO
 * route: #/customer-pos/:id
 * ตารางที่ใช้: customer_purchase_orders, customer_po_items, v_customer_po_item_progress, v_production_orders
 *              + ส่วนเงื่อนไขชำระ/มัดจำ (finance/customer-po-billing-section.js ชุด 26)
 * กติกาสำคัญ: ปุ่ม "สร้างใบสั่งผลิต" ขึ้นเมื่อรายการยังมียอดเหลือ และ PO ยังเปิด · ยกเลิกต้องใส่เหตุผล
 */
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { PRODUCTION_ORDER_STATUSES } from '../../shared/constants/production-order-status.js';
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { reopenForm } from '../../shared/ui/reopen-form.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatDocumentDate,
} from '../../shared/utils/thai-format.js';
import { CUSTOMER_PO_STATUSES, describeQuantity } from './customer-po-helpers.js';
import { createPoItemRows, loadSkuOptions } from './customer-po-item-rows.js';
import { customerPoBillingSection } from '../finance/customer-po-billing-section.js';

export async function renderCustomerPoDetailPage(
  container,
  { id, viewOnly = false, edit = false },
  context
) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderCustomerPoDetailPage(container, { id, viewOnly, edit }, context);
  };
  const [poResult, itemResult, progressResult, skuOptions, eventResult, followupResult] =
    await Promise.all([
      dataService.getById('customer_purchase_orders', id, '*, customers(name)'),
      dataService.list('customer_po_items', {
        select: '*, skus(code, name)',
        filters: [['customer_po_id', 'eq', id]],
        order: [['sort_order', true]],
      }),
      dataService.list('v_customer_po_item_progress', { filters: [['customer_po_id', 'eq', id]] }),
      loadSkuOptions(context),
      dataService.list('v_customer_po_events', {
        filters: [['customer_po_id', 'eq', id]],
        order: [['created_at', true]],
      }),
      dataService.list('sales_document_followups', {
        filters: [['customer_po_id', 'eq', id]],
        limit: 1,
      }),
    ]);
  const itemIdList = (itemResult.data ?? []).map((item) => item.id);
  // ราคาขาย (ชุด 11) — ตารางลับ เห็นเฉพาะผู้บริหาร/การเงิน (RLS) ตำแหน่งอื่นไม่โหลด
  const showPrices = canSeeBilling(context.sessionStore.getState().profile.positionCode);
  const priceResult =
    showPrices && itemIdList.length
      ? await dataService.list('customer_po_item_prices', {
          filters: [['customer_po_item_id', 'in', `(${itemIdList.join(',')})`]],
        })
      : { data: [] };
  const priceByItem = Object.fromEntries(
    (priceResult.data ?? []).map((row) => [row.customer_po_item_id, row.unit_price])
  );
  const orderResult = itemIdList.length
    ? await dataService.list('v_production_orders', {
        filters: [['customer_po_item_id', 'in', `(${itemIdList.join(',')})`]],
        order: [['created_at', true]],
      })
    : { ok: true, data: [] };
  const po = poResult.data;
  if (!po) {
    container.append(
      subHeader({ title: 'PO ลูกค้า', backHref: '#/customer-pos' }),
      pageBody([emptyState(poResult.errorMessage ?? 'ไม่พบ PO')])
    );
    return;
  }
  const writable = !viewOnly && canWrite(position, 'customer_purchase_orders');
  const followup = followupResult.data?.[0];
  const waitingForPo = followup && !followup.customer_po_path;
  const canCreateOrders =
    !viewOnly &&
    followupResult.ok &&
    !waitingForPo &&
    canWrite(position, 'production_orders') &&
    po.status === 'open';
  const { session } = context.sessionStore.getState();
  const canManageDocuments =
    (position === 'sales' &&
      Boolean(session?.user?.id) &&
      followup?.assigned_sales_id === session.user.id) ||
    (Boolean(session?.user?.id) && followup?.quotation_created_by === session.user.id) ||
    po.created_by === session?.user?.id ||
    ['executive', 'chief_accountant', 'planner'].includes(position);
  const progressByItem = Object.fromEntries(
    (progressResult.data ?? []).map((row) => [row.customer_po_item_id, row])
  );
  const items = itemResult.data ?? [];
  const orders = orderResult.data ?? [];
  const status =
    (po.status === 'open' && customerPoDocumentStatus(followup)) || CUSTOMER_PO_STATUSES[po.status];
  // เงื่อนไขชำระ/มัดจำ/ยอดค้าง (ชุด 26) — ตำแหน่งอื่นเห็นแค่แถบมัดจำยังไม่เข้า
  const showOperations = position !== 'sales';
  const billingSection =
    showOperations && !viewOnly ? await customerPoBillingSection(po, context, reload) : null;

  const headerCard = element('section', { className: 'card po-overview-card' }, [
    element('div', { className: 'card-row' }, [
      element('div', {
        className: 'card-title',
        text: `ลูกค้า ${po.customers?.name ?? ''}${po.customer_reference ? ` · PO ลูกค้า ${po.customer_reference}` : ''}`,
      }),
      statusChip(status.label, status.tone),
    ]),
    element('div', { className: 'key-values' }, [
      keyValue('ได้รับ', formatDocumentDate(po.received_on)),
      keyValue(
        'กำหนดส่ง',
        po.requested_delivery_date ? formatDocumentDate(po.requested_delivery_date) : '-'
      ),
      keyValue('รายการ', `${items.length}`),
    ]),
    po.cancel_reason
      ? element('div', { className: 'card-subtitle', text: `เหตุผลยกเลิก: ${po.cancel_reason}` })
      : null,
    po.notes ? element('div', { className: 'card-subtitle', text: po.notes }) : null,
  ]);

  const itemCards = items.map((item) => {
    const levels = skuOptions.packagingBySku[item.sku_id] ?? [];
    if (!showOperations)
      return element('div', { className: 'card-row' }, [
        element('strong', { text: [item.skus?.code, item.skus?.name].filter(Boolean).join(' · ') }),
        element('span', { text: describeQuantity(item.ordered_base_units, levels) }),
      ]);
    const progress = progressByItem[item.id];
    const remaining = progress?.remaining_base_units ?? item.ordered_base_units;
    return element('section', { className: 'card' }, [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${item.skus?.code} · ${item.skus?.name}`,
        }),
        remaining > 0 ? statusChip('รอวางแผน', 'purple') : statusChip('วางแผนครบ', 'teal'),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: `สั่ง ${describeQuantity(item.ordered_base_units, levels)}`,
      }),
      element('div', {
        className: 'card-subtitle',
        text: `มีใบสั่งผลิตแล้ว ${formatNumber(progress?.planned_base_units ?? 0, 0)} · เหลือ ${describeQuantity(Math.max(remaining, 0), levels)}`,
      }),
      // ผลิตแล้ว = ได้จริงจาก Batch ที่ปิดแล้ว (ชุด 10) · ตัวอย่าง: ผลิตแล้ว 17,770 จาก 45,000 ซอง
      progress && progress.produced_base_units !== undefined
        ? element('div', {
            className: 'card-subtitle',
            text: `ผลิตแล้ว ${describeQuantity(Number(progress.produced_base_units), levels)} จาก ${describeQuantity(item.ordered_base_units, levels)}`,
          })
        : null,
      // ส่งแล้ว = ใบส่งของที่ปล่อยของแล้ว (ชุด 11) · ตัวอย่าง: ส่งแล้ว 18,000 จาก 59,400 ซอง
      progress && progress.shipped_base_units !== undefined
        ? element('div', {
            className: 'card-subtitle',
            text: `ส่งแล้ว ${describeQuantity(Number(progress.shipped_base_units), levels)} จาก ${describeQuantity(item.ordered_base_units, levels)}`,
          })
        : null,
      showPrices && !viewOnly ? priceEditor(item, priceByItem[item.id], context) : null,
      canCreateOrders && remaining > 0
        ? element('a', {
            className: 'button is-primary is-compact',
            text: 'สร้างใบสั่งผลิต',
            attributes: { href: `#/production-orders/new/${item.id}` },
          })
        : null,
    ]);
  });

  const ordersCard = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ใบสั่งผลิตของ PO นี้' }),
    orders.length === 0 ? element('div', { className: 'card-subtitle', text: 'ยังไม่มี' }) : null,
    ...orders.map((order) =>
      element(
        'a',
        {
          className: 'card-row menu-link',
          attributes: { href: `#/production-orders/${order.id}` },
        },
        [
          element('div', { className: 'list-item-main' }, [
            element('span', { className: 'list-item-title', text: order.document_number }),
            element('span', {
              className: 'list-item-meta',
              text: `${order.planned_batch_count} Batch · ${formatNumber(order.planned_base_units, 0)} หน่วย`,
            }),
          ]),
          statusChip(
            PRODUCTION_ORDER_STATUSES[order.status].label,
            PRODUCTION_ORDER_STATUSES[order.status].tone
          ),
        ]
      )
    ),
  ]);

  container.append(
    subHeader({ title: po.document_number, eyebrow: 'PO / SO ลูกค้า', backHref: '#/customer-pos' }),
    pageBody([
      headerCard,
      edit && !canManageDocuments ? emptyState('บัญชีนี้ไม่มีสิทธิ์แก้ไข PO') : null,
      edit && canManageDocuments && followup?.customer_po_path && followup.so_snapshot
        ? element('a', {
            className: 'button is-primary is-compact',
            text: 'ไปที่ฟอร์มแก้ไข SO',
            attributes: { href: `#/customer-pos/${id}/so?edit=1` },
          })
        : null,
      edit && canManageDocuments && po.status === 'open' && !followup?.customer_po_path
        ? renderPoMetadataEditor(po, context, reload)
        : null,
      !followupResult.ok
        ? element('p', { text: 'โหลดขั้นตอนเอกสาร PO ไม่ได้ กรุณาตรวจ SQL Build 26' })
        : null,
      followup
        ? element('section', { className: 'card sales-document-panel' }, [
            element('h2', { className: 'card-section-title', text: 'เอกสาร PO / ใบสั่งขาย' }),
            element(
              'ol',
              { className: 'po-stages', attributes: { 'aria-label': 'ความคืบหน้า PO / SO' } },
              [
                ['รับ PO ลูกค้า', followup.customer_po_path],
                ['ออกใบสั่งขาย', followup.so_snapshot],
                ['รับ SO ที่ลูกค้าเซ็น', followup.signed_so_path],
              ].map(([label, done], index, stages) => {
                const current = stages.findIndex(([, completed]) => !completed) === index;
                return element(
                  'li',
                  {
                    className: done ? 'is-complete' : current ? 'is-current' : '',
                    attributes: { 'aria-current': current ? 'step' : undefined },
                  },
                  [
                    element('strong', { text: label }),
                    element('span', {
                      text: done ? 'เรียบร้อย' : current ? 'กำลังดำเนินการ' : 'รอขั้นตอนก่อนหน้า',
                    }),
                  ]
                );
              })
            ),
            !viewOnly && canManageDocuments && waitingForPo && po.status === 'open'
              ? salesDocumentUpload({
                  context,
                  targetId: id,
                  kind: 'po',
                  label: 'แนบ PO ลูกค้าและสร้าง SO',
                  reload,
                })
              : null,
            canManageDocuments && followup.customer_po_path
              ? salesFileLink(context, followup.customer_po_path, 'เปิด PO ของลูกค้า')
              : null,
            canManageDocuments && followup.so_snapshot
              ? element('a', {
                  className: 'button is-primary is-compact',
                  text: 'เปิดใบสั่งขาย (SO)',
                  attributes: { href: `#/customer-pos/${id}/so${viewOnly ? '?view=1' : ''}` },
                })
              : null,
            !viewOnly && canManageDocuments && followup.so_snapshot && !followup.signed_so_path
              ? salesDocumentUpload({
                  context,
                  targetId: id,
                  kind: 'so',
                  label: 'บันทึก SO ที่ลูกค้าเซ็น',
                  reload,
                })
              : null,
            canManageDocuments && followup.signed_so_path
              ? salesFileLink(context, followup.signed_so_path, 'เปิด SO ที่ลูกค้าเซ็น')
              : null,
          ])
        : null,
      element('details', { className: 'card po-support', attributes: { open: !followup } }, [
        element('summary', { text: `รายการสินค้า (${items.length})` }),
        ...itemCards,
        writable && !waitingForPo && po.status === 'open'
          ? renderAddItems(po, skuOptions, context, reload)
          : null,
      ]),
      showOperations && !waitingForPo
        ? element('details', { className: 'card po-support' }, [
            element('summary', { text: 'บัญชีและการผลิต' }),
            billingSection,
            ordersCard,
            writable && po.status === 'open' ? renderPoStatusActions(po, context, reload) : null,
          ])
        : null,
      // ไทม์ไลน์ปิดอัตโนมัติ/เปิดกลับ (ชุด 12)
      showOperations && (eventResult.data ?? []).length
        ? element('section', { className: 'card' }, [
            element('h2', { className: 'card-section-title', text: 'ไทม์ไลน์ปิด/เปิด PO' }),
            ...(eventResult.data ?? []).map((event) =>
              element('div', {
                className: 'card-subtitle',
                text: `${formatThaiDateTime(event.created_at)} · ${event.event_type === 'auto_completed' ? 'ปิดอัตโนมัติ' : 'เปิดกลับ'} — ${event.note ?? ''} · ${event.created_by_name ?? 'ระบบ'}`,
              })
            ),
          ])
        : null,
      !viewOnly && po.status === 'completed' && position === 'executive'
        ? reopenForm({
            title: 'เปิด PO กลับ (ผู้บริหาร)',
            buttonText: 'เปิด PO กลับ',
            rpcName: 'reopen_customer_po',
            buildArgs: (reason) => ({ target_po_id: po.id, reason }),
            context,
            reload,
          })
        : null,
      !viewOnly
        ? createTagEditor({
            dataService: context.dataService,
            entityType: 'customer_po',
            entityId: id,
            profile: context.sessionStore.getState().profile,
          })
        : null,
    ])
  );
}

function keyValue(label, value) {
  return element('div', { className: 'key-value' }, [
    element('span', { className: 'key-value-label', text: label }),
    element('span', { className: 'key-value-value', text: value }),
  ]);
}

function renderAddItems(po, skuOptions, context, reload) {
  const itemRows = createPoItemRows(skuOptions);
  const message = createMessage();
  const button = element('button', {
    className: 'button is-compact',
    text: 'บันทึกรายการเพิ่ม',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    const { items, errorMessage } = itemRows.readItems();
    if (errorMessage) return message.showError(errorMessage);
    setBusy(button, true);
    const result = await context.dataService.insertMany(
      'customer_po_items',
      items.map((item) => ({ ...item, customer_po_id: po.id }))
    );
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'button is-compact', text: '+ เพิ่มรายการใน PO' }),
    itemRows.element,
    message.element,
    button,
  ]);
}

function renderPoStatusActions(po, context, reload) {
  const message = createMessage();
  const reasonInput = element('textarea', {
    attributes: { placeholder: 'เหตุผลการยกเลิก (บังคับ)', 'aria-label': 'เหตุผลการยกเลิก' },
  });
  const completeButton = element('button', {
    className: 'button is-compact',
    text: 'ปิด PO (ส่งครบแล้ว)',
    attributes: { type: 'button' },
  });
  const cancelButton = element('button', {
    className: 'button is-danger is-compact',
    text: 'ยกเลิก PO',
    attributes: { type: 'button' },
  });
  const update = async (button, values) => {
    setBusy(button, true);
    const result = await context.dataService.update('customer_purchase_orders', po.id, values);
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  };
  completeButton.addEventListener(
    'click',
    () =>
      window.confirm('ปิด PO นี้ว่าส่งครบแล้ว?') && update(completeButton, { status: 'completed' })
  );
  cancelButton.addEventListener('click', () => {
    if (!reasonInput.value.trim()) return message.showError('กรอกเหตุผลการยกเลิกก่อน');
    if (window.confirm('ยกเลิก PO นี้?'))
      update(cancelButton, { status: 'cancelled', cancel_reason: reasonInput.value.trim() });
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'button is-compact', text: 'ปิด / ยกเลิก PO' }),
    element('div', { className: 'form' }, [
      completeButton,
      element('label', { className: 'field' }, [reasonInput]),
      cancelButton,
      message.element,
    ]),
  ]);
}

/** ราคาขายต่อหน่วยเล็กสุด (ก่อน VAT) — ผู้บริหาร/การเงิน · ใช้ตอนวางบิล · ตัวอย่าง: 4.50 บาท/ซอง */
function priceEditor(item, currentPrice, context) {
  const message = createMessage();
  const input = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      step: '0.0001',
      min: '0',
      'aria-label': `ราคาต่อหน่วย ${item.skus?.code ?? ''}`,
      placeholder: 'ราคา/หน่วยเล็กสุด (ก่อน VAT)',
    },
  });
  input.value = currentPrice ?? '';
  const button = element('button', {
    className: 'button is-compact',
    text: 'บันทึกราคา',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (input.value === '' || Number(input.value) < 0) return message.showError('กรอกราคาไม่ติดลบ');
    setBusy(button, true);
    const result = await context.dataService.rpc('set_customer_po_item_price', {
      target_item_id: item.id,
      unit_price: Number(input.value),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    message.showSuccess('บันทึกราคาแล้ว');
  });
  return element('div', { className: 'list' }, [
    element('span', {
      className: 'field-label',
      text: 'ราคาขาย/หน่วยเล็กสุด (ก่อน VAT · เห็นเฉพาะผู้บริหาร/การเงิน)',
    }),
    element(
      'div',
      { className: 'formula-row', style: { 'grid-template-columns': 'minmax(0, 1fr) auto' } },
      [input, button]
    ),
    message.element,
  ]);
}

function renderPoMetadataEditor(po, { dataService }, reload) {
  const message = createMessage();
  const setup = (label, name, value, type) => {
    const control = element(type === 'textarea' ? 'textarea' : 'input', {
      attributes: { name, type: type === 'textarea' ? undefined : type },
    });
    control.value = value ?? '';
    return element('label', { className: 'field' }, [label, control]);
  };
  const save = element('button', {
    className: 'button is-primary is-compact',
    text: 'บันทึกข้อมูล PO',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'card form' }, [
    element('h2', { className: 'card-section-title', text: 'แก้ไขข้อมูล PO' }),
    setup('เลข PO ของลูกค้า', 'reference', po.customer_reference, 'text'),
    setup('กำหนดส่ง', 'delivery', po.requested_delivery_date, 'date'),
    setup('หมายเหตุ', 'notes', po.notes, 'textarea'),
    message.element,
    save,
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    setBusy(save, true);
    const result = await dataService.rpc('edit_customer_po_summary', {
      target_id: po.id,
      reference_text: form.elements.reference.value,
      delivery_on: form.elements.delivery.value || null,
      notes_text: form.elements.notes.value,
    });
    setBusy(save, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return form;
}
