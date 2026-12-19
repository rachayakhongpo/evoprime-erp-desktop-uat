/**
 * ข้อมูลหลัก: สาร/วัสดุ (วัตถุดิบ บรรจุภัณฑ์ กันชื้น ฉลาก อื่นๆ) + Code M-xxxx
 * ตารางที่ใช้: v_materials (อ่าน) · create_material() (เพิ่มพร้อมชื่อจริง) · materials + material_secrets (แก้)
 *              v_material_latest_prices / material_prices (ราคามาตรฐาน — ผู้เห็นต้นทุน)
 * กติกาสำคัญ (Blueprint 11.2, CLAUDE.md ข้อ 3-4):
 *  - Code ระบบออกให้เอง แก้ไม่ได้ ไม่สื่อชนิดสาร
 *  - ช่องชื่อจริง/กลุ่มสาร แสดงเฉพาะตำแหน่งที่เห็นชื่อได้ — ตำแหน่งอื่นฐานข้อมูลไม่ส่งชื่อมาเลย
 *  - ราคาเป็นประวัติ: "ตั้งราคามาตรฐานใหม่" = เพิ่มแถวใหม่ ไม่แก้ราคาเดิม
 */
import {
  canSeeCosts,
  canSeeMaterialNames,
  formatMaterialLabel,
} from '../../../../shared/constants/formula-visibility.js';
import { canWrite } from '../../../../shared/constants/write-permissions.js';
import { element } from '../../../../shared/ui/dom.js';
import { createFormField, createMessage, setBusy } from '../../../../shared/ui/form-helpers.js';
import { formatNumber, formatThaiShortDate } from '../../../../shared/utils/thai-format.js';
import { tabForCategory } from '../../../warehouse/inventory-helpers.js';
import { activeField, defineTableEntity, inactiveChips } from '../entity-defaults.js';

export const STOCK_UNIT_OPTIONS = [
  { value: 'kg', label: 'kg (กิโลกรัม)' },
  { value: 'g', label: 'g (กรัม)' },
  { value: 'mg', label: 'mg (มิลลิกรัม)' },
  { value: 'l', label: 'l (ลิตร)' },
  { value: 'ml', label: 'ml (มิลลิลิตร)' },
  { value: 'pcs', label: 'pcs (ชิ้น/ซอง/ใบ)' },
];

const positionOf = (context) => context.sessionStore.getState().profile.positionCode;

async function loadOptions(context) {
  const [categories, groups] = await Promise.all([
    context.dataService.list('material_categories', {
      filters: [['is_active', 'eq', true]],
      order: [['sort_order', true]],
    }),
    canSeeMaterialNames(positionOf(context))
      ? context.dataService.list('material_groups', {
          filters: [['is_active', 'eq', true]],
          order: [['name', true]],
        })
      : Promise.resolve({ ok: true, data: [] }),
  ]);
  return {
    categoryOptions: (categories.data ?? []).map((row) => ({
      value: row.code,
      label: row.name_th,
    })),
    groupOptions: (groups.data ?? []).map((row) => ({ value: row.id, label: row.name })),
  };
}

export const MATERIALS_ENTITY = defineTableEntity({
  key: 'materials',
  table: 'materials',
  listRelation: 'v_materials',
  titlePlural: 'สาร/วัสดุ',
  titleSingular: 'สาร',
  permissionResource: 'materials',
  listOrder: [['code', true]],
  searchPlaceholder: 'ค้นหา Code หรือชื่อ',
  listItem: (row) => ({
    title: row.material_name ? `${row.code} · ${row.material_name}` : row.code,
    meta: [row.category_name, row.stock_unit, row.material_group_name].filter(Boolean).join(' · '),
    chips: inactiveChips(row),
  }),
  searchText: (row) => `${row.code} ${row.material_name ?? ''} ${row.category_name}`,
  recordTitle: (values) => values.code ?? 'สาร',

  async fields(context, { isNew, stockTab }) {
    const position = positionOf(context);
    const showSecrets = canSeeMaterialNames(position);
    const [{ categoryOptions, groupOptions }, customers] = await Promise.all([
      loadOptions(context),
      context.dataService.list('customers', {
        select: 'id,name,contact_code,is_active',
        order: [['name', true]],
      }),
    ]);
    const canSetRmPrice = stockTab === 'raw_material' && canWrite(position, 'material_prices');
    const suppliers = canSetRmPrice
      ? await context.dataService.list('suppliers', {
          select: 'id,name',
          filters: [['is_active', 'eq', true]],
          order: [['name', true]],
        })
      : null;
    return [
      ...(isNew ? [] : [{ name: 'code', label: 'Code (ระบบออกให้ แก้ไม่ได้)', readOnly: true }]),
      ...(showSecrets
        ? [
            {
              name: 'material_name',
              label: stockTab === 'packaging' ? 'ชื่อบรรจุภัณฑ์' : 'ชื่อสารจริง (ลับ)',
              required: true,
              hint: 'เห็นเฉพาะผู้บริหาร R&D จัดซื้อ คลัง QC ผู้จัดการโรงงาน',
            },
          ]
        : []),
      ...(stockTab === 'raw_material' && showSecrets
        ? [
            {
              name: 'material_group_id',
              label: 'กลุ่มสาร',
              type: 'select',
              options: groupOptions,
            },
          ]
        : []),
      ...(stockTab === 'raw_material'
        ? []
        : [
            {
              name: 'category_code',
              label: 'ประเภท',
              type: 'select',
              required: true,
              options: stockTab
                ? categoryOptions.filter(({ value }) => tabForCategory(value) === stockTab)
                : categoryOptions,
              defaultValue: stockTab,
            },
          ]),
      {
        name: 'stock_unit',
        label: 'หน่วยนับในสต็อก',
        type: 'select',
        required: true,
        options: STOCK_UNIT_OPTIONS,
      },
      ...(canSetRmPrice
        ? [
            {
              name: 'supplier_id',
              label: 'Supplier',
              type: 'select',
              required: true,
              options: (suppliers.data ?? []).map(({ id, name }) => ({ value: id, label: name })),
              hint: suppliers.ok
                ? 'เลือกจากทะเบียน Supplier'
                : 'โหลดรายชื่อ Supplier ไม่สำเร็จ กรุณาเปิดฟอร์มใหม่',
            },
            {
              name: 'unit_price',
              label: 'ราคา (บาทต่อหน่วยนับที่เลือก)',
              type: 'number',
              min: 0,
              required: true,
              hint: 'เช่น เลือก kg และกรอก 120 หมายถึง 120 บาท/กิโลกรัม',
            },
          ]
        : []),
      {
        name: 'reorder_point',
        label: 'จุดสั่งซื้อ (หน่วยสต็อก)',
        type: 'number',
        min: 0,
        hint: 'ยอดใช้ได้ต่ำกว่านี้ หน้าสต็อกเตือน "ต่ำกว่าจุดสั่ง" · ว่าง = ไม่เตือน',
      },
      ...(showSecrets && stockTab !== 'packaging'
        ? [
            ...(stockTab === 'raw_material'
              ? []
              : [
                  {
                    name: 'material_group_id',
                    label: 'กลุ่มสาร (ลับ)',
                    type: 'select',
                    options: groupOptions,
                  },
                ]),
            { name: 'secret_notes', label: 'หมายเหตุ (ลับ)', type: 'textarea' },
          ]
        : []),
      ...(stockTab === 'raw_material'
        ? []
        : [
            {
              name: 'packaging_owner_id',
              label: 'ลูกค้าเจ้าของบรรจุภัณฑ์',
              type: 'select',
              options: (customers.data ?? []).map((row) => ({ value: row.id, label: row.name })),
              readOnly: !customers.ok,
              hint: 'ใช้กับบรรจุภัณฑ์ ฉลาก และกันชื้น · เว้นว่างสำหรับสต็อกกลาง',
            },
          ]),
      ...activeField(isNew),
    ];
  },

  async loadOne(id, context) {
    // จุดสั่งซื้อ (ชุด 5) อยู่ตาราง materials — v_materials ไม่มีคอลัมน์นี้
    const [view, base] = await Promise.all([
      context.dataService.getById('v_materials', id),
      context.dataService.getById('materials', id, 'reorder_point, packaging_owner_id'),
    ]);
    return view.ok && view.data
      ? {
          ...view,
          data: {
            ...view.data,
            reorder_point: base.data?.reorder_point ?? null,
            packaging_owner_id: base.data?.packaging_owner_id ?? null,
          },
        }
      : view;
  },

  async save(values, { id, isNew, context, stockTab }) {
    if (isNew && stockTab === 'raw_material' && canWrite(positionOf(context), 'material_prices')) {
      return context.dataService.rpc('create_rm_with_supplier_price', {
        material_name: values.material_name,
        unit: values.stock_unit,
        group_id: values.material_group_id ?? null,
        secret_notes: values.secret_notes ?? null,
        reorder_point: values.reorder_point ?? null,
        supplier_id: values.supplier_id,
        unit_price: values.unit_price,
      });
    }
    if (isNew) {
      // เพิ่มสาร + ชื่อจริงในคำสั่งเดียว (ล้มทั้งคู่ถ้าส่วนใดผิด) → ได้ Code ใหม่
      return context.dataService.rpc('create_material_with_owner', {
        material_name: values.material_name,
        category: stockTab === 'raw_material' ? 'raw_material' : values.category_code,
        unit: values.stock_unit,
        group_id: values.material_group_id ?? null,
        secret_notes: values.secret_notes ?? null,
        packaging_owner_id: values.packaging_owner_id ?? null,
        reorder_point: values.reorder_point ?? null,
      });
    }
    const materialValues = {
      category_code: values.category_code,
      stock_unit: values.stock_unit,
      reorder_point: values.reorder_point ?? null,
      is_active: values.is_active,
    };
    if ('packaging_owner_id' in values)
      materialValues.packaging_owner_id = values.packaging_owner_id ?? null;
    if ('material_group_id' in values) materialValues.material_group_id = values.material_group_id;
    const updated = await context.dataService.update('materials', id, materialValues);
    if (!updated.ok || !('material_name' in values)) return updated;

    const secrets = await context.dataService.list('material_secrets', {
      filters: [['material_id', 'eq', id]],
    });
    if (!secrets.ok) return secrets;
    const secretValues = { name: values.material_name, notes: values.secret_notes ?? null };
    const secretResult = secrets.data[0]
      ? await context.dataService.update('material_secrets', secrets.data[0].id, secretValues)
      : await context.dataService.insert('material_secrets', { material_id: id, ...secretValues });
    return secretResult.ok ? updated : secretResult;
  },

  /** ส่วนราคา (เฉพาะผู้เห็นต้นทุน): ราคามาตรฐาน/ซื้อล่าสุด + ตั้งราคามาตรฐานใหม่ */
  async renderExtraSections(values, context) {
    const position = positionOf(context);
    if (!canSeeCosts(position)) return [];
    const prices = await context.dataService.list('v_material_latest_prices', {
      filters: [['material_id', 'eq', values.id]],
    });
    const priceOf = (type) => (prices.data ?? []).find((row) => row.price_type === type);
    const describe = (row) =>
      row
        ? `${formatNumber(row.unit_price, 4)} บาท/${values.stock_unit} (ตั้งแต่ ${formatThaiShortDate(row.effective_from)})`
        : 'ยังไม่มี';

    const section = element('section', { className: 'card' }, [
      element('h2', {
        className: 'card-section-title',
        text: `ราคา · ${formatMaterialLabel(position, values.code, values.material_name)}`,
      }),
      element('div', {
        className: 'card-subtitle',
        text: `ต้นทุนมาตรฐาน: ${describe(priceOf('standard'))}`,
      }),
      element('div', {
        className: 'card-subtitle',
        text: `ราคาซื้อล่าสุด: ${describe(priceOf('last_purchase'))}`,
      }),
    ]);

    if (canWrite(position, 'material_prices')) {
      const priceField = createFormField({
        name: 'unit_price',
        label: `ต้นทุนมาตรฐานใหม่ (บาท/${values.stock_unit})`,
        type: 'number',
        min: 0,
      });
      const message = createMessage();
      const button = element('button', {
        className: 'button is-compact',
        text: 'ตั้งราคามาตรฐานใหม่',
        attributes: { type: 'button' },
      });
      button.addEventListener('click', async () => {
        const input = priceField.querySelector('input');
        const unitPrice = Number(input.value);
        if (input.value === '' || Number.isNaN(unitPrice) || unitPrice < 0) {
          message.showError('กรอกราคาเป็นตัวเลขตั้งแต่ 0');
          return;
        }
        setBusy(button, true);
        const result = await context.dataService.insert('material_prices', {
          material_id: values.id,
          price_type: 'standard',
          unit_price: unitPrice,
        });
        setBusy(button, false);
        if (result.ok) {
          message.showSuccess('บันทึกราคาแล้ว (เก็บราคาเดิมเป็นประวัติ)');
          input.value = '';
        } else message.showError(result.errorMessage);
      });
      section.append(priceField, button, message.element);
    }
    return [section];
  },
});
