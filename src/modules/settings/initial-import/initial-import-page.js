/**
 * นำเข้าข้อมูลตั้งต้นจาก Excel (ผู้บริหารเท่านั้น) — แม่แบบ v2 · migration ชุด 23 · กติกา docs/import/README.md
 * route: #/settings/import
 * ขั้นตอน (3-5 แตะ): ดาวน์โหลดแม่แบบ v2 → กรอก → เลือกไฟล์ (ระบบตรวจทันที บอกชีต+แถวที่ผิด) → "นำเข้า" → (ส่งอีเมลเชิญผู้ใช้งาน)
 * กติกาสำคัญ:
 *  - ตรวจ = ฐานข้อมูลลองทำจริงทั้งไฟล์ตามลำดับ README แล้วถอยกลับ (ผลตรวจตรงกับตอนนำเข้าจริง)
 *  - มีแถวผิดแม้ 1 แถว = ปุ่มนำเข้าปิด · นำเข้าไฟล์เดิมซ้ำไม่สร้างซ้ำ · แถวตัวอย่างสีม่วงข้ามให้
 *  - นำเข้าจริง: เก็บไฟล์ต้นฉบับใน Storage (bucket initial-imports · restricted/ · ผู้บริหารเท่านั้น) ก่อน แล้วจึงบันทึก
 *  - ยอดสต็อกยกมา → ใบรับเข้าไม่มี PO "ยกยอดตั้งต้น" → ผู้บริหารอนุมัติ → QC · FG ยกมา → Lot FG ตามสถานะ
 *  - ผู้ใช้งาน: ไม่สร้าง login ตรง — ส่งอีเมลเชิญทีละคนผ่าน Edge Function invite-employee
 */
import templateUrl from '../../../../docs/import/ERP2-import-template-v2.xlsx?url';
import { element, emptyState } from '../../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../../shared/ui/page-header.js';
import { POSITION_NAMES_TH } from '../../../shared/constants/positions.js';
import { formatThaiDateTime } from '../../../shared/utils/thai-format.js';
import { readXlsx } from '../../../shared/utils/xlsx-reader.js';
import {
  ACTION_LABELS,
  errorLines,
  parseImportWorkbook,
  sheetLabel,
  sourceFilePath,
  summaryRows,
  TEMPLATE_FILE_NAME,
  validateUsers,
} from './import-template.js';

const XLSX_TYPE = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

function summaryTable(rows) {
  const keys = ['create', 'update', 'skip', 'error'];
  return element('div', { style: { 'overflow-x': 'auto' } }, [
    element('table', { className: 'a4-table' }, [
      element('thead', {}, [
        element('tr', {}, [
          element('th', { text: 'ชีต' }),
          ...keys.map((key) => element('th', { className: 'num', text: ACTION_LABELS[key] })),
        ]),
      ]),
      element(
        'tbody',
        {},
        rows.map((row) =>
          element('tr', {}, [
            element('td', { text: row.label }),
            ...keys.map((key) =>
              element('td', {
                className: 'num',
                text: String(row[key]),
                style:
                  key === 'error' && row.error
                    ? { color: 'var(--color-red)', 'font-weight': '700' }
                    : {},
              })
            ),
          ])
        )
      ),
    ]),
  ]);
}

/** การ์ดส่งอีเมลเชิญผู้ใช้งาน (หลังนำเข้า) — ทีละคน ผลต่อคน */
function inviteCard(context, invites) {
  const list = element('div', { className: 'list' });
  const button = element('button', {
    className: 'button is-primary',
    text: `ส่งอีเมลเชิญผู้ใช้งาน ${invites.length} คน`,
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!window.confirm(`ส่งอีเมลตั้งรหัสผ่านให้ ${invites.length} คน?`)) return;
    setBusy(button, true, 'กำลังส่ง…');
    list.replaceChildren();
    for (const invite of invites) {
      const result = await context.dataService.invokeFunction('invite-employee', {
        full_name: invite.full_name,
        nickname: invite.nickname,
        email: invite.email,
        position_code: invite.position_code,
      });
      list.append(
        element('div', {
          style: {
            'font-size': '13px',
            color: result.ok && !result.data?.warning ? '' : 'var(--color-red)',
          },
          text: `${invite.full_name} (${POSITION_NAMES_TH[invite.position_code]}) · ${invite.email}: ${
            result.ok ? (result.data?.warning ?? 'ส่งแล้ว') : result.errorMessage
          }`,
        })
      );
    }
    button.textContent = 'ส่งเชิญแล้ว';
    button.disabled = true;
  });
  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ผู้ใช้งาน' }),
    element('div', {
      className: 'muted',
      text: 'ระบบไม่สร้างรหัสผ่านเอง — แต่ละคนได้อีเมลลิงก์ตั้งรหัสผ่าน (คนที่มีบัญชีแล้วระบบแจ้งให้ทราบ)',
    }),
    button,
    list,
  ]);
}

export async function renderInitialImportPage(container, _params, context) {
  const { dataService } = context;
  const message = createMessage();
  const result = element('div', { className: 'list' });
  let checked = null; // { payload, invites, file }

  const templateLink = element('a', {
    className: 'button',
    text: `⬇ ดาวน์โหลดแม่แบบ (${TEMPLATE_FILE_NAME})`,
    attributes: { href: templateUrl, download: TEMPLATE_FILE_NAME },
  });
  const fileInput = element('input', {
    attributes: {
      type: 'file',
      accept: `.xlsx,${XLSX_TYPE}`,
      'aria-label': 'เลือกไฟล์ Excel ที่กรอกแล้ว',
    },
  });
  const importButton = element('button', {
    className: 'button is-primary',
    text: 'นำเข้า',
    attributes: { type: 'button' },
  });
  importButton.disabled = true;

  const showResult = (data, { committed, userErrors = [], skippedExamples = [], invites = [] }) => {
    const rows = summaryRows(data.summary);
    const errors = [...errorLines(data.results), ...errorLines(userErrors)];
    result.replaceChildren(
      ...[
        element('section', { className: 'card' }, [
          element('h2', {
            className: 'card-section-title',
            text: committed
              ? 'นำเข้าแล้ว'
              : errors.length
                ? `พบ ${errors.length} แถวที่ต้องแก้`
                : 'ตรวจผ่าน พร้อมนำเข้า',
          }),
          rows.length ? summaryTable(rows) : emptyState('ไม่มีรายการ'),
          invites.length && !committed
            ? element('div', {
                className: 'muted',
                text: `ผู้ใช้งาน ${invites.length} คน — ส่งอีเมลเชิญได้หลังนำเข้า`,
              })
            : null,
          skippedExamples.length
            ? element('div', {
                className: 'muted',
                text: `ข้ามแถวตัวอย่างของแม่แบบ: ${skippedExamples.join(' · ')}`,
              })
            : null,
          committed && data.non_po_receipt_number
            ? element('div', {
                className: 'muted',
                text: `ยอดสต็อกยกมา: ใบรับเข้า ${data.non_po_receipt_number} "ยกยอดตั้งต้น" อยู่ในกักกัน QC — รอผู้บริหารอนุมัติ แล้ว QC ตรวจปล่อย`,
              })
            : null,
          committed && (data.summary?.boms?.create || data.summary?.boms?.update)
            ? element('div', {
                className: 'muted',
                text: 'BOM นำเข้าเป็น "ร่าง" — R&D เปิดใช้ที่ ตั้งค่า → SKU → BOM',
              })
            : null,
        ]),
        errors.length
          ? element('section', { className: 'card' }, [
              element('h2', {
                className: 'card-section-title',
                text: 'แถวที่ต้องแก้ (แก้ในไฟล์แล้วเลือกไฟล์ใหม่)',
              }),
              ...errors.map((line) =>
                element('div', {
                  style: { 'font-size': '13px', color: 'var(--color-red)' },
                  text: line,
                })
              ),
            ])
          : null,
        committed && invites.length ? inviteCard(context, invites) : null,
      ].filter(Boolean)
    );
  };

  fileInput.addEventListener('change', async () => {
    const file = fileInput.files?.[0];
    checked = null;
    importButton.disabled = true;
    result.replaceChildren();
    message.clear();
    if (!file) return;
    let parsed;
    try {
      parsed = parseImportWorkbook(readXlsx(new Uint8Array(await file.arrayBuffer())));
    } catch (error) {
      return message.showError(error.message);
    }
    if (parsed.problems.length) return message.showError(parsed.problems.join(' · '));
    const { invites, errors: userErrors } = validateUsers(parsed.users);
    message.showInfo(
      `กำลังตรวจ ${Object.entries(parsed.rowCounts)
        .map(([key, count]) => `${sheetLabel(key)} ${count} แถว`)
        .join(' · ')}…`
    );
    const response = await dataService.rpc('import_initial_data', {
      payload: parsed.payload,
      dry_run: true,
      file_name: file.name,
      device: navigator.userAgent,
    });
    if (!response.ok) return message.showError(response.errorMessage);
    message.clear();
    showResult(response.data, {
      committed: false,
      userErrors,
      skippedExamples: parsed.skippedExamples,
      invites,
    });
    if (response.data.error_count === 0 && userErrors.length === 0) {
      checked = { payload: parsed.payload, invites, file };
      importButton.disabled = false;
    }
  });

  importButton.addEventListener('click', async () => {
    if (!checked) return;
    if (!window.confirm('นำเข้าข้อมูลตามที่ตรวจแล้ว?')) return;
    setBusy(importButton, true, 'กำลังเก็บไฟล์ต้นฉบับ…');
    // เก็บไฟล์ต้นฉบับก่อน (ผู้บริหารเท่านั้นเปิดได้) — ไม่สำเร็จ = ไม่นำเข้า
    const path = sourceFilePath();
    const upload = await dataService.uploadFile('initial-imports', path, checked.file, XLSX_TYPE);
    if (!upload.ok) {
      setBusy(importButton, false);
      return message.showError(`เก็บไฟล์ต้นฉบับไม่สำเร็จ: ${upload.errorMessage}`);
    }
    importButton.textContent = 'กำลังนำเข้า…';
    const response = await dataService.rpc('import_initial_data', {
      payload: checked.payload,
      dry_run: false,
      file_name: checked.file.name,
      device: navigator.userAgent,
      source_file_path: path,
    });
    setBusy(importButton, false);
    if (!response.ok) return message.showError(response.errorMessage);
    if (!response.data.committed) {
      showResult(response.data, { committed: false });
      return message.showError('ข้อมูลเปลี่ยนระหว่างนั้น มีแถวที่ต้องแก้ — ไม่ได้บันทึก');
    }
    importButton.disabled = true;
    showResult(response.data, { committed: true, invites: checked.invites });
    checked = null;
    message.showSuccess('นำเข้าเรียบร้อย');
    loadHistory();
  });

  const history = element('div', { className: 'list' });
  async function loadHistory() {
    const response = await dataService.list('initial_data_imports', {
      order: [['created_at', false]],
      limit: 10,
    });
    history.replaceChildren(
      ...((response.data ?? []).length
        ? response.data.map((row) =>
            element('div', {
              className: 'card-row',
              style: { 'font-size': '13px' },
              text: `${formatThaiDateTime(new Date(row.created_at))} · ${row.file_name ?? '-'} · ${summaryRows(
                row.summary
              )
                .map((item) => `${item.label} +${item.create}/${item.update}`)
                .join(' · ')}`,
            })
          )
        : [element('div', { className: 'muted', text: 'ยังไม่เคยนำเข้า' })])
    );
  }

  container.append(
    subHeader({
      title: 'นำเข้าข้อมูลตั้งต้น (Excel)',
      eyebrow: 'ผู้บริหาร',
      backHref: '#/settings',
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', {
          className: 'muted',
          text: 'แม่แบบ v2: วัตถุดิบ · Supplier · ลูกค้า · สินค้า (SKU) · สูตร BOM · ยอดสต็อกยกมา · FG ยกมา · ห้องผลิต · ห้องคลัง · ผู้ใช้งาน — กรอกเฉพาะชีตที่ต้องการ · ช่องว่าง = คงค่าเดิม · นำเข้าไฟล์เดิมซ้ำได้ไม่สร้างซ้ำ',
        }),
        templateLink,
      ]),
      element('section', { className: 'card' }, [
        element('label', { className: 'field' }, [
          element('span', {
            className: 'field-label',
            text: 'เลือกไฟล์ที่กรอกแล้ว (ระบบตรวจทันที)',
          }),
          fileInput,
        ]),
        message.element,
        importButton,
      ]),
      result,
      element('h2', { className: 'section-heading-title', text: 'ประวัติการนำเข้า' }),
      history,
    ])
  );
  loadHistory();
}
