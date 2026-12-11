FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Web サーバーの実行ユーザー（非 root）
RUN useradd --uid 10001 --create-home --shell /usr/sbin/nologin lab_web

COPY main.py .

# 修正（層2）：共通マスター認証情報を含む構築スクリプトはポータルのサーバーに置かない。
# 構築用の秘密は外部から届かない社内側に分離する方針（公式の再発防止策に対応）。

USER lab_web
EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
