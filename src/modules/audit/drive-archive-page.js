/**
 * เก็บถาวรใน Google Drive (ผู้บริหารเท่านั้น) — คำตอบ PR #27: "เก็บทั้งหมด" · "ไม่แชร์"
 * route: #/settings/drive-archive
 * ทำอะไร: แสดงสถานะไฟล์รายเดือนใน Gmail บริษัท › "ERP Evoprime – เก็บถาวร"
 *   reports/ รายงาน · bom-formulas/ สูตร/BOM ทุกเวอร์ชัน · backup/ สำรองข้อมูลทั้งระบบ · attachments/ รูป/ไฟล์แนบ · audit-log/
 *   ปุ่ม "เก็บถาวรตอนนี้" (เดือนที่แล้ว หรือเลือกเดือนย้อนหลัง) → Edge Function drive-sync (action monthly)
 * กติกาสำคัญ: ปกติระบบทำเองทุกวัน 03:15 (cron) · โฟลเดอร์นี้ห้ามแชร์ (มีชื่อสารจริง/% สูตร/ข้อมูลการเงิน)
 */
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiDateTime } from '../../shared/utils/thai-format.js';

export const ARCHIVE_KINDS = Object.freeze([
  {
    kind: 'reports',
    label: 'รายงานรายเดือน (ผลิต ของเสีย ส่งตรงเวลา สต็อก ใช้สารจริง QC Dashboard)',
  },
  { kind: 'bom_formulas', label: 'สูตร/BOM ทุกเวอร์ชัน (ชื่อสารจริง + % สูตร)' },
  { kind: 'backup', label: 'สำรองข้อมูลทั้งระบบ (1 ชีตต่อตาราง)' },
]);

/**
 * จัดกลุ่มสถานะต่อเดือน · ตัวอย่าง: [{period_month:'2026-11-01', kind:'backup', drive_file_id:'x'}]
 *   → [{ month:'2026-11', items:[{kind:'reports', state:'missing'}, …, {kind:'backup', state:'done'}] }]
 */
export function groupArchiveFiles(rows) {
  const months = [...new Set(rows.map((row) => String(row.period_month).slice(0, 7)))]
    .sort()
    .reverse();
  return months.map((month) => ({
    month,
    items: ARCHIVE_KINDS.map(({ kind, label }) => {
      const row = rows.find(
        (item) => String(item.period_month).slice(0, 7) === month && item.kind === kind
      );
      return {
        kind,
        label,
        row: row ?? null,
        state: row?.drive_file_id ? 'done' : row?.error ? 'failed' : 'missing',
      };
    }),
  }));
}

const STATE_CHIPS = {
  done: ['อยู่ใน Drive แล้ว', 'teal'],
  failed: ['ไม่สำเร็จ', 'red'],
  missing: ['ยังไม่ทำ', 'gold'],
};

/** สรุปผลการกดเก็บถาวร · ตัวอย่าง: { month:'2026-11', backup:'อัปโหลด …', attachments_uploaded: 3 } → ข้อความไทย */
export function describeMonthlyResult(data) {
  const lines = ARCHIVE_KINDS.map(
    ({ kind, label }) => `${label.split(' (')[0]}: ${data?.[kind] ?? '-'}`
  );
  lines.push(
    `ไฟล์แนบ: ขึ้น ${data?.attachments_uploaded ?? 0} · ไม่สำเร็จ ${data?.attachments_failed ?? 0}${data?.attachments_more ? ' · ยังมีต่อ (ระบบทำต่อพรุ่งนี้ หรือกดอีกครั้ง)' : ''}`
  );
  return `เดือน ${data?.month ?? '-'} — ${lines.join(' · ')}`;
}

export async function renderDriveArchivePage(container, _params, context) {
  const { dataService } = context;
  const [fileResult, attachmentResult, settingResult] = await Promise.all([
    dataService.list('drive_archive_files', { order: [['period_month', false]], limit: 120 }),
    dataService.list('v_drive_archive_attachment_summary', {
      order: [['month', false]],
      limit: 24,
    }),
    dataService.list('system_settings', { limit: 1 }),
  ]);
  const message = createMessage();
  const folderUrl = settingResult.data?.[0]?.drive_archive_folder_url ?? null;
  const monthInput = element('input', {
    attributes: { type: 'month', 'aria-label': 'เดือนย้อนหลัง' },
  });
  const runButton = element('button', {
    className: 'button is-primary',
    text: 'เก็บถาวรตอนนี้',
    attributes: { type: 'button' },
  });
  runButton.addEventListener('click', async () => {
    setBusy(runButton, true, 'กำลังเก็บถาวร… (อาจใช้เวลา 1-2 นาที)');
    const result = await dataService.invokeFunction('drive-sync', {
      action: 'monthly',
      ...(monthInput.value ? { period_month: `${monthInput.value}-01` } : {}),
    });
    setBusy(runButton, false);
    if (!result.ok) return message.showError(`เก็บถาวรไม่สำเร็จ: ${result.errorMessage}`);
    message.showSuccess(describeMonthlyResult(result.data));
  });

  const groups = groupArchiveFiles(fileResult.data ?? []);
  container.append(
    subHeader({
      title: 'เก็บถาวร Google Drive',
      eyebrow: 'ผู้บริหาร · ไม่แชร์',
      backHref: '#/settings',
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', {
          className: 'muted',
          text: 'ระบบเก็บถาวรเดือนที่แล้วเองทุกวัน 03:15 (ทำแล้วข้าม · ล้มลองใหม่วันถัดไป) ลง Gmail บริษัท › "ERP Evoprime – เก็บถาวร" — ห้ามแชร์โฟลเดอร์นี้ (มีชื่อสารจริง % สูตร และข้อมูลการเงิน)',
        }),
        folderUrl
          ? element('a', {
              className: 'card-row menu-link',
              text: 'เปิดโฟลเดอร์ "ERP Evoprime – เก็บถาวร" ↗',
              attributes: { href: folderUrl, target: '_blank', rel: 'noopener' },
            })
          : element('div', {
              className: 'muted',
              text: 'ยังไม่ได้สร้างโฟลเดอร์ (สร้างเองตอนเก็บถาวรครั้งแรก)',
            }),
        element('label', { className: 'field' }, [
          element('span', {
            className: 'field-label',
            text: 'เดือนย้อนหลัง (ว่าง = เดือนที่แล้ว)',
          }),
          monthInput,
        ]),
        runButton,
        message.element,
      ]),
      element('h2', { className: 'section-heading-title', text: 'ไฟล์รายเดือน' }),
      fileResult.ok ? null : emptyState(fileResult.errorMessage),
      groups.length
        ? element(
            'div',
            { className: 'list' },
            groups.map((group) =>
              element('section', { className: 'card' }, [
                element('div', { className: 'card-title', text: `เดือน ${group.month}` }),
                ...group.items.map((item) =>
                  element(
                    'div',
                    { className: 'card-row', style: { 'font-size': '13px', gap: '8px' } },
                    [
                      item.row?.drive_file_url
                        ? element('a', {
                            text: item.label,
                            attributes: {
                              href: item.row.drive_file_url,
                              target: '_blank',
                              rel: 'noopener',
                            },
                          })
                        : element('span', { text: item.label }),
                      statusChip(...STATE_CHIPS[item.state]),
                    ]
                  )
                ),
                ...group.items
                  .filter((item) => item.state === 'failed')
                  .map((item) =>
                    element('div', { className: 'muted', text: `สาเหตุ: ${item.row.error}` })
                  ),
              ])
            )
          )
        : emptyState('ยังไม่มีไฟล์รายเดือน (ทำครั้งแรกหลังตั้ง cron หรือกด "เก็บถาวรตอนนี้")'),
      element('h2', { className: 'section-heading-title', text: 'รูป/ไฟล์แนบ (attachments/)' }),
      (attachmentResult.data ?? []).length
        ? element(
            'section',
            { className: 'card' },
            attachmentResult.data.map((row) =>
              element('div', {
                className: 'card-row',
                style: { 'font-size': '13px' },
                text: `${String(row.month).slice(0, 7)} · ขึ้นแล้ว ${formatNumber(row.uploaded_count, 0)} ไฟล์${Number(row.failed_count) ? ` · ไม่สำเร็จ ${formatNumber(row.failed_count, 0)}` : ''}${row.last_uploaded_at ? ` · ล่าสุด ${formatThaiDateTime(new Date(row.last_uploaded_at))}` : ''}`,
              })
            )
          )
        : emptyState('ยังไม่มีไฟล์แนบที่ขึ้น Drive'),
    ])
  );
}
