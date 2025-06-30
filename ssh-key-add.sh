#!/bin/sh
# ログイン用の公開鍵を ssh_keys/<端末名>.pub に登録する(既にあれば置き換える)。make ssh-key-add から呼ぶ
set -eu
cd "$(dirname "$0")"

die() {
  echo "$1" >&2
  exit 1
}

name=${SSH_KEY_NAME:-}
case "$name" in
  "" | *[!a-z0-9-]* | -*) die "NAME に端末名を英小文字・数字・ハイフンで指定してください(例: make ssh-key-add NAME=s26)" ;;
esac

echo "公開鍵(1行)を貼り付けて Enter を押してください:" >&2
IFS= read -r key || [ -n "$key" ] || die "公開鍵が入力されませんでした"
case "$key" in
  *"PRIVATE KEY"*) die "秘密鍵は登録できません。公開鍵を指定してください" ;;
  "ssh-ed25519 "* | "ssh-rsa "* | "ecdsa-sha2-"* | "sk-ssh-ed25519@openssh.com "* | "sk-ecdsa-sha2-"*) ;;
  *) die "公開鍵の形式ではありません" ;;
esac
printf '%s\n' "$key" | ssh-keygen -lf - >/dev/null 2>&1 || die "公開鍵として読み取れません。途中で切れていないか確認してください"

# 元のコメントにはメールアドレスなどが入ることがあるため、端末名に置き換える
file=ssh_keys/$name.pub
printf '%s\n' "$key" | awk -v name="$name" '{ print $1 " " $2 " " name }' > "$file"
# flake は git が把握していないファイルを読まない
git add -N "$file"
echo "$file を更新しました: $(ssh-keygen -lf "$file")"
