#!/usr/bin/env bash
# scout 模組 1／3：用 Haiku 編當天簡報。只寫入 scout 資料庫，不碰網站與 Telegram。
set -uo pipefail
SVC=$(cd "$(dirname "$0")/.." && pwd)   # ~/services/scout
A=$SVC/data
export PATH="$HOME/.local/bin:/usr/bin:/bin"
TODAY=$(date +%F); LOG="$A/logs/generate-$TODAY.log"
umask 077; mkdir -p "$A/logs" "$A/run" "$A/claude"
exec 9>"$A/generate.lock"; flock -n 9 || exit 0
exec >>"$LOG" 2>&1
find "$A/logs" -name '*.log' -mtime +30 -delete

log() { printf '[%s] %s\n' "$(date +%T)" "$*"; }
env_get() { grep -E "^$1=" "$SVC/.env" | tail -1 | cut -d= -f2- || true; }
push() {
  local url; url=$(env_get KUMA_PUSH_URL_SCOUT_GENERATE); url=${url%%\?*}
  [ -n "$url" ] || return 0
  curl -fsS -m 10 --retry 2 -G "$url" --data-urlencode "status=$1" --data-urlencode "msg=$2" --data-urlencode "ping=" >/dev/null || log "Kuma 回報失敗"
}
# 失敗時直接發一則 Telegram 告警（沒設定就略過）。不經 telegram.py，兩個模組仍互不依賴。
# token 經 stdin 傳給 curl，不出現在程序參數裡
alert() {
  local token chat; token=$(env_get TELEGRAM_BOT_TOKEN); chat=$(env_get TELEGRAM_CHAT_ID)
  [ -n "$token" ] && [ -n "$chat" ] || return 0
  printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$token" \
    | curl -fsS -m 15 -K - --data-urlencode "chat_id=$chat" \
        --data-urlencode "text=⚠️ 科技精選 $TODAY 產生失敗：$1（log：$A/logs/generate-$TODAY.log）" >/dev/null \
    || log "Telegram 告警失敗"
}
has_digest() { scout digest show "$TODAY" --json >/dev/null 2>&1; }

if has_digest; then log "今天已有簡報，略過"; push up "already exists"; exit 0; fi

log "fetch"
scout fetch --json | jq -c '{ok, data: (.data | {new, sources_ok, sources_failed})}' || log "fetch 有問題，仍用既有候選繼續"

KEY=$(env_get SCOUT_LITELLM_KEY)
if [ -z "$KEY" ]; then log "缺少 SCOUT_LITELLM_KEY"; push down "missing key"; alert "$SVC/.env 缺少 SCOUT_LITELLM_KEY"; exit 1; fi

cd "$A/run" || exit 1
for attempt in 1 2; do
  rm -f picks.json
  log "第 $attempt 次編輯"
  CLAUDE_CONFIG_DIR="$A/claude" \
  ANTHROPIC_BASE_URL="${SCOUT_LLM_BASE_URL:-https://llm.home.chlinandy.com}" \
  ANTHROPIC_AUTH_TOKEN="$KEY" \
  ANTHROPIC_DEFAULT_HAIKU_MODEL=claude-haiku-5-5 \
  ANTHROPIC_SMALL_FAST_MODEL=claude-haiku-5-5 \
  CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
  timeout 600 claude -p "$(sed "s#{{RUN}}#$A/run#g" "$SVC/deploy/generate-prompt.md")" \
    --model claude-haiku-5-5 \
    --tools Bash Read Write Edit \
    --allowedTools 'Bash(scout candidates:*)' 'Bash(scout read:*)' 'Bash(scout digest create:*)' \
      "Read(/$A/run/**)" "Write(/$A/run/**)" "Edit(/$A/run/**)" \
    --disallowedTools 'Bash(scout digest create * --replace*)' \
    --permission-mode dontAsk --strict-mcp-config --no-session-persistence \
    --max-budget-usd 0.5 --output-format json </dev/null \
    | jq -c '{is_error, subtype, num_turns, result, cost: .total_cost_usd, denied: [.permission_denials[]? | (.tool_name + " " + ((.tool_input.command // .tool_input.file_path // "") | tostring | .[0:80]))]}'
  log "claude 結束（rc=${PIPESTATUS[0]}）"
  if has_digest; then
    N=$(scout digest show "$TODAY" --json | jq '.data.digest.items | length')
    log "完成：$N 則"; push up "$N items"; exit 0
  fi
  [ "$attempt" = 1 ] && sleep 120
done
log "兩次都失敗"; push down "no digest after 2 attempts"; alert "AI 編輯兩次都沒有建立簡報"; exit 1
