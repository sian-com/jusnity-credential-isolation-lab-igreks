"""テナント（顧客ごとの配信環境）を 1 つのアプリで模した教材用の架空アプリ（解答）。

Host ヘッダー（<tenant>.tenants.lab.example.invalid）で、どのテナントかを切り替える。
各テナントは自身の管理者パスワードだけで認証できる（共通マスターは廃止）。
"""
import hmac
import os

import psycopg
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

SERVICE = "jusnity-credential-isolation-lab"
VARIANT = "hardened-solution"
DATABASE_URL = os.environ["DATABASE_URL"]

TENANTS = ("alpha", "bravo", "charlie")

# テナントごとの固有の管理者（username は共通で "admin"、パスワードはテナント別）
TENANT_ADMIN_PASSWORDS = {
    "alpha": os.environ["LAB_ADMIN_PASSWORD_ALPHA"],
    "bravo": os.environ["LAB_ADMIN_PASSWORD_BRAVO"],
    "charlie": os.environ["LAB_ADMIN_PASSWORD_CHARLIE"],
}

# 修正（層1）：全テナント共通で効くマスター認証情報は廃止した。

app = FastAPI(title="lab tenant", docs_url=None, redoc_url=None, openapi_url=None)


def db():
    return psycopg.connect(DATABASE_URL, autocommit=True)


def audit(source: str, event_kind: str, tenant_code: str | None, actor: str, decision: str, detail: str | None = None) -> None:
    # 修正（層4）：個人情報本文・認証情報は含めず、最小項目だけを記録する。
    with db() as conn:
        conn.execute(
            "INSERT INTO access_audit_logs (source, event_kind, tenant_code, actor, decision, detail) "
            "VALUES (%s, %s, %s, %s, %s, %s)",
            (source, event_kind, tenant_code, actor, decision, detail),
        )


def tenant_from_host(request: Request) -> str | None:
    host = (request.headers.get("host") or "").split(":")[0].lower()
    suffix = ".tenants.lab.example.invalid"
    if host.endswith(suffix):
        code = host[: -len(suffix)]
        if code in TENANTS:
            return code
    return None


def subscriber_count(tenant_code: str) -> int:
    with db() as conn:
        row = conn.execute(
            "SELECT count(*) FROM tenant_subscribers WHERE tenant_code = %s",
            (tenant_code,),
        ).fetchone()
    return int(row[0])


@app.get("/ready")
def ready():
    return {
        "service": SERVICE,
        "component": "tenant",
        "variant": VARIANT,
        "tenants": list(TENANTS),
    }


@app.post("/api/admin/login")
async def admin_login(request: Request):
    tenant_code = tenant_from_host(request)
    if tenant_code is None:
        return JSONResponse({"detail": "unknown_tenant"}, status_code=404)
    try:
        data = await request.json()
    except Exception:
        return JSONResponse({"detail": "invalid_json"}, status_code=400)
    if not isinstance(data, dict) or set(data.keys()) != {"username", "password"}:
        return JSONResponse({"detail": "invalid_input"}, status_code=422)
    username = data["username"]
    password = data["password"]
    if not isinstance(username, str) or not isinstance(password, str):
        return JSONResponse({"detail": "invalid_input"}, status_code=422)

    # テナント固有の管理者だけが通る（共通マスターは廃止済み・定数時間比較）
    if (
        hmac.compare_digest(username, "admin")
        and hmac.compare_digest(password, TENANT_ADMIN_PASSWORDS[tenant_code])
    ):
        audit("tenant", "admin_login", tenant_code, "admin", "allowed", "role=tenant_admin")
        return JSONResponse(
            {"status": "ok", "tenant": tenant_code, "role": "tenant_admin",
             "subscriber_count": subscriber_count(tenant_code)},
            status_code=200,
        )

    # actor は固定のラベルだけを残す（入力された認証情報は記録しない）
    audit("tenant", "admin_login", tenant_code, "unknown", "denied", None)
    return JSONResponse({"detail": "invalid_credentials"}, status_code=401)
