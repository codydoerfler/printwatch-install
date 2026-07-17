#!/usr/bin/env bash
#
# PrintWatch server auto-updater. Run on a schedule (installed by install.sh)
# to keep the server current with no manual SSH deploy. Idempotent and safe to
# run often: it only restarts the service when something actually changed.
#
# Handles both install styles:
#   • git clone  (e.g. the production ~/printwatch) -> git pull --ff-only
#   • tarball    (install.sh's ~/printwatch-server) -> re-fetch the release,
#                 re-extract only when its checksum changed
#
# Never touches config.json, data/, secrets/ or .venv (git pull leaves
# untracked files; the tarball extract only overwrites shipped files).
#
# Overridable via env (install.sh bakes the right values into the schedule):
#   PRINTWATCH_DIR      install location      (default ~/printwatch-server)
#   PRINTWATCH_SERVICE  macOS LaunchAgent label (default com.printwatch.server)
#   PRINTWATCH_UNIT     systemd unit name       (default printwatch)
set -euo pipefail

INSTALL_DIR="${PRINTWATCH_DIR:-$HOME/printwatch-server}"
SERVICE_NAME="${PRINTWATCH_SERVICE:-com.printwatch.server}"
UNIT_NAME="${PRINTWATCH_UNIT:-printwatch}"
TARBALL_URL="https://github.com/codydoerfler/printwatch-install/releases/latest/download/printwatch-server.tar.gz"

log() { printf '%s printwatch-update: %s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "$*"; }

[ -d "$INSTALL_DIR" ] || { log "install dir $INSTALL_DIR missing; nothing to update"; exit 0; }

changed=0

if [ -d "$INSTALL_DIR/.git" ]; then
  before="$(git -C "$INSTALL_DIR" rev-parse HEAD 2>/dev/null || echo none)"
  # Best-effort: a dirty tree or network blip shouldn't fail the timer.
  if git -C "$INSTALL_DIR" pull --ff-only --quiet 2>/dev/null; then
    after="$(git -C "$INSTALL_DIR" rev-parse HEAD 2>/dev/null || echo none)"
    [ "$before" != "$after" ] && changed=1
  else
    log "git pull skipped (non-fast-forward or offline)"; exit 0
  fi
else
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  curl -fsSL "$TARBALL_URL" -o "$TMP/pw.tar.gz" || { log "download failed; will retry next run"; exit 0; }
  if command -v shasum >/dev/null 2>&1; then
    sha="$(shasum -a 256 "$TMP/pw.tar.gz" | awk '{print $1}')"
  else
    sha="$(sha256sum "$TMP/pw.tar.gz" | awk '{print $1}')"
  fi
  prev="$(cat "$INSTALL_DIR/.update-sha" 2>/dev/null || echo '')"
  if [ "$sha" != "$prev" ]; then
    tar -xzf "$TMP/pw.tar.gz" -C "$INSTALL_DIR" --strip-components=1
    if [ -x "$INSTALL_DIR/.venv/bin/pip" ]; then
      "$INSTALL_DIR/.venv/bin/pip" install --quiet -r "$INSTALL_DIR/requirements.txt" || \
        log "pip install had issues (continuing)"
    fi
    printf '%s\n' "$sha" > "$INSTALL_DIR/.update-sha"
    changed=1
  fi
fi

if [ "$changed" != "1" ]; then
  log "already up to date"
  exit 0
fi

log "update applied — restarting service"
case "$(uname -s)" in
  Darwin)
    launchctl kickstart -k "gui/$(id -u)/${SERVICE_NAME}" 2>/dev/null || \
      log "could not kickstart ${SERVICE_NAME} (is it loaded?)"
    ;;
  Linux)
    if command -v systemctl >/dev/null 2>&1; then
      sudo systemctl restart "${UNIT_NAME}.service" 2>/dev/null || \
        log "could not restart ${UNIT_NAME}.service"
    else
      pkill -f "printwatch run" 2>/dev/null || true
      log "no systemd — killed the process; KeepAlive/rc should relaunch it"
    fi
    ;;
esac
log "done"
