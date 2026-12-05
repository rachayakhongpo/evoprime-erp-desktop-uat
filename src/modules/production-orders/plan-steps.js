/**
 * ขั้นที่ต้องลงแผนของใบสั่งผลิต (เจ้าของโปรเจกต์ขอข้อความช่วยในส่วน "กำหนดการ")
 * กติกาสำคัญ: ใบสั่งผลิต 1 ใบควรลงแผนครบ 5 ขั้นตามลำดับ เบิก+ชั่ง → ผสม → บรรจุ → แพ็ค → ส่ง
 *   ลงแผนทีละขั้นด้วยมือ (ปุ่ม "ลงแผนอัตโนมัติ" ไว้พิจารณาภายหลัง — DECISIONS 2569-11-27)
 * ตัวอย่าง: ลงแล้ว เบิก+ชั่ง และ ผสม → ยังไม่ลง: บรรจุ แพ็ค ส่ง
 */
export const REQUIRED_PLAN_STEPS = ['dispense_weigh', 'mixing', 'filling', 'packing', 'shipping'];

// ชื่อสั้นของขั้น (ตามที่เจ้าของโปรเจกต์เขียน) — ไม่ใช้ป้ายการ์ดเพราะ "แพ็ค → FG" อ่านเหมือนมีขั้นเพิ่ม
const STEP_SHORT_NAMES = {
  dispense_weigh: 'เบิก+ชั่ง',
  mixing: 'ผสม',
  filling: 'บรรจุ',
  packing: 'แพ็ค',
  shipping: 'ส่ง',
};

export const PLAN_STEPS_HELP = `ลงแผนให้ครบ 5 ขั้น: ${REQUIRED_PLAN_STEPS.map((step) => STEP_SHORT_NAMES[step]).join(' → ')}`;

/** ขั้นที่ยังไม่ได้ลง (ไม่นับการ์ดที่ยกเลิก) เรียงตามลำดับขั้น */
export function missingPlanSteps(activities) {
  const planned = new Set(
    activities
      .filter((activity) => activity.status !== 'cancelled')
      .map((activity) => activity.activity_type)
  );
  return REQUIRED_PLAN_STEPS.filter((step) => !planned.has(step));
}

/** ข้อความสรุป ตัวอย่าง: ['filling','shipping'] → "ยังไม่ลง: บรรจุ, ส่ง" · [] → "ลงแผนครบ 5 ขั้นแล้ว" */
export function describeMissingSteps(missingSteps) {
  if (missingSteps.length === 0) return 'ลงแผนครบ 5 ขั้นแล้ว';
  return `ยังไม่ลง: ${missingSteps.map((step) => STEP_SHORT_NAMES[step]).join(', ')}`;
}
