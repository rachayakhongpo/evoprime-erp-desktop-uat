import {
  commonCriteria,
  collaborationCriteria,
  openQuestions,
  handoffQuestions,
} from './assessment-360-questions.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';

export function currentAssessmentMonth() {
  const parts = new Intl.DateTimeFormat('en-CA', {
    year: 'numeric',
    month: '2-digit',
    timeZone: 'Asia/Bangkok',
  }).formatToParts(new Date());
  return parts
    .filter(({ type }) => ['year', 'month'].includes(type))
    .map(({ value }) => value)
    .join('-');
}

function scoreCell(value) {
  if (value === null || value === undefined) return element('td', { text: '—' });
  const score = Number(value);
  return element('td', {}, [
    element('div', { className: 'assessment-score' }, [
      element('strong', { text: `${score.toLocaleString('th-TH')}%` }),
      element('progress', {
        attributes: { value: String(score), max: '100', 'aria-label': `คะแนน ${score}%` },
      }),
    ]),
  ]);
}

function employeeResults(rows) {
  return element('section', { className: 'card assessment-results' }, [
    element('h2', { text: 'คะแนนรายบุคคล' }),
    element('p', {
      className: 'muted',
      text: 'เปอร์เซ็นต์ = คะแนนเฉลี่ย ÷ คะแนนเต็ม × 100 · แบบติ๊กถูกเดิมแสดงเฉพาะคำตอบที่มี',
    }),
    rows.length
      ? element('div', { className: 'assessment-results-table' }, [
          element('table', { className: 'permission-table' }, [
            element('thead', {}, [
              element(
                'tr',
                {},
                ['พนักงาน', 'ประเมินตนเอง', 'ประเมินจากเพื่อน', 'จำนวนแบบจากเพื่อน'].map((text) =>
                  element('th', { text, attributes: { scope: 'col' } })
                )
              ),
            ]),
            element(
              'tbody',
              {},
              rows.map((row) =>
                element('tr', {}, [
                  element('th', { text: row.employee_name, attributes: { scope: 'row' } }),
                  scoreCell(row.self_pct),
                  scoreCell(row.peer_pct),
                  element('td', { text: Number(row.peer_count).toLocaleString('th-TH') }),
                ])
              )
            ),
          ]),
        ])
      : emptyState('ยังไม่มีพนักงานในรายงาน'),
  ]);
}

const reportQuestionLabels = new Map(
  [...commonCriteria, ...collaborationCriteria, ...openQuestions, ...handoffQuestions].map(
    ([key, title, question]) => [key, key.startsWith('open_') ? title : question]
  )
);

const reportSectionLabels = new Map([
  ...[...commonCriteria, ...collaborationCriteria].map(([key, group]) => ['section_' + key, group]),
  ['section_role_1', 'เฉพาะตำแหน่ง'],
]);

function workbookNotes(details) {
  return Object.entries(details ?? {}).flatMap(([key, value]) => {
    if (!value || key === 'open_1' || key === 'open_2') return [];
    if (reportSectionLabels.has(key))
      return [[`หลักฐานและข้อเสนอแนะ · ${reportSectionLabels.get(key)}`, value]];
    const criterion = key.replace(/_(example|suggestion)$/, '');
    const label =
      reportQuestionLabels.get(criterion) ?? `คำถามเฉพาะตำแหน่งข้อ ${criterion.split('_')[1]}`;
    const prefix = key.endsWith('_example')
      ? 'หลักฐาน · '
      : key.endsWith('_suggestion')
        ? key.startsWith('peer_')
          ? 'ผลกระทบ · '
          : 'ข้อเสนอแนะ · '
        : '';
    return [[prefix + label, value]];
  });
}

function openAnswers(row) {
  return element('details', {}, [
    element('summary', { text: `ดูคำตอบต้นฉบับ · ${row.comments.length} แบบประเมิน` }),
    ...row.comments.map((note) =>
      element('div', { className: 'assessment-results' }, [
        element('strong', { text: note.self ? 'ประเมินตนเอง' : 'จากเพื่อนร่วมงาน' }),
        ...[
          ['สิ่งที่ทำได้ดี', note.strengths],
          [
            note.self && !note.details_360 ? 'ปัญหาและสิ่งที่ต้องการให้ช่วย' : 'สิ่งที่ควรปรับปรุง',
            note.improvement,
          ],
          ['ความคิดเห็นจากแบบประเมินเดิม', note.legacy],
          ...workbookNotes(note.details_360),
        ]
          .filter(([, value]) => value)
          .map(([label, value]) => element('p', { text: `${label} — ${value}` })),
      ])
    ),
  ]);
}

const answerGroups = [
  ['จุดแข็ง', 'strengths', () => true],
  ['สิ่งที่ควรพัฒนา', 'improvement', (note) => !note.self || Boolean(note.details_360)],
  ['ปัญหาและสิ่งที่ต้องการการสนับสนุน', 'improvement', (note) => note.self && !note.details_360],
  ['ความคิดเห็นจากแบบประเมินเดิม', 'legacy', () => true],
];

function summarizeAnswers(comments) {
  return answerGroups.flatMap(([label, field, include]) => {
    const entries = new Map();
    for (const note of comments) {
      const value = typeof note[field] === 'string' ? note[field].trim() : '';
      if (!value || !include(note)) continue;
      const key = value.normalize('NFC').replace(/\s+/g, ' ');
      if (!entries.has(key)) entries.set(key, { value, sources: new Set() });
      entries.get(key).sources.add(note.self ? 'ประเมินตนเอง' : 'เพื่อนร่วมงาน');
    }
    return entries.size ? [[label, [...entries.values()]]] : [];
  });
}

function summaryCard(row, groups) {
  return element('article', { className: 'card assessment-ai-card' }, [
    element('h3', { text: row.employee_name }),
    element(
      'dl',
      { className: 'assessment-ai-result' },
      groups.flatMap(([label, entries]) => [
        element('dt', { text: label }),
        element('dd', {}, [
          element(
            'ul',
            {},
            entries.map(({ value, sources }) =>
              element('li', {}, [
                element('span', { text: value, style: { 'white-space': 'pre-wrap' } }),
                element('small', {
                  className: 'muted',
                  text: ` · ${[...sources].join(' / ')}`,
                }),
              ])
            )
          ),
        ]),
      ])
    ),
    openAnswers(row),
  ]);
}

function summaryPicker(rows) {
  const choices = rows.flatMap((row) => {
    const groups = summarizeAnswers(row.comments ?? []);
    return groups.length ? [{ row, groups }] : [];
  });
  const heading = element('h2', { text: 'สรุปคำตอบปลายเปิดรายคน' });
  if (!choices.length) {
    return element('section', { className: 'assessment-results assessment-comments' }, [
      heading,
      emptyState('ยังไม่มีคำตอบปลายเปิดในรอบนี้'),
    ]);
  }

  const selector = element('select', { attributes: { 'aria-label': 'เลือกพนักงาน' } }, [
    element('option', { text: 'เลือกชื่อพนักงาน', attributes: { value: '' } }),
    ...choices.map(({ row }, index) =>
      element('option', { text: row.employee_name, attributes: { value: String(index) } })
    ),
  ]);
  const result = element('div', { className: 'assessment-results' });
  selector.addEventListener('change', () => {
    if (selector.value === '') return result.replaceChildren();
    const { row, groups } = choices[Number(selector.value)];
    result.replaceChildren(summaryCard(row, groups));
  });
  return element('section', { className: 'assessment-results assessment-comments' }, [
    heading,
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'เลือกพนักงาน' }),
      selector,
    ]),
    result,
  ]);
}

export function renderAssessmentReport(container, _params, { dataService }) {
  const month = element('input', {
    className: 'assessment-month-picker',
    attributes: {
      type: 'month',
      value: currentAssessmentMonth(),
      required: true,
      'aria-label': 'รอบประเมิน',
    },
  });
  const content = element('section', { attributes: { 'aria-live': 'polite' } });
  const metrics = [
    ['active_employees', 'พนักงานที่เปิดใช้งานปัจจุบัน'],
    ['self_submitted', 'พนักงานที่ส่งแบบประเมินตนเอง'],
    ['peer_submitted', 'แบบประเมินเพื่อนร่วมงานที่ส่งแล้ว'],
    ['peer_reviewers', 'พนักงานที่ส่งแบบประเมินเพื่อนร่วมงาน'],
  ];
  let request = 0;
  async function load() {
    const sequence = ++request;
    content.replaceChildren(emptyState('กำลังโหลดสรุปผล…'));
    const params = { report_month: `${month.value}-01` };
    const [result, details] = await Promise.all([
      dataService.rpc('people_assessment_summary', params),
      dataService.rpc('people_assessment_details', params),
    ]);
    if (sequence !== request) return;
    const totals = result.data?.[0];
    if (!result.ok || !totals) {
      content.replaceChildren(emptyState(result.errorMessage ?? 'โหลดสรุปผลไม่สำเร็จ'));
      return;
    }
    content.replaceChildren(
      element(
        'div',
        { className: 'assessment-report-grid' },
        metrics.map(([key, label]) =>
          element('article', { className: 'card assessment-report-metric' }, [
            element('h2', { text: label }),
            element('strong', { text: Number(totals[key]).toLocaleString('th-TH') }),
          ])
        )
      ),
      ...(details.ok
        ? [summaryPicker(details.data), employeeResults(details.data)]
        : [emptyState(details.errorMessage ?? 'โหลดคะแนนรายบุคคลไม่สำเร็จ')])
    );
  }
  const filter = element('form', { className: 'assessment-report-filter' }, [
    month,
    element('button', {
      className: 'button is-primary',
      text: 'แสดงรายงาน',
      attributes: { type: 'submit' },
    }),
  ]);
  filter.addEventListener('submit', (event) => {
    event.preventDefault();
    void load();
  });
  container.append(
    subHeader({
      title: 'สรุปผลการประเมิน',
      eyebrow: 'People Management',
      backHref: '#/',
      search: false,
    }),
    pageBody([filter, content])
  );
  return load();
}
