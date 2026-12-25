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

function openAnswers(row) {
  return element('details', {}, [
    element('summary', { text: `ดูคำตอบต้นฉบับ · ${row.comments.length} แบบประเมิน` }),
    ...row.comments.map((note) =>
      element('div', { className: 'assessment-results' }, [
        element('strong', { text: note.self ? 'ประเมินตนเอง' : 'จากเพื่อนร่วมงาน' }),
        ...[
          ['สิ่งที่ทำได้ดี', note.strengths],
          [note.self ? 'ปัญหาและสิ่งที่ต้องการให้ช่วย' : 'สิ่งที่ควรปรับปรุง', note.improvement],
          ['ความคิดเห็นจากแบบประเมินเดิม', note.legacy],
        ]
          .filter(([, value]) => value)
          .map(([label, value]) => element('p', { text: `${label} — ${value}` })),
      ])
    ),
  ]);
}

function aiSummaryCards(rows) {
  const entries = rows
    .filter((row) => row.comments?.length)
    .map((row) => {
      const result = element(
        'div',
        { className: 'assessment-ai-result', attributes: { 'aria-live': 'polite' } },
        [element('p', { className: 'muted', text: 'รอสรุปคำตอบ…' })]
      );
      const card = element('article', { className: 'card assessment-ai-card' }, [
        element('h3', { text: row.employee_name }),
        result,
        openAnswers(row),
      ]);
      return { row, result, card };
    });
  const panel = element('section', { className: 'assessment-results assessment-comments' }, [
    element('h2', { text: 'AI สรุปคำตอบปลายเปิด' }),
    element('p', {
      className: 'muted',
      text: 'สรุปจากคำตอบในรอบที่เลือก เปิดคำตอบต้นฉบับเพื่อตรวจสอบรายละเอียดได้',
    }),
    entries.length
      ? element(
          'div',
          { className: 'assessment-ai-grid' },
          entries.map(({ card }) => card)
        )
      : emptyState('ยังไม่มีคำตอบปลายเปิดในรอบนี้'),
  ]);
  return { panel, entries };
}

function showSummary(container, summary) {
  container.replaceChildren(
    element(
      'dl',
      {},
      [
        ['จุดแข็ง', summary.strengths],
        ['สิ่งที่ควรพัฒนา', summary.development],
        ['สิ่งที่ต้องการการสนับสนุน', summary.support],
      ].flatMap(([label, value]) => [
        element('dt', { text: label }),
        element('dd', { text: value }),
      ])
    )
  );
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
  const summaries = new Map();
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
    const ai = details.ok ? aiSummaryCards(details.data) : null;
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
        ? [ai.panel, employeeResults(details.data)]
        : [emptyState(details.errorMessage ?? 'โหลดคะแนนรายบุคคลไม่สำเร็จ')])
    );
    if (!ai) return;
    const current = () => sequence === request && content.isConnected;
    async function summarize({ row, result }) {
      const key = JSON.stringify([params.report_month, row.employee_id, row.comments]);
      if (summaries.has(key)) {
        showSummary(result, summaries.get(key));
        return;
      }
      result.replaceChildren(element('p', { className: 'muted', text: 'กำลังสรุปคำตอบ…' }));
      const outcome = await dataService.invokeFunction('summarize-assessment', {
        ...params,
        employee_id: row.employee_id,
      });
      if (!current()) return;
      if (outcome.ok && outcome.data?.summary) {
        summaries.set(key, outcome.data.summary);
        showSummary(result, outcome.data.summary);
        return;
      }
      result.replaceChildren(
        element('p', { text: outcome.errorMessage ?? 'สรุปจาก AI ไม่สำเร็จ' }),
        element('button', {
          className: 'button is-compact',
          text: 'ลองสรุปอีกครั้ง',
          attributes: { type: 'button' },
          on: { click: () => void summarize({ row, result }) },
        })
      );
    }
    for (const entry of ai.entries) {
      if (!current()) break;
      await summarize(entry);
    }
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
