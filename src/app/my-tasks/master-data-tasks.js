/**
 * งานของฉัน — กลุ่ม "ข้อมูลหลักยังไม่ครบ" (เฟส 1 ช่วงกรอกข้อมูลจริง)
 * ทำอะไร: ฟังก์ชันล้วน รับข้อมูลที่โหลดมาแล้ว → คืนรายการการ์ดงานตามตำแหน่ง (เทสต์ได้โดยไม่ต่อฐานข้อมูล)
 * กติกาสำคัญ: แต่ละงานแสดงเฉพาะตำแหน่งที่ "ทำงานนั้นได้จริง" (สิทธิ์เขียนตาม write-permissions.js)
 *   ตัวอย่าง: สารยังไม่มีต้นทุนมาตรฐาน → ผู้บริหาร/จัดซื้อ (ผู้ตั้งราคาได้) · SKU ยังไม่มี BOM → ผู้บริหาร/R&D
 *
 * รูปแบบการ์ดงาน: { key, title, description, chip: { text, tone }, href, actionText }
 */
import { canWrite } from '../../shared/constants/write-permissions.js';

// แสดงตัวอย่าง Code ในคำอธิบายไม่เกินกี่ตัว ตัวอย่าง: "M-0003, M-0007, M-0010 และอีก 4"
const MAXIMUM_EXAMPLES = 3;

/** ตัวอย่าง: ['M-1','M-2','M-3','M-4'] → "M-1, M-2, M-3 และอีก 1" */
export function summarizeExamples(labels) {
  const shown = labels.slice(0, MAXIMUM_EXAMPLES).join(', ');
  const remaining = labels.length - MAXIMUM_EXAMPLES;
  return remaining > 0 ? `${shown} และอีก ${remaining}` : shown;
}

/**
 * @param {string} positionCode
 * @param {{ pendingProfiles?: object[], materialsWithoutStandardPrice?: object[],
 *           skusWithoutPackaging?: object[], skusWithoutActiveBom?: object[], draftBoms?: object[] }} data
 */
export function buildMasterDataTasks(positionCode, data) {
  const tasks = [];

  if (canWrite(positionCode, 'profiles')) {
    for (const profile of data.pendingProfiles ?? []) {
      tasks.push({
        key: `profile-${profile.id}`,
        title: `พนักงานใหม่ — ${profile.full_name}`,
        description: 'login ได้แล้ว แต่ยังไม่มีตำแหน่ง จึงยังไม่เห็นข้อมูลใด ๆ',
        chip: { text: 'รอกำหนดตำแหน่ง', tone: 'gold' },
        href: `#/settings/users/${profile.id}`,
        actionText: 'แตะเพื่อกำหนดตำแหน่ง →',
      });
    }
  }

  const materials = data.materialsWithoutStandardPrice ?? [];
  if (canWrite(positionCode, 'material_prices') && materials.length > 0) {
    tasks.push({
      key: 'materials-without-price',
      title: `สารยังไม่มีต้นทุนมาตรฐาน ${materials.length} รายการ`,
      description: summarizeExamples(materials.map((material) => material.code)),
      chip: { text: 'ต้นทุนไม่ครบ', tone: 'red' },
      href: '#/settings/data/materials',
      actionText: 'ตั้งราคาในหน้าสาร →',
    });
  }

  const skusWithoutPackaging = data.skusWithoutPackaging ?? [];
  if (canWrite(positionCode, 'sku_packaging_levels') && skusWithoutPackaging.length > 0) {
    tasks.push({
      key: 'skus-without-packaging',
      title: `SKU ยังไม่ตั้งหน่วยบรรจุ ${skusWithoutPackaging.length} รายการ`,
      description: `${summarizeExamples(skusWithoutPackaging.map((sku) => sku.code))} — ต้องตั้งก่อนรับ PO เป็นลัง/กล่อง`,
      chip: { text: 'หน่วยบรรจุ', tone: 'purple' },
      href: `#/settings/skus/${skusWithoutPackaging[0].id}`,
      actionText: 'ตั้งหน่วยบรรจุ →',
    });
  }

  if (canWrite(positionCode, 'boms')) {
    for (const bom of data.draftBoms ?? []) {
      tasks.push({
        key: `draft-bom-${bom.id}`,
        title: `BOM ร่างรอเปิดใช้ — ${bom.skus?.code ?? ''} v${bom.version}`,
        description: 'ตรวจรายการสารให้ครบแล้วกดเปิดใช้',
        chip: { text: 'ร่าง', tone: 'gold' },
        href: `#/settings/boms/${bom.id}`,
        actionText: 'เปิดหน้า BOM →',
      });
    }
    const skusWithoutActiveBom = data.skusWithoutActiveBom ?? [];
    if (skusWithoutActiveBom.length > 0) {
      tasks.push({
        key: 'skus-without-bom',
        title: `SKU ยังไม่มี BOM ใช้งาน ${skusWithoutActiveBom.length} รายการ`,
        description: `${summarizeExamples(skusWithoutActiveBom.map((sku) => sku.code))} — สร้างใบสั่งผลิตไม่ได้จนกว่าจะมี BOM`,
        chip: { text: 'ไม่มี BOM', tone: 'red' },
        href: `#/settings/skus/${skusWithoutActiveBom[0].id}`,
        actionText: 'สร้าง/เปิดใช้ BOM →',
      });
    }
  }

  return tasks;
}

/**
 * หา SKU ที่ยังไม่ครบ จากรายการดิบ
 * ตัวอย่าง: SKU A มีหน่วยบรรจุ+BOM active · SKU B ไม่มีอะไรเลย → { withoutPackaging: [B], withoutActiveBom: [B] }
 */
export function findIncompleteSkus(skus, packagingRows, boms) {
  const skuIdsWithPackaging = new Set(packagingRows.map((row) => row.sku_id));
  const skuIdsWithActiveBom = new Set(
    boms.filter((bom) => bom.status === 'active').map((bom) => bom.sku_id)
  );
  return {
    withoutPackaging: skus.filter((sku) => !skuIdsWithPackaging.has(sku.id)),
    withoutActiveBom: skus.filter((sku) => !skuIdsWithActiveBom.has(sku.id)),
  };
}

/** สารที่ยังไม่มีราคามาตรฐาน · ตัวอย่าง: สาร 3 ตัว ราคา 1 ตัว → คืน 2 ตัว */
export function findMaterialsWithoutStandardPrice(materials, latestPrices) {
  const pricedIds = new Set(
    latestPrices.filter((row) => row.price_type === 'standard').map((row) => row.material_id)
  );
  return materials.filter((material) => !pricedIds.has(material.id));
}
