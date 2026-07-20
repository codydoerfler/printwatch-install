#!/usr/bin/env bash
#
# PrintWatch server installer — Mac & Raspberry Pi (and most Linux).
#
#   curl -fsSL https://raw.githubusercontent.com/codydoerfler/printwatch-install/main/install.sh | bash
#
# Installs the PrintWatch monitor server, sets it up to start automatically,
# and starts it. Then open the PrintWatch app — it will find this server on
# your network. Printers and your AI key are configured from the app; you do
# not edit any files by hand.
#
set -euo pipefail

REPO="codydoerfler/printwatch-install"
TARBALL_URL="https://github.com/${REPO}/releases/latest/download/printwatch-server.tar.gz"
INSTALL_DIR="${PRINTWATCH_DIR:-$HOME/printwatch-server}"
PORT="${PRINTWATCH_PORT:-3001}"
SERVICE_NAME="com.printwatch.server"   # macOS LaunchAgent label
UNIT_NAME="printwatch"                  # systemd unit name
UPDATE_SERVICE="com.printwatch.update" # macOS auto-update LaunchAgent label
AUTOUPDATE="${PRINTWATCH_AUTOUPDATE:-1}"  # nightly self-update; set 0 to disable
UPDATE_URL="https://raw.githubusercontent.com/${REPO}/main/update.sh"

say()  { printf '\033[1;36m▸\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

# --- prerequisites --------------------------------------------------------
command -v curl >/dev/null 2>&1 || die "curl is required."
PY="$(command -v python3 || true)"
[ -n "$PY" ] || die "python3 is required. Install it and re-run.
  • macOS:        xcode-select --install    (or: brew install python)
  • Raspberry Pi: sudo apt-get install -y python3 python3-venv python3-pip"
PYV="$("$PY" -c 'import sys;print("%d.%d"%sys.version_info[:2])')"
case "$PYV" in 3.9|3.1[0-9]) ;; *) warn "python $PYV detected; 3.9+ recommended." ;; esac

OS="$(uname -s)"
LAN_IP="$("$PY" - <<'EOF'
import socket
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
try:
    s.connect(("192.0.2.1",9)); print(s.getsockname()[0])
except Exception:
    print("127.0.0.1")
finally:
    s.close()
EOF
)"

say "Installing PrintWatch server to $INSTALL_DIR"
mkdir -p "$INSTALL_DIR"

# --- fetch + extract the server ------------------------------------------
say "Downloading the server…"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$TARBALL_URL" -o "$TMP/pw.tar.gz" \
  || die "Could not download the server from $TARBALL_URL"
tar -xzf "$TMP/pw.tar.gz" -C "$INSTALL_DIR" --strip-components=1
ok "Server files installed."

# --- python venv + deps ---------------------------------------------------
say "Setting up Python environment (this can take a minute)…"
"$PY" -m venv "$INSTALL_DIR/.venv"
"$INSTALL_DIR/.venv/bin/pip" install --quiet --upgrade pip
"$INSTALL_DIR/.venv/bin/pip" install --quiet -r "$INSTALL_DIR/requirements.txt"
ok "Dependencies installed."

# --- starter config (only if absent — never clobber an existing setup) ----
if [ ! -f "$INSTALL_DIR/config.json" ]; then
  if [ "$PORT" = "3001" ]; then
    printf '{ "printers": [] }\n' > "$INSTALL_DIR/config.json"
  else
    printf '{ "printers": [], "dashboard": { "port": %s } }\n' "$PORT" > "$INSTALL_DIR/config.json"
  fi
  ok "Created a starter config (you'll add printers from the app)."
else
  ok "Existing config kept."
fi

VENV_PY="$INSTALL_DIR/.venv/bin/python"

# --- install + start the service -----------------------------------------
start_macos() {
  local plist="$HOME/Library/LaunchAgents/${SERVICE_NAME}.plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>${SERVICE_NAME}</string>
  <key>ProgramArguments</key>
  <array><string>${VENV_PY}</string><string>-m</string><string>printwatch</string><string>run</string></array>
  <key>WorkingDirectory</key><string>${INSTALL_DIR}</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>${INSTALL_DIR}/printwatch.log</string>
  <key>StandardErrorPath</key><string>${INSTALL_DIR}/printwatch.log</string>
</dict></plist>
EOF
  launchctl bootout "gui/$(id -u)/${SERVICE_NAME}" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist"
  launchctl enable "gui/$(id -u)/${SERVICE_NAME}" 2>/dev/null || true
  ok "Installed a Login/LaunchAgent — starts automatically at login."
}

start_systemd() {
  local unit="/etc/systemd/system/${UNIT_NAME}.service"
  say "Installing a systemd service (needs sudo)…"
  sudo tee "$unit" >/dev/null <<EOF
[Unit]
Description=PrintWatch monitor server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$(id -un)
WorkingDirectory=${INSTALL_DIR}
ExecStart=${VENV_PY} -m printwatch run
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  sudo systemctl daemon-reload
  sudo systemctl enable --now "${UNIT_NAME}.service"
  ok "Installed a systemd service — starts automatically at boot."
}

start_fallback() {
  warn "No supported service manager found; starting in the background."
  nohup "$VENV_PY" -m printwatch run >"$INSTALL_DIR/printwatch.log" 2>&1 &
  warn "It will NOT restart on reboot. Re-run this command after a reboot,"
  warn "or set up a service manually (see the repo README)."
}

case "$OS" in
  Darwin) start_macos ;;
  Linux)  if command -v systemctl >/dev/null 2>&1; then start_systemd; else start_fallback; fi ;;
  *)      start_fallback ;;
esac

# --- nightly auto-update (opt-out with PRINTWATCH_AUTOUPDATE=0) ------------
install_update_macos() {
  local plist="$HOME/Library/LaunchAgents/${UPDATE_SERVICE}.plist"
  cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>${UPDATE_SERVICE}</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>${INSTALL_DIR}/update.sh</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>PRINTWATCH_DIR</key><string>${INSTALL_DIR}</string>
    <key>PRINTWATCH_SERVICE</key><string>${SERVICE_NAME}</string>
  </dict>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>4</integer><key>Minute</key><integer>30</integer></dict>
  <key>StandardOutPath</key><string>${INSTALL_DIR}/update.log</string>
  <key>StandardErrorPath</key><string>${INSTALL_DIR}/update.log</string>
</dict></plist>
EOF
  launchctl bootout "gui/$(id -u)/${UPDATE_SERVICE}" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || true
  ok "Nightly auto-update enabled (4:30am)."
}

install_update_systemd() {
  sudo tee "/etc/systemd/system/${UNIT_NAME}-update.service" >/dev/null <<EOF
[Unit]
Description=PrintWatch server auto-update

[Service]
Type=oneshot
User=$(id -un)
Environment=PRINTWATCH_DIR=${INSTALL_DIR}
Environment=PRINTWATCH_UNIT=${UNIT_NAME}
ExecStart=/bin/bash ${INSTALL_DIR}/update.sh
EOF
  sudo tee "/etc/systemd/system/${UNIT_NAME}-update.timer" >/dev/null <<EOF
[Unit]
Description=Run PrintWatch server auto-update daily

[Timer]
OnCalendar=*-*-* 04:30:00
Persistent=true

[Install]
WantedBy=timers.target
EOF
  sudo systemctl daemon-reload
  sudo systemctl enable --now "${UNIT_NAME}-update.timer" >/dev/null 2>&1 || true
  ok "Nightly auto-update enabled (systemd timer, 4:30am)."
}

if [ "$AUTOUPDATE" = "1" ]; then
  if curl -fsSL "$UPDATE_URL" -o "$INSTALL_DIR/update.sh" 2>/dev/null; then
    chmod +x "$INSTALL_DIR/update.sh"
    case "$OS" in
      Darwin) install_update_macos ;;
      Linux)  command -v systemctl >/dev/null 2>&1 && install_update_systemd \
                || warn "No systemd — skipping auto-update timer." ;;
    esac
  else
    warn "Couldn't fetch the updater; skipping auto-update setup."
  fi
fi

# --- wait for it to answer ------------------------------------------------
say "Waiting for the server to come up…"
up=""
for _ in $(seq 1 20); do
  if curl -fsS -m 2 "http://127.0.0.1:${PORT}/api/health" >/dev/null 2>&1 \
     || curl -fsS -m 2 "http://127.0.0.1:${PORT}/" >/dev/null 2>&1; then up=1; break; fi
  sleep 1
done

echo
if [ -n "$up" ]; then
  ok "PrintWatch server is running."
else
  warn "Server didn't answer yet — check the log: $INSTALL_DIR/printwatch.log"
fi
cat <<EOF

  ┌─────────────────────────────────────────────────────────┐
  │  PrintWatch server ready                                 │
  │                                                          │
  │  Address:  http://${LAN_IP}:${PORT}
  │                                                          │
  │  Next: open the PrintWatch app. It will find this        │
  │  server automatically. Set a password, then add your     │
  │  printers — no files to edit.                            │
  └─────────────────────────────────────────────────────────┘

  Remote access (optional):
    • Tailscale  — reach it from anywhere on your own private network:
                   https://tailscale.com/download
    • Cloudflare — expose a public https:// URL via a free tunnel:
                   https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/

EOF
