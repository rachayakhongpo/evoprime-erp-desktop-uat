# วิธีติดตั้งอัปโหลดไฟล์ปิดเดือนเข้า Google Drive (Edge Function "drive-sync") — ไม่ต้องใช้ CLI

บริษัทใช้ **Gmail ธรรมดา (ไม่มี Google Workspace)** → ใช้ **แบบ ก** · แบบ ข เก็บไว้เผื่ออนาคตมี Workspace
ทำครั้งเดียว ประมาณ 30 นาที · ทำหลังรัน `supabase/MIGRATIONS-19-report-audit-drive-answers.sql`

> **กุญแจทุกตัวอยู่ใน Supabase secrets เท่านั้น** — ห้ามใส่ในโค้ด/ไฟล์ `.env` ของเว็บ/แชต/อีเมล

ภาพรวม (แบบ ก):
```
ปิดเดือนใน ERP ──▶ Edge Function drive-sync (refresh token ใน secrets)
        ──▶ Gmail ของบริษัท › ไดรฟ์ของฉัน › "ERP Evoprime – FlowAccount" (ระบบสร้างเอง) › 2026-11 › ไฟล์ทั้งชุด
        ──▶ LINE "ไฟล์เดือน พ.ย. 69 พร้อม (อยู่ใน Google Drive แล้ว)"
แชร์โฟลเดอร์ "ERP Evoprime – FlowAccount" ให้สำนักงานบัญชี **ครั้งเดียว** → เห็นทุกเดือนอัตโนมัติ
```
- สิทธิ์ที่ขอคือ `drive.file` = ระบบเห็น/แก้ได้ **เฉพาะไฟล์ที่ระบบสร้างเอง** (ไม่เห็นไฟล์อื่นใน Drive ของบริษัท)
- ไฟล์ใช้พื้นที่ของ Gmail นั้น (ฟรี 15 GB · ไฟล์ชุดเดือนละไม่ถึง 1 MB)
- แนะนำใช้ Gmail กลางของบริษัท (เช่น บัญชีที่ใช้ LINE OA/Supabase) ไม่ใช่ Gmail ส่วนตัวของพนักงาน

---

## แบบ ก — Gmail ธรรมดา (ใช้แบบนี้)

### ขั้นที่ 1 — สร้างโปรเจกต์ใน Google Cloud (ฟรี)
1. เปิด https://console.cloud.google.com ด้วย **Gmail ของบริษัท** → มุมซ้ายบน **เลือกโปรเจกต์ → โปรเจกต์ใหม่** ชื่อ `evoprime-erp` → สร้าง แล้วเลือกโปรเจกต์นี้
2. เมนู **API และบริการ → ไลบรารี** → ค้น `Google Drive API` → **เปิดใช้**

### ขั้นที่ 2 — หน้าขอความยินยอม (OAuth consent screen)
1. เมนู **API และบริการ → หน้าจอขอความยินยอม OAuth** (หรือ **Google Auth Platform**) → **เริ่มต้น**
   - ชื่อแอป `ERP Evoprime` · อีเมลสนับสนุน = Gmail บริษัท · ผู้ชม (Audience) **ภายนอก (External)** · อีเมลติดต่อ = Gmail บริษัท → สร้าง
2. หัวข้อ **การเข้าถึงข้อมูล (Data access) → เพิ่มหรือนำขอบเขตออก** → พิมพ์ `https://www.googleapis.com/auth/drive.file` → เพิ่ม → บันทึก
3. หัวข้อ **การสร้างแบรนด์ (Branding)** → กรอกให้ครบ (ไม่ครบ = ปุ่ม Publish app กดไม่ได้ ขึ้น "complete your configuration on the Branding page")
   - App name `ERP Evoprime` · User support email = Gmail บริษัท
   - App home page = ที่อยู่เว็บ ERP จริง (ค่าเดียวกับ `APP_URL` ของ LINE) · Application privacy policy link = ที่อยู่เว็บ ERP เดียวกัน
   - Authorized domains = **โดเมนหลักส่วนท้ายเท่านั้น** ไม่มี `https://` ไม่มี `www.` ไม่มีชื่อแอปข้างหน้า
     (เว็บ `https://evoprime-erp.<บัญชี>.workers.dev` → ใส่ `<บัญชี>.workers.dev` · Google บอกค่าที่ถูกในบรรทัด "Missing domain: …")
   - Developer contact information = Gmail บริษัท
   - **ไม่ต้องใส่โลโก้ (App logo)** — ใส่แล้ว Google จะบังคับให้ส่งแอปไปตรวจ → **Save**
4. หัวข้อ **ผู้ชม (Audience)** → **เผยแพร่แอป (Publish app)** → ยืนยัน → สถานะต้องเป็น **ใช้งานจริง (In production)**
   - **สำคัญ**: ถ้าค้างที่ "ทดสอบ (Testing)" กุญแจจะหมดอายุใน 7 วัน — ห้ามใช้วิธีเพิ่ม Test users แทน
   - `drive.file` เป็นขอบเขตไม่อ่อนไหว ไม่ต้องรอ Google ตรวจแอป

### ขั้นที่ 3 — สร้างรหัสไคลเอ็นต์ (Client ID)
1. หัวข้อ **ไคลเอ็นต์ (Clients) → สร้างไคลเอ็นต์** → ประเภท **เว็บแอปพลิเคชัน** → ชื่อ `ERP drive-sync`
2. **URI การเปลี่ยนเส้นทางที่ได้รับอนุญาต** → เพิ่ม `https://developers.google.com/oauthplayground` → สร้าง
3. คัดลอก **รหัสไคลเอ็นต์ (Client ID)** และ **รหัสลับไคลเอ็นต์ (Client secret)** (ใช้ขั้นที่ 4-5)

### ขั้นที่ 4 — ขอ refresh token ครั้งเดียว (OAuth Playground)
1. เปิด https://developers.google.com/oauthplayground
2. รูปเฟือง ⚙ มุมขวาบน → ติ๊ก **Use your own OAuth credentials** → วาง Client ID / Client secret → ปิดหน้าต่าง
3. ซ้ายมือ ช่อง **Input your own scopes** → พิมพ์ `https://www.googleapis.com/auth/drive.file` → **Authorize APIs**
4. เลือก **Gmail ของบริษัท** → ขึ้น "Google ยังไม่ได้ยืนยันแอปนี้" → **ขั้นสูง → ไปที่ ERP Evoprime (ไม่ปลอดภัย)** → **อนุญาต**
   (เป็นแอปของบริษัทเอง ปลอดภัย — ขึ้นเพราะไม่ได้ส่งให้ Google ตรวจ)
5. กลับมาหน้า Playground ขั้นที่ 2 → **Exchange authorization code for tokens** → คัดลอก **Refresh token**

### ขั้นที่ 5 — ใส่กุญแจใน Supabase secrets
Supabase Dashboard → โปรเจกต์ `bpzosysetgbwpuxaepts` → **Edge Functions → Secrets → Add new secret**

| Name (พิมพ์ให้ตรง) | Value |
|---|---|
| `GOOGLE_OAUTH_CLIENT_ID` | Client ID จากขั้นที่ 3 |
| `GOOGLE_OAUTH_CLIENT_SECRET` | Client secret จากขั้นที่ 3 |
| `GOOGLE_OAUTH_REFRESH_TOKEN` | Refresh token จากขั้นที่ 4 |

→ **Save** (ถ้าเคยตั้ง `GOOGLE_SERVICE_ACCOUNT_JSON` / `GOOGLE_DRIVE_FOLDER_ID` จาก PR #24 ให้ลบทิ้ง)

### ขั้นที่ 6 — ติดตั้ง/อัปเดตฟังก์ชัน
1. **Edge Functions** → ถ้ายังไม่มี: **Deploy a new function → Via Editor** ชื่อ **`drive-sync`** · ถ้ามีแล้ว: คลิก `drive-sync` → **Code**
2. วางโค้ดล่าสุดจาก `supabase/functions/drive-sync/index.ts` (GitHub → **Copy raw file**) → **Deploy**
3. **Details** → ปิด **Verify JWT** → Save

### ขั้นที่ 7 — ทดสอบ + แชร์โฟลเดอร์ให้สำนักงานบัญชี
1. ERP (ผู้บริหาร/การเงิน) → **บัญชี → ปิดเดือน** → เดือนที่ปิดแล้ว 🔒 → **อัปโหลด Google Drive**
2. ขึ้นลิงก์ **โฟลเดอร์หลัก "ERP Evoprime – FlowAccount"** → เปิด (login Gmail บริษัท) → ต้องเห็นโฟลเดอร์ `2026-11` และไฟล์ครบ
3. คลิกขวาโฟลเดอร์ **ERP Evoprime – FlowAccount → แชร์** → ใส่อีเมลสำนักงานบัญชี → สิทธิ์ **ผู้มีสิทธิ์อ่าน** → ส่ง (ทำครั้งเดียว)
4. ต่อไป: กด **ปิดเดือน** แล้วระบบอัปโหลดให้อัตโนมัติ + LINE แจ้ง · ปิดซ้ำหลังปลดล็อก = `2026-11 รอบ 2`

### ขั้นที่ 8 — โฟลเดอร์เก็บถาวร (คำตอบ PR #26 ข้อ 5 · ทำหลังรัน `supabase/MIGRATIONS-21-executive-switch-drive-archive.sql`)
ใช้ **Gmail บริษัทและกุญแจชุดเดียวกับขั้นที่ 1-5** ไม่ต้องตั้งอะไรเพิ่ม
1. อัปเดตโค้ด **`drive-sync`** และ **`audit-archive`** เป็นเวอร์ชันล่าสุด (ขั้นที่ 6 · และ `docs/DEPLOY-AUDIT-ARCHIVE.md` ขั้นที่ 1)
2. ERP (ผู้บริหาร) → **ตั้งค่า → ประวัติการแก้ไข → อายุเก็บ + ไฟล์เก็บถาวร → อัปโหลดเข้า Google Drive**
3. ระบบสร้างโฟลเดอร์ **"ERP Evoprime – เก็บถาวร"** ใน Drive ของ Gmail บริษัท แล้วจำไว้:
   ```
   ERP Evoprime – เก็บถาวร        ← ห้ามแชร์ให้สำนักงานบัญชี (มีค่าก่อน/หลังที่อาจมีชื่อสารจริง/สูตร)
     └ audit-log/                 ← audit-2021-11.jsonl.gz … (สำเนาจาก Storage อัตโนมัติหลังเก็บถาวรทุกเดือน)
   ```
   - ยังไม่มีเดือนเก่ากว่าอายุเก็บ (ปกติจนระบบใช้ครบ 5 ปี) → ขึ้น "ไฟล์เก็บถาวรอยู่ใน Google Drive ครบแล้ว" และยังไม่สร้างโฟลเดอร์
   - เดือนถัดไปทำเอง: cron `audit-archive` เก็บถาวร → ส่งต่อ `drive-sync` (ใช้ `CRON_SECRET` เดิม)
4. แบบ ข (Workspace): ต้องตั้ง secret `GOOGLE_DRIVE_ARCHIVE_FOLDER_ID` = โฟลเดอร์ **แยก** ที่ไม่ได้แชร์ให้สำนักงานบัญชี

### ขั้นที่ 9 — เก็บถาวรรายเดือนทั้งหมด (คำตอบ PR #27 · ทำหลังรัน `supabase/MIGRATIONS-22-drive-monthly-archive.sql`)
ใช้ Gmail บริษัทและกุญแจชุดเดิม · โฟลเดอร์ **ไม่แชร์ใคร**
```
ERP Evoprime – เก็บถาวร
  ├ reports/       reports-2026-11.xlsx       รายงานเดือน (ผลิต ของเสีย ส่งตรงเวลา สต็อก ใช้สารจริง QC + ตัวเลข Dashboard)
  ├ bom-formulas/  bom-formulas-2026-11.xlsx  สูตร/BOM ทุกเวอร์ชัน (ชื่อสารจริง + % สูตร)
  ├ backup/        backup-2026-11.xlsx        สำรองข้อมูลทั้งระบบ 1 ชีตต่อตาราง
  ├ attachments/   2026-11/erp-attachments/…  รูป/ไฟล์แนบ (ทีละ 25 ไฟล์ต่อรอบ)
  └ audit-log/     audit-2021-11.jsonl.gz
```
1. อัปเดตโค้ด **`drive-sync`** เป็นเวอร์ชันล่าสุด (ขั้นที่ 6)
2. Supabase → **Integrations → Cron → Create job**
   - Name `drive-archive-daily` · Schedule `15 20 * * *` (ทุกวัน 03:15 เวลาไทย)
   - Type **Supabase Edge Function** → Method **POST** → Function **drive-sync**
   - HTTP Headers: `x-cron-secret` = ค่า `CRON_SECRET` เดิม · Body `{"action":"monthly"}` → **Create**
   - ทุกวัน: ทำไฟล์เดือนที่แล้วที่ยังไม่มี (มีแล้วข้าม · ล้มลองใหม่วันถัดไป) + audit ค้าง + ไฟล์แนบใหม่ 25 ไฟล์
3. ทดสอบ: ERP (ผู้บริหาร) → **ตั้งค่า → เก็บถาวร Google Drive → เก็บถาวรตอนนี้** → ต้องเห็น 3 ไฟล์ "อยู่ใน Drive แล้ว"
   - ทำเดือนย้อนหลัง: เลือก "เดือนย้อนหลัง" แล้วกด (สำรองข้อมูล/สูตร = ภาพ ณ วันที่กด)
   - ไฟล์แนบเก่าเยอะ: ระบบทยอยวันละ 25 ไฟล์ · อยากเร็วขึ้นกด "เก็บถาวรตอนนี้" ซ้ำได้

### แก้ปัญหา (แบบ ก)
| อาการ | สาเหตุ / วิธีแก้ |
|---|---|
| "ยังไม่ได้ตั้งค่า Google Drive …" | ขั้นที่ 5 ยังไม่ครบ / ชื่อ secret พิมพ์ผิด |
| "ขอสิทธิ์ Google (refresh token หมดอายุ/ถูกยกเลิก …)" | แอปยังเป็น Testing (ขั้นที่ 2 ข้อ 3-4) หรือมีคนยกเลิกสิทธิ์ใน myaccount.google.com → ทำขั้นที่ 4 ใหม่แล้วแก้ secret |
| "…(Google ตอบ 403) … accessNotConfigured" | ยังไม่ได้เปิด Google Drive API (ขั้นที่ 1 ข้อ 2) |
| "…(Google ตอบ 403) … storageQuotaExceeded" | Gmail เต็ม 15 GB → ลบไฟล์อื่น/ซื้อพื้นที่ |
| ลบโฟลเดอร์หลักทิ้ง | ระบบสร้างใหม่ให้อัตโนมัติรอบถัดไป → ต้องแชร์ให้สำนักงานบัญชีใหม่ |
| 401 "กรุณาเข้าสู่ระบบ" | ปิด Verify JWT (ขั้นที่ 6 ข้อ 3) |
| ไฟล์เก็บถาวร "Drive ไม่สำเร็จ" | ดูข้อความในหน้า audit · กด "อัปโหลดเข้า Google Drive" ซ้ำได้ (ไฟล์ชื่อเดิม = อัปเดต ไม่ซ้ำ) |
| สำรองข้อมูล "ไม่สำเร็จ" (หมดเวลา) | ข้อมูลเยอะจนเกินเวลาฟังก์ชัน → กด "เก็บถาวรตอนนี้" อีกครั้ง (ทำเฉพาะที่ยังไม่สำเร็จ) · ถ้ายังไม่ผ่านแจ้งผู้พัฒนาให้แบ่งไฟล์ |
| "GOOGLE_DRIVE_ARCHIVE_FOLDER_ID" | แบบ Workspace เท่านั้น — ตั้งโฟลเดอร์เก็บถาวรแยก (ขั้นที่ 8 ข้อ 4) |

---

## แบบ ข — Google Workspace (ถ้าบริษัทมี Workspace ในอนาคต)
ใช้ **service account + ไดรฟ์ที่แชร์** (service account ไม่มีพื้นที่ของตัวเอง ใช้กับ Gmail ธรรมดาไม่ได้)
1. Google Cloud (ขั้นที่ 1 แบบ ก) → **IAM และผู้ดูแลระบบ → บัญชีบริการ → สร้าง** `erp-drive-sync` → **คีย์ → เพิ่มคีย์ → JSON** (ดาวน์โหลด)
2. Google Drive → **ไดรฟ์ที่แชร์ → ใหม่** → สร้างโฟลเดอร์ `FlowAccount` → คัดลอก Folder ID จาก URL (ส่วนหลัง `/folders/`)
3. ไดรฟ์ที่แชร์ → **จัดการสมาชิก** → เพิ่มอีเมลบัญชีบริการ สิทธิ์ **ผู้จัดการเนื้อหา**
4. Supabase secrets: `GOOGLE_SERVICE_ACCOUNT_JSON` (วางทั้งไฟล์ .json) · `GOOGLE_DRIVE_FOLDER_ID` · **ลบ** `GOOGLE_OAUTH_REFRESH_TOKEN` (ถ้ามี refresh token ระบบจะใช้แบบ ก ก่อน)
5. ลบไฟล์ .json ออกจากเครื่อง → ทดสอบเหมือนขั้นที่ 7

---
### สำหรับนักพัฒนา (มี CLI)
```
npx supabase secrets set GOOGLE_OAUTH_CLIENT_ID=... GOOGLE_OAUTH_CLIENT_SECRET=... GOOGLE_OAUTH_REFRESH_TOKEN=...
npx supabase functions deploy drive-sync --no-verify-jwt
```
