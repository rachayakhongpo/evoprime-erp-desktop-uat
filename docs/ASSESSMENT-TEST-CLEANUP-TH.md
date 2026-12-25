# ลบแบบประเมินทดสอบใน Supabase Sandbox

ระบุอีเมล **ผู้ส่งแบบประเมิน** และเดือนที่ต้องการตรวจ ตัวอย่างใช้วันที่ 1 ธ.ค. 2026
ถ้าบัญชีนี้มีทั้งข้อมูลจริงและข้อมูลทดสอบในเดือนเดียวกัน ให้จำกัดตาม `subject_id` เพิ่มก่อนลบ

## ตรวจรายการใน SQL Editor

```sql
with scope as (
  select id from auth.users where lower(email) = lower('test@example.com')
)
select 'แบบปัจจุบัน' as source, reviewer_id, subject_id, period_start
from public.employee_assessment_responses
where reviewer_id in (select id from scope) and period_start = date '2026-12-01'
union all
select 'แบบเดิม', reviewer_id, subject_id, period_start
from public.employee_assessments
where reviewer_id in (select id from scope) and period_start = date '2026-12-01'
union all
select 'เช็กลิสต์ตนเองเดิม', reviewer_id, reviewer_id, period_start
from public.employee_self_checklists
where reviewer_id in (select id from scope) and period_start = date '2026-12-01'
order by source, subject_id;
```

## ลบเมื่อยืนยันว่าทุกรายการในขอบเขตเป็นข้อมูลทดสอบ

ใช้ค่า `reviewer_id` จากผลตรวจและวันเริ่มเดือนเดียวกัน สำรองรายการก่อนลบหากต้องการเก็บคำตอบเดิม หากต้องลบเพียงบางคน ให้เพิ่มเงื่อนไข `subject_id` ในสองคำสั่งแรก และข้ามคำสั่งเช็กลิสต์ถ้าไม่ต้องการลบแบบประเมินตนเอง

```sql
begin;

select set_config('erp.cleanup_test_reviewer', '00000000-0000-0000-0000-000000000000', true);
select set_config('erp.cleanup_test_month', '2026-12-01', true);

delete from public.employee_assessment_responses
where reviewer_id = current_setting('erp.cleanup_test_reviewer')::uuid
  and period_start = current_setting('erp.cleanup_test_month')::date;

delete from public.employee_assessments
where reviewer_id = current_setting('erp.cleanup_test_reviewer')::uuid
  and period_start = current_setting('erp.cleanup_test_month')::date;

delete from public.employee_self_checklists
where reviewer_id = current_setting('erp.cleanup_test_reviewer')::uuid
  and period_start = current_setting('erp.cleanup_test_month')::date;

commit;
```

หลังลบ ให้โหลดหน้าประเมินและหน้ารายงานรอบเดือนเดิมอีกครั้ง
