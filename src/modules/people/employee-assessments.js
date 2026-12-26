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

const requiredMark = () =>
  element('span', {
    className: 'assessment-required',
    text: '*',
    attributes: { hidden: true, 'aria-label': 'ยังกรอกไม่ครบ' },
  });

const noteInput = () => element('textarea', { attributes: { rows: '2', maxlength: '2000' } });

const option = (value, text) => element('option', { text, attributes: { value } });

function assessmentCriterion([key, , description, context]) {
  const mark = requiredMark();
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
      element('strong', { attributes: { id: `assessment-${key}` } }, [description, mark]),
      context ? element('small', { text: context }) : null,
    ]),
    element(
      'div',
      {
        className: 'assessment-scale',
        attributes: {
          role: 'radiogroup',
          'aria-labelledby': `assessment-${key}`,
          'aria-required': 'true',
        },
      },
      radios.map((radio) => element('label', {}, [radio, element('span', { text: radio.value })]))
    ),
  ]);
  return { key, radios, mark, row: element('div', { className: 'assessment-360-item' }, [row]) };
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
      mark: requiredMark(),
      title,
      question,
    })
  );
  let controls = [];
  let sectionMarks = [];
  let showMissing = false;
  const openMark = requiredMark();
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
    ...controls.flatMap(({ radios }) => radios),
    ...sectionMarks.map(({ note }) => note),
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
  function markIncomplete() {
    const mark = (indicator, invalid) => {
      indicator.hidden = !showMissing || !invalid;
    };
    for (const control of controls)
      mark(control.mark, !control.radios.some((radio) => radio.checked));
    for (const section of sectionMarks)
      mark(
        section.mark,
        section.controls.some((control) => !control.mark.hidden)
      );
    for (const field of openFields) {
      const invalid = !field.input.value.trim();
      mark(field.mark, invalid);
      field.input.setAttribute('aria-invalid', String(showMissing && invalid));
    }
    mark(
      openMark,
      openFields.some((field) => !field.mark.hidden)
    );
  }
  function openSection(section) {
    for (const other of criteriaPanel.children) other.open = other === section;
  }

  function loadAnswers() {
    showMissing = false;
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
      sections.get(group).push(control);
      const savedScore = record?.criteria[control.key];
      for (const radio of control.radios) {
        radio.checked =
          savedScore !== undefined &&
          (savedScore === null ? radio.value === 'N/A' : radio.value === String(savedScore));
      }
      return control;
    });
    sectionMarks = [...sections].map(([group, controls]) => {
      const key = 'section_' + controls[0].key;
      const note = noteInput();
      note.value = record?.details_360?.[key] ?? '';
      const olderNotes = controls.flatMap(({ key }, index) =>
        [
          ['_example', 'หลักฐาน'],
          ['_suggestion', key.startsWith('peer_') ? 'ผลกระทบ' : 'ข้อเสนอแนะ'],
        ].flatMap(([suffix, label]) => {
          const value = record?.details_360?.[key + suffix];
          return value
            ? [element('p', { text: `ข้อย่อย ${index + 1} · ${label} — ${value}` })]
            : [];
        })
      );
      return { group, controls, mark: requiredMark(), key, note, olderNotes };
    });
    criteriaPanel.replaceChildren(
      ...sectionMarks.map(({ group, controls, mark, note, olderNotes }, index) => {
        const summary = element('summary', {}, [`${group} (${controls.length} ข้อ)`, mark]);
        const section = element(
          'details',
          { className: 'card', attributes: { open: index === 0 } },
          [
            summary,
            ...controls.map(({ row }) => row),
            textField('หลักฐานและข้อเสนอแนะสำหรับหมวดนี้ (ถ้ามี)', note),
            ...olderNotes,
          ]
        );
        summary.addEventListener('click', (event) => {
          event.preventDefault();
          if (section.open) {
            section.open = false;
            return;
          }
          openSection(section);
          requestAnimationFrame(() => {
            if (section.isConnected && section.open) {
              summary.scrollIntoView?.({ block: 'start', inline: 'nearest', behavior: 'instant' });
            }
          });
        });
        return section;
      })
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
    markIncomplete();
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
        element('legend', {}, ['คำถามปลายเปิด', openMark]),
        element('p', {
          className: 'muted',
          text: 'ตอบทุกข้อ หากไม่มีความคิดเห็น ให้พิมพ์ N/A หรือ ไม่มี',
        }),
        ...openFields.map(({ title, question, input, mark }) => {
          input.setAttribute('aria-required', 'true');
          return element('label', { className: 'field' }, [
            element('span', { className: 'field-label' }, [
              title === question ? question : `${title} — ${question}`,
              mark,
            ]),
            input,
          ]);
        }),
      ]),
      oldNote,
      status.element,
      element('div', { className: 'assessment-save' }, [save]),
    ]
  );

  form.addEventListener('input', () => {
    if (showMissing) markIncomplete();
  });

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (save.disabled || submitted.has(target()) || !form.reportValidity()) return;
    showMissing = true;
    markIncomplete();
    const subject = target();
    const missing = controls.find(({ radios }) => !radios.some((radio) => radio.checked));
    if (missing) {
      openSection(missing.row.closest('details'));
      missing.radios[0].focus();
      return status.showError('กรุณาเลือกคะแนนหรือ N/A ให้ครบทุกข้อ');
    }
    const blankAnswer = openFields.find(({ input }) => !input.value.trim());
    if (blankAnswer) {
      blankAnswer.input.focus();
      return status.showError(
        'กรุณาตอบคำถามปลายเปิดทุกข้อ หากไม่มีความคิดเห็นให้พิมพ์ N/A หรือ ไม่มี'
      );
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
        ...sectionMarks.map(({ key, note }) => [key, note.value.trim()]),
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
