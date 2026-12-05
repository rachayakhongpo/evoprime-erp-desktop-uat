# วิธีติดตั้งแจ้งเตือน LINE (Edge Function "line-notify") — ไม่ต้องใช้ CLI

ทำครั้งเดียว ประมาณ 30 นาที ต้องมี: บัญชี LINE ของบริษัท · สิทธิ์ Supabase Dashboard · บัญชีผู้บริหารใน ERP
ทำหลังรัน `supabase/MIGRATIONS-16-line-notifications.sql` แล้ว

> **กุญแจทุกตัวอยู่ใน Supabase secrets เท่านั้น** (Channel access token, Channel secret, CRON_SECRET)
> ห้ามใส่ในโค้ด ห้ามใส่ในไฟล์ `.env` ของเว็บ ห้ามส่งในแชต — Edge Function อ่านจาก secrets ตอนทำงาน

ภาพรวม:
```
หน้าเว็บ ERP ──(เหตุการณ์)──▶ ตาราง notifications (ปิดชื่อสารจริง · กันซ้ำ)
                                   │
              Edge Function line-notify (ใช้ token จาก secrets) ──▶ LINE กลุ่ม 5 กลุ่ม
                                   ▲
           Supabase Cron: 08:00 สรุปงานค้าง · ทุก 15 นาที ลองส่งที่ล้มใหม่
```

---

## ขั้นที่ 1 — สร้างบอท LINE (LINE Official Account + Messaging API)
1. เปิด https://manager.line.biz → login ด้วย LINE ของบริษัท → **สร้างบัญชี LINE OA** ชื่อ `ERP Evoprime` (หมวดธุรกิจเลือกตามจริง)
2. ในบัญชี OA ที่สร้าง → **ตั้งค่า** (มุมขวาบน) → **Messaging API** → **ใช้ Messaging API** → เลือก Provider (สร้างใหม่ชื่อ `Evoprime`) → ตกลง
3. **ตั้งค่า → ตั้งค่าการตอบกลับ**: ปิด **ข้อความตอบกลับอัตโนมัติ** และ **ข้อความทักทาย** · เปิด **Webhook**
4. **ตั้งค่า → ตั้งค่าบัญชี** → หัวข้อแชตกลุ่ม: เลือก **อนุญาตให้บัญชีเข้าร่วมแชตกลุ่ม**

## ขั้นที่ 2 — เอากุญแจจาก LINE Developers
1. เปิด https://developers.line.biz/console → เลือก Provider `Evoprime` → ช่อง (Channel) `ERP Evoprime`
2. แท็บ **Basic settings** → หัวข้อ **Channel secret** → กด **คัดลอก** (เก็บไว้ใช้ขั้นที่ 3 — อย่าวางในแชต)
3. แท็บ **Messaging API** → ล่างสุด **Channel access token (long-lived)** → กด **Issue** → คัดลอก

## ขั้นที่ 3 — ใส่กุญแจใน Supabase secrets
1. Supabase Dashboard → โปรเจกต์ `bpzosysetgbwpuxaepts` → เมนูซ้าย **Edge Functions** → **Secrets**
2. กด **Add new secret** ทีละตัว:

| Name (พิมพ์ให้ตรง) | Value |
|---|---|
| `LINE_CHANNEL_ACCESS_TOKEN` | Channel access token จากขั้นที่ 2 ข้อ 3 |
| `LINE_CHANNEL_SECRET` | Channel secret จากขั้นที่ 2 ข้อ 2 |
| `APP_URL` | ที่อยู่เว็บ ERP จริง เช่น `https://evoprime-erp.xxx.workers.dev` (ไม่ต้องมี / ท้าย) — ใช้ทำลิงก์ในข้อความ |
| `CRON_SECRET` | ข้อความสุ่มยาว ๆ ที่ตั้งเอง เช่น กดสุ่มรหัสผ่าน 32 ตัวจากโปรแกรมจัดการรหัสผ่าน (ใช้ซ้ำในขั้นที่ 6) |

3. กด **Save** (ไม่ต้องใส่ `SUPABASE_SERVICE_ROLE_KEY` — Supabase ใส่ให้อัตโนมัติ)

## ขั้นที่ 4 — ติดตั้งฟังก์ชัน
1. **Edge Functions** → **Deploy a new function** → **Via Editor**
2. ชื่อฟังก์ชัน **`line-notify`** (ต้องตรงทุกตัวอักษร) → ลบโค้ดตัวอย่าง
3. เปิดไฟล์ `supabase/functions/line-notify/index.ts` บน GitHub → **Copy raw file** → วาง → **Deploy function**
4. คลิกฟังก์ชัน `line-notify` → **Details** → ปิด **Verify JWT** → Save
   (ฟังก์ชันตรวจผู้เรียกเอง: พนักงานที่ login · ผู้บริหาร · cron ที่มี CRON_SECRET · ลายเซ็น LINE)
5. คัดลอก **URL ของฟังก์ชัน** (รูปแบบ `https://bpzosysetgbwpuxaepts.supabase.co/functions/v1/line-notify`)

## ขั้นที่ 5 — ตั้ง Webhook (ให้ระบบรู้ Group ID เอง ไม่ต้องหา)
1. LINE Developers → ช่อง `ERP Evoprime` → แท็บ **Messaging API** → **Webhook URL** → **Edit** → วาง URL จากขั้นที่ 4 ข้อ 5 → **Update**
2. กด **Verify** → ต้องขึ้น **Success** · เปิดสวิตช์ **Use webhook**
3. ในแอป LINE: เปิดกลุ่ม **ERP-ผู้บริหาร** → เชิญ (Invite) บัญชี `ERP Evoprime` เข้ากลุ่ม · ทำซ้ำอีก 4 กลุ่ม:
   **ERP-วางแผน-จัดซื้อ · ERP-คลัง-QC · ERP-ผลิต-แพ็ค · ERP-จัดส่ง**
4. ถ้าบอทอยู่ในกลุ่มก่อนตั้ง webhook: พิมพ์ข้อความอะไรก็ได้ในกลุ่มนั้น 1 ครั้ง ระบบจะเห็นกลุ่ม

## ขั้นที่ 6 — ตั้งเวลา (สรุป 08:00 + ลองส่งใหม่)
1. Supabase Dashboard → **Integrations** → **Cron** → ถ้ายังไม่เปิด กด **Enable pg_cron** (และ pg_net ถ้าถาม)
2. **Create job** งานที่ 1:
   - Name: `line-daily-summary`
   - Schedule: `0 1 * * *` (ตี 1 เวลาโลก = **08:00 เวลาไทย** ทุกวัน)
   - Type: **Supabase Edge Function** → Method **POST** → Function **line-notify**
   - HTTP Headers: เพิ่ม `x-cron-secret` = ค่า CRON_SECRET จากขั้นที่ 3
   - HTTP Request Body: `{"action":"daily_summary"}` → **Create**
3. **Create job** งานที่ 2 (ส่งข้อความที่ล้มซ้ำ):
   - Name: `line-retry` · Schedule: `*/15 * * * *` (ทุก 15 นาที)
   - เหมือนงานที่ 1 แต่ Body: `{"action":"dispatch"}`

## ขั้นที่ 7 — ตั้งค่าใน ERP (ผู้บริหาร)
1. เข้า ERP ด้วยบัญชีผู้บริหาร → **ตั้งค่า** → **การแจ้งเตือน LINE**
2. แท็บ **กลุ่ม**: แต่ละกลุ่ม เลือก Group ID จาก "กลุ่มที่บอทเข้าร่วม" (หรือวาง Group ID เอง ขึ้นต้น `C` + 32 ตัว) → **บันทึก** → กด **ทดสอบส่ง** → ต้องเห็นข้อความในกลุ่ม LINE
3. แท็บ **เหตุการณ์**: เปิด/ปิด และเลือกกลุ่มปลายทางทีละเหตุการณ์ (ค่าเริ่มต้นเปิดทุกเหตุการณ์)
4. แท็บ **ประวัติ**: ดูข้อความที่ส่ง/ล้ม · กด **ส่งใหม่** · ดู **โควตาข้อความเดือนนี้** · กด **ดูตัวอย่างสรุปวันนี้** / **ส่งสรุปตอนนี้**

## แก้ปัญหา
| อาการ | สาเหตุ / วิธีแก้ |
|---|---|
| ประวัติขึ้น "ข้าม — ยังไม่ได้ตั้ง Group ID" | ขั้นที่ 7 ข้อ 2 ยังไม่ได้เลือก Group ID ของกลุ่มที่เหตุการณ์นั้นผูกไว้ |
| ส่งล้ม 401 | Channel access token ผิด/หมดอายุ → Issue ใหม่ (ขั้นที่ 2 ข้อ 3) แล้วแก้ secret (ขั้นที่ 3) |
| ส่งล้ม 400 "The property, 'to', in the request body is invalid" | Group ID ผิด หรือบอทถูกเตะออกจากกลุ่ม → เชิญบอทใหม่ แล้วเลือก Group ID ใหม่ |
| ส่งล้ม 429 | ข้อความเกินโควตาของเดือน (ดูมิเตอร์) → อัปเกรดแพ็กเกจ LINE OA หรือปิดเหตุการณ์ที่ไม่จำเป็น |
| กลุ่มไม่ขึ้นใน "กลุ่มที่บอทเข้าร่วม" | Webhook ยังไม่ Success (ขั้นที่ 5) · ปิด Verify JWT (ขั้นที่ 4 ข้อ 4) · พิมพ์ข้อความในกลุ่ม 1 ครั้ง |
| ไม่มีสรุป 08:00 | ตรวจงาน Cron (ขั้นที่ 6) · CRON_SECRET ตรงกันทั้งสองที่ · ไม่มีงานค้างเลยวันนั้น = ไม่ส่ง (ตั้งใจ) |
| Edge Functions → Logs ขึ้น "ยังไม่ได้ตั้ง LINE_CHANNEL_ACCESS_TOKEN" | ขั้นที่ 3 ยังไม่ครบ |

> ค่าใช้จ่าย LINE: นับข้อความต่อผู้รับ (ส่ง 1 ข้อความเข้ากลุ่ม 6 คน = 6 ข้อความ — Blueprint 5)
> ดูยอดใช้/โควตาได้ที่แท็บประวัติ ถ้าใกล้เต็มให้ปิดเหตุการณ์ที่ไม่จำเป็นก่อน

---
### สำหรับนักพัฒนา (มี CLI)
```
npx supabase secrets set LINE_CHANNEL_ACCESS_TOKEN=... LINE_CHANNEL_SECRET=... APP_URL=... CRON_SECRET=...
npx supabase functions deploy line-notify --no-verify-jwt
```
