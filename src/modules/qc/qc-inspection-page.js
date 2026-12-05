/**
 * ตรวจแยกด้วยฟอร์ม QC ปรับได้ (mockup 05 ส่วนล่าง)
 * route: #/qc/lots/:lotId
 * ตารางที่ใช้: lots, v_qc_queue, qc_form_templates/fields (เวอร์ชันที่ใช้งาน), attachments, qc_inspections/values
 * ลำดับบนหน้า: Lot + รูปตอนรับ → ผ่าน/ไม่ผ่าน → ช่องตามแม่แบบ (ตัวเลข min-max · ตัวเลือก · ข้อความ · ผ่าน/ไม่ผ่าน)
 *              → ช่องที่ QC เพิ่มเองหน้างาน → รูป → หมายเหตุ → บันทึกผล
 * กติกาสำคัญ:
 *  - ค่าตัวเลขนอกเกณฑ์ → กด "ผ่าน" ไม่ได้ (ฐานข้อมูลตรวจซ้ำ) ตัวอย่าง: ความชื้น เกณฑ์ ≤ 6 กรอก 6.4 → ต้องไม่ผ่าน
 *  - ไม่ผ่าน = ต้องมีเหตุผล · Lot ค้างกักกัน · แจ้งผู้จัดการ จัดซื้อ วางแผน (Blueprint 3)
 *  - ผลตรวจอ้างอิงเวอร์ชันแม่แบบที่ใช้ตรวจ (แก้แม่แบบภายหลังไม่กระทบผลเดิม)
 */
import { loadAttachmentUrls, uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { photoGallery } from '../../shared/ui/photo-input.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { describeLotStatus, quantityText } from '../warehouse/inventory-helpers.js';
import { createQcForm } from './qc-form-renderer.js';

export async function renderQcInspectionPage(container, { lotId }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const lotResult = await dataService.getById('lots', lotId);
  const lot = lotResult.data;
  if (!lot) {
    container.append(
      subHeader({ title: 'ตรวจ QC', backHref: '#/qc' }),
      pageBody([emptyState(lotResult.errorMessage ?? 'ไม่พบ Lot')])
    );
    return;
  }
  const checkpoint = lot.lot_kind === 'fg' ? 'fg_release' : 'receiving';
  const [queueResult, templateResult, photos, inspectionResult] = await Promise.all([
    dataService.list('v_qc_queue', { filters: [['lot_id', 'eq', lotId]] }),
    dataService.list('qc_form_templates', {
      select: '*, qc_form_fields(*)',
      filters: [
        ['checkpoint', 'eq', checkpoint],
        ['is_active', 'eq', true],
      ],
    }),
    loadAttachmentUrls(dataService, 'lot', [lotId]),
    dataService.list('qc_inspections', {
      select: '*, qc_inspection_values(*), qc_form_templates(name, version)',
      filters: [['lot_id', 'eq', lotId]],
      order: [['created_at', false]],
    }),
  ]);
  const queued = queueResult.data?.[0];
  const template = templateResult.data?.[0] ?? null;
  const fields = [...(template?.qc_form_fields ?? [])].sort(
    (first, second) => first.sort_order - second.sort_order
  );
  const status = describeLotStatus(lot);
  const title = queued
    ? queued.lot_kind === 'fg'
      ? `${queued.sku_code} · ${queued.sku_name}`
      : (queued.material_name ?? queued.material_code)
    : lot.lot_number;

  const summary = element('section', { className: 'card' }, [
    element('div', {
      className: 'card-subtitle',
      text: [
        lot.lot_number,
        queued
          ? queued.lot_kind === 'fg'
            ? `${formatNumber(queued.quantity, 0)} หน่วยเล็กสุด`
            : quantityText(queued.quantity, queued.stock_unit)
          : null,
        queued?.supplier_name,
        `รับ ${formatThaiShortDate(lot.received_at)}`,
        lot.expiry_date ? `หมดอายุ ${formatThaiShortDate(lot.expiry_date)}` : null,
        template ? `แบบฟอร์ม "${template.name} v${template.version}"` : null,
      ]
        .filter(Boolean)
        .join(' · '),
    }),
    photoGallery(photos) ??
      element('div', {
        className: 'muted',
        text: 'ไม่มีรูปตอนรับ (หรือตำแหน่งนี้ไม่มีสิทธิ์ดูรูป)',
      }),
  ]);

  const history = (inspectionResult.data ?? []).map((inspection) =>
    element('div', { className: 'card' }, [
      element('div', { className: 'card-row' }, [
        element('strong', {
          text: inspection.result === 'passed' ? 'ผ่าน' : 'ไม่ผ่าน',
          style: {
            color: inspection.result === 'passed' ? 'var(--color-teal)' : 'var(--color-red)',
          },
        }),
        element('span', { className: 'muted', text: formatThaiDateTime(inspection.created_at) }),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          inspection.qc_form_templates
            ? `${inspection.qc_form_templates.name} v${inspection.qc_form_templates.version}`
            : 'ผ่านแบบเลือกหลาย Lot',
          ...(inspection.qc_inspection_values ?? []).map(
            (value) => `${value.label}: ${value.value_number ?? value.value_text ?? '-'}`
          ),
          inspection.note,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ])
  );

  const canInspect = canWrite(position, 'qc_inspections') && lot.status === 'hold';
  container.append(
    subHeader({
      title: `${title} — ตรวจแยก`,
      eyebrow: 'QC รับเข้า',
      backHref: '#/qc',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      summary,
      canInspect ? renderInspectionForm({ lot, template, fields, context }) : null,
      ...history,
      !canInspect && !history.length ? emptyState('Lot นี้ไม่ได้รอ QC') : null,
    ])
  );
}

function renderInspectionForm({ lot, template, fields, context }) {
  const { dataService } = context;
  const form = createQcForm({
    fields,
    failText: 'บันทึกผล: ไม่ผ่าน (กักกัน Lot นี้)',
    onSubmit: async ({ passed, values, extraValues, note, photoFiles }) => {
      const uploaded = photoFiles.length
        ? await uploadPhotos(dataService, photoFiles, {
            entityType: 'qc_inspection',
            restricted: lot.lot_kind === 'material',
          })
        : { ok: true, paths: [] };
      const result = uploaded.ok
        ? await dataService.rpc('record_qc_inspection', {
            target_lot_ids: [lot.id],
            passed,
            template_id: template?.id ?? null,
            field_values: values,
            extra_values: extraValues,
            note,
            photo_paths: uploaded.paths,
            device: navigator.userAgent,
          })
        : uploaded;
      if (!result.ok) return result;
      if (passed && lot.lot_kind === 'fg') {
        await notifyEvent('fg_lot_ready', {
          documentNumber: lot.lot_number,
          link: `#/stock/lots/${lot.id}`,
          message: 'QC FG ผ่าน → พร้อมส่ง',
        });
      }
      if (!passed) {
        await notifyEvent('qc_failed', {
          documentNumber: lot.lot_number,
          link: `#/stock/lots/${lot.id}`,
          message: note,
        });
      }
      window.location.hash = '#/qc';
      return result;
    },
  });
  return element('section', { className: 'card' }, [
    ...form.elements,
    element('div', {
      className: 'muted',
      text:
        lot.lot_kind === 'fg'
          ? 'ผ่านแล้ว Lot FG นี้ "พร้อมส่ง"'
          : 'ผ่านแล้ว Lot นี้นับเป็นสต็อกใช้ได้ทันที · แจ้งไลน์กลุ่มคลัง-QC และวางแผน',
    }),
  ]);
}
