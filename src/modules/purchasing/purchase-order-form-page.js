/**
 * ทำ/แก้ใบสั่งซื้อ (PO) — จัดซื้อ ผู้บริหาร
 * route: #/purchasing/orders/new · #/purchasing/orders/new/:requestId (จากใบขอซื้อ) · #/purchasing/orders/:id/edit (ร่าง)
 * ตารางที่ใช้: suppliers, v_materials, v_material_latest_prices, purchase_requests/items, v_purchase_orders,
 *              purchase_order_items, purchase_order_item_prices, save_purchase_order()
 * กติกาสำคัญ:
 *  - เลข PO-ปีพ.ศ.-0001 ฐานข้อมูลออกให้ · บันทึกทั้งใบในคำสั่งเดียว · แก้ได้เฉพาะร่าง
 *  - ราคาตั้งต้น = ราคาซื้อล่าสุด (ไม่มี → ต้นทุนมาตรฐาน) แก้ได้ · PO แสดงชื่อสารจริง (Blueprint 11.2: PO Supplier = ชื่อ)
 *  - ยอดเงินคิดแบบเดียวกับ view: รวมก่อน VAT + VAT% = รวมทั้งสิ้น
 */
import { element, emptyState } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatNumber, thaiDateKey } from '../../shared/utils/thai-format.js';
import { calculatePurchaseTotals, VAT_OPTIONS } from './purchasing-helpers.js';

export async function renderPurchaseOrderFormPage(container, { id, requestId }, context) {
  const { dataService } = context;
  const isEdit = id !== undefined;
  const [supplierResult, materialResult, priceResult] = await Promise.all([
    dataService.list('suppliers', {
      filters: [['is_active', 'eq', true]],
      order: [['name', true]],
    }),
    dataService.list('v_materials', {
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    dataService.list('v_material_latest_prices'),
  ]);

  let order = null;
  let request = null;
  let initialItems = [];
  if (isEdit) {
    const [orderResult, itemResult] = await Promise.all([
      dataService.getById('v_purchase_orders', id),
      dataService.list('purchase_order_items', {
        select: '*, purchase_order_item_prices(unit_price)',
        filters: [['purchase_order_id', 'eq', id]],
        order: [['sort_order', true]],
      }),
    ]);
    order = orderResult.data;
    if (!order || order.status !== 'draft') {
      container.append(
        subHeader({ title: 'แก้ใบสั่งซื้อ', backHref: `#/purchasing/orders/${id}` }),
        pageBody([emptyState('แก้ได้เฉพาะใบสั่งซื้อที่เป็นร่าง')])
      );
      return;
    }
    initialItems = (itemResult.data ?? []).map((item) => ({
      materialId: item.material_id,
      quantity: item.quantity,
      unitPrice: item.purchase_order_item_prices?.unit_price ?? '',
      requestItemId: item.purchase_request_item_id,
    }));
  } else if (requestId) {
    const [requestResult, itemResult] = await Promise.all([
      dataService.getById('purchase_requests', requestId),
      dataService.list('purchase_request_items', {
        filters: [['purchase_request_id', 'eq', requestId]],
        order: [['sort_order', true]],
      }),
    ]);
    request = requestResult.data;
    initialItems = (itemResult.data ?? []).map((item) => ({
      materialId: item.material_id,
      quantity: item.quantity,
      unitPrice: null,
      requestItemId: item.id,
    }));
  }

  const materials = materialResult.data ?? [];
  const materialById = Object.fromEntries(materials.map((material) => [material.id, material]));
  const priceOf = (materialId, type) =>
    (priceResult.data ?? []).find(
      (row) => row.material_id === materialId && row.price_type === type
    )?.unit_price;
  const suggestedPrice = (materialId) =>
    priceOf(materialId, 'last_purchase') ?? priceOf(materialId, 'standard') ?? '';

  const fields = [
    {
      name: 'supplier_id',
      label: 'Supplier',
      type: 'select',
      required: true,
      options: (supplierResult.data ?? []).map((row) => ({ value: row.id, label: row.name })),
    },
    {
      name: 'required_by',
      label: 'ต้องการของภายใน (กำหนดส่ง)',
      type: 'date',
      defaultValue: request?.needed_by ?? thaiDateKey(new Date()),
    },
    {
      name: 'vat_percent',
      label: 'VAT',
      type: 'select',
      required: true,
      options: VAT_OPTIONS,
      defaultValue: '7',
    },
    { name: 'notes', label: 'หมายเหตุ', type: 'textarea' },
  ];
  const initialValues = order ? { ...order, vat_percent: String(Number(order.vat_percent)) } : {};
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true } },
    fields.map((field) => createFormField(field, initialValues[field.name] ?? field.defaultValue))
  );

  const rows = [];
  const rowList = element('div', { className: 'list' });
  const totalsLine = element('div', { className: 'callout tone-teal' });
  const recompute = () => {
    const vat = Number(form.elements.namedItem('vat_percent').value || 0);
    const totals = calculatePurchaseTotals(
      rows.map((row) => ({
        quantity: row.quantityInput.value || 0,
        unitPrice: row.priceInput.value || 0,
      })),
      vat
    );
    totalsLine.textContent = `รวมก่อน VAT ${formatMoney(totals.subtotal)} · VAT ${formatMoney(totals.vatAmount)} · รวม ${formatMoney(totals.total)} บาท`;
  };
  const addRow = (item = {}) => {
    const select = element('select', { attributes: { 'aria-label': 'สาร' } }, [
      element('option', { text: 'เลือกสาร...', attributes: { value: '' } }),
      ...materials.map((material) =>
        element('option', {
          text: `${material.code} · ${material.material_name ?? ''} (${material.stock_unit})`,
          attributes: { value: material.id },
        })
      ),
    ]);
    select.value = item.materialId ?? '';
    const quantityInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: 'any',
        min: '0',
        'aria-label': 'จำนวน',
        placeholder: 'จำนวน',
      },
    });
    quantityInput.value = item.quantity ?? '';
    const priceInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: 'any',
        min: '0',
        'aria-label': 'ราคาต่อหน่วย',
        placeholder: 'บาท/หน่วย',
      },
    });
    priceInput.value =
      item.unitPrice === null || item.unitPrice === undefined
        ? suggestedPrice(item.materialId)
        : item.unitPrice;
    const hint = element('div', { className: 'formula-computed' });
    const updateHint = () => {
      const material = materialById[select.value];
      const last = priceOf(select.value, 'last_purchase');
      hint.textContent = material
        ? `${material.stock_unit} · ราคาซื้อล่าสุด ${last === undefined ? '-' : formatNumber(last, 4)}`
        : '';
    };
    select.addEventListener('change', () => {
      if (!priceInput.value) priceInput.value = suggestedPrice(select.value);
      updateHint();
      recompute();
    });
    [quantityInput, priceInput].forEach((input) => input.addEventListener('input', recompute));
    const removeButton = element('button', {
      className: 'icon-button',
      text: '✕',
      attributes: { type: 'button', 'aria-label': 'ลบแถว' },
    });
    const row = { select, quantityInput, priceInput, requestItemId: item.requestItemId ?? null };
    const rowElement = element(
      'div',
      { className: 'formula-row', style: { 'grid-template-columns': 'minmax(0, 1fr) 44px' } },
      [
        select,
        removeButton,
        element('div', { className: 'field-grid', style: { 'grid-column': '1 / -1' } }, [
          quantityInput,
          priceInput,
        ]),
        hint,
      ]
    );
    removeButton.addEventListener('click', () => {
      rows.splice(rows.indexOf(row), 1);
      rowElement.remove();
      recompute();
    });
    rows.push(row);
    rowList.append(rowElement);
    updateHint();
  };
  (initialItems.length ? initialItems : [{}]).forEach(addRow);
  form.elements.namedItem('vat_percent').addEventListener('change', recompute);
  recompute();

  const addRowButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มแถว',
    attributes: { type: 'button' },
  });
  addRowButton.addEventListener('click', () => addRow());
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: isEdit ? 'บันทึกการแก้ไข' : 'บันทึกเป็นร่าง',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    const values = readFormValues(form, fields);
    const fieldError = validateFieldValues(fields, values);
    if (fieldError) return message.showError(fieldError);
    const items = rows
      .filter((row) => row.select.value || row.quantityInput.value)
      .map((row) => ({
        material_id: row.select.value,
        quantity: Number(row.quantityInput.value),
        unit_price: row.priceInput.value === '' ? null : Number(row.priceInput.value),
        purchase_request_item_id: row.requestItemId,
      }));
    const invalid = items.findIndex(
      (item) =>
        !item.material_id || !(item.quantity > 0) || item.unit_price === null || item.unit_price < 0
    );
    if (items.length === 0) return message.showError('เพิ่มสารอย่างน้อย 1 รายการ');
    if (invalid >= 0)
      return message.showError(`แถวที่ ${invalid + 1}: เลือกสาร กรอกจำนวน > 0 และราคา ≥ 0`);
    setBusy(saveButton, true);
    const result = await dataService.rpc('save_purchase_order', {
      target_order_id: order?.id ?? null,
      supplier_id: values.supplier_id,
      items,
      required_by: values.required_by,
      vat_percent: Number(values.vat_percent),
      purchase_request_id: order?.purchase_request_id ?? request?.id ?? null,
      production_order_id: order?.production_order_id ?? request?.production_order_id ?? null,
      notes: values.notes,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (context.onEditSaved) return context.onEditSaved();
    window.location.hash = `#/purchasing/orders/${result.data.id}`;
  });

  container.append(
    subHeader({
      title: isEdit ? `แก้ ${order.document_number}` : 'ใบสั่งซื้อใหม่',
      eyebrow: request ? `จากใบขอซื้อ ${request.document_number}` : 'จัดซื้อ',
      backHref: isEdit ? `#/purchasing/orders/${id}` : '#/purchasing',
    }),
    pageBody([
      order?.returned_reason
        ? element('div', {
            className: 'callout tone-red',
            text: `ผู้บริหารตีกลับ: ${order.returned_reason}`,
          })
        : null,
      element('section', { className: 'card' }, [form]),
      element('section', { className: 'card' }, [
        element('h2', {
          className: 'card-section-title',
          text: 'รายการสาร (จำนวน · ราคาต่อหน่วยก่อน VAT)',
        }),
        rowList,
        addRowButton,
        totalsLine,
      ]),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [saveButton])
  );
}
