FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Web サーバーの実行ユーザー（非 root）
RUN useradd --uid 10001 --create-home --shell /usr/sbin/nologin lab_web

COPY main.py .

# 設定の問題（原因4 の構造）：全テナント共通の管理用アカウントを書いた構築スクリプトを、
# 公開ポータルのサーバー上に、Web 実行ユーザー（lab_web）からも読める権限で置いている。
COPY ops/ /opt/portal/ops/
RUN chmod -R a+rX /opt/portal/ops

USER lab_web
EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
