/**
 * ตัดสต็อค BOM+FIFO — รายการ + รายละเอียด/อนุมัติ (Blueprint 4.7 เมนูแยก)
 * route: #/stock/deductions · #/stock/deductions/:id
 * ตารางที่ใช้: v_bom_stock_deductions, v_bom_stock_deduction_lines, v_bom_stock_deduction_picks
 *              + decide_bom_stock_deduction() · cancel_bom_stock_deduction()
 * กติกาสำคัญ:
 *  - อนุมัติ = ผู้จัดการ/ผู้บริหาร ไม่ใช่ใบตัวเอง (ชื่อ เวลา อุปกรณ์) → ตัด Lot ผ่าน QC ในคลังหลักตาม FIFO
 *    ไปห้อง WIP ที่เลือก (transfer) หรือใช้ไปเลย (consume) · ของไม่พอ = อนุมัติไม่ได้
 *  - ไม่อนุมัติ/ยกเลิก ต้องมีเหตุผล · ย้อนรอย: แต่ละ Lot ที่ตัด เปิดหน้า Lot ได้
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiDateTime } from '../../shared/utils/thai-format.js';
import {
  DEDUCTION_PURPOSES,
  DEDUCTION_STATUSES,
  deductionSourceLabel,
} from './bom-deduction-helpers.js';
import { quantityText } from './inventory-helpers.js';

const TABS = [
  { key: 'pending', label: 'รออนุมัติ', statuses: ['pending_approval'] },
  { key: 'executed', label: 'ตัดแล้ว', statuses: ['executed'] },
  { key: 'closed', label: 'ไม่อนุมัติ/ยกเลิก', statuses: ['rejected', 'cancelled'] },
];
const purposeLabel = (value) =>
  DEDUCTION_PURPOSES.find((item) => item.value === value)?.label ?? value;

export function deductionCard(row) {
  const status = DEDUCTION_STATUSES[row.status];
  return element(
    'a',
    {
      className: 'card is-accent',
      style: {
        '--card-accent':
          row.status === 'pending_approval' ? 'var(--color-gold)' : 'var(--color-teal)',
      },
      attributes: { href: `#/stock/deductions/${row.id}` },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${row.document_number} · ${deductionSourceLabel(row, { withName: false })}`,
        }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          `${formatNumber(row.base_units, 0)} หน่วย (${formatNumber(row.batch_factor, 4)} Batch)`,
          purposeLabel(row.purpose),
          row.destination_code ? `→ ${row.destination_code}` : 'ใช้ไปเลย',
          `ขอโดย ${row.created_by_name ?? '-'}`,
          row.reason,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

export async function renderBomDeductionListPage(container, _params, context) {
  const position = context.sessionStore.getState().profile.positionCode;
  const result = await context.dataService.list('v_bom_stock_deductions', {
    order: [['created_at', false]],
    limit: 200,
  });
  const rows = result.data ?? [];
  let tab = 'pending';
  const buttons = TABS.map((item) =>
    element('button', { text: item.label, attributes: { type: 'button' } })
  );
  const list = element('div', { className: 'list' });
  const render = () => {
    buttons.forEach((button, index) => {
      const count = rows.filter((row) => TABS[index].statuses.includes(row.status)).length;
      button.textContent = `${TABS[index].label} ${count}`;
      button.setAttribute('aria-pressed', String(TABS[index].key === tab));
    });
    const visible = rows.filter((row) =>
      TABS.find((item) => item.key === tab).statuses.includes(row.status)
    );
    replaceChildren(
      list,
      visible.length
        ? visible.map(deductionCard)
        : [emptyState(result.ok ? 'ไม่มีรายการ' : result.errorMessage)]
    );
  };
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = TABS[index].key;
      render();
    })
  );
  container.append(
    subHeader({
      title: 'ตัดสต็อค BOM',
      eyebrow: 'BOM + FIFO · งานด่วน/ทดลอง/R&D',
      backHref: '#/stock',
      below: [element('div', { className: 'segmented' }, buttons)],
    }),
    pageBody([
      canWrite(position, 'stock_deductions_request')
        ? element('a', {
            className: 'button is-primary',
            text: '+ ขอตัดสต็อค BOM',
            attributes: { href: '#/stock/deductions/new' },
          })
        : null,
      list,
      element('div', {
        className: 'muted',
        text: 'ไม่ผ่านใบเบิก/Batch — ใช้เมื่อจำเป็น งานผลิตปกติใช้ใบเบิกจากใบสั่งผลิต',
      }),
    ])
  );
  render();
}

export async function renderBomDeductionDetailPage(container, { id }, context) {
  const { dataService } = context;
  const profile = context.sessionStore.getState().profile;
  const reload = () => {
    container.replaceChildren();
    renderBomDeductionDetailPage(container, { id }, context);
  };
  const [rowResult, lineResult, pickResult] = await Promise.all([
    dataService.getById('v_bom_stock_deductions', id),
    dataService.list('v_bom_stock_deduction_lines', {
      filters: [['deduction_id', 'eq', id]],
      order: [['material_code', true]],
    }),
    dataService.list('v_bom_stock_deduction_picks', {
      filters: [['deduction_id', 'eq', id]],
      order: [['material_code', true]],
    }),
  ]);
  const row = rowResult.data;
  if (!row) {
    container.append(
      subHeader({ title: 'ตัดสต็อค BOM', backHref: '#/stock/deductions' }),
      pageBody([emptyState(rowResult.errorMessage ?? 'ไม่พบใบตัดสต็อค')])
    );
    return;
  }
  const status = DEDUCTION_STATUSES[row.status];
  const lines = lineResult.data ?? [];
  const picks = pickResult.data ?? [];
  const message = createMessage();
  const pending = row.status === 'pending_approval';
  const summary = element('section', { className: 'card' }, [
    element('div', { className: 'card-title', text: deductionSourceLabel(row) }),
    element('div', {
      className: 'card-subtitle',
      text: [
        `${formatNumber(row.requested_quantity, 4)} ${row.quantity_unit === 'batches' ? 'Batch' : 'หน่วย'} = ${formatNumber(row.batch_factor, 4)} Batch (${formatNumber(row.base_units, 0)} หน่วย)`,
        row.bom_version
          ? `BOM v${row.bom_version} · Loss ${formatNumber(row.loss_allowance_percent)}%`
          : `สูตรทดลอง · Loss ${formatNumber(row.loss_allowance_percent)}%`,
        purposeLabel(row.purpose),
        row.destination_code ? `ปลายทาง ${row.destination_code}` : 'ใช้ไปเลย',
      ].join(' · '),
    }),
    element('div', { text: `เหตุผล: ${row.reason}` }),
    element('div', {
      className: 'muted',
      text: `ขอโดย ${row.created_by_name ?? '-'} ${formatThaiDateTime(row.created_at)}`,
    }),
    row.decided_at
      ? element('div', {
          className: 'muted',
          text: `${status.label}โดย ${row.decided_by_name ?? '-'} ${formatThaiDateTime(row.decided_at)}${row.decision_note ? ` · ${row.decision_note}` : ''}`,
        })
      : null,
  ]);
  const lineSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: `รายการสาร (${lines.length})` }),
    ...lines.map((line) => {
      const enough = Number(line.available_quantity) >= Number(line.required_quantity);
      return element('div', { className: 'report-step' }, [
        element('div', { className: 'card-row' }, [
          element('strong', {
            text: `${line.material_code} · ต้องใช้ ${quantityText(line.required_quantity, line.stock_unit)}`,
          }),
          pending
            ? statusChip(enough ? 'พอ' : 'ไม่พอ', enough ? 'teal' : 'red')
            : statusChip(`ตัดแล้ว ${formatNumber(line.deducted_quantity, 4)}`, 'teal'),
        ]),
        pending
          ? element('div', {
              className: 'card-subtitle',
              text: `คลังหลักผ่าน QC ตอนนี้ ${quantityText(line.available_quantity, line.stock_unit)}`,
            })
          : null,
        ...picks
          .filter((pick) => pick.line_id === line.id)
          .map((pick) =>
            element('a', {
              className: 'card-subtitle',
              text: `↳ ${pick.lot_number} ${formatNumber(pick.quantity, 4)} (${pick.movement_type === 'consume' ? 'ใช้ไปเลย' : 'ย้ายเข้า WIP'})`,
              attributes: { href: `#/stock/lots/${pick.lot_id}` },
            })
          ),
      ]);
    }),
  ]);

  let actions = null;
  if (pending) {
    const isManager = canWrite(profile.positionCode, 'stock_manager_actions');
    const isOwn = row.created_by === profile.id;
    const note = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'หมายเหตุ/เหตุผล',
        placeholder: 'หมายเหตุ (ไม่อนุมัติ/ยกเลิก ต้องใส่)',
      },
    });
    const run = async (button, rpcName, args) => {
      message.clear();
      setBusy(button, true);
      const result = await dataService.rpc(rpcName, args);
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    };
    const approve = element('button', {
      className: 'button is-teal is-large',
      text: 'อนุมัติ + ตัดสต็อค (FIFO)',
      attributes: { type: 'button' },
    });
    const reject = element('button', {
      className: 'button is-danger',
      text: 'ไม่อนุมัติ',
      attributes: { type: 'button' },
    });
    const cancel = element('button', {
      className: 'button',
      text: 'ยกเลิกคำขอ',
      attributes: { type: 'button' },
    });
    approve.addEventListener('click', () => {
      if (!window.confirm('อนุมัติและตัดสต็อคตาม FIFO ตอนนี้?')) return;
      run(approve, 'decide_bom_stock_deduction', {
        target_deduction_id: id,
        approve: true,
        note: note.value || null,
        device: navigator.userAgent,
      });
    });
    reject.addEventListener('click', () => {
      if (!note.value.trim()) return message.showError('ใส่เหตุผลที่ไม่อนุมัติ');
      run(reject, 'decide_bom_stock_deduction', {
        target_deduction_id: id,
        approve: false,
        note: note.value,
        device: navigator.userAgent,
      });
    });
    cancel.addEventListener('click', () => {
      if (!note.value.trim()) return message.showError('ใส่เหตุผลการยกเลิก');
      run(cancel, 'cancel_bom_stock_deduction', { target_deduction_id: id, reason: note.value });
    });
    actions = element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'อนุมัติ' }),
      isManager && !isOwn
        ? element('div', {
            className: 'muted',
            text: 'อนุมัติแล้วระบบตัด Lot ตาม FIFO จากยอดจริงทันที (บันทึกชื่อ เวลา อุปกรณ์)',
          })
        : element('div', {
            className: 'muted',
            text:
              isOwn && isManager
                ? 'ใบนี้คุณขอเอง — ให้ผู้จัดการ/ผู้บริหารอีกคนอนุมัติ'
                : 'รอผู้จัดการ/ผู้บริหารอนุมัติ',
          }),
      note,
      isManager && !isOwn ? approve : null,
      isManager && !isOwn ? reject : null,
      isOwn || isManager ? cancel : null,
    ]);
  }

  container.append(
    subHeader({
      title: row.document_number,
      eyebrow: 'ตัดสต็อค BOM+FIFO',
      backHref: '#/stock/deductions',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([summary, lineSection, actions, message.element])
  );
}
