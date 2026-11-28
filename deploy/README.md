# deploy：每日科技簡報（Cubi N9 上的實例）

這個目錄是 scout 在作者家用伺服器上的**每日排程**：用 Claude Code（Haiku，經自架 LiteLLM）挑新聞、寫摘要，再匯出網站並推 Telegram。
scout 本身不呼叫 LLM、不通知人（見根目錄 `AGENTS.md`）；這些都是這裡的腳本做的。

## 三個獨立模組

彼此不呼叫，都只讀 scout 資料庫（`~/.scout`），可重複執行；任何一個失敗都不影響另外兩個。

| 排程 | 腳本 | 做什麼 |
|---|---|---|
| 07:00 | `generate.sh` | `scout fetch` 後由 `claude -p` 挑 5–7 則並寫摘要（`generate-prompt.md`），失敗重試一次；兩次都失敗或缺金鑰時直接發 Telegram 告警 |
| 07:25、08:10 | `site.sh` | `scout digest export` 到 `~/sites/.releases/scout/<時間戳>`，再原子切換 `~/sites/scout`（相對 symlink），保留 3 份 |
| 07:30、08:15 | `telegram.py` | 當天簡報用純文字推 Telegram；記錄已發段數，不會重發 |

crontab：

```
0 7 * * *  ~/services/scout/deploy/generate.sh
25 7 * * * ~/services/scout/deploy/site.sh
30 7 * * * ~/services/scout/deploy/telegram.py
10 8 * * * ~/services/scout/deploy/site.sh
15 8 * * * ~/services/scout/deploy/telegram.py
```

## 實例資料（不進 git）

| 路徑 | 內容 |
|---|---|
| `.env`（600） | 見 `.env.example` |
| `data/claude/` | `claude -p` 專用的設定目錄（`CLAUDE_CONFIG_DIR`），和使用者自己的 Claude Code 分開 |
| `data/run/` | AI 寫的 `picks.json`、Telegram 已發段數 |
| `data/logs/` | 每個模組每天一個 log，保留 30 天 |
| `~/.scout` | scout 資料庫（來源、文章、簡報） |
| `~/sites/scout` | 網站成品，由 homelab 的 Caddy 提供（`scout.chlinandy.com` 公開、`scout.home.chlinandy.com` tailnet） |

## 權限與安全

- AI 會讀外部網頁，所以 `claude -p` 只開 `scout candidates／read／digest create` 與 `data/run/` 的讀寫，禁止 `--replace`，單次上限 $0.5。
- LiteLLM 虛擬金鑰 `scout-daily` 只允許 `claude-haiku-5-5`、$5／30 天，由 homelab 發（見 homelab README「申請 LiteLLM 虛擬金鑰」）。
- Telegram 以純文字發送（不用 `parse_mode`），token 不出現在程序參數或 log。

## 監控

- 每天早上沒收到 Telegram 就是有問題；log 在 `data/logs/`。
- 可選：在 Uptime Kuma 建三個 Push 監控（Heartbeat Interval 90000、Retries 0），把 Push URL 填進 `.env` 的 `KUMA_PUSH_URL_SCOUT_*`。目前未啟用。
- 網站在線由 homelab 的 Kuma 監控（`scout.home`、`scout.chlinandy.com`）。

## 備份

由 homelab 的 `scripts/backup.sh` 的「應用資料清單」涵蓋：`data/`（排除 logs）、`.env`、`~/.scout`。
