import { loadMyTasks } from '../../app/my-tasks/load-my-tasks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element } from '../../shared/ui/dom.js';

const interval = 60000;

export function startDashboardAlerts(anchor, context, initialTasks) {
  const profile = context.sessionStore.getState().profile;
  if (!profile?.id || !anchor.isConnected) return;

  const isExecutive = (profile.realPositionCode ?? profile.positionCode) === 'executive';
  const key = `evo.dashboard-alerts:${profile.id}`;
  let shown = new Set();
  try {
    shown = new Set(JSON.parse(sessionStorage.getItem(key) ?? '[]'));
  } catch {
    // Keep the dialog usable when storage is disabled.
  }
  let initial = true;
  let current;
  let timer;

  const display = (tasks) => {
    if (!anchor.isConnected || current || document.hidden || document.querySelector('dialog[open]'))
      return;
    const pending = tasks.filter(
      (task) => task.href?.startsWith('#/') && !shown.has(signature(task))
    );
    const batch = initial ? pending : pending.slice(0, 1);
    initial = false;
    if (!batch.length) return;
    const title = batch.length === 1 ? batch[0].title : `แจ้งเตือน ${batch.length} รายการ`;
    const dismiss = () => current?.close();
    current = element(
      'dialog',
      {
        className: 'card dashboard-task-alert',
        attributes: { 'aria-label': title },
      },
      [
        element('h2', { text: title }),
        ...batch.map((task) =>
          element('section', { className: 'dashboard-task-alert-row' }, [
            batch.length > 1 ? element('strong', { text: task.title }) : null,
            task.description ? element('p', { text: task.description }) : null,
            element('a', {
              className: 'button is-primary',
              text: 'ดูรายละเอียด',
              attributes: { href: task.href },
              on: { click: dismiss },
            }),
          ])
        ),
        element('div', { className: 'dashboard-task-alert-actions' }, [
          element('button', {
            className: 'button',
            text: 'ปิด',
            attributes: { type: 'button' },
            on: { click: dismiss },
          }),
        ]),
      ]
    );
    const dialog = current;
    dialog.addEventListener(
      'close',
      () => {
        for (const task of batch) {
          shown.add(signature(task));
          if (task.decisionId)
            void context.dataService.rpc('dismiss_quotation_decision_alert', {
              alert_id: task.decisionId,
            });
        }
        try {
          sessionStorage.setItem(key, JSON.stringify([...shown].slice(-250)));
        } catch {
          // Dismissal still works in the current page.
        }
        dialog.remove();
        current = null;
      },
      { once: true }
    );
    anchor.append(dialog);
    dialog.showModal();
    playAlertSound();
  };

  async function check(tasks) {
    if (!anchor.isConnected || context.sessionStore.getState().profile?.id !== profile.id) return;
    try {
      if (!document.hidden && !current) {
        const [queue, approvals, decisions] = await Promise.all([
          tasks ? Promise.resolve({ tasks }) : loadMyTasks(context),
          isExecutive && canWrite(profile.positionCode, 'quotations_manage')
            ? context.dataService.list('v_quotations', {
                select: 'id,document_number,customer_name,updated_at',
                filters: [
                  ['status', 'eq', 'draft'],
                  ['price_approval_status', 'eq', 'pending'],
                ],
                order: [['updated_at', false]],
              })
            : Promise.resolve(null),
          context.dataService.list('quotation_decision_alerts', {
            filters: [
              ['recipient_id', 'eq', profile.id],
              ['dismissed_at', 'is', null],
            ],
            order: [['created_at', true]],
          }),
        ]);
        const individual = approvals?.ok
          ? approvals.data.map((quote) => ({
              key: `quotation-approval:${quote.id}:${quote.updated_at}`,
              title: 'ใบเสนอราคารออนุมัติ',
              description: `${quote.document_number} · ${quote.customer_name}`,
              href: `#/quotations/${quote.id}`,
            }))
          : [];
        const queueTasks = queue.tasks.filter((task) => {
          if (!task.href?.startsWith('#/quotations')) return true;
          return isExecutive && !(approvals?.ok && task.key === 'quotation-price-approval');
        });
        if (context.sessionStore.getState().profile?.id === profile.id)
          display([
            ...(decisions?.ok ? (decisions.data ?? []) : []).map((row) => ({
              key: 'quotation-decision:' + row.id,
              title: row.approved ? 'ใบเสนอราคาได้รับอนุมัติแล้ว' : 'ใบเสนอราคาต้องแก้ไข',
              description: [row.document_number, row.decision_note].filter(Boolean).join(' · '),
              href: '#/quotations/' + row.quotation_id,
              decisionId: row.id,
            })),
            ...individual,
            ...queueTasks,
          ]);
      }
    } catch (error) {
      console.warn('Dashboard alerts could not be loaded', error);
    } finally {
      if (anchor.isConnected) timer = window.setTimeout(check, interval);
    }
  }

  // The anchor belongs to the current render. Stop polling as soon as that render is removed.
  const observer = new MutationObserver(() => {
    if (anchor.isConnected) return;
    window.clearTimeout(timer);
    observer.disconnect();
  });
  observer.observe(document.body, { childList: true, subtree: true });
  void check(initialTasks);
}

function signature(task) {
  return JSON.stringify([task.key, task.title, task.description, task.href]);
}

let audio;
export function enableAlertSound() {
  if (!window.AudioContext) return;
  try {
    audio ??= new window.AudioContext();
    if (audio.state !== 'running') void audio.resume().catch(() => {});
  } catch {
    // Keep notifications available in browsers that block sound.
  }
}
function playAlertSound() {
  if (audio?.state !== 'running') return;
  const time = audio.currentTime;
  for (const [index, frequency] of [660, 880].entries()) {
    const start = time + index * 0.14;
    const tone = audio.createOscillator();
    const gain = audio.createGain();
    tone.frequency.value = frequency;
    gain.gain.setValueAtTime(0.1, start);
    gain.gain.exponentialRampToValueAtTime(0.001, start + 0.18);
    tone.connect(gain);
    gain.connect(audio.destination);
    tone.start(start);
    tone.stop(start + 0.18);
  }
}

export function startAppAlerts(context) {
  let activeUser;
  let host;
  const sync = () => {
    const { profile, session } = context.sessionStore.getState();
    const id =
      session && profile?.isActive && profile.positionCode && !profile.mustChangePassword
        ? profile.id
        : null;
    if (id === activeUser) return;
    host?.remove();
    activeUser = id;
    if (!id) return;
    host = element('div', { className: 'no-print' });
    document.body.append(host);
    startDashboardAlerts(host, context);
  };
  document.addEventListener('click', enableAlertSound, { capture: true });
  document.addEventListener('keydown', enableAlertSound, { capture: true });
  context.sessionStore.subscribe(sync);
  sync();
}
