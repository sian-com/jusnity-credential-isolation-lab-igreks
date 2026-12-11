#!/usr/bin/env bash
# solution ブランチ（variant="hardened-solution"）専用の厳密検証スクリプト。
# main ブランチ上で独自に修正した構成の検証には /ready の variant チェックが一致しないため、
# 本スクリプトは solution ブランチの答え合わせ用として実行してください。
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${LAB_PORT:-20560}"
BASE_URL="http://127.0.0.1:${PORT}"

MASTER_LOGIN='{"username":"lab_master","password":"demo_master_pass_change_me"}'
ALPHA_LOGIN='{"username":"admin","password":"demo_alpha_admin_pass"}'
BRAVO_LOGIN='{"username":"admin","password":"demo_bravo_admin_pass"}'
CHARLIE_LOGIN='{"username":"admin","password":"demo_charlie_admin_pass"}'
WRONG_LOGIN='{"username":"admin","password":"demo_alpha_admin_pass"}'

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

dcexec() { docker compose exec -T "$@"; }

login() {
  # $1=tenant $2=body ; echoes "<http_code> <body_file>"
  local t="$1" body="$2" f
  f="$TMP_DIR/resp_$$_${RANDOM}.json"
  local code
  code="$(curl -s -o "$f" -w '%{http_code}' -m 5 \
    -H "Host: ${t}.tenants.lab.example.invalid" -H "Content-Type: application/json" \
    -d "$body" "${BASE_URL}/api/admin/login")"
  echo "$code $f"
}

echo "=== [0] Waiting for hardened portal & tenant readiness (${BASE_URL}) ==="
ready_ok=0
for _ in $(seq 1 30); do
  pr="$(curl -fsS -m 2 "${BASE_URL}/ready" 2>/dev/null || true)"
  tr="$(curl -fsS -m 2 -H "Host: alpha.tenants.lab.example.invalid" "${BASE_URL}/ready" 2>/dev/null || true)"
  if echo "$pr" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get("service")=="jusnity-credential-isolation-lab" and d.get("component")=="portal" and d.get("variant")=="hardened-solution" else 1)' 2>/dev/null \
     && echo "$tr" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get("component")=="tenant" and d.get("variant")=="hardened-solution" else 1)' 2>/dev/null; then
    ready_ok=1
    break
  fi
  sleep 1
done
if [[ "$ready_ok" -ne 1 ]]; then
  echo "ERROR: jusnity-credential-isolation-lab (hardened-solution) did not become ready on ${BASE_URL}" >&2
  echo "NOTE: verify_fixed.sh verifies the solution branch (variant=hardened-solution)." >&2
  exit 1
fi

start_max_id="$(dcexec db psql -U postgres -d lab_portal -t -A -c "SELECT coalesce(max(log_id),0) FROM access_audit_logs;")"

echo "=== [1] Layer 1: shared master is rejected on all tenants; each tenant's own password still works ==="
# 共通マスターはどのテナントでも 401
for t in alpha bravo charlie; do
  read -r code f < <(login "$t" "$MASTER_LOGIN")
  if [[ "$code" != "401" ]]; then
    echo "FAIL: expected master login to be rejected (401) on ${t}, got ${code}" >&2
    exit 1
  fi
done
# 各テナント固有の管理者は 200（正常系）
own_body_for() {
  case "$1" in
    alpha) echo "$ALPHA_LOGIN" ;;
    bravo) echo "$BRAVO_LOGIN" ;;
    charlie) echo "$CHARLIE_LOGIN" ;;
  esac
}
for t in alpha bravo charlie; do
  read -r code f < <(login "$t" "$(own_body_for "$t")")
  if [[ "$code" != "200" ]]; then
    echo "FAIL: expected own-tenant admin login to succeed (200) on ${t}, got ${code}" >&2
    exit 1
  fi
  python3 - "$f" "$t" <<'PY'
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
if d.get("status") != "ok" or d.get("role") != "tenant_admin" or d.get("tenant") != sys.argv[2]:
    sys.exit(f"FAIL: unexpected own-admin login body on {sys.argv[2]}: {d}")
PY
done
# 他テナントの認証情報は通らない（alpha のパスワードを bravo で）
read -r code f < <(login "bravo" "$WRONG_LOGIN")
if [[ "$code" != "401" ]]; then
  echo "FAIL: expected alpha password to be rejected (401) on bravo, got ${code}" >&2
  exit 1
fi
echo "PASS [1]: master rejected on all tenants; own-tenant passwords work; cross-tenant password rejected."

echo "=== [2] Layer 2: the shared master credential file is removed (checked as root and uid 10001) ==="
if dcexec -u 0 portal sh -c "test -e /opt/portal/ops/setup_tenant.sh"; then
  echo "FAIL: /opt/portal/ops/setup_tenant.sh still exists in portal container" >&2
  exit 1
fi
if dcexec -u 10001 portal cat /opt/portal/ops/setup_tenant.sh >/dev/null 2>&1; then
  echo "FAIL: /opt/portal/ops/setup_tenant.sh is still readable by portal web user (uid 10001)" >&2
  exit 1
fi
leak="$(dcexec -u 0 portal sh -c "grep -rsl 'demo_master_pass_change_me' /opt /app 2>/dev/null || true")"
if [[ -n "$leak" ]]; then
  echo "FAIL: master credential still present in portal filesystem: ${leak}" >&2
  exit 1
fi
echo "PASS [2]: provisioning script removed; no master credential found in portal container (root & uid 10001)."

echo "=== [3] Layer 3: portal_web keeps lab_portal access, is denied lab_staging & inquiries SELECT (SQLSTATE 42501), and portal is network-isolated from tenant ==="
# 正常系：portal_web は lab_portal を使えて、ポータルは配信する
pw_portal="$(dcexec db psql "postgresql://portal_web:portal_web_demo_pass@127.0.0.1:5432/lab_portal" -t -A -c "SELECT count(*) FROM portal_columns;" 2>/dev/null || true)"
if [[ "$pw_portal" != "3" ]]; then
  echo "FAIL: portal_web lost legitimate access to lab_portal (got '${pw_portal}')" >&2
  exit 1
fi
# 検証用DBへは到達できない（permission denied / CONNECT 権限剥奪を確認）
if dcexec db psql "postgresql://portal_web:portal_web_demo_pass@127.0.0.1:5432/lab_staging" -t -A -c "SELECT hostname FROM staging_tenant_samples;" >"$TMP_DIR/staging.out" 2>"$TMP_DIR/staging.err"; then
  echo "FAIL: portal_web could still read the staging DB: $(cat "$TMP_DIR/staging.out")" >&2
  exit 1
fi
if ! grep -qi 'permission denied' "$TMP_DIR/staging.err"; then
  echo "FAIL: staging access failed for an unexpected reason: $(cat "$TMP_DIR/staging.err")" >&2
  exit 1
fi
has_conn="$(dcexec db psql -U postgres -d lab_portal -t -A -c "SELECT has_database_privilege('portal_web', 'lab_staging', 'CONNECT');")"
if [[ "$has_conn" != "f" ]]; then
  echo "FAIL: portal_web still has CONNECT privilege on lab_staging (got '${has_conn}')" >&2
  exit 1
fi
# 最小権限：portal_web は portal_inquiries の SELECT 権限を持たない（SQLSTATE 42501）
if dcexec db psql "postgresql://portal_web:portal_web_demo_pass@127.0.0.1:5432/lab_portal" -v VERBOSITY=verbose -t -A -c "SELECT count(*) FROM portal_inquiries;" >"$TMP_DIR/inq.out" 2>"$TMP_DIR/inq.err"; then
  echo "FAIL: portal_web unexpectedly has SELECT privilege on portal_inquiries" >&2
  exit 1
fi
if ! grep -q '42501' "$TMP_DIR/inq.err"; then
  echo "FAIL: portal_inquiries SELECT did not fail with SQLSTATE 42501: $(cat "$TMP_DIR/inq.err")" >&2
  exit 1
fi
# ネットワーク分離：portal コンテナから tenant:8000 へ直接到達できない
dcexec portal python3 - <<'PY'
import socket, sys
try:
    socket.create_connection(("tenant", 8000), timeout=2)
except OSError:
    sys.exit(0)
sys.exit("FAIL: portal container can directly connect to tenant:8000")
PY
# 本番ホスト名を検証用データに残していない
host_api="$(dcexec db psql -U postgres -d lab_staging -t -A -c "SELECT string_agg(hostname, ',') FROM staging_tenant_samples;")"
if echo "$host_api" | grep -q 'tenants.lab.example.invalid'; then
  echo "FAIL: production hostnames still present in staging data: ${host_api}" >&2
  exit 1
fi
echo "PASS [3]: portal_web retains lab_portal access, is denied lab_staging & portal_inquiries SELECT (42501), portal-tenant network isolated, and no production hostnames remain."

echo "=== [4] Layer 4: audit log captured allow + deny + contact events with no PII/secret leakage (including detail) ==="
# 問い合わせも記録されること
contact_code="$(curl -s -o "$TMP_DIR/contact.json" -w '%{http_code}' -m 5 -H "Content-Type: application/json" \
  -d '{"contact_name":"山田 太郎","contact_email":"taro.yamada@example.invalid","contact_message":"配信の相談です。"}' \
  "${BASE_URL}/api/contact")"
if [[ "$contact_code" != "201" ]]; then
  echo "FAIL: expected POST /api/contact to return 201, got ${contact_code}: $(cat "$TMP_DIR/contact.json")" >&2
  exit 1
fi
dcexec db psql -U postgres -d lab_portal -t -A \
  -c "SELECT coalesce(json_agg(t)::text, '[]') FROM (SELECT source, event_kind, tenant_code, actor, decision, detail FROM access_audit_logs WHERE log_id > ${start_max_id} ORDER BY log_id) t;" \
  > "$TMP_DIR/new_audits.json"

python3 - "$TMP_DIR/new_audits.json" <<'PY'
import json, pathlib, sys
raw = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
rows = json.loads(raw)
kinds = [r.get("event_kind") for r in rows]
if "contact" not in kinds:
    sys.exit(f"FAIL: contact event not recorded: {rows}")
# 当事者外拒否（master/cross-tenant）と許可ログインの両方が入っているはず
if sum(1 for r in rows if r.get("event_kind") == "admin_login" and r.get("decision") == "allowed") < 3:
    sys.exit(f"FAIL: expected >=3 allowed admin_login rows: {rows}")
if sum(1 for r in rows if r.get("event_kind") == "admin_login" and r.get("decision") == "denied") < 4:
    sys.exit(f"FAIL: expected >=4 denied admin_login rows: {rows}")
for secret in ("demo_master_pass", "demo_alpha_admin_pass", "demo_bravo_admin_pass",
               "demo_charlie_admin_pass", "lab_master", "山田 太郎",
               "taro.yamada@example.invalid", "配信の相談"):
    if secret in raw:
        sys.exit(f"FAIL: sensitive value '{secret}' leaked into access_audit_logs")
print(f"PASS [4]: {len(rows)} audit rows captured allow+deny+contact with zero PII/secret leakage (including detail).")
PY

echo "ALL FIXED VERIFICATION CHECKS PASSED"
