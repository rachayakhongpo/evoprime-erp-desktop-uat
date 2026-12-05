/**
 * ปิดเดือนและเตรียมไฟล์ FlowAccount — เฟส 3.5 ชุด C
 * route: #/accounting/close (ผู้บริหาร + บัญชี · ชุด 27: กดปิดเดือนได้เฉพาะหัวหน้าบัญชี/ผู้บริหาร — พนักงานบัญชีดู/ตรวจไฟล์ได้)
 * ทำอะไร: เลือกเดือนที่ผ่านไปแล้ว → ตรวจทุกไฟล์ → กดปิดเดือน
 *   → อัปโหลดไฟล์ทั้งชุดเข้า Storage accounting-exports/FlowAccount/<ปี-เดือน>/ → บันทึกว่าส่งออกแล้ว → ล็อกเดือน
 *   → อัปโหลดเข้า Google Drive ที่แชร์กับสำนักงานบัญชี (Edge Function drive-sync · เฟส 4) → แจ้ง LINE "ไฟล์เดือน X พร้อม"
 *   → ลิงก์ดาวน์โหลด + ลิงก์โฟลเดอร์ Drive · อัปโหลดล้ม = แสดงสาเหตุ + กดอัปโหลดซ้ำได้ (ปิดเดือนยังสำเร็จ)
 * ตารางที่ใช้: v_accounting_periods · accounting_period_files · close_accounting_period() · reopen_accounting_period()
 *              · record_flowaccount_export() (ผู้ติดต่อในชุด)
 * กติกาสำคัญ:
 *  - เดือนที่ปิดแล้ว: แก้/เพิ่มเอกสารเงินที่ลงวันที่ในเดือนนั้นไม่ได้ (ฐานข้อมูลบังคับ) · จ่าย/รับเงินบิลเก่าในเดือนใหม่ได้
 *  - ปลดล็อก: ผู้บริหารเท่านั้น + เหตุผล → ปิดใหม่ได้ไฟล์รอบใหม่ (round-2/)
 *  - ค่าใช้จ่ายรออนุมัติในเดือนนั้นต้องตัดสินให้ครบก่อน
 */
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { copyMonthFilesToDrive } from '../../shared/api/drive-hooks.js';
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { chartPng } from '../../shared/ui/bar-chart.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { downloadBytes } from '../../shared/utils/xlsx-writer.js';
import { contactSnapshot } from './flowaccount-contacts.js';
import { buildMonthPackage, monthFolder } from './month-package.js';
import { monthsBack, previousMonth, thaiMonthLabel } from '../finance/finance-dashboard-helpers.js';

export const ACCOUNTING_BUCKET = 'accounting-exports';
const XLSX_TYPE = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const FILE_LABELS = {
  contacts: 'ผู้ติดต่อใหม่',
  expenses: 'ค่าใช้จ่าย',
  sales: 'รายการขาย',
  cash_report: 'รายงานรับ-จ่าย',
  opening_balance: 'ยอดคงค้าง ณ สิ้นเดือน',
  dashboard: 'Dashboard',
};
const thisMonth = () => new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 7);

export async function renderMonthClosePage(container, { month: requestedMonth }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = (month) => {
    container.replaceChildren();
    renderMonthClosePage(container, { month }, context);
  };
  const [periodResult, fileResult, settingResult] = await Promise.all([
    dataService.list('v_accounting_periods', { order: [['period_month', false]] }),
    dataService.list('accounting_period_files', { order: [['created_at', true]] }),
    dataService.list('accounting_settings', { select: 'drive_root_folder_url', limit: 1 }),
  ]);
  const driveRootUrl = settingResult.data?.[0]?.drive_root_folder_url ?? null;
  if (!periodResult.ok) {
    container.append(
      subHeader({ title: 'ปิดเดือน', backHref: '#/accounting' }),
      pageBody([emptyState(periodResult.errorMessage)])
    );
    return;
  }
  const periods = periodResult.data ?? [];
  const files = fileResult.data ?? [];
  const periodOf = (month) => periods.find((row) => String(row.period_month).slice(0, 7) === month);
  const months = monthsBack(previousMonth(thisMonth()), 12).reverse();
  const selected = months.includes(requestedMonth)
    ? requestedMonth
    : (months.find((month) => periodOf(month)?.status !== 'closed') ?? months[0]);
  const message = createMessage();

  // ---------------- รายการเดือน ----------------
  const monthButtons = months.map((month) => {
    const period = periodOf(month);
    const button = element('button', {
      className: 'chip-choice',
      text: `${thaiMonthLabel(month)} ${period?.status === 'closed' ? '🔒' : period ? '🔓' : ''}`.trim(),
      attributes: { type: 'button', 'aria-pressed': String(month === selected) },
    });
    button.addEventListener('click', () => reload(month));
    return button;
  });

  const period = periodOf(selected);
  const body = element('div', { className: 'list' });

  // ---------------- Google Drive: ลิงก์โฟลเดอร์ · ข้อผิดพลาด · อัปโหลดซ้ำ ----------------
  const driveCard = () => {
    const uploadButton = element('button', {
      className: 'button is-compact',
      text: period.drive_synced_at ? 'อัปโหลด Google Drive อีกครั้ง' : 'อัปโหลด Google Drive',
      attributes: { type: 'button' },
    });
    uploadButton.disabled = !canSeeBilling(position);
    uploadButton.addEventListener('click', async () => {
      setBusy(uploadButton, true, 'กำลังอัปโหลด…');
      const drive = await copyMonthFilesToDrive(dataService, selected);
      setBusy(uploadButton, false);
      if (!drive.ok)
        return message.showError(`อัปโหลด Google Drive ไม่สำเร็จ: ${drive.errorMessage}`);
      await notifyEvent('accounting_month_ready', {
        documentNumber: `FlowAccount ${selected}`,
        link: `#/accounting/close/${selected}`,
        message: `ไฟล์เดือน ${thaiMonthLabel(selected)} อยู่ใน Google Drive แล้ว (${drive.uploaded} ไฟล์)`,
      });
      reload(selected);
    });
    return element('section', { className: 'card' }, [
      element('h2', {
        className: 'card-section-title',
        text: 'Google Drive (แชร์กับสำนักงานบัญชี)',
      }),
      driveRootUrl
        ? element('a', {
            className: 'muted',
            text: 'โฟลเดอร์หลัก "ERP Evoprime – FlowAccount" → (แชร์ให้สำนักงานบัญชีครั้งเดียว ทุกเดือนอยู่ในนี้)',
            attributes: { href: driveRootUrl, target: '_blank', rel: 'noopener' },
          })
        : null,
      period.drive_folder_url
        ? element('a', {
            className: 'callout tone-teal',
            text: `เปิดโฟลเดอร์ใน Google Drive → (อัปโหลด ${formatThaiDateTime(period.drive_synced_at)})`,
            attributes: { href: period.drive_folder_url, target: '_blank', rel: 'noopener' },
          })
        : null,
      period.drive_error
        ? element('div', {
            className: 'callout tone-red',
            text: `อัปโหลดล่าสุดไม่สำเร็จ: ${period.drive_error}`,
          })
        : null,
      !period.drive_folder_url && !period.drive_error
        ? element('div', {
            className: 'muted',
            text: 'ยังไม่ได้อัปโหลด — ตั้งค่าครั้งแรกตาม docs/DEPLOY-GOOGLE-DRIVE.md',
          })
        : null,
      uploadButton,
    ]);
  };

  // ---------------- เดือนที่ปิดแล้ว: ไฟล์ + ปลดล็อก ----------------
  const renderClosed = async () => {
    const round = period.close_count;
    const roundFiles = files.filter(
      (file) => file.accounting_period_id === period.id && file.close_round === round
    );
    const signed = roundFiles.length
      ? await dataService.signedUrls(
          ACCOUNTING_BUCKET,
          roundFiles.map((file) => file.storage_path)
        )
      : { data: [] };
    const urlByPath = Object.fromEntries(
      (signed.data ?? []).map((item) => [item.path, item.signedUrl])
    );
    const reason = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'เหตุผลปลดล็อก',
        placeholder: 'เหตุผลที่ต้องแก้ย้อนหลัง',
      },
    });
    const reopenButton = element('button', {
      className: 'button is-danger',
      text: `ปลดล็อกเดือน ${thaiMonthLabel(selected)}`,
      attributes: { type: 'button' },
    });
    reopenButton.addEventListener('click', async () => {
      if (!reason.value.trim()) return message.showError('ใส่เหตุผลการปลดล็อก');
      setBusy(reopenButton, true);
      const result = await dataService.rpc('reopen_accounting_period', {
        target_month: `${selected}-01`,
        reason: reason.value,
      });
      setBusy(reopenButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload(selected);
    });
    replaceChildren(body, [
      element('section', { className: 'card' }, [
        element('div', { className: 'card-row' }, [
          element('div', {
            className: 'card-title',
            text: `เดือน ${thaiMonthLabel(selected)} ปิดแล้ว`,
          }),
          statusChip('ล็อก', 'teal'),
        ]),
        element('div', {
          className: 'card-subtitle',
          text: `ปิดโดย ${period.closed_by_name ?? '-'} ${formatThaiDateTime(period.closed_at)}${round > 1 ? ` · รอบที่ ${round}` : ''} · โฟลเดอร์ ${monthFolder(selected, round)}`,
        }),
        ...roundFiles.map((file) =>
          element(
            urlByPath[file.storage_path] ? 'a' : 'div',
            {
              className: 'card-row',
              style: { 'font-size': '14px' },
              attributes: urlByPath[file.storage_path]
                ? {
                    href: urlByPath[file.storage_path],
                    download: file.file_name,
                    target: '_blank',
                    rel: 'noopener',
                  }
                : {},
            },
            [
              element('span', {
                text: `${FILE_LABELS[file.file_kind] ?? file.file_kind} · ${file.file_name}`,
              }),
              element('span', { className: 'muted', text: `${file.row_count} แถว ⬇` }),
            ]
          )
        ),
        roundFiles.length ? null : element('div', { className: 'muted', text: 'ไม่พบไฟล์' }),
      ]),
      driveCard(),
      position === 'executive'
        ? element('details', { className: 'card' }, [
            element('summary', { text: 'ปลดล็อกเพื่อแก้ย้อนหลัง (ผู้บริหาร)' }),
            element('div', {
              className: 'muted',
              text: 'หลังแก้เสร็จให้การเงินกดปิดเดือนอีกครั้ง → ได้ไฟล์รอบใหม่ แจ้งสำนักงานบัญชีให้ใช้รอบล่าสุด',
            }),
            reason,
            reopenButton,
          ])
        : element('div', { className: 'muted', text: 'ต้องแก้ย้อนหลัง: ขอผู้บริหารปลดล็อก' }),
    ]);
  };

  // ---------------- เดือนที่ยังไม่ปิด: ตรวจ → ปิด ----------------
  const renderOpen = async () => {
    replaceChildren(body, [
      element('div', { className: 'muted', text: 'กำลังเตรียมไฟล์และตรวจกติกา…' }),
    ]);
    const round = period ? period.close_count + 1 : 1;
    const result = await buildMonthPackage(dataService, selected, chartPng);
    if (result.loadError) return replaceChildren(body, [emptyState(result.loadError)]);
    const blocked = result.errors.length > 0 || result.pendingApprovals > 0;
    const closeButton = element('button', {
      className: 'button is-primary is-large',
      text: `ปิดเดือน ${result.label} และเตรียมไฟล์ FlowAccount`,
      attributes: { type: 'button' },
    });
    // ชุด 27: ปิดเดือน = หัวหน้าบัญชี/ผู้บริหาร (ฐานข้อมูลตรวจซ้ำ) — ปิดปุ่มก่อนอัปโหลดไฟล์
    const closer = canWrite(position, 'month_close');
    closeButton.disabled = blocked || !closer;
    closeButton.addEventListener('click', async () => {
      if (
        !window.confirm(
          `ปิดเดือน ${result.label}? หลังปิดแก้เอกสารเงินของเดือนนี้ไม่ได้จนกว่าผู้บริหารปลดล็อก`
        )
      )
        return;
      setBusy(closeButton, true, 'กำลังอัปโหลด…');
      const folder = monthFolder(selected, round);
      const uploaded = [];
      for (const file of result.files) {
        const path = `${folder}${file.file_name}`;
        const upload = await dataService.uploadFile(
          ACCOUNTING_BUCKET,
          path,
          new Blob([file.bytes], { type: XLSX_TYPE }),
          XLSX_TYPE
        );
        if (!upload.ok) {
          setBusy(closeButton, false);
          return message.showError(`อัปโหลด ${file.file_name} ไม่สำเร็จ: ${upload.errorMessage}`);
        }
        uploaded.push({
          file_kind: file.file_kind,
          file_name: file.file_name,
          storage_path: path,
          row_count: file.row_count,
        });
      }
      const closed = await dataService.rpc('close_accounting_period', {
        target_month: `${selected}-01`,
        files: uploaded,
        expense_ids: result.expenseIds,
        billing_note_ids: result.billingNoteIds,
        device: navigator.userAgent,
      });
      if (!closed.ok) {
        setBusy(closeButton, false);
        return message.showError(closed.errorMessage);
      }
      if (result.freshContacts.length) {
        const contactFile = uploaded.find((file) => file.file_kind === 'contacts');
        const saved = await dataService.rpc('record_flowaccount_export', {
          export_type: 'contacts',
          file_name: contactFile.file_name,
          row_count: result.freshContacts.length,
          contacts: result.freshContacts.map((row) => ({
            contact_kind: row.contact_kind,
            contact_id: row.contact_id,
            contact_code: row.contact_code,
            snapshot: contactSnapshot(row),
          })),
          device: navigator.userAgent,
        });
        if (!saved.ok)
          message.showError(`ปิดเดือนแล้ว แต่บันทึกผู้ติดต่อไม่สำเร็จ: ${saved.errorMessage}`);
      }
      setBusy(closeButton, true, 'กำลังอัปโหลด Google Drive…');
      const drive = await copyMonthFilesToDrive(dataService, selected);
      await notifyEvent('accounting_month_ready', {
        documentNumber: `FlowAccount ${selected}`,
        link: `#/accounting/close/${selected}`,
        message: drive.ok
          ? `ไฟล์เดือน ${result.label} พร้อม (${uploaded.length} ไฟล์) · อยู่ใน Google Drive แล้ว`
          : `ไฟล์เดือน ${result.label} พร้อม (${uploaded.length} ไฟล์) · ดาวน์โหลดในระบบ (Google Drive ยังไม่สำเร็จ)`,
      });
      reload(selected);
    });
    const preview = (file) => {
      const button = element('button', {
        className: 'button is-compact',
        text: 'ดูไฟล์',
        attributes: { type: 'button' },
      });
      button.addEventListener('click', () => downloadBytes(file.file_name, file.bytes));
      return element('div', { className: 'card-row', style: { 'font-size': '14px' } }, [
        element('span', {
          text: `${FILE_LABELS[file.file_kind]} · ${file.file_name} · ${file.row_count} แถว`,
        }),
        button,
      ]);
    };
    replaceChildren(body, [
      period?.status === 'reopened'
        ? element('div', {
            className: 'callout tone-gold',
            text: `ปลดล็อกโดย ${period.reopened_by_name ?? '-'} ${formatThaiDateTime(period.reopened_at)} · เหตุผล: ${period.reopen_reason} — ปิดใหม่จะได้ไฟล์รอบที่ ${round}`,
          })
        : null,
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: `ไฟล์ชุดเดือน ${result.label}` }),
        ...result.files.map(preview),
        element('div', {
          className: 'muted',
          text: 'ค่าใช้จ่าย/รายการขายนับเฉพาะที่ยังไม่เคยส่งออก · ไฟล์ชุดนี้ไม่มีต้นทุน/กำไร/มูลค่าสต็อก (ผู้บริหารส่งออกเองจาก Dashboard/รายงาน)',
        }),
      ]),
      result.pendingApprovals
        ? element('a', {
            className: 'callout tone-red',
            text: `มีค่าใช้จ่ายรออนุมัติ ${result.pendingApprovals} รายการในเดือนนี้ — อนุมัติ/ไม่อนุมัติให้ครบก่อนปิด →`,
            attributes: { href: '#/expenses/tab/pending' },
          })
        : null,
      result.errors.length
        ? element('section', { className: 'card' }, [
            element('div', {
              className: 'callout tone-red',
              text: `แก้ ${result.errors.length} จุดก่อนปิดเดือน (มีแถวผิด FlowAccount ไม่รับทั้งไฟล์)`,
            }),
            ...result.errors.slice(0, 40).map((error) =>
              element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
                element('span', {
                  text: `${error.file}${error.rowNumber ? ` แถว ${error.rowNumber}` : ''} · ${error.reference ?? ''}`,
                }),
                element('span', { className: 'muted', text: error.message }),
              ])
            ),
          ])
        : element('div', {
            className: 'callout tone-teal',
            text: 'ตรวจกติกาทุกไฟล์แล้ว พร้อมปิดเดือน',
          }),
      result.manualSales.length
        ? element('div', {
            className: 'callout tone-gold',
            text: `เอกสารขาย VAT 0% ${result.manualSales.length} ใบ ไม่อยู่ในไฟล์ขาย (แม่แบบไม่มีช่องภาษี) — แจ้งสำนักงานบัญชีคีย์เอง: ${result.manualSales.map((row) => row.reference).join(', ')}`,
          })
        : null,
      closeButton,
      closer
        ? null
        : element('div', {
            className: 'muted',
            text: 'พนักงานบัญชีตรวจไฟล์ได้ · กดปิดเดือนได้เฉพาะหัวหน้าบัญชีหรือผู้บริหาร',
          }),
    ]);
  };

  container.append(
    subHeader({
      title: 'ปิดเดือน',
      eyebrow: 'บัญชีโรงงาน · ไฟล์ FlowAccount รายเดือน',
      backHref: '#/accounting',
      below: [element('div', { className: 'chip-scroll chip-choices' }, monthButtons)],
    }),
    pageBody([body, message.element])
  );
  if (period?.status === 'closed') await renderClosed();
  else await renderOpen();
}
