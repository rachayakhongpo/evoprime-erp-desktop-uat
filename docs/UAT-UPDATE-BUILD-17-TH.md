# ติดตั้ง Build 17 ใน EVO PRIME ERP Sandbox

1. วางไฟล์ทับโครงการ Build 16 จากนั้นเปิด SQL Editor ของ **Supabase Sandbox** แล้วรัน `supabase/REPAIR-BUILD-17-UAT.sql` เพื่อคืนแถวข้อมูลบริษัทหากหายและเตรียมฟังก์ชันตรวจอีเมล คำสั่งจะเก็บค่าข้อมูลบริษัทที่มีอยู่
2. ใน **Supabase → Edge Functions** deploy หรืออัปเดต **create-employee** จาก `supabase/functions/create-employee/index.ts` ให้ตรงกับโปรเจกต์ Supabase ที่เว็บ UAT ใช้งาน
3. ใน **Cloudflare Turnstile** สร้าง widget สำหรับ hostname `evoprime-erp-desktop-uat.rachayakhongpo.workers.dev`
4. ใน **Supabase → Edge Functions → Secrets** ตั้ง `ERP_UAT_ORIGIN` เป็น `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev` โดยไม่มี / ต่อท้าย แล้วตั้ง `TURNSTILE_SECRET_KEY` ด้วย Secret key ของ widget
5. Deploy **check-recovery-email** จาก `supabase/functions/check-recovery-email/index.ts` ให้เรียกได้จากหน้าลืมรหัสผ่านก่อนเข้าสู่ระบบ โดยตั้ง **Verify JWT** ของฟังก์ชันนี้เป็น Off ฟังก์ชันจะตรวจ token Turnstile กับ Cloudflare ทุกครั้งก่อนค้นหาอีเมล
6. ตั้ง `VITE_UAT_TURNSTILE_SITE_KEY` เป็น Site key ของ widget ใน **Cloudflare Workers → Build variables** แล้ว push และ build ใหม่

ถ้ายังไม่ได้ตั้ง Site key หน้าเดิมยังส่งคำขอรีเซ็ตผ่าน Supabase Auth ตามปกติ การแยกผลว่ามีอีเมลหรือไม่จะเริ่มทำงานเมื่อครบข้อ 1, 3–6

## ตรวจหลังอัปเดต

- ใช้บัญชีนักพัฒนาเปิด **ข้อมูลบริษัท** และลองบันทึกด้วยข้อมูลทดสอบ
- ใช้บัญชีนักพัฒนาสร้างบัญชีพนักงานทดสอบ หากยังขึ้นว่าติดต่อบริการไม่ได้ ให้ดู **Edge Functions → create-employee → Invocations/Logs** และตรวจ URL โปรเจกต์ที่กำหนดใน Build variable ของ Workers
- ใช้บัญชีทดสอบอีกบัญชี ปิดสิทธิ์ **อนุญาตให้เข้าใช้งาน** แล้วลองเข้าสู่ระบบ → ต้องไปหน้า **บัญชีนี้ถูกปิดการใช้งาน** เมื่อกด **กลับไปเข้าสู่ระบบ** จะออกจากเซสชันและกลับหน้าล็อกอิน
- ทดสอบลืมรหัสผ่านด้วยอีเมลที่มีและไม่มีบัญชี → เคสแรกส่งลิงก์ เคสหลังแสดงข้อความว่าไม่พบอีเมล
