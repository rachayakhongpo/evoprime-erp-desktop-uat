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
    const result = await dataService.rpc('people_assessment_summary', {
      report_month: `${month.value}-01`,
    });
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
      )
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
