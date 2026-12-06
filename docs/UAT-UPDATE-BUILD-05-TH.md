# EVO Prime Desktop · อัปเดต Build 05

แตก ZIP ทับ repo ที่ลง Build 04 แล้ว commit และ push ให้ Cloudflare Build ใหม่

## ตั้งบัญชีผู้พัฒนาระบบใน Sandbox

1. ไปที่ Supabase Sandbox → Authentication → Users หากอีเมลที่จะใช้ยังไม่มีในรายการ กด Add user → Create new user ระบุอีเมลและรหัสผ่าน แล้วเลือก Auto Confirm User สำหรับบัญชีทดสอบ
2. เปิด `supabase/FIRST-DEVELOPER.sql` แก้ `your-developer-email@example.com` เป็นอีเมลนั้น แล้วรันทั้งไฟล์ใน SQL Editor ของ Sandbox
3. ออกจาก ERP แล้วเข้าด้วยอีเมลและรหัสผ่านของบัญชีดังกล่าว บัญชีหนึ่งมีได้หนึ่งตำแหน่ง หากต้องการเก็บบัญชีผู้บริหารเดิม ให้ใช้อีเมลแยกสำหรับนักพัฒนา

## เปลี่ยนอีเมลรีเซ็ตรหัสผ่าน

1. ไปที่ Supabase Sandbox → Authentication → Emails → Reset password
2. ตั้ง Subject เป็น **ตั้งรหัสผ่านใหม่สำหรับ EVO Prime ERP**
3. วาง HTML จาก `docs/PASSWORD-RECOVERY-EMAIL-TH.html` ในช่อง Message / Body และบันทึก
4. ตรวจว่า URL Configuration อนุญาต `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev/?flow=recovery` แล้วทดสอบจากหน้า ERP เทมเพลตลิงก์นี้ใช้ค่า RedirectTo จากหน้า ERP ซึ่งมี `?flow=recovery` อยู่แล้ว
5. ตรวจชื่อผู้ส่ง โลโก้ และปุ่มตั้งรหัสผ่านใหม่ในอีเมลจริง ไคลเอนต์อีเมลที่ปิดการโหลดภาพจะแสดงข้อความทางเลือก EVO Prime
