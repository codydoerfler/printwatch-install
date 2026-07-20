# PrintWatch server — one-line install

[PrintWatch](https://apps.apple.com/) is a local-first AI monitor for Bambu Lab
3D printers. The **app** (iPhone / iPad / Mac) shows your printers and sends
alerts; it talks to a small **server** that runs on an always-on machine on your
network — a Mac or a Raspberry Pi.

This repo installs that server.

## Install

On the Mac or Raspberry Pi that will run PrintWatch, paste this into a terminal
(on a Pi, SSH in first):

```sh
curl -fsSL https://raw.githubusercontent.com/codydoerfler/printwatch-install/main/install.sh | bash
```

It downloads the server, sets it up to start automatically (a Login item on
macOS, a `systemd` service on a Pi), and starts it. Then **open the PrintWatch
app** — it finds the server on your network automatically. You set a password
and add your printers from the app; there are no files to edit by hand.

## Requirements

- macOS 12+ or a 64-bit Linux / Raspberry Pi OS
- `python3` 3.9 or newer (`sudo apt-get install -y python3 python3-venv python3-pip` on a Pi)

## Options

| Variable | Default | Purpose |
|---|---|---|
| `PRINTWATCH_DIR` | `~/printwatch-server` | Where to install |
| `PRINTWATCH_PORT` | `3001` | Dashboard/API port |
| `PRINTWATCH_AUTOUPDATE` | `1` | Nightly self-update (set `0` to disable) |

```sh
PRINTWATCH_PORT=8080 bash -c "$(curl -fsSL https://raw.githubusercontent.com/codydoerfler/printwatch-install/main/install.sh)"
```

## Automatic updates

By default the installer schedules a nightly job (4:30am — a macOS LaunchAgent
or a `systemd` timer) that runs `update.sh` to keep the server current with no
manual steps. It only restarts the service when something actually changed, and
never touches your `config.json`, printers, keys, or data. Disable it with
`PRINTWATCH_AUTOUPDATE=0` at install time, or remove the `com.printwatch.update`
LaunchAgent / `printwatch-update.timer` afterward.

`update.sh` handles both layouts: a git checkout (`git pull`) or a tarball
install (re-fetch the latest release when its checksum changes).

## Remote access (optional)

By default the server is reachable on your **local network** only.

- **[Tailscale](https://tailscale.com/download)** — reach it from anywhere on
  your own private mesh network, no ports opened.
- **[Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/)**
  — expose a public `https://` URL without opening router ports.

## Managing the service

**macOS**
```sh
launchctl bootout gui/$(id -u)/com.printwatch.server   # stop
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.printwatch.server.plist  # start
tail -f ~/printwatch-server/printwatch.log             # logs
```

**Raspberry Pi / Linux**
```sh
sudo systemctl restart printwatch      # restart
sudo systemctl status printwatch       # status
journalctl -u printwatch -f            # logs
```

## Uninstall

```sh
# macOS
launchctl bootout gui/$(id -u)/com.printwatch.server 2>/dev/null
rm -f ~/Library/LaunchAgents/com.printwatch.server.plist
# Linux
sudo systemctl disable --now printwatch 2>/dev/null; sudo rm -f /etc/systemd/system/printwatch.service
# both
rm -rf ~/printwatch-server
```
