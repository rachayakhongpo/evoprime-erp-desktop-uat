# EVO Prime Desktop · อัปเดต Build 03

ชุดนี้ใช้ทับซอร์ส Build 02 และใช้ Worker กับ Supabase Sandbox เดิม

1. เปิด SQL Editor ของ Supabase Sandbox รัน `supabase/MIGRATIONS-31-employee-credentials.sql` หลังจากลงชุด 30 แล้ว
2. ที่ Supabase Sandbox ไปที่ **Edge Functions** แล้ว Deploy ฟังก์ชันชื่อ `create-employee` ใช้เนื้อหาจาก `supabase/functions/create-employee/index.ts` ฟังก์ชันตรวจ Bearer token และตำแหน่งผู้พัฒนาระบบก่อนสร้างบัญชี ใช้ service role เฉพาะฝั่ง Edge Function หากโปรเจกต์ใช้ JWT signing keys และด่าน Legacy JWT ของ Gateway ปฏิเสธ token ให้ปิดเฉพาะด่าน Legacy JWT ของฟังก์ชันนี้ ตัวฟังก์ชันยังตรวจ token ผ่าน Supabase Auth เองทุกครั้ง หากเคย Deploy `invite-employee` รุ่นเดิมไว้ใน Sandbox ให้เลิกใช้ฟังก์ชันนั้นเพื่อให้เหลือช่องทางสร้างบัญชีเดียวใน ERP
3. ใน Supabase **Authentication → URL Configuration** ตั้ง Site URL เป็น URL Worker และเพิ่ม Redirect URL สำหรับการกู้รหัสผ่าน
   - Site URL — `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev`
   - Redirect URL — `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev/?flow=recovery`
4. ตั้งค่า Custom SMTP ใน Supabase Sandbox สำหรับส่งอีเมลถึงพนักงานทั่วไป และปิดการสมัครเองใน Auth หากต้องการให้เปิดลิงก์กู้รหัสผ่านข้ามเครื่องได้ ให้แก้เทมเพลต **Reset password** เป็นลิงก์แบบ TokenHash ด้านล่าง เทมเพลตเดิมแบบ PKCE ให้เปิดในเบราว์เซอร์เดียวกับที่กดขออีเมล
5. แตก ZIP ทับโฟลเดอร์ repo Build 02 ที่มี `package.json` และ `wrangler.jsonc` จากนั้น commit และ push ให้ Cloudflare Build ใหม่

ตัวอย่างปุ่มในเทมเพลตอีเมล **Reset password**

```html
<p>ใช้ลิงก์นี้เพื่อตั้งรหัสผ่านใหม่สำหรับ EVO Prime ERP</p>
<a href="{{ .SiteURL }}/?flow=recovery&amp;token_hash={{ .TokenHash }}&amp;type=recovery">ตั้งรหัสผ่านใหม่</a>
```

## ตรวจหลัง Deploy

- เข้าด้วยผู้พัฒนาระบบ → **Organization & Admin → บัญชีพนักงานและสิทธิ์ → สร้างบัญชีพนักงาน** กรอกชื่อ อีเมล ตำแหน่ง และรหัสชั่วคราว 12 ตัวอักษรขึ้นไป แจ้งอีเมลและรหัสชั่วคราวแก่พนักงานโดยตรง
- เข้าด้วยบัญชีใหม่และรหัสชั่วคราว → ตั้งรหัสใหม่ → ออกจากระบบ แล้วเข้าด้วยรหัสใหม่อีกครั้ง บัญชีที่มีอยู่ก่อนอัปเดตยังใช้รหัสเดิมได้
- กดลืมรหัสผ่านจากหน้า Login ด้วยอีเมลของบัญชีทดสอบ เปิดลิงก์แล้วตั้งรหัสใหม่
- คลิกชื่อมุมบนขวา → บัญชีของฉัน → แก้ชื่อ ตรวจว่าแถบด้านบนแสดงชื่อใหม่ ลองเมนูเปลี่ยนรหัส ตั้งค่าระบบ และออกจากระบบ
- เปิดหน้าที่กำลังกรอกข้อมูล สลับไปแท็บอื่นแล้วกลับมา ตรวจว่าฟอร์มที่กำลังกรอกยังอยู่
