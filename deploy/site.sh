#!/usr/bin/env bash
# scout 模組 2／3：把 scout 資料庫匯出成靜態網站。不呼叫 AI，不碰 Telegram。可重複執行。
# 原子切換（homelab README「接入應用」第 2 條）：先完整匯出到 ~/sites/.releases/scout/<時間戳>，
# 再把 ~/sites/scout 這個相對 symlink 換過去；保留最近 KEEP 份。
set -uo pipefail
SVC=$(cd "$(dirname "$0")/.." && pwd)   # ~/services/scout
A=$SVC/data
SITES=$HOME/sites; NAME=scout; KEEP=3
export PATH="$HOME/.local/bin:/usr/bin:/bin"
TODAY=$(date +%F)
umask 077; mkdir -p "$A/logs"
exec 9>"$A/site.lock"; flock -n 9 || exit 0
exec >>"$A/logs/site-$TODAY.log" 2>&1
log() { printf '[%s] %s\n' "$(date +%T)" "$*"; }
env_get() { grep -E "^$1=" "$SVC/.env" | tail -1 | cut -d= -f2- || true; }
push() {
  local url; url=$(env_get KUMA_PUSH_URL_SCOUT_SITE); url=${url%%\?*}
  [ -n "$url" ] || return 0
  curl -fsS -m 10 --retry 2 -G "$url" --data-urlencode "status=$1" --data-urlencode "msg=$2" --data-urlencode "ping=" >/dev/null || log "Kuma 回報失敗"
}
umask 022
STAMP=$(date +%Y%m%d-%H%M%S)
REL=".releases/$NAME/$STAMP"
mkdir -p "$SITES/.releases/$NAME"
if ! scout digest export --out "$SITES/$REL" --json | jq -e '.ok' >/dev/null || [ ! -f "$SITES/$REL/index.html" ]; then
  log "匯出失敗"; rm -rf -- "${SITES:?}/${REL:?}"; push down "export failed"; exit 1
fi
ln -sfn "$REL" "$SITES/$NAME.new" && mv -T "$SITES/$NAME.new" "$SITES/$NAME"
if [ -f "$SITES/$REL/$TODAY.html" ]; then log "已匯出並切換到 $STAMP（含今天）"; push up "fresh"; else log "已匯出並切換到 $STAMP，但今天還沒有簡報"; push up "no digest today"; fi
# 保留最近 KEEP 份；目前使用中的那份一定保留
CUR=$(basename "$(readlink "$SITES/$NAME")")
ls -1 "$SITES/.releases/$NAME" | sort | head -n -"$KEEP" | while read -r old; do
  [ "$old" = "$CUR" ] && continue
  rm -rf -- "${SITES:?}/.releases/${NAME:?}/${old:?}"
done
