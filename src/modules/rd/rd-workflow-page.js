import { assignedProfiles } from '../../app/assigned-role-access.js';
import { rdActionAllowed } from './rd-requirements.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { createListPagination, listAllRows } from '../../shared/ui/list-pagination.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { POSITION_NAMES_TH } from '../../shared/constants/positions.js';
import { formatDocumentDate, formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { field, input, select } from './rd-form-ui.js';

const stages = {
  intake: ['รับ Requirement', 'R&D'],
  trial: ['ทดลองสูตร', 'R&D'],
  tasting_approval: ['รออนุมัติก่อนส่งทีมชิม', 'ผู้บริหาร'],
  internal_tasting: ['ทีมและผู้บริหารชิม', 'R&D'],
  executive_review: ['รอผู้บริหารเห็นชอบ', 'ผู้บริหาร'],
  send_sample: ['ส่งตัวอย่างให้ลูกค้า', 'R&D'],
  customer_tasting: ['รอลูกค้าคอนเฟิร์มสูตร', 'R&D'],
  confirmed: ['ส่งต่อให้ฝ่ายผลิต', 'R&D'],
  planning: ['จัดทำแผนผลิตร่วมกัน', 'ฝ่ายผลิต'],
  plan_approval: ['อนุมัติแผนผลิต', 'ผลิต · R&D · ผู้บริหาร'],
  stock_check: ['ตรวจของตามแผน', 'คลังสินค้า'],
  purchasing: ['จัดซื้อของที่ขาด', 'จัดซื้อ'],
  receiving: ['รอของเข้าและแจ้งผลิต', 'คลังสินค้า'],
  ready: ['พร้อมดำเนินการผลิต', 'ฝ่ายผลิต'],
  started: ['ส่งเข้าแผนผลิตแล้ว'],
  closed: ['ปิดโครงการ'],
};
const rd = ['rd', 'executive', 'developer'];
const production = ['production', 'planner', 'factory_manager'];
const operations = {
  intake: ['รับ Requirement แล้ว', rd, 'สรุปความต้องการ รสชาติ และแพ็คเกจ'],
  submit_trial: ['ส่งสูตรให้ทีมชิม', rd],
  taste: ['บันทึกผลชิมภายใน', rd, 'ผลชิมของทีมและผู้บริหาร'],
  executive_approve: ['เห็นชอบสูตร', ['executive', 'developer']],
  revise: ['ส่งกลับไปทดลอง', rd, 'สิ่งที่ต้องแก้ไข'],
  send_sample: ['บันทึกว่าส่งให้ลูกค้าชิมแล้ว', rd],
  customer_confirm: ['ลูกค้าคอนเฟิร์มสูตร'],
  handoff: ['ส่งงานให้ฝ่ายผลิต', rd],
  plan: [
    'ส่งแผนให้ทั้งสามฝ่ายอนุมัติ',
    [...production, 'developer'],
    'รายละเอียดแผนที่ตกลงร่วมกัน',
  ],
  plan_approve: ['อนุมัติแผนผลิต', [...production, 'rd', 'executive']],
  plan_revise: [
    'ส่งแผนกลับไปแก้',
    [...production, 'rd', 'executive', 'developer'],
    'สิ่งที่ต้องแก้ในแผน',
  ],
  stock_ready: ['ของครบ · แจ้งฝ่ายผลิต', ['warehouse', 'developer']],
  shortage: [
    'ส่งรายการของขาดให้จัดซื้อ',
    ['warehouse', 'developer'],
    'รหัสรายการ จำนวนที่ขาด และหน่วย',
  ],
  ordered: ['แจ้งคลังว่าจัดซื้อแล้ว', ['purchasing', 'developer']],
  received: [
    'ยืนยันของเข้าครบ · แจ้งฝ่ายผลิต',
    ['warehouse', 'developer'],
    'อ้างอิงการรับเข้าและผลตรวจความครบถ้วน',
  ],
  start: ['ส่งเข้าแผนผลิต', [...production, 'developer']],
};
const stageActions = {
  intake: ['intake'],
  trial: ['submit_trial'],
  internal_tasting: ['taste', 'revise'],
  executive_review: ['executive_approve', 'revise'],
  send_sample: ['send_sample', 'revise'],
  customer_tasting: ['revise'],
  confirmed: ['handoff'],
  planning: ['plan'],
  plan_approval: ['plan_approve', 'plan_revise'],
  stock_check: ['stock_ready', 'shortage'],
  purchasing: ['ordered'],
  receiving: ['received'],
  ready: ['start'],
};

export function rdWorkflowPanel(flow, events, trials, context, reload) {
  const state = context.sessionStore.getState();
  const { profile } = state;
  const candidates = assignedProfiles(profile).sort((a, b) => {
    const primary = profile.realPositionCode ?? profile.positionCode;
    return (
      Number(b.positionCode === primary) - Number(a.positionCode === primary) ||
      a.positionCode.localeCompare(b.positionCode)
    );
  });
  const latestPlan = events.findLastIndex(
    (event) => event.action === 'plan' || event.action === 'plan_revise'
  );
  const approvals = events.slice(latestPlan + 1).filter((event) => event.action === 'plan_approve');
  const shortage = events.findLast((event) => event.action === 'shortage');
  const [title, owner] = stages[flow.stage] ?? [flow.stage];
  const message = createMessage();
  const eligible = (stageActions[flow.stage] ?? []).filter((key) => {
    const actor = candidates.find(
      ({ positionCode }) =>
        operations[key][1].includes(positionCode) &&
        (key !== 'revise' || flow.stage !== 'executive_review' || positionCode !== 'rd')
    );
    if (!actor || !rdActionAllowed(actor, key)) return false;
    const role = production.includes(actor.positionCode) ? 'production' : actor.positionCode;
    return (
      key !== 'plan_approve' ||
      !approvals.some(
        ({ actor_role, actor_id }) =>
          actor_role === role || (actor_id && actor_id === state.session?.user?.id)
      )
    );
  });
  const canDecideTasting =
    flow.stage === 'tasting_approval' &&
    (profile.realPositionCode ?? profile.positionCode) === 'executive' &&
    rdActionAllowed(
      candidates.find(({ positionCode }) => positionCode === 'executive') ?? profile,
      'executive_approve'
    );
  const tastingReason = element('textarea', { attributes: { rows: '2', maxlength: '2500' } });
  const tastingButtons = [true, false].map((approve) =>
    element('button', {
      className: approve ? 'button is-primary is-compact' : 'button is-compact',
      text: approve ? 'อนุมัติส่งทีมชิม' : 'ส่งกลับไปทดลอง',
      attributes: { type: 'button' },
      on: {
        click: async () => {
          message.clear();
          if (!approve && !tastingReason.value.trim())
            return message.showError('กรุณาระบุเหตุผลที่ส่งกลับ');
          tastingButtons.forEach((button) => {
            button.disabled = true;
          });
          const result = await context.dataService.rpc('decide_rd_tasting_gate', {
            target_project: flow.project_id,
            approve,
            note: tastingReason.value || null,
          });
          if (result.ok) return reload();
          tastingButtons.forEach((button) => {
            button.disabled = false;
          });
          message.showError(result.errorMessage);
        },
      },
    })
  );
  const actionForms = eligible.map((action) => {
    const [label, , detailLabel] = operations[action];
    const note = detailLabel
      ? element('textarea', { attributes: { required: true, maxlength: '2500', rows: '3' } })
      : null;
    const available = trials.filter(
      ({ is_complete, unlinked_count }) => is_complete && Number(unlinked_count) === 0
    );
    const trial =
      action === 'submit_trial'
        ? select(
            available.map(({ id, round_number }) => ({ value: id, label: `รอบ ${round_number}` })),
            available.at(-1)?.id,
            { required: true }
          )
        : null;
    const date = action === 'plan' ? input('date', flow.plan_on, { required: true }) : null;
    const count =
      action === 'plan'
        ? input('number', flow.plan_batches, { required: true, min: '1', step: '1' })
        : null;
    const doc = ['ordered', 'start'].includes(action)
      ? input('text', '', { required: true })
      : null;
    const button = element('button', {
      className: `button is-compact${['revise', 'plan_revise'].includes(action) ? '' : ' is-primary'}`,
      text: label,
      attributes: { type: 'submit', disabled: Boolean(trial && !available.length) },
    });
    const form = element('form', { className: 'form rd-workflow-action' }, [
      trial
        ? field(
            'รอบทดลองที่จะส่ง',
            trial,
            available.length ? '' : 'ต้องมีรอบทดลองครบ 100% และผูกสารครบ'
          )
        : null,
      date
        ? element('div', { className: 'rd-workflow-grid' }, [
            field('วันที่วางแผนผลิต', date),
            field('จำนวน Batch', count),
          ])
        : null,
      note ? field(detailLabel, note) : null,
      doc
        ? field(
            action === 'ordered' ? 'เลขใบขอซื้อที่มี PO อนุมัติแล้ว' : 'เลขใบสั่งผลิตที่พร้อมผลิต',
            doc
          )
        : null,
      button,
    ]);
    form.addEventListener('submit', async (event) => {
      event.preventDefault();
      message.clear();
      setBusy(button, true);
      const result = await context.dataService.rpc('advance_rd_handoff', {
        target_project: flow.project_id,
        operation: action,
        note: note?.value || null,
        selected_trial: trial?.value || null,
        planned_on: date?.value || null,
        batches: count ? Number(count.value) : null,
        document_number: doc?.value || null,
      });
      if (result.ok) return reload();
      setBusy(button, false);
      message.showError(result.errorMessage);
    });
    if (['revise', 'plan_revise'].includes(action)) {
      return element('details', { className: 'rd-workflow-history' }, [
        element('summary', { text: label }),
        form,
      ]);
    }
    return form;
  });
  return element('section', { className: 'card rd-workflow-panel' }, [
    element('div', { className: 'card-row' }, [
      element('h2', { className: 'card-section-title', text: title }),
      owner ? statusChip(owner, 'purple') : null,
    ]),
    flow.plan_on
      ? element('p', {
          text: `แผนผลิต ${formatDocumentDate(flow.plan_on)} · ${flow.plan_batches} Batch`,
        })
      : null,
    flow.plan_note
      ? element('p', { className: 'commercial-multiline', text: flow.plan_note })
      : null,
    shortage && ['purchasing', 'receiving'].includes(flow.stage)
      ? element('div', { className: 'rd-workflow-grid' }, [
          element('strong', { text: 'รายการที่คลังแจ้งขาด' }),
          element('p', { className: 'commercial-multiline', text: shortage.detail }),
        ])
      : null,
    latestPlan >= 0
      ? element(
          'div',
          { className: 'chip-choices' },
          ['production', 'rd', 'executive'].map((role) => {
            const approved = approvals.some(({ actor_role }) => actor_role === role);
            return statusChip(
              `${POSITION_NAMES_TH[role]} · ${approved ? 'อนุมัติแล้ว' : 'รออนุมัติ'}`,
              approved ? 'teal' : 'gold'
            );
          })
        )
      : null,
    flow.stage === 'customer_tasting'
      ? element('p', { text: 'เมื่อลูกค้ายืนยัน ให้บันทึกผลและสร้าง BOM จากรอบที่ส่งชิมด้านล่าง' })
      : null,
    ['purchasing', 'receiving', 'ready'].includes(flow.stage)
      ? element('div', { className: 'button-row' }, [
          flow.purchase_request_id
            ? element('a', {
                className: 'button is-compact',
                text: 'ดูใบขอซื้อ',
                attributes: { href: `#/purchasing/requests/${flow.purchase_request_id}` },
              })
            : null,
          flow.stage === 'purchasing'
            ? element('a', {
                className: 'button is-compact',
                text: 'เปิดงานจัดซื้อ',
                attributes: { href: '#/purchasing' },
              })
            : null,
          flow.stage === 'receiving'
            ? element('a', {
                className: 'button is-compact',
                text: 'เปิดหน้ารับของ',
                attributes: { href: '#/warehouse/receiving' },
              })
            : null,
          flow.stage === 'ready'
            ? element('a', {
                className: 'button is-compact',
                text: 'เปิดใบสั่งผลิต',
                attributes: { href: '#/production-orders' },
              })
            : null,
        ])
      : null,
    flow.production_order_id
      ? element('a', {
          className: 'button is-compact',
          text: 'ดูใบสั่งผลิต',
          attributes: { href: `#/production-orders/${flow.production_order_id}` },
        })
      : null,
    canDecideTasting
      ? element('div', { className: 'form rd-workflow-action' }, [
          field('หมายเหตุผู้บริหาร (กรอกเมื่อส่งกลับ)', tastingReason),
          element('div', { className: 'button-row' }, tastingButtons),
        ])
      : null,
    ...actionForms,
    message.element,
    events.length
      ? element('details', { className: 'rd-workflow-history' }, [
          element('summary', { text: 'ประวัติการส่งต่อ' }),
          ...[...events].reverse().map((event) =>
            element('div', { className: 'rd-workflow-event' }, [
              element('strong', {
                text:
                  operations[event.action]?.[0] ??
                  {
                    tasting_gate_approve: 'ผู้บริหารอนุมัติส่งทีมชิม',
                    tasting_gate_reject: 'ผู้บริหารส่งกลับไปทดลอง',
                  }[event.action] ??
                  event.action,
              }),
              element('span', {
                className: 'muted',
                text: `${POSITION_NAMES_TH[event.actor_role] ?? event.actor_role} · ${formatThaiDateTime(new Date(event.created_at))}`,
              }),
              event.detail
                ? element('p', { className: 'commercial-multiline', text: event.detail })
                : null,
            ])
          ),
        ])
      : null,
  ]);
}

export async function renderRdHandoffsPage(container, { id }, context) {
  const { dataService } = context;
  if (id) {
    const [flow, events] = await Promise.all([
      dataService.list('rd_handoffs', { filters: [['project_id', 'eq', id]], limit: 1 }),
      listAllRows(dataService, 'rd_handoff_events', {
        filters: [['project_id', 'eq', id]],
        order: [['id', true]],
      }),
    ]);
    const row = flow.data?.[0];
    const reload = () => {
      if (!container.isConnected) return;
      container.replaceChildren();
      return renderRdHandoffsPage(container, { id }, context);
    };
    container.append(
      subHeader({
        title: row?.project_name ?? 'งานส่งต่อจาก R&D',
        eyebrow: row?.project_number,
        backHref: '#/rd-handoffs',
      }),
      pageBody([
        row && events.ok
          ? rdWorkflowPanel(row, events.data, [], context, reload)
          : emptyState(flow.errorMessage ?? events.errorMessage ?? 'ไม่พบงานที่ส่งต่อ'),
      ])
    );
    return;
  }
  const result = await listAllRows(dataService, 'rd_handoffs', {
    filters: [
      ['stage', 'in', '(planning,plan_approval,stock_check,purchasing,receiving,ready,started)'],
    ],
    order: [
      ['updated_at', false],
      ['project_id', true],
    ],
  });
  const list = element('div', { className: 'list' });
  const rows = result.data ?? [];
  const pagination = createListPagination(render);
  function render() {
    const page = pagination.slice(rows);
    list.replaceChildren(
      ...(page.length
        ? page.map((row) =>
            element(
              'a',
              {
                className: 'card list-item rd-handoff-row',
                attributes: { href: `#/rd-handoffs/${row.project_id}` },
              },
              [
                element('div', { className: 'list-item-main' }, [
                  element('strong', { text: row.project_name }),
                  element('span', { className: 'list-item-meta', text: row.project_number }),
                ]),
                statusChip(stages[row.stage][0], 'purple'),
              ]
            )
          )
        : [emptyState(result.errorMessage ?? 'ยังไม่มีงานส่งต่อจาก R&D')])
    );
  }
  container.append(
    subHeader({ title: 'งานส่งต่อจาก R&D', backHref: '#/', search: false }),
    pageBody([list, pagination.footer])
  );
  render();
}
