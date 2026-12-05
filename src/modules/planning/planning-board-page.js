/**
 * ตารางงานรวม 3/7/15 วัน — ตาม mockup 03-planning-board
 * route: #/planning (ช่องที่ 2 ของเมนูล่าง)
 * ลำดับบนหน้า: หัว (ย้อนกลับ · ชื่อ · ปุ่ม "เผยแพร่แผน → ไลน์") → ตัวเลือก 3/7/15 วัน → คำอธิบายสี
 *              → แต่ละวัน: หัววัน + จำนวนกิจกรรม → การ์ด (ขอบซ้ายสีตามชนิด · คิวชนสีแดง + ปุ่ม "ย้าย")
 * ตารางที่ใช้: v_master_schedule, v_room_schedule_conflicts, v_material_arrivals
 * กติกาสำคัญ:
 *  - วางแผน/ผู้บริหารแตะการ์ดเพื่อแก้/ย้ายได้ · ตำแหน่งอื่นดูอย่างเดียว (Blueprint 4.3 วางแผนเป็นเจ้าของวันที่)
 *  - "เผยแพร่แผน → ไลน์" ตอนนี้เป็นจุดเรียกเตรียมไว้ ส่งจริงเฟส 4
 *  - การ์ด "ของเข้า" จากนัดของเข้า (v_material_arrivals) สีเขียวเข้ม แตะแล้วไปหน้า PO (เลื่อนนัดที่นั่น)
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import {
  CONFLICT_COLOR,
  PLAN_ACTIVITY_STATUSES,
  PLAN_ACTIVITY_TYPES,
} from '../../shared/constants/plan-activity-types.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiDayHeading, formatThaiTime } from '../../shared/utils/thai-format.js';
import { listThaiDateKeys, planningRange } from '../../shared/utils/thai-time.js';
import {
  describeConflictPair,
  groupScheduleByDay,
  PLANNING_RANGE_OPTIONS,
} from './planning-board-helpers.js';

// สีการ์ดของเข้า (ต่างจาก เบิก/ชั่ง ที่เป็นสีฟ้าอมเขียวอ่อนกว่า)
const ARRIVAL_COLOR = 'var(--color-teal-dark)';

const LEGEND = [
  { label: 'เบิก/ชั่ง', color: 'var(--color-teal)' },
  { label: 'ผสม/บรรจุ', color: 'var(--color-purple)' },
  { label: 'แพ็ค/ส่ง', color: 'var(--color-gold)' },
  { label: 'ของเข้า', color: ARRIVAL_COLOR },
  { label: 'คิวชน', color: CONFLICT_COLOR },
];

export async function renderPlanningBoardPage(container, _params, context) {
  const position = context.sessionStore.getState().profile.positionCode;
  const writable = canWrite(position, 'plan_activities');
  let dayCount = PLANNING_RANGE_OPTIONS[0];

  const publishButton = writable
    ? element('button', {
        className: 'button is-accent is-compact',
        text: 'เผยแพร่แผน → ไลน์',
        attributes: { type: 'button' },
      })
    : null;
  const rangeButtons = PLANNING_RANGE_OPTIONS.map((days) =>
    element('button', { text: `${days} วัน`, attributes: { type: 'button' } })
  );
  const daysElement = element('div', { className: 'list', style: { gap: '14px' } }, [
    emptyState('กำลังโหลด...'),
  ]);

  container.append(
    subHeader({
      title: 'ตารางงานรวม',
      backHref: '#/',
      actions: [publishButton],
      below: [
        element('div', { className: 'segmented' }, rangeButtons),
        element(
          'div',
          {
            style: {
              display: 'flex',
              gap: '10px',
              'flex-wrap': 'wrap',
              'font-size': '11px',
              color: 'var(--color-text-secondary)',
            },
          },
          LEGEND.map((item) =>
            element('span', { style: { display: 'flex', 'align-items': 'center', gap: '4px' } }, [
              element('span', {
                style: {
                  width: '10px',
                  height: '10px',
                  'border-radius': '3px',
                  background: item.color,
                },
              }),
              item.label,
            ])
          )
        ),
      ],
    }),
    pageBody([
      daysElement,
      element(
        'a',
        { className: 'card menu-link', attributes: { href: '#/planning/reservations' } },
        [
          element('span', {
            className: 'list-item-title',
            text: 'แผนจองสาร (วางแผนใช้สารหลายรอบ) →',
          }),
        ]
      ),
    ])
  );

  const load = async () => {
    rangeButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(PLANNING_RANGE_OPTIONS[index] === dayCount))
    );
    const range = planningRange(dayCount);
    const rangeFilters = [
      ['planned_start', 'lt', range.end.toISOString()],
      ['planned_end', 'gt', range.start.toISOString()],
    ];
    const [activities, conflicts, arrivals] = await Promise.all([
      context.dataService.list('v_master_schedule', {
        filters: rangeFilters,
        order: [['planned_start', true]],
      }),
      context.dataService.list('v_room_schedule_conflicts', {
        filters: [
          ['first_start', 'lt', range.end.toISOString()],
          ['second_end', 'gt', range.start.toISOString()],
        ],
      }),
      context.dataService.list('v_material_arrivals', {
        filters: [
          ['status', 'eq', 'scheduled'],
          ['expected_at', 'gte', range.start.toISOString()],
          ['expected_at', 'lt', range.end.toISOString()],
        ],
        order: [['expected_at', true]],
      }),
    ]);
    if (!activities.ok) return replaceChildren(daysElement, [emptyState(activities.errorMessage)]);
    const days = groupScheduleByDay(
      listThaiDateKeys(range),
      activities.data,
      conflicts.data ?? [],
      arrivals.data ?? []
    );
    replaceChildren(
      daysElement,
      days.map((day) => renderDay(day, writable))
    );
  };

  rangeButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      dayCount = PLANNING_RANGE_OPTIONS[index];
      load();
    })
  );
  publishButton?.addEventListener('click', async () => {
    setBusy(publishButton, true, 'กำลังส่ง...');
    const { queued } = await notifyEvent('plan_published', {
      link: '#/planning',
      message: `แผน ${dayCount} วัน`,
    });
    setBusy(publishButton, false);
    window.alert(
      queued
        ? 'เผยแพร่แล้ว — ส่งแจ้งเข้ากลุ่ม LINE ตามที่ตั้งค่าไว้'
        : 'เผยแพร่แล้ว — ไม่ได้ส่ง LINE (ปิดเหตุการณ์นี้ไว้ หรือส่งไปแล้ววันนี้)'
    );
  });
  await load();
}

function renderDay(day, writable) {
  const activityCount = day.items.filter((item) => item.kind === 'activity').length;
  return element('section', { className: 'list' }, [
    element('div', { className: 'section-heading' }, [
      element('h2', {
        className: 'section-heading-title',
        text: formatThaiDayHeading(`${day.dateKey}T12:00:00+07:00`),
      }),
      element('span', { className: 'muted', text: `${activityCount} กิจกรรม` }),
    ]),
    ...(day.items.length === 0
      ? [element('div', { className: 'muted', text: 'ไม่มีกิจกรรม' })]
      : day.items.map((item) =>
          item.kind === 'conflict'
            ? renderConflictCard(item.row, writable)
            : item.kind === 'arrival'
              ? renderArrivalCard(item.row)
              : renderActivityCard(item.row, writable)
        )),
  ]);
}

function renderActivityCard(activity, writable) {
  const type = PLAN_ACTIVITY_TYPES[activity.activity_type];
  const status = PLAN_ACTIVITY_STATUSES[activity.status];
  return element(
    'a',
    {
      className: 'card is-accent',
      style: { '--card-accent': type.color },
      attributes: {
        href: writable
          ? `#/planning/activities/${activity.id}`
          : `#/production-orders/${activity.production_order_id}`,
      },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: [
              type.label,
              activity.room_code ? `ห้อง ${activity.room_code}` : null,
              activity.sku_name,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
          element('span', {
            className: 'list-item-meta',
            text: `${activity.production_order_number} · ${formatThaiTime(activity.planned_start)}-${formatThaiTime(activity.planned_end)}`,
          }),
        ]),
        activity.status === 'planned' ? null : statusChip(status.label, status.tone),
      ]),
    ]
  );
}

function renderConflictCard(conflict, writable) {
  return element(
    'div',
    { className: 'card is-accent', style: { '--card-accent': CONFLICT_COLOR } },
    [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: `คิวชน · ห้อง ${conflict.room_code} · 2 งานซ้อน`,
            style: { color: CONFLICT_COLOR },
          }),
          element('span', {
            className: 'list-item-meta',
            text: describeConflictPair(conflict, formatThaiTime),
          }),
        ]),
        writable
          ? element('a', {
              className: 'button is-danger is-compact',
              text: 'ย้าย',
              attributes: { href: `#/planning/activities/${conflict.second_activity_id}` },
            })
          : null,
      ]),
    ]
  );
}

/** การ์ดของเข้า ตัวอย่าง: "ของเข้า · M-0001, M-0002" · "PO-2569-0001 · บริษัท สารดี · นัด 10:00" */
function renderArrivalCard(arrival) {
  return element(
    'a',
    {
      className: 'card is-accent',
      style: { '--card-accent': ARRIVAL_COLOR },
      attributes: { href: `#/purchasing/orders/${arrival.purchase_order_id}` },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: `ของเข้า · ${arrival.material_codes ?? ''}`,
            style: { color: ARRIVAL_COLOR },
          }),
          element('span', {
            className: 'list-item-meta',
            text: [
              arrival.purchase_order_number,
              arrival.supplier_name,
              arrival.expected_time ? `นัด ${formatThaiTime(arrival.expected_at)}` : 'นัดทั้งวัน',
              arrival.notes,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
        ]),
        statusChip('ของเข้า', 'teal'),
      ]),
    ]
  );
}
