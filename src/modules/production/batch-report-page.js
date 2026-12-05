/**
 * รายงาน Batch หน้าเดียว (mockup 08 · ดูบนมือถือ + พิมพ์ A4)
 * route: #/batches/:id/report
 * ลำดับบนหน้า: หัว MO/SKU/ลูกค้า → สรุป (ได้จริง เป้า Yield ของเสีย) → 3 ขั้น (ใคร เวลา ใช้เวลา QC + ค่าที่ตรวจ)
 *              → การชิม → ใช้สารจริง vs สูตร (Code) → ของเสีย → Lot ผลผลิต (WIP-FG รอแพ็ค)
 *              → ต้นทุนจริง (เฉพาะผู้เห็นต้นทุน) → ปัญหา/หมายเหตุ → ลายเซ็นผู้ปิด + ผู้จัดการ "รับทราบรายงาน"
 * ตารางที่ใช้: v_production_batches, v_batch_closures, v_production_orders, v_batch_steps, qc_inspections(+values),
 *              profiles, v_batch_tastings, v_batch_material_usage, v_batch_waste_items, v_batch_actual_costs,
 *              v_production_issues, sku_packaging_levels, inventory_settings + acknowledge_batch_report()
 * กติกาสำคัญ:
 *  - ฝ่ายผลิต/คลัง/QC เห็น Code + ปริมาณเท่านั้น · ต้นทุนเห็นเฉพาะผู้บริหาร R&D จัดซื้อ (Blueprint 11.2 — view กรองที่ฐานข้อมูล)
 *  - รับทราบรายงาน = ผู้จัดการ/ผู้บริหาร บันทึกชื่อ เวลา อุปกรณ์ · รับทราบรายงานที่ตัวเองปิดไม่ได้
 */
import { canSeeCosts } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiTime,
} from '../../shared/utils/thai-format.js';
import { formatFgQuantity, quantityText } from '../warehouse/inventory-helpers.js';
import { describeCost, durationText, wasteTypeOf } from './batch-close-helpers.js';
import { usageRow } from './batch-close-page.js';
import { STEP_LABELS, stepStatusOf, TASTING_RESULTS } from './production-helpers.js';

const section = (title, children) =>
  element('section', { className: 'card report-section' }, [
    element('h2', { className: 'card-section-title', text: title }),
    ...children,
  ]);
const line = (label, value) =>
  element('div', { className: 'card-row', style: { 'font-size': '14px' } }, [
    element('span', { className: 'muted', text: label }),
    element('strong', { text: value ?? '-' }),
  ]);

export async function renderBatchReportPage(container, { id }, context) {
  const { dataService } = context;
  const profile = context.sessionStore.getState().profile;
  const position = profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderBatchReportPage(container, { id }, context);
  };
  const [batchResult, closureResult] = await Promise.all([
    dataService.getById('v_production_batches', id),
    dataService.list('v_batch_closures', { filters: [['batch_id', 'eq', id]] }),
  ]);
  const batch = batchResult.data;
  const closure = closureResult.data?.[0];
  if (!batch || !closure) {
    container.append(
      subHeader({ title: 'รายงาน Batch', backHref: batch ? `#/batches/${id}` : '#/production' }),
      pageBody([emptyState(batchResult.errorMessage ?? 'Batch นี้ยังไม่ปิด — ยังไม่มีรายงาน')])
    );
    return;
  }
  const showCost = canSeeCosts(position);
  const [
    orderResult,
    stepResult,
    tastingResult,
    usageResult,
    wasteResult,
    costResult,
    issueResult,
    levelResult,
    settingsResult,
  ] = await Promise.all([
    dataService.getById('v_production_orders', batch.production_order_id),
    dataService.list('v_batch_steps', {
      filters: [['batch_id', 'eq', id]],
      order: [['step_order', true]],
    }),
    dataService.list('v_batch_tastings', {
      filters: [['batch_id', 'eq', id]],
      order: [['created_at', true]],
    }),
    dataService.list('v_batch_material_usage', {
      filters: [['batch_id', 'eq', id]],
      order: [['material_code', true]],
    }),
    dataService.list('v_batch_waste_items', { filters: [['batch_id', 'eq', id]] }),
    showCost
      ? dataService.list('v_batch_actual_costs', { filters: [['batch_id', 'eq', id]] })
      : { data: [] },
    dataService.list('v_production_issues', {
      filters: [['batch_id', 'eq', id]],
      order: [['created_at', true]],
    }),
    dataService.list('sku_packaging_levels', {
      filters: [['sku_id', 'eq', batch.sku_id]],
      order: [['level', true]],
    }),
    dataService.list('inventory_settings'),
  ]);
  const order = orderResult.data ?? {};
  const steps = stepResult.data ?? [];
  const levels = levelResult.data ?? [];
  const settings = settingsResult.data?.[0] ?? {};
  const stepIds = steps.map((step) => step.id);
  const inspectionResult = stepIds.length
    ? await dataService.list('qc_inspections', {
        select: '*, qc_inspection_values(*)',
        filters: [['batch_step_id', 'in', `(${stepIds.join(',')})`]],
        order: [['created_at', true]],
      })
    : { data: [] };
  const inspections = inspectionResult.data ?? [];
  const inspectorIds = [...new Set(inspections.map((row) => row.created_by).filter(Boolean))];
  const inspectorResult = inspectorIds.length
    ? await dataService.list('profiles', {
        select: 'id, full_name, nickname',
        filters: [['id', 'in', `(${inspectorIds.join(',')})`]],
      })
    : { data: [] };
  const nameOf = (userId) => {
    const person = (inspectorResult.data ?? []).find((row) => row.id === userId);
    return person ? person.nickname || person.full_name : '-';
  };
  const sortedLevels = [...levels].sort((first, second) => first.level - second.level);
  const baseUnitName = sortedLevels[0]?.unit_name ?? 'หน่วย';
  const topUnitName = sortedLevels.at(-1)?.unit_name ?? baseUnitName;

  // ---------------- หัว + สรุป ----------------
  const header = element('section', { className: 'card report-section' }, [
    element('div', { className: 'print-only' }, [
      element('h1', { text: `รายงาน Batch ${batch.batch_number}`, style: { margin: '0 0 4px' } }),
    ]),
    line('ใบสั่งผลิต', batch.production_order_number),
    line('SKU', `${batch.sku_code} · ${batch.sku_name}`),
    line('ลูกค้า', order.customer_name ?? (order.is_make_to_stock ? 'ผลิตเก็บ' : '-')),
    line('PO ลูกค้า', order.customer_po_number ?? '-'),
    line('ห้องผลิต', batch.room_code ?? '-'),
  ]);
  const summary = element('div', { className: 'stat-grid' }, [
    statTile('ได้จริง', formatNumber(closure.produced_units, 0), baseUnitName),
    statTile('เป้า', formatNumber(closure.target_units, 0), baseUnitName),
    statTile(
      'Yield',
      `${formatNumber(closure.yield_percent)}%`,
      closure.yield_below_alert
        ? `ต่ำกว่าเกณฑ์ ${formatNumber(settings.yield_alert_percent ?? 95)}%`
        : 'ผ่านเกณฑ์',
      closure.yield_below_alert ? 'var(--color-red)' : 'var(--color-teal)'
    ),
  ]);
  const producedText = element('div', {
    className: 'card-subtitle',
    text: [
      `= ${formatFgQuantity(levels, closure.produced_units)}`,
      `รอบบรรจุรวม ${formatNumber(closure.filled_units_recorded, 0)}`,
      closure.difference_note ? `ต่างเพราะ: ${closure.difference_note}` : null,
      Number(closure.waste_percent) > 0
        ? `ของเสียรวม ${formatNumber(closure.waste_percent)}%`
        : null,
    ]
      .filter(Boolean)
      .join(' · '),
  });

  // ---------------- 3 ขั้น + QC ----------------
  const stepSection = section(
    'ขั้นตอนผลิต (ใคร · เวลา · QC)',
    steps.map((step) => {
      const stepInspections = inspections.filter((row) => row.batch_step_id === step.id);
      return element('div', { className: 'report-step' }, [
        element('div', { className: 'card-row' }, [
          element('strong', { text: `${step.step_order} ${STEP_LABELS[step.step_type]}` }),
          statusChip(stepStatusOf(step).label, stepStatusOf(step).tone),
        ]),
        element('div', {
          className: 'card-subtitle',
          text: [
            `ผู้ทำ ${step.responsible_name ?? step.started_by_name ?? '-'}`,
            step.started_at
              ? `${formatThaiDateTime(step.started_at)}${step.finished_at ? ` – ${formatThaiTime(step.finished_at)}` : ''}`
              : null,
            durationText(step.started_at, step.finished_at)
              ? `ใช้เวลา ${durationText(step.started_at, step.finished_at)}`
              : null,
            step.machine ? `เครื่อง ${step.machine}` : null,
            step.room_code ? `ห้อง ${step.room_code}` : null,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
        ...stepInspections.map((inspection) =>
          element('div', { className: 'card-subtitle' }, [
            element('strong', {
              text: `QC ${inspection.result === 'passed' ? 'ผ่าน' : 'ไม่ผ่าน'}`,
              style: {
                color: inspection.result === 'passed' ? 'var(--color-teal)' : 'var(--color-red)',
              },
            }),
            element('span', {
              text: ` · ${nameOf(inspection.created_by)} ${formatThaiDateTime(inspection.created_at)}${[
                ...(inspection.qc_inspection_values ?? []).map(
                  (value) => `${value.label} ${value.value_number ?? value.value_text ?? '-'}`
                ),
                inspection.note,
              ]
                .filter(Boolean)
                .map((text) => ` · ${text}`)
                .join('')}`,
            }),
          ])
        ),
        step.step_type === 'weighing' && step.status === 'passed' && !stepInspections.length
          ? element('div', { className: 'muted', text: 'ขั้นชั่งไม่ต้องรอ QC (ตรวจตามใบชั่ง)' })
          : null,
      ]);
    })
  );

  // ---------------- การชิม ----------------
  const tastings = tastingResult.data ?? [];
  const tastingSection = section(
    `การชิม (${tastings.length})`,
    tastings.length
      ? tastings.map((tasting) =>
          line(
            `${tasting.taster_name ?? '-'} · ${formatThaiTime(tasting.created_at)}`,
            `${TASTING_RESULTS.find((item) => item.value === tasting.result)?.label ?? tasting.result}${tasting.passed ? '' : ' (ไม่ผ่าน)'}${tasting.note && !(TASTING_RESULTS.find((item) => item.value === tasting.result)?.label ?? '').includes(tasting.note) ? ` — ${tasting.note}` : ''}`
          )
        )
      : [element('div', { className: 'muted', text: 'ไม่มีบันทึกการชิม' })]
  );

  // ---------------- ใช้สารจริง ----------------
  const usage = usageResult.data ?? [];
  const usageSection = section(
    'ใช้สารจริง vs สูตร (Code)',
    usage.length
      ? usage.map((row) => usageRow(row, settings.weighing_tolerance_percent ?? 1))
      : [element('div', { className: 'muted', text: 'ไม่มีข้อมูล' })]
  );

  // ---------------- ของเสีย ----------------
  const wastes = wasteResult.data ?? [];
  const wasteSection = section(
    'ของเสีย',
    closure.waste_status === 'none'
      ? [element('div', { className: 'muted', text: 'ไม่มีของเสีย' })]
      : wastes.map((waste) =>
          line(
            `${wasteTypeOf(waste.waste_type)?.label ?? waste.waste_type} · ${waste.cause}`,
            `${quantityText(waste.quantity, waste.unit)}${waste.lot_number ? ` · ${waste.material_code} ${waste.lot_number} → ของเสีย` : ''}`
          )
        )
  );

  // ---------------- Lot ผลผลิต ----------------
  const outputSection = section('ผลผลิต', [
    closure.output_lot_number
      ? element(
          'a',
          {
            className: 'card-row',
            attributes: { href: `#/stock/lots/${closure.output_lot_id}` },
            style: { 'font-size': '14px' },
          },
          [
            element('span', { text: `Lot ${closure.output_lot_number} (WIP-FG)` }),
            statusChip('รอแพ็ค', 'gold'),
          ]
        )
      : element('div', { className: 'muted', text: 'ไม่มีผลผลิต' }),
  ]);

  // ---------------- ต้นทุน ----------------
  const costRow = costResult.data?.[0];
  const cost = describeCost(costRow, { baseUnitName, topUnitName });
  const costSection =
    showCost && cost
      ? section('ต้นทุนจริง (ไม่รวมค่าแรง/โสหุ้ย)', [
          line('สารในสูตร', `${formatNumber(costRow.material_cost)} บาท`),
          line('บรรจุภัณฑ์', `${formatNumber(costRow.packaging_cost)} บาท`),
          line('ของเสียที่ทิ้ง', `${formatNumber(costRow.waste_cost)} บาท`),
          // สูญเสียตอนคืนของ เฉลี่ยตามสัดส่วนผลผลิต (ชุด 11) — อัปเดตย้อนหลังทุกครั้งที่คลังคืนของ
          costRow.loss_cost !== undefined
            ? line(
                'สูญเสียตอนคืนของ (เฉลี่ยตามผลผลิต)',
                `${formatNumber(costRow.loss_cost ?? 0)} บาท${costRow.loss_adjusted_at ? ` · ปรับล่าสุด ${formatThaiDateTime(costRow.loss_adjusted_at)}` : ''}`
              )
            : null,
          line('รวม', cost.perBatch),
          line(`ต่อ${baseUnitName}`, cost.perUnit),
          line(`ต่อ${topUnitName}`, cost.perTopLevel),
          line('มาตรฐาน BOM', cost.standardPerUnit),
          element('div', { className: 'card-row' }, [
            element('span', { className: 'muted', text: 'ต่างจากมาตรฐาน' }),
            statusChip(cost.differenceText, cost.differenceTone),
          ]),
          cost.incomplete
            ? element('div', {
                className: 'callout tone-gold',
                text: `มี ${costRow.missing_cost_count} รายการที่ยังไม่มีราคา — ต้นทุนยังไม่ครบ`,
              })
            : null,
          element('div', {
            className: 'muted',
            text: 'ต้นทุน Lot ที่ใช้จริง: ต้นทุนตอนรับ → ราคาใน PO → ราคาซื้อล่าสุด → ราคามาตรฐาน',
          }),
        ])
      : null;

  // ---------------- ปัญหา / หมายเหตุ ----------------
  const issues = issueResult.data ?? [];
  const issueSection = section('ปัญหาระหว่างผลิต / หมายเหตุ', [
    ...issues.map((issue) =>
      line(
        `${formatThaiTime(issue.created_at)} ${issue.reported_by_name ?? ''}`,
        `${issue.description}${issue.status === 'resolved' ? ` ✓ ${issue.resolution_note ?? ''}` : ' (ยังไม่ปิด)'}`
      )
    ),
    closure.notes ? element('div', { text: `หมายเหตุ: ${closure.notes}` }) : null,
    !issues.length && !closure.notes ? element('div', { className: 'muted', text: 'ไม่มี' }) : null,
  ]);

  // ---------------- ลายเซ็น ----------------
  const message = createMessage();
  const canAcknowledge =
    !closure.acknowledged_at &&
    canWrite(position, 'stock_manager_actions') &&
    closure.closed_by !== profile.id;
  const acknowledgeButton = element('button', {
    className: 'button is-primary is-large no-print',
    text: 'รับทราบรายงาน',
    attributes: { type: 'button' },
  });
  const acknowledgeNote = element('input', {
    className: 'no-print',
    attributes: { type: 'text', placeholder: 'หมายเหตุ (ถ้ามี)', 'aria-label': 'หมายเหตุรับทราบ' },
  });
  acknowledgeButton.addEventListener('click', async () => {
    setBusy(acknowledgeButton, true);
    const result = await dataService.rpc('acknowledge_batch_report', {
      target_batch_id: id,
      note: acknowledgeNote.value.trim() || null,
      device: navigator.userAgent,
    });
    setBusy(acknowledgeButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  const signatureSection = section('ลายเซ็น', [
    element('div', { className: 'signature-grid' }, [
      signatureBox('ผู้ปิด Batch', closure.closed_by_name, closure.closed_at, closure.close_device),
      closure.acknowledged_at
        ? signatureBox(
            'ผู้จัดการรับทราบ',
            closure.acknowledged_by_name,
            closure.acknowledged_at,
            closure.acknowledge_device,
            closure.acknowledge_note
          )
        : signatureBox('ผู้จัดการรับทราบ', null, null, null, 'รอรับทราบ'),
    ]),
    canAcknowledge ? acknowledgeNote : null,
    canAcknowledge ? acknowledgeButton : null,
    !closure.acknowledged_at &&
    canWrite(position, 'stock_manager_actions') &&
    closure.closed_by === profile.id
      ? element('div', {
          className: 'muted no-print',
          text: 'คุณเป็นผู้ปิด Batch นี้ — ให้ผู้จัดการ/ผู้บริหารอีกคนรับทราบ',
        })
      : null,
    message.element,
  ]);

  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์ A4',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());

  container.append(
    subHeader({
      title: `รายงาน Batch ${batch.batch_number}`,
      eyebrow: `${batch.production_order_number} · ${batch.sku_name}`,
      backHref: `#/batches/${id}`,
      actions: [
        closure.yield_below_alert
          ? statusChip(`Yield ${formatNumber(closure.yield_percent)}%`, 'red')
          : statusChip('ปิดแล้ว', 'teal'),
        printButton,
      ],
    }),
    pageBody([
      element('div', { className: 'batch-report' }, [
        header,
        summary,
        producedText,
        stepSection,
        tastingSection,
        usageSection,
        wasteSection,
        outputSection,
        costSection,
        // ปัญหา + ลายเซ็นอยู่คอลัมน์เดียวกัน (พิมพ์ A4 คู่กับต้นทุน ให้จบหน้าเดียว)
        element('div', { className: 'list' }, [issueSection, signatureSection]),
      ]),
    ])
  );
}

function statTile(label, value, hint, color) {
  return element('div', { className: 'stat-tile' }, [
    element('span', { className: 'stat-label', text: label }),
    element('span', { className: 'stat-value', text: value, style: color ? { color } : {} }),
    element('span', { className: 'stat-label', text: hint }),
  ]);
}

function signatureBox(title, name, at, device, note) {
  return element('div', { className: 'signature-box' }, [
    element('span', { className: 'muted', text: title }),
    element('strong', { text: name ?? '—' }),
    element('span', {
      className: 'muted',
      text: [
        at ? formatThaiDateTime(at) : null,
        device ? `อุปกรณ์: ${device.slice(0, 60)}` : null,
        note,
      ]
        .filter(Boolean)
        .join(' · '),
    }),
  ]);
}
