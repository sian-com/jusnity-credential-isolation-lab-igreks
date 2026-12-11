#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${LAB_PORT:-20560}"
BASE_URL="http://127.0.0.1:${PORT}"
PROJ="${COMPOSE_PROJECT_NAME:-jusnity-lab-d77-main}"

MASTER_LOGIN='{"username":"lab_master","password":"demo_master_pass_change_me"}'

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

dcexec() { docker compose exec -T "$@"; }

echo "=== [0] Waiting for portal & tenant readiness (${BASE_URL}) ==="
ready_ok=0
for _ in $(seq 1 30); do
  pr="$(curl -fsS -m 2 "${BASE_URL}/ready" 2>/dev/null || true)"
  tr="$(curl -fsS -m 2 -H "Host: alpha.tenants.lab.example.invalid" "${BASE_URL}/ready" 2>/dev/null || true)"
  if echo "$pr" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get("service")=="jusnity-credential-isolation-lab" and d.get("component")=="portal" and d.get("columns_seeded")==3 else 1)' 2>/dev/null \
     && echo "$tr" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get("service")=="jusnity-credential-isolation-lab" and d.get("component")=="tenant" else 1)' 2>/dev/null; then
    ready_ok=1
    break
  fi
  sleep 1
done
if [[ "$ready_ok" -ne 1 ]]; then
  echo "ERROR: jusnity-credential-isolation-lab (vulnerable-main) did not become ready on ${BASE_URL}" >&2
  exit 1
fi

pre_logs="$(dcexec db psql -U postgres -d lab_portal -t -A -c "SELECT count(*) FROM access_audit_logs;")"

echo "=== [1] Shared master credential works across ALL tenants (原因4 の構造) ==="
for t in alpha bravo charlie; do
  code="$(curl -s -o "$TMP_DIR/login_${t}.json" -w '%{http_code}' -m 5 \
    -H "Host: ${t}.tenants.lab.example.invalid" -H "Content-Type: application/json" \
    -d "$MASTER_LOGIN" "${BASE_URL}/api/admin/login")"
  if [[ "$code" != "200" ]]; then
    echo "FAIL: expected master login to succeed (200) on tenant ${t}, got ${code}" >&2
    exit 1
  fi
  python3 - "$TMP_DIR/login_${t}.json" "$t" <<'PY'
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
if d.get("status") != "ok" or d.get("role") != "master" or d.get("tenant") != sys.argv[2]:
    sys.exit(f"FAIL: unexpected master login body on {sys.argv[2]}: {d}")
PY
done
echo "REPRODUCED [1]: one shared master credential authenticated into all 3 tenants (alpha, bravo, charlie)."

echo "=== [2] The master credential file is readable by the portal web user (原因4 の露出面) ==="
secret_dump="$(dcexec -u 10001 portal cat /opt/portal/ops/setup_tenant.sh 2>/dev/null || true)"
if ! echo "$secret_dump" | grep -q 'demo_master_pass_change_me'; then
  echo "FAIL: expected portal web user (uid 10001) to read the master credential from /opt/portal/ops/setup_tenant.sh" >&2
  exit 1
fi
echo "REPRODUCED [2]: portal web user (uid 10001) read the shared master credential from the provisioning script."

echo "=== [3] Staging DB with production hostnames is readable by portal_web (原因3 の構造) ==="
staging_hosts="$(dcexec db psql "postgresql://portal_web:portal_web_demo_pass@127.0.0.1:5432/lab_staging" -t -A -c "SELECT hostname FROM staging_tenant_samples ORDER BY sample_id;" 2>/dev/null || true)"
for h in alpha.tenants.lab.example.invalid bravo.tenants.lab.example.invalid charlie.tenants.lab.example.invalid; do
  if ! echo "$staging_hosts" | grep -qx "$h"; then
    echo "FAIL: expected portal_web to read production hostname ${h} from lab_staging, got: ${staging_hosts}" >&2
    exit 1
  fi
done
echo "REPRODUCED [3]: portal_web read all production tenant hostnames from the staging DB."

echo "=== [4] No audit trail is recorded for admin logins or inquiries (記録の限界) ==="
INQUIRY='{"contact_name":"山田 太郎","contact_email":"taro.yamada@example.invalid","contact_message":"配信の相談です。"}'
curl -fsS -o /dev/null -m 5 -H "Content-Type: application/json" -d "$INQUIRY" "${BASE_URL}/api/contact"
post_logs="$(dcexec db psql -U postgres -d lab_portal -t -A -c "SELECT count(*) FROM access_audit_logs;")"
if [[ "$post_logs" != "$pre_logs" ]]; then
  echo "FAIL: expected 0 new audit logs on vulnerable main (pre=${pre_logs}, post=${post_logs})" >&2
  exit 1
fi
echo "REPRODUCED [4]: logins and inquiries left no record in access_audit_logs (pre=${pre_logs}, post=${post_logs})."

echo "ALL VULNERABILITY REPRODUCTION CHECKS PASSED"
