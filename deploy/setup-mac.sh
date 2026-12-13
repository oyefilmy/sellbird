#!/usr/bin/env bash
# Sets up Sellbird for Oyefilmy on a Mac (e.g. a Mac mini left on at home), so
# it finds leads and sends email around the clock. Run in Terminal as your
# normal user (not with sudo):
#   curl -fsSL https://raw.githubusercontent.com/oyefilmy/sellbird/main/deploy/setup-mac.sh -o setup-mac.sh && bash setup-mac.sh
# Safe to run again: it keeps an existing .env and config unless you say otherwise.
set -euo pipefail

REPO=https://github.com/oyefilmy/sellbird.git
DIR="$HOME/sellbird"
AGENTS="$HOME/Library/LaunchAgents"
LOGS="$HOME/Library/Logs/sellbird"
LABEL_RUN=ai.oyefilmy.sellbird.heartbeat
LABEL_DASH=ai.oyefilmy.sellbird.dashboard

if [ "$(uname)" != Darwin ]; then echo "This installer is for macOS. Use setup-server.sh on Linux."; exit 1; fi
if [ "$(id -u)" -eq 0 ]; then echo "Run this as your normal user, without sudo."; exit 1; fi

ask() { local p="$1" d="${2:-}" v; read -r -p "$p${d:+ [$d]}: " v </dev/tty; echo "${v:-$d}"; }
ask_secret() { local p="$1" v; read -r -s -p "$p: " v </dev/tty; echo >&2; echo "$v"; }

echo "== 1/7 Installing Homebrew, Python 3.13 and git =="
if ! command -v brew >/dev/null; then
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$b" ] && eval "$("$b" shellenv)"; done
fi
if ! command -v brew >/dev/null; then
  installer="$(mktemp)"
  curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$installer"
  /bin/bash "$installer" </dev/tty
  rm -f "$installer"
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$b" ] && eval "$("$b" shellenv)"; done
fi
brew install -q python@3.13 git
PY="$(brew --prefix python@3.13)/bin/python3.13"

echo "== 2/7 Installing the Claude CLI =="
export PATH="$HOME/.local/bin:$PATH"
if ! command -v claude >/dev/null; then
  installer="$(mktemp)"
  curl -fsSL https://claude.ai/install.sh -o "$installer"
  bash "$installer"
  rm -f "$installer"
else
  claude update || true
fi
CLAUDE_BIN="$(command -v claude)"

echo "== 3/7 Getting the code and installing Sellbird =="
if [ -d "$DIR/.git" ]; then
  git -C "$DIR" pull --ff-only
else
  git clone -q "$REPO" "$DIR"
fi
cd "$DIR"
if [ ! -x .venv/bin/python ] || ! .venv/bin/python -c 'import sys; sys.exit(sys.version_info < (3, 11))'; then
  rm -rf .venv
  "$PY" -m venv .venv
fi
.venv/bin/pip install -q --upgrade pip
.venv/bin/pip install -q -e .
.venv/bin/python -m playwright install chromium
mkdir -p data "$LOGS" "$AGENTS"

redo=y
if [ -f sellbird.local.yaml ] && [ -f .env ]; then
  redo=$(ask "Config and .env already exist. Enter your details again? (y/n)" n)
fi

if [ "$redo" = y ]; then
  echo "== 4/7 Your details (typed here, stored only on this Mac) =="
  NAME=$(ask "Your first name, used to sign emails")
  EMAIL=$(ask "The Gmail address Sellbird sends from")
  SMTP_PASSWORD=$(ask_secret "Google app password for $EMAIL (16 letters)")
  SMTP_PASSWORD="${SMTP_PASSWORD// /}"
  REOON=$(ask_secret "Reoon API key (email checker; without it nothing is sent)")
  TINYFISH=$(ask_secret "TinyFish API key for finding companies (free; Enter to skip)")
  SERPER=$(ask_secret "Serper API key, 2,500 free searches (Enter to skip)")
  BOOKING=$(ask "Booking link (Cal.com/Calendly), or press Enter to skip" "")
  POSTAL=$(ask "Business postal address for X DOT AI")
  WARMUP=$(ask "Date warmup started on this mailbox (YYYY-MM-DD)" "$(date +%F)")

  NAME="$NAME" EMAIL="$EMAIL" BOOKING="$BOOKING" POSTAL="$POSTAL" WARMUP="$WARMUP" \
  SMTP_PASSWORD="$SMTP_PASSWORD" REOON="$REOON" TINYFISH="$TINYFISH" SERPER="$SERPER" \
  DIR="$DIR" "$PY" - <<'PY'
import json, os, re
d = os.environ["DIR"]
q = lambda v: json.dumps(v)[1:-1]  # escape for a double-quoted YAML string
t = open(f"{d}/deploy/oyefilmy.yaml").read()
for k, v in {"__NAME__": "NAME", "__EMAIL__": "EMAIL", "__BOOKING_URL__": "BOOKING",
             "__POSTAL_ADDRESS__": "POSTAL", "__WARMUP_START__": "WARMUP"}.items():
    t = t.replace(k, q(os.environ[v]))
open(f"{d}/sellbird.local.yaml", "w").write(t)

env_path = f"{d}/.env"
src = open(env_path).read() if os.path.exists(env_path) else open(f"{d}/.env.example").read()
vals = {"SMTP_HOST": "smtp.gmail.com", "SMTP_PORT": "587",
        "SMTP_USERNAME": os.environ["EMAIL"], "SMTP_PASSWORD": os.environ["SMTP_PASSWORD"],
        "IMAP_HOST": "imap.gmail.com", "IMAP_PORT": "993",
        "IMAP_USERNAME": os.environ["EMAIL"], "IMAP_PASSWORD": os.environ["SMTP_PASSWORD"],
        "REOON_API_KEY": os.environ["REOON"]}
for k, env in (("TINYFISH_API_KEY", "TINYFISH"), ("SERPER_API_KEY", "SERPER")):
    if os.environ.get(env):
        vals[k] = os.environ[env]
for k, v in vals.items():
    line = f"{k}={v}"
    if re.search(rf"^{k}=.*$", src, flags=re.M):
        src = re.sub(rf"^{k}=.*$", lambda m: line, src, count=1, flags=re.M)
    else:
        src += f"\n{line}\n"
open(env_path, "w").write(src)
PY
  chmod 600 .env
else
  echo "== 4/7 Keeping your existing details =="
fi

# A background service can't always unlock the login keychain (after a restart
# with nobody signed in, for example), so Sellbird uses a long-lived Claude
# token kept in .env instead.
if ! grep -q '^CLAUDE_CODE_OAUTH_TOKEN=.\+' .env; then
  echo "== 5/7 Sign in to Claude =="
  echo "Next, Claude opens a sign-in page. Pick your Claude Pro or Max account."
  echo "When Terminal shows a long token starting with sk-ant-, copy it,"
  echo "then paste it at the prompt that follows (it won't show as you paste)."
  read -r -p "Press Enter to continue..." </dev/tty
  "$CLAUDE_BIN" setup-token </dev/tty || true
  TOKEN=$(ask_secret "Paste the token here")
  TOKEN="${TOKEN//[[:space:]]/}"
  if [ -z "$TOKEN" ]; then echo "No token given. Run this installer again when you have it."; exit 1; fi
  TOKEN="$TOKEN" "$PY" - <<'PY'
import os, re
p = ".env"; src = open(p).read(); line = "CLAUDE_CODE_OAUTH_TOKEN=" + os.environ["TOKEN"]
if re.search(r"^CLAUDE_CODE_OAUTH_TOKEN=.*$", src, flags=re.M):
    src = re.sub(r"^CLAUDE_CODE_OAUTH_TOKEN=.*$", lambda m: line, src, count=1, flags=re.M)
else:
    src += f"\n{line}\n"
open(p, "w").write(src)
PY
  chmod 600 .env
else
  echo "== 5/7 Already signed in to Claude =="
fi

echo "== 6/7 Keeping the Mac awake (asks for your Mac password) =="
# Never sleep the system, wake after a power cut, and restart if it freezes.
# The display may still turn off; that's fine.
sudo pmset -a sleep 0 disksleep 0 autorestart 1 womp 1 powernap 0
sudo pmset -a displaysleep 15
sudo systemsetup -setrestartfreeze on >/dev/null 2>&1 || true

echo "== 7/7 Starting Sellbird as background services =="
PATH_LINE="$DIR/.venv/bin:$HOME/.local/bin:$(dirname "$CLAUDE_BIN"):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
write_agent() {  # label, sellbird subcommand, log name, keep-awake?
  local label="$1" cmd="$2" log="$3" args
  if [ "$4" = y ]; then
    args="<string>/usr/bin/caffeinate</string><string>-is</string><string>$DIR/.venv/bin/sellbird</string><string>$cmd</string>"
  else
    args="<string>$DIR/.venv/bin/sellbird</string><string>$cmd</string>"
  fi
  cat > "$AGENTS/$label.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array>$args</array>
  <key>WorkingDirectory</key><string>$DIR</string>
  <key>EnvironmentVariables</key><dict>
    <key>PATH</key><string>$PATH_LINE</string>
    <key>HOME</key><string>$HOME</string>
    <key>PYTHONUNBUFFERED</key><string>1</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$LOGS/$log.log</string>
  <key>StandardErrorPath</key><string>$LOGS/$log.log</string>
</dict>
</plist>
EOF
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$AGENTS/$label.plist"
  launchctl enable "gui/$(id -u)/$label"
}

.venv/bin/sellbird signals --confirm free || true
write_agent "$LABEL_RUN" run heartbeat y
write_agent "$LABEL_DASH" dashboard dashboard n
sleep 5
launchctl print "gui/$(id -u)/$LABEL_RUN" | grep -E '^\s*state' || true
launchctl print "gui/$(id -u)/$LABEL_DASH" | grep -E '^\s*state' || true

cat <<EOF

Done. Sellbird now finds leads and sends email by itself, every 15 minutes,
and starts again by itself after a restart once you're signed in to the Mac.
Cold email starts 14 days after your warmup date, then ramps from 3 to 15 a day.

Important: turn on automatic sign-in so it comes back after a power cut:
  System Settings > Users & Groups > "Automatically log in as" > your user.
  (Not offered while FileVault is on; then sign in once after each restart.)

Logs:       tail -f "$LOGS/heartbeat.log"
Dashboard:  open "\$(cd "$DIR" && .venv/bin/sellbird dashboard --url)"
Status:     cd "$DIR" && .venv/bin/sellbird status
Warmup:     cd "$DIR" && .venv/bin/sellbird warmup
Stop all:   launchctl bootout gui/\$(id -u)/$LABEL_RUN; launchctl bootout gui/\$(id -u)/$LABEL_DASH
Update:     run this installer again.
EOF
