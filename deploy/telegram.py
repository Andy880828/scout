#!/usr/bin/env python3
"""scout 模組 3／3：把當天簡報推到 Telegram。只讀 scout 資料庫，不依賴網站。可重複執行，不會重發。"""
import datetime, json, os, pathlib, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

SVC = pathlib.Path(__file__).resolve().parent.parent  # ~/services/scout
A = SVC / "data"
SITE = "https://scout.chlinandy.com"
MAX_LEN = 3800  # Telegram 單則上限 4096，留餘裕
TODAY = datetime.date.today().isoformat()
os.environ["PATH"] = f"{pathlib.Path.home()}/.local/bin:/usr/bin:/bin"
os.umask(0o077)
(A / "logs").mkdir(parents=True, exist_ok=True)
LOG = open(A / "logs" / f"telegram-{TODAY}.log", "a", buffering=1)


def log(msg):
    print(f"[{datetime.datetime.now():%H:%M:%S}] {msg}", file=LOG)


def env_get(name):
    for line in (SVC / ".env").read_text().splitlines():
        if line.startswith(name + "="):
            return line.split("=", 1)[1].strip()
    return ""


def push(status, msg):
    url = env_get("KUMA_PUSH_URL_SCOUT_TELEGRAM").split("?", 1)[0]
    if not url:
        return
    try:
        q = urllib.parse.urlencode({"status": status, "msg": msg, "ping": ""})
        urllib.request.urlopen(f"{url}?{q}", timeout=10).read()
    except Exception as e:
        log(f"Kuma 回報失敗：{type(e).__name__}")


def split(text):
    parts, cur = [], ""
    for para in text.split("\n\n"):
        if cur and len(cur) + len(para) + 2 > MAX_LEN:
            parts.append(cur)
            cur = ""
        cur = f"{cur}\n\n{para}" if cur else para
        while len(cur) > MAX_LEN:
            parts.append(cur[:MAX_LEN])
            cur = cur[MAX_LEN:]
    if cur:
        parts.append(cur)
    return parts


def send(token, chat, text):
    # 不用 parse_mode：內容來自外部網站，以純文字發送
    body = urllib.parse.urlencode({"chat_id": chat, "text": text, "disable_web_page_preview": "true"}).encode()
    for _ in range(3):
        try:
            urllib.request.urlopen(f"https://api.telegram.org/bot{token}/sendMessage", body, timeout=20).read()
            return
        except urllib.error.HTTPError as e:  # 例外訊息不記錄網址，網址含 token
            if e.code == 429:
                time.sleep(int(json.load(e).get("parameters", {}).get("retry_after", 5)) + 1)
                continue
            raise RuntimeError(f"HTTP {e.code}") from None
        except OSError as e:
            time.sleep(5)
            last = type(e).__name__
    raise RuntimeError(locals().get("last", "rate limited"))


def main():
    token, chat = env_get("TELEGRAM_BOT_TOKEN"), env_get("TELEGRAM_CHAT_ID")
    if not token or not chat:
        log("尚未設定 TELEGRAM_BOT_TOKEN／TELEGRAM_CHAT_ID，略過")
        return 0
    r = subprocess.run(["scout", "digest", "show", TODAY, "--json"], capture_output=True, text=True)
    if r.returncode != 0:
        log("今天還沒有簡報，略過")
        push("up", "no digest today")
        return 0
    parts = split(json.loads(r.stdout)["data"]["text"].rstrip() + f"\n\n完整版面：{SITE}")
    state = A / "run" / f"telegram-sent-{TODAY}"
    (A / "run").mkdir(parents=True, exist_ok=True)
    done = int(state.read_text()) if state.exists() else 0
    try:
        for i in range(done, len(parts)):
            send(token, chat, parts[i])
            state.write_text(str(i + 1))
    except RuntimeError as e:
        log(f"發送失敗：{e}")
        push("down", "send failed")
        return 1
    log(f"完成：共 {len(parts)} 則，本次發送 {len(parts) - done} 則")
    push("up", f"{len(parts)} parts")
    for old in (A / "run").glob("telegram-sent-*"):
        if time.time() - old.stat().st_mtime > 7 * 86400:
            old.unlink()
    return 0


sys.exit(main())
