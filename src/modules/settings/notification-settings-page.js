/**
 * ตั้งค่า → การแจ้งเตือน LINE (เฟส 4 · Blueprint 5) — ผู้บริหารตั้งค่า · ผู้จัดการโรงงานดูประวัติอย่างเดียว (ชุด 17)
 * route: #/settings/notifications · #/settings/notifications/:tab (groups | rules | history)
 * แท็บ:
 *  - กลุ่ม: Group ID ของ 5 กลุ่ม (เลือกจากกลุ่มที่บอทเข้าร่วม หรือวางเอง) · เปิด/ปิด · ทดสอบส่ง
 *          · สร้างกลุ่มใหม่ (เช่น ERP-บัญชี) แล้วผูกเหตุการณ์ในแท็บเหตุการณ์
 *  - เหตุการณ์: เปิด/ปิดทีละเหตุการณ์ + เลือกกลุ่มปลายทาง (ค่าเริ่มต้นเปิดทุกจุด)
 *  - ประวัติ: ข้อความล่าสุด (ส่งแล้ว/ล้ม/ข้าม) · ส่งใหม่ · โควตาข้อความเดือนนี้ · ตัวอย่าง/ส่งสรุปรายวัน
 * ตารางที่ใช้: line_groups · line_group_candidates · v_notification_rules · notification_rule_groups · v_notifications
 *              + Edge Function line-notify (test / quota / daily_summary / dispatch)
 * กติกาสำคัญ: token LINE ไม่อยู่ในหน้านี้ (อยู่ใน Supabase secrets — docs/DEPLOY-LINE-NOTIFY.md)
 */
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { createAction, pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiDateTime } from '../../shared/utils/thai-format.js';

const TABS = [
  { key: 'groups', label: 'กลุ่ม' },
  { key: 'rules', label: 'เหตุการณ์' },
  { key: 'history', label: 'ประวัติ' },
];
const STATUS_CHIPS = {
  pending: ['รอส่ง', 'gold'],
  sent: ['ส่งแล้ว', 'teal'],
  failed: ['ล้ม', 'red'],
  skipped: ['ข้าม', 'neutral'],
};
const KIND_TITLES = {
  instant: 'ส่งทันทีเมื่อเกิดเหตุการณ์',
  daily: 'อยู่ในสรุปรายวัน 08:00',
  system: 'ระบบ',
};
const GROUP_ID_PATTERN = /^C[0-9a-f]{32}$/;

/** ชื่อกลุ่มใหม่ → code (a-z, _) · ตัวอย่าง: 'ERP-บัญชี' → 'custom_' + เวลา (ชื่อไทยแปลงเป็น code ไม่ได้) */
export function groupCodeFor(name, now = Date.now()) {
  const ascii = name
    .toLowerCase()
    .replace(/^erp-/, '')
    .replace(/[^a-z]+/g, '_')
    .replace(/^_+|_+$/g, '');
  return ascii ? `custom_${ascii}` : `custom_${now.toString(36).replace(/[^a-z]/g, 'x')}`;
}

export async function renderNotificationSettingsPage(container, { tab: initialTab }, context) {
  const { dataService } = context;
  const isExecutive = context.sessionStore.getState().profile.positionCode === 'executive';
  // ผู้จัดการโรงงาน: ประวัติอย่างเดียว (ตั้งค่า/ส่งใหม่/สรุป ผู้บริหารเท่านั้น)
  const visibleTabs = isExecutive ? TABS : TABS.filter((item) => item.key === 'history');
  const tab = visibleTabs.some((item) => item.key === initialTab) ? initialTab : visibleTabs[0].key;
  const reload = () => {
    container.replaceChildren();
    renderNotificationSettingsPage(container, { tab }, context);
  };
  const message = createMessage();
  const body = element('div', { className: 'line-workspace' });
  const tabLinks = visibleTabs.map((item) =>
    element('a', {
      className: 'workspace-tab',
      text: item.label,
      attributes: {
        href: `#/settings/notifications/${item.key}`,
        'aria-current': item.key === tab ? 'page' : undefined,
      },
    })
  );
  const header = subHeader({
    title: 'การแจ้งเตือน LINE',
    eyebrow: isExecutive ? 'การตั้งค่าองค์กร' : 'ประวัติการส่ง',
    backHref: '#/settings',
    below: [
      element(
        'nav',
        { className: 'workspace-tabs', attributes: { 'aria-label': 'การแจ้งเตือน LINE' } },
        tabLinks
      ),
    ],
  });
  container.append(header, pageBody([message.element, body]));
  const renderers = { groups: renderGroups, rules: renderRules, history: renderHistory };
  await renderers[tab]({
    dataService,
    body,
    message,
    reload,
    isExecutive,
    actions: header.querySelector('.page-header-actions'),
  });
}

// ---------------- กลุ่ม ----------------
async function renderGroups({ dataService, body, message, reload, actions }) {
  const [groupResult, candidateResult] = await Promise.all([
    dataService.list('line_groups', { order: [['sort_order', true]] }),
    dataService.list('line_group_candidates', { order: [['last_seen_at', false]] }),
  ]);
  if (!groupResult.ok) return replaceChildren(body, [emptyState(groupResult.errorMessage)]);
  const candidates = candidateResult.data ?? [];
  const cards = (groupResult.data ?? []).map((group) => {
    const select = element(
      'select',
      { attributes: { 'aria-label': `Group ID ของ ${group.name}` } },
      [
        element('option', { text: '— เลือกกลุ่มที่บอทเข้าร่วม —', attributes: { value: '' } }),
        ...candidates.map((candidate) =>
          element('option', {
            text: `${candidate.group_name ?? 'กลุ่มไม่มีชื่อ'} · …${candidate.line_group_ref.slice(-6)}`,
            attributes: { value: candidate.line_group_ref },
          })
        ),
      ]
    );
    const input = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'Group ID',
        placeholder: 'หรือวาง Group ID (C + 32 ตัว)',
        spellcheck: 'false',
      },
    });
    input.value = group.line_group_ref ?? '';
    if (candidates.some((candidate) => candidate.line_group_ref === group.line_group_ref))
      select.value = group.line_group_ref;
    select.addEventListener('change', () => {
      if (select.value) input.value = select.value;
    });
    const active = element('input', { attributes: { type: 'checkbox', 'aria-label': 'ใช้งาน' } });
    active.checked = group.is_active;
    const saveButton = element('button', {
      className: 'button is-compact',
      text: 'บันทึก',
      attributes: { type: 'button' },
    });
    saveButton.addEventListener('click', async () => {
      const value = input.value.trim();
      if (value && !GROUP_ID_PATTERN.test(value))
        return message.showError('Group ID ต้องขึ้นต้น C ตามด้วย 32 ตัว (0-9 a-f)');
      setBusy(saveButton, true);
      const result = await dataService.update('line_groups', group.id, {
        line_group_ref: value || null,
        is_active: active.checked,
      });
      setBusy(saveButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      message.showSuccess(`บันทึก ${group.name} แล้ว`);
    });
    const testButton = element('button', {
      className: 'button is-compact',
      text: 'ทดสอบส่ง',
      attributes: { type: 'button' },
    });
    testButton.addEventListener('click', async () => {
      setBusy(testButton, true, 'กำลังส่ง…');
      const result = await dataService.invokeFunction('line-notify', {
        action: 'test',
        line_group_id: group.id,
      });
      setBusy(testButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      message.showSuccess(`ส่งข้อความทดสอบเข้า ${group.name} แล้ว — ดูในกลุ่ม LINE`);
    });
    return element(
      'details',
      { className: 'card line-group', dataset: { pageSearchText: group.name } },
      [
        element('summary', { className: 'line-group-heading' }, [
          element('div', { className: 'card-title', text: group.name }),
          group.line_group_ref ? statusChip('ตั้งแล้ว', 'teal') : statusChip('ยังไม่ตั้ง', 'gold'),
        ]),
        candidates.length ? select : null,
        input,
        element(
          'label',
          { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
          [
            element('span', { className: 'checkbox-target' }, [active]),
            element('span', { text: 'ใช้งาน (ปิด = ไม่ส่งเข้ากลุ่มนี้)' }),
          ]
        ),
        element(
          'div',
          { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
          [saveButton, group.line_group_ref ? testButton : null]
        ),
      ]
    );
  });
  const createSection = newGroupCard({ dataService, message, reload, sortOrder: cards.length + 1 });
  actions.prepend(createAction('+ เพิ่มกลุ่ม LINE', createSection));
  replaceChildren(body, [
    element('div', {
      className: 'muted',
      text: candidates.length
        ? 'เปิดรายการกลุ่มเพื่อเลือก Group ID และทดสอบการส่ง'
        : 'ยังไม่พบกลุ่มที่บอทเข้าร่วม ให้เชิญบอทเข้า LINE แล้วส่งข้อความในกลุ่มหนึ่งครั้ง',
    }),
    element('div', { className: 'line-group-grid' }, cards),
    createSection,
  ]);
}

/** สร้างกลุ่มใหม่ (คำตอบ PR #22 ข้อ 1) — ชื่อขึ้นต้น ERP- ตามกลุ่มเดิม · ผูกเหตุการณ์ต่อในแท็บเหตุการณ์ */
function newGroupCard({ dataService, message, reload, sortOrder }) {
  const name = element('input', {
    attributes: {
      type: 'text',
      maxlength: '40',
      'aria-label': 'ชื่อกลุ่มใหม่',
      placeholder: 'ชื่อกลุ่ม เช่น ERP-บัญชี',
    },
  });
  const button = element('button', {
    className: 'button is-compact',
    text: '+ สร้างกลุ่มใหม่',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    const value = name.value.trim();
    if (!value) return message.showError('ใส่ชื่อกลุ่ม');
    setBusy(button, true);
    const result = await dataService.insert('line_groups', {
      code: groupCodeFor(value),
      name: value,
      sort_order: sortOrder,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element(
    'section',
    { className: 'card line-group page-create-section', attributes: { hidden: true } },
    [
      element('div', {
        className: 'muted',
        text: 'สร้างกลุ่มใน LINE ก่อน เชิญบอทเข้า แล้วสร้างที่นี่ → เลือก Group ID → ไปแท็บเหตุการณ์ เลือกเหตุการณ์ที่จะส่งเข้ากลุ่มนี้',
      }),
      name,
      button,
    ]
  );
}

// ---------------- เหตุการณ์ ----------------
async function renderRules({ dataService, body, message }) {
  const [ruleResult, groupResult] = await Promise.all([
    dataService.list('v_notification_rules', { order: [['sort_order', true]] }),
    dataService.list('line_groups', { order: [['sort_order', true]] }),
  ]);
  if (!ruleResult.ok) return replaceChildren(body, [emptyState(ruleResult.errorMessage)]);
  const groups = groupResult.data ?? [];
  const ruleCard = (rule) => {
    const enabled = element('input', {
      attributes: { type: 'checkbox', 'aria-label': `เปิด ${rule.description}` },
    });
    enabled.checked = rule.is_enabled;
    enabled.addEventListener('change', async () => {
      const result = await dataService.updateWhere(
        'notification_rules',
        [['event_type', 'eq', rule.event_type]],
        {
          is_enabled: enabled.checked,
        }
      );
      if (!result.ok) {
        enabled.checked = !enabled.checked;
        return message.showError(result.errorMessage);
      }
      card.dataset.enabled = String(enabled.checked);
    });
    const selected = new Set(rule.line_group_ids ?? []);
    const chips =
      rule.kind === 'system'
        ? []
        : groups.map((group) => {
            const chip = element('button', {
              className: 'chip-choice',
              text: group.name.replace(/^ERP-/, ''),
              attributes: { type: 'button', 'aria-pressed': String(selected.has(group.id)) },
            });
            chip.addEventListener('click', async () => {
              const adding = !selected.has(group.id);
              chip.disabled = true;
              const result = adding
                ? await dataService.insert(
                    'notification_rule_groups',
                    { event_type: rule.event_type, line_group_id: group.id },
                    'event_type'
                  )
                : await dataService.removeWhere('notification_rule_groups', [
                    ['event_type', 'eq', rule.event_type],
                    ['line_group_id', 'eq', group.id],
                  ]);
              chip.disabled = false;
              if (!result.ok) return message.showError(result.errorMessage);
              if (adding) selected.add(group.id);
              else selected.delete(group.id);
              chip.setAttribute('aria-pressed', String(adding));
            });
            return chip;
          });
    const card = element(
      'div',
      { className: 'line-rule', dataset: { enabled: String(rule.is_enabled) } },
      [
        element(
          'label',
          { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
          [
            element('span', { className: 'checkbox-target' }, [enabled]),
            element('span', { className: 'card-title', text: rule.description }),
          ]
        ),
        chips.length ? element('div', { className: 'chip-choices' }, chips) : null,
      ]
    );
    return card;
  };
  const rules = ruleResult.data ?? [];
  replaceChildren(body, [
    element('div', {
      className: 'muted',
      text: 'เปิดเหตุการณ์และเลือกกลุ่มที่จะรับข้อความ',
    }),
    ...['system', 'instant', 'daily'].flatMap((kind) => {
      const items = rules.filter((rule) => rule.kind === kind);
      return items.length
        ? [
            element('section', { className: 'card line-rule-panel' }, [
              element('h2', { className: 'card-section-title', text: KIND_TITLES[kind] }),
              ...items.map(ruleCard),
            ]),
          ]
        : [];
    }),
  ]);
}

// ---------------- ประวัติ ----------------
async function renderHistory({ dataService, body, message, reload, isExecutive }) {
  const result = await dataService.list('v_notifications', {
    order: [['created_at', false]],
    limit: 100,
  });
  if (!result.ok) return replaceChildren(body, [emptyState(result.errorMessage)]);
  const rows = result.data ?? [];
  const toolbar = element('div', {
    className: 'card-row',
    style: { 'justify-content': 'flex-start', gap: '8px', 'flex-wrap': 'wrap' },
  });
  const output = element('div', { className: 'list' });
  const button = (text, handler) => {
    const item = element('button', {
      className: 'button is-compact',
      text,
      attributes: { type: 'button' },
    });
    item.addEventListener('click', async () => {
      setBusy(item, true, 'กำลังทำ…');
      await handler();
      setBusy(item, false);
    });
    return item;
  };
  if (isExecutive)
    toolbar.append(
      button('โควตาเดือนนี้', async () => {
        const quota = await dataService.invokeFunction('line-notify', { action: 'quota' });
        if (!quota.ok) return message.showError(quota.errorMessage);
        replaceChildren(output, [
          element('div', {
            className: 'callout tone-teal',
            text: `ใช้ไป ${formatNumber(quota.data.used, 0)}${quota.data.quota ? ` จาก ${formatNumber(quota.data.quota, 0)}` : ''} ข้อความ (นับต่อผู้รับ)`,
          }),
        ]);
      }),
      button('ดูตัวอย่างสรุปวันนี้', async () => {
        const preview = await dataService.rpc('preview_line_daily_summary');
        if (!preview.ok) return message.showError(preview.errorMessage);
        replaceChildren(
          output,
          preview.data.length
            ? preview.data.map((row) =>
                element('div', { className: 'card' }, [
                  element('div', { className: 'card-title', text: row.group_name }),
                  element('div', {
                    text: row.summary,
                    style: { 'white-space': 'pre-line', 'font-size': '14px' },
                  }),
                ])
              )
            : [emptyState('วันนี้ไม่มีงานค้าง (หรือปิดสรุปรายวันไว้) — จะไม่ส่งสรุป')]
        );
      }),
      button('ส่งสรุปตอนนี้', async () => {
        if (!window.confirm('ส่งสรุปงานค้างวันนี้เข้ากลุ่ม LINE เลยไหม? (วันละครั้งต่อกลุ่ม)'))
          return;
        const sent = await dataService.invokeFunction('line-notify', { action: 'daily_summary' });
        if (!sent.ok) return message.showError(sent.errorMessage);
        message.showSuccess(
          `สรุป ${sent.data.queued} กลุ่ม · ส่งแล้ว ${sent.data.sent} · ล้ม ${sent.data.failed}`
        );
        reload();
      })
    );
  const historyRow = (row) => {
    const [label, tone] = STATUS_CHIPS[row.status] ?? [row.status, 'neutral'];
    const retry =
      isExecutive && (row.status === 'failed' || row.status === 'skipped')
        ? button('ส่งใหม่', async () => {
            const retried = await dataService.rpc('retry_notification', {
              target_notification_id: row.id,
            });
            if (!retried.ok) return message.showError(retried.errorMessage);
            await dataService.invokeFunction('line-notify', { action: 'dispatch' });
            reload();
          })
        : null;
    return element(
      'article',
      {
        className: 'line-history-row',
        dataset: {
          pageSearchText: [
            row.document_number,
            row.message,
            row.event_type,
            row.event_description,
            row.target_group_name,
          ]
            .filter(Boolean)
            .join(' '),
        },
      },
      [
        element('div', { className: 'card-row' }, [
          element('span', {
            className: 'card-title',
            text:
              row.event_type === 'daily_summary'
                ? `สรุปรายวัน → ${row.target_group_name ?? '-'}`
                : row.event_description,
          }),
          statusChip(label, tone),
        ]),
        element('div', {
          className: 'card-subtitle',
          text: [
            row.document_number,
            row.message?.split('\n')[0],
            `${row.created_by_name ?? 'ระบบ'} ${formatThaiDateTime(row.created_at)}`,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        row.sent_group_names
          ? element('div', { className: 'muted', text: `ส่งเข้า: ${row.sent_group_names}` })
          : null,
        row.last_error || row.failed_group_names
          ? element('div', {
              className: 'callout tone-red',
              text: [
                row.failed_group_names ? `ล้ม: ${row.failed_group_names}` : null,
                row.last_error,
                `ลอง ${row.attempts} ครั้ง`,
              ]
                .filter(Boolean)
                .join(' · '),
            })
          : null,
        retry,
      ]
    );
  };
  replaceChildren(body, [
    toolbar.childElementCount ? toolbar : null,
    output,
    element('section', { className: 'card activity-panel' }, [
      element('div', { className: 'activity-panel-heading' }, [
        element('h2', { className: 'card-section-title', text: 'ประวัติการส่ง' }),
        element('p', { className: 'muted', text: `${rows.length} รายการล่าสุด` }),
      ]),
      ...(rows.length ? rows.map(historyRow) : [emptyState('ยังไม่มีการแจ้งเตือน')]),
    ]),
  ]);
}
