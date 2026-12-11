-- 教材用の架空データ。実在の組織・顧客・ドメイン・個人とは関係ありません。

-- ===== 接続ロール =====
CREATE ROLE portal_web LOGIN PASSWORD 'portal_web_demo_pass';
CREATE ROLE tenant_app LOGIN PASSWORD 'tenant_app_demo_pass';

-- ===== 公開ポータル用のデータ（lab_portal） =====
CREATE TABLE portal_columns (
    column_id   integer PRIMARY KEY,
    title       text NOT NULL,
    summary     text NOT NULL
);

INSERT INTO portal_columns (column_id, title, summary) VALUES
    (1, '配信設定の基本', '配信リストの作り方と、送信前に確かめる項目をまとめた架空のコラムです。'),
    (2, '迷惑メールと判定されないために', '送信ドメイン認証の考え方を紹介する架空のコラムです。'),
    (3, '配信停止の受け付け方', '配信停止の手続きを分かりやすくする工夫を紹介する架空のコラムです。');

CREATE TABLE portal_inquiries (
    inquiry_id      serial PRIMARY KEY,
    contact_name    text NOT NULL,
    contact_email   text NOT NULL,
    contact_message text NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now()
);

-- テナント（顧客ごとの配信環境）の購読者サンプル（架空）
CREATE TABLE tenant_subscribers (
    subscriber_id integer PRIMARY KEY,
    tenant_code   text NOT NULL,
    display_name  text NOT NULL,
    email         text NOT NULL
);

INSERT INTO tenant_subscribers (subscriber_id, tenant_code, display_name, email) VALUES
    (1, 'alpha',   '山田 太郎', 'taro.yamada@example.invalid'),
    (2, 'alpha',   '佐藤 花子', 'hanako.sato@example.invalid'),
    (3, 'bravo',   '鈴木 一郎', 'ichiro.suzuki@example.invalid'),
    (4, 'charlie', '田中 次郎', 'jiro.tanaka@example.invalid'),
    (5, 'charlie', '高橋 三郎', 'saburo.takahashi@example.invalid');

-- 監査ログ（教材独自）。main では誰も書き込まないため空のまま。
-- 個人情報の本文・認証情報は入れない設計。
CREATE TABLE access_audit_logs (
    log_id      serial PRIMARY KEY,
    source      text NOT NULL,
    event_kind  text NOT NULL,
    tenant_code text,
    actor       text,
    decision    text NOT NULL,
    detail      text,
    created_at  timestamptz NOT NULL DEFAULT now()
);

GRANT SELECT ON portal_columns TO portal_web;
-- 問い合わせは INSERT のみ付与（SELECT は不要。漏えい時の過去問い合わせ閲覧を防ぐ）
GRANT INSERT ON portal_inquiries TO portal_web;
GRANT USAGE ON SEQUENCE portal_inquiries_inquiry_id_seq TO portal_web;
GRANT SELECT ON tenant_subscribers TO tenant_app;
-- 監査ログは両ロールが追記できる（解答で記録を実装するため。main では未使用）
GRANT INSERT ON access_audit_logs TO portal_web, tenant_app;
GRANT USAGE ON SEQUENCE access_audit_logs_log_id_seq TO portal_web, tenant_app;

-- ===== 検証用DB（lab_staging） =====
-- 修正（層3）：検証用データに本番ホスト名を使わず、架空の検証専用ホスト名にする。
-- さらに公開ポータルの接続ロール（portal_web）からは検証用DBへ接続・参照できないようにする。
CREATE DATABASE lab_staging;
\connect lab_staging

CREATE TABLE staging_tenant_samples (
    sample_id   integer PRIMARY KEY,
    tenant_code text NOT NULL,
    hostname    text NOT NULL,
    note        text NOT NULL
);

INSERT INTO staging_tenant_samples (sample_id, tenant_code, hostname, note) VALUES
    (1, 'alpha',   'alpha.staging.lab.example.jp',   '配信画面の表示確認用（検証専用の架空ホスト名）'),
    (2, 'bravo',   'bravo.staging.lab.example.jp',   '配信予約の確認用（検証専用の架空ホスト名）'),
    (3, 'charlie', 'charlie.staging.lab.example.jp', '配信停止の確認用（検証専用の架空ホスト名）');

-- 検証用DBは公開ポータルの接続ロールから到達できないようにする
REVOKE CONNECT ON DATABASE lab_staging FROM PUBLIC;
REVOKE ALL ON staging_tenant_samples FROM PUBLIC;
