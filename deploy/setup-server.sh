#!/usr/bin/env bash
# Sets up Sellbird for Oyefilmy on a fresh Ubuntu 22.04/24.04 server, so it
# finds leads and sends email around the clock. Run as root:
#   curl -fsSL https://raw.githubusercontent.com/oyefilmy/sellbird/main/deploy/setup-server.sh -o setup.sh && sudo bash setup.sh
# Safe to run again: it keeps an existing .env and config unless you say otherwise.
set -euo pipefail

APP_USER=sellbird
REPO=https://github.com/oyefilmy/sellbird.git

if [ "$(id -u)" -ne 0 ]; then echo "Run this as root (sudo bash setup.sh)."; exit 1; fi

echo "== 1/6 Installing Docker and git =="
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq git python3 ca-certificates
if ! command -v docker >/dev/null; then
  apt-get install -y -qq docker.io
fi
if ! docker compose version >/dev/null 2>&1; then
  apt-get install -y -qq docker-compose-v2 || apt-get install -y -qq docker-compose-plugin
fi
systemctl enable --now docker

echo "== 2/6 Creating the $APP_USER user and getting the code =="
id "$APP_USER" >/dev/null 2>&1 || useradd --create-home --shell /bin/bash "$APP_USER"
usermod -aG docker "$APP_USER"
HOME_DIR=$(getent passwd "$APP_USER" | cut -d: -f6)
DIR="$HOME_DIR/sellbird"
if [ -d "$DIR/.git" ]; then
  sudo -u "$APP_USER" git -C "$DIR" pull --ff-only
else
  sudo -u "$APP_USER" git clone -q "$REPO" "$DIR"
fi
sudo -u "$APP_USER" mkdir -p "$HOME_DIR/.claude"

ask() { local p="$1" d="${2:-}" v; read -r -p "$p${d:+ [$d]}: " v </dev/tty; echo "${v:-$d}"; }
ask_secret() { local p="$1" v; read -r -s -p "$p: " v </dev/tty; echo >&2; echo "$v"; }

redo=y
if [ -f "$DIR/sellbird.local.yaml" ] && [ -f "$DIR/.env" ]; then
  redo=$(ask "Config and .env already exist. Enter your details again? (y/n)" n)
fi

if [ "$redo" = y ]; then
  echo "== 3/6 Your details (typed here, stored only on this server) =="
  NAME=$(ask "Your first name, used to sign emails")
  EMAIL=$(ask "The Gmail (or Workspace) address Sellbird sends from")
  SMTP_HOST=$(ask "SMTP server" smtp.gmail.com)
  IMAP_HOST=$(ask "IMAP server" imap.gmail.com)
  SMTP_PASSWORD=$(ask_secret "Google app password for $EMAIL (16 letters)")
  REOON=$(ask_secret "Reoon API key (email checker; without it nothing is sent)")
  TINYFISH=$(ask_secret "TinyFish API key for finding companies (free; Enter to skip)")
  SERPER=$(ask_secret "Serper API key, 2,500 free searches (Enter to skip)")
  BOOKING=$(ask "Booking link (Cal.com/Calendly), or press Enter to skip" "")
  POSTAL=$(ask "Business postal address for X DOT AI")
  WARMUP=$(ask "Date warmup started on this mailbox (YYYY-MM-DD)" "$(date +%F)")

  NAME="$NAME" EMAIL="$EMAIL" BOOKING="$BOOKING" POSTAL="$POSTAL" WARMUP="$WARMUP" \
  SMTP_HOST="$SMTP_HOST" IMAP_HOST="$IMAP_HOST" SMTP_PASSWORD="$SMTP_PASSWORD" REOON="$REOON" TINYFISH="$TINYFISH" SERPER="$SERPER" \
  DIR="$DIR" python3 - <<'PY'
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
vals = {"SMTP_HOST": os.environ["SMTP_HOST"], "SMTP_PORT": "587",
        "SMTP_USERNAME": os.environ["EMAIL"], "SMTP_PASSWORD": os.environ["SMTP_PASSWORD"],
        "IMAP_HOST": os.environ["IMAP_HOST"], "IMAP_PORT": "993",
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
  chown "$APP_USER:$APP_USER" "$DIR/sellbird.local.yaml" "$DIR/.env"
  chmod 600 "$DIR/.env"
fi

UIDS="SELLBIRD_UID=$(id -u "$APP_USER") SELLBIRD_GID=$(id -g "$APP_USER")"
DC="cd $DIR && env $UIDS docker compose -f docker-compose.yml -f deploy/docker-compose.server.yml"
as_app() { sudo -iu "$APP_USER" bash -c "$1"; }

echo "== 4/6 Building Sellbird (takes a few minutes) =="
as_app "$DC build -q"

if [ ! -s "$HOME_DIR/.claude/.credentials.json" ]; then
  echo "== 5/6 Sign in to Claude =="
  echo "Claude Code opens next. Type /login, pick your Claude Pro or Max account,"
  echo "open the link it shows on any device, paste the code back, then type /exit."
  read -r -p "Press Enter to continue..." </dev/tty
  as_app "$DC run --rm --entrypoint claude sellbird" </dev/tty
else
  echo "== 5/6 Already signed in to Claude =="
fi

echo "== 6/6 Starting Sellbird =="
as_app "$DC run --rm sellbird signals --confirm free" || true
as_app "$DC up -d"
sleep 5
as_app "$DC ps"
echo
echo "Done. Sellbird now finds leads and sends email by itself, every 15 minutes."
echo "Cold email starts 14 days after your warmup date, then ramps from 3 to 15 a day."
echo "Logs:      sudo -iu $APP_USER bash -c '$DC logs -f heartbeat'"
echo "Dashboard: from your laptop run  ssh -L 5555:127.0.0.1:5555 root@<server-ip>"
echo "           then open the unlock link from: sudo -iu $APP_USER bash -c '$DC logs sellbird | grep -i 127.0.0.1'"
echo "Stop all:  sudo -iu $APP_USER bash -c '$DC down'"
