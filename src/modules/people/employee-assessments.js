import { showSaveConfirmation } from '../../shared/ui/save-confirmation.js';
import { currentAssessmentMonth } from './assessment-report.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { listAllRows } from '../../shared/ui/list-pagination.js';

import {
  commonCriteria,
  roleCriteria,
  collaborationCriteria,
  openQuestions,
  handoffQuestions,
} from './assessment-360-questions.js';

const textField = (label, input) =>
  element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    input,
  ]);

const noteInput = () => element('textarea', { attributes: { rows: '2', maxlength: '2000' } });

const option = (value, text) => element('option', { text, attributes: { value } });

function assessmentCriterion([key, title, description, context]) {
  const radios = [1, 2, 3, 4, 5, 'N/A'].map((score) =>
    element('input', {
      attributes: {
        type: 'radio',
        name: key,
        value: String(score),
        'aria-label': String(score),
      },
    })
  );
  const row = element('div', { className: 'assessment-criterion' }, [
    element('div', { className: 'assessment-criterion-copy' }, [
      element('strong', { text: title, attributes: { id: `assessment-${key}` } }),
      element('span', { className: 'muted', text: description }),
      context ? element('small', { text: context }) : null,
    ]),
    element(
      'div',
      {
        className: 'assessment-scale',
        attributes: { role: 'radiogroup', 'aria-labelledby': `assessment-${key}` },
      },
      radios.map((radio) => element('label', {}, [radio, element('span', { text: radio.value })]))
    ),
  ]);
  const example = noteInput();
  const suggestion = noteInput();
  const notes = element('details', {}, [
    element('summary', { text: 'เพิ่มหลักฐานหรือข้อเสนอแนะ' }),
    textField('หลักฐาน / ตัวอย่างเหตุการณ์', example),
    textField(key.startsWith('peer_') ? 'ผลกระทบต่องาน' : 'ข้อเสนอแนะ', suggestion),
  ]);
  return {
    key,
    radios,
    row: element('div', { className: 'assessment-360-item' }, [row, notes]),
    example,
    suggestion,
  };
}

export async function renderEmployeeAssessments(
  container,
  { kind },
  { dataService, sessionStore }
) {
  const profile = sessionStore.getState().profile;
  const self = kind !== 'peer';
  const month = `${currentAssessmentMonth()}-01`;
  const subjectFilter = self ? ['subject_id', 'eq', profile.id] : ['subject_id', 'neq', profile.id];
  const periodFilter = ['period_start', 'eq', month];
  const [staff, history, legacy, checklists] = await Promise.all([
    self
      ? { ok: true, data: [] }
      : listAllRows(dataService, 'profiles', {
          select: 'id,full_name,nickname,position_code',
          filters: [
            ['is_active', 'eq', true],
            ['position_code', 'not.in', '(developer,executive)'],
            ['id', 'neq', profile.id],
          ],
          order: [
            ['full_name', true],
            ['id', true],
          ],
        }),
    listAllRows(dataService, 'employee_assessment_responses', {
      filters: [periodFilter, subjectFilter],
      order: [['subject_id', true]],
    }),
    listAllRows(dataService, 'employee_assessments', {
      select: 'subject_id',
      filters: [periodFilter, subjectFilter],
      order: [['subject_id', true]],
    }),
    self
      ? dataService.list('employee_self_checklists', {
          select: 'reviewer_id',
          filters: [periodFilter],
          limit: 1,
        })
      : { ok: true, data: [] },
  ]);
  const header = subHeader({
    title: self ? 'ประเมินตนเอง' : 'ประเมินเพื่อนร่วมงาน',
    eyebrow: 'People Management',
    backHref: '#/',
    search: false,
  });
  if (
    ![staff, history, legacy, checklists].every(({ ok }) => ok) ||
    (!self && !staff.data.length)
  ) {
    container.append(
      header,
      pageBody([
        emptyState(
          staff.errorMessage ??
            history.errorMessage ??
            legacy.errorMessage ??
            checklists.errorMessage ??
            'ไม่มีบัญชีพนักงานให้ประเมิน'
        ),
      ])
    );
    return;
  }
  const submitted = new Set([...legacy.data, ...history.data].map(({ subject_id }) => subject_id));
  if (checklists.data.length) submitted.add(profile.id);
  const person = element('select', { attributes: { required: !self } }, [
    option('', 'เลือกเพื่อนร่วมงาน'),
    ...staff.data.map(({ id, full_name, nickname }) => {
      const name = nickname?.trim() ? `${full_name} (${nickname.trim()})` : full_name;
      return option(id, submitted.has(id) ? `${name} · ประเมินแล้ว` : name);
    }),
  ]);
  const criteriaPanel = element('div', { className: 'form' });
  const openFields = (self ? openQuestions : [...openQuestions, ...handoffQuestions]).map(
    ([key, title, question]) => ({
      key,
      input: noteInput(),
      title,
      question,
    })
  );
  let controls = [];
  const oldNote = element('p', { className: 'muted', attributes: { hidden: true } });
  const status = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกแบบประเมิน',
    attributes: { type: 'submit' },
  });
  const target = () => (self ? profile.id : person.value);
  const records = new Map(history.data.map((row) => [row.subject_id, row]));
  const fields = () => [
    ...controls.flatMap(({ radios, example, suggestion }) => [...radios, example, suggestion]),
    ...openFields.map(({ input }) => input),
  ];
  const completedText = self
    ? 'คุณดำเนินการประเมินตนเองเรียบร้อยแล้ว'
    : 'คุณดำเนินการประเมินเพื่อนร่วมงานเรียบร้อยแล้ว';
  function updateLockedState() {
    const locked = submitted.has(target());
    fields().forEach((input) => {
      input.disabled = locked;
    });
    save.disabled = locked;
    if (locked) status.showInfo(completedText);
  }
  function loadAnswers() {
    const record = records.get(target());
    const position = self
      ? (profile.realPositionCode ?? profile.positionCode)
      : staff.data.find((row) => row.id === target())?.position_code;
    const questions = [
      ...commonCriteria,
      ...(roleCriteria[position] ?? []),
      ...(self ? [] : collaborationCriteria),
    ];
    const sections = new Map();
    controls = questions.map((criterion) => {
      const control = assessmentCriterion(criterion);
      const group = criterion[1];
      if (!sections.has(group)) sections.set(group, []);
      sections.get(group).push(control.row);
      const savedScore = record?.criteria[control.key];
      for (const radio of control.radios) {
        radio.checked =
          savedScore !== undefined &&
          (savedScore === null ? radio.value === 'N/A' : radio.value === String(savedScore));
      }
      control.example.value = record?.details_360?.[control.key + '_example'] ?? '';
      control.suggestion.value = record?.details_360?.[control.key + '_suggestion'] ?? '';
      return control;
    });
    criteriaPanel.replaceChildren(
      ...[...sections].map(([group, rows], index) =>
        element('details', { className: 'card', attributes: { open: index === 0 } }, [
          element('summary', { text: `${group} (${rows.length} ข้อ)` }),
          ...rows,
        ])
      )
    );
    for (const { key, input } of openFields) input.value = record?.details_360?.[key] ?? '';
    oldNote.hidden = !record || !!record.details_360;
    oldNote.textContent = oldNote.hidden
      ? ''
      : ['ส่งแบบประเมินด้วยแบบฟอร์มเดิมแล้ว', record.strengths, record.support_needed]
          .filter(Boolean)
          .join(' — ');
    status.clear();
    updateLockedState();
  }
  person.addEventListener('change', loadAnswers);

  const form = element(
    'form',
    { className: 'card form employee-assessment-form assessment-form-v2' },
    [
      element('p', {
        className: 'card-subtitle',
        text: `รอบเดือน ${new Intl.DateTimeFormat('th-TH', { month: 'long', year: 'numeric', timeZone: 'Asia/Bangkok' }).format(new Date())}`,
      }),
      self
        ? element('strong', { text: profile.fullName })
        : element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'ผู้รับการประเมิน' }),
            person,
          ]),
      element('fieldset', { className: 'assessment-criteria' }, [
        element('legend', { text: 'เกณฑ์ประเมิน' }),
        element('p', {
          className: 'muted',
          text: 'ประเมินจากพฤติกรรมที่สังเกตได้ในช่วง 3–6 เดือนที่ผ่านมา เลือก N/A เมื่อไม่มีข้อมูลเพียงพอ คะแนน N/A ไม่นำมาคำนวณ',
        }),
        element('p', {
          className: 'muted',
          text: '5 ทำได้ดีสม่ำเสมอ · 4 เกินความคาดหวังในหลายครั้ง · 3 ตามความคาดหวัง · 2 พบปัญหาเป็นบางครั้ง · 1 มีปัญหาชัดเจนหรือเกิดซ้ำ',
        }),
        criteriaPanel,
      ]),
      element('fieldset', { className: 'assessment-questions' }, [
        element('legend', { text: 'คำถามปลายเปิด' }),
        ...openFields.map(({ title, question, input }) =>
          textField(title === question ? question : `${title} — ${question}`, input)
        ),
      ]),
      oldNote,
      status.element,
      element('div', { className: 'assessment-save' }, [save]),
    ]
  );

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (save.disabled || submitted.has(target()) || !form.reportValidity()) return;
    const subject = target();
    const missing = controls.find(({ radios }) => !radios.some((radio) => radio.checked));
    if (missing) {
      missing.row.closest('details').open = true;
      missing.radios[0].focus();
      return status.showError('กรุณาเลือกคะแนนหรือ N/A ให้ครบทุกข้อ');
    }
    const criteria = Object.fromEntries(
      controls.map(({ key, radios }) => {
        const selected = radios.find((radio) => radio.checked).value;
        return [key, selected === 'N/A' ? null : Number(selected)];
      })
    );
    const notes = Object.fromEntries(
      [
        ...openFields.map(({ key, input }) => [key, input.value.trim()]),
        ...controls.flatMap(({ key, example, suggestion }) => [
          [key + '_example', example.value.trim()],
          [key + '_suggestion', suggestion.value.trim()],
        ]),
      ].filter(([, value]) => value)
    );
    const response = { criteria, details_360: notes };
    const inputs = [person, ...fields()];
    inputs.forEach((input) => {
      input.disabled = true;
    });
    status.clear();
    setBusy(save, true);
    try {
      const result = await dataService.rpc('save_employee_assessment_360', {
        target_employee: subject,
        answers: criteria,
        notes,
      });
      if (!result.ok) {
        if (result.errorMessage === 'ส่งแบบประเมินสำหรับรอบเดือนนี้แล้ว') {
          submitted.add(subject);
        } else {
          return status.showError(result.errorMessage);
        }
      }
      submitted.add(subject);
      if (result.ok) records.set(subject, response);
      if (!self && !person.selectedOptions[0].textContent.endsWith(' · ประเมินแล้ว')) {
        person.selectedOptions[0].textContent += ' · ประเมินแล้ว';
      }
      if (container.isConnected) {
        if (self)
          showSaveConfirmation(
            container,
            completedText,
            () => {
              window.location.hash = '#/';
            },
            { compact: true }
          );
        else
          showSaveConfirmation(
            container,
            'บันทึกแบบประเมินเรียบร้อยแล้ว',
            () => {
              person.value = '';
              loadAnswers();
              person.focus();
            },
            { compact: true }
          );
      }
    } finally {
      inputs.forEach((input) => {
        input.disabled = false;
      });
      setBusy(save, false);
      updateLockedState();
    }
  });
  loadAnswers();
  container.append(header, pageBody([form]));
}
