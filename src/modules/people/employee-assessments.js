import { element, emptyState } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { listAllRows } from '../../shared/ui/list-pagination.js';

export async function renderEmployeeAssessments(
  container,
  { kind },
  { dataService, sessionStore }
) {
  const profile = sessionStore.getState().profile;
  const self = kind !== 'peer';
  const title = self ? 'ประเมินตนเอง' : 'ประเมินเพื่อนร่วมงาน';
  const [staff, history] = await Promise.all([
    self
      ? { ok: true, data: [{ id: profile.id, full_name: profile.fullName }] }
      : listAllRows(dataService, 'profiles', {
          select: 'id,full_name',
          filters: [
            ['is_active', 'eq', true],
            ['position_code', 'neq', 'developer'],
            ['id', 'neq', profile.id],
          ],
          order: [
            ['full_name', true],
            ['id', true],
          ],
        }),
    listAllRows(dataService, 'employee_assessments', {
      order: [
        ['period_start', false],
        ['subject_id', true],
      ],
    }),
  ]);
  const header = subHeader({ title, eyebrow: 'People Management', backHref: '#/', search: false });
  if (
    !staff.ok ||
    !history.ok ||
    !staff.data.length ||
    (profile.realPositionCode === 'developer' && self)
  ) {
    container.append(
      header,
      pageBody([
        emptyState(staff.errorMessage ?? history.errorMessage ?? 'ไม่มีบัญชีพนักงานให้ประเมิน'),
      ])
    );
    return;
  }
  const period = new Intl.DateTimeFormat('en-CA', {
    year: 'numeric',
    month: '2-digit',
    timeZone: 'Asia/Bangkok',
  }).formatToParts(new Date());
  const month = `${period.find(({ type }) => type === 'year').value}-${period.find(({ type }) => type === 'month').value}-01`;
  const field = (label, control) =>
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: label }),
      control,
    ]);
  const option = (value, text) => element('option', { text, attributes: { value } });
  const person = element(
    'select',
    {},
    staff.data.map(({ id, full_name }) => option(id, full_name))
  );
  const fields = [
    ['responsibility', 'ความรับผิดชอบ', 'responsibility_score'],
    ['collaboration', 'การทำงานร่วมกัน', 'collaboration_score'],
    ['work_quality', 'คุณภาพงาน', 'work_quality_score'],
  ].map(([key, text, argument]) => ({
    key,
    text,
    argument,
    control: element('select', { attributes: { required: true } }, [
      option('', 'เลือกคะแนน'),
      ...[1, 2, 3, 4, 5].map((n) => option(String(n), String(n))),
    ]),
  }));
  const comments = element('textarea', { attributes: { rows: '4', maxlength: '2000' } });
  const status = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกแบบประเมิน',
    attributes: { type: 'submit' },
  });
  const selected = () =>
    history.data.find((row) => row.subject_id === person.value && row.period_start === month);
  function updateFields() {
    const record = selected();
    for (const { key, control } of fields) control.value = record ? String(record[key]) : '';
    comments.value = record?.comments ?? '';
    status.clear();
  }
  person.addEventListener('change', updateFields);
  const form = element('form', { className: 'card form employee-assessment-form' }, [
    element('p', {
      className: 'card-subtitle',
      text: `รอบเดือน ${new Intl.DateTimeFormat('th-TH', { month: 'long', year: 'numeric', timeZone: 'Asia/Bangkok' }).format(new Date())}`,
    }),
    self ? element('strong', { text: profile.fullName }) : field('ผู้รับการประเมิน', person),
    element('p', {
      className: 'muted',
      text: 'ให้คะแนน 1–5 โดย 1 คือควรปรับปรุง และ 5 คือดีเยี่ยม',
    }),
    element(
      'div',
      { className: 'field-grid' },
      fields.map(({ text, control }) => field(text, control))
    ),
    field('ความคิดเห็นเพิ่มเติม', comments),
    status.element,
    save,
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const employee = person.value;
    const feedback = comments.value;
    const scores = Object.fromEntries(
      fields.map(({ key, control }) => [key, Number(control.value)])
    );
    const args = Object.fromEntries(fields.map(({ key, argument }) => [argument, scores[key]]));
    status.clear();
    person.disabled = comments.disabled = true;
    for (const { control } of fields) control.disabled = true;
    setBusy(save, true);
    try {
      const result = await dataService.rpc('save_employee_assessment', {
        target_employee: employee,
        ...args,
        feedback,
      });
      if (!result.ok) return status.showError(result.errorMessage);
      const record = selected();
      const changes = { subject_id: employee, period_start: month, ...scores, comments: feedback };
      if (record) Object.assign(record, changes);
      else history.data.push(changes);
      status.showSuccess('บันทึกแบบประเมินแล้ว');
    } finally {
      setBusy(save, false);
      person.disabled = comments.disabled = false;
      for (const { control } of fields) control.disabled = false;
    }
  });
  updateFields();
  container.append(header, pageBody([form]));
}
