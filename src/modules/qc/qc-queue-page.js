/**
 * QC รับเข้า — คิวรอตรวจ (mockup 05)
 * route: #/qc
 * ตารางที่ใช้: v_qc_queue + record_qc_inspection()
 * ทำอะไร: การ์ด "รอตรวจ" ต่อ Lot · ติ๊กหลาย Lot → "ผ่านที่เลือก (n)" · แตะ "ตรวจแยก" → ฟอร์ม QC ปรับได้
 * กติกาสำคัญ:
 *  - ผ่านหลายรายการพร้อมกันได้ · ไม่ผ่านต้องตรวจแยกทีละ Lot พร้อมเหตุผล (Blueprint 4.6)
 *  - ผ่าน (วัตถุดิบ) = ย้ายกักกัน → คลังหลัก นับเป็นสต็อกใช้ได้ทันที · ผ่าน (FG) = พร้อมส่ง
 *  - QC เห็นชื่อสารจริง (Blueprint 11.2) — ตำแหน่งอื่นที่เปิดหน้านี้เห็นแค่ Code
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { formatFgQuantity, quantityText } from '../warehouse/inventory-helpers.js';
import { STEP_LABELS } from '../production/production-helpers.js';

export async function renderQcQueuePage(container, _params, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const writable = canWrite(position, 'qc_inspections');
  const queueResult = await dataService.list('v_qc_queue', { order: [['received_at', true]] });
  // QC ระหว่างผลิต (ชุด 8): ขั้นที่รอ QC → เปิดหน้า Batch
  const stepResult = await dataService.list('v_batch_steps', {
    filters: [['status', 'eq', 'qc_pending']],
    order: [['finished_at', true]],
  });
  const productionSteps = stepResult.ok ? stepResult.data : [];
  const queue = queueResult.data ?? [];
  const skuIds = [...new Set(queue.filter((lot) => lot.sku_id).map((lot) => lot.sku_id))];
  const levelResult = skuIds.length
    ? await dataService.list('sku_packaging_levels', {
        filters: [['sku_id', 'in', `(${skuIds.join(',')})`]],
      })
    : { data: [] };
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);

  const selected = new Set();
  const message = createMessage();
  const passButton = element('button', {
    className: 'button is-teal is-large',
    attributes: { type: 'button' },
  });
  const selectedText = element('span', { className: 'muted' });
  const updateSelection = () => {
    passButton.textContent = `ผ่านที่เลือก (${selected.size})`;
    passButton.disabled = selected.size === 0;
    selectedText.textContent = `เลือกแล้ว ${selected.size} รายการ`;
  };

  const lotCard = (lot) => {
    const checkbox = element('input', {
      attributes: { type: 'checkbox', 'aria-label': `เลือก ${lot.lot_number}` },
    });
    checkbox.addEventListener('change', () => {
      if (checkbox.checked) selected.add(lot.lot_id);
      else selected.delete(lot.lot_id);
      updateSelection();
    });
    const title =
      lot.lot_kind === 'fg'
        ? `${lot.sku_code} · ${lot.sku_name} (FG)`
        : (lot.material_name ?? lot.material_code);
    const amount =
      lot.lot_kind === 'fg'
        ? formatFgQuantity(levelsBySku[lot.sku_id], lot.quantity)
        : quantityText(lot.quantity, lot.stock_unit);
    return element(
      'div',
      {
        className: 'card is-accent',
        style: {
          '--card-accent': lot.lot_kind === 'fg' ? 'var(--color-gold)' : 'var(--color-teal)',
        },
      },
      [
        element(
          'div',
          {
            className: 'formula-row',
            style: {
              'grid-template-columns': writable ? '44px minmax(0, 1fr)' : 'minmax(0, 1fr)',
              'align-items': 'center',
            },
          },
          [
            writable ? element('label', { className: 'checkbox-target' }, [checkbox]) : null,
            element('div', { className: 'list-item-main' }, [
              element('span', { className: 'list-item-title', text: title }),
              element('span', {
                className: 'list-item-meta',
                text: [
                  lot.lot_number,
                  amount,
                  lot.supplier_name,
                  lot.batch_reference,
                  `รับ ${formatThaiShortDate(lot.received_at)}`,
                ]
                  .filter(Boolean)
                  .join(' · '),
              }),
            ]),
          ]
        ),
        element('div', { className: 'card-row' }, [
          element('span', {
            className: 'muted',
            text: `${lot.photo_count} รูป${lot.expiry_date ? ` · หมดอายุ ${formatThaiShortDate(lot.expiry_date)}` : ''}`,
          }),
          element('a', {
            className: 'button is-compact',
            text: 'ตรวจแยก →',
            attributes: { href: `#/qc/lots/${lot.lot_id}` },
          }),
        ]),
      ]
    );
  };

  passButton.addEventListener('click', async () => {
    if (!selected.size) return;
    if (!window.confirm(`ผ่าน QC ${selected.size} Lot? ของจะย้ายเข้าคลังหลักและใช้ได้ทันที`))
      return;
    setBusy(passButton, true);
    const result = await dataService.rpc('record_qc_inspection', {
      target_lot_ids: [...selected],
      passed: true,
      device: navigator.userAgent,
    });
    setBusy(passButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    for (const lot of queue.filter((row) => selected.has(row.lot_id) && row.lot_kind === 'fg'))
      await notifyEvent('fg_lot_ready', {
        documentNumber: lot.lot_number,
        link: `#/stock/lots/${lot.lot_id}`,
        message: 'QC FG ผ่าน → พร้อมส่ง',
      });
    container.replaceChildren();
    renderQcQueuePage(container, _params, context);
  });

  const listElement = element('div', { className: 'list' });
  replaceChildren(
    listElement,
    queue.length
      ? queue.map(lotCard)
      : [emptyState(queueResult.ok ? 'ไม่มีของรอตรวจ' : queueResult.errorMessage)]
  );
  updateSelection();

  container.append(
    subHeader({
      title: 'ของรอตรวจรับเข้า',
      eyebrow: 'QC รับเข้า',
      backHref: '#/',
      actions: [statusChip(`${queue.length} Lot`, 'gold')],
      below: writable && queue.length ? [selectedText] : [],
    }),
    pageBody([
      productionSteps.length
        ? element('section', { className: 'list' }, [
            element('div', { className: 'section-heading' }, [
              element('h2', {
                className: 'section-heading-title',
                text: `QC ระหว่างผลิต (${productionSteps.length})`,
              }),
            ]),
            ...productionSteps.map((step) =>
              element(
                'a',
                {
                  className: 'card is-accent',
                  style: { '--card-accent': 'var(--color-purple)' },
                  attributes: { href: `#/batches/${step.batch_id}` },
                },
                [
                  element('div', { className: 'card-row' }, [
                    element('div', {
                      className: 'card-title',
                      text: `${step.batch_number} · ขั้น${STEP_LABELS[step.step_type]}`,
                    }),
                    statusChip('รอ QC', 'gold'),
                  ]),
                  element('div', { className: 'card-action-hint', text: 'แตะเพื่อตรวจ →' }),
                ]
              )
            ),
          ])
        : null,
      listElement,
      writable && queue.length
        ? element('div', {
            className: 'muted',
            text: 'ผ่านแล้ว Lot นี้นับเป็นสต็อกใช้ได้ทันที · ไม่ผ่านให้ "ตรวจแยก" ทีละ Lot พร้อมเหตุผล',
          })
        : null,
      message.element,
    ]),
    writable && queue.length ? element('div', { className: 'action-bar' }, [passButton]) : ''
  );
}
