# Keystone

[![CI](https://github.com/isaiah76/keystone/actions/workflows/ci.yml/badge.svg)](https://github.com/isaiah76/keystone/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/isaiah76/keystone)](https://github.com/isaiah76/keystone/releases)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![Platform: Arch Linux](https://img.shields.io/badge/platform-Arch%20Linux-1793D1)](https://archlinux.org)

Keystone is a modular Bash maintenance tool for Arch Linux and Arch-based distributions (Manjaro, EndeavourOS). It automates pre-flight safety checks, package upgrades, cleanup, and post-update diagnostics while keeping least-privilege defaults.

---

## Design & Safety Principles

- **Least-privilege execution**: Refuses to run directly as `root` (`EUID=0`). Runs as your normal user and acquires `sudo` credentials only for privileged steps, keeping AUR builds and user-scope Flatpaks unprivileged.
- **Safe non-interactive defaults**:
  - Never terminates processes holding `/var/lib/pacman/db.lck` automatically in non-interactive mode.
  - Aborts rather than assuming a lock is stale if neither `lsof` nor `fuser` is installed.
  - Lists orphan packages without removing them unless `-i` (`--interactive`) or `-r` (`--remove-orphans`) is passed.
  - Skips AUR, Flatpak, orphan removal, and cache cleanup if `pacman -Syu` fails.
- **Hardened configuration parser**: Reads `/etc/keystone.conf` and `~/.config/keystone.conf` with a pure-Bash `KEY=VALUE` parser instead of `source` or `eval`, preventing arbitrary code execution.
- **True dry-run mode**: `--dry-run` prints all planned commands without calling `sudo`, modifying the system, or creating log directories/files.
- **TTY preservation**: Runs interactive `pacman`, AUR helpers, and `pacdiff` directly on the terminal TTY without breaking curses/diff tools through pipes.

---

## Maintenance Pipeline

| Stage | Step | Behavior |
| :--- | :--- | :--- |
| **Pre-flight** | Root & sudo check | Rejects `EUID=0`; validates `sudo -v` and keeps credentials alive for the invoking user |
| | Last upgrade | Parses the latest `[ALPM] starting full system upgrade` timestamp from `/var/log/pacman.log` |
| | Network check | Pings `archlinux.org` with an HTTPS `curl` fallback when ICMP is blocked |
| | Lock inspection | Checks `/var/lib/pacman/db.lck` via `sudo lsof` / `sudo fuser` |
| | Partial cleanup | Removes `*.part` files from `/var/cache/pacman/pkg` |
| **Updates** | Mirrorlist (`-m`) | Ranks mirrors with `pacman-mirrors` (Manjaro) or `reflector` (Arch, with `.bak` rollback) |
| | System upgrade | Runs `pacman -Syu` (`--noconfirm` when non-interactive) |
| | AUR packages | Runs the first available helper (`paru`, `yay`, `pikaur`, `pamac`) as the normal user |
| | Flatpak | Updates and prunes unused runtimes for both `--user` and `--system` scopes |
| **Cleanup** | Orphans | Lists `pacman -Qtdq`; removes only with `-i` or `--remove-orphans` |
| | Package cache | Retains `CACHE_VER` installed versions (`paccache -rk`) and removes uninstalled cache (`paccache -ruk0`) |
| | Systemd journal | Vacuums journal logs to `JOURNAL_SIZE` via `journalctl --vacuum-size` |
| **Health Checks** | Pacnew / Pacsave | Launches `pacdiff` interactively or lists pending files for manual merge |
| | DB consistency | Runs `pacman -Dk` and records failures in the exit status |
| | Broken symlinks | Scans `/etc` and `/usr` for dangling symbolic links |
| | Kernel status | Detects EOL kernels via `pacman -Slq` and flags a required reboot if `/usr/lib/modules/$(uname -r)` is missing |
| | Failed services | Reports failed `systemd` units via `systemctl list-units --failed` |

---

## Requirements

| Type | Package | Purpose |
| :--- | :--- | :--- |
| **Core** | `bash`, `pacman`, `sudo`, `systemd`, `iputils` | Core shell runtime, package management, elevation, and connectivity checks |
| **Recommended** | `reflector` (or `pacman-mirrors`) | Ranking and refreshing mirrorlists (`-m`) |
| **Recommended** | `pacman-contrib` | Provides `paccache` and `pacdiff` |
| **Recommended** | `lsof` or `psmisc` (`fuser`) | Inspecting PIDs holding `/var/lib/pacman/db.lck` |
| **Optional** | `curl` | HTTPS fallback if ICMP ping is blocked |
| **Optional** | `paru` / `yay` / `pamac` / `pikaur` | AUR updates |
| **Optional** | `flatpak` | User and system Flatpak updates and cleanup |

Install the recommended Arch dependencies:

```bash
sudo pacman -S reflector pacman-contrib lsof curl
```

---

## Installation

### From Source (`Makefile`)

```bash
git clone https://github.com/isaiah76/keystone.git
cd keystone
sudo make install
```

Install to `/usr` instead of `/usr/local` (recommended if you plan to use the `systemd` user units):

```bash
sudo make install PREFIX=/usr
```

Uninstall:

```bash
sudo make uninstall
```

### Arch Linux Package (`PKGBUILD`)

Build and install locally with `makepkg` using [packaging/PKGBUILD](packaging/PKGBUILD):

```bash
cd packaging
makepkg -si
```

### Release Archives

Versioned tarballs and `.sha256` checksums are published on the [GitHub Releases](https://github.com/isaiah76/keystone/releases) page:

```bash
curl -LO https://github.com/isaiah76/keystone/releases/download/v1.0.0/keystone-v1.0.0.tar.gz
curl -LO https://github.com/isaiah76/keystone/releases/download/v1.0.0/keystone-v1.0.0.tar.gz.sha256
sha256sum -c keystone-v1.0.0.tar.gz.sha256
```

---

## Usage

Run `keystone` as your normal user (never with `sudo`). After installation, read the full manual with `man keystone`.

```bash
keystone [options]
```

### Options

| Flag | Argument | Description |
| :--- | :--- | :--- |
| `-i`, `--interactive` | — | Prompt before destructive actions and attach TTY for `pacman`, AUR, and `pacdiff` |
| `-c`, `--country` | `CODE` | Country code or name passed to `reflector` (e.g. `US`, `DE`) |
| `-l`, `--logfile` | `PATH` | Write log output to `PATH` instead of the daily default |
| `-n`, `--dry-run` | — | Preview commands without running `sudo`, modifying files, or creating logs |
| `-m`, `--update-mirrors` | — | Refresh pacman mirrorlist before running updates |
| `-r`, `--remove-orphans` | — | Remove orphan packages in non-interactive mode |
| `-v`, `--version` | — | Print version and exit |
| `-h`, `--help` | — | Show help message and exit |

### Examples

```bash
# Interactive upgrade with US mirror refresh and orphan review
keystone -i -c US -m

# Non-interactive dry-run preview
keystone --dry-run -m

# Automated upgrade that also cleans orphan packages
keystone --remove-orphans
```

### Exit Status

| Code | Meaning |
| :--- | :--- |
| `0` | All steps completed without operational failures |
| `1` | One or more operational steps failed, or a pre-flight safety check aborted the run |
| `2` | Invalid command-line arguments |

---

## Configuration

Configuration is resolved from lowest to highest precedence:

1. Built-in defaults
2. `/etc/keystone.conf` (system-wide)
3. `~/.config/keystone.conf` (per-user)
4. CLI flags

See [config/keystone.conf.example](config/keystone.conf.example) for a commented template.

| Key | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `INTERACTIVE` | Boolean | `false` | Enable interactive prompts and TTY sessions |
| `DRY_RUN` | Boolean | `false` | Preview actions without side effects |
| `UPDATE_MIRRORS` | Boolean | `false` | Refresh mirrors before system update |
| `REMOVE_ORPHANS` | Boolean | `false` | Remove orphan packages in non-interactive mode |
| `REFLECTOR_COUNTRY` | String | `""` | Country filter passed to `reflector` |
| `LOG_FILE` | Path | `~/.local/state/keystone/keystone-YYYY-MM-DD.log` | Log output path (`~/` is expanded) |
| `CACHE_VER` | Integer | `2` | Package versions retained by `paccache` |
| `JOURNAL_SIZE` | Size | `100M` | Target size for `journalctl --vacuum-size` (empty disables) |
| `AUR_HELPERS` | List | `(paru yay pamac pikaur)` | Ordered list of AUR helpers to check |

---

## Scheduled Health Checks (`systemd`)

Keystone ships an optional `systemd --user` service ([systemd/keystone-check.service](systemd/keystone-check.service)) and timer ([systemd/keystone-check.timer](systemd/keystone-check.timer)) that run `keystone --dry-run` weekly as your normal user with zero privilege escalation (`NoNewPrivileges=yes`, `PrivateTmp=yes`, `Nice=19`). This keeps unattended package upgrades disabled per Arch best practices while surfacing pending updates, orphans, `.pacnew` files, and kernel/service warnings in your journal.

```bash
# Enable and start the weekly timer
systemctl --user enable --now keystone-check.timer

# Inspect schedule and latest health report
systemctl --user status keystone-check.timer
journalctl --user -u keystone-check.service
```

> **Note**: Installing with the default `PREFIX=/usr/local` places unit files in `/usr/local/lib/systemd/user`. Installing with `PREFIX=/usr` (or via [packaging/PKGBUILD](packaging/PKGBUILD)) places them in `/usr/lib/systemd/user`.

---

## Project Layout

```text
.
├── bin/
│   └── keystone                   # CLI entrypoint and workflow orchestration
├── lib/
│   ├── common.sh                  # Output helpers, logging, sudo/TTY runners, traps
│   ├── config.sh                  # Safe KEY=VALUE parser, defaults, precedence
│   ├── preflight.sh               # Root guard, last upgrade, network, lock, partials
│   ├── updates.sh                 # Mirrors, pacman -Syu, AUR helpers, Flatpak
│   └── maintenance.sh             # Orphans, paccache, journalctl, pacdiff, health checks
├── man/
│   └── keystone.1                 # Manual page: keystone(1)
├── systemd/
│   ├── keystone-check.service     # Unprivileged weekly dry-run health check unit
│   └── keystone-check.timer       # Weekly systemd user timer
├── packaging/
│   ├── PKGBUILD                   # Arch Linux / AUR package recipe
│   └── .SRCINFO                   # Generated AUR metadata
├── config/
│   └── keystone.conf.example      # Reference configuration file
├── tests/
│   └── test_keystone.sh           # Self-contained mocked Bash test suite
├── .github/workflows/
│   ├── ci.yml                     # ShellCheck, mocked tests, Arch container integration
│   └── release.yml                # Tag-triggered verified GitHub Release
├── Makefile                       # PREFIX/DESTDIR install, uninstall, test, lint
├── LICENSE                        # GPL-3.0-or-later
└── README.md
```

---

## Development, Testing & CI

Run syntax checks (`bash -n`) and the 45-assertion mocked Bash test suite:

```bash
make test
```

Run ShellCheck static analysis (`shellcheck` required):

```bash
make lint
```

Lint [man/keystone.1](man/keystone.1) for troff warnings:

```bash
groff -man -Tutf8 -ww -z man/keystone.1
```

GitHub Actions ([ci.yml](.github/workflows/ci.yml)) runs two jobs on every push and pull request to `main`:
1. **`lint-and-test`** (`ubuntu-latest`): `bash -n`, `shellcheck -x`, `make test`, and staged `make install` / `make uninstall`.
2. **`arch-integration`** (`archlinux:base-devel`): man-page lint, `makepkg` package build + `pacman -U` install, `systemd-analyze verify`, and real non-root `keystone --dry-run` verification.

Pushing a `v*` tag triggers [release.yml](.github/workflows/release.yml), which re-runs verification and publishes a GitHub Release with `keystone-<tag>.tar.gz` and its `.sha256` checksum.

---

## License

Licensed under the [GNU General Public License v3.0 or later](LICENSE).
