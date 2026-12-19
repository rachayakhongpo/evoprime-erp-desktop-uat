import { showSaveConfirmation } from '../../../shared/ui/save-confirmation.js';
/**
 * หน้าเพิ่ม/แก้ข้อมูลหลัก (ใช้ร่วม)
 * ทำอะไร: วาดฟอร์มจากคำอธิบายช่อง (entity.fields) · ตรวจค่า · บันทึก · ส่วนเสริมของแต่ละข้อมูล (เช่น ราคามาตรฐานของสาร)
 * route: #/settings/data/:entity/new และ #/settings/data/:entity/:id
 * กติกาสำคัญ: ตำแหน่งที่แก้ไม่ได้ → เห็นฟอร์มแบบอ่านอย่างเดียว ไม่มีปุ่มบันทึก
 */
import { roleMenuAllows } from '../../../app/menu-groups.js';
import { createTagEditor } from '../../../shared/ui/tag-editor.js';
import { canWrite } from '../../../shared/constants/write-permissions.js';
import { element, emptyState } from '../../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../../shared/ui/page-header.js';
import { findEntity, isEntityVisibleTo } from './entity-registry.js';

/** ข้อมูลหลักที่ติดแท็กได้ → ชนิดเอกสารใน document_tags */
const TAG_ENTITY_TYPES = { customers: 'customer', skus: 'sku' };

export async function renderEntityFormPage(
  container,
  { entity: entityKey, id, viewOnly = false, stockTab },
  context
) {
  const entity = findEntity(entityKey);
  const viewerPosition = context.sessionStore.getState().profile.positionCode;
  if (!entity || !isEntityVisibleTo(entity, viewerPosition)) {
    container.append(emptyState('ไม่พบข้อมูลหลักนี้ หรือตำแหน่งของคุณไม่มีสิทธิ์เห็น'));
    return;
  }
  const space = entity.key === 'suppliers' ? ' ' : '';
  const isNew = id === undefined;
  const { profile } = context.sessionStore.getState();
  const entityPath = `/settings/data/${entity.key}`;
  const operation = isNew ? 'add' : 'edit';
  const writable =
    !viewOnly &&
    canWrite(profile.positionCode, entity.permissionResource) &&
    roleMenuAllows(profile, entityPath, operation);
  const listHref = stockTab
    ? stockTab === 'packaging'
      ? '#/stock/packaging'
      : '#/stock'
    : `#${entityPath}`;
  const titleSingular =
    stockTab === 'packaging'
      ? 'บรรจุภัณฑ์'
      : stockTab === 'raw_material'
        ? 'สาร RM'
        : entity.titleSingular;
  if (stockTab && !writable) {
    container.append(emptyState('ตำแหน่งของคุณไม่มีสิทธิ์เพิ่มรายการนี้'));
    return;
  }

  let values = {};
  if (!isNew) {
    const loaded = await entity.loadOne(id, context);
    if (!loaded.ok || !loaded.data) {
      container.append(
        subHeader({ title: entity.titleSingular, backHref: listHref }),
        pageBody([emptyState(loaded.errorMessage ?? 'ไม่พบข้อมูล หรือไม่มีสิทธิ์เห็น')])
      );
      return;
    }
    values = loaded.data;
  }

  const definitions = (await entity.fields(context, { isNew, stockTab })).map((definition) => ({
    ...definition,
    readOnly: definition.readOnly || !writable,
  }));
  const form = element(
    'form',
    { className: 'form record-form', attributes: { novalidate: true } },
    definitions.map((definition) =>
      viewOnly
        ? element('div', { className: 'field record-static-field' }, [
            element('span', { className: 'field-label', text: definition.label }),
            element('div', {
              text:
                definition.type === 'checkbox'
                  ? values[definition.name]
                    ? 'ใช้งาน'
                    : 'ปิดใช้งาน'
                  : (definition.options?.find(
                      (option) => String(option.value) === String(values[definition.name])
                    )?.label ??
                    values[definition.name] ??
                    '—'),
            }),
          ])
        : createFormField(
            definition,
            values[definition.name] ?? (isNew ? definition.defaultValue : undefined)
          )
    )
  );
  if (entity.key === 'skus' && isNew && writable) {
    const customer = form.elements.namedItem('customer_id');
    const code = form.elements.namedItem('code');
    const options = definitions.find((field) => field.name === 'customer_id').options;
    const suggest = element('button', {
      className: 'button is-compact',
      text: 'แนะนำรหัส FG',
      attributes: { type: 'button' },
      on: {
        click: async () => {
          const selected = customer.value;
          const owner = selected ? options.find((item) => item.value === selected)?.code : 'STOCK';
          const key = String(owner ?? '')
            .toUpperCase()
            .replace(/[^A-Z0-9]/g, '');
          if (!key)
            return message.showError('ลูกค้ายังไม่มีรหัสอ้างอิง กรุณากำหนดรหัสหรือกรอก SKU เอง');
          const prefix = `FG-${key}-`;
          setBusy(suggest, true);
          const result = await entity.loadList(context);
          setBusy(suggest, false);
          if (!result.ok) return message.showError(result.errorMessage);
          if (customer.value !== selected) return;
          const next =
            result.data.reduce((highest, row) => {
              const suffix = row.code.startsWith(prefix) ? row.code.slice(prefix.length) : '';
              return /^\d+$/.test(suffix) ? Math.max(highest, Number(suffix)) : highest;
            }, 0) + 1;
          code.value = prefix + String(next).padStart(3, '0');
          message.clear();
        },
      },
    });
    code.closest('.field').after(suggest);
  }
  const message = createMessage();
  const creatingRm = isNew && stockTab === 'raw_material';
  const saveButton = element('button', {
    className: 'button is-primary',
    text: creatingRm
      ? 'บันทึกสาร RM ใหม่'
      : isNew
        ? `บันทึก${titleSingular}ใหม่`
        : 'บันทึกการแก้ไข',
    attributes: { type: 'submit', form: `form-${entity.key}` },
  });
  form.id = `form-${entity.key}`;

  container.append(
    subHeader({
      title: isNew ? `เพิ่ม${space}${titleSingular}` : entity.recordTitle(values),
      eyebrow: stockTab ? 'คลังสินค้า' : entity.titlePlural,
      backHref: listHref,
    }),
    pageBody([
      element(
        'section',
        {
          className:
            entity.key === 'skus' ? 'card record-editor sku-record-editor' : 'card record-editor',
        },
        [
          element('h2', {
            className: 'card-section-title',
            text: `ข้อมูล${space}${titleSingular}`,
          }),
          !writable && !(viewOnly && entity.key === 'material-groups')
            ? element('p', {
                className: 'muted',
                text: viewOnly ? `ดูข้อมูล${titleSingular}` : 'ตำแหน่งของคุณดูได้อย่างเดียว',
              })
            : null,
          form,
          message.element,
        ]
      ),
      !viewOnly && !isNew && entity.renderExtraSections
        ? element('div', { className: 'list' }, await entity.renderExtraSections(values, context))
        : null,
      // แท็ก (เฟส 4 คำตอบ PR #23 ข้อ 2): ลูกค้า · SKU
      !viewOnly && !isNew && TAG_ENTITY_TYPES[entity.key]
        ? createTagEditor({
            dataService: context.dataService,
            entityType: TAG_ENTITY_TYPES[entity.key],
            entityId: id,
            profile: context.sessionStore.getState().profile,
          })
        : null,
    ])
  );
  if (writable) {
    container.append(
      element('div', { className: 'action-bar' }, [
        element('a', { className: 'button', text: 'ยกเลิก', attributes: { href: listHref } }),
        saveButton,
      ])
    );
  }

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (!writable) return;
    message.clear();
    const formValues = readFormValues(
      form,
      definitions.filter((definition) => !definition.readOnly)
    );
    const validationError = validateFieldValues(definitions, { ...values, ...formValues });
    if (validationError) {
      message.showError(validationError);
      return;
    }
    setBusy(saveButton, true);
    const result = await entity.save(formValues, {
      id,
      isNew,
      context,
      previous: values,
      stockTab,
    });
    setBusy(saveButton, false);
    if (!result.ok) {
      message.showError(result.errorMessage);
      return;
    }
    if (context.onEditSaved) return context.onEditSaved();
    if (creatingRm && container.isConnected) {
      saveButton.disabled = true;
      return showSaveConfirmation(container, 'บันทึกข้อมูลสาร RM สำเร็จ', () => {
        window.location.hash = listHref;
      });
    }
    message.showSuccess('บันทึกแล้ว');
    window.location.hash = entity.afterSaveHref ? entity.afterSaveHref(result.data) : listHref;
  });
}
