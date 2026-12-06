# EVO Prime Desktop · อัปเดต Build 04

1. ใน **Supabase Sandbox → SQL Editor** รัน `supabase/MIGRATIONS-32-commercial-documents-tax-id.sql` หลังจากลงชุด 31 แล้ว
2. แตก ZIP ทับ repo ที่ลง Build 03 แล้ว ซึ่งเป็นโฟลเดอร์ที่มี `package.json` จากนั้น commit และ push ให้ Cloudflare Build ใหม่
3. ตรวจการสร้าง QT และ PI การพิมพ์ A4 และหน้าลืมรหัสผ่านบนเว็บทดสอบ

เลขประจำตัวผู้เสียภาษีของลูกค้า ผู้ขาย/ผู้รับเงิน และข้อมูลบริษัทต้องกรอกเป็นเลข 13 หลักเมื่อต้องการระบุ ระบบเก็บศูนย์นำหน้าและแจ้งทันทีเมื่อกรอกเกิน โดยข้อมูลเก่าในฐานข้อมูลยังคงอยู่

ที่ **การขายและลูกค้า → ใบเสนอราคา / PI → สร้าง QT / PI** เลือกชนิดเอกสารตั้งแต่สร้างร่าง PI หมายถึง Pro Forma Invoice ออกเลขชุด PI แยกจาก QT ทั้งสองแบบใช้รายการ SKU เดิมเพื่อส่งต่อเข้า PO ลูกค้าได้ แต่ปรับรายละเอียดรายการ ราคา กำหนดส่ง VAT และเงื่อนไขชำระเงินตามเอกสารแต่ละใบได้ การพิมพ์แสดงประเภทเอกสารจริงและข้อความเงื่อนไขหลายบรรทัด

## ส่งอีเมลกู้รหัสผ่านจาก Gmail บริษัท

ผู้ดูแล Gmail เปิด 2-Step Verification แล้วสร้าง App Password สำหรับ EVO Prime ที่ https://myaccount.google.com/apppasswords หาก Google แสดงตัวเลือกนี้สำหรับบัญชีดังกล่าว จากนั้นเปิด **Supabase Sandbox → Authentication → SMTP Settings** แล้วเปิด Custom SMTP ตามนี้

| ช่อง | ค่าที่กรอก |
| --- | --- |
| Sender email address | Gmail บริษัทแบบเต็ม เช่น `company.example@gmail.com` |
| Sender name | EVO Prime ERP |
| Host | `smtp.gmail.com` |
| Port | `587` สำหรับ STARTTLS |
| Username | Gmail บริษัทแบบเต็ม ตรงกับ Sender email address |
| Password | App Password ที่ Google ออกให้ ใส่ใน Supabase เท่านั้น |

ใน **Authentication → URL Configuration** ตรวจว่า Site URL คือ `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev` และ Redirect URL มี `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev/?flow=recovery` เทมเพลต Reset password แบบ TokenHash อยู่ในคู่มือ Build 03

ทดสอบโดยใช้บัญชีพนักงานทดสอบ กด **ลืมรหัสผ่าน?** จาก Login ตรวจว่าเปิดฟอร์มก่อนส่ง แล้วกรอกอีเมลและกด **ส่งลิงก์ตั้งรหัสผ่านใหม่** ตรวจ From ในอีเมล เปิดลิงก์ ตั้งรหัสใหม่ และลองเข้าใช้ด้วยรหัสใหม่
