/**
 * แพ็ค FG (mockup 09 ส่วนบน "รอแพ็ค")
 * route: #/packing
 * ลำดับบนหน้า: การ์ดรอแพ็คต่อใบสั่งผลิต (SKU · Batch · จำนวนซอง) → กรอก ลัง + เศษ (กล่อง/ซอง) → เช็ค "✓ ครบ"
 *              → "เข้าคลัง FG n ลัง + พิมพ์ป้ายลัง (QR)" → แพ็คล่าสุด (เปิดป้ายพิมพ์ซ้ำได้)
 * ตารางที่ใช้: v_packing_queue, sku_packaging_levels, v_packing_runs + pack_wip_fg()
 * กติกาสำคัญ:
 *  - แพ็คจาก Lot WIP-FG ในห้องรอแพ็ค → Lot FG ใหม่ "รอ QC FG" (QC FG ผ่าน = พร้อมส่ง)
 *  - แพ็คไม่หมดได้ (เศษค้างห้องรอแพ็ค แพ็ครอบถัดไป) · แพ็คเกินของรอแพ็คไม่ได้
 *  - แพ็คครบและผลิตครบ → ใบสั่งผลิต "แพ็คแล้ว" อัตโนมัติ
 *  - "ตัดเศษเป็นของเสีย" (ชุด 12): เศษที่แพ็คไม่ได้ → ห้องของเสีย · เหตุผล + รูปบังคับ · เว้นจำนวน = ตัดเศษทั้งหมด
 *    ตัวอย่าง: แพ็ค 66 ลัง เหลือ 15 ซอง ซองยับ → ตัด 15 ซอง
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { uploadPhotos } from '../../shared/api/attachments.js';
import { formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { formatFgQuantity } from '../warehouse/inventory-helpers.js';
import { describePacking } from './shipping-helpers.js';

export async function renderPackingPage(container, _params, context) {
  const reload = () => {
    container.replaceChildren();
    renderPackingPage(container, _params, context);
  };
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const writable = canWrite(position, 'packing');
  const [queueResult, runResult] = await Promise.all([
    dataService.list('v_packing_queue', { order: [['oldest_at', true]] }),
    dataService.list('v_packing_runs', { order: [['created_at', false]], limit: 15 }),
  ]);
  const queue = queueResult.data ?? [];
  const runs = runResult.data ?? [];
  const skuIds = [...new Set([...queue, ...runs].map((row) => row.sku_id))];
  const levelResult = skuIds.length
    ? await dataService.list('sku_packaging_levels', {
        filters: [['sku_id', 'in', `(${skuIds.join(',')})`]],
        order: [['level', true]],
      })
    : { data: [] };
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);

  const queueCard = (row) => {
    const levels = levelsBySku[row.sku_id] ?? [];
    const sorted = [...levels].sort((first, second) => second.level - first.level);
    const top = sorted[0];
    const message = createMessage();
    const inputs = sorted.map((level, index) => {
      const input = element('input', {
        attributes: {
          type: 'number',
          inputmode: 'numeric',
          min: '0',
          step: '1',
          'aria-label': `แพ็คได้ (${level.unit_name})`,
        },
      });
      // ตั้งต้น: ลังเต็มทั้งหมดที่แพ็คได้ (ปัดลง) · ชั้นล่างว่างไว้กรอกเศษ
      if (index === 0 && top) {
        const perTop = sorted.reduce((product, item) => product * item.units_per_level_below, 1);
        input.value = String(Math.floor(Number(row.waiting_base_units) / perTop));
      }
      return { level: level.level, name: level.unit_name, input };
    });
    const check = element('div', { className: 'card-subtitle' });
    const photos = createPhotoInput({ label: 'รูปลัง/พาเลท (ไม่บังคับ)', multiple: true });
    const button = element('button', {
      className: 'button is-primary is-large',
      attributes: { type: 'button' },
    });
    const packedLevels = () =>
      Object.fromEntries(inputs.map((item) => [item.level, Number(item.input.value || 0)]));
    const refresh = () => {
      const result = describePacking(levels, Number(row.waiting_base_units), packedLevels());
      check.textContent = result.text;
      check.style.color =
        result.state === 'over' || result.state === 'invalid'
          ? 'var(--color-red)'
          : result.state === 'complete'
            ? 'var(--color-teal)'
            : '';
      const tops = Number(inputs[0]?.input.value || 0);
      button.textContent = `เข้าคลัง FG ${tops} ${top?.unit_name ?? ''} + พิมพ์ป้าย (QR)`;
      button.disabled = !['complete', 'partial'].includes(result.state);
    };
    inputs.forEach((item) => item.input.addEventListener('input', refresh));
    button.addEventListener('click', async () => {
      message.clear();
      setBusy(button, true);
      const files = photos.getFiles();
      const uploaded = files.length
        ? await uploadPhotos(dataService, files, { entityType: 'lot', restricted: false })
        : { ok: true, paths: [] };
      const result = uploaded.ok
        ? await dataService.rpc('pack_wip_fg', {
            target_order_id: row.production_order_id,
            packed_levels: packedLevels(),
            photo_paths: uploaded.paths,
            device: navigator.userAgent,
          })
        : uploaded;
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      window.location.hash = `#/packing/labels/${result.data.id}`;
    });
    refresh();
    return element(
      'section',
      { className: 'card is-accent', style: { '--card-accent': 'var(--color-purple)' } },
      [
        element('div', { className: 'card-row' }, [
          element('div', { className: 'card-title', text: `รอแพ็ค · ${row.sku_name}` }),
          statusChip(formatFgQuantity(levels, row.waiting_base_units), 'purple'),
        ]),
        element('div', {
          className: 'card-subtitle',
          text: [
            row.production_order_number,
            row.customer_po_number ?? row.customer_reference,
            row.customer_name ?? 'ผลิตเก็บ',
            `${row.lot_count} Batch (${row.batch_numbers ?? '-'})`,
            'QC บรรจุผ่านแล้ว',
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        writable
          ? element(
              'div',
              { className: 'field-grid' },
              inputs.map((item, index) =>
                element('label', { className: 'field' }, [
                  element('span', {
                    className: 'field-label',
                    text: index === 0 ? `แพ็คได้ (${item.name})` : `เศษ (${item.name})`,
                  }),
                  item.input,
                ])
              )
            )
          : null,
        writable ? check : null,
        writable ? photos.element : null,
        writable ? button : null,
        writable ? writeOffForm(row, levels, dataService, reload) : null,
        message.element,
      ]
    );
  };

  const runRow = (run) => {
    const levels = levelsBySku[run.sku_id] ?? [];
    return element(
      'a',
      {
        className: 'card-row',
        attributes: { href: `#/packing/labels/${run.fg_lot_id}` },
        style: { 'font-size': '14px' },
      },
      [
        element('div', { className: 'list-item-main' }, [
          element('span', { className: 'list-item-title', text: run.fg_lot_number }),
          element('span', {
            className: 'list-item-meta',
            text: `${run.sku_code} · ${formatFgQuantity(levels, run.base_units)} · ${run.packed_by_name ?? '-'} ${formatThaiDateTime(run.created_at)}`,
          }),
        ]),
        statusChip(
          run.fg_lot_status === 'released' ? 'พร้อมส่ง' : 'รอ QC FG',
          run.fg_lot_status === 'released' ? 'teal' : 'gold'
        ),
      ]
    );
  };

  container.append(
    subHeader({
      title: 'แพ็ค FG',
      eyebrow: 'รอแพ็ค → FG → ส่ง',
      backHref: '#/',
      actions: [
        element('a', {
          className: 'button is-compact',
          text: 'ใบส่งของ',
          attributes: { href: '#/shipping' },
        }),
      ],
    }),
    pageBody([
      ...(queue.length
        ? queue.map(queueCard)
        : [emptyState(queueResult.ok ? 'ไม่มีของรอแพ็ค' : queueResult.errorMessage)]),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'แพ็คล่าสุด (แตะเพื่อพิมพ์ป้าย)' }),
        ...(runs.length
          ? runs.map(runRow)
          : [element('div', { className: 'muted', text: 'ยังไม่มีการแพ็ค' })]),
      ]),
    ])
  );
  if (queue.length && !writable)
    container.append(
      element('div', { className: 'muted', text: 'แพ็คได้เฉพาะฝ่ายแพ็ค ผู้จัดการ หรือผู้บริหาร' })
    );
}

/** ตัดเศษรอแพ็คเป็นของเสีย (เหตุผล + รูปบังคับ) — write_off_wip_fg() */
function writeOffForm(row, levels, dataService, reload) {
  const message = createMessage();
  const quantity = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'numeric',
      min: '1',
      step: '1',
      'aria-label': 'จำนวนเศษที่ตัด',
      placeholder: `เว้นว่าง = ตัดทั้งหมด (${formatFgQuantity(levels, row.waiting_base_units)})`,
    },
  });
  const reason = element('input', {
    attributes: {
      type: 'text',
      'aria-label': 'เหตุผลตัดเศษ',
      placeholder: 'เหตุผล เช่น ซองยับ แพ็คไม่ได้',
    },
  });
  const photos = createPhotoInput({ label: 'รูปเศษ (บังคับ)', required: true, multiple: true });
  const button = element('button', {
    className: 'button is-danger',
    text: 'ตัดเศษเป็นของเสีย',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    message.clear();
    if (!reason.value.trim()) return message.showError('ใส่เหตุผล');
    const files = photos.getFiles();
    if (!files.length) return message.showError('ถ่ายรูปเศษอย่างน้อย 1 รูป');
    if (!window.confirm('ตัดเศษเข้าห้องของเสีย? ทำแล้วแก้ไม่ได้')) return;
    setBusy(button, true);
    const uploaded = await uploadPhotos(dataService, files, {
      entityType: 'stock_movement',
      restricted: false,
    });
    const result = uploaded.ok
      ? await dataService.rpc('write_off_wip_fg', {
          target_order_id: row.production_order_id,
          reason: reason.value,
          photo_paths: uploaded.paths,
          base_units: quantity.value ? Number(quantity.value) : null,
          device: navigator.userAgent,
        })
      : uploaded;
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', { className: 'no-print' }, [
    element('summary', { text: 'ตัดเศษเป็นของเสีย' }),
    element('div', { className: 'list' }, [
      quantity,
      reason,
      photos.element,
      button,
      message.element,
    ]),
  ]);
}
