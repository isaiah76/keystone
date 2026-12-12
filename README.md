<div align="center">

# Keystone

Modular Bash maintenance tool for Arch Linux and Arch-based distributions.

[![CI](https://github.com/isaiah76/keystone/actions/workflows/ci.yml/badge.svg)](https://github.com/isaiah76/keystone/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/isaiah76/keystone)](https://github.com/isaiah76/keystone/releases)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![Platform: Arch Linux](https://img.shields.io/badge/platform-Arch%20Linux-1793D1)](https://archlinux.org)

<br />

<img src="assets/demo.svg" alt="Keystone terminal demo" width="760" />

</div>

## Install

Recommended Arch packages (`reflector`, `pacman-contrib`, `lsof`, `curl`; optional AUR helper and `flatpak`):

```bash
sudo pacman -S reflector pacman-contrib lsof curl
```

Install from source:

```bash
git clone https://github.com/isaiah76/keystone.git
cd keystone
sudo make install PREFIX=/usr
```

Or build an Arch package with [packaging/PKGBUILD](packaging/PKGBUILD):

```bash
cd packaging && makepkg -si
```

## Usage

Run as your normal user (never with `sudo`). Keystone elevates only when needed. See `man keystone` for the full manual.

```text
Usage: keystone [options]

  -i, --interactive     Enable interactive prompts and TTY sessions
  -c, --country CODE    Country code for reflector (e.g. US, DE)
  -l, --logfile PATH    Custom log file path
  -n, --dry-run         Preview without sudo, disk writes, or changes
  -m, --update-mirrors  Refresh pacman mirrors before updating
  -r, --remove-orphans  Remove orphan packages in non-interactive mode
  --no-interactive      Override config to disable interactive mode
  --no-dry-run          Override config to disable dry-run mode
  --no-update-mirrors   Override config to skip mirror refresh
  --no-remove-orphans   Override config to skip automatic orphan removal
  -v, --version         Show version and exit
  -h, --help            Show help and exit
```

Examples:

```bash
keystone -i -c US -m       # Interactive upgrade + US mirrors + orphan review
keystone --dry-run -m      # Preview full run with zero system changes
keystone --remove-orphans  # Unattended upgrade + orphan cleanup
```

## Configuration

Settings are safely parsed as `KEY=VALUE` (never `source`d) with precedence: built-in defaults -> `/etc/keystone.conf` -> `~/.config/keystone.conf` -> CLI flags. See [config/keystone.conf.example](config/keystone.conf.example) for all options.

```ini
INTERACTIVE=false
UPDATE_MIRRORS=false
REMOVE_ORPHANS=false
REFLECTOR_COUNTRY=US
CACHE_VER=2
JOURNAL_SIZE=100M
AUR_HELPERS=(paru yay pamac pikaur)
```

## Weekly Health Check (`systemd`)

Enable the optional unprivileged user timer to run `keystone --dry-run` weekly and log system warnings to the journal:

```bash
systemctl --user enable --now keystone-check.timer
journalctl --user -u keystone-check.service
```
