# EVO Prime Desktop · อัปเดต Build 08

1. ตรวจว่า Supabase โปรเจกต์ที่เลือกคือ Sandbox และรันชุด 32 เรียบร้อยแล้ว
2. รัน `supabase/MIGRATIONS-33-developer-workflow-access.sql` ใน SQL Editor ของ Sandbox
3. แตก ZIP ทับ repo ที่ลง Build 07 แล้ว commit และ push ให้ Cloudflare Build ใหม่
4. เข้าด้วยบัญชีผู้พัฒนาระบบ ใช้หน้าหลักเพื่อสร้างเอกสารหรือเปิดงาน ลองเพิ่ม แก้ และลบข้อมูลทดสอบที่ไม่มีรายการอ้างอิง

ผู้พัฒนาระบบใช้คำสั่งในแอปด้วยบัญชีจริง การลบข้อมูลหลักมีปุ่มยืนยันและยังบันทึก Audit Log ถ้าข้อมูลถูกอ้างอิง ให้ปิดใช้งานเพื่อเก็บประวัติ เอกสารที่ผ่าน Workflow จัดการผ่านคำสั่งยกเลิก/ย้อนรายการที่มีอยู่

## บริการเสริมของ Sandbox

LINE, Google Drive และการเก็บถาวรต้องมีบัญชีปลายทางสำหรับ Sandbox ก่อนเปิดใช้ หากต้องการทดสอบบริการใด ให้ Deploy Edge Function ของบริการนั้นจาก Build นี้ และตั้ง secrets ของ Sandbox ผู้ดูแลเว็บเพิ่มเฉพาะชื่อฟังก์ชันที่ตั้งค่าแล้วใน Cloudflare Build variable `VITE_UAT_EXTERNAL_FUNCTIONS` เช่น `line-notify,drive-sync` แล้ว Build ใหม่ การปล่อยค่าเป็นค่าว่างปิดการเรียกบริการเหล่านี้จากหน้าเว็บ
