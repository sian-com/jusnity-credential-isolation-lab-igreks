#!/bin/sh
# テナント（顧客ごとの配信環境）を新しく作るときの構築スクリプト（教材用の架空の例）。
#
# 設定の問題（原因4 の構造）：
#   このスクリプトには、すべてのテナントに共通で効く管理用アカウント（マスター）の
#   ID とパスワードがそのまま書かれている。しかもこのスクリプトが公開ポータルの
#   サーバー上に、Web 実行ユーザーからも読める形で置かれている。
#   1 つの認証情報の漏えいが、全テナントへの侵入につながる状態になっている。
#
# 架空の値のみ。実在の認証情報ではない。

LAB_MASTER_ID="lab_master"
LAB_MASTER_PASSWORD="demo_master_pass_change_me"

TENANT_CODE="$1"
echo "provisioning tenant: ${TENANT_CODE}"
echo "registering master account ${LAB_MASTER_ID} on tenant ${TENANT_CODE}"
# （以降、架空の構築処理が続く想定）
