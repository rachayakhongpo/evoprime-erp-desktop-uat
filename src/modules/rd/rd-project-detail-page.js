import { rdActionAllowed, rdRequirementPanel, rdTrialReviewPanel } from './rd-requirements.js';
import { listAllRows } from '../../shared/ui/list-pagination.js';
import { rdWorkflowPanel } from './rd-workflow-page.js';
import { editIcon } from '../../shared/ui/icon-actions.js';
/**
 * งาน R&D — รายละเอียด · R&D/ผู้บริหาร
 * route: #/rd/:id
 * ทำอะไร:
 *  - ข้อมูลงาน + สถานะ (เปลี่ยนเอง: ขอพัฒนา/กำลังทำ/ทดลอง/ส่งตัวอย่าง · ปิด = ใส่เหตุผล)
 *  - รอบทดลองทั้งหมด (รวม% · ต้นทุน/ซอง · ผลชิม) → เปิดดู/คัดลอกเป็นรอบใหม่
 *  - ลูกค้าอนุมัติสูตร: เลือกรอบ + SKU (เดิม หรือสร้างใหม่) + ขนาด Batch → BOM ร่างอัตโนมัติ (approve_rd_project)
 */
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatMoney,
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { reopenForm } from '../../shared/ui/reopen-form.js';
import { deviceText, field, input, select } from './rd-form-ui.js';
import { bomOutputUnits, rdProjectActions, RD_STATUSES } from './rd-helpers.js';

export function trialCard(projectId, trial, review) {
  return element(
    'a',
    { className: 'card list-item', attributes: { href: `#/rd/${projectId}/trials/${trial.id}` } },
    [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: `รอบ ${trial.round_number} · ${formatThaiShortDate(trial.trial_date)}${trial.tasting_score ? ` · ${'★'.repeat(trial.tasting_score)}` : ''}`,
          }),
          element('span', {
            className: 'list-item-meta',
            text: [
              `ซอง ${formatNumber(trial.sachet_size_g, 4)} g`,
              `รวม ${formatNumber(trial.percent_total, 2)}%`,
              `ต้นทุน ${formatMoney(trial.cost_per_sachet)} บาท/ซอง`,
              trial.photo_count > 0 ? `รูป ${trial.photo_count}` : null,
              trial.tasting_result,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
        ]),
        review && !trial.is_approved_trial
          ? statusChip(review.passed ? 'ผ่าน' : 'ไม่ผ่าน', review.passed ? 'teal' : 'red')
          : trial.is_approved_trial
            ? statusChip('ลูกค้าอนุมัติ', 'teal')
            : statusChip(
                trial.is_complete ? 'ครบ 100%' : 'ไม่ครบ',
                trial.is_complete ? 'purple' : 'gold'
              ),
      ]),
    ]
  );
}

function approveForm(project, trials, skus, { dataService, message, reload }) {
  const readyTrials = trials.filter(
    (trial) => trial.is_complete && Number(trial.unlinked_count) === 0
  );
  if (!readyTrials.length)
    return element('div', {
      className: 'callout tone-gold',
      text: 'ยังไม่มีรอบที่พร้อมทำ BOM — ต้องครบ 100% และทุกสารอยู่ในระบบ (ผูก Code M-xxxx แล้ว)',
    });
  const trialSelect = select(
    readyTrials.map((trial) => ({
      value: trial.id,
      label: `รอบ ${trial.round_number} · ซอง ${formatNumber(trial.sachet_size_g, 4)} g · ${formatMoney(trial.cost_per_sachet)} บาท/ซอง`,
    })),
    readyTrials[readyTrials.length - 1].id,
    { 'aria-label': 'รอบที่ลูกค้าอนุมัติ' }
  );
  const customerSkus = skus.filter(
    (sku) => !project.customer_id || !sku.customer_id || sku.customer_id === project.customer_id
  );
  const skuSelect = select(
    [
      { value: '', label: '+ สร้าง SKU ใหม่' },
      ...customerSkus.map((sku) => ({ value: sku.id, label: `${sku.code} · ${sku.name}` })),
    ],
    '',
    { 'aria-label': 'SKU' }
  );
  const codeInput = input('text', '', { placeholder: 'รหัส SKU ใหม่', 'aria-label': 'รหัส SKU' });
  const nameInput = input('text', project.project_name, { 'aria-label': 'ชื่อ SKU' });
  const newSkuFields = element('div', {}, [
    field('รหัส SKU ใหม่ *', codeInput),
    field('ชื่อสินค้า *', nameInput, 'หน่วยเล็กสุด "ซอง" — เพิ่มกล่อง/ลังได้ที่หน้า SKU'),
  ]);
  const batchInput = input('number', 100, {
    min: '0',
    step: 'any',
    inputmode: 'decimal',
    'aria-label': 'ขนาด Batch',
  });
  const outputText = element('div', { className: 'card-subtitle' });
  const refresh = () => {
    newSkuFields.hidden = Boolean(skuSelect.value);
    const trial = readyTrials.find((item) => item.id === trialSelect.value);
    outputText.textContent = trial
      ? `Batch ${formatNumber(batchInput.value || 0)} kg ÷ ${formatNumber(trial.sachet_size_g, 4)} g = ${formatNumber(bomOutputUnits(batchInput.value, trial.sachet_size_g), 0)} ซอง/Batch · Loss ${formatNumber(trial.loss_percent)}%`
      : '';
  };
  [skuSelect, trialSelect, batchInput].forEach((control) =>
    control.addEventListener('input', refresh)
  );
  refresh();
  const approveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึกลูกค้าคอนเฟิร์ม · สร้าง BOM ร่าง',
    attributes: { type: 'button' },
  });
  approveButton.addEventListener('click', async () => {
    message.clear();
    if (!skuSelect.value && (!codeInput.value.trim() || !nameInput.value.trim()))
      return message.showError('เลือก SKU เดิม หรือกรอกรหัส+ชื่อ SKU ใหม่');
    if (!(Number(batchInput.value) > 0)) return message.showError('กรอกขนาด Batch (kg)');
    if (!window.confirm('ยืนยันลูกค้าอนุมัติสูตรรอบนี้? (หลังอนุมัติเพิ่ม/แก้รอบทดลองไม่ได้)'))
      return;
    setBusy(approveButton, true);
    const result = await dataService.rpc('approve_rd_project', {
      target_project_id: project.id,
      target_trial_id: trialSelect.value,
      target_sku_id: skuSelect.value || null,
      new_sku_code: skuSelect.value ? null : codeInput.value,
      new_sku_name: skuSelect.value ? null : nameInput.value,
      batch_size_kg: Number(batchInput.value),
      device: deviceText(),
    });
    setBusy(approveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.alert('สร้าง BOM ร่างแล้ว — ตรวจแล้วกด "เปิดใช้" ที่หน้า BOM ของ SKU');
    reload();
  });
  return element('section', { className: 'card form' }, [
    element('h2', { className: 'card-section-title', text: 'ลูกค้าอนุมัติสูตร' }),
    field('รอบที่ลูกค้าอนุมัติ', trialSelect),
    field('SKU', skuSelect),
    newSkuFields,
    field('ขนาด Batch (kg)', batchInput),
    outputText,
    approveButton,
  ]);
}

export async function renderRdProjectDetailPage(container, { id }, context) {
  const { dataService } = context;
  const [
    projectResult,
    trialResult,
    skuResult,
    reopenResult,
    flowResult,
    eventsResult,
    requirementsResult,
    reviewsResult,
  ] = await Promise.all([
    dataService.getById('v_rd_projects', id),
    dataService.list('v_rd_trials', {
      filters: [['project_id', 'eq', id]],
      order: [['round_number', true]],
    }),
    dataService.list('skus', { filters: [['is_active', 'eq', true]], order: [['code', true]] }),
    // ประวัติเปิดงานกลับ (ชุด 26) — ยังไม่รัน SQL ชุด 26 = ตารางไม่มี → ไม่แสดง
    dataService.list('rd_project_reopenings', {
      filters: [['project_id', 'eq', id]],
      order: [['created_at', true]],
    }),
    dataService.list('rd_handoffs', { filters: [['project_id', 'eq', id]], limit: 1 }),
    listAllRows(dataService, 'rd_handoff_events', {
      filters: [['project_id', 'eq', id]],
      order: [['id', true]],
    }),
    listAllRows(dataService, 'rd_requirements', {
      filters: [['project_id', 'eq', id]],
      order: [
        ['requested_at', false],
        ['id', false],
      ],
    }),
    listAllRows(dataService, 'rd_trial_reviews', {
      filters: [['project_id', 'eq', id]],
      order: [['trial_id', true]],
    }),
  ]);
  const project = projectResult.data;
  if (!project) {
    container.append(
      subHeader({ title: 'งาน R&D', backHref: '#/rd' }),
      pageBody([emptyState(projectResult.errorMessage ?? 'ไม่พบงาน R&D (เฉพาะ R&D/ผู้บริหาร)')])
    );
    return;
  }
  const trials = trialResult.data ?? [];
  const flow = flowResult.data?.[0];
  const actions = rdProjectActions(project);
  const profile = context.sessionStore.getState().profile;
  const reviews = reviewsResult.data ?? [];
  const requirements = requirementsResult.data ?? [];
  const status = RD_STATUSES[project.status] ?? RD_STATUSES.requested;
  const message = createMessage();
  const reload = () => {
    container.replaceChildren();
    renderRdProjectDetailPage(container, { id }, context);
  };
  const setStatus = async (button, newStatus, reason = null) => {
    message.clear();
    setBusy(button, true);
    const result = await dataService.rpc('set_rd_project_status', {
      target_project_id: id,
      new_status: newStatus,
      reason,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  };
  const closeButton =
    actions.close &&
    !['planning', 'plan_approval', 'stock_check', 'purchasing', 'receiving', 'ready'].includes(
      flow?.stage
    )
      ? element('button', {
          className: 'button is-compact',
          text: 'ปิดงาน',
          attributes: { type: 'button' },
          on: {
            click: (event) => {
              const reason = window.prompt(
                'เหตุผลที่ปิดงาน',
                project.status === 'customer_approved' ? 'ส่งต่อผลิตแล้ว' : ''
              );
              if (reason) setStatus(event.currentTarget, 'closed', reason);
            },
          },
        })
      : null;
  const meta = (label, value) =>
    value
      ? element('div', { className: 'card-row' }, [
          element('span', { className: 'muted', text: label }),
          element('span', { text: value }),
        ])
      : null;
  const latestTrial = trials[trials.length - 1];

  const overview = element('section', { className: 'card rd-overview' }, [
    element('div', { className: 'card-row' }, [
      element('div', { className: 'card-title', text: 'ข้อมูลโครงการ' }),
      statusChip(status.label, status.tone),
    ]),
    meta('ลูกค้า', project.customer_name ?? 'ยังไม่ระบุ'),
    meta('ชนิดสินค้า', project.product_type),
    meta('วันที่ขอ', formatThaiShortDate(project.requested_on)),
    meta('กำหนดเสร็จ', project.due_date ? formatThaiShortDate(project.due_date) : null),
    meta('ผู้เปิดงาน', project.created_by_name),
    meta(
      'ลูกค้าอนุมัติ',
      project.approved_at
        ? `รอบ ${project.approved_round} · ${project.approved_by_name ?? '-'} · ${formatThaiDateTime(new Date(project.approved_at))}`
        : null
    ),
    meta('เหตุผลปิดงาน', project.closed_reason),
    ...(reopenResult.data ?? []).map((row) =>
      meta(
        'เปิดกลับ',
        `${formatThaiDateTime(new Date(row.created_at))} · ${row.reason}${row.previous_closed_reason ? ` (เคยปิด: ${row.previous_closed_reason})` : ''}`
      )
    ),
    project.sku_id
      ? element('a', {
          className: 'card-row menu-link',
          text: `SKU ${project.sku_code} · BOM v${project.bom_version} (${project.bom_status === 'draft' ? 'ร่าง — ตรวจแล้วเปิดใช้' : project.bom_status}) →`,
          attributes: { href: `#/settings/boms/${project.bom_id}` },
        })
      : null,
    closeButton ? element('div', { className: 'button-row' }, [closeButton]) : null,
  ]);
  const requirement =
    flow && requirementsResult.ok
      ? rdRequirementPanel(project, flow, requirements, context, reload)
      : emptyState(requirementsResult.errorMessage ?? 'ยังไม่มีข้อมูล Requirement');

  const sections = [
    [
      'งานปัจจุบัน',
      [
        flow?.stage === 'intake' ? requirement : null,
        flow?.stage === 'intake'
          ? null
          : flow?.stage === 'trial'
            ? reviewsResult.ok
              ? rdTrialReviewPanel(project, trials, reviews, context, reload)
              : emptyState(reviewsResult.errorMessage)
            : flow && eventsResult.ok
              ? rdWorkflowPanel(flow, eventsResult.data, trials, context, reload)
              : emptyState(
                  flowResult.errorMessage ??
                    eventsResult.errorMessage ??
                    'ยังไม่มีข้อมูลขั้นตอน R&D'
                ),
        actions.approve &&
        flow?.stage === 'customer_tasting' &&
        rdActionAllowed(profile, 'customer_confirm') &&
        !requirements.some(({ status }) => status === 'pending')
          ? approveForm(
              project,
              trials.filter(({ id }) => id === flow.trial_id),
              skuResult.data ?? [],
              { dataService, message, reload }
            )
          : null,
        // ปิดงานแล้ว → ผู้บริหารเปิดกลับได้ (เหตุผล + audit + อุปกรณ์) · ชุด 26 คำตอบข้อ 3
        project.status === 'closed' &&
        context.sessionStore.getState().profile.positionCode === 'executive'
          ? reopenForm({
              title: 'เปิดงานกลับ (ผู้บริหาร)',
              buttonText: 'เปิดงานกลับ',
              rpcName: 'reopen_rd_project',
              buildArgs: (reason) => ({ target_project_id: id, reason, device: deviceText() }),
              context,
              reload,
            })
          : null,
        message.element,
      ],
    ],
    ['ข้อมูลและ Requirement', [overview, flow?.stage === 'intake' ? null : requirement]],
    [
      `รอบทดลอง (${trials.length})`,
      [
        element('div', { className: 'card-row rd-trials-toolbar' }, [
          element('h2', {
            className: 'section-heading-title',
            text: `รอบทดลอง (${trials.length})`,
          }),
          actions.addTrial && flow?.stage === 'trial' && rdActionAllowed(profile, 'trial_write')
            ? element('a', {
                className: 'button is-primary is-compact',
                text: latestTrial ? '+ รอบใหม่ (จากรอบล่าสุด)' : '+ รอบทดลอง',
                attributes: {
                  href: latestTrial
                    ? `#/rd/${id}/trials/new/${latestTrial.id}`
                    : `#/rd/${id}/trials/new`,
                },
              })
            : null,
        ]),
        element(
          'div',
          { className: 'list' },
          trials.length
            ? [
                trialCard(
                  id,
                  latestTrial,
                  reviews.find(({ trial_id }) => trial_id === latestTrial.id)
                ),
                trials.length > 1
                  ? element('details', { className: 'card rd-workflow-history' }, [
                      element('summary', { text: `ประวัติรอบทดลอง (${trials.length - 1})` }),
                      ...trials
                        .slice(0, -1)
                        .reverse()
                        .map((trial) =>
                          trialCard(
                            id,
                            trial,
                            reviews.find(({ trial_id }) => trial_id === trial.id)
                          )
                        ),
                    ])
                  : null,
              ]
            : [emptyState(trialResult.ok ? 'ยังไม่มีรอบทดลอง' : trialResult.errorMessage)]
        ),
      ],
    ],
  ];
  const panels = sections.map(([, contents], index) =>
    element(
      'section',
      { className: 'rd-detail-panel', attributes: { hidden: index !== 0 } },
      contents
    )
  );
  const buttons = sections.map(([label], index) =>
    element('button', {
      className: 'rd-detail-tab',
      text: label,
      attributes: { type: 'button', 'aria-pressed': String(index === 0) },
      on: {
        click: () => {
          panels.forEach((panel, selected) => {
            panel.hidden = selected !== index;
            buttons[selected].setAttribute('aria-pressed', String(selected === index));
          });
        },
      },
    })
  );

  container.append(
    subHeader({
      title: project.project_name,
      eyebrow: `R&D · ${project.document_number}`,
      backHref: '#/rd',
      actions: actions.edit ? [editIcon(`#/rd/${id}/edit`, 'แก้ไขโครงการ')] : [],
      below: [
        element(
          'div',
          {
            className: 'rd-detail-tabs',
            attributes: { role: 'group', 'aria-label': 'ส่วนของโครงการ' },
          },
          buttons
        ),
      ],
    }),
    pageBody(panels)
  );
}
