/**
 * ตัวช่วยงาน R&D พัฒนาสูตร (ฟังก์ชันล้วน เทสต์ได้) — migration ชุด 25 · สูตรคำนวณแบบ v1.11 (rdRowCalc/rdCalc)
 * กติกาสำคัญ:
 *  - เก็บเป็น "กรัมต่อซอง" · % = กรัม ÷ น้ำหนักซอง × 100 · กรอกได้ 3 แบบ: กรัม · % · mg
 *    ตัวอย่าง: ซอง 10 g · กรอก 25% → 2.5 g · กรอก 250 mg → 0.25 g (2.5%)
 *  - ต้นทุนต่อซอง = Σ กรัม × ราคา/kg ÷ 1,000 · ราคาขายแนะนำ = ต้นทุน × (1 + Markup%)
 *    ตัวอย่าง: 6.5 g × 130 + 3.5 g × 400 = 2,245 ÷ 1,000 = 2.245 บาท/ซอง · Markup 25% → 2.81 บาท/ซอง
 *  - ใช้สารรวม = กรัม × จำนวนซอง × (1 + Loss%) · ตัวอย่าง: 6.5 g × 200 ซอง × 1.02 = 1,326 g
 *  - ครบ 100% (±0.01) + ทุกสารอยู่ในระบบ → ลูกค้าอนุมัติแล้วสร้าง BOM ร่างได้ (ฐานข้อมูลตรวจซ้ำ)
 */
export const RD_STATUSES = Object.freeze({
  requested: { label: 'ขอพัฒนา', tone: 'gold' },
  in_progress: { label: 'กำลังทำ', tone: 'purple' },
  trial: { label: 'ทดลอง', tone: 'purple' },
  sample_sent: { label: 'ส่งตัวอย่าง', tone: 'gold' },
  customer_approved: { label: 'ลูกค้าอนุมัติ', tone: 'teal' },
  closed: { label: 'ปิด', tone: 'neutral' },
});

/** สถานะที่กดเปลี่ยนเองได้ (ลูกค้าอนุมัติ = ปุ่มอนุมัติสูตร · ปิด = ต้องมีเหตุผล) */
export const MANUAL_RD_STATUSES = Object.freeze([
  'requested',
  'in_progress',
  'trial',
  'sample_sent',
]);

export const RD_TABS = Object.freeze([
  { key: 'open', label: 'กำลังดำเนินการ' },
  { key: 'requested', label: 'ขอพัฒนา' },
  { key: 'sample_sent', label: 'ส่งตัวอย่าง' },
  { key: 'customer_approved', label: 'ลูกค้าอนุมัติ' },
  { key: 'closed', label: 'ปิด' },
  { key: 'all', label: 'ทั้งหมด' },
]);

/** กรองตามแท็บ · open = ยังไม่อนุมัติ/ไม่ปิด */
export function projectsForTab(projects, tab) {
  if (tab === 'all') return projects;
  if (tab === 'open')
    return projects.filter((project) => !['customer_approved', 'closed'].includes(project.status));
  return projects.filter((project) => project.status === tab);
}

export const TRIAL_GROUPS = Object.freeze(['Active', 'Inactive', 'Flavor']);

/** หน่วยที่กรอกในสูตรทดลอง */
export const TRIAL_INPUT_MODES = Object.freeze([
  { value: 'g', label: 'กรัม/ซอง' },
  { value: 'percent', label: '%' },
  { value: 'mg', label: 'mg/ซอง' },
]);

const round = (value, digits) => Math.round(value * 10 ** digits) / 10 ** digits;

/** ค่าที่กรอก → กรัมต่อซอง · ตัวอย่าง: ('25', 'percent', 10) → 2.5 · ('250', 'mg', 10) → 0.25 */
export function gramsFromInput(value, mode, sachetGrams) {
  const number = Number(value);
  if (value === '' || value === null || value === undefined || !Number.isFinite(number))
    return null;
  if (mode === 'percent') return round((number * Number(sachetGrams)) / 100, 6);
  if (mode === 'mg') return round(number / 1000, 6);
  return round(number, 6);
}

/** กรัมต่อซอง → ค่าที่แสดงในโหมดนั้น · ตัวอย่าง: (2.5, 'percent', 10) → 25 · (0.25, 'mg', 10) → 250 */
export function inputFromGrams(grams, mode, sachetGrams) {
  if (grams === null || grams === undefined || grams === '') return '';
  if (mode === 'percent') return round((Number(grams) / Number(sachetGrams)) * 100, 4);
  if (mode === 'mg') return round(Number(grams) * 1000, 3);
  return round(Number(grams), 6);
}

/**
 * แต่ละแถว · ตัวอย่าง: ({ grams: 2.5, pricePerKg: 800 }, ซอง 10) → { percent: 25, costPerSachet: 2 }
 */
export function trialRowCalc({ grams, pricePerKg }, sachetGrams) {
  const gramsValue = Number(grams) || 0;
  const sachet = Number(sachetGrams) || 0;
  const hasPrice = pricePerKg !== null && pricePerKg !== undefined && pricePerKg !== '';
  return {
    percent: sachet > 0 ? round((gramsValue / sachet) * 100, 4) : 0,
    costPerSachet: hasPrice ? round((gramsValue * Number(pricePerKg)) / 1000, 4) : 0,
    missingPrice: !hasPrice,
  };
}

/**
 * สรุปทั้งสูตร (แบบ v1)
 * ตัวอย่าง: ซอง 10 g · [6.5 g × 130, 3.5 g × 400] · ผลิต 1,000 ซอง Loss 2% Markup 25%
 *   → รวม 10 g = 100% ขาด 0 · ต้นทุน 2.245 · ราคาแนะนำ 2.8063 · ใช้สารรวม 10,200 g · ต้นทุนรวม 2,289.90
 */
export function trialSummary(
  rows,
  { sachetGrams, produceQuantity = 0, lossPercent = 0, markupPercent = 0 }
) {
  const sachet = Number(sachetGrams) || 0;
  const lossFactor = 1 + (Number(lossPercent) || 0) / 100;
  let totalGrams = 0;
  let costPerSachet = 0;
  let missingPriceCount = 0;
  const groupGrams = {};
  for (const row of rows) {
    const grams = Number(row.grams) || 0;
    const calc = trialRowCalc(row, sachet);
    totalGrams += grams;
    costPerSachet += calc.costPerSachet;
    if (calc.missingPrice) missingPriceCount += 1;
    const group = row.group || 'Active';
    groupGrams[group] = round((groupGrams[group] ?? 0) + grams, 6);
  }
  totalGrams = round(totalGrams, 6);
  const percentTotal = sachet > 0 ? round((totalGrams / sachet) * 100, 4) : 0;
  costPerSachet = round(costPerSachet, 4);
  return {
    totalGrams,
    percentTotal,
    missingGrams: round(sachet - totalGrams, 6),
    isComplete: sachet > 0 && Math.abs(percentTotal - 100) <= 0.01,
    costPerSachet,
    pricePerSachet: round(costPerSachet * (1 + (Number(markupPercent) || 0) / 100), 4),
    totalProduceGrams: round(totalGrams * (Number(produceQuantity) || 0) * lossFactor, 4),
    totalCost: round(costPerSachet * (Number(produceQuantity) || 0) * lossFactor, 2),
    missingPriceCount,
    groupGrams,
  };
}

/**
 * ราคา/kg จากราคาล่าสุดต่อหน่วยสต็อก (ใช้ซื้อล่าสุดก่อน → มาตรฐาน)
 * ตัวอย่าง: 0.80 บาท/g → 800 · 130 บาท/kg → 130 · 0.001 บาท/mg → 1,000 · ชิ้น → null
 */
export function pricePerKgFromStockUnit(unitPrice, stockUnit, densityKgPerLiter = 1) {
  if (unitPrice === null || unitPrice === undefined) return null;
  const perKilogram = {
    kg: 1,
    g: 1000,
    mg: 1000000,
    l: 1 / Number(densityKgPerLiter || 1),
    ml: 1000 / Number(densityKgPerLiter || 1),
  }[stockUnit];
  return perKilogram ? round(Number(unitPrice) * perKilogram, 4) : null;
}

/**
 * แถวที่กรอก → รายการส่ง save_rd_trial() (แถวว่างทั้งแถวข้าม)
 * ตัวอย่าง: [{ group:'Active', materialId:'m1', grams:2.5, pricePerKg:'' }]
 *   → [{ group_name:'Active', material_id:'m1', free_name:null, grams_per_sachet:2.5, price_per_kg:null, … }]
 */
export function readTrialRows(rawRows) {
  const items = [];
  for (const [index, row] of rawRows.entries()) {
    const freeName = (row.freeName ?? '').trim();
    if (!row.materialId && !freeName && !row.grams) continue;
    const label = `รายการที่ ${index + 1}`;
    if (!row.materialId && !freeName)
      return { items, errorMessage: `${label}: เลือกสาร หรือพิมพ์ชื่อชั่วคราว` };
    if (!(Number(row.grams) > 0)) return { items, errorMessage: `${label}: กรอกปริมาณมากกว่า 0` };
    const hasPrice =
      row.pricePerKg !== '' && row.pricePerKg !== null && row.pricePerKg !== undefined;
    if (hasPrice && !(Number(row.pricePerKg) >= 0))
      return { items, errorMessage: `${label}: ราคา/kg ไม่ถูกต้อง` };
    items.push({
      group_name: row.group || 'Active',
      material_id: row.materialId || null,
      free_name: row.materialId ? null : freeName,
      supplier_name: (row.supplierName ?? '').trim() || null,
      grams_per_sachet: Number(row.grams),
      price_per_kg: hasPrice ? Number(row.pricePerKg) : null,
      notes: (row.notes ?? '').trim() || null,
    });
  }
  return { items, errorMessage: items.length ? null : 'เพิ่มสารอย่างน้อย 1 รายการ' };
}

/**
 * ปุ่มที่ทำได้ตามสถานะงาน
 * ตัวอย่าง: ทดลอง → เพิ่มรอบ · เปลี่ยนสถานะ · อนุมัติสูตร · ปิด · ลูกค้าอนุมัติ → ปิดได้อย่างเดียว
 */
export function rdProjectActions(project) {
  const open = !['customer_approved', 'closed'].includes(project.status);
  return {
    edit: project.status !== 'closed',
    addTrial: open,
    changeStatus: open,
    approve: open && Number(project.trial_count) > 0,
    close: project.status !== 'closed',
    requestDeduction: project.status !== 'closed',
  };
}

/** จำนวน BOM ที่จะได้ · ตัวอย่าง: (100 kg, 10 g) → 10,000 ซอง */
export function bomOutputUnits(batchKilograms, sachetGrams) {
  const batch = Number(batchKilograms);
  const sachet = Number(sachetGrams);
  if (!(batch > 0) || !(sachet > 0)) return 0;
  return Math.floor(round((batch * 1000) / sachet, 6));
}

/** จำนวนเบิกต่อสาร (กรัม) · ตัวอย่าง: (6.5 g, 200 ซอง, Loss 2%) → 1,326 g */
export function deductionGrams(gramsPerSachet, sachets, lossPercent = 0) {
  return round(Number(gramsPerSachet) * Number(sachets) * (1 + Number(lossPercent) / 100), 4);
}

/** ตัวเลือกตอนพิมพ์ใบสูตร (ชุด 26 คำตอบข้อ 4) — ค่าเริ่มต้น "ฉบับ Code" */
export const PRINT_NAME_MODES = Object.freeze([
  { value: 'code', label: 'ฉบับ Code' },
  { value: 'full', label: 'ฉบับเต็ม (ชื่อจริง)' },
]);

/**
 * ชื่อสารในตาราง/ใบพิมพ์
 * ตัวอย่าง: ({ material_code: 'M-0012', display_name: 'วิตามินซี' }, 'code') → "M-0012"
 *          ({ material_code: 'M-0012', display_name: 'วิตามินซี' }, 'full') → "M-0012 · วิตามินซี"
 *          ({ material_code: null, display_name: 'สารใหม่' }, 'code', 2) → "สารชั่วคราว 2" (ไม่เปิดชื่อจริง)
 */
export function trialItemLabel(item, mode = 'full', temporaryNumber = 1) {
  if (mode === 'code')
    return item.material_code ? item.material_code : `สารชั่วคราว ${temporaryNumber}`;
  return (
    [item.material_code, item.display_name].filter(Boolean).join(' · ') +
    (item.material_id ? '' : ' (ชั่วคราว)')
  );
}
