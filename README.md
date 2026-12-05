> สำหรับชุด Desktop Development Build ให้เริ่มจาก [คู่มือ Sandbox](docs/UAT-DEVELOPMENT-TH.md)

# ERP 2.0 — EVO PRIME

ระบบบริหารโรงงานผลิตอาหารเสริม OEM: ขาย → วางแผน → จัดซื้อ → รับของ/QC → เบิก/ผลิต → แพ็ค/FG → จัดส่ง → เก็บเงิน
ใช้งานบนมือถือ/แท็บเล็ตหน้างาน อนุมัติเรียลไทม์ แจ้งเตือน LINE OA

## เอกสารสำคัญ (อ่านตามลำดับ)
1. `CLAUDE.md` — กติกาการทำงานกับ Claude Code และกติกาที่ห้ามละเมิด
2. `docs/BLUEPRINT.md` — แผนออกแบบทั้งระบบ (ฉบับที่ผู้บริหารอนุมัติ 4 พ.ย. 2569)
3. `docs/ARCHITECTURE.md` — สถาปัตยกรรม โมดูล ตารางข้อมูล
4. `docs/DEVELOPER-GUIDE.md` — มาตรฐานการเขียนโค้ด
5. `docs/DECISIONS.md` — บันทึกการตัดสินใจ
6. `docs/STATUS.md` — สถานะงานปัจจุบันและเฟสที่กำลังทำ

## เริ่มพัฒนาในเครื่อง
ต้องมี Node.js 20 ขึ้นไป
```
npm install
cp .env.example .env    # มีค่า Supabase URL / publishable key ให้แล้ว
npm run dev             # เปิด http://localhost:5173
```

| คำสั่ง | ทำอะไร |
|---|---|
| `npm run dev` | เปิดเว็บในเครื่อง แก้โค้ดแล้วหน้าเว็บเปลี่ยนทันที |
| `npm test` | เทสต์กติกาธุรกิจ (หน่วยบรรจุ ต้นทุน BOM Code สาร ความลับสูตรฝั่ง UI) |
| `npm run test:db` | เทสต์ migration + RLS ความลับสูตรบน PostgreSQL ชั่วคราว (ต้องติดตั้ง PostgreSQL 15+) |
| `npm run lint` | ตรวจโค้ด (ESLint) และรูปแบบ (Prettier) |
| `npm run format` | จัดรูปแบบโค้ดอัตโนมัติ |
| `npm run build` | สร้างไฟล์เว็บจริงไว้ที่ `public/` |

## โครงโฟลเดอร์
```
src/app/          จุดเริ่ม, router, layout, หน้างานของฉัน
src/modules/      1 โฟลเดอร์ต่อโมดูล (ตาม docs/ARCHITECTURE.md)
src/shared/       ui, api (supabase client), utils (กติกาธุรกิจ), constants
static/           ไฟล์ที่คัดลอกไปเว็บตรง ๆ (ไอคอน ฯลฯ)
public/           ผลลัพธ์ build — ไม่เก็บใน git ห้ามแก้ด้วยมือ
supabase/migrations/  SQL สร้างตาราง/สิทธิ์ (รันตามลำดับชื่อไฟล์)
supabase/rollbacks/   SQL ถอย migration แต่ละไฟล์
tests/unit/       เทสต์ JavaScript (Vitest)
tests/db/         เทสต์ฐานข้อมูล
```

## Deploy (Cloudflare Workers — static assets)
Merge เข้า branch `main` → Cloudflare build และเผยแพร่อัตโนมัติภายใน 1-2 นาที
เลขเวอร์ชันแสดงในหน้า "ตั้งค่า" ของระบบ ใช้ตรวจว่าอัปเดตสำเร็จ

### ตั้งค่าใน Cloudflare (ทำครั้งเดียว)
Cloudflare Dashboard → **Workers & Pages** → เลือกโปรเจกต์ → **Settings** → **Build**
1. **Build configuration**
   - Build command: `npm run build`
   - Deploy command: `npx wrangler deploy`
   - Non-production branch deploy command: `npx wrangler preview` (ค่าเริ่มต้นของ Cloudflare) — ได้ URL preview ทุก PR · ต้องมีบล็อก `"previews": {}` ใน `wrangler.jsonc` (ใส่ไว้แล้ว)
   - Root directory: `/`
2. **Variables and secrets** (ในหัวข้อ Build — **ไม่ใช่** Variables ของ runtime ด้านบน เพราะ Vite ฝังค่าตอน build)
   | ชื่อ | ค่า |
   |---|---|
   | `VITE_SUPABASE_URL` | `https://<sandbox-project-ref>.supabase.co` |
   | `VITE_SUPABASE_PUBLISHABLE_KEY` | `sb_publishable_t-hA5sat33xvWwzHqPPK8A_Wu-VQnt0` |
   ตั้งเป็นแบบข้อความธรรมดา (Text) ได้ เพราะ publishable key เปิดเผยได้ตามออกแบบ
3. `wrangler.jsonc` สั่ง `npm run build` ก่อน deploy ให้เองแล้ว (กันลืมตั้ง Build command) — ถ้าตั้ง Build command ไว้ด้วย จะ build ซ้ำ 1 รอบ ไม่เป็นปัญหา
4. ชื่อ Worker ใน Cloudflare ต้องตรงกับ `"name"` ใน `wrangler.jsonc` (`evoprime-erp`) ถ้าเปลี่ยนชื่อใน Cloudflare ต้องแก้ไฟล์ให้ตรงกันด้วย
5. เปลี่ยนค่าตัวแปรแล้ว ต้องสั่ง build ใหม่ (Deployments → Retry/Redeploy) จึงมีผล

> ห้ามใส่ **secret key / service_role key** ของ Supabase ในตัวแปร `VITE_*` เด็ดขาด — ค่าเหล่านี้ติดไปกับเว็บที่ทุกคนโหลดได้

## ฐานข้อมูล (Supabase)
### รัน migration
**วิธีที่ 1 — SQL Editor (ไม่ต้องติดตั้งอะไร แนะนำสำหรับเจ้าของโปรเจกต์)**
1. Supabase Dashboard → **SQL Editor** → New query
2. เปิดไฟล์ `supabase/ALL-MIGRATIONS.sql` บน GitHub → ปุ่ม Copy raw file → วาง → **Run**
3. ขึ้น "Success. No rows returned" = เสร็จ
   - ทั้งไฟล์อยู่ใน transaction เดียว: ถ้าขึ้น error จะไม่มีอะไรถูกบันทึก แจ้งข้อความ error ให้ทีมพัฒนาแล้วรันใหม่ได้
   - ถ้าเคยรันไปแล้ว ไฟล์จะหยุดเองพร้อมข้อความ "รัน migration ชุดนี้ไปแล้ว" ไม่สร้างซ้ำ

**วิธีที่ 2 — Supabase CLI (สำหรับนักพัฒนา)**
```
npx supabase login
npx supabase link --project-ref bpzosysetgbwpuxaepts
npx supabase db push
```
ใช้ได้ทั้งสองวิธี แต่ใช้วิธีเดียวต่อ migration ชุดเดียวกัน (ไฟล์รวมบันทึกเลข migration ไว้ให้ CLI รู้แล้ว)

**ไฟล์รวมแบ่งเป็นชุด — รันตามลำดับ ชุดละครั้งเดียว:**
| ชุด | ไฟล์ | เนื้อหา | สถานะบน Supabase จริง |
|---|---|---|---|
| 1 | `supabase/ALL-MIGRATIONS.sql` | ผู้ใช้/ตำแหน่ง ข้อมูลหลัก BOM ต้นทุน ความลับสูตร | รันแล้ว 24 พ.ย. 2569 |
| 2 | `supabase/MIGRATIONS-02-orders-planning.sql` | เลขเอกสาร PO ลูกค้า ใบสั่งผลิต ตารางงานรวม แผนจองสาร | รันแล้ว 25 พ.ย. 2569 |
| 3 | `supabase/MIGRATIONS-03-bom-formula-reschedule.sql` | หน้าแก้สูตร BOM แบบ v1.11 (Loss/น้ำหนักต่อซอง) · คำขอเลื่อนแผน | รันแล้ว 27 พ.ย. 2569 |
| 4 | `supabase/MIGRATIONS-04-purchasing.sql` | ใบขอซื้อ ใบสั่งซื้อ อนุมัติ PO นัดของเข้า ราคาซื้อล่าสุด | รันแล้ว 27 พ.ย. 2569 |
| 5 | `supabase/MIGRATIONS-05-inventory.sql` | Lot · stock movements · รับของ · QC รับเข้า · คลัง/WIP/FG · ปรับยอด · รูปแนบ (Storage) | รันแล้ว 27 พ.ย. 2569 |
| 6 | `supabase/MIGRATIONS-06-requisitions.sql` | เลขเอกสารปี ค.ศ. · อนุมัติส่งออก FG · รับเข้าไม่มี PO · ใบเบิกวัตถุดิบ | รันแล้ว 27 พ.ย. 2569 |
| 7 | `supabase/MIGRATIONS-07-requisition-rounds.sql` | ใบเบิกส่งมอบหลายรอบ · สร้างล่วงหน้า N วันทำการ · ซื้อเงินสดอัปเดตราคาซื้อล่าสุด | รันแล้ว 27 พ.ย. 2569 |
| 8 | `supabase/MIGRATIONS-08-production.sql` | ผลิต 3 ขั้น ชั่ง → ผสม → บรรจุ · QC ระหว่างผลิต · การชิม · รายงานปัญหา | รันแล้ว 27 พ.ย. 2569 |
| 9 | `supabase/MIGRATIONS-09-production-answers.sql` | เลข Batch แบบ B-2611-004-2 · ชั่งไม่ต้องรอ QC · ตัดบรรจุภัณฑ์อัตโนมัติ | รันแล้ว 27 พ.ย. 2569 |
| 10 | `supabase/MIGRATIONS-10-batch-close.sql` | ปิด Batch · Yield · ของเสีย · Lot WIP-FG รอแพ็ค · ต้นทุนจริง · ใบสั่งผลิตผลิตครบ | รันแล้ว 1 ธ.ค. 2569 |
| 11 | `supabase/MIGRATIONS-11-packing-shipping-billing.sql` | แพ็ค → Lot FG + QR · ใบส่งของ + อนุมัติปล่อย · ใบวางบิล/รับเงิน · ตำแหน่งการเงิน | รันแล้ว 1 ธ.ค. 2569 |
| 12 | `supabase/MIGRATIONS-12-payments-autoclose-bom-deduction.sql` | รับเงินหลายงวด · ปิด PO/ใบสั่งผลิตอัตโนมัติ · ตัดเศษรอแพ็ค · ตัดสต็อค BOM+FIFO | รันแล้ว 2 ธ.ค. 2569 |
| 13 | `supabase/MIGRATIONS-13-flowaccount-master-data.sql` | บัญชีโรงงาน A: ผู้ติดต่อ CU/SP + ฟิลด์ FlowAccount · ผังบัญชี · หมวดค่าใช้จ่าย · บันทึกส่งออก | รันแล้ว 2 ธ.ค. 2569 |
| 14 | `supabase/MIGRATIONS-14-expenses-payables.sql` | บัญชีโรงงาน B: ค่าใช้จ่าย · อนุมัติเกินวงเงิน · บิลซื้อจาก PO อัตโนมัติ · จ่าย Supplier หลายงวด · อายุหนี้ · ส่งออกค่าใช้จ่าย | รันแล้ว 2 ธ.ค. 2569 |
| 15 | `supabase/MIGRATIONS-15-finance-reports-month-close.sql` | บัญชีโรงงาน C: ส่งออกรายการขาย · รายงานรับ-จ่าย/ยอดยกมา · Dashboard · ปิดเดือน + ล็อก · ผู้รับเงินทั่วไป · คืนของรอปรับบิล | รันแล้ว 2 ธ.ค. 2569 |
| 16 | `supabase/MIGRATIONS-16-line-notifications.sql` | เฟส 4: LINE แจ้งเตือนจริง · กลุ่ม · เหตุการณ์→กลุ่ม · คิว+ประวัติ · สรุปรายวัน (ติดตั้งต่อ: docs/DEPLOY-LINE-NOTIFY.md) | รันแล้ว 2 ธ.ค. 2569 |
| 17 | `supabase/MIGRATIONS-17-search-tags-trace.sql` | เฟส 4: ค้นหากลาง · แท็กเอกสาร · ย้อนรอย Lot · ข้อความ LINE 100 ตัวอักษร · ผู้จัดการอ่านประวัติ LINE | รันแล้ว 2 ธ.ค. 2569 |
| 18 | `supabase/MIGRATIONS-18-reports-audit-drive.sql` | เฟส 4: รายงาน 5 แบบ · audit log ถาวร + อุปกรณ์/IP · สถานะ Google Drive (ติดตั้งต่อ: docs/DEPLOY-GOOGLE-DRIVE.md) | ดู docs/STATUS.md |
| 19 | `supabase/MIGRATIONS-19-report-audit-drive-answers.sql` | คำตอบ PR #24: Google Drive แบบ Gmail · ส่งตรงเวลาตามวันออกรถ · เกณฑ์ใช้สารตั้งค่าได้ · audit เก็บ 5 ปี + ไฟล์เก็บถาวร (docs/DEPLOY-AUDIT-ARCHIVE.md) | ดู docs/STATUS.md |

แต่ละไฟล์ตรวจเองว่าชุดก่อนหน้ารันแล้ว และชุดตัวเองยังไม่เคยรัน ถ้าไม่ใช่จะหยุดพร้อมบอกเหตุผล (ไม่มีอะไรเปลี่ยน)
· ขึ้นว่า "รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ" แปลว่าครั้งก่อนสำเร็จแล้ว (ไฟล์บันทึกเลขชุดเฉพาะตอนสำเร็จทั้งไฟล์) ไม่ต้องทำอะไรเพิ่ม

> นักพัฒนา: แก้/เพิ่มไฟล์ใน `supabase/migrations/` แล้วรัน `npm run build:sql` ทุกครั้ง — `npm test` จะแดงถ้าไฟล์รวมไม่ตรง
> migration ใหม่ต้องใส่ในชุด (`SQL_EDITOR_BUNDLES` ใน `scripts/build-all-migrations.js`) · ชุดที่รันบนฐานข้อมูลจริงแล้วห้ามแก้ ให้เพิ่มชุดใหม่

ถอย migration: ดู `supabase/rollbacks/README.md`

### ตั้งผู้บริหารคนแรก
ผู้ใช้ใหม่ทุกคนเริ่มแบบ "ยังไม่มีตำแหน่ง" (ไม่เห็นข้อมูลใด ๆ) และมีแต่ผู้บริหารที่กำหนดตำแหน่งให้คนอื่นได้ ผู้บริหารคนแรกจึงต้องตั้งเองครั้งเดียว:
1. Supabase Dashboard → **Authentication → Users → Add user → Create new user** (อีเมล + รหัสผ่าน · ติ๊ก Auto Confirm User)
2. เปิด `supabase/FIRST-ADMIN.sql` → แก้อีเมลในบรรทัดที่มีลูกศร `←` (บรรทัดเดียว)
3. SQL Editor → New query → วางทั้งไฟล์ → **Run** → ตารางผลลัพธ์ต้องแสดงอีเมลพร้อมตำแหน่ง `executive`

ผู้บริหารคนที่ 2-3 ใช้ไฟล์เดิม เปลี่ยนอีเมลแล้วรันอีกครั้ง (รันซ้ำได้ปลอดภัย)

### ตั้งค่า Login ใน Supabase (ทำครั้งเดียว)
Supabase Dashboard → **Authentication**
1. **Sign In / Providers** (หรือ Settings) → ปิด **Allow new users to sign up** และตั้ง **Minimum password length = 8**
   พนักงานทุกคนสร้างโดยผู้บริหาร (Authentication → Users → Add user) คนนอกจึงไม่ควรสมัครเองได้
   (ถึงสมัครได้ก็ไม่เห็นข้อมูล เพราะยังไม่มีตำแหน่ง แต่ปิดไว้ปลอดภัยกว่า)
2. **URL Configuration**
   - **Site URL**: URL เว็บจริง เช่น `https://evoprime-erp.<ชื่อบัญชี>.workers.dev`
   - **Redirect URLs**: เพิ่ม `https://evoprime-erp.<ชื่อบัญชี>.workers.dev/?flow=recovery`
     (ลิงก์ "ลืมรหัสผ่าน" ในอีเมลจะพากลับมาที่นี่ ถ้าไม่เพิ่ม ลิงก์จะใช้ไม่ได้)
     ถ้าจะทดสอบบน URL preview ของ PR ให้เพิ่ม URL นั้นด้วย

### พนักงานใหม่
**วิธีใหม่ (แนะนำ):** ตั้งค่า → ผู้ใช้และตำแหน่ง → **+ เพิ่มพนักงาน** (ต้อง deploy Edge Function ครั้งแรกตาม `docs/DEPLOY-EDGE-FUNCTIONS.md`)

**วิธีเดิม (สำรอง):**
1. ผู้บริหาร: Authentication → Users → Add user → Create new user (ติ๊ก Auto Confirm User) แจ้งอีเมล+รหัสผ่านให้พนักงาน
2. พนักงาน login ได้ทันที แต่จะเห็นหน้า "ยังเข้าใช้งานไม่ได้" จนกว่าจะได้ตำแหน่ง
3. ผู้บริหารกำหนดตำแหน่ง (ตอนนี้ผ่าน SQL Editor · หน้าจัดการผู้ใช้จะมาพร้อม mockup):
   ```sql
   update public.profiles set position_code = 'warehouse', full_name = 'ชื่อ นามสกุล'
   where id = (select id from auth.users where email = 'อีเมลพนักงาน');
   ```
   รหัสตำแหน่ง: executive · factory_manager · planner · purchasing · warehouse · qc · production · packing · assistant · rd
4. พนักงานกด "ตรวจสอบอีกครั้ง" → เข้าใช้งานได้

## บัญชีบริการ
GitHub (โค้ด) · Cloudflare Workers (เว็บ) · Supabase Pro (ฐานข้อมูล/Login/รูป) · LINE OA (แจ้งเตือน)
รายละเอียดการตั้งค่าอยู่ใน "คู่มือตั้งค่าบัญชีบริการ-ERP2.docx" (เก็บนอก repo) — ห้ามใส่ token/secret ใน repo
(publishable key ของ Supabase ไม่ใช่ secret จึงอยู่ใน `.env.example` ได้)

<!-- deploy 24 พ.ย. -->
#   e v o p r i m e - e r p - d e s k t o p - u a t  
 