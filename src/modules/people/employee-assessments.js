import { showSaveConfirmation } from '../../shared/ui/save-confirmation.js';
import { currentAssessmentMonth } from './assessment-report.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { listAllRows } from '../../shared/ui/list-pagination.js';

const selfCriteria = [
  [
    'accuracy',
    'ความแม่นยำและคุณภาพงาน',
    'ทำงานในความรับผิดชอบได้ถูกต้องครบถ้วน ลดข้อผิดพลาดและการทำงานซ้ำในเดือนนี้',
  ],
  [
    'deadline',
    'ความตรงต่อเวลา (Deadline)',
    'ส่งมอบงานเสร็จตามกำหนด ไม่ทำให้งานของแผนกถัดไปหรือรอบส่งลูกค้าสะดุด',
  ],
  [
    'discipline',
    'วินัยและความรับผิดชอบ',
    'ปฏิบัติตามกฎระเบียบของบริษัท/โรงงาน และเข้างาน–เลิกงานตรงเวลา',
  ],
  [
    'confidentiality',
    'การรักษาความลับและเอกสาร',
    'จัดเก็บข้อมูลลูกค้า สูตรสินค้า หรือเอกสารภายในอย่างปลอดภัย ไม่เผยแพร่หรือวางทิ้งไว้',
  ],
  [
    'problem_solving',
    'การแก้ปัญหาและสื่อสาร',
    'เมื่อพบปัญหาหน้างาน แจ้งผู้เกี่ยวข้องได้ทันท่วงที และช่วยหาทางออกร่วมกัน',
  ],
];

const peerCriteria = [
  [
    'clarity',
    'ความชัดเจนของข้อมูล',
    'สื่อสารและส่งต่อข้อมูล เช่น สเปกงาน ไฟล์อาร์ตเวิร์ก ใบเบิก และเอกสาร QC ได้ชัดเจน ครบถ้วน ลดการถามซ้ำ',
  ],
  [
    'handoff',
    'ความตรงต่อเวลาในการส่งต่อ',
    'ส่งมอบงานหรือตอบกลับในส่วนของตนเองทันตามกำหนด ทำให้ทีมไม่ต้องรอ',
  ],
  [
    'cooperation',
    'ความร่วมมือ',
    'เต็มใจช่วยเหลือและร่วมกันแก้ปัญหาเมื่อมีออเดอร์เร่งด่วนหรืองานขัดข้อง',
  ],
  [
    'ownership',
    'ความรับผิดชอบ',
    'รับผิดชอบงานในส่วนของตนเองได้ดี ไม่ปัดความรับผิดชอบให้ผู้อื่นเมื่อเกิดปัญหา',
  ],
  [
    'attitude',
    'ทัศนคติและการสื่อสาร',
    'พูดจาสุภาพ ให้เกียรติ และควบคุมอารมณ์ได้ดีแม้ในสถานการณ์เร่งรีบ',
  ],
];

const option = (value, text) => element('option', { text, attributes: { value } });

function assessmentCriterion([key, title, description]) {
  const radios = [1, 2, 3, 4, 5].map((score) =>
    element('input', {
      attributes: {
        type: 'radio',
        name: key,
        value: String(score),
        required: true,
        'aria-label': String(score),
      },
    })
  );
  const row = element('div', { className: 'assessment-criterion' }, [
    element('div', { className: 'assessment-criterion-copy' }, [
      element('strong', { text: title, attributes: { id: `assessment-${key}` } }),
      element('span', { className: 'muted', text: description }),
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
  return { key, radios, row };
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
          select: 'id,full_name,nickname',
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
  const controls = (self ? selfCriteria : peerCriteria).map((criterion) =>
    assessmentCriterion(criterion)
  );
  const submitted = new Set([...legacy.data, ...history.data].map(({ subject_id }) => subject_id));
  if (checklists.data.length) submitted.add(profile.id);
  const person = element('select', { attributes: { required: !self } }, [
    option('', 'เลือกเพื่อนร่วมงาน'),
    ...staff.data.map(({ id, full_name, nickname }) => {
      const name = nickname?.trim() ? `${full_name} (${nickname.trim()})` : full_name;
      return option(id, submitted.has(id) ? `${name} · ประเมินแล้ว` : name);
    }),
  ]);
  const questions = self
    ? [
        'เดือนนี้มีผลงานหรือเรื่องที่ทำได้ดีเป็นพิเศษอะไรบ้าง?',
        'เดือนนี้พบปัญหาหรือจุดติดขัดอะไรในงาน และอยากให้หัวหน้า/บริษัทช่วยสนับสนุนเรื่องใด?',
      ]
    : [
        'สิ่งที่เพื่อนร่วมงานคนนี้ทำได้ดีมากในเดือนนี้คืออะไร?',
        'สิ่งหนึ่งที่หากปรับปรุงได้ จะช่วยให้การทำงานร่วมกันราบรื่นขึ้นในเดือนหน้าคืออะไร?',
      ];
  const answers = questions.map(() =>
    element('textarea', { attributes: { rows: '3', maxlength: '2000' } })
  );
  const status = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกแบบประเมิน',
    attributes: { type: 'submit' },
  });
  const target = () => (self ? profile.id : person.value);
  const records = new Map(history.data.map((row) => [row.subject_id, row]));
  const fields = [...controls.flatMap(({ radios }) => radios), ...answers];
  const completedText = self
    ? 'คุณดำเนินการประเมินตนเองเรียบร้อยแล้ว'
    : 'คุณดำเนินการประเมินเพื่อนร่วมงานเรียบร้อยแล้ว';
  function updateLockedState() {
    const locked = submitted.has(target());
    fields.forEach((input) => {
      input.disabled = locked;
    });
    save.disabled = locked;
    if (locked) status.showInfo(completedText);
  }
  function loadAnswers() {
    const record = records.get(target());
    for (const { key, radios } of controls) {
      for (const radio of radios) radio.checked = Number(radio.value) === record?.criteria[key];
    }
    answers[0].value = record?.strengths ?? '';
    answers[1].value = record?.support_needed ?? '';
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
          text: 'เลือกหนึ่งคะแนนต่อข้อ ตั้งแต่ 1 (ควรปรับปรุง) ถึง 5 (ดีเยี่ยม)',
        }),
        ...controls.map(({ row }) => row),
      ]),
      element('fieldset', { className: 'assessment-questions' }, [
        element('legend', { text: 'คำถามปลายเปิด' }),
        ...questions.map((text, index) =>
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text }),
            answers[index],
          ])
        ),
      ]),
      status.element,
      element('div', { className: 'assessment-save' }, [save]),
    ]
  );

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (save.disabled || submitted.has(target()) || !form.reportValidity()) return;
    const subject = target();
    const criteria = Object.fromEntries(
      controls.map(({ key, radios }) => [key, Number(radios.find((radio) => radio.checked).value)])
    );
    const response = {
      criteria,
      strengths: answers[0].value.trim(),
      support_needed: answers[1].value.trim(),
    };
    const inputs = [person, ...fields];
    inputs.forEach((input) => {
      input.disabled = true;
    });
    status.clear();
    setBusy(save, true);
    try {
      const result = await dataService.rpc('save_employee_assessment_response', {
        target_employee: subject,
        answers: criteria,
        strengths_note: response.strengths,
        support_note: response.support_needed,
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
