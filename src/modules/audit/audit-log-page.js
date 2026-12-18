/**
 * ประวัติการแก้ไข (audit log) — ผู้บริหารเท่านั้น (เฟส 4 PR #24)
 * route: #/settings/audit
 * ทำอะไร: ใคร ทำอะไร (เพิ่ม/แก้/ลบ) ตารางไหน เมื่อไร บนอุปกรณ์ไหน (User-Agent + IP) · ค่าก่อน → หลัง ทีละช่อง
 *         กรอง: ตาราง · การกระทำ · ผู้ทำ · ช่วงวันที่ · ค้นข้อความ (เลขเอกสาร/ค่าในข้อมูล) · โหลดทีละ 50
 * ตารางที่ใช้: v_audit_log · v_audit_tables · profiles
 * กติกาสำคัญ: audit log แก้/ลบ/ล้างไม่ได้ (ฐานข้อมูลบังคับ แม้ผู้ดูแลระบบ) — หน้านี้อ่านอย่างเดียว
 *  อายุเก็บ (ชุด 19 · คำตอบ PR #24 ข้อ 5): เริ่มต้น 5 ปี ตั้งได้ 3-10 ปี · เก่ากว่านั้นระบบ (Edge Function audit-archive
 *  เดือนละครั้ง) ส่งออกเป็นไฟล์ .jsonl.gz เก็บใน Storage แล้วจึงลบจากตาราง · ผู้บริหารดาวน์โหลดไฟล์เก็บถาวรได้ที่หน้านี้
 */
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { ACTION_LABELS, changedFields, describeActor, describeDevice } from './audit-helpers.js';

const PAGE_SIZE = 50;
const fieldNames = {
  name: 'ชื่อ',
  full_name: 'ชื่อ–นามสกุล',
  document_number: 'เลขเอกสาร',
  contact_code: 'รหัสลูกค้า',
  code: 'รหัส',
  status: 'สถานะ',
  is_active: 'เปิดใช้งาน',
  price_approval_status: 'ผลอนุมัติราคา',
  unit_price: 'ราคาต่อหน่วย',
  quantity: 'จำนวน',
  notes: 'หมายเหตุ',
  email: 'อีเมล',
  phone: 'เบอร์โทร',
  requested_delivery_date: 'กำหนดส่ง',
  valid_until: 'วันยืนราคา',
  payment_terms: 'เงื่อนไขชำระเงิน',
  customer_id: 'รหัสอ้างอิงลูกค้า',
  sku_id: 'รหัสอ้างอิงสินค้า',
};
const readableValue = (value) =>
  ({
    '—': 'ไม่มีข้อมูล',
    true: 'ใช่',
    false: 'ไม่ใช่',
    draft: 'ร่าง',
    sent: 'ส่งแล้ว',
    approved: 'อนุมัติแล้ว',
    confirmed: 'ยืนยันแล้ว',
    pending: 'รอดำเนินการ',
    rejected: 'ไม่อนุมัติ',
    cancelled: 'ยกเลิก',
    open: 'เปิดอยู่',
    completed: 'เสร็จแล้ว',
  })[value] ?? value;

export async function renderAuditLogPage(container, _params, context) {
  const { dataService } = context;
  const [tableResult, profileResult, settingResult, archiveResult] = await Promise.all([
    dataService.list('v_audit_tables', { order: [['table_name', true]] }),
    dataService.list('profiles', {
      select: 'id, full_name, nickname',
      order: [['full_name', true]],
    }),
    dataService.list('system_settings', { limit: 1 }),
    dataService.list('audit_log_archives', { order: [['archive_month', false]], limit: 120 }),
  ]);
  const message = createMessage();
  const option = (value, text) => element('option', { text, attributes: { value } });
  const tableSelect = element('select', { attributes: { 'aria-label': 'ตาราง' } }, [
    option('', 'ทุกตาราง'),
    ...(tableResult.data ?? []).map((row) =>
      option(row.table_name, `${row.table_name} (${row.change_count})`)
    ),
  ]);
  const actionSelect = element('select', { attributes: { 'aria-label': 'การกระทำ' } }, [
    option('', 'ทุกการกระทำ'),
    ...Object.entries(ACTION_LABELS).map(([value, [label]]) => option(value, label)),
  ]);
  const userSelect = element('select', { attributes: { 'aria-label': 'ผู้ทำ' } }, [
    option('', 'ทุกคน'),
    ...(profileResult.data ?? []).map((row) => option(row.id, row.nickname || row.full_name)),
  ]);
  const fromInput = element('input', { attributes: { type: 'date', 'aria-label': 'ตั้งแต่' } });
  const toInput = element('input', { attributes: { type: 'date', 'aria-label': 'ถึง' } });
  const searchInput = element('input', {
    attributes: {
      type: 'search',
      'aria-label': 'ค้นข้อความ',
      placeholder: 'ค้นหา เช่น PO-2026-0003 หรือค่าในข้อมูล',
    },
  });
  const list = element('div', { className: 'activity-list' });
  const moreButton = element('button', {
    className: 'button',
    text: 'โหลดเพิ่ม',
    attributes: { type: 'button' },
  });
  let offset = 0;
  let requestVersion = 0;
  const resultCount = element('p', { className: 'muted', attributes: { role: 'status' } });

  const row = (log) => {
    // ชุด 28: แถว read_only_denials = ผู้พัฒนาระบบกดเขียนแล้วถูกปฏิเสธ
    const [label, tone] =
      log.table_name === 'read_only_denials'
        ? ['ถูกปฏิเสธ (อ่านอย่างเดียว)', 'red']
        : (ACTION_LABELS[log.action] ?? [log.action, 'neutral']);
    const changes = changedFields(log.old_data, log.new_data);
    const actor = describeActor(
      log.changed_by_name,
      log.acting_as_position,
      log.changed_by_position
    );
    return element('details', { className: 'activity-entry' }, [
      element('summary', { className: 'activity-summary' }, [
        element('div', { className: 'activity-cell' }, [
          element('strong', { text: log.document_number ?? log.table_name }),
          log.document_number
            ? element('span', { className: 'muted', text: log.table_name })
            : null,
        ]),
        element('span', { text: actor }),
        element('time', {
          className: 'muted',
          text: formatThaiDateTime(log.changed_at),
          attributes: { datetime: log.changed_at },
        }),
        statusChip(label, tone),
      ]),
      element('div', { className: 'activity-detail audit-detail-panel' }, [
        element('header', { className: 'audit-detail-heading' }, [
          element('strong', { text: 'รายละเอียดการเปลี่ยนแปลง' }),
          element('span', { className: 'muted', text: `${changes.length} ช่องข้อมูล` }),
        ]),
        changes.length
          ? element(
              'ul',
              { className: 'audit-change-list' },
              changes.map(({ field, before, after }) =>
                element('li', { className: 'audit-change-card' }, [
                  element('strong', { text: fieldNames[field] ?? field.replaceAll('_', ' ') }),
                  element('dl', { className: 'audit-change-values' }, [
                    element('div', {}, [
                      element('dt', { text: 'ก่อนแก้' }),
                      element('dd', { text: readableValue(before) }),
                    ]),
                    element('div', {}, [
                      element('dt', { text: 'หลังแก้' }),
                      element('dd', { text: readableValue(after) }),
                    ]),
                  ]),
                ])
              )
            )
          : element('p', { text: 'ไม่มีค่าที่เปลี่ยนแปลงให้แสดง' }),
        element('details', { className: 'audit-technical' }, [
          element('summary', { text: 'ข้อมูลอ้างอิง' }),
          element('p', {
            className: 'muted',
            text: [log.record_id ?? log.record_key, describeDevice(log.device), log.ip_address]
              .filter(Boolean)
              .join(' · '),
          }),
        ]),
      ]),
    ]);
  };

  const currentFilters = () => {
    const filters = [];
    if (tableSelect.value) filters.push(['table_name', 'eq', tableSelect.value]);
    if (actionSelect.value) filters.push(['action', 'eq', actionSelect.value]);
    if (userSelect.value) filters.push(['changed_by', 'eq', userSelect.value]);
    if (fromInput.value) filters.push(['changed_at', 'gte', `${fromInput.value}T00:00:00+07:00`]);
    if (toInput.value) filters.push(['changed_at', 'lte', `${toInput.value}T23:59:59+07:00`]);
    const text = searchInput.value.trim().replace(/[%,()]/g, ' ');
    if (text) filters.push(['search_text', 'ilike', `%${text}%`]);
    return filters;
  };
  const exportButton = element('button', {
    className: 'button is-primary is-compact',
    text: 'ส่งออก CSV',
    attributes: { type: 'button' },
  });
  exportButton.addEventListener('click', async () => {
    const filters = currentFilters();
    const csv = (value) => {
      const text = String(value ?? '');
      const safe = /^[\s]*[=+\-@]/.test(text) || /^[\t\r\n]/.test(text) ? "'" + text : text;
      return '"' + safe.replaceAll('"', '""') + '"';
    };
    const chunks = [
      'เวลาบันทึก,ผู้ดำเนินการ,การกระทำ,ข้อมูล,เลขเอกสาร,รหัสอ้างอิง,ก่อนแก้ไข,หลังแก้ไข,อุปกรณ์,IP',
    ];
    setBusy(exportButton, true, 'กำลังส่งออก…');
    try {
      const limit = 500;
      for (let offset = 0; ; offset += limit) {
        const result = await dataService.list('v_audit_log', {
          filters,
          order: [
            ['changed_at', false],
            ['id', false],
          ],
          limit,
          offset,
        });
        if (!result.ok) return message.showError(result.errorMessage);
        for (const log of result.data) {
          chunks.push(
            [
              log.changed_at,
              log.changed_by_name,
              ACTION_LABELS[log.action]?.[0] ?? log.action,
              log.table_name,
              log.document_number,
              log.record_id ?? log.record_key,
              JSON.stringify(log.old_data ?? ''),
              JSON.stringify(log.new_data ?? ''),
              describeDevice(log.device),
              log.ip_address,
            ]
              .map(csv)
              .join(',')
          );
        }
        if (result.data.length < limit) break;
      }
      const url = URL.createObjectURL(
        new Blob(['\ufeff', chunks.join('\r\n')], { type: 'text/csv;charset=utf-8' })
      );
      element('a', { attributes: { href: url, download: 'audit-log.csv' } }).click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    } finally {
      setBusy(exportButton, false);
    }
  });

  const load = async (append = false) => {
    const version = ++requestVersion;
    message.clear();
    if (!append) offset = 0;
    const filters = currentFilters();
    setBusy(moreButton, true, 'กำลังโหลด…');
    const result = await dataService.list('v_audit_log', {
      filters,
      order: [['changed_at', false]],
      limit: PAGE_SIZE,
      offset,
    });
    if (version !== requestVersion) return;
    setBusy(moreButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    const rows = result.data ?? [];
    if (!append) list.replaceChildren();
    list.append(...rows.map(row));
    if (!append && !rows.length) list.append(emptyState('ไม่พบประวัติตามเงื่อนไข'));
    offset += rows.length;
    resultCount.textContent = `แสดง ${offset} รายการ`;
    moreButton.hidden = rows.length < PAGE_SIZE;
  };
  moreButton.addEventListener('click', () => load(true));
  for (const control of [tableSelect, actionSelect, userSelect, fromInput, toInput])
    control.addEventListener('change', () => load());
  let timer = null;
  searchInput.addEventListener('input', () => {
    clearTimeout(timer);
    timer = setTimeout(() => load(), 400);
  });

  const retentionCard = createRetentionCard({
    dataService,
    message,
    settings: settingResult.data?.[0] ?? null,
    archives: archiveResult.data ?? [],
  });
  const field = (label, control) =>
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: label }),
      control,
    ]);
  container.append(
    subHeader({
      search: searchInput,
      actions: [exportButton],
      title: 'ประวัติการแก้ไข',
      eyebrow: 'Audit Log',
      backHref: '#/settings',
    }),
    pageBody([
      element('section', { className: 'card workspace-filters audit-filters' }, [
        element('div', { className: 'workspace-filter-grid' }, [
          field('ตาราง', tableSelect),
          field('การกระทำ', actionSelect),
          field('ผู้ทำ', userSelect),
          field('ตั้งแต่', fromInput),
          field('ถึง', toInput),
        ]),
      ]),
      message.element,
      element('section', { className: 'card activity-panel audit-panel' }, [
        element('div', { className: 'activity-panel-heading' }, [
          element('h2', { className: 'card-section-title', text: 'รายการเปลี่ยนแปลง' }),
          resultCount,
        ]),
        list,
        element('div', { className: 'activity-panel-footer' }, [moreButton]),
      ]),
      retentionCard,
    ])
  );
  await load();
}

/** อายุเก็บ + ไฟล์เก็บถาวร (ดาวน์โหลด) + เก็บถาวรตอนนี้ */
function createRetentionCard({ dataService, message, settings, archives }) {
  const years = element('input', {
    attributes: {
      type: 'number',
      min: '3',
      max: '10',
      step: '1',
      inputmode: 'numeric',
      'aria-label': 'อายุเก็บ (ปี)',
    },
  });
  years.value = String(settings?.audit_retention_years ?? 5);
  const saveButton = element('button', {
    className: 'button is-compact',
    text: 'บันทึกอายุเก็บ',
    attributes: { type: 'button' },
  });
  saveButton.disabled = !settings;
  saveButton.addEventListener('click', async () => {
    const value = Number(years.value);
    if (!(value >= 3 && value <= 10)) return message.showError('อายุเก็บต้อง 3-10 ปี');
    setBusy(saveButton, true);
    const result = await dataService.update('system_settings', settings.id, {
      audit_retention_years: value,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    message.showSuccess(`ตั้งอายุเก็บ ${value} ปีแล้ว`);
  });
  const archiveButton = element('button', {
    className: 'button is-compact',
    text: 'เก็บถาวรตอนนี้',
    attributes: { type: 'button' },
  });
  archiveButton.addEventListener('click', async () => {
    setBusy(archiveButton, true, 'กำลังเก็บถาวร…');
    const result = await dataService.invokeFunction('audit-archive', {});
    setBusy(archiveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    message.showSuccess(
      result.data.archived.length
        ? `เก็บถาวร ${result.data.archived.map((row) => `${row.month} (${row.rows} แถว)`).join(', ')}`
        : 'ยังไม่มีเดือนที่เก่ากว่าอายุเก็บ'
    );
  });
  // Google Drive (คำตอบ PR #26 ข้อ 5): Gmail บริษัท › "ERP Evoprime – เก็บถาวร" › audit-log (ไม่แชร์ให้สำนักงานบัญชี)
  const driveButton = element('button', {
    className: 'button is-compact',
    text: 'อัปโหลดเข้า Google Drive',
    attributes: { type: 'button' },
  });
  driveButton.addEventListener('click', async () => {
    setBusy(driveButton, true, 'กำลังอัปโหลด…');
    const result = await dataService.invokeFunction('drive-sync', { action: 'archive' });
    setBusy(driveButton, false);
    if (!result.ok) return message.showError(`อัปโหลดไม่สำเร็จ: ${result.errorMessage}`);
    const { uploaded = 0, failed = 0, error } = result.data ?? {};
    if (failed)
      return message.showError(`อัปโหลด ${uploaded} ไฟล์ · ไม่สำเร็จ ${failed} ไฟล์: ${error}`);
    message.showSuccess(
      uploaded
        ? `อัปโหลดเข้า Google Drive ${uploaded} ไฟล์แล้ว`
        : 'ไฟล์เก็บถาวรอยู่ใน Google Drive ครบแล้ว'
    );
  });
  const driveFolderLink = settings?.drive_archive_folder_url
    ? element('a', {
        className: 'card-row menu-link',
        text: 'เปิดโฟลเดอร์ Google Drive "ERP Evoprime – เก็บถาวร" ↗',
        attributes: { href: settings.drive_archive_folder_url, target: '_blank', rel: 'noopener' },
      })
    : null;
  const driveStatus = (row) =>
    row.drive_file_id
      ? ' · อยู่ใน Drive แล้ว'
      : row.drive_error
        ? ' · Drive ไม่สำเร็จ'
        : ' · ยังไม่ขึ้น Drive';
  const files = element('div', { className: 'list' });
  if (archives.length) {
    dataService
      .signedUrls(
        'audit-archives',
        archives.map((row) => row.storage_path)
      )
      .then((signed) => {
        const urlByPath = Object.fromEntries(
          (signed.data ?? []).map((item) => [item.path, item.signedUrl])
        );
        files.replaceChildren(
          ...archives.map((row) =>
            element(urlByPath[row.storage_path] ? 'a' : 'div', {
              className: 'card-row',
              style: { 'font-size': '13px' },
              text: `${String(row.archive_month).slice(0, 7)} · ${row.row_count} แถว${row.purged_at ? ' · ลบจากตารางแล้ว' : ''}${'drive_file_id' in row ? driveStatus(row) : ''} ⬇`,
              attributes: urlByPath[row.storage_path]
                ? {
                    href: urlByPath[row.storage_path],
                    download: `audit-${String(row.archive_month).slice(0, 7)}.jsonl.gz`,
                  }
                : {},
            })
          )
        );
      });
  }
  return element('details', { className: 'card' }, [
    element('summary', { text: 'อายุเก็บ + ไฟล์เก็บถาวร' }),
    element('div', {
      className: 'muted',
      text: 'แนะนำ 5 ปี (พ.ร.บ.การบัญชี 2543 ม.14 และประมวลรัษฎากร ให้เก็บเอกสารบัญชีอย่างน้อย 5 ปี) · เก่ากว่านั้นระบบส่งออกเป็นไฟล์เก็บถาวรเดือนละครั้งแล้วจึงลบจากตาราง (ไม่มีการลบโดยไม่มีไฟล์)',
    }),
    element(
      'div',
      { className: 'card-row', style: { gap: '8px', 'justify-content': 'flex-start' } },
      [years, saveButton, archiveButton, driveButton]
    ),
    element('div', {
      className: 'muted',
      text: 'สำเนาไฟล์เก็บถาวรขึ้น Google Drive ของ Gmail บริษัทอัตโนมัติหลังเก็บถาวร (โฟลเดอร์ "ERP Evoprime – เก็บถาวร" — ห้ามแชร์ให้สำนักงานบัญชี มีข้อมูลลับ)',
    }),
    driveFolderLink,
    archives.length ? files : element('div', { className: 'muted', text: 'ยังไม่มีไฟล์เก็บถาวร' }),
  ]);
}
