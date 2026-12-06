# อัปเดต Build 13 และแก้ลิงก์ตั้งรหัสผ่าน

1. วางไฟล์ทับโครงการ Build 12 แล้วส่งโค้ดขึ้น GitHub ของ UAT
2. เปิด Supabase โปรเจกต์ Sandbox แล้วไปที่ **Authentication → URL Configuration** ตั้ง **Site URL** เป็น `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev` โดยเว้นเครื่องหมาย / ท้าย URL และเพิ่ม **Redirect URL** เป็น `https://evoprime-erp-desktop-uat.rachayakhongpo.workers.dev/?flow=recovery`
3. ใน **Authentication → Email Templates → Reset password** วาง HTML จาก `docs/PASSWORD-RECOVERY-EMAIL-TH.html` แล้วบันทึก
4. ขออีเมลตั้งรหัสผ่านใหม่จากหน้า ERP และเปิดอีเมลฉบับล่าสุด ลิงก์ฉบับเดิมยังมี URL เดิม

หากได้รับอีเมล **CI: All jobs have failed** ให้เปิด GitHub → **Actions → CI** เลือก run ของ commit ล่าสุด แล้วดูขั้นตอนแรกที่ขึ้นสีแดง หาก Cloudflare แสดงว่า deploy ล้มเหลว ให้ดู Build log ของ deployment นั้นแยกกัน
