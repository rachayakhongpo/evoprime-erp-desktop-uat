/**
 * ใบเบิก — จ่ายของ / ส่งมอบ / รับของ (mockup 06)
 * route: #/requisitions/:id
 * ลำดับบนหน้า: หัว RQ · ใบสั่งผลิต ลูกค้า SKU Batch · ผู้ขอ → การ์ดต่อสาร (ต้องการ · Lot ที่ FIFO แนะนำ · ชั่งจริง · Lot ที่จ่าย ·
 *              เกิน/ขาด · เหตุผลเปลี่ยน Lot · รูป · "ยืนยันจ่าย M-xxxx") → "ส่งมอบทั้งใบ"
 *              หลังส่งมอบ: ฝ่ายผลิต "รับของ" (ตรง/ไม่ตรง) · ผู้จัดการปิดเรื่องรับไม่ตรง
 *              ชุด 7: ส่งมอบได้หลายรอบในใบเดียว (ใบยังเปิดจนจ่ายครบ) · รับของทีละรอบ · "ปิดยอดค้าง" เมื่อของไม่มา
 * ตารางที่ใช้: v_material_requisitions, v_requisition_lines, v_requisition_picks, v_stock_lots + ฟังก์ชันใบเบิก
 * กติกาสำคัญ:
 *  - สารแสดงเป็น Code เท่านั้น (Blueprint 11.2 ใบเบิก/ใบชั่ง = Code) แม้คลังจะเห็นชื่อได้ในหน้าอื่น
 *  - ยืนยันจ่าย = ยังไม่ตัดสต็อก · "ส่งมอบ" = ตัดสต็อกคลังหลัก → WIP ของใบสั่งผลิตทันที
 *  - จ่ายไม่ตรง Lot ที่ FIFO แนะนำต้องระบุเหตุผล · เบิกเต็มถุงได้ ส่วนเกินอยู่ใน WIP (แสดงก่อนกด)
 */
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import {
  formatThaiDateTime,
  formatThaiShortDate,
  formatThaiTime,
} from '../../shared/utils/thai-format.js';
import { quantityText } from './inventory-helpers.js';
import {
  deliverButtonText,
  describePickBalance,
  pickableLots,
  REQUISITION_STATUSES,
} from './requisition-helpers.js';

const deviceText = () => navigator.userAgent;

export async function renderRequisitionPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderRequisitionPage(container, { id }, context);
  };
  const requisitionResult = await dataService.getById('v_material_requisitions', id);
  const requisition = requisitionResult.data;
  if (!requisition) {
    container.append(
      subHeader({ title: 'ใบเบิก', backHref: '#/requisitions' }),
      pageBody([emptyState(requisitionResult.errorMessage ?? 'ไม่พบใบเบิก')])
    );
    return;
  }
  const [lineResult, pickResult, stagedResult, stockResult, roundResult] = await Promise.all([
    dataService.list('v_requisition_lines', {
      filters: [['requisition_id', 'eq', id]],
      order: [['sort_order', true]],
    }),
    dataService.list('v_requisition_picks', { order: [['created_at', true]] }),
    dataService.list('v_requisition_picks', { filters: [['delivery_id', 'is', null]] }),
    dataService.list('v_stock_lots', {
      filters: [
        ['location_type', 'eq', 'main'],
        ['status', 'eq', 'released'],
      ],
    }),
    dataService.list('v_requisition_deliveries', {
      filters: [['requisition_id', 'eq', id]],
      order: [['round_number', true]],
    }),
  ]);
  const lines = lineResult.data ?? [];
  const lineIds = new Set(lines.map((line) => line.id));
  const picks = (pickResult.data ?? []).filter((pick) => lineIds.has(pick.line_id));
  const status = REQUISITION_STATUSES[requisition.status];
  // ส่งมอบบางส่วนแล้ว/มีรอบรับไม่ตรง ก็ยังจ่ายรายการที่ค้างต่อได้ (ชุด 7)
  const canIssue =
    canWrite(position, 'requisitions_issue') &&
    ['requested', 'partially_delivered', 'disputed'].includes(requisition.status) &&
    !requisition.closed_short_at;
  const rounds = roundResult.data ?? [];
  const stagedCount = picks.filter((pick) => !pick.delivery_id).length;
  const wipCode = requisition.wip_location_code ?? `WIP-${requisition.production_order_number}`;

  const lineCards = lines.map((line) => {
    const linePicks = picks.filter((pick) => pick.line_id === line.id);
    const done = Number(line.picked_quantity) >= Number(line.required_quantity);
    const lots = pickableLots(stockResult.data ?? [], stagedResult.data ?? [], line.material_id);
    const suggested = lots.find((lot) => lot.lot_id === line.suggested_lot_id) ?? lots[0];
    const card = element(
      'section',
      {
        className: 'card is-accent',
        style: { '--card-accent': done ? 'var(--color-teal)' : 'var(--color-gold)' },
      },
      [
        element('div', { className: 'card-row' }, [
          element('div', { className: 'list-item-main' }, [
            element('span', { className: 'list-item-title', text: line.material_code }),
            element('span', {
              className: 'list-item-meta',
              text: `ต้องการ ${quantityText(line.required_quantity, line.stock_unit)}${
                suggested && !done
                  ? ` · แนะนำ Lot ${suggested.lot_number} (เหลือ ${quantityText(suggested.free_quantity, line.stock_unit)})`
                  : ''
              }`,
            }),
          ]),
          statusChip(
            done ? `จ่ายแล้ว ${quantityText(line.picked_quantity, line.stock_unit)}` : 'รอจ่าย',
            done ? 'teal' : 'gold'
          ),
        ]),
        ...linePicks.map((pick) =>
          element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
            element('span', {
              text: `${pick.lot_number} · ${quantityText(pick.quantity, line.stock_unit)}${pick.lot_change_reason ? ` · เปลี่ยน Lot: ${pick.lot_change_reason}` : ''}`,
            }),
            canIssue && !pick.delivery_id
              ? element('button', {
                  className: 'button is-link',
                  text: 'ลบ',
                  attributes: { type: 'button' },
                  on: {
                    click: async () => {
                      if (!window.confirm(`ลบการจ่าย ${pick.lot_number}?`)) return;
                      const result = await dataService.rpc('remove_requisition_pick', {
                        target_pick_id: pick.id,
                      });
                      if (result.ok) reload();
                      else window.alert(result.errorMessage);
                    },
                  },
                })
              : element('span', {
                  className: 'muted',
                  text: pick.delivery_id ? `ส่งมอบรอบ ${pick.round_number}` : 'จ่ายแล้ว รอส่งมอบ',
                }),
          ])
        ),
      ]
    );
    if (canIssue && !done)
      card.append(renderPickForm({ line, lots, suggested, wipCode, context, reload }));
    return card;
  });

  // ---------- ส่งมอบ / รับของ / ปิดเรื่อง ----------
  const message = createMessage();
  const bottom = [];
  if (canIssue && stagedCount) {
    const deliverButton = element('button', {
      className: 'button is-accent is-large',
      text: deliverButtonText(lines, rounds.length + 1),
      attributes: { type: 'button' },
    });
    deliverButton.addEventListener('click', async () => {
      if (!picks.length) return message.showError('ยังไม่ได้จ่ายรายการใด');
      const remaining = lines.filter(
        (line) => Number(line.picked_quantity) < Number(line.required_quantity)
      ).length;
      if (
        !window.confirm(
          remaining
            ? `ยังจ่ายไม่ครบ ${remaining} รายการ — ส่งมอบรอบนี้ก่อน? (ใบเบิกยังเปิดให้จ่ายส่วนที่เหลือ)`
            : 'ส่งมอบทั้งใบ? สต็อกคลังหลักจะตัดทันที'
        )
      )
        return;
      setBusy(deliverButton, true);
      const result = await dataService.rpc('deliver_requisition', {
        target_requisition_id: id,
        device: deviceText(),
      });
      setBusy(deliverButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      await notifyEvent('requisition_delivered', {
        documentNumber: requisition.document_number,
        link: `#/requisitions/${id}`,
      });
      reload();
    });
    bottom.push(deliverButton);
  }
  const receiveSection =
    requisition.pending_receipt_round_count > 0 && canWrite(position, 'requisitions_receive')
      ? renderReceiveForm({
          requisition,
          round: rounds.find((item) => item.status === 'delivered'),
          context,
          reload,
        })
      : null;
  const disputeSection =
    requisition.status === 'disputed' && canWrite(position, 'stock_manager_actions')
      ? renderDisputeForm({
          requisition,
          round: rounds.find((item) => item.status === 'disputed'),
          context,
          reload,
        })
      : null;
  const cancelSection =
    requisition.status === 'requested' && canWrite(position, 'requisitions_create')
      ? renderCancelForm({ requisition, context, reload })
      : null;
  const closeShortSection =
    ['partially_delivered', 'disputed'].includes(requisition.status) &&
    !requisition.closed_short_at &&
    rounds.length &&
    requisition.delivered_line_count < requisition.line_count &&
    canWrite(position, 'requisitions_create')
      ? renderCloseShortForm({ requisition, context, reload })
      : null;

  container.append(
    subHeader({
      title: `ใบเบิก ${requisition.document_number}`,
      eyebrow:
        requisition.requisition_type === 'supplementary'
          ? 'ใบเบิกเสริมระหว่างผลิต'
          : 'จ่ายของตามใบเบิก',
      backHref: '#/requisitions',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('a', {
          className: 'card-title',
          text: [
            requisition.production_order_number,
            requisition.customer_name,
            requisition.sku_name,
            `${requisition.planned_batch_count} Batch`,
          ]
            .filter(Boolean)
            .join(' · '),
          attributes: { href: `#/production-orders/${requisition.production_order_id}` },
        }),
        element('div', {
          className: 'card-subtitle',
          text: [
            requisition.auto_created
              ? 'ระบบสร้างอัตโนมัติ (กิจกรรมเบิก-ชั่งถึงกำหนด)'
              : `ขอโดย ${requisition.requested_by_name ?? '-'} ${formatThaiTime(requisition.created_at)}`,
            requisition.reason,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        element('div', {
          className: 'muted',
          text:
            requisition.requisition_type === 'planned'
              ? `ระบบสร้างจาก BOM × ${requisition.planned_batch_count} Batch (รวม Loss) · แนะนำ Lot ตาม FIFO · ยืนยันทีละรายการด้วยน้ำหนักชั่งจริง`
              : 'เบิกเสริมระหว่างผลิต · แนะนำ Lot ตาม FIFO',
        }),
        requisition.delivered_at
          ? element('div', {
              className: 'muted',
              text: `ส่งมอบ ${formatThaiDateTime(requisition.delivered_at)} โดย ${requisition.delivered_by_name ?? '-'} → ${wipCode}`,
            })
          : null,
        requisition.received_at
          ? element('div', {
              className: 'muted',
              text: `ผลิตรับ ${formatThaiDateTime(requisition.received_at)} โดย ${requisition.received_by_name ?? '-'}${requisition.receipt_note ? ` · ${requisition.receipt_note}` : ''}`,
            })
          : null,
        requisition.dispute_resolution_note
          ? element('div', {
              className: 'callout tone-teal',
              text: `ผู้จัดการปิดเรื่อง: ${requisition.dispute_resolution_note}`,
            })
          : null,
        requisition.cancel_reason
          ? element('div', {
              className: 'callout tone-red',
              text: `ยกเลิก: ${requisition.cancel_reason}`,
            })
          : null,
      ]),
      ...lineCards,
      rounds.length ? renderRounds(rounds) : null,
      requisition.closed_short_reason
        ? element('div', {
            className: 'callout tone-gold',
            text: `ปิดยอดค้าง: ${requisition.closed_short_reason}`,
          })
        : null,
      canIssue
        ? element('div', {
            className: 'callout tone-teal',
            text: `เมื่อจ่ายครบ → กด "ส่งมอบ" สต็อกคลังหลักตัดทันที ของเข้า ${wipCode} · ฝ่ายผลิตกด "รับของ" ฝั่งตัวเอง`,
          })
        : null,
      receiveSection,
      disputeSection,
      cancelSection,
      closeShortSection,
      message.element,
      createTagEditor({
        dataService: context.dataService,
        entityType: 'requisition',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ]),
    bottom.length ? element('div', { className: 'action-bar' }, bottom) : ''
  );
}

function renderPickForm({ line, lots, suggested, wipCode, context, reload }) {
  const field = (label, control) =>
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: label }),
      control,
    ]);
  if (!lots.length)
    return element('div', {
      className: 'callout tone-red',
      text: 'ไม่มี Lot ผ่าน QC ในคลังหลักให้จ่าย — แจ้งจัดซื้อ/รอ QC',
    });
  const weighed = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      min: '0',
      step: 'any',
      'aria-label': `น้ำหนักชั่งจริง ${line.material_code}`,
    },
  });
  const lotSelect = element(
    'select',
    { attributes: { 'aria-label': `Lot ที่จ่ายจริง ${line.material_code}` } },
    lots.map((lot) =>
      element('option', {
        text: `${lot.lot_number} · เหลือ ${quantityText(lot.free_quantity, line.stock_unit)}${lot.lot_id === suggested?.lot_id ? ' (FIFO)' : ''}`,
        attributes: { value: `${lot.lot_id}|${lot.location_id}` },
      })
    )
  );
  if (suggested) lotSelect.value = `${suggested.lot_id}|${suggested.location_id}`;
  const reasonInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เหตุผลเปลี่ยน Lot เช่น ถุงเปิดแล้วใช้ก่อน',
      'aria-label': 'เหตุผลเปลี่ยน Lot',
    },
  });
  const reasonField = field('ขอเปลี่ยน Lot — เหตุผล (บังคับ)', reasonInput);
  const balance = element('div', { className: 'callout tone-teal', attributes: { hidden: true } });
  const photos = createPhotoInput({ label: 'รูปถุง/ตาชั่ง', required: true });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary',
    text: `ยืนยันจ่าย ${line.material_code}`,
    attributes: { type: 'button' },
  });
  const update = () => {
    const [lotId] = lotSelect.value.split('|');
    reasonField.hidden = lotId === suggested?.lot_id;
    if (weighed.value === '') return (balance.hidden = true);
    const result = describePickBalance({
      required: line.required_quantity,
      pickedBefore: line.picked_quantity,
      pickingNow: weighed.value,
      unit: line.stock_unit,
      wipCode,
    });
    balance.hidden = false;
    balance.className = `callout tone-${result.tone}`;
    balance.textContent = result.text;
  };
  weighed.addEventListener('input', update);
  lotSelect.addEventListener('change', update);
  update();
  button.addEventListener('click', async () => {
    message.clear();
    const [lotId, locationId] = lotSelect.value.split('|');
    if (!(Number(weighed.value) > 0)) return message.showError('กรอกน้ำหนักชั่งจริง');
    if (lotId !== suggested?.lot_id && !reasonInput.value.trim())
      return message.showError('จ่ายไม่ตรง Lot ที่ FIFO แนะนำ ต้องระบุเหตุผล');
    if (!photos.getFiles().length) return message.showError('ถ่ายรูปถุง/ตาชั่งอย่างน้อย 1 รูป');
    setBusy(button, true);
    const uploaded = await uploadPhotos(context.dataService, photos.getFiles(), {
      entityType: 'requisition_pick',
      restricted: true,
    });
    const result = uploaded.ok
      ? await context.dataService.rpc('pick_requisition_line', {
          target_line_id: line.id,
          target_lot_id: lotId,
          source_location_id: locationId,
          picked_quantity: Number(weighed.value),
          lot_change_reason: lotId === suggested?.lot_id ? null : reasonInput.value.trim(),
          photo_paths: uploaded.paths,
          device: deviceText(),
        })
      : uploaded;
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('div', { className: 'form' }, [
    field(`น้ำหนักชั่งจริง (${line.stock_unit})`, weighed),
    field('Lot ที่จ่ายจริง', lotSelect),
    balance,
    reasonField,
    photos.element,
    button,
    message.element,
  ]);
}

function renderReceiveForm({ requisition, round, context, reload }) {
  const noteInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'ถ้าไม่ตรง ระบุ เช่น ถุง M-0017 ขาด 1 ถุง',
      'aria-label': 'หมายเหตุรับของ',
    },
  });
  const message = createMessage();
  const receive = async (matches, button) => {
    if (!matches && !noteInput.value.trim()) return message.showError('ระบุสิ่งที่ไม่ตรง');
    setBusy(button, true);
    const result = await context.dataService.rpc('receive_requisition', {
      target_requisition_id: requisition.id,
      matches,
      note: noteInput.value.trim() || null,
      device: deviceText(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  };
  const okButton = element('button', {
    className: 'button is-teal is-large',
    text: 'รับของ (ตรงตามใบ)',
    attributes: { type: 'button' },
  });
  const mismatchButton = element('button', {
    className: 'button is-danger',
    text: 'ไม่ตรง → แจ้งผู้จัดการ',
    attributes: { type: 'button' },
  });
  okButton.addEventListener('click', () => receive(true, okButton));
  mismatchButton.addEventListener('click', () => receive(false, mismatchButton));
  return element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: `ฝ่ายผลิตรับของ รอบที่ ${round?.round_number ?? ''} (ส่งมอบ ${formatThaiShortDate(round?.delivered_at ?? requisition.delivered_at)})`,
    }),
    noteInput,
    element('div', { className: 'button-row' }, [mismatchButton, okButton]),
    message.element,
  ]);
}

function renderDisputeForm({ requisition, round, context, reload }) {
  const noteInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'ผลตรวจสอบ เช่น ปรับยอดแล้ว / จ่ายเพิ่มด้วยใบเบิกเสริม',
      'aria-label': 'ผลตรวจสอบ',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary',
    text: 'ปิดเรื่อง (ตรวจสอบแล้ว)',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!noteInput.value.trim()) return message.showError('บันทึกผลการตรวจสอบ');
    setBusy(button, true);
    const result = await context.dataService.rpc('resolve_requisition_dispute', {
      target_requisition_id: requisition.id,
      note: noteInput.value.trim(),
      device: deviceText(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('section', { className: 'card' }, [
    element('div', {
      className: 'callout tone-red',
      text: `รอบที่ ${round?.round_number ?? ''} ฝ่ายผลิตแจ้งรับไม่ตรง: ${round?.receipt_note ?? requisition.receipt_note ?? '-'}`,
    }),
    noteInput,
    button,
    message.element,
  ]);
}

function renderCancelForm({ requisition, context, reload }) {
  const reasonInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เหตุผลการยกเลิก (บังคับ)',
      'aria-label': 'เหตุผลการยกเลิก',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-danger is-compact',
    text: 'ยกเลิกใบเบิก',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!reasonInput.value.trim()) return message.showError('ใส่เหตุผล');
    setBusy(button, true);
    const result = await context.dataService.rpc('cancel_requisition', {
      target_requisition_id: requisition.id,
      reason: reasonInput.value.trim(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'button is-compact', text: 'ยกเลิกใบเบิก' }),
    element('div', { className: 'form' }, [reasonInput, button, message.element]),
  ]);
}

const ROUND_STATUS = {
  delivered: { label: 'รอผลิตรับ', tone: 'purple' },
  received: { label: 'รับแล้ว', tone: 'teal' },
  disputed: { label: 'รับไม่ตรง', tone: 'red' },
};

/** รอบส่งมอบ ตัวอย่าง: "รอบ 1 · 27 พ.ย. 10:00 · วิชัย → WIP-MO-2026-0004" [รับแล้ว] */
function renderRounds(rounds) {
  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'รอบส่งมอบ' }),
    ...rounds.map((round) =>
      element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
        element('span', {
          text: [
            `รอบ ${round.round_number} · ${formatThaiDateTime(round.delivered_at)} · ${round.delivered_by_name ?? '-'} → ${round.wip_location_code ?? 'WIP'}`,
            round.received_at ? `รับโดย ${round.received_by_name ?? '-'}` : null,
            round.receipt_note,
            round.dispute_resolution_note ? `ผู้จัดการ: ${round.dispute_resolution_note}` : null,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        statusChip(ROUND_STATUS[round.status].label, ROUND_STATUS[round.status].tone),
      ])
    ),
  ]);
}

/** ปิดยอดค้าง (ของไม่มา/ไม่ใช้แล้ว) — วางแผน ผู้จัดการ ผู้บริหาร */
function renderCloseShortForm({ requisition, context, reload }) {
  const reasonInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เหตุผล เช่น PK-0101 ไม่มา ใช้ของใน WIP แทน',
      'aria-label': 'เหตุผลปิดยอดค้าง',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-compact',
    text: 'ปิดยอดค้าง',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!reasonInput.value.trim()) return message.showError('ใส่เหตุผล');
    setBusy(button, true);
    const result = await context.dataService.rpc('close_requisition_remaining', {
      target_requisition_id: requisition.id,
      reason: reasonInput.value.trim(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', { className: 'card' }, [
    element('summary', {
      className: 'button is-compact',
      text: `ปิดยอดค้าง (ยังไม่ครบ ${requisition.line_count - requisition.delivered_line_count} รายการ)`,
    }),
    element('div', { className: 'form' }, [
      element('div', {
        className: 'muted',
        text: 'ของที่ยังไม่มา/ไม่ใช้แล้ว — ใบเบิกถือว่าครบ · ของที่จ่ายแต่ยังไม่ส่งมอบถูกปล่อยคืน',
      }),
      reasonInput,
      button,
      message.element,
    ]),
  ]);
}
