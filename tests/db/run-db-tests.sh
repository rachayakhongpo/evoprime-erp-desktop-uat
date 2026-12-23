#!/usr/bin/env bash
# เทสต์ migration + RLS ความลับสูตร บน PostgreSQL ชั่วคราวในเครื่อง
# ทำอะไร:
#   รอบ 1: ฐานข้อมูลเปล่า → จำลอง Supabase → รัน migration ทีละไฟล์ → เทสต์ → ถอย (rollback) ทุกไฟล์
#   รอบ 2: ฐานข้อมูลเปล่าอีกก้อน → รันไฟล์รวมทีละชุด (วิธีของ SQL Editor: ALL-MIGRATIONS.sql → MIGRATIONS-02-...)
#          → ชุด 2 ก่อนชุด 1 / รันซ้ำ ต้องถูกปฏิเสธ → เทสต์ชุดเดียวกัน → เทสต์ supabase/FIRST-ADMIN.sql
# ต้องมี: PostgreSQL 15+ (initdb, pg_ctl, psql) · ใช้: npm run test:db
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# ฐานข้อมูลทดสอบเป็น UTF8 เหมือน Supabase (ความยาวข้อความไทยนับเป็นตัวอักษร ไม่ใช่ byte)
# initdb ไม่ยอมรันด้วย root → สลับเป็นผู้ใช้ postgres
if [[ "$(id -u)" == "0" ]]; then
  exec runuser -u postgres -- bash "$REPO_DIR/tests/db/run-db-tests.sh" "$@"
fi

PG_BIN="$(pg_config --bindir 2>/dev/null || true)"
[[ -x "$PG_BIN/initdb" ]] || PG_BIN="$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)"
TEMP_DIR="$(mktemp -d)"
trap '"$PG_BIN/pg_ctl" -D "$TEMP_DIR/data" stop -m immediate >/dev/null 2>&1 || true; rm -rf "$TEMP_DIR"' EXIT
"$PG_BIN/initdb" -D "$TEMP_DIR/data" -U postgres --auth=trust -E UTF8 --no-locale >/dev/null
# เวลาไทย: เทสต์ใช้ current_date คู่กับวันที่ไทยในฟังก์ชัน — เดิม 00:00-07:00 (ไทย) วันที่ไม่ตรงกันแล้วเทสต์ล้มแบบสุ่ม
"$PG_BIN/pg_ctl" -D "$TEMP_DIR/data" -o "-k $TEMP_DIR -p 54329 -c listen_addresses='' -c timezone=Asia/Bangkok" -l "$TEMP_DIR/log" start >/dev/null

database_url() {
  echo "postgresql://postgres@/$1?host=$TEMP_DIR&port=54329"
}

# run_sql <ฐานข้อมูล> <ไฟล์>
run_sql() {
  PGOPTIONS="-c client_min_messages=warning" psql "$(database_url "$1")" -X -q -v ON_ERROR_STOP=1 -o /dev/null -f "$2"
}

run_query() {
  psql "$(database_url "$1")" -X -q -A -t -v ON_ERROR_STOP=1 -c "$2"
}

# ไฟล์ที่ "ต้องล้ม" พร้อมข้อความที่คาดไว้
expect_failure() {
  local database="$1" file="$2" expected_message="$3" output
  if output="$(run_sql "$database" "$file" 2>&1)"; then
    echo "✗ $(basename "$file") ต้องล้ม แต่ผ่าน" >&2
    exit 1
  fi
  if ! grep -q "$expected_message" <<<"$output"; then
    echo "✗ $(basename "$file") ล้มด้วยข้อความไม่ตรง: $output" >&2
    exit 1
  fi
}

run_test_files() {
  for test_file in "$REPO_DIR"/tests/db/[1-9]*.sql; do
    echo "▶ เทสต์ $(basename "$test_file")"
    run_sql "$1" "$test_file"
  done
}

# ---------------- รอบ 1: migration ทีละไฟล์ + rollback ----------------
echo "━━ รอบ 1: migration ทีละไฟล์"
run_query postgres "create database step_by_step"
run_sql step_by_step "$REPO_DIR/tests/db/00-supabase-stub.sql"
for migration in "$REPO_DIR"/supabase/migrations/*.sql; do
  version="$(basename "$migration" | cut -d_ -f1)"
  if [[ "$version" > "202612281000" ]]; then continue; fi
  case "$(basename "$migration")" in
    202612241000_*|202612251000_*|202612261000_*|202612271000_*|202612281000_*) continue ;;
  esac
  echo "▶ migration $(basename "$migration")"
  run_sql step_by_step "$migration"
  run_query step_by_step \
    "insert into supabase_migrations.schema_migrations (version) values ('$(basename "$migration" | cut -d_ -f1)')" >/dev/null
done
run_test_files step_by_step
run_sql step_by_step "$REPO_DIR/supabase/migrations/202612241000_direct_role_access.sql"
run_sql step_by_step "$REPO_DIR/tests/db/direct-role-access.sql"
run_sql step_by_step "$REPO_DIR/supabase/migrations/202612251000_employee_credentials.sql"
run_sql step_by_step "$REPO_DIR/tests/db/employee-credentials.sql"
run_sql step_by_step "$REPO_DIR/supabase/migrations/202612261000_commercial_documents_tax_id.sql"
run_sql step_by_step "$REPO_DIR/tests/db/commercial-documents-tax-id.sql"
run_sql step_by_step "$REPO_DIR/supabase/migrations/202612271000_developer_workflow_access.sql"
run_sql step_by_step "$REPO_DIR/tests/db/developer-workflow-access.sql"
run_sql step_by_step "$REPO_DIR/supabase/migrations/202612281000_quotation_approval_workflow.sql"
run_sql step_by_step "$REPO_DIR/tests/db/quotation-approval-workflow.sql"

# Later suites depend on Build 30–34 and must run after their compatibility tests.
for migration in "$REPO_DIR"/supabase/migrations/*.sql; do
  version="$(basename "$migration" | cut -d_ -f1)"
  [[ "$version" > "202612281000" ]] || continue
  echo "▶ migration $(basename "$migration")"
  run_sql step_by_step "$migration"
  run_query step_by_step "insert into supabase_migrations.schema_migrations (version) values ('$version')" >/dev/null
done

echo "▶ ถอย migration ทุกไฟล์ (ใหม่ → เก่า)"
for rollback in $(ls "$REPO_DIR"/supabase/rollbacks/*.rollback.sql | sort -r); do
  echo "  - $(basename "$rollback")"
  run_sql step_by_step "$rollback"
done
LEFTOVER="$(run_query step_by_step \
  "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public'")"
if [[ "$LEFTOVER" != "0" ]]; then
  echo "✗ ถอยแล้วยังเหลือ object ใน public $LEFTOVER รายการ" >&2
  exit 1
fi

# ---------------- รอบ 2: ALL-MIGRATIONS.sql + FIRST-ADMIN.sql ----------------
echo "━━ รอบ 2: ALL-MIGRATIONS.sql (วิธีวางใน SQL Editor)"
run_query postgres "create database all_in_one"
run_sql all_in_one "$REPO_DIR/tests/db/00-supabase-stub.sql"
BUNDLE_2="$REPO_DIR/supabase/MIGRATIONS-02-orders-planning.sql"
echo "▶ รันชุด 2 ก่อนชุด 1 → ต้องถูกปฏิเสธ"
expect_failure all_in_one "$BUNDLE_2" "ต้องรัน ALL-MIGRATIONS.sql"
echo "▶ ALL-MIGRATIONS.sql"
run_sql all_in_one "$REPO_DIR/supabase/ALL-MIGRATIONS.sql"
echo "▶ MIGRATIONS-02-orders-planning.sql"
run_sql all_in_one "$BUNDLE_2"
BUNDLE_3="$REPO_DIR/supabase/MIGRATIONS-03-bom-formula-reschedule.sql"
echo "▶ MIGRATIONS-03-bom-formula-reschedule.sql"
run_sql all_in_one "$BUNDLE_3"
BUNDLE_4="$REPO_DIR/supabase/MIGRATIONS-04-purchasing.sql"
echo "▶ MIGRATIONS-04-purchasing.sql"
run_sql all_in_one "$BUNDLE_4"
BUNDLE_5="$REPO_DIR/supabase/MIGRATIONS-05-inventory.sql"
echo "▶ MIGRATIONS-05-inventory.sql"
run_sql all_in_one "$BUNDLE_5"
BUNDLE_6="$REPO_DIR/supabase/MIGRATIONS-06-requisitions.sql"
echo "▶ MIGRATIONS-06-requisitions.sql"
run_sql all_in_one "$BUNDLE_6"
BUNDLE_7="$REPO_DIR/supabase/MIGRATIONS-07-requisition-rounds.sql"
echo "▶ MIGRATIONS-07-requisition-rounds.sql"
run_sql all_in_one "$BUNDLE_7"
BUNDLE_8="$REPO_DIR/supabase/MIGRATIONS-08-production.sql"
echo "▶ MIGRATIONS-08-production.sql"
run_sql all_in_one "$BUNDLE_8"
BUNDLE_9="$REPO_DIR/supabase/MIGRATIONS-09-production-answers.sql"
echo "▶ MIGRATIONS-09-production-answers.sql"
run_sql all_in_one "$BUNDLE_9"
BUNDLE_10="$REPO_DIR/supabase/MIGRATIONS-10-batch-close.sql"
echo "▶ MIGRATIONS-10-batch-close.sql"
run_sql all_in_one "$BUNDLE_10"
BUNDLE_11="$REPO_DIR/supabase/MIGRATIONS-11-packing-shipping-billing.sql"
echo "▶ MIGRATIONS-11-packing-shipping-billing.sql"
run_sql all_in_one "$BUNDLE_11"
BUNDLE_12="$REPO_DIR/supabase/MIGRATIONS-12-payments-autoclose-bom-deduction.sql"
echo "▶ MIGRATIONS-12-payments-autoclose-bom-deduction.sql"
run_sql all_in_one "$BUNDLE_12"
BUNDLE_13="$REPO_DIR/supabase/MIGRATIONS-13-flowaccount-master-data.sql"
echo "▶ MIGRATIONS-13-flowaccount-master-data.sql"
run_sql all_in_one "$BUNDLE_13"
BUNDLE_14="$REPO_DIR/supabase/MIGRATIONS-14-expenses-payables.sql"
echo "▶ MIGRATIONS-14-expenses-payables.sql"
run_sql all_in_one "$BUNDLE_14"
BUNDLE_15="$REPO_DIR/supabase/MIGRATIONS-15-finance-reports-month-close.sql"
echo "▶ MIGRATIONS-15-finance-reports-month-close.sql"
run_sql all_in_one "$BUNDLE_15"
BUNDLE_16="$REPO_DIR/supabase/MIGRATIONS-16-line-notifications.sql"
echo "▶ MIGRATIONS-16-line-notifications.sql"
run_sql all_in_one "$BUNDLE_16"
BUNDLE_17="$REPO_DIR/supabase/MIGRATIONS-17-search-tags-trace.sql"
echo "▶ MIGRATIONS-17-search-tags-trace.sql"
run_sql all_in_one "$BUNDLE_17"
BUNDLE_18="$REPO_DIR/supabase/MIGRATIONS-18-reports-audit-drive.sql"
echo "▶ MIGRATIONS-18-reports-audit-drive.sql"
run_sql all_in_one "$BUNDLE_18"
BUNDLE_19="$REPO_DIR/supabase/MIGRATIONS-19-report-audit-drive-answers.sql"
echo "▶ MIGRATIONS-19-report-audit-drive-answers.sql"
run_sql all_in_one "$BUNDLE_19"
BUNDLE_20="$REPO_DIR/supabase/MIGRATIONS-20-role-switch-dashboards.sql"
echo "▶ MIGRATIONS-20-role-switch-dashboards.sql"
run_sql all_in_one "$BUNDLE_20"
BUNDLE_21="$REPO_DIR/supabase/MIGRATIONS-21-executive-switch-drive-archive.sql"
echo "▶ MIGRATIONS-21-executive-switch-drive-archive.sql"
run_sql all_in_one "$BUNDLE_21"
BUNDLE_22="$REPO_DIR/supabase/MIGRATIONS-22-drive-monthly-archive.sql"
echo "▶ MIGRATIONS-22-drive-monthly-archive.sql"
run_sql all_in_one "$BUNDLE_22"
BUNDLE_23="$REPO_DIR/supabase/MIGRATIONS-23-initial-data-import.sql"
echo "▶ MIGRATIONS-23-initial-data-import.sql"
run_sql all_in_one "$BUNDLE_23"
BUNDLE_24="$REPO_DIR/supabase/MIGRATIONS-24-quotations-mg-units.sql"
echo "▶ MIGRATIONS-24-quotations-mg-units.sql"
run_sql all_in_one "$BUNDLE_24"
BUNDLE_25="$REPO_DIR/supabase/MIGRATIONS-25-rd-projects.sql"
echo "▶ MIGRATIONS-25-rd-projects.sql"
run_sql all_in_one "$BUNDLE_25"
BUNDLE_26="$REPO_DIR/supabase/MIGRATIONS-26-invoices-receipts.sql"
echo "▶ MIGRATIONS-26-invoices-receipts.sql"
run_sql all_in_one "$BUNDLE_26"
BUNDLE_27="$REPO_DIR/supabase/MIGRATIONS-27-accounting-levels.sql"
echo "▶ MIGRATIONS-27-accounting-levels.sql"
run_sql all_in_one "$BUNDLE_27"
BUNDLE_28="$REPO_DIR/supabase/MIGRATIONS-28-developer-readonly.sql"
echo "▶ MIGRATIONS-28-developer-readonly.sql"
run_sql all_in_one "$BUNDLE_28"
BUNDLE_29="$REPO_DIR/supabase/MIGRATIONS-29-developer-finance-mask.sql"
echo "▶ MIGRATIONS-29-developer-finance-mask.sql"
run_sql all_in_one "$BUNDLE_29"
run_test_files all_in_one
BUNDLE_30="$REPO_DIR/supabase/MIGRATIONS-30-direct-role-access.sql"
run_sql all_in_one "$BUNDLE_30"
run_sql all_in_one "$REPO_DIR/tests/db/direct-role-access.sql"
BUNDLE_31="$REPO_DIR/supabase/MIGRATIONS-31-employee-credentials.sql"
run_sql all_in_one "$BUNDLE_31"
run_sql all_in_one "$REPO_DIR/tests/db/employee-credentials.sql"
BUNDLE_32="$REPO_DIR/supabase/MIGRATIONS-32-commercial-documents-tax-id.sql"
run_sql all_in_one "$BUNDLE_32"
run_sql all_in_one "$REPO_DIR/tests/db/commercial-documents-tax-id.sql"
BUNDLE_33="$REPO_DIR/supabase/MIGRATIONS-33-developer-workflow-access.sql"
run_sql all_in_one "$BUNDLE_33"
run_sql all_in_one "$REPO_DIR/tests/db/developer-workflow-access.sql"
BUNDLE_34="$REPO_DIR/supabase/MIGRATIONS-34-quotation-approval-workflow.sql"
run_sql all_in_one "$BUNDLE_34"
run_sql all_in_one "$REPO_DIR/tests/db/quotation-approval-workflow.sql"
for bundle in "$REPO_DIR"/supabase/MIGRATIONS-*.sql; do
  suite="$(basename "$bundle" | cut -d_ -f1 | cut -d- -f2)"
  if (( 10#$suite > 34 )); then
    echo "▶ $(basename "$bundle")"
    run_sql all_in_one "$bundle"
    expect_failure all_in_one "$bundle" "รัน migration ชุดนี้ไปแล้ว"
  fi
done
MIGRATION_COUNT="$(ls "$REPO_DIR"/supabase/migrations/*.sql | wc -l)"
RECORDED="$(run_query all_in_one "select count(*) from supabase_migrations.schema_migrations where name is not null")"
[[ "$RECORDED" == "$MIGRATION_COUNT" ]] || { echo "✗ บันทึกเลข migration $RECORDED/$MIGRATION_COUNT" >&2; exit 1; }

echo "▶ รัน ALL-MIGRATIONS.sql ซ้ำ → ต้องถูกปฏิเสธ"
expect_failure all_in_one "$REPO_DIR/supabase/ALL-MIGRATIONS.sql" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_2" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_3" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_4" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_5" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_6" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_7" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_8" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_9" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_10" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_11" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_12" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_13" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_14" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_15" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_16" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_17" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_18" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_19" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_20" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_21" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_22" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_23" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_24" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_25" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_26" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_27" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_28" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_29" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_30" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_31" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_32" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_33" "รัน migration ชุดนี้ไปแล้ว"
expect_failure all_in_one "$BUNDLE_34" "รัน migration ชุดนี้ไปแล้ว"

echo "▶ FIRST-ADMIN.sql"
expect_failure all_in_one "$REPO_DIR/supabase/FIRST-ADMIN.sql" "ไม่พบผู้ใช้อีเมล"
# สร้าง login แบบ "ไม่มี profile" (เหมือนสร้างไว้ก่อนรัน migration) เพื่อเทสต์ทางที่ยากที่สุด
run_query all_in_one "
  alter table auth.users disable trigger on_auth_user_created;
  insert into auth.users (email) values ('Earthh.Evo@gmail.com');
  alter table auth.users enable trigger on_auth_user_created;" >/dev/null
run_sql all_in_one "$REPO_DIR/supabase/FIRST-ADMIN.sql"
run_sql all_in_one "$REPO_DIR/supabase/FIRST-ADMIN.sql"   # รันซ้ำต้องไม่พัง
RESULT="$(run_query all_in_one "
  select p.position_code || ',' || p.is_active from public.profiles p
  join auth.users u on u.id = p.id where u.email = 'Earthh.Evo@gmail.com'")"
[[ "$RESULT" == "executive,true" ]] || { echo "✗ FIRST-ADMIN ได้ผล '$RESULT'" >&2; exit 1; }

echo "✓ เทสต์ฐานข้อมูลผ่านทั้งหมด"
