#!/usr/bin/env bash
# เตรียมฐานข้อมูลตัวอย่างสำหรับคู่มือ (PostgreSQL ชั่วคราวในเครื่อง — ไม่แตะ Supabase จริง)
# ทำอะไร: สร้าง cluster ชั่วคราว → จำลอง Supabase → รัน migration ทุกไฟล์ → รันชุดเทสต์ tests/db/*.sql
#         (เดินขั้นตอนจริงครบวงจร: สั่งซื้อ → รับของ → QC → ผลิต → แพ็ค → ส่ง → วางบิล → รับเงิน → ค่าใช้จ่าย → ปิดเดือน ...)
#         → เปลี่ยนชื่อเป็นข้อมูลตัวอย่าง (scripts/manuals/sample-data.sql) · เปิดค้างไว้ให้สคริปต์ถ่ายภาพใช้
# ใช้: bash scripts/manuals/prepare-sample-db.sh start <โฟลเดอร์> <พอร์ต> · bash ... stop <โฟลเดอร์>
# ต้องมี: PostgreSQL 15+ (initdb, pg_ctl, psql) เหมือน npm run test:db
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ACTION="${1:?start|stop}"
WORK_DIR="${2:?โฟลเดอร์ทำงาน}"
PORT="${3:-54331}"

if [[ "$(id -u)" == "0" ]]; then
  mkdir -p "$WORK_DIR" && chown postgres "$WORK_DIR"
  exec runuser -u postgres -- bash "$REPO_DIR/scripts/manuals/prepare-sample-db.sh" "$@"
fi

PG_BIN="$(pg_config --bindir 2>/dev/null || true)"
[[ -x "$PG_BIN/initdb" ]] || PG_BIN="$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)"

if [[ "$ACTION" == "stop" ]]; then
  "$PG_BIN/pg_ctl" -D "$WORK_DIR/data" stop -m fast >/dev/null 2>&1 || true
  exit 0
fi

"$PG_BIN/pg_ctl" -D "$WORK_DIR/data" stop -m immediate >/dev/null 2>&1 || true
rm -rf "$WORK_DIR/data"
"$PG_BIN/initdb" -D "$WORK_DIR/data" -U postgres --auth=trust -E UTF8 --no-locale >/dev/null
"$PG_BIN/pg_ctl" -D "$WORK_DIR/data" -o "-k $WORK_DIR -p $PORT -c listen_addresses='' -c timezone=Asia/Bangkok" \
  -l "$WORK_DIR/log" start >/dev/null

URL="postgresql://postgres@/manuals?host=$WORK_DIR&port=$PORT"
run_sql() {
  PGOPTIONS="-c client_min_messages=warning" psql "$URL" -X -q -v ON_ERROR_STOP=1 -o /dev/null -f "$1"
}
psql "postgresql://postgres@/postgres?host=$WORK_DIR&port=$PORT" -X -q -c "create database manuals" >/dev/null
run_sql "$REPO_DIR/tests/db/00-supabase-stub.sql"
for migration in "$REPO_DIR"/supabase/migrations/*.sql; do
  run_sql "$migration"
done
echo "  ✓ migration ครบ"
for flow in "$REPO_DIR"/tests/db/[1-9]*.sql; do
  run_sql "$flow" >/dev/null
done
echo "  ✓ เดินขั้นตอนตัวอย่างครบวงจร (ชุดเทสต์ฐานข้อมูล)"
run_sql "$REPO_DIR/scripts/manuals/sample-data.sql"
echo "  ✓ เปลี่ยนเป็นข้อมูลตัวอย่าง"
