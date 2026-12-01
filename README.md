# Keystone

Modular Bash automation tool for Arch Linux (and derivatives such as Manjaro and EndeavourOS) system updates, maintenance, and post-upgrade health checks.

## Features

- Runs as your normal user and elevates with `sudo` only for privileged commands.
- Checks network reachability (`ping` with HTTPS fallback) and safely inspects `/var/lib/pacman/db.lck` (`lsof` / `fuser`) without killing active `pacman` runs in non-interactive mode.
- Removes partial `.part` package downloads from `/var/cache/pacman/pkg`.
- Optionally refreshes mirrors via `reflector` (Arch) or `pacman-mirrors` (Manjaro) with automatic backup and restore.
- Performs full system updates (`pacman -Syu`), AUR updates (`paru`, `yay`, `pamac`, `pikaur`), and user/system Flatpak updates.
- Safely lists orphan packages by default and removes them only in interactive mode or when `--remove-orphans` is passed.
- Cleans package cache via `paccache` and vacuums systemd journal logs (`JOURNAL_SIZE`).
- Runs post-update checks: `.pacnew`/`.pacsave` detection (`pacdiff`), `pacman -Dk` database consistency, broken symlinks in `/etc` and `/usr`, EOL kernel and reboot-required detection, and failed `systemd` units.
- Supports dry-run previews (`-n`, `--dry-run`) with zero filesystem writes and zero `sudo` calls.
- Logs runs to `~/.local/state/keystone/keystone-YYYY-MM-DD.log`.

## Prerequisites

Essential packages:

```bash
sudo pacman -S reflector pacman-contrib lsof
```

Optional integrations:

- AUR helper (`paru`, `yay`, `pamac`, or `pikaur`)
- `flatpak`
- `curl` (HTTPS fallback for connectivity checks)

## Installation

```bash
git clone https://github.com/isaiah76/keystone.git
cd keystone
sudo make install
```

To install into `/usr` instead of `/usr/local`:

```bash
sudo make install PREFIX=/usr
```

To uninstall:

```bash
sudo make uninstall
```

### Arch Package (PKGBUILD)

A `PKGBUILD` is provided in [packaging/PKGBUILD](packaging/PKGBUILD) for building an Arch package from a release tarball:

```bash
cd packaging
makepkg -si
```

## Usage

Run as your normal user (do not run with `sudo`). For full documentation after installation, run `man keystone`:

```bash
keystone [options]
```

**Options**

```text
  -i, --interactive     Enable interactive prompts and TTY sessions.
  -c, --country CODE    Use a country code or name with reflector (e.g. US, DE).
  -l, --logfile PATH    Write log output to the specified file.
  -n, --dry-run         Show what would be done without making changes.
  -m, --update-mirrors  Refresh the pacman mirrorlist before running updates.
  -r, --remove-orphans  Remove orphan packages in non-interactive mode.
  -v, --version         Show version and exit.
  -h, --help            Show this help message and exit.
```

**Examples**

Run an interactive update, refresh US mirrors, and review orphan removal:

```bash
keystone -i -c US -m
```

Preview a full maintenance run without making changes:

```bash
keystone --dry-run -m
```

## Scheduled Health Checks (systemd)

Keystone installs an optional `systemd --user` service and timer ([systemd/keystone-check.service](systemd/keystone-check.service) and [systemd/keystone-check.timer](systemd/keystone-check.timer)) that run `keystone --dry-run` weekly as your normal user without modifying packages or requiring `sudo`.

Enable the weekly timer:

```bash
systemctl --user enable --now keystone-check.timer
```

Check timer status and logs:

```bash
systemctl --user status keystone-check.timer
journalctl --user -u keystone-check.service
```

Note: if you installed with the default `PREFIX=/usr/local`, systemd user units are placed in `/usr/local/lib/systemd/user`. Installing with `PREFIX=/usr` (or via the `PKGBUILD`) places them in `/usr/lib/systemd/user`.

## Configuration

Settings are parsed safely (`KEY=VALUE`, not sourced) with the following precedence from lowest to highest:

1. Built-in defaults
2. `/etc/keystone.conf` (system-wide)
3. `~/.config/keystone.conf` (per-user)
4. CLI flags

See [config/keystone.conf.example](config/keystone.conf.example) for a complete reference:

```ini
INTERACTIVE=false
DRY_RUN=false
UPDATE_MIRRORS=false
REMOVE_ORPHANS=false
REFLECTOR_COUNTRY=US
LOG_FILE=~/.local/state/keystone/keystone.log
CACHE_VER=2
JOURNAL_SIZE=100M
AUR_HELPERS=(paru yay pamac pikaur)
```

## Project Layout

```text
bin/keystone                 CLI entrypoint and orchestration
lib/common.sh                Logging, output helpers, sudo/TTY runners, traps
lib/config.sh                Safe config parser, defaults, and precedence
lib/preflight.sh             Root guard, last update, network, lock, partial cleanup
lib/updates.sh               Mirrors, pacman -Syu, AUR helpers, Flatpak
lib/maintenance.sh           Orphans, paccache, journalctl, pacdiff, health checks
man/keystone.1               Manual page (keystone(1))
systemd/                     Optional systemd user service and weekly timer
packaging/                   Arch Linux PKGBUILD and .SRCINFO
config/keystone.conf.example Documented sample configuration
tests/test_keystone.sh       Self-contained mocked Bash test suite
Makefile                     PREFIX/DESTDIR install, uninstall, test, lint
```

## Development & Testing

Run the syntax checks and mocked test suite:

```bash
make test
```

Run ShellCheck static analysis (requires `shellcheck`):

```bash
make lint
```
