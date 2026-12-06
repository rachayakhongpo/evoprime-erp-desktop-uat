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
  let current;
  let timer;

  const display = (tasks) => {
    if (!anchor.isConnected || current || document.hidden || document.querySelector('dialog[open]'))
      return;
    const next = tasks.find((task) => task.href?.startsWith('#/') && !shown.has(signature(task)));
    if (!next) return;
    const title = element('h2', { text: next.title });
    const dismiss = () => current?.close();
    current = element(
      'dialog',
      {
        className: 'card dashboard-task-alert',
        attributes: { 'aria-label': next.title },
      },
      [
        title,
        next.description ? element('p', { text: next.description }) : null,
        element('div', { className: 'dashboard-task-alert-actions' }, [
          element('button', {
            className: 'button',
            text: 'ยกเลิก',
            attributes: { type: 'button' },
            on: { click: dismiss },
          }),
          element('a', {
            className: 'button is-primary',
            text: 'ดูรายละเอียด',
            attributes: { href: next.href },
            on: { click: dismiss },
          }),
        ]),
      ]
    );
    const dialog = current;
    dialog.addEventListener(
      'close',
      () => {
        shown.add(signature(next));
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
  };

  async function check(tasks) {
    if (!anchor.isConnected || context.sessionStore.getState().profile?.id !== profile.id) return;
    try {
      if (!document.hidden && !current) {
        const [queue, approvals] = await Promise.all([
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
          display([...individual, ...queueTasks]);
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
