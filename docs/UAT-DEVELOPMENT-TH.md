# EVO PRIME ERP Desktop Edition — Development Build 01

ชุดนี้ใช้ตรวจ Desktop UI และระบบเดิมใน Sandbox การอนุมัติ UAT V1.0 ยังเปิดอยู่ เนื่องจาก Hybrid Permission, Developer Full Access และ Test As ยังไม่มีการผูกกับ API/RLS ในชุดนี้

## ติดตั้งเพื่อทดสอบ

1. ติดตั้ง Node.js 22 LTS และ Git แล้วแตก ZIP ลงโฟลเดอร์ใหม่ เปิด Terminal จากโฟลเดอร์ที่มี `package.json` แล้วรัน `npm ci`
2. หากต้องใช้ GitHub ให้สร้าง private repository สำหรับ Desktop Sandbox แล้วเริ่ม Git ใหม่จากไฟล์ใน ZIP ตรวจ `git status` และ `git remote -v` ก่อน push ห้ามใช้ remote ของระบบจริง
3. สร้าง Supabase project ใหม่สำหรับ Desktop UAT โดยเฉพาะ จด Project Reference จาก Dashboard ปิด public sign-up และใช้บัญชีและข้อมูลทดสอบเท่านั้น
4. ใน SQL Editor ของ project ใหม่นี้ รัน `supabase/ALL-MIGRATIONS.sql` แล้วตามด้วยไฟล์ `supabase/MIGRATIONS-*.sql` ตามหมายเลข ดูตารางชื่อไฟล์ใน README.md ฐานข้อมูลที่ลงชุดเดิมแล้วควรตรวจ migration history ก่อนรันเพิ่ม
5. สร้างบัญชีทดสอบใน Authentication → Users ด้วยอีเมลที่ทีมทดสอบควบคุม ตั้งรหัสผ่านชั่วคราวและยืนยันใน Dashboard สำหรับบัญชีผู้บริหารแรก ใช้ `supabase/FIRST-ADMIN.sql` โดยแทนที่อีเมลตามคอมเมนต์ในไฟล์ ผูก Profile สำหรับบัญชีอื่นกับ Auth User ID และเลือก position ตามฐานข้อมูลใน Sandbox ให้ตรงกับผู้ทดสอบ Developer ในชุดนี้ยังอ่านอย่างเดียวตาม migration เดิม
6. คัดลอก `.env.example` เป็น `.env.local` กรอก `VITE_UAT_SUPABASE_PROJECT_REF`, `VITE_SUPABASE_URL` และ `VITE_SUPABASE_PUBLISHABLE_KEY` โดยใช้ Supabase URL แบบมาตรฐานและคีย์ขึ้นต้น `sb_publishable_` ห้ามใช้ secret หรือ service role
7. รัน `npm run dev` เปิด URL ที่ Vite แสดง เข้าระบบด้วยบัญชี Sandbox ลอง Sidebar ที่ความกว้างอย่างน้อย 1100px แล้วตรวจเมนูมือถือที่ความกว้างต่ำกว่า 1100px ใช้บัญชีจริงของแต่ละตำแหน่งใน Sandbox สำหรับทดสอบการเปลี่ยนแปลงข้อมูล
8. รัน `npm test` และ `npm run build` หากมี PostgreSQL 15+ ใน PATH ให้รัน `npm run test:db` เพื่อทดสอบฐานข้อมูลชั่วคราว
9. สำหรับ Cloudflare ให้สร้าง Worker ใหม่ชื่อ `evoprime-erp-desktop-uat` ผูกเฉพาะ repo ทดสอบ กำหนด VITE build variables สามตัวเดิม ตรวจ Worker name และ Git remote ก่อน deploy ตั้ง Auth Site URL และ redirect URLs ให้ตรงกับ Sandbox เท่านั้น
10. ไม่ต้อง deploy Edge Functions หรือเปิด Webhook, Cron, SMTP, LINE และ Google Drive ของระบบจริงในชุดนี้ การเชิญจากหน้าแอปถูกปิดใน build นี้ ให้สร้างบัญชีจาก Authentication Dashboard
11. หากหน้าเข้าสู่ระบบแจ้งว่า Sandbox ตั้งค่าไม่ครบ ให้ตรวจ URL ตรงกับ Project Reference ไม่มี path หรือ slash ท้าย URL และคีย์ขึ้นต้น `sb_publishable_` จากนั้น restart Vite หรือ build ใหม่ ค่า VITE ใช้ตอน build
12. หากต้อง rollback ให้หยุดการทดสอบ สำรองข้อมูล Sandbox แล้วใช้ Cloudflare deployment ก่อนหน้าที่ชี้มายัง Sandbox เดิม การย้อน migration เดิมให้ใช้ไฟล์ใน `supabase/rollbacks/` ย้อนตามลำดับ พร้อมตรวจผลกระทบข้อมูลก่อนรัน

## ข้อจำกัดและรายการที่ต้องปิดก่อน UAT

- Matrix V1.0 มี 295 ขั้นตอนและมีค่า C/R รวม 188 ช่อง ชีตสิทธิ์เพิ่มเติมยังไม่ยืนยันสิทธิ์ดูข้อมูล ขอบเขตข้อมูล ระดับความลับ และวงเงินอนุมัติ ค่า N ใน Workflow Matrix ระบุการดำเนินขั้นตอน ไม่สามารถนำไปตัดสิทธิ์ดูข้อมูลโดยตรง
- Source เดิมมีการกำหนดสิทธิ์ใน route, RLS และ RPC หลายชุด ต้องเทียบตาม action และสถานะเอกสารก่อนเปลี่ยนสิทธิ์ การเพิ่ม Developer Full Access หรือ Test As ต้องบังคับตัวตนที่มีผลจริงทั้งใน RPC, RLS, Storage และ audit
- View As เดิมเลือกตำแหน่งได้ ขอบเขตการจำลองรายบุคคลยังไม่พร้อม
- Guard ฝั่งแอปตรวจ URL ให้ตรงกับ Project Reference ที่กำหนดและบล็อกปลายทางเดิมที่พบในซอร์ส ต้องตรวจการแยกโครงการจริงด้วยการตั้งค่า Cloudflare และ Supabase เอง
- ยังไม่มี SQL Migration ใหม่สำหรับ Hybrid Permission ไฟล์ SQL รวมถูกสร้างใหม่จาก migration เดิมเพื่อให้ใช้ได้กับชุดทดสอบข้ามระบบปฏิบัติการ
- ใช้รายการทดสอบที่แนบเพื่อบันทึกผล ช่อง Blocked ในรายการ Matrix ใช้กับสิทธิ์ที่ยังรอยืนยันหรือยังไม่ได้พัฒนา

## ผลตรวจ Development Build 01

| รายการ | ผล |
| --- | --- |
| ติดตั้ง dependency | `npm ci` ผ่านบน Node.js 24.22.3 |
| Vite Build | ผ่าน มีคำเตือน JavaScript bundle เกิน 500 kB |
| Vitest | 592 ผ่านจาก 46 ไฟล์ |
| Sandbox Guard | 6 tests ผ่าน ครอบคลุมค่าหาย URL ไม่ตรง ปลายทางเดิม คีย์ผิดประเภท URL เลียนแบบ และค่าที่ถูกต้อง |
| ESLint ไฟล์ JS ที่แก้ | ผ่าน |
| Lint ทั้ง repository | ESLint ผ่าน ส่วน Prettier รายงานรูปแบบจากไฟล์ต้นฉบับจำนวนมาก |
| Database / RLS | ยังไม่ยืนยัน สภาพแวดล้อมไม่อนุญาตให้ PostgreSQL เปิด Unix socket หลังจากติดตั้ง binary สำหรับทดสอบ |
| Cloudflare / Supabase live | ยังไม่ทดสอบ |
| UI ใน browser พร้อมข้อมูล | ยังไม่ทดสอบ |
