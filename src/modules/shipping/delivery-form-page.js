/**
 * ทำใบส่งของ (DN) — เลือกลูกค้า/PO ลูกค้า → จำนวนต่อ SKU เป็นลัง (+เศษ) → ระบบเลือก Lot FG พร้อมส่งตาม FIFO
 * route: #/shipping/new
 * ตารางที่ใช้: customers, customer_purchase_orders, customer_po_items, v_customer_po_item_progress,
 *              v_fg_available_lots, sku_packaging_levels + create_delivery_note()
 * กติกาสำคัญ:
 *  - ส่งได้เฉพาะ Lot FG "พร้อมส่ง" (QC FG ผ่าน) · ยอดที่จองในใบรออนุมัติอื่นนับเป็นใช้แล้ว
 *  - ส่งบางส่วนได้ (PO ลูกค้าแสดงส่งแล้ว X จาก Y) · สร้างแล้ว "รออนุมัติปล่อย" (ยังไม่ตัด FG)
 *  - ไม่มีราคาในหน้านี้ (ราคาอยู่ใบวางบิล — ผู้บริหาร/การเงิน)
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { formatFgQuantity } from '../warehouse/inventory-helpers.js';
import { isLotUsableForPo, packedBaseUnits, pickFifoLots } from './shipping-helpers.js';

const field = (label, control) =>
  element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    control,
  ]);
const textInput = (label, value = '') => {
  const input = element('input', { attributes: { type: 'text', 'aria-label': label } });
  input.value = value ?? '';
  return input;
};

export async function renderDeliveryFormPage(container, _params, context) {
  const { dataService } = context;
  const [customerResult, availableResult] = await Promise.all([
    dataService.list('customers', {
      filters: [['is_active', 'eq', true]],
      order: [['name', true]],
    }),
    dataService.list('v_fg_available_lots', { order: [['fifo_rank', true]] }),
  ]);
  const customers = customerResult.data ?? [];
  const available = (availableResult.data ?? []).filter(
    (lot) => Number(lot.available_quantity) > 0
  );
  const skuIds = [...new Set(available.map((lot) => lot.sku_id))];
  const levelResult = skuIds.length
    ? await dataService.list('sku_packaging_levels', {
        filters: [['sku_id', 'in', `(${skuIds.join(',')})`]],
        order: [['level', true]],
      })
    : { data: [] };
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);

  const message = createMessage();
  const customerSelect = element('select', { attributes: { 'aria-label': 'ลูกค้า' } }, [
    element('option', { text: 'เลือกลูกค้า...', attributes: { value: '' } }),
    ...customers.map((customer) =>
      element('option', { text: customer.name, attributes: { value: customer.id } })
    ),
  ]);
  const poSelect = element('select', { attributes: { 'aria-label': 'PO ลูกค้า' } });
  const plannedDate = element('input', { attributes: { type: 'date', 'aria-label': 'วันส่ง' } });
  plannedDate.value = new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
  const carrier = textInput('ขนส่ง');
  const vehicle = textInput('ทะเบียนรถ');
  const driver = textInput('คนขับ');
  const destination = textInput('ปลายทาง');
  const notes = textInput('หมายเหตุ');
  const skuList = element('div', { className: 'list' });
  let rows = [];
  let poItems = [];
  let progressByItem = {};

  const loadPos = async () => {
    poSelect.replaceChildren(
      element('option', { text: '— ไม่ผูก PO —', attributes: { value: '' } })
    );
    if (!customerSelect.value) return;
    const customer = customers.find((row) => row.id === customerSelect.value);
    destination.value = customer?.address ?? '';
    const poResult = await dataService.list('customer_purchase_orders', {
      filters: [
        ['customer_id', 'eq', customerSelect.value],
        ['status', 'eq', 'open'],
      ],
      order: [['received_on', true]],
    });
    for (const po of poResult.data ?? [])
      poSelect.append(
        element('option', {
          text: `${po.document_number}${po.customer_reference ? ` · ${po.customer_reference}` : ''}`,
          attributes: { value: po.id },
        })
      );
    if ((poResult.data ?? []).length === 1) poSelect.value = poResult.data[0].id;
  };
  const loadPoItems = async () => {
    poItems = [];
    progressByItem = {};
    if (!poSelect.value) return;
    const [itemResult, progressResult] = await Promise.all([
      dataService.list('customer_po_items', {
        filters: [['customer_po_id', 'eq', poSelect.value]],
      }),
      dataService.list('v_customer_po_item_progress', {
        filters: [['customer_po_id', 'eq', poSelect.value]],
      }),
    ]);
    poItems = itemResult.data ?? [];
    progressByItem = Object.fromEntries(
      (progressResult.data ?? []).map((row) => [row.customer_po_item_id, row])
    );
  };

  const renderSkus = () => {
    const customerId = customerSelect.value;
    if (!customerId) {
      skuList.replaceChildren(element('div', { className: 'muted', text: 'เลือกลูกค้าก่อน' }));
      rows = [];
      return;
    }
    // Lot ที่จองให้ PO ลูกค้าอื่น (ยังเปิด) ใช้ไม่ได้ — ฐานข้อมูลบังคับอีกชั้น (ชุด 24)
    const lots = available.filter(
      (lot) =>
        (!lot.sku_customer_id || lot.sku_customer_id === customerId) &&
        isLotUsableForPo(lot, poSelect.value || null)
    );
    const bySku = {};
    for (const lot of lots) (bySku[lot.sku_id] ??= []).push(lot);
    rows = Object.entries(bySku).map(([skuId, skuLots]) => {
      const levels = levelsBySku[skuId] ?? [];
      const sorted = [...levels].sort((first, second) => second.level - first.level);
      const total = skuLots.reduce((sum, lot) => sum + Number(lot.available_quantity), 0);
      const poItem = poItems.find((item) => item.sku_id === skuId);
      const progress = poItem ? progressByItem[poItem.id] : null;
      const remainingOnPo = progress
        ? Number(progress.ordered_base_units) - Number(progress.shipped_base_units ?? 0)
        : null;
      const inputs = (sorted.length ? sorted : [{ level: 1, unit_name: 'หน่วย' }]).map(
        (level, index) => ({
          level: level.level,
          input: element('input', {
            attributes: {
              type: 'number',
              inputmode: 'numeric',
              min: '0',
              step: '1',
              'aria-label': `ส่ง ${skuLots[0].sku_code} (${level.unit_name})`,
              placeholder: index === 0 ? level.unit_name : `เศษ (${level.unit_name})`,
            },
          }),
        })
      );
      const preview = element('div', { className: 'card-subtitle' });
      const units = () =>
        packedBaseUnits(
          levels,
          Object.fromEntries(inputs.map((item) => [item.level, item.input.value || 0]))
        );
      const refresh = () => {
        const wanted = units();
        if (!wanted) {
          preview.textContent = '';
          return;
        }
        const { picks, shortage } = pickFifoLots(skuLots, wanted);
        preview.textContent = [
          `= ${formatFgQuantity(levels, wanted)}`,
          ...picks.map((pick) => `${pick.lot_number} ${formatNumber(pick.base_units, 0)}`),
          shortage > 0 ? `ขาด ${formatNumber(shortage, 0)}` : null,
          remainingOnPo !== null && wanted > remainingOnPo ? 'เกินยอดค้างส่งใน PO' : null,
        ]
          .filter(Boolean)
          .join(' · ');
        preview.style.color = shortage > 0 ? 'var(--color-red)' : '';
      };
      inputs.forEach((item) => item.input.addEventListener('input', refresh));
      return {
        skuId,
        skuLots,
        levels,
        poItemId: poItem?.id ?? null,
        units,
        element: element('div', { className: 'card' }, [
          element('div', {
            className: 'card-title',
            text: `${skuLots[0].sku_code} · ${skuLots[0].sku_name}`,
          }),
          element('div', {
            className: 'card-subtitle',
            text: [
              `พร้อมส่ง ${formatFgQuantity(levels, total)}`,
              remainingOnPo !== null
                ? `ค้างส่งตาม PO ${formatFgQuantity(levels, Math.max(remainingOnPo, 0))}`
                : null,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
          element(
            'div',
            { className: 'field-grid' },
            inputs.map((item) => item.input)
          ),
          preview,
        ]),
      };
    });
    skuList.replaceChildren(
      ...(rows.length
        ? rows.map((row) => row.element)
        : [emptyState('ไม่มี FG พร้อมส่งของลูกค้านี้ (ต้องแพ็คและ QC FG ผ่านก่อน)')])
    );
  };

  customerSelect.addEventListener('change', async () => {
    await loadPos();
    await loadPoItems();
    renderSkus();
  });
  poSelect.addEventListener('change', async () => {
    await loadPoItems();
    renderSkus();
  });
  renderSkus();

  const submit = element('button', {
    className: 'button is-primary is-large',
    text: 'สร้างใบส่งของ → ขออนุมัติปล่อย',
    attributes: { type: 'button' },
  });
  submit.addEventListener('click', async () => {
    message.clear();
    if (!customerSelect.value) return message.showError('เลือกลูกค้า');
    const items = [];
    for (const row of rows) {
      const wanted = row.units();
      if (wanted === null) return message.showError('จำนวนต้องเป็นจำนวนเต็มไม่ติดลบ');
      if (!wanted) continue;
      const { picks, shortage } = pickFifoLots(row.skuLots, wanted);
      if (shortage > 0)
        return message.showError(
          `${row.skuLots[0].sku_code} พร้อมส่งไม่พอ (ขาด ${formatNumber(shortage, 0)})`
        );
      for (const pick of picks)
        items.push({
          lot_id: pick.lot_id,
          base_units: pick.base_units,
          customer_po_item_id: row.poItemId,
        });
    }
    if (!items.length) return message.showError('กรอกจำนวนส่งอย่างน้อย 1 SKU');
    setBusy(submit, true);
    const result = await dataService.rpc('create_delivery_note', {
      target_customer_id: customerSelect.value,
      items,
      target_customer_po_id: poSelect.value || null,
      planned_ship_date: plannedDate.value || null,
      carrier: carrier.value,
      vehicle: vehicle.value,
      driver_name: driver.value,
      destination: destination.value,
      notes: notes.value,
    });
    setBusy(submit, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('delivery_pending_release', {
      documentNumber: result.data.document_number,
      link: `#/shipping/${result.data.id}`,
    });
    window.location.hash = `#/shipping/${result.data.id}`;
  });

  container.append(
    subHeader({ title: 'ทำใบส่งของ', eyebrow: 'จัดส่ง', backHref: '#/shipping' }),
    pageBody([
      element('section', { className: 'card' }, [
        field('ลูกค้า', customerSelect),
        field('PO ลูกค้า (ถ้ามี)', poSelect),
      ]),
      skuList,
      element('section', { className: 'card' }, [
        field('วันส่ง', plannedDate),
        element('div', { className: 'field-grid' }, [
          field('ขนส่ง', carrier),
          field('ทะเบียนรถ', vehicle),
        ]),
        field('คนขับ', driver),
        field('ปลายทาง', destination),
        field('หมายเหตุ', notes),
      ]),
      element('div', {
        className: 'muted',
        text: 'ระบบเลือก Lot FG ที่เข้าก่อนส่งก่อน (FIFO) · สร้างแล้วรอผู้จัดการ/ผู้บริหารอนุมัติปล่อย ยังไม่ตัดสต็อก',
      }),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [submit])
  );
}
