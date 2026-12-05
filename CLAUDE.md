# CLAUDE.md — คู่มือสำหรับ Claude Code ในโปรเจกต์นี้

> อ่านไฟล์นี้ก่อนทำงานทุกครั้ง และอ่าน `docs/BLUEPRINT.md` + `docs/DEVELOPER-GUIDE.md` ก่อนแตะโค้ดใด ๆ

## โปรเจกต์คืออะไร
ERP 2.0 ของ Evoprime — โรงงานรับจ้างผลิตอาหารเสริม (OEM) ในประเทศไทย ผลิตหลักแสนชิ้น/เดือน
สร้างใหม่ทั้งระบบเพื่อแทนระบบเดิม (v1.x ไฟล์เดียว + Supabase KV) ที่ไม่รองรับทีมใหญ่
เจ้าของโปรเจกต์ไม่ใช่โปรแกรมเมอร์ · ผู้ใช้คือพนักงานโรงงานทุกฝ่าย ใช้บนมือถือ/แท็บเล็ตหน้างาน

## สแต็กที่ตัดสินใจแล้ว (ห้ามเปลี่ยนโดยไม่ได้รับอนุมัติ)
- Frontend: Vite + JavaScript ธรรมดา (ES modules) ไม่ใช้ React/Vue — เพื่อให้คนดูแลต่อได้ง่าย
- Backend: Supabase Pro (PostgreSQL, Auth, Realtime, Storage, Edge Functions)
- Hosting: Cloudflare Pages (deploy อัตโนมัติจาก branch main)
- แจ้งเตือน: LINE Messaging API ผ่าน Supabase Edge Function
- ภาษา UI: ไทยทั้งหมด · ภาษาโค้ด: อังกฤษ · คอมเมนต์: ไทย

## กติกาที่ต้องรักษาเสมอ
1. โค้ดอ่านง่าย: 1 ไฟล์ = 1 เรื่อง · ชื่อสื่อความหมาย ไม่ย่อ · ทุกไฟล์มีหัวอธิบายภาษาไทย · กติกาธุรกิจทุกจุดมีคอมเมนต์ไทยพร้อมตัวอย่างตัวเลข
2. ข้อมูลเป็นแถวต่อแถว (ไม่ใช่ JSON ก้อนเดียว) · ยอดสต็อกทุกชนิดคำนวณจากตาราง movements เสมอ ห้ามเก็บยอดเป็น field ตายตัว
3. ความลับสูตร: ชื่อสารจริงและ % สูตร เห็นได้เฉพาะตำแหน่งที่กำหนดใน Blueprint หัวข้อ 11.2 — บังคับด้วย RLS/view ที่ฐานข้อมูล ไม่ใช่แค่ซ่อนใน UI
4. Code สาร = M-0001 เลขรันล้วน ไม่สื่อความ
5. ทุกการกระทำระบุผู้ทำ+เวลา (audit) · การอนุมัติบันทึกชื่อ เวลา อุปกรณ์
6. มือถือก่อน: ปุ่มสูง ≥44px · งานหน้างานจบใน 3-5 แตะ · ถ่ายรูปแนบได้ทุกจุดสำคัญ
7. ห้ามทำ migration ที่ทำลายข้อมูล · ทุก migration ต้องมี rollback
8. ทุก PR ต้องผ่านเทสต์ (`npm test`) และ `npm run lint` · bump เวอร์ชันใน `package.json` ทุกครั้งที่ merge เข้า main

## วิธีทำงาน
- รับงานทีละเฟส/โมดูลตาม `docs/BLUEPRINT.md` หัวข้อ 8 · เฟสปัจจุบันดูที่ `docs/STATUS.md`
- ก่อนสร้างหน้าจอใหม่ อ้างอิง mockup ที่เจ้าของโปรเจกต์ยืนยัน (ลิงก์ใน `docs/STATUS.md`)
- เมื่อมีจุดที่ Blueprint ไม่ระบุ: **อย่าเดา** — บันทึกคำถามไว้ใน PR description แล้วเลือกทางที่ปลอดภัยที่สุดไปก่อน
- บันทึกการตัดสินใจเชิงสถาปัตยกรรมใหม่ใน `docs/DECISIONS.md`
- commit message ภาษาไทย อธิบายว่า "แก้อะไร เพราะอะไร" เช่น `เพิ่มใบเบิกอัตโนมัติจาก BOM (เฟส 2) — แก้ปัญหาเบิกไม่เรียลไทม์`

## โครงโฟลเดอร์เป้าหมาย
```
src/
  app/            จุดเริ่ม, router, layout, งานของฉัน
  modules/        1 โฟลเดอร์ต่อโมดูล (customers, production-orders, planning, purchasing, warehouse, qc, production, packing, shipping, finance, accounting, rd, settings)
  shared/         ui components, api (supabase client), utils, constants
supabase/
  migrations/     SQL ทุกไฟล์มีคอมเมนต์ไทย
  functions/      Edge Functions (line-notify ฯลฯ)
docs/             เอกสารทั้งหมด
tests/            เทสต์อัตโนมัติ
```
