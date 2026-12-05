/**
 * หน้า "งานของฉันวันนี้" — ตาม mockup 01-my-tasks
 * route: #/tasks (หน้าเต็ม) · หน้าแรก #/ = Dashboard + งานของฉันข้าง ๆ (คำตอบ PR #26 ข้อ 2)
 *        ตำแหน่งที่ไม่มี Dashboard ฝ่าย (ผู้ช่วยทั่วไป) หน้าแรก = หน้านี้
 * ทำอะไร: หัวกรมท่า (วันที่ · สวัสดี · ตำแหน่ง · กระดิ่ง) → ตัวเลขสรุป 3 ช่อง → การ์ดงานที่ต้องทำ (แตะแล้วไปทำต่อ)
 * เกี่ยวกับใคร: ทุกตำแหน่ง — การ์ดงานต่างกันตามตำแหน่ง (ดู load-my-tasks.js)
 */
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { heroHeader, pageBody } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiLongDate } from '../../shared/utils/thai-format.js';
import { loadMyTasks } from './load-my-tasks.js';
import { setBusy } from '../../shared/ui/form-helpers.js';
import { decideRescheduleRequest } from '../../modules/production-orders/reschedule-requests.js';

const STAT_COLORS = {
  purple: 'var(--color-purple)',
  gold: 'var(--color-gold)',
  teal: 'var(--color-teal)',
  red: 'var(--color-red)',
};

/**
 * การ์ดงาน: มี href = แตะทั้งการ์ด · มี actions = การ์ดพร้อมปุ่ม (เช่น คำขอเลื่อน: เลื่อนทั้งชุด / ดูตารางงาน)
 * descriptionLines = หลายบรรทัด (เช่น สรุป FG วันนี้ ต่อ SKU)
 * @param {object} task
 * @param {(action: object, button: HTMLButtonElement) => void} [onAction] จัดการปุ่มที่ไม่ใช่ลิงก์
 */
export function renderTaskCard(task, onAction = () => {}) {
  if (task.actions) {
    return element('div', { className: 'card' }, [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'card-title', text: task.title }),
        task.chip ? statusChip(task.chip.text, task.chip.tone) : null,
      ]),
      task.description
        ? element('div', { className: 'card-subtitle', text: task.description })
        : null,
      ...(task.descriptionLines ?? []).map((line) =>
        element('div', { className: 'card-subtitle', text: line })
      ),
      element(
        'div',
        { className: 'button-row' },
        task.actions.map((action, index) =>
          action.type === 'link'
            ? element('a', {
                className: 'button is-compact',
                text: action.label,
                attributes: { href: action.href },
              })
            : element('button', {
                className: index === 0 ? 'button is-primary is-compact' : 'button is-compact',
                text: action.label,
                attributes: { type: 'button' },
                on: { click: (event) => onAction(action, event.currentTarget) },
              })
        )
      ),
    ]);
  }
  return element('a', { className: 'card', attributes: { href: task.href } }, [
    element('div', { className: 'card-row' }, [
      element('div', { className: 'card-title', text: task.title }),
      task.chip ? statusChip(task.chip.text, task.chip.tone) : null,
    ]),
    task.description
      ? element('div', { className: 'card-subtitle', text: task.description })
      : null,
    ...(task.descriptionLines ?? []).map((line) =>
      element('div', { className: 'card-subtitle', text: line })
    ),
    task.actionText
      ? element('div', { className: 'card-action-hint', text: task.actionText })
      : null,
  ]);
}

function renderStatTile(stat) {
  return element('a', { className: 'stat-tile', attributes: { href: stat.href ?? '#/' } }, [
    element('div', { className: 'stat-label', text: stat.label }),
    element('div', {
      className: 'stat-value',
      text: formatNumber(stat.value, 0),
      style: { color: STAT_COLORS[stat.tone] },
    }),
  ]);
}

/**
 * ปุ่มบนการ์ดงาน (ใช้ทั้งหน้านี้และหน้าแรก Dashboard) แล้ว reload()
 *  - อนุมัติคำขอเลื่อน → เลื่อนทั้งชุด
 *  - ชุด 27: อนุมัติจ่าย / ไม่อนุมัติจ่าย (ต้องใส่เหตุผล) — ฐานข้อมูลบันทึกชื่อ เวลา อุปกรณ์ และตรวจวงเงินซ้ำ
 */
export function createTaskActionHandler(context, reload) {
  return async (action, button) => {
    if (action.type === 'approve-payment' || action.type === 'reject-payment')
      return decidePaymentFromCard(context, action, button, reload);
    if (action.type !== 'approve-reschedule') return;
    if (!window.confirm('อนุมัติและเลื่อนการ์ดที่ยังไม่เสร็จทั้งชุด?')) return;
    setBusy(button, true);
    const result = await decideRescheduleRequest(context, action.requestId, true);
    setBusy(button, false);
    if (!result.ok) return window.alert(result.errorMessage);
    reload();
  };
}

async function decidePaymentFromCard(context, action, button, reload) {
  const approve = action.type === 'approve-payment';
  let reason = null;
  if (approve) {
    if (!window.confirm('อนุมัติจ่ายบิลนี้? (บันทึกชื่อ เวลา อุปกรณ์ของคุณ)')) return;
  } else {
    reason = window.prompt('เหตุผลที่ไม่อนุมัติจ่าย (บังคับ)');
    if (reason === null) return;
    if (!reason.trim()) return window.alert('ต้องใส่เหตุผล');
  }
  setBusy(button, true);
  const result = await context.dataService.rpc(
    approve ? 'approve_expense_payment' : 'reject_expense_payment',
    approve
      ? { target_expense_id: action.expenseId, note: null, device: navigator.userAgent }
      : { target_expense_id: action.expenseId, reason: reason.trim(), device: navigator.userAgent }
  );
  setBusy(button, false);
  if (!result.ok) return window.alert(result.errorMessage);
  reload();
}

export async function renderMyTasksPage(container, _params, context) {
  const { profile } = context.sessionStore.getState();
  const header = heroHeader({
    dateText: formatThaiLongDate(new Date()),
    greeting: `สวัสดี คุณ${profile.nickname || profile.fullName}`,
    roleText: profile.positionName ?? profile.positionCode,
  });
  const statGrid = element('div', { className: 'stat-grid' });
  const countText = element('div', { className: 'section-heading-meta', text: 'กำลังโหลด...' });
  const taskList = element('div', { className: 'list' });
  container.append(
    header,
    pageBody([
      statGrid,
      element('div', { className: 'section-heading' }, [
        element('h2', { className: 'section-heading-title', text: 'งานที่ต้องทำวันนี้' }),
        countText,
      ]),
      taskList,
    ])
  );

  const { tasks, stats, errorMessage } = await loadMyTasks(context);
  const handleAction = createTaskActionHandler(context, () => {
    container.replaceChildren();
    renderMyTasksPage(container, {}, context);
  });
  replaceChildren(statGrid, stats.map(renderStatTile));
  countText.textContent = `${tasks.length} รายการ`;
  replaceChildren(taskList, [
    errorMessage ? emptyState(errorMessage) : null,
    ...(tasks.length === 0 && !errorMessage
      ? [emptyState('ไม่มีงานค้างวันนี้')]
      : tasks.map((task) => renderTaskCard(task, handleAction))),
  ]);
  // กระดิ่ง = จำนวนงานค้าง (ระบบแจ้งเตือนเต็มรูปแบบมาในเฟส 4)
  header.replaceWith(
    heroHeader({
      dateText: formatThaiLongDate(new Date()),
      greeting: `สวัสดี คุณ${profile.nickname || profile.fullName}`,
      roleText: profile.positionName ?? profile.positionCode,
      notificationCount: tasks.length,
    })
  );
}
