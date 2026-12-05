/**
 * ส่วน "Batch การผลิต" บนหน้าใบสั่งผลิต — รายการ Batch + ปุ่มสร้าง Batch (ผลิต วางแผน ผู้จัดการ ผู้บริหาร)
 *   + ผลิตแล้ว X จาก Y · ของเหลือใน WIP (ปุ่ม "คืนคลัง" ใช้หน้า 12 เดิม) · ผู้จัดการปิดการผลิตทั้งที่ WIP ค้าง (ต้องมีเหตุผล)
 * ตารางที่ใช้: v_production_batches, v_production_order_output, v_stock_lots (WIP)
 *              + create_production_batches() · complete_production_order()
 * กติกาสำคัญ:
 *  - ใบสั่งผลิตเป็น "รอแพ็ค" อัตโนมัติเมื่อทุก Batch ปิด + WIP ว่าง (ฐานข้อมูลทำเอง)
 *  - WIP ยังมีของค้าง → คืนคลัง (ส่วนต่าง = สูญเสียระหว่างผลิต) หรือผู้จัดการปิดพร้อมเหตุผล
 * ถ้ายังไม่ได้รัน MIGRATIONS-08 (view ไม่มี) จะไม่แสดงส่วนนี้
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import { quantityText } from '../warehouse/inventory-helpers.js';
import { loadWipLots } from './batch-close-page.js';
import { batchCard } from './batch-list-page.js';

export async function renderBatchSection(order, context, reload) {
  const position = context.sessionStore.getState().profile.positionCode;
  const [result, outputResult] = await Promise.all([
    context.dataService.list('v_production_batches', {
      filters: [['production_order_id', 'eq', order.id]],
      order: [['batch_index', true]],
    }),
    context.dataService.list('v_production_order_output', {
      filters: [['production_order_id', 'eq', order.id]],
    }),
  ]);
  if (!result.ok) return null;
  const batches = result.data ?? [];
  const output = outputResult.data?.[0] ?? null;
  const closed = ['shipped_closed', 'cancelled'].includes(order.status);
  const message = createMessage();
  let button = null;
  if (
    !closed &&
    batches.length < order.planned_batch_count &&
    canWrite(position, 'production_batches_create')
  ) {
    button = element('button', {
      className: 'button is-accent is-compact',
      text: batches.length
        ? `สร้าง Batch ที่ขาด (${order.planned_batch_count - batches.length})`
        : `สร้าง ${order.planned_batch_count} Batch`,
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      setBusy(button, true);
      const created = await context.dataService.rpc('create_production_batches', {
        target_order_id: order.id,
      });
      setBusy(button, false);
      if (!created.ok) return message.showError(created.errorMessage);
      reload();
    });
  }
  return element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: `Batch การผลิต (${batches.length}/${order.planned_batch_count})`,
    }),
    output && Number(output.closed_batch_count) > 0
      ? element('div', {
          className: 'callout tone-teal',
          text: `ผลิตแล้ว ${formatNumber(output.produced_base_units, 0)} จาก ${formatNumber(output.planned_base_units, 0)} (ปิดแล้ว ${output.closed_batch_count}/${order.planned_batch_count} Batch)`,
        })
      : null,
    ...batches.map(batchCard),
    batches.length
      ? null
      : element('div', {
          className: 'muted',
          text: 'ยังไม่มี Batch — สร้างแล้วฝ่ายผลิตเริ่มชั่งได้เมื่อกด "รับของ" จากใบเบิกแล้ว',
        }),
    button,
    message.element,
    output && Number(output.closed_batch_count) > 0 && Number(output.wip_balance) > 0
      ? await renderWipLeftovers(order, output, context, reload)
      : null,
  ]);
}

/** ของเหลือใน WIP ของใบสั่งผลิตนี้ → คืนคลัง (หน้า 12) · ผู้จัดการปิดการผลิตพร้อมเหตุผล */
async function renderWipLeftovers(order, output, context, reload) {
  const position = context.sessionStore.getState().profile.positionCode;
  const lots = await loadWipLots(context.dataService, order.id);
  const allClosed = Number(output.open_batch_count) === 0;
  const message = createMessage();
  const canReturn = canWrite(position, 'stock_operations');
  let overrideForm = null;
  if (
    allClosed &&
    order.status === 'in_production' &&
    canWrite(position, 'stock_manager_actions')
  ) {
    const reasonInput = element('input', {
      attributes: {
        type: 'text',
        placeholder: 'เหตุผล เช่น คลังรับคืนพรุ่งนี้',
        'aria-label': 'เหตุผลปิดการผลิตทั้งที่ WIP ค้าง',
      },
    });
    const overrideButton = element('button', {
      className: 'button is-danger is-compact',
      text: 'ปิดการผลิตทั้งที่ WIP ค้าง',
      attributes: { type: 'button' },
    });
    overrideButton.addEventListener('click', async () => {
      if (!reasonInput.value.trim()) return message.showError('ใส่เหตุผล');
      setBusy(overrideButton, true);
      const saved = await context.dataService.rpc('complete_production_order', {
        target_order_id: order.id,
        reason: reasonInput.value.trim(),
        device: navigator.userAgent,
      });
      setBusy(overrideButton, false);
      if (!saved.ok) return message.showError(saved.errorMessage);
      await notifyEvent('production_order_completed', {
        documentNumber: order.document_number,
        link: `#/production-orders/${order.id}`,
        message: `ผู้จัดการปิดการผลิต (WIP ค้าง) — ${reasonInput.value.trim()}`,
      });
      reload();
    });
    overrideForm = element('div', { className: 'list' }, [reasonInput, overrideButton]);
  }
  return element('div', { className: 'list' }, [
    element('div', {
      className: 'callout tone-gold',
      text: allClosed
        ? 'ทุก Batch ปิดแล้ว แต่ WIP ยังมีของค้าง — คืนคลังให้หมด ใบสั่งผลิตจะเป็น "รอแพ็ค" อัตโนมัติ'
        : 'ของเหลือใน WIP ของใบสั่งผลิตนี้',
    }),
    ...lots.map((lot) =>
      element('div', { className: 'card-row', style: { 'font-size': '14px' } }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: `${lot.material_code} · ${lot.lot_number}`,
          }),
          element('span', {
            className: 'list-item-meta',
            text: `${lot.location_code} · เหลือ ${quantityText(lot.quantity, lot.stock_unit)}`,
          }),
        ]),
        canReturn
          ? element('a', {
              className: 'button is-compact',
              text: 'คืนคลัง →',
              attributes: { href: `#/stock/adjust/return/${lot.lot_id}` },
            })
          : null,
      ])
    ),
    canReturn
      ? null
      : element('div', { className: 'muted', text: 'คลังเป็นผู้คืนของเข้าคลัง (ชั่งจริง + รูป)' }),
    overrideForm,
    message.element,
  ]);
}
