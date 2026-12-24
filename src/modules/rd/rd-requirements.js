import { element, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { field } from './rd-form-ui.js';

export const RD_ACTION_PERMISSIONS = {
  intake: 'รับ Requirement',
  requirement_request: 'ขอปรับ Requirement',
  requirement_decide: 'พิจารณาคำขอ Requirement',
  trial_write: 'บันทึกสูตรทดลอง',
  submit_trial: 'ให้ผ่านและส่งทีมชิม',
  trial_fail: 'ให้ไม่ผ่านและเปิดรอบใหม่',
  taste: 'บันทึกผลชิมภายใน',
  executive_approve: 'เห็นชอบสูตร',
  revise: 'ส่งกลับไปทดลอง',
  send_sample: 'ส่งตัวอย่างให้ลูกค้า',
  customer_confirm: 'บันทึกลูกค้ายืนยันสูตร',
  handoff: 'ส่งงานให้ฝ่ายผลิต',
  plan: 'บันทึกแผนผลิต',
  plan_approve: 'อนุมัติแผนผลิต',
  plan_revise: 'ส่งแผนกลับไปแก้',
  stock_ready: 'ยืนยันสต็อกพร้อม',
  shortage: 'แจ้งของขาด',
  ordered: 'ยืนยันว่าจัดซื้อแล้ว',
  received: 'ยืนยันของเข้าครบ',
  start: 'ส่งเข้าแผนผลิต',
};

export const rdActionAllowed = (profile, action) =>
  profile.realPositionCode === 'developer' ||
  profile.menuRules?.['/rd-actions']?.[action] !== false;

export function rdRequirementPanel(project, flow, requirements, context, reload) {
  const { dataService, sessionStore } = context;
  const { profile } = sessionStore.getState();
  const initial = flow.stage === 'intake';
  const current = requirements
    .filter(({ status }) => status === 'approved')
    .sort((a, b) => (b.decided_at ?? '').localeCompare(a.decided_at ?? ''))[0];
  const pending = requirements.find(({ status }) => status === 'pending');
  const open = [
    'intake',
    'trial',
    'internal_tasting',
    'executive_review',
    'send_sample',
    'customer_tasting',
  ].includes(flow.stage);
  const message = createMessage();
  const area = (value, max = '4000') => {
    const control = element('textarea', {
      attributes: { rows: '3', maxlength: max, required: true },
    });
    control.value = value ?? '';
    return control;
  };
  const summary = (label, text) =>
    element('div', { className: 'rd-requirement-value' }, [
      element('strong', { text: label }),
      element('p', { className: 'commercial-multiline', text: text || '—' }),
    ]);
  const pair = (formula, packaging) =>
    element('div', { className: 'rd-workflow-grid' }, [
      summary('โจทย์สูตรและรสชาติ', formula),
      summary('แพ็คเกจ', packaging),
    ]);
  async function run(button, rpc, args, buttons = [button]) {
    message.clear();
    buttons.forEach((control) => {
      control.disabled = true;
    });
    setBusy(button, true);
    const result = await dataService.rpc(rpc, args);
    if (result.ok) return reload();
    setBusy(button, false);
    buttons.forEach((control) => {
      control.disabled = false;
    });
    message.showError(result.errorMessage);
  }

  let editor = null;
  if (open && !pending && rdActionAllowed(profile, initial ? 'intake' : 'requirement_request')) {
    const formula = area(current?.formula ?? project.target_notes);
    const packaging = area(current?.packaging);
    const reason = initial ? null : area('', '2500');
    const button = element('button', {
      className: 'button is-primary is-compact',
      text: initial ? 'รับ Requirement แล้ว' : 'ส่งคำขอให้ผู้บริหาร',
      attributes: { type: 'submit' },
    });
    const form = element('form', { className: 'form rd-workflow-action' }, [
      element('div', { className: 'rd-workflow-grid' }, [
        field('โจทย์สูตรและรสชาติ', formula),
        field('แพ็คเกจ', packaging, 'เช่น ชนิด ขนาด หรือแบบบรรจุ'),
      ]),
      reason ? field('เหตุผลที่ต้องปรับ', reason) : null,
      button,
    ]);
    form.addEventListener('submit', (event) => {
      event.preventDefault();
      void run(button, 'record_rd_requirement', {
        target_project: project.id,
        formula_text: formula.value,
        packaging_text: packaging.value,
        change_reason: reason?.value ?? null,
      });
    });
    editor = initial
      ? form
      : element('details', { className: 'rd-workflow-history' }, [
          element('summary', { text: 'ยื่นคำขอปรับ Requirement' }),
          form,
        ]);
  }
  const canDecide =
    open &&
    pending &&
    profile.positionCode === 'executive' &&
    rdActionAllowed(profile, 'requirement_decide');
  const decisionNote = canDecide ? area('', '2500') : null;
  if (decisionNote) decisionNote.required = false;
  const decisions = canDecide
    ? [true, false].map((approve) =>
        element('button', {
          className: approve ? 'button is-primary is-compact' : 'button is-compact',
          text: approve ? 'อนุมัติคำขอ' : 'ไม่อนุมัติ',
          attributes: { type: 'button' },
          on: {
            click: (event) =>
              void run(
                event.currentTarget,
                'decide_rd_requirement',
                {
                  target_request: pending.id,
                  approve,
                  note: decisionNote.value,
                },
                decisions
              ),
          },
        })
      )
    : [];
  return element('section', { className: 'card rd-workflow-panel' }, [
    element('div', { className: 'card-row' }, [
      element('h2', { className: 'card-section-title', text: 'Requirement ลูกค้า' }),
      statusChip(initial ? 'รอรับ Requirement' : 'ล็อกแล้ว', initial ? 'gold' : 'teal'),
    ]),
    initial ? null : pair(current?.formula ?? project.target_notes, current?.packaging),
    editor,
    pending
      ? element('section', { className: 'rd-requirement-value' }, [
          element('strong', { text: 'คำขอที่รอผู้บริหารพิจารณา' }),
          pair(pending.formula, pending.packaging),
          summary('เหตุผลที่ขอปรับ', pending.reason),
          decisionNote ? field('หมายเหตุผู้พิจารณา', decisionNote) : null,
          element('div', { className: 'button-row' }, decisions),
        ])
      : null,
    requirements.some(({ status }) => status !== 'pending')
      ? element('details', { className: 'rd-workflow-history' }, [
          element('summary', { text: 'ประวัติ Requirement' }),
          ...requirements
            .filter(({ status }) => status !== 'pending')
            .map((req) =>
              element('div', { className: 'rd-workflow-event' }, [
                element('strong', {
                  text:
                    req.id === current?.id
                      ? 'ฉบับปัจจุบัน'
                      : req.status === 'approved'
                        ? 'เคยอนุมัติ'
                        : 'ไม่อนุมัติ',
                }),
                pair(req.formula, req.packaging),
                req.reason ? summary('เหตุผล', req.reason) : null,
                req.decision_note ? summary('หมายเหตุผู้พิจารณา', req.decision_note) : null,
              ])
            ),
        ])
      : null,
    message.element,
  ]);
}

export function rdTrialReviewPanel(project, trials, reviews, context, reload) {
  const profile = context.sessionStore.getState().profile;
  const available = trials.filter(
    (trial) => !reviews.some(({ trial_id }) => trial_id === trial.id)
  );
  const current = available.at(-1);
  const choice = element(
    'select',
    { attributes: { 'aria-label': 'รอบทดลอง' } },
    available.map((trial) =>
      element('option', { text: `รอบ ${trial.round_number}`, attributes: { value: trial.id } })
    )
  );
  if (current) choice.value = current.id;
  const details = element('p', { className: 'muted' });
  const comment = element('textarea', { attributes: { rows: '3', maxlength: '2500' } });
  const message = createMessage();
  const refresh = () => {
    const trial = available.find(({ id }) => id === choice.value);
    pass.disabled = !trial?.is_complete || Number(trial.unlinked_count) !== 0;
    details.textContent = !trial
      ? 'เปิดรอบทดลองใหม่เพื่อบันทึกผล'
      : pass.disabled
        ? !trial.is_complete
          ? 'ยังส่งไม่ได้: น้ำหนักสารรวมต้องเท่ากับน้ำหนักต่อซอง'
          : `ยังส่งไม่ได้: เหลือสารที่ไม่ผูกทะเบียน ${trial.unlinked_count} รายการ`
        : 'น้ำหนักสูตรครบและเชื่อมสารครบ พร้อมส่งให้ผู้บริหารพิจารณา';
  };
  async function review(button, passed) {
    message.clear();
    if (!passed && !comment.value.trim())
      return message.showError('ระบุสิ่งที่ต้องแก้ไขหรือปรับปรุง');
    pass.disabled = true;
    fail.disabled = true;
    const result = await context.dataService.rpc('review_rd_trial', {
      target_project: project.id,
      selected_trial: choice.value,
      passed,
      comment_text: comment.value || null,
    });
    if (result.ok) {
      if (!passed && rdActionAllowed(profile, 'trial_write')) {
        window.location.hash = `#/rd/${project.id}/trials/new/${choice.value}`;
        return;
      }
      return reload();
    }
    refresh();
    fail.disabled = false;
    message.showError(result.errorMessage);
  }
  const pass = element('button', {
    className: 'button is-primary is-compact',
    text: 'ผ่าน · ยื่นผู้บริหารอนุมัติ',
    attributes: { type: 'button' },
    on: { click: (event) => void review(event.currentTarget, true) },
  });
  const fail = element('button', {
    className: 'button is-compact',
    text: 'ไม่ผ่าน · เปิดรอบใหม่',
    attributes: { type: 'button' },
    on: { click: (event) => void review(event.currentTarget, false) },
  });
  choice.addEventListener('change', refresh);
  refresh();
  return element('section', { className: 'card rd-workflow-panel' }, [
    element('h2', { className: 'card-section-title', text: 'ทดลองสูตร' }),
    element('strong', { text: project.project_name }),
    current ? field('รอบที่จะประเมิน', choice) : null,
    details,
    current
      ? element('p', {
          className: 'muted',
          text: 'สูตรครบ 100% หมายถึงสารทุกตัวรวมกันเท่ากับน้ำหนักต่อซอง เช่น ซอง 10 กรัม ต้องรวมได้ 10 กรัม เป็นการตรวจน้ำหนักสูตร ไม่ใช่คะแนนชิม',
        })
      : null,
    current ? field('ความคิดเห็นและสิ่งที่ต้องปรับ', comment) : null,
    element('div', { className: 'button-row' }, [
      current && rdActionAllowed(profile, 'submit_trial') ? pass : null,
      current && rdActionAllowed(profile, 'trial_fail') ? fail : null,
    ]),
    message.element,
  ]);
}
