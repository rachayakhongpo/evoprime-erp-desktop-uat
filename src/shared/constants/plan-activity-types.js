/**
 * ชนิดกิจกรรมบนกระดานแผน + สี (ตาม mockup 03: สารเข้า/เบิก = เขียวน้ำทะเล · ผสม/บรรจุ = ม่วง · แพ็ค/ส่ง = ทอง · คิวชน = แดง)
 * กติกาสำคัญ: code ต้องตรงกับ check ของ plan_activities.activity_type ใน migration 202611241020
 */
export const PLAN_ACTIVITY_TYPES = Object.freeze({
  dispense_weigh: { label: 'เบิก + ชั่ง', color: 'var(--color-teal)' },
  mixing: { label: 'ผสม', color: 'var(--color-purple)' },
  filling: { label: 'บรรจุ', color: 'var(--color-purple)' },
  packing: { label: 'แพ็ค → FG', color: 'var(--color-gold)' },
  shipping: { label: 'ส่ง', color: 'var(--color-gold)' },
});

export const CONFLICT_COLOR = 'var(--color-red)';

export const PLAN_ACTIVITY_STATUSES = Object.freeze({
  planned: { label: 'ตามแผน', tone: 'neutral' },
  in_progress: { label: 'กำลังทำ', tone: 'purple' },
  done: { label: 'เสร็จแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

export const PLAN_ACTIVITY_TYPE_OPTIONS = Object.entries(PLAN_ACTIVITY_TYPES).map(
  ([value, type]) => ({
    value,
    label: type.label,
  })
);
