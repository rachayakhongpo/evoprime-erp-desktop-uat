/**
 * หน้ารายละเอียด SKU: ข้อมูลสินค้า · หน่วยบรรจุ · BOM (เวอร์ชัน) · ราคาขาย (ผู้บริหาร)
 * route: #/settings/skus/:id
 * ตารางที่ใช้: skus, sku_packaging_levels, boms, sku_prices
 * กติกาสำคัญ:
 *  - ใบสั่งผลิตสร้างได้ต่อเมื่อ SKU มี BOM ที่ "ใช้งานอยู่" (active) — หน้านี้บอกสถานะให้เห็นชัด
 *  - แก้/สร้างสูตรที่หน้าแก้สูตรแบบ v1.11 (#/settings/skus/:id/formula) — ยังไม่เคยใช้แก้ทับ · เคยใช้สร้างเวอร์ชันใหม่
 *  - ราคาขายเป็นประวัติ (เพิ่มแถวใหม่) เห็นเฉพาะผู้บริหาร
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { deleteMasterRecordButton } from './master-data/delete-master-record.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { BOM_STATUS_CHIPS } from './bom-page.js';
import { renderPackagingSection, toPackagingLevels } from './sku-packaging.js';

/** เวอร์ชันถัดไป ตัวอย่าง: มี v1 v2 → 3 · ยังไม่มี → 1 */
export function nextBomVersion(boms) {
  return boms.reduce((highest, bom) => Math.max(highest, bom.version), 0) + 1;
}

export async function renderSkuDetailPage(container, { id }, context) {
  const { dataService, sessionStore } = context;
  const position = sessionStore.getState().profile.positionCode;
  const reload = () => renderAgain(container, id, context);

  const [skuResult, levelResult, bomResult] = await Promise.all([
    dataService.getById('skus', id, '*, customers(name)'),
    dataService.list('sku_packaging_levels', {
      filters: [['sku_id', 'eq', id]],
      order: [['level', true]],
    }),
    dataService.list('boms', { filters: [['sku_id', 'eq', id]], order: [['version', false]] }),
  ]);
  const sku = skuResult.data;
  if (!sku) {
    container.append(
      subHeader({ title: 'SKU', backHref: '#/settings/data/skus' }),
      pageBody([emptyState(skuResult.errorMessage ?? 'ไม่พบ SKU')])
    );
    return;
  }
  const boms = bomResult.data ?? [];
  const activeBom = boms.find((bom) => bom.status === 'active');

  const deleteMessage = createMessage();
  const deleteButton = deleteMasterRecordButton({
    context,
    entityKey: 'skus',
    id,
    name: sku.name,
    onError: deleteMessage.showError,
  });
  const infoSection = element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('div', {
        className: 'card-subtitle',
        text: sku.customers?.name ? `ลูกค้า ${sku.customers.name}` : 'ไม่ผูกลูกค้า',
      }),
      activeBom
        ? statusChip(`BOM v${activeBom.version} ใช้งาน`, 'teal')
        : statusChip('ยังไม่มี BOM ใช้งาน', 'red'),
    ]),
    sku.description ? element('div', { className: 'card-subtitle', text: sku.description }) : null,
    canWrite(position, 'skus')
      ? element('a', {
          className: 'button is-compact',
          text: 'แก้ข้อมูลสินค้า',
          attributes: { href: `#/settings/data/skus/${id}` },
        })
      : null,
    deleteButton,
    deleteButton ? deleteMessage.element : null,
  ]);

  const bomSection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'BOM (สูตรการผลิต)' }),
    boms.length === 0
      ? element('div', {
          className: 'card-subtitle',
          text: 'ยังไม่มี BOM — ต้องมี BOM ใช้งานก่อนจึงสร้างใบสั่งผลิตได้',
        })
      : element(
          'div',
          { className: 'list' },
          boms.map((bom) =>
            element(
              'a',
              {
                className: 'card-row menu-link',
                attributes: { href: `#/settings/boms/${bom.id}` },
              },
              [
                element('div', { className: 'list-item-main' }, [
                  element('span', {
                    className: 'list-item-title',
                    text: `เวอร์ชัน ${bom.version}`,
                  }),
                  element('span', {
                    className: 'list-item-meta',
                    text: `Batch ${formatNumber(bom.batch_size)} ${bom.batch_unit} · ได้ ${formatNumber(bom.output_base_units_per_batch)} หน่วย`,
                  }),
                ]),
                statusChip(BOM_STATUS_CHIPS[bom.status].text, BOM_STATUS_CHIPS[bom.status].tone),
              ]
            )
          )
        ),
  ]);
  if (canWrite(position, 'bom_formula')) {
    bomSection.append(
      element('a', {
        className: 'button is-primary is-compact',
        text: boms.length ? 'แก้สูตร (แบบตาราง)' : 'สร้างสูตร (BOM)',
        attributes: { href: `#/settings/skus/${id}/formula` },
      })
    );
  }

  container.append(
    subHeader({
      title: `${sku.code} · ${sku.name}`,
      eyebrow: 'SKU สินค้า',
      backHref: '#/settings/data/skus',
    }),
    pageBody([
      infoSection,
      renderPackagingSection({
        sku,
        levelRows: levelResult.data ?? [],
        writable: canWrite(position, 'sku_packaging_levels'),
        context,
        onSaved: reload,
      }),
      bomSection,
      canWrite(position, 'sku_prices')
        ? await renderSalePriceSection(sku, levelResult.data ?? [], context, reload)
        : null,
    ])
  );
}

function renderAgain(container, id, context) {
  container.replaceChildren();
  return renderSkuDetailPage(container, { id }, context);
}

async function renderSalePriceSection(sku, levelRows, context, reload) {
  const prices = await context.dataService.list('sku_prices', {
    filters: [['sku_id', 'eq', sku.id]],
    order: [
      ['effective_from', false],
      ['created_at', false],
    ],
    limit: 1,
  });
  const levels = toPackagingLevels(levelRows);
  const latest = prices.data?.[0];
  const unitName = (level) =>
    levels.find((item) => item.level === level)?.unitName ?? `ชั้น ${level}`;
  const fields = [
    {
      name: 'packaging_level',
      label: 'ราคาต่อหน่วย',
      type: 'select',
      required: true,
      options: levels.map((level) => ({ value: String(level.level), label: level.unitName })),
    },
    { name: 'unit_price', label: 'ราคาขาย (บาท)', type: 'number', min: 0, required: true },
  ];
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true } },
    fields.map((field) => createFormField(field))
  );
  const message = createMessage();
  const button = element('button', {
    className: 'button is-compact',
    text: 'ตั้งราคาขายใหม่',
    attributes: { type: 'submit' },
  });
  form.append(message.element, button);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const values = readFormValues(form, fields);
    const errorMessage = validateFieldValues(fields, values);
    if (errorMessage) return message.showError(errorMessage);
    setBusy(button, true);
    const result = await context.dataService.insert('sku_prices', {
      sku_id: sku.id,
      packaging_level: Number(values.packaging_level),
      unit_price: values.unit_price,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });

  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ราคาขาย (เฉพาะผู้บริหาร)' }),
    element('div', {
      className: 'card-subtitle',
      text: latest
        ? `ล่าสุด ${formatNumber(latest.unit_price, 4)} บาท/${unitName(latest.packaging_level)} (ตั้งแต่ ${formatThaiShortDate(latest.effective_from)})`
        : 'ยังไม่ได้ตั้งราคาขาย',
    }),
    levels.length === 0
      ? element('div', { className: 'muted', text: 'ตั้งหน่วยบรรจุก่อนจึงตั้งราคาได้' })
      : form,
  ]);
}
