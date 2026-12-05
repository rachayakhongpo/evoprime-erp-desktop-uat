# วิธีติดตั้ง Edge Function "invite-employee" (ปุ่ม "+ เพิ่มพนักงาน") — ไม่ต้องใช้ CLI

> ฟังก์ชันแจ้งเตือน LINE (`line-notify`) ดู `docs/DEPLOY-LINE-NOTIFY.md` · อัปโหลด Google Drive (`drive-sync`) ดู `docs/DEPLOY-GOOGLE-DRIVE.md` · เก็บถาวร audit (`audit-archive`) ดู `docs/DEPLOY-AUDIT-ARCHIVE.md`
> **อัปเดต 2.0.0-phase4.1:** โค้ดใหม่รองรับตำแหน่งการเงิน/บัญชี — ทำขั้นที่ 1 ซ้ำด้วยโค้ดล่าสุด

ทำทั้งหมดใน Supabase Dashboard ผ่านเบราว์เซอร์ ใช้เวลาประมาณ 10 นาที ทำครั้งเดียว
(ถ้าแก้โค้ดฟังก์ชันภายหลัง ให้ทำขั้นที่ 1 ซ้ำด้วยโค้ดใหม่)

> ทำไมต้องเป็น Edge Function: การสร้าง login ให้คนอื่นต้องใช้ **service role key** (กุญแจระดับผู้ดูแล)
> ซึ่งห้ามอยู่ในหน้าเว็บเด็ดขาด — Edge Function รันบนเซิร์ฟเวอร์ของ Supabase และมี key นี้ให้อัตโนมัติ
> ไม่ต้องคัดลอก key ไปไว้ที่ไหนเลย

---

## ขั้นที่ 1 — สร้างฟังก์ชัน
1. เปิด Supabase Dashboard → เลือกโปรเจกต์ `bpzosysetgbwpuxaepts`
2. เมนูซ้าย **Edge Functions** → ปุ่ม **Deploy a new function** → เลือก **Via Editor**
3. ช่องชื่อฟังก์ชัน (Function name) พิมพ์ **`invite-employee`** (ต้องตรงทุกตัวอักษร)
4. ลบโค้ดตัวอย่างในช่องแก้ไขออกทั้งหมด
5. เปิดไฟล์ `supabase/functions/invite-employee/index.ts` บน GitHub → ปุ่ม **Copy raw file** → วางในช่องแก้ไข
6. กด **Deploy function** → รอจนขึ้นสถานะ Deployed (ไม่กี่วินาที)

## ขั้นที่ 2 — ตั้งค่าการตรวจ token
ฟังก์ชันตรวจเองแล้วว่าผู้เรียกเป็นผู้บริหาร จึงปิดการตรวจซ้ำของ Supabase ได้ (โปรเจกต์นี้ใช้ publishable key แบบใหม่)
1. Edge Functions → คลิก **invite-employee** → แท็บ **Details** (หรือ Settings)
2. หัวข้อ **Verify JWT** / **Enforce JWT verification** → **ปิด** → Save
   - ถ้าเปิดไว้แล้วกดเพิ่มพนักงานขึ้น 401 "Invalid JWT" ให้กลับมาปิดตรงนี้

## ขั้นที่ 3 — แก้แม่แบบอีเมล (สำคัญ — ไม่ทำแล้วลิงก์ในอีเมลจะใช้ไม่ได้)
ลิงก์แบบใหม่ใช้ได้ทุกเครื่อง (ผู้บริหารเชิญจากคอม พนักงานเปิดอีเมลในมือถือได้)

1. เมนูซ้าย **Authentication** → **Emails** (หรือ Email Templates)
2. แท็บ **Invite user** → ช่อง Subject ใส่ `เชิญเข้าใช้งาน ERP 2.0 · Evoprime` → ช่อง Message body ลบของเดิม แล้ววาง:
   ```html
   <h2>เชิญเข้าใช้งาน ERP 2.0 · Evoprime</h2>
   <p>ผู้บริหารเพิ่มคุณเป็นพนักงานในระบบแล้ว กดปุ่มด้านล่างเพื่อตั้งรหัสผ่าน</p>
   <p><a href="{{ .SiteURL }}/?flow=invite&token_hash={{ .TokenHash }}&type=invite">ตั้งรหัสผ่านและเข้าใช้งาน</a></p>
   <p>ลิงก์ใช้ได้ครั้งเดียว ถ้าหมดอายุให้แจ้งผู้บริหาร หรือกด "ลืมรหัสผ่าน?" ที่หน้าเข้าสู่ระบบ</p>
   ```
   กด **Save**
3. แท็บ **Reset Password** → ช่อง Subject ใส่ `ตั้งรหัสผ่านใหม่ ERP 2.0` → ช่อง Message body วาง:
   ```html
   <h2>ตั้งรหัสผ่านใหม่ ERP 2.0</h2>
   <p>กดปุ่มด้านล่างเพื่อตั้งรหัสผ่านใหม่ (ถ้าคุณไม่ได้ขอ ไม่ต้องทำอะไร)</p>
   <p><a href="{{ .SiteURL }}/?flow=recovery&token_hash={{ .TokenHash }}&type=recovery">ตั้งรหัสผ่านใหม่</a></p>
   ```
   กด **Save**
4. ตรวจว่า **Authentication → URL Configuration → Site URL** เป็น URL เว็บจริง (ตั้งไว้แล้วตอนทำ Login)

## ขั้นที่ 4 — ระบบส่งอีเมล (SMTP)
บริการอีเมลในตัวของ Supabase **ส่งได้เฉพาะอีเมลของสมาชิกทีมในโปรเจกต์ และจำกัดจำนวนต่อชั่วโมง**
ถ้าจะเชิญพนักงานทั่วไป ต้องตั้ง SMTP ของบริษัทเอง:
1. **Authentication** → **SMTP Settings** (หรือ Emails → SMTP) → เปิด **Enable Custom SMTP**
2. กรอกข้อมูลจากผู้ให้บริการอีเมล (เช่น Google Workspace, Resend, SendGrid): Host · Port · Username · Password · Sender email · Sender name `ERP 2.0 Evoprime`
3. Save → ลองกด "ลืมรหัสผ่าน?" ด้วยอีเมลตัวเองเพื่อทดสอบ

## ขั้นที่ 5 — ทดสอบ
1. เข้าเว็บด้วยบัญชีผู้บริหาร → **ตั้งค่า** → **ผู้ใช้และตำแหน่ง** → **+ เพิ่มพนักงาน**
2. กรอกชื่อ อีเมล ตำแหน่ง → **ส่งอีเมลเชิญ** → ขึ้น "ส่งอีเมลเชิญไปที่ ... แล้ว" และรายชื่อใหม่ขึ้นพร้อมตำแหน่ง
3. พนักงานเปิดอีเมล → กดลิงก์ → หน้า "ตั้งรหัสผ่าน" → ตั้งรหัส (อย่างน้อย 8 ตัว) → เข้าหน้า "งานของฉัน" ได้ทันที

## แก้ปัญหา
| อาการ | สาเหตุ / วิธีแก้ |
|---|---|
| "ส่งอีเมลเชิญไม่สำเร็จ" หรือ Failed to send a request to the Edge Function | ยังไม่ได้ deploy (ขั้นที่ 1) หรือชื่อฟังก์ชันไม่ตรง `invite-employee` |
| 401 / "กรุณาเข้าสู่ระบบใหม่" | ปิด Verify JWT (ขั้นที่ 2) แล้วลองใหม่ · หรือ logout/login ใหม่ |
| "เพิ่มพนักงานได้เฉพาะผู้บริหาร" | บัญชีที่ใช้ไม่ใช่ตำแหน่งผู้บริหาร |
| "อีเมลนี้มีบัญชีอยู่แล้ว" | มี login อยู่แล้ว → แก้ตำแหน่งในรายการผู้ใช้แทน |
| พนักงานไม่ได้อีเมล | ตั้ง SMTP (ขั้นที่ 4) · ดูโฟลเดอร์ Spam · Authentication → Logs |
| กดลิงก์แล้วขึ้น "ลิงก์หมดอายุ" | แม่แบบอีเมลยังเป็นของเดิม (ขั้นที่ 3) หรือลิงก์ถูกใช้ไปแล้ว → กด "ลืมรหัสผ่าน?" |
| Logs ฟังก์ชันบอกไม่มี service role key | Edge Functions → Secrets ตรวจว่ามี `SUPABASE_SERVICE_ROLE_KEY` (Supabase ใส่ให้อัตโนมัติ) |

ทางเลือกสำรอง (ไม่ต้องมีฟังก์ชัน): Authentication → Users → Add user แล้วกำหนดตำแหน่งในหน้า "ผู้ใช้และตำแหน่ง" เหมือนเดิม

---
### สำหรับนักพัฒนา (มี CLI)
```
npx supabase login
npx supabase link --project-ref bpzosysetgbwpuxaepts
npx supabase functions deploy invite-employee --no-verify-jwt
```
