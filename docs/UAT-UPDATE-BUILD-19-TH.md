# Build 19 — EVO PRIME ERP Sandbox

1. รันไฟล์ `supabase/REPAIR-BUILD-19-UAT.sql` ใน SQL Editor ของ Supabase Sandbox เพื่อให้ตรวจทะเบียนอีเมลจาก Supabase Auth
2. อัปเดต Edge Function `check-recovery-email` จากไฟล์ `supabase/functions/check-recovery-email/index.ts` ตั้ง **Verify JWT** เป็น Off สำหรับฟังก์ชันนี้เพื่อให้หน้าเข้าสู่ระบบเรียกได้ ตั้ง `ERP_UAT_ORIGIN` ให้ตรงกับ URL เว็บ Sandbox โดยเว้น / ท้าย URL
3. Deploy เว็บ Build 19 จากนั้นลองเข้าสู่ระบบด้วยอีเมลทดสอบที่ไม่มีบัญชี และลองด้วยบัญชีที่มีแต่รหัสผิด
4. ลบ `VITE_UAT_TURNSTILE_SITE_KEY` จาก Workers Build variables และ `TURNSTILE_SECRET_KEY` จาก Edge Function Secrets หากใช้กับ ERP นี้เพียงระบบเดียว เว็บ Build 19 ไม่โหลด widget หรือเรียกบริการ Turnstile

การแสดงข้อความแยกกรณีทำให้ผู้ที่เข้าถึงหน้าเข้าสู่ระบบสามารถตรวจว่าอีเมลใดลงทะเบียนไว้ได้ ให้ใช้การตั้งค่านี้เฉพาะ Sandbox ที่กำหนดไว้
