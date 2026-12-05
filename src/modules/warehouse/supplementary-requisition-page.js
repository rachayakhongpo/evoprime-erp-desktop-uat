/**
 * ขอเบิกเสริมระหว่างผลิต (ผลิตขอ → คลังจ่าย) — ผลิต วางแผน ผู้จัดการ ผู้บริหาร
 * route: #/requisitions/new/:orderId
 * ตารางที่ใช้: v_production_orders, v_bom_item_quantities (สารใน BOM ขึ้นก่อน), materials + create_supplementary_requisition()
 * กติกาสำคัญ: ต้องมีเหตุผล (เช่น หกระหว่างผสม) · สารแสดงเป็น Code (Blueprint 11.2) · จำนวนเป็นหน่วยสต็อก
 * ตัวอย่าง: MO-2026-0004 ขอ M-0017 5 kg เหตุผล "หกระหว่างผสม" → RQ-2026-0005 (เสริม) รอคลังจ่าย
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';

export async function renderSupplementaryRequisitionPage(container, { orderId }, context) {
  const { dataService } = context;
  const orderResult = await dataService.getById('v_production_orders', orderId);
  const order = orderResult.data;
  if (!order) {
    container.append(
      subHeader({ title: 'ขอเบิกเสริม', backHref: '#/requisitions' }),
      pageBody([emptyState(orderResult.errorMessage ?? 'ไม่พบใบสั่งผลิต')])
    );
    return;
  }
  const [bomResult, materialResult] = await Promise.all([
    dataService.list('v_bom_item_quantities', { filters: [['bom_id', 'eq', order.bom_id]] }),
    dataService.list('materials', {
      select: 'id, code, stock_unit',
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
  ]);
  const bomIds = new Set((bomResult.data ?? []).map((row) => row.material_id));
  const materials = [...(materialResult.data ?? [])].sort(
    (first, second) => Number(bomIds.has(second.id)) - Number(bomIds.has(first.id))
  );
  const rows = [];
  const list = element('div', { className: 'list' });
  const addRow = () => {
    const select = element('select', { attributes: { 'aria-label': 'สาร (Code)' } }, [
      element('option', { text: 'เลือกสาร...', attributes: { value: '' } }),
      ...materials.map((material) =>
        element('option', {
          text: `${material.code} (${material.stock_unit})${bomIds.has(material.id) ? ' · ใน BOM' : ''}`,
          attributes: { value: material.id },
        })
      ),
    ]);
    const quantity = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        min: '0',
        step: 'any',
        placeholder: 'จำนวน',
        'aria-label': 'จำนวน',
      },
    });
    rows.push({ select, quantity });
    list.append(
      element(
        'div',
        { className: 'formula-row', style: { 'grid-template-columns': 'minmax(0, 1fr) 120px' } },
        [select, quantity]
      )
    );
  };
  addRow();
  const reasonInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เช่น หกระหว่างผสม / ชั่งซ้ำเกิน',
      'aria-label': 'เหตุผล',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary is-large',
    text: 'ส่งขอเบิกเสริม → คลัง',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    message.clear();
    const items = rows
      .filter((row) => row.select.value)
      .map((row) => ({ material_id: row.select.value, quantity: Number(row.quantity.value) }));
    if (!items.length) return message.showError('เลือกสารอย่างน้อย 1 รายการ');
    if (items.some((item) => !(item.quantity > 0))) return message.showError('กรอกจำนวนมากกว่า 0');
    if (!reasonInput.value.trim()) return message.showError('ใส่เหตุผล');
    setBusy(button, true);
    const result = await dataService.rpc('create_supplementary_requisition', {
      target_order_id: orderId,
      items,
      reason: reasonInput.value.trim(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('requisition_created', {
      documentNumber: result.data.document_number,
      link: `#/requisitions/${result.data.id}`,
    });
    window.location.hash = `#/requisitions/${result.data.id}`;
  });
  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มสาร',
    attributes: { type: 'button' },
  });
  addButton.addEventListener('click', addRow);
  container.append(
    subHeader({
      title: 'ขอเบิกเสริม',
      eyebrow: `${order.document_number} · ${order.sku_name}`,
      backHref: `#/production-orders/${orderId}`,
    }),
    pageBody([
      element('section', { className: 'card' }, [list, addButton]),
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'เหตุผล *' }),
        reasonInput,
      ]),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [button])
  );
}
