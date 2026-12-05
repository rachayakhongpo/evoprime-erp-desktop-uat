/**
 * รับ FG จากแพ็คเข้าคลัง (ชั่วคราว จนกว่าหน้าแพ็คเฟส 3 จะมา — ปิดได้ที่ตั้งค่าคลัง)
 * route: #/warehouse/fg/receive
 * ตารางที่ใช้: skus, sku_packaging_levels, production_orders (ใบที่ยังไม่ปิดของ SKU นั้น), inventory_settings + receive_fg_lot()
 * ทำอะไร: เลือก SKU · จำนวน + หน่วย (ลัง/กล่อง/ซอง ระบบแปลงเป็นซองให้) · อ้างอิงใบสั่งผลิต/Batch · รูป
 *         → Lot FG-2611-004-01 เข้าคลัง FG สถานะ "รอ QC FG" → QC FG ผ่าน = "พร้อมส่ง"
 * ตัวอย่าง: 35 ลัง × 1,200 ซอง = 42,000 ซอง
 * เมื่อเฟส 3 มา: หน้าแพ็คจะสร้าง movement แบบเดียวกันนี้ (fg_receive) แทนปุ่มนี้
 */
import { uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { formatNumber } from '../../shared/utils/thai-format.js';

export async function renderFgReceivePage(container, _params, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const [skuResult, levelResult, orderResult, settingsResult] = await Promise.all([
    dataService.list('skus', {
      select: 'id, code, name',
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    dataService.list('sku_packaging_levels', { order: [['level', true]] }),
    dataService.list('v_production_orders', {
      filters: [['status', 'not.in', '(shipped_closed,cancelled)']],
      order: [['created_at', false]],
    }),
    dataService.list('inventory_settings'),
  ]);
  const header = subHeader({
    title: 'รับ FG จากแพ็ค',
    eyebrow: 'คลัง FG (ชั่วคราว)',
    backHref: '#/warehouse/receiving',
  });
  if (!settingsResult.data?.[0]?.manual_fg_enabled || !canWrite(position, 'fg_manual')) {
    container.append(
      header,
      pageBody([emptyState('ปุ่มรับ FG ชั่วคราวถูกปิด หรือตำแหน่งนี้ไม่มีสิทธิ์')])
    );
    return;
  }
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);

  const skuSelect = element('select', { attributes: { 'aria-label': 'SKU' } }, [
    element('option', { text: 'เลือก SKU...', attributes: { value: '' } }),
    ...(skuResult.data ?? []).map((sku) =>
      element('option', { text: `${sku.code} · ${sku.name}`, attributes: { value: sku.id } })
    ),
  ]);
  const quantityInput = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': 'จำนวน',
    },
  });
  const levelSelect = element('select', { attributes: { 'aria-label': 'หน่วย' } });
  const orderSelect = element('select', { attributes: { 'aria-label': 'ใบสั่งผลิต' } });
  const batchInput = element('input', {
    attributes: { type: 'text', placeholder: 'เช่น B-004-2', 'aria-label': 'Batch' },
  });
  const noteInput = element('input', { attributes: { type: 'text', 'aria-label': 'หมายเหตุ' } });
  const conversion = element('div', {
    className: 'callout tone-gold',
    attributes: { hidden: true },
  });
  const photos = createPhotoInput({ label: 'รูปลัง/ป้าย', required: true });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-accent is-large',
    text: 'บันทึกรับ FG → รอ QC FG',
    attributes: { type: 'button' },
  });

  const levelsOf = () => levelsBySku[skuSelect.value] ?? [];
  const unitsPer = (level) =>
    levelsOf()
      .filter((row) => row.level <= level)
      .reduce((product, row) => product * row.units_per_level_below, 1);
  const updateConversion = () => {
    const levels = levelsOf();
    const quantity = Number(quantityInput.value);
    if (!levels.length || !(quantity > 0)) return (conversion.hidden = true);
    conversion.hidden = false;
    conversion.textContent = `= ${formatNumber(quantity * unitsPer(Number(levelSelect.value)), 0)} ${levels[0].unit_name}`;
  };
  skuSelect.addEventListener('change', () => {
    const levels = levelsOf();
    replaceChildren(
      levelSelect,
      levels.map((row) =>
        element('option', { text: row.unit_name, attributes: { value: String(row.level) } })
      )
    );
    levelSelect.value = String(levels.at(-1)?.level ?? 1);
    replaceChildren(orderSelect, [
      element('option', { text: 'ไม่ระบุ (ผลิตเก็บ/ของเดิม)', attributes: { value: '' } }),
      ...(orderResult.data ?? [])
        .filter((order) => order.sku_id === skuSelect.value)
        .map((order) =>
          element('option', {
            text: `${order.document_number}${order.customer_name ? ` · ${order.customer_name}` : ''}`,
            attributes: { value: order.id },
          })
        ),
    ]);
    updateConversion();
  });
  [quantityInput, levelSelect].forEach((control) =>
    control.addEventListener('input', updateConversion)
  );
  levelSelect.addEventListener('change', updateConversion);

  saveButton.addEventListener('click', async () => {
    message.clear();
    if (!skuSelect.value) return message.showError('เลือก SKU');
    if (!levelsOf().length)
      return message.showError('SKU นี้ยังไม่ได้ตั้งหน่วยบรรจุ (ตั้งค่า → SKU)');
    if (!(Number(quantityInput.value) > 0)) return message.showError('กรอกจำนวน');
    if (!photos.getFiles().length) return message.showError('ถ่ายรูปลัง/ป้ายอย่างน้อย 1 รูป');
    setBusy(saveButton, true);
    const uploaded = await uploadPhotos(dataService, photos.getFiles(), {
      entityType: 'lot',
      restricted: false,
    });
    const result = uploaded.ok
      ? await dataService.rpc('receive_fg_lot', {
          target_sku_id: skuSelect.value,
          packaging_level: Number(levelSelect.value),
          packaging_quantity: Number(quantityInput.value),
          production_order_id: orderSelect.value || null,
          batch_reference: batchInput.value.trim() || null,
          note: noteInput.value.trim() || null,
          photo_paths: uploaded.paths,
          device: navigator.userAgent,
        })
      : uploaded;
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('goods_received_awaiting_qc', {
      documentNumber: result.data.lot_number,
      link: `#/qc/lots/${result.data.id}`,
      message: 'FG รอ QC FG',
    });
    window.location.hash = `#/stock/lots/${result.data.id}`;
  });

  const field = (label, control) =>
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: label }),
      control,
    ]);
  container.append(
    header,
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'form' }, [
          field('SKU', skuSelect),
          element(
            'div',
            {
              className: 'formula-row',
              style: { 'grid-template-columns': 'minmax(0, 1fr) 120px' },
            },
            [field('จำนวน', quantityInput), field('หน่วย', levelSelect)]
          ),
          conversion,
          field('ใบสั่งผลิต', orderSelect),
          field('Batch', batchInput),
          field('หมายเหตุ', noteInput),
          photos.element,
        ]),
      ]),
      element('div', {
        className: 'muted',
        text: 'ชั่วคราวจนกว่าหน้าแพ็คเฟส 3 จะมา · Lot FG ระบบออกให้ (เช่น FG-2611-004-01) สถานะ "รอ QC FG"',
      }),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [saveButton])
  );
}
