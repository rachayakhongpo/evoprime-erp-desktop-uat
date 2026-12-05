# ARCHITECTURE — ERP 2.0

## ภาพรวม
```
มือถือ/แท็บเล็ต/คอม ──HTTPS──> Cloudflare Workers static assets (เว็บแอป Vite + JS)
                                    │ supabase-js
                                    ▼
                         Supabase Pro (Singapore)
                         ├─ PostgreSQL + RLS   (ข้อมูลทั้งหมด, view ยอดสต็อก, audit)
                         ├─ Auth               (login อีเมล, รีเซ็ตรหัส)
                         ├─ Realtime           (อัปเดตหน้าจอทันทีเมื่อข้อมูลเปลี่ยน)
                         ├─ Storage            (รูปถ่าย/ไฟล์แนบ)
                         └─ Edge Functions     (line-notify, งานตามเวลา)
                                    │
                                    ▼
                         LINE Messaging API → กลุ่มไลน์ 5 กลุ่ม
```

## โมดูล (ตาม Blueprint หัวข้อ 4)
| โมดูล | โฟลเดอร์ | เฟส |
|---|---|---|
| ลูกค้า สินค้า PO ลูกค้า ใบเสนอราคา | `modules/customers` | 1 |
| ใบสั่งผลิต (แกนกลาง) | `modules/production-orders` | 1 |
| ตารางงานรวม / กระดานแผน / แผนจองสาร | `modules/planning` | 1 |
| ขอซื้อ PO อนุมัติ นัดของเข้า | `modules/purchasing` | 1 |
| รับของ คลังหลัก WIP ใบเบิก ตัดสต็อค BOM/FIFO | `modules/warehouse` | 2 |
| QC ทุกจุด + ฟอร์มปรับได้ | `modules/qc` | 2-3 |
| ผลิต ชั่ง/ผสม/บรรจุ รายงานผลผลิต | `modules/production` | 3 |
| แพ็ค FG | `modules/packing` | 3 |
| จัดส่ง | `modules/shipping` | 3 |
| เงื่อนไขการเงิน | `modules/finance` | 3 |
| บัญชีโรงงาน: ลูกหนี้ AR เจ้าหนี้ AP ต้นทุนจริง เอกสาร A4 ส่งออก Excel | `modules/accounting` | 3.5 |
| R&D | `modules/rd` | 3 |
| ตั้งค่า ผู้ใช้ สิทธิ์ ห้อง แจ้งเตือน | `modules/settings` | 1 |
| ค้นหากลาง ย้อนรอย รายงาน audit | `modules/insight` | 4 |

## หลักการข้อมูล
- ทุกรายการเกาะ `production_orders.id` เพื่อย้อนรอย
- `stock_movements` คือความจริงเดียวของสต็อก (ชนิด: receive, issue, return, consume, waste, adjust_in, adjust_out, transfer) ระบุ `from_location` / `to_location` (คลังหลัก / WIP-xxx / FG / รอแพ็ค)
- ยอดคงเหลือ = view `v_stock_balance` (group by lot, location)
- ความลับสูตร: ชื่อสารจริงอยู่ตาราง `material_secrets` และ % สูตรอยู่ตาราง `bom_item_formula_percentages` แยกจาก `materials`/`bom_items` ล็อกด้วย RLS ตาม position · หน้าเว็บอ่านผ่าน `v_materials` / `v_bom_items` (คอลัมน์ลับเป็น null ถ้าไม่มีสิทธิ์) ดู Blueprint 11.2 และ migration `202611110930`
- ต้นทุน BOM: `v_bom_costs`, `v_bom_cost_by_category`, `v_bom_gross_profit` (ราคาเป็นประวัติใน `material_prices` / `sku_prices`)
- รูป/ไฟล์: ตาราง `attachments` (entity_type, entity_id, storage_path, uploaded_by)
- เหตุการณ์แจ้งเตือน: ตาราง `notifications` → Edge Function อ่านแล้วส่ง LINE ตามตาราง `notification_rules`

## สิ่งแวดล้อม
- `main` → production (Cloudflare Workers, ตั้งค่าใน `wrangler.jsonc` · วิธีตั้งดู README)
- Preview deploy อัตโนมัติทุก PR (Cloudflare สร้าง URL ชั่วคราว) ใช้ทดสอบก่อน merge
- ค่าลับทั้งหมดอยู่ใน Cloudflare/Supabase environment variables ไม่อยู่ใน repo
