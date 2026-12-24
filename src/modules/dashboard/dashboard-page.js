import { roleMenuAllows } from '../../app/menu-groups.js';
/**
 * Dashboard ต่อฝ่าย
 * route: #/ (หน้าแรก — คำตอบ PR #26 ข้อ 2: Dashboard + งานของฉันอยู่ข้าง ๆ)
 *        #/dashboard · #/dashboard/:department · #/dashboard/:department/:range · #/dashboard/:department/custom/:start/:end
 * ทำอะไร: ตัวเลขใหญ่ด้านบน → กราฟ 3-5 อัน → งานค้างด้านล่าง · เลือกช่วง วันนี้ / 7 วัน / เดือนนี้ / กำหนดเอง
 *         ส่งออก Excel (ข้อมูล + รูปกราฟ) · พิมพ์ A4 (PDF)
 * เกี่ยวกับใคร: ทุกตำแหน่งที่มี Dashboard ฝ่าย (dashboardsFor) · ผู้บริหาร/ผู้จัดการโรงงานเห็นทุกฝ่ายเป็นแท็บ + ภาพรวม
 * กติกาสำคัญ:
 *  - ตัวเลขมาจาก department_dashboard() ในฐานข้อมูล (ผ่าน RLS ของผู้ดู) — ไม่มีช่องกรอกมือ
 *  - ต้นทุน/กำไร: ฐานข้อมูลคืนให้ผู้บริหารเท่านั้น (ตำแหน่งอื่นได้ null → ซ่อน)
 *  - งานค้างด้านล่าง = การ์ดเดียวกับ "งานของฉัน" ของตำแหน่งนั้น
 */
import { loadMyTasks } from '../../app/my-tasks/load-my-tasks.js';
import {
  createTaskActionHandler,
  renderMyTasksPage,
  renderTaskCard,
} from '../../app/my-tasks/my-tasks-page.js';
import { barList, chartPng } from '../../shared/ui/bar-chart.js';
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { downloadBytes } from '../../shared/utils/xlsx-writer.js';
import { DEPARTMENTS, dashboardsFor, FORMATS, taskPositionFor } from './dashboard-definitions.js';
import {
  buildDashboardWorkbook,
  chartBlocks,
  dateRangeFor,
  kpiTiles,
  RANGE_OPTIONS,
  rangeLabel,
  thaiTodayKey,
} from './dashboard-helpers.js';

const TONE_COLORS = { red: 'var(--color-red)', gold: 'var(--color-gold)' };

function kpiTile(tile) {
  return element(
    tile.href ? 'a' : 'div',
    {
      className: 'stat-tile',
      attributes: tile.href ? { href: tile.href } : {},
    },
    [
      element('span', { className: 'stat-label', text: tile.label }),
      element('span', {
        className: 'stat-value',
        text: tile.text,
        style: {
          'font-size': tile.text.length > 9 ? '17px' : '',
          ...(tile.isAlert ? { color: TONE_COLORS[tile.tone] } : {}),
        },
      }),
    ]
  );
}

function chartCard(chart) {
  return element('section', { className: 'card dashboard-chart' }, [
    element('h2', { className: 'card-section-title', text: chart.title }),
    barList({
      rows: chart.rows,
      format: FORMATS[chart.format] ?? FORMATS.count,
      ariaLabel: chart.title,
      emptyText: 'ยังไม่มีข้อมูลในช่วงนี้',
    }),
  ]);
}

/** ลิงก์ของหน้านี้ · ตัวอย่าง: ('qc', '7d') → '#/dashboard/qc/7d' */
export function dashboardHref(department, rangeKey, custom) {
  if (rangeKey === 'custom' && custom?.start && custom?.end)
    return `#/dashboard/${department}/custom/${custom.start}/${custom.end}`;
  return `#/dashboard/${department}/${rangeKey}`;
}

/**
 * หน้าแรก: ตำแหน่งที่มี Dashboard ฝ่าย = Dashboard (วันนี้) + งานของฉันอยู่ข้าง ๆ (แท็บเล็ต) / ต่อท้าย (มือถือ)
 * ตำแหน่งที่ไม่มี (ผู้ช่วยทั่วไป) = หน้างานของฉันแบบเดิม
 */
export function renderHomePage(container, params, context) {
  const { profile } = context.sessionStore.getState();
  if (!dashboardsFor(profile.positionCode).length && roleMenuAllows(profile, '/tasks'))
    return renderMyTasksPage(container, params, context);
  return renderDashboardPage(container, {}, context, { isHome: true });
}

export async function renderDashboardPage(container, params, context, { isHome = false } = {}) {
  const { profile } = context.sessionStore.getState();
  const departments = dashboardsFor(profile.positionCode);
  const showTasks = roleMenuAllows(profile, '/tasks');
  const showDepartmentControls = roleMenuAllows(profile, '/dashboard');
  if (!departments.length) {
    container.append(
      subHeader({ title: 'Dashboard', backHref: '#/' }),
      pageBody([emptyState('ตำแหน่งนี้ยังไม่มี Dashboard ฝ่าย')])
    );
    return;
  }
  const department = departments.includes(params.department) ? params.department : departments[0];
  const rangeKey = RANGE_OPTIONS.some((option) => option.key === params.range)
    ? params.range
    : 'today';
  const range = dateRangeFor(rangeKey, thaiTodayKey(), { start: params.start, end: params.end });
  const definition = DEPARTMENTS[department];
  const periodLabel = rangeLabel(range);
  const message = createMessage();

  // แท็บฝ่าย (ผู้บริหาร/ผู้จัดการ)
  const departmentPicker = element(
    'select',
    { attributes: { 'aria-label': 'ฝ่าย' } },
    departments.map((key) =>
      element('option', {
        text: DEPARTMENTS[key].title,
        attributes: { value: key },
      })
    )
  );
  departmentPicker.value = department;
  departmentPicker.addEventListener('change', () => {
    window.location.hash = dashboardHref(departmentPicker.value, rangeKey, range);
  });

  // ช่วงวันที่
  const startInput = element('input', { attributes: { type: 'date', 'aria-label': 'ตั้งแต่' } });
  const endInput = element('input', { attributes: { type: 'date', 'aria-label': 'ถึง' } });
  startInput.value = range.start;
  endInput.value = range.end;
  const customRow = element('div', { className: 'dashboard-custom-range' }, [
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'ตั้งแต่' }),
      startInput,
    ]),
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'ถึง' }),
      endInput,
    ]),
  ]);
  customRow.hidden = rangeKey !== 'custom';
  const applyCustom = () => {
    if (startInput.value && endInput.value)
      window.location.hash = dashboardHref(department, 'custom', {
        start: startInput.value,
        end: endInput.value,
      });
  };
  startInput.addEventListener('change', applyCustom);
  endInput.addEventListener('change', applyCustom);
  const rangeChips = element(
    'div',
    { className: 'chip-choices' },
    RANGE_OPTIONS.map((option) =>
      element('button', {
        className: 'chip-choice',
        text: option.label,
        attributes: { type: 'button', 'aria-pressed': String(option.key === rangeKey) },
        on: {
          click: () => {
            if (option.key === 'custom') {
              customRow.hidden = false;
              startInput.focus();
              return;
            }
            window.location.hash = dashboardHref(department, option.key);
          },
        },
      })
    )
  );

  const statGrid = element('div', { className: 'stat-grid' });
  const chartArea = element('div', { className: 'dashboard-charts' });
  const taskList = element('div', { className: 'list' });
  const taskCount = element('div', { className: 'section-heading-meta', text: 'กำลังโหลด...' });
  const excelButton = element('button', {
    className: 'button is-compact',
    text: 'Excel',
    attributes: { type: 'button' },
  });
  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์ A4',
    attributes: { type: 'button' },
    on: { click: () => window.print() },
  });

  const actions = [
    ['สร้างใบเสนอราคา / PI', '#/quotations/new', 'quotations'],
    ['สร้างใบสั่งผลิต', '#/production-orders/new', 'production_orders'],
    ['สร้างใบขอซื้อ', '#/purchasing/requests/new', 'purchase_requests'],
  ].filter(
    ([, href, permission]) =>
      roleMenuAllows(profile, href.slice(1), 'add') &&
      canWrite(profile.realPositionCode ?? profile.positionCode, permission)
  );

  const header = isHome
    ? element('header', { className: 'workspace-home-header' }, [
        element('div', {}, [
          element('h1', { text: 'หน้าหลัก' }),
          element('p', { className: 'muted', text: profile.fullName }),
        ]),
        showTasks
          ? element('a', {
              className: 'button',
              text: 'เปิดงานของฉัน',
              attributes: { href: '#/tasks' },
            })
          : null,
      ])
    : subHeader({ title: definition.title, eyebrow: 'แดชบอร์ด', backHref: '#/' });

  const quickActions =
    isHome && actions.length
      ? element('section', { className: 'workspace-quick no-print' }, [
          element('h2', { text: 'เริ่มงาน' }),
          element(
            'div',
            { className: 'workspace-quick-links' },
            actions.map(([label, href]) =>
              element('a', { className: 'button', text: label, attributes: { href } })
            )
          ),
        ])
      : null;

  container.append(
    header,
    pageBody([
      quickActions,
      element(
        'section',
        {
          className: 'card dashboard-controls no-print',
          attributes: { 'aria-label': 'ตัวกรองแดชบอร์ด' },
        },
        [
          element('div', { className: 'dashboard-toolbar' }, [
            showDepartmentControls && departments.length > 1
              ? element('label', { className: 'field dashboard-department' }, [
                  element('span', { className: 'field-label', text: 'ฝ่าย' }),
                  departmentPicker,
                ])
              : element('strong', { text: definition.title }),
            element('div', { className: 'dashboard-dates' }, [
              element('span', { className: 'muted', text: periodLabel }),
              showDepartmentControls ? rangeChips : null,
            ]),
            element('div', { className: 'dashboard-export' }, [excelButton, printButton]),
          ]),
          showDepartmentControls ? customRow : null,
        ]
      ),
      element('div', { className: 'print-only', text: `${definition.title} · ${periodLabel}` }),
      message.element,
      element(
        'div',
        {
          className: showTasks
            ? 'home-board dashboard-print'
            : 'home-board dashboard-print without-task-queue',
        },
        [
          element('section', { className: 'home-overview' }, [
            element('h2', { className: 'workspace-section-title', text: 'ตัวเลขสำคัญ' }),
            statGrid,
          ]),
          showTasks
            ? element('section', { className: 'card home-queue' }, [
                element('div', { className: 'section-heading' }, [
                  element('h2', {
                    className: 'card-section-title',
                    text: isHome ? 'งานของฉัน' : 'งานค้าง',
                  }),
                  taskCount,
                ]),
                taskList,
              ])
            : null,
          element('section', { className: 'home-charts' }, [
            element('h2', { className: 'workspace-section-title', text: 'รายงานตามช่วงวันที่' }),
            chartArea,
          ]),
        ]
      ),
    ])
  );

  const [dashboardResult, taskResult] = await Promise.all([
    context.dataService.rpc('department_dashboard', {
      department,
      period_start: range.start,
      period_end: range.end,
    }),
    showTasks
      ? loadMyTasks(context, taskPositionFor(department, profile.positionCode)).catch((error) => ({
          tasks: [],
          errorMessage: error.message,
        }))
      : { tasks: [] },
  ]);
  if (!dashboardResult.ok) message.showError(dashboardResult.errorMessage);
  const tiles = kpiTiles(department, dashboardResult.data);
  const charts = chartBlocks(department, dashboardResult.data);
  const tasks = taskResult.tasks ?? [];
  replaceChildren(statGrid, tiles.map(kpiTile));
  replaceChildren(chartArea, charts.map(chartCard));
  taskCount.textContent = `${tasks.length} รายการ`;
  // ปุ่มบนการ์ด (เช่น อนุมัติคำขอเลื่อน) → ทำแล้ววาดหน้าใหม่
  const handleAction = createTaskActionHandler(context, () => {
    container.replaceChildren();
    renderDashboardPage(container, params, context, { isHome });
  });
  replaceChildren(taskList, [
    taskResult.errorMessage ? emptyState(taskResult.errorMessage) : null,
    ...(tasks.length === 0 && !taskResult.errorMessage
      ? [emptyState(isHome ? 'ไม่มีงานค้างวันนี้' : 'ไม่มีงานค้าง')]
      : tasks.map((task) => renderTaskCard(task, handleAction))),
  ]);

  excelButton.addEventListener('click', async () => {
    setBusy(excelButton, true, 'กำลังสร้าง…');
    try {
      const chartImages = [];
      for (const chart of charts.filter((item) => item.rows.length)) {
        chartImages.push(
          await chartPng({
            title: chart.title,
            rows: chart.rows,
            format: FORMATS[chart.format] ?? FORMATS.count,
          })
        );
      }
      downloadBytes(
        `Dashboard-${department}-${range.start}-${range.end}.xlsx`,
        buildDashboardWorkbook({
          title: definition.title,
          periodLabel,
          viewerName: profile.fullName,
          tiles,
          charts,
          tasks,
          chartImages,
        })
      );
    } catch (error) {
      message.showError(`สร้างไฟล์ไม่สำเร็จ: ${error.message}`);
    }
    setBusy(excelButton, false);
  });
}
