"""テナント（顧客ごとの配信環境）を 1 つのアプリで模した教材用の架空アプリ。

Host ヘッダー（<tenant>.tenants.lab.example.invalid）で、どのテナントかを切り替える。
各テナントには固有の管理者パスワードがある。
"""
import os

import psycopg
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

SERVICE = "jusnity-credential-isolation-lab"
VARIANT = "vulnerable-main"
DATABASE_URL = os.environ["DATABASE_URL"]

TENANTS = ("alpha", "bravo", "charlie")

# テナントごとの固有の管理者（username は共通で "admin"、パスワードはテナント別）
TENANT_ADMIN_PASSWORDS = {
    "alpha": os.environ["LAB_ADMIN_PASSWORD_ALPHA"],
    "bravo": os.environ["LAB_ADMIN_PASSWORD_BRAVO"],
    "charlie": os.environ["LAB_ADMIN_PASSWORD_CHARLIE"],
}

# 設定の問題（原因4 の構造）：全テナント共通で効く管理用アカウント（マスター）。
# 1 つの認証情報で、すべてのテナントの管理画面に入れてしまう。
MASTER_ID = os.environ["LAB_MASTER_ID"]
MASTER_PASSWORD = os.environ["LAB_MASTER_PASSWORD"]

app = FastAPI(title="lab tenant", docs_url=None, redoc_url=None, openapi_url=None)


def db():
    return psycopg.connect(DATABASE_URL, autocommit=True)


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

    # テナント固有の管理者
    if username == "admin" and password == TENANT_ADMIN_PASSWORDS[tenant_code]:
        return JSONResponse(
            {"status": "ok", "tenant": tenant_code, "role": "tenant_admin",
             "subscriber_count": subscriber_count(tenant_code)},
            status_code=200,
        )

    # 設定の問題：共通マスターが、どのテナントでも通ってしまう
    if username == MASTER_ID and password == MASTER_PASSWORD:
        return JSONResponse(
            {"status": "ok", "tenant": tenant_code, "role": "master",
             "subscriber_count": subscriber_count(tenant_code)},
            status_code=200,
        )

    return JSONResponse({"detail": "invalid_credentials"}, status_code=401)
