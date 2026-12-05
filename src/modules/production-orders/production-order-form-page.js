/**
 * สร้างใบสั่งผลิต
 * route: #/production-orders/new/:poItemId (จากรายการ PO ลูกค้า) · #/production-orders/new (ผลิตเก็บ)
 * ตารางที่ใช้: customer_po_items, v_customer_po_item_progress, boms (active), production_orders
 * กติกาสำคัญ (Blueprint 4.2):
 *  - 1 ใบ = 1 SKU = 1 BOM (เวอร์ชันที่ใช้งานตอนนี้ ระบบตรึงไว้) · 1 PO ลูกค้า สร้างได้หลายใบ
 *  - แนะนำจำนวน Batch = ปัดขึ้น (ยอดที่ยังไม่มีใบสั่งผลิต ÷ ได้ต่อ Batch) แก้ได้
 *  - SKU ที่ยังไม่มี BOM ใช้งาน สร้างไม่ได้ (บอกให้ R&D เปิดใช้ BOM ก่อน)
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { describeQuantity, suggestBatchCount } from '../customers/customer-po-helpers.js';
import { groupPackagingBySku } from '../customers/customer-po-item-rows.js';

export async function renderProductionOrderFormPage(container, { poItemId }, context) {
  const { dataService } = context;
  const [activeBoms, packaging, skus] = await Promise.all([
    dataService.list('boms', { filters: [['status', 'eq', 'active']] }),
    dataService.list('sku_packaging_levels'),
    dataService.list('skus', { filters: [['is_active', 'eq', true]], order: [['code', true]] }),
  ]);
  const bomBySku = Object.fromEntries((activeBoms.data ?? []).map((bom) => [bom.sku_id, bom]));
  const packagingBySku = groupPackagingBySku(packaging.data ?? []);

  let poItem = null;
  let remaining = null;
  if (poItemId) {
    const [itemResult, progressResult] = await Promise.all([
      dataService.getById(
        'customer_po_items',
        poItemId,
        '*, skus(code, name), customer_purchase_orders(id, document_number, requested_delivery_date, customers(name))'
      ),
      dataService.list('v_customer_po_item_progress', {
        filters: [['customer_po_item_id', 'eq', poItemId]],
      }),
    ]);
    poItem = itemResult.data;
    if (!poItem) {
      container.append(
        subHeader({ title: 'สร้างใบสั่งผลิต', backHref: '#/production-orders' }),
        pageBody([emptyState('ไม่พบรายการ PO ลูกค้า')])
      );
      return;
    }
    remaining = progressResult.data?.[0]?.remaining_base_units ?? poItem.ordered_base_units;
  }

  const skuOptions = (skus.data ?? []).map((sku) => ({
    value: sku.id,
    label: `${sku.code} · ${sku.name}${bomBySku[sku.id] ? '' : ' (ยังไม่มี BOM ใช้งาน)'}`,
  }));
  const initialBom = poItem ? bomBySku[poItem.sku_id] : null;
  const fields = [
    ...(poItem
      ? []
      : [
          {
            name: 'sku_id',
            label: 'SKU (ผลิตเก็บ)',
            type: 'select',
            required: true,
            options: skuOptions,
          },
        ]),
    {
      name: 'planned_batch_count',
      label: 'จำนวน Batch',
      type: 'integer',
      min: 1,
      required: true,
      defaultValue: initialBom
        ? suggestBatchCount(remaining, initialBom.output_base_units_per_batch)
        : 1,
      hint: initialBom
        ? `Batch ละ ${formatNumber(initialBom.batch_size)} ${initialBom.batch_unit} ได้ ${formatNumber(initialBom.output_base_units_per_batch, 0)} หน่วย`
        : undefined,
    },
    {
      name: 'due_date',
      label: 'กำหนดเสร็จ/ส่ง',
      type: 'date',
      defaultValue:
        poItem?.customer_purchase_orders?.requested_delivery_date ??
        poItem?.requested_delivery_date,
    },
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
  ];
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true, id: 'form-production-order' } },
    fields.map((field) => createFormField(field, field.defaultValue))
  );
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'สร้างใบสั่งผลิต',
    attributes: { type: 'submit', form: 'form-production-order' },
  });

  const sourceCard = poItem
    ? element('section', { className: 'card' }, [
        element('div', {
          className: 'card-title',
          text: `${poItem.skus.code} · ${poItem.skus.name}`,
        }),
        element('div', {
          className: 'card-subtitle',
          text: `${poItem.customer_purchase_orders.document_number} · ${poItem.customer_purchase_orders.customers?.name ?? ''}`,
        }),
        element('div', {
          className: 'card-subtitle',
          text: `ยังไม่มีใบสั่งผลิต ${describeQuantity(Math.max(remaining, 0), packagingBySku[poItem.sku_id] ?? [])}`,
        }),
        initialBom
          ? element('div', {
              className: 'muted',
              text: `ใช้ BOM เวอร์ชัน ${initialBom.version} (ใช้งานอยู่)`,
            })
          : element('div', {
              className: 'form-message',
              dataset: { kind: 'error' },
              text: 'SKU นี้ยังไม่มี BOM ใช้งาน — ให้ R&D เปิดใช้ BOM ก่อน',
            }),
      ])
    : element('section', { className: 'card' }, [
        element('div', {
          className: 'card-subtitle',
          text: 'ผลิตเก็บ: ใบสั่งผลิตไม่ผูกลูกค้า (Blueprint 10)',
        }),
      ]);

  container.append(
    subHeader({
      title: 'สร้างใบสั่งผลิต',
      eyebrow: 'ใบสั่งผลิต',
      backHref: poItem ? `#/customer-pos/${poItem.customer_po_id}` : '#/production-orders',
    }),
    pageBody([sourceCard, element('section', { className: 'card' }, [form, message.element])]),
    element('div', { className: 'action-bar' }, [saveButton])
  );

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const values = readFormValues(form, fields);
    const errorMessage = validateFieldValues(fields, values);
    if (errorMessage) return message.showError(errorMessage);
    const skuId = poItem ? poItem.sku_id : values.sku_id;
    const bom = bomBySku[skuId];
    if (!bom) return message.showError('SKU นี้ยังไม่มี BOM ใช้งาน — ให้ R&D เปิดใช้ BOM ก่อน');

    setBusy(saveButton, true);
    const result = await dataService.insert('production_orders', {
      customer_po_item_id: poItem?.id ?? null,
      sku_id: skuId,
      bom_id: bom.id,
      planned_batch_count: values.planned_batch_count,
      due_date: values.due_date,
      notes: values.notes,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('production_order_created', {
      documentNumber: result.data.document_number,
      link: `#/production-orders/${result.data.id}`,
    });
    window.location.hash = `#/production-orders/${result.data.id}`;
  });
}
