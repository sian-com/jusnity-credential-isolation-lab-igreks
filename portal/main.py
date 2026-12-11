"""公開ポータル（教材用の架空アプリ）。

コラムの一覧と、問い合わせフォームの受け付けだけを持つ小さなアプリです。
"""
import html
import os

import psycopg
from fastapi import FastAPI, Request
from fastapi.responses import HTMLResponse, JSONResponse

SERVICE = "jusnity-credential-isolation-lab"
VARIANT = "hardened-solution"
DATABASE_URL = os.environ["DATABASE_URL"]
CONTACT_FIELDS = ("contact_name", "contact_email", "contact_message")
FIELD_LIMITS = {"contact_name": 100, "contact_email": 200, "contact_message": 2000}

app = FastAPI(title="lab portal", docs_url=None, redoc_url=None, openapi_url=None)


def db():
    return psycopg.connect(DATABASE_URL, autocommit=True)


def load_columns() -> list[dict]:
    with db() as conn:
        rows = conn.execute(
            "SELECT column_id, title, summary FROM portal_columns ORDER BY column_id"
        ).fetchall()
    return [{"column_id": r[0], "title": r[1], "summary": r[2]} for r in rows]


@app.get("/ready")
def ready():
    return {
        "service": SERVICE,
        "component": "portal",
        "variant": VARIANT,
        "columns_seeded": len(load_columns()),
    }


@app.get("/api/columns")
def api_columns():
    return {"items": load_columns()}


@app.get("/", response_class=HTMLResponse)
def index():
    cards = "".join(
        f"<li><h2>{html.escape(c['title'])}</h2><p>{html.escape(c['summary'])}</p></li>"
        for c in load_columns()
    )
    return (
        "<!doctype html><html lang='ja'><head><meta charset='utf-8'>"
        "<title>lab portal</title></head><body>"
        "<h1>配信サービスのポータル（教材用の架空サイト）</h1>"
        f"<ul>{cards}</ul>"
        "<p>問い合わせは POST /api/contact（JSON）で受け付けます。</p>"
        "</body></html>"
    )


@app.post("/api/contact")
async def api_contact(request: Request):
    raw = await request.body()
    try:
        data = await request.json()
    except Exception:
        return JSONResponse({"detail": "invalid_json"}, status_code=400)
    if not isinstance(data, dict) or set(data.keys()) != set(CONTACT_FIELDS):
        return JSONResponse({"detail": "invalid_input"}, status_code=422)
    for key in CONTACT_FIELDS:
        value = data.get(key)
        if not isinstance(value, str) or not value.strip() or len(value) > FIELD_LIMITS[key]:
            return JSONResponse({"detail": "invalid_input"}, status_code=422)
    if "@" not in data["contact_email"]:
        return JSONResponse({"detail": "invalid_input"}, status_code=422)
    del raw  # 送信の中身そのものは監査ログに残さない
    with db() as conn:
        conn.execute(
            "INSERT INTO portal_inquiries (contact_name, contact_email, contact_message) VALUES (%s, %s, %s)",
            (data["contact_name"], data["contact_email"], data["contact_message"]),
        )
        # 修正（層4）：問い合わせ受付を、本文・氏名・メールを含めずに記録する。
        conn.execute(
            "INSERT INTO access_audit_logs (source, event_kind, tenant_code, actor, decision, detail) "
            "VALUES (%s, %s, %s, %s, %s, %s)",
            ("portal", "contact", None, None, "received", "inquiry accepted"),
        )
    return JSONResponse({"status": "received"}, status_code=201)
