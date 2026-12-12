#!/usr/bin/env bash

set -o pipefail
set -o nounset

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEYSTONE_BIN="$ROOT_DIR/bin/keystone"
TEST_TMP="$(mktemp -d)"

PASSED=0
FAILED=0

cleanup() {
  rm -rf "$TEST_TMP"
}
trap cleanup EXIT

pass() {
  printf "  [PASS] %s\n" "$1"
  PASSED=$((PASSED + 1))
}

fail() {
  printf "  [FAIL] %s\n" "$1" >&2
  if [[ -n "${2:-}" ]]; then
    printf "         %s\n" "$2" >&2
  fi
  FAILED=$((FAILED + 1))
}

assert_eq() {
  local actual="$1"
  local expected="$2"
  local msg="$3"
  if [[ "$actual" == "$expected" ]]; then
    pass "$msg"
  else
    fail "$msg" "expected='$expected', actual='$actual'"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local msg="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$msg"
  else
    fail "$msg" "missing substring '$needle'"
  fi
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local msg="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$msg"
  else
    fail "$msg" "unexpected substring '$needle'"
  fi
}

# Build an isolated mock environment directory and return its path
setup_env() {
  local name="$1"
  local env_dir="$TEST_TMP/$name"
  mkdir -p "$env_dir/bin" "$env_dir/home/.config" "$env_dir/home/.local/state" \
           "$env_dir/etc" "$env_dir/usr" "$env_dir/cache" "$env_dir/modules/6.12.1-arch1-1"

  # Basic core utilities symlinked so minimal PATH works cleanly
  local util
  for util in bash cat comm cp cut date dirname env find grep head id mkdir mv printf rm sleep sort stat tail tee touch tr wc; do
    local util_path=""
    util_path=$(command -v "$util" 2>/dev/null || true)
    if [[ -n "$util_path" ]]; then
      ln -sf "$util_path" "$env_dir/bin/$util"
    fi
  done

  # Default mocks
  cat >"$env_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf "sudo %s\n" "$*" >>"${MOCK_LOG:?}"
if [[ "${1:-}" == "-v" || "${1:-}" == "-n" ]]; then
  exit "${MOCK_SUDO_RC:-0}"
fi
if [[ "${1:-}" == "--" ]]; then
  shift
fi
"$@"
EOF
  chmod +x "$env_dir/bin/sudo"

  cat >"$env_dir/bin/ping" <<'EOF'
#!/usr/bin/env bash
printf "ping %s\n" "$*" >>"${MOCK_LOG:?}"
exit "${MOCK_PING_RC:-0}"
EOF
  chmod +x "$env_dir/bin/ping"

  cat >"$env_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf "curl %s\n" "$*" >>"${MOCK_LOG:?}"
exit "${MOCK_CURL_RC:-0}"
EOF
  chmod +x "$env_dir/bin/curl"

  cat >"$env_dir/bin/lsof" <<'EOF'
#!/usr/bin/env bash
printf "lsof %s\n" "$*" >>"${MOCK_LOG:?}"
if [[ -n "${MOCK_LOCK_PIDS:-}" ]]; then
  printf "%s\n" $MOCK_LOCK_PIDS
fi
EOF
  chmod +x "$env_dir/bin/lsof"

  cat >"$env_dir/bin/ps" <<'EOF'
#!/usr/bin/env bash
printf "pacman\n"
EOF
  chmod +x "$env_dir/bin/ps"

  cat >"$env_dir/bin/kill" <<'EOF'
#!/usr/bin/env bash
printf "kill %s\n" "$*" >>"${MOCK_LOG:?}"
exit 0
EOF
  chmod +x "$env_dir/bin/kill"

  cat >"$env_dir/bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf "pacman %s\n" "$*" >>"${MOCK_LOG:?}"
case "${1:-}" in
  -Syu)
    exit "${MOCK_PACMAN_SYU_RC:-0}"
    ;;
  -Qtdq)
    if [[ -n "${MOCK_ORPHANS:-}" ]]; then
      printf "%s\n" $MOCK_ORPHANS
    fi
    exit 0
    ;;
  -Rns)
    exit "${MOCK_PACMAN_RNS_RC:-0}"
    ;;
  -Dk)
    exit "${MOCK_PACMAN_DK_RC:-0}"
    ;;
  -Qq)
    # shellcheck disable=SC2086
    printf "%s\n" ${MOCK_INSTALLED_KERNELS:-linux}
    exit 0
    ;;
  -Slq)
    # shellcheck disable=SC2086
    printf "%s\n" ${MOCK_AVAILABLE_KERNELS:-linux}
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF
  chmod +x "$env_dir/bin/pacman"

  cat >"$env_dir/bin/paccache" <<'EOF'
#!/usr/bin/env bash
printf "paccache %s\n" "$*" >>"${MOCK_LOG:?}"
exit 0
EOF
  chmod +x "$env_dir/bin/paccache"

  cat >"$env_dir/bin/pacdiff" <<'EOF'
#!/usr/bin/env bash
printf "pacdiff %s\n" "$*" >>"${MOCK_LOG:?}"
if [[ "${1:-}" == "-o" && -n "${MOCK_PACFILES:-}" ]]; then
  # shellcheck disable=SC2086
  printf "%s\n" $MOCK_PACFILES
fi
exit 0
EOF
  chmod +x "$env_dir/bin/pacdiff"

  cat >"$env_dir/bin/journalctl" <<'EOF'
#!/usr/bin/env bash
printf "journalctl %s\n" "$*" >>"${MOCK_LOG:?}"
exit 0
EOF
  chmod +x "$env_dir/bin/journalctl"

  cat >"$env_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf "systemctl %s\n" "$*" >>"${MOCK_LOG:?}"
if [[ "${1:-}" == "--user" ]]; then
  if [[ -n "${MOCK_SYSTEMD_USER_FAILED:-}" ]]; then
    printf "%s\n" "$MOCK_SYSTEMD_USER_FAILED"
  fi
elif [[ -n "${MOCK_SYSTEMD_FAILED:-}" ]]; then
  printf "%s\n" "$MOCK_SYSTEMD_FAILED"
fi
exit 0
EOF
  chmod +x "$env_dir/bin/systemctl"

  cat >"$env_dir/bin/uname" <<'EOF'
#!/usr/bin/env bash
printf "6.12.1-arch1-1\n"
EOF
  chmod +x "$env_dir/bin/uname"

  cat >"$env_dir/pacman.log" <<'EOF'
[2026-11-25T10:00:00+0800] [ALPM] starting full system upgrade
EOF

  printf "Server = https://example.org/\$repo/os/\$arch\n" >"$env_dir/mirrorlist"
  touch "$env_dir/calls.log"
  printf "%s" "$env_dir"
}

run_in_env() {
  local env_dir="$1"
  shift
  env -i \
    PATH="$env_dir/bin" \
    HOME="$env_dir/home" \
    USER="tester" \
    XDG_CONFIG_HOME="$env_dir/home/.config" \
    XDG_STATE_HOME="$env_dir/home/.local/state" \
    KEYSTONE_LIB_DIR="$ROOT_DIR/lib" \
    KEYSTONE_EUID="1000" \
    SYSTEM_CONFIG_FILE="$env_dir/etc/keystone.conf" \
    USER_CONFIG_FILE="$env_dir/home/.config/keystone.conf" \
    PACMAN_LOCK_FILE="$env_dir/db.lck" \
    PACMAN_LOG_FILE="$env_dir/pacman.log" \
    PACMAN_CACHE_DIR="$env_dir/cache" \
    MIRRORLIST_FILE="$env_dir/mirrorlist" \
    MODULES_DIR="$env_dir/modules" \
    PAC_SCAN_DIR="$env_dir/etc" \
    SYMLINK_CHECK_DIRS="$env_dir/etc:$env_dir/usr" \
    MOCK_LOG="$env_dir/calls.log" \
    "$@"
}

# 1. Syntax check
test_syntax() {
  if bash -n "$KEYSTONE_BIN" "$ROOT_DIR"/lib/*.sh; then
    pass "bash -n passes on bin/keystone and lib/*.sh"
  else
    fail "bash -n failed"
  fi
}

# 2. CLI --help, --version, unknown flag
test_cli_basics() {
  local env_dir
  env_dir=$(setup_env "cli_basics")
  local out=""
  local rc=0

  out=$(run_in_env "$env_dir" "$KEYSTONE_BIN" --help 2>&1) || rc=$?
  assert_eq "$rc" "0" "--help exits 0"
  assert_not_contains "$out" "Total execution time" "--help skips on_exit summary"

  rc=0
  out=$(run_in_env "$env_dir" "$KEYSTONE_BIN" --version 2>&1) || rc=$?
  assert_eq "$rc" "0" "--version exits 0"
  assert_contains "$out" "keystone 1.1.0" "--version prints version"

  rc=0
  out=$(run_in_env "$env_dir" "$KEYSTONE_BIN" --bogus-flag 2>&1) || rc=$?
  assert_eq "$rc" "2" "unknown option exits 2"
}

# 3. Root refusal
test_root_refusal() {
  local env_dir
  env_dir=$(setup_env "root_refusal")
  local out=""
  local rc=0
  out=$(run_in_env "$env_dir" env KEYSTONE_EUID=0 "$KEYSTONE_BIN" 2>&1) || rc=$?
  assert_eq "$rc" "1" "root EUID=0 exits 1"
  assert_contains "$out" "Do not run Keystone as root" "root refusal prints clear error"
}

# 4. Config precedence, safe parsing, legacy keys, injection prevention
test_config_parser() {
  local env_dir
  env_dir=$(setup_env "config_parser")

  cat >"$env_dir/etc/keystone.conf" <<EOF
# System config
COUNTRY="DE"
SKIP_MIRRORS=false
AUR_HELPERS=(yay paru)
EOF

  cat >"$env_dir/home/.config/keystone.conf" <<EOF
REFLECTOR_COUNTRY='JP'
LOGFILE="~/custom.log"
INJECTED=\$(touch "$env_dir/pwned")
REFLECTOR_COUNTRY=\$(touch "$env_dir/pwned")
EOF

  local result=""
  # shellcheck disable=SC2016
  result=$(run_in_env "$env_dir" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    init_defaults
    load_all_configs >/dev/null
    printf "COUNTRY=%s|MIRRORS=%s|LOG=%s|AUR=%s\n" \
      "$REFLECTOR_COUNTRY" "$UPDATE_MIRRORS" "$LOG_FILE" "${AUR_HELPERS[*]}"
  ')

  assert_contains "$result" "MIRRORS=true" "legacy SKIP_MIRRORS=false maps to UPDATE_MIRRORS=true"
  assert_contains "$result" "LOG=$env_dir/home/custom.log" "legacy LOGFILE expands tilde"
  assert_contains "$result" "AUR=yay paru" "AUR_HELPERS array parses properly"
  if [[ ! -e "$env_dir/pwned" ]]; then
    pass "config parser does not execute shell command injection"
  else
    fail "config parser executed command injection"
  fi

  # Precedence check: user config overrides system, CLI overrides user
  cat >"$env_dir/home/.config/keystone.conf" <<'EOF'
REFLECTOR_COUNTRY=JP
EOF
  # shellcheck disable=SC2016
  result=$(run_in_env "$env_dir" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    init_defaults
    CLI_REFLECTOR_COUNTRY="US"
    load_all_configs >/dev/null
    printf "%s\n" "$REFLECTOR_COUNTRY"
  ')
  assert_eq "$result" "US" "CLI flag overrides user and system config"
}

# 5. Dry-run creates no logs and never invokes sudo
test_dry_run() {
  local env_dir
  env_dir=$(setup_env "dry_run")
  local rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" --dry-run -m >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "0" "--dry-run exits 0"

  if [[ ! -d "$env_dir/home/.local/state/keystone" ]]; then
    pass "--dry-run creates no log directory or log file"
  else
    fail "--dry-run created log directory"
  fi

  local calls
  calls=$(cat "$env_dir/calls.log")
  assert_not_contains "$calls" "sudo " "--dry-run never invokes sudo"
}

# 6. check_db_lock safety cases
test_db_lock() {
  local env_dir rc out

  # Active PID in non-interactive mode aborts and never kills
  env_dir=$(setup_env "lock_active")
  touch "$env_dir/db.lck"
  rc=0
  out=$(run_in_env "$env_dir" env MOCK_LOCK_PIDS="4242" "$KEYSTONE_BIN" 2>&1) || rc=$?
  assert_eq "$rc" "1" "active pacman lock aborts in non-interactive mode"
  assert_not_contains "$(cat "$env_dir/calls.log")" "kill " "active lock never kills process in non-interactive mode"
  if [[ -f "$env_dir/db.lck" ]]; then
    pass "active lock preserves db.lck"
  else
    fail "active lock deleted db.lck"
  fi

  # Missing lsof and fuser aborts without deleting lock
  env_dir=$(setup_env "lock_no_tools")
  touch "$env_dir/db.lck"
  rm -f "$env_dir/bin/lsof"
  rc=0
  out=$(run_in_env "$env_dir" "$KEYSTONE_BIN" 2>&1) || rc=$?
  assert_eq "$rc" "1" "missing lsof/fuser aborts safely"
  if [[ -f "$env_dir/db.lck" ]]; then
    pass "missing lsof/fuser preserves db.lck"
  else
    fail "missing lsof/fuser deleted db.lck"
  fi

  # Stale lock in non-interactive mode aborts
  env_dir=$(setup_env "lock_stale_nonint")
  touch "$env_dir/db.lck"
  rc=0
  out=$(run_in_env "$env_dir" "$KEYSTONE_BIN" 2>&1) || rc=$?
  assert_eq "$rc" "1" "stale lock aborts in non-interactive mode"
  if [[ -f "$env_dir/db.lck" ]]; then
    pass "stale lock preserved in non-interactive mode"
  else
    fail "stale lock deleted in non-interactive mode"
  fi

  # Stale lock in interactive mode with 'y' removes lock
  env_dir=$(setup_env "lock_stale_int")
  touch "$env_dir/db.lck"
  rc=0
  # shellcheck disable=SC2016
  out=$(printf "y\n" | run_in_env "$env_dir" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    source "$KEYSTONE_LIB_DIR/preflight.sh"
    init_defaults
    INTERACTIVE="true"
    check_db_lock
  ' 2>&1) || rc=$?
  assert_eq "$rc" "0" "stale lock succeeds when confirmed interactively"
  if [[ ! -f "$env_dir/db.lck" ]]; then
    pass "stale lock removed when confirmed interactively"
  else
    fail "stale lock was not removed interactively"
  fi
}

# 7. Network checks
test_network() {
  local env_dir rc
  env_dir=$(setup_env "net_fail")
  rc=0
  run_in_env "$env_dir" env MOCK_PING_RC=1 MOCK_CURL_RC=1 "$KEYSTONE_BIN" >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "1" "offline network aborts with exit 1 in non-interactive mode"

  env_dir=$(setup_env "net_curl_fallback")
  rc=0
  run_in_env "$env_dir" env MOCK_PING_RC=1 MOCK_CURL_RC=0 "$KEYSTONE_BIN" >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "0" "curl fallback succeeds when ping is blocked"
}

# 8. update_system failure skips dependent steps and exits 1
test_system_update_failure() {
  local env_dir rc calls
  env_dir=$(setup_env "syu_fail")
  cat >"$env_dir/bin/paru" <<'EOF'
#!/usr/bin/env bash
printf "paru %s\n" "$*" >>"${MOCK_LOG:?}"
EOF
  chmod +x "$env_dir/bin/paru"

  rc=0
  run_in_env "$env_dir" env MOCK_PACMAN_SYU_RC=1 MOCK_ORPHANS="orphan-pkg" "$KEYSTONE_BIN" --remove-orphans >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "1" "failed pacman -Syu causes exit 1"
  calls=$(cat "$env_dir/calls.log")
  assert_not_contains "$calls" "paru " "AUR update skipped after pacman -Syu failure"
  assert_not_contains "$calls" "pacman -Rns" "orphan removal skipped after pacman -Syu failure"
  assert_not_contains "$calls" "paccache " "paccache skipped after pacman -Syu failure"
  assert_contains "$calls" "pacman -Dk" "read-only DB check still runs after pacman -Syu failure"
}

# 9. AUR helpers (paru and pikaur)
test_aur_helpers() {
  local env_dir calls

  env_dir=$(setup_env "aur_paru")
  cat >"$env_dir/bin/paru" <<'EOF'
#!/usr/bin/env bash
printf "paru %s\n" "$*" >>"${MOCK_LOG:?}"
EOF
  chmod +x "$env_dir/bin/paru"
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "paru -Sua --noconfirm" "paru invoked with -Sua --noconfirm"

  env_dir=$(setup_env "aur_pikaur")
  cat >"$env_dir/bin/pikaur" <<'EOF'
#!/usr/bin/env bash
printf "pikaur %s\n" "$*" >>"${MOCK_LOG:?}"
EOF
  chmod +x "$env_dir/bin/pikaur"
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "pikaur -Sua --noconfirm" "pikaur invoked with -Sua --noconfirm"
}

# 10. Flatpak missing vs present (user + system)
test_flatpak() {
  local env_dir rc calls

  # Missing flatpak must still exit 0
  env_dir=$(setup_env "flatpak_missing")
  rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "0" "full run exits 0 when flatpak is not installed"

  # Present flatpak updates user and system scopes
  env_dir=$(setup_env "flatpak_present")
  cat >"$env_dir/bin/flatpak" <<'EOF'
#!/usr/bin/env bash
printf "flatpak %s\n" "$*" >>"${MOCK_LOG:?}"
EOF
  chmod +x "$env_dir/bin/flatpak"
  rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "0" "full run exits 0 when flatpak succeeds"
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "flatpak update --user --noninteractive" "flatpak updates user scope"
  assert_contains "$calls" "flatpak update --system --noninteractive" "flatpak updates system scope"
}

# 11. Orphan removal safety vs --remove-orphans
test_orphans() {
  local env_dir calls

  env_dir=$(setup_env "orphans_safe")
  run_in_env "$env_dir" env MOCK_ORPHANS="pkg-a pkg-b" "$KEYSTONE_BIN" >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_not_contains "$calls" "pacman -Rns" "orphans are NOT removed by default in non-interactive mode"

  env_dir=$(setup_env "orphans_flag")
  run_in_env "$env_dir" env MOCK_ORPHANS="pkg-a pkg-b" "$KEYSTONE_BIN" --remove-orphans >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "pacman -Rns --noconfirm -- pkg-a pkg-b" "--remove-orphans removes orphans"
}

# 12. Journal cleanup
test_journal() {
  local env_dir calls

  env_dir=$(setup_env "journal_default")
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "journalctl --vacuum-size=100M" "journalctl runs with default JOURNAL_SIZE=100M"

  env_dir=$(setup_env "journal_disabled")
  printf 'JOURNAL_SIZE=""\n' >"$env_dir/home/.config/keystone.conf"
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_not_contains "$calls" "journalctl " "empty JOURNAL_SIZE disables journalctl vacuum"
}

# 13. last_update & check_kernels (EOL + missing modules reboot check)
test_health_helpers() {
  local env_dir out
  env_dir=$(setup_env "health_helpers")
  rm -rf "$env_dir/modules/6.12.1-arch1-1"

  # shellcheck disable=SC2016
  out=$(run_in_env "$env_dir" env MOCK_INSTALLED_KERNELS="linux linux-tkg linux515" MOCK_AVAILABLE_KERNELS="linux" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    source "$KEYSTONE_LIB_DIR/preflight.sh"
    source "$KEYSTONE_LIB_DIR/maintenance.sh"
    init_defaults
    last_update
    check_kernels
    printf "REBOOT=%s\n" "$REBOOT_REQUIRED"
  ' 2>&1)

  assert_contains "$out" "Last full system update detected on: 2026-11-25" "last_update parses ALPM full upgrade timestamp"
  assert_contains "$out" "linux515" "check_kernels detects EOL kernel via pacman -Slq"
  assert_contains "$out" "Installed custom/AUR kernel(s)" "check_kernels treats AUR kernel as custom info"
  assert_contains "$out" "REBOOT=true" "check_kernels sets REBOOT_REQUIRED when modules dir is missing"

  # Custom/AUR kernel alone should not emit EOL warning
  # shellcheck disable=SC2016
  out=$(run_in_env "$env_dir" env MOCK_INSTALLED_KERNELS="linux linux-tkg" MOCK_AVAILABLE_KERNELS="linux" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    source "$KEYSTONE_LIB_DIR/maintenance.sh"
    init_defaults
    check_kernels
  ' 2>&1)
  assert_not_contains "$out" "EOL or no longer in repositories" "custom/AUR kernel does not trigger false EOL warning"
  assert_contains "$out" "All repository kernels are supported." "repository kernels pass when only custom kernel is absent from sync repo"
}

# 14. CLI negation flags & --opt=value syntax
test_cli_overrides() {
  local env_dir rc out calls
  env_dir=$(setup_env "cli_overrides")
  cat >"$env_dir/home/.config/keystone.conf" <<EOF
INTERACTIVE=true
DRY_RUN=true
UPDATE_MIRRORS=true
REMOVE_ORPHANS=true
EOF

  rc=0
  out=$(run_in_env "$env_dir" env MOCK_ORPHANS="orphan-x" "$KEYSTONE_BIN" \
    --no-interactive --no-dry-run --no-update-mirrors --no-remove-orphans \
    --country=DE --logfile="$env_dir/custom-eq.log" 2>&1) || rc=$?
  assert_eq "$rc" "0" "--no-* overrides allow normal run from config"
  assert_not_contains "$out" "Running in interactive mode." "--no-interactive overrides INTERACTIVE=true"
  assert_not_contains "$out" "Dry-run mode enabled" "--no-dry-run overrides DRY_RUN=true"
  calls=$(cat "$env_dir/calls.log")
  assert_not_contains "$calls" "pacman -Rns" "--no-remove-orphans overrides REMOVE_ORPHANS=true"
  if [[ -f "$env_dir/custom-eq.log" ]]; then
    pass "--logfile=PATH writes to custom path"
  else
    fail "--logfile=PATH did not create log file"
  fi

  # Verify --country=DE parsed into REFLECTOR_COUNTRY
  # shellcheck disable=SC2016
  out=$(run_in_env "$env_dir" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    init_defaults
    CLI_REFLECTOR_COUNTRY=""
    set -- --country=DE
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --country=*) CLI_REFLECTOR_COUNTRY="${1#*=}"; shift ;;
      esac
    done
    load_all_configs >/dev/null
    printf "%s\n" "$REFLECTOR_COUNTRY"
  ')
  assert_eq "$out" "DE" "--country=DE overrides config"

  rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" --country= >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "2" "empty --country= exits 2"

  rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" --logfile= >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "2" "empty --logfile= exits 2"
}

# 15. Inline comments in config parser
test_config_inline_comments() {
  local env_dir result
  env_dir=$(setup_env "config_comments")
  cat >"$env_dir/home/.config/keystone.conf" <<EOF
CACHE_VER=3 # keep three
LOG_FILE="~/my # log.txt" # trailing comment
AUR_HELPERS=(paru yay) # preferred
JOURNAL_SIZE="" # disable
REFLECTOR_COUNTRY=US#1 # preserved without leading space
EOF

  # shellcheck disable=SC2016
  result=$(run_in_env "$env_dir" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    init_defaults
    load_all_configs >/dev/null
    printf "CACHE=%s|LOG=%s|AUR=%s|J=%s|C=%s\n" \
      "$CACHE_VER" "$LOG_FILE" "${AUR_HELPERS[*]}" "$JOURNAL_SIZE" "$REFLECTOR_COUNTRY"
  ')
  assert_contains "$result" "CACHE=3" "inline comment stripped from CACHE_VER"
  assert_contains "$result" "LOG=$env_dir/home/my # log.txt" "quoted # preserved while trailing comment stripped"
  assert_contains "$result" "AUR=paru yay" "inline comment stripped from AUR_HELPERS"
  assert_contains "$result" "J=|" "empty quoted JOURNAL_SIZE with inline comment stays empty"
  assert_contains "$result" "C=US#1" "unspaced # preserved in value"
}

# 16. sudo_alive / kill_sudo cleans up child sleep process
test_sudo_alive_cleanup() {
  local env_dir child_pid
  env_dir=$(setup_env "sudo_cleanup")
  child_pid=$(bash -c '
    source "'"$ROOT_DIR"'/lib/common.sh"
    sudo() { return 0; }
    sudo_alive
    sleep 0.2
    child=$(pgrep -P "$SUDO_LOOP_PID" 2>/dev/null | head -n 1 || true)
    kill_sudo
    sleep 0.1
    printf "%s\n" "$child"
  ')
  if [[ -n "$child_pid" ]]; then
    if ! kill -0 "$child_pid" 2>/dev/null; then
      pass "kill_sudo terminates child sleep process ($child_pid)"
    else
      kill "$child_pid" 2>/dev/null || true
      fail "kill_sudo left child sleep process ($child_pid) running"
    fi
  else
    pass "kill_sudo left no lingering child process"
  fi
}

# 17. update_mirrors (reflector success, reflector failure rollback, pacman-mirrors)
test_update_mirrors() {
  local env_dir rc calls mirror_content

  # reflector success
  env_dir=$(setup_env "mirrors_reflector_ok")
  cat >"$env_dir/bin/reflector" <<'EOF'
#!/usr/bin/env bash
printf "reflector %s\n" "$*" >>"${MOCK_LOG:?}"
exit 0
EOF
  chmod +x "$env_dir/bin/reflector"
  rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" -m -c US >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "0" "update_mirrors with reflector exits 0"
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "reflector --country US --latest 10 --sort rate --save $env_dir/mirrorlist --protocol https" "reflector invoked with expected args"

  # reflector failure restores backup
  env_dir=$(setup_env "mirrors_reflector_fail")
  printf "Server = https://original.example.org/\$repo/os/\$arch\n" >"$env_dir/mirrorlist"
  cat >"$env_dir/bin/reflector" <<'EOF'
#!/usr/bin/env bash
printf "reflector %s\n" "$*" >>"${MOCK_LOG:?}"
printf "corrupted\n" >"${MIRRORLIST_FILE:?}"
exit 1
EOF
  chmod +x "$env_dir/bin/reflector"
  rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" -m >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "1" "failed reflector exits 1"
  mirror_content=$(cat "$env_dir/mirrorlist")
  assert_contains "$mirror_content" "original.example.org" "failed reflector restores backup mirrorlist"

  # pacman-mirrors
  env_dir=$(setup_env "mirrors_pacman_mirrors")
  cat >"$env_dir/bin/pacman-mirrors" <<'EOF'
#!/usr/bin/env bash
printf "pacman-mirrors %s\n" "$*" >>"${MOCK_LOG:?}"
exit 0
EOF
  chmod +x "$env_dir/bin/pacman-mirrors"
  rc=0
  run_in_env "$env_dir" "$KEYSTONE_BIN" -m >/dev/null 2>&1 || rc=$?
  assert_eq "$rc" "0" "update_mirrors with pacman-mirrors exits 0"
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "pacman-mirrors --fasttrack 3" "pacman-mirrors invoked with --fasttrack 3"
}

# 18. clean_partial, handle_pac_files, check_broken_symlinks, check_systemd_failed
test_maintenance_extras() {
  local env_dir out calls

  # clean_partial removes .part and preserves regular packages
  env_dir=$(setup_env "clean_partial")
  touch "$env_dir/cache/foo.pkg.tar.zst.part" "$env_dir/cache/bar.pkg.tar.zst"
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1
  if [[ ! -e "$env_dir/cache/foo.pkg.tar.zst.part" && -e "$env_dir/cache/bar.pkg.tar.zst" ]]; then
    pass "clean_partial removes .part files and keeps completed packages"
  else
    fail "clean_partial did not clean expected files"
  fi

  # handle_pac_files with pacdiff (non-interactive vs interactive) and fallback without pacdiff
  env_dir=$(setup_env "pac_files")
  out=$(run_in_env "$env_dir" env MOCK_PACFILES="/etc/mkinitcpio.conf.pacnew" "$KEYSTONE_BIN" 2>&1)
  assert_contains "$out" "/etc/mkinitcpio.conf.pacnew" "handle_pac_files lists pacnew files in non-interactive mode"
  calls=$(cat "$env_dir/calls.log")
  assert_not_contains "$calls" "sudo -- pacdiff" "handle_pac_files does not launch pacdiff in non-interactive mode"

  # shellcheck disable=SC2016
  run_in_env "$env_dir" env MOCK_PACFILES="/etc/mkinitcpio.conf.pacnew" bash -c '
    source "$KEYSTONE_LIB_DIR/common.sh"
    source "$KEYSTONE_LIB_DIR/config.sh"
    source "$KEYSTONE_LIB_DIR/maintenance.sh"
    init_defaults
    INTERACTIVE="true"
    handle_pac_files
  ' >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "sudo -- pacdiff" "handle_pac_files launches pacdiff in interactive mode"

  rm -f "$env_dir/bin/pacdiff"
  touch "$env_dir/etc/test.pacnew"
  out=$(run_in_env "$env_dir" "$KEYSTONE_BIN" 2>&1)
  assert_contains "$out" "$env_dir/etc/test.pacnew" "handle_pac_files fallback scans PAC_SCAN_DIR when pacdiff missing"

  # check_broken_symlinks
  env_dir=$(setup_env "broken_symlinks")
  ln -s "$env_dir/usr/nonexistent-target" "$env_dir/usr/broken-link"
  out=$(run_in_env "$env_dir" "$KEYSTONE_BIN" 2>&1)
  assert_contains "$out" "$env_dir/usr/broken-link" "check_broken_symlinks detects broken link in SYMLINK_CHECK_DIRS"

  # check_systemd_failed (system + user)
  env_dir=$(setup_env "systemd_failed")
  out=$(run_in_env "$env_dir" env MOCK_SYSTEMD_FAILED="sys-foo.service loaded failed" MOCK_SYSTEMD_USER_FAILED="user-bar.service loaded failed" "$KEYSTONE_BIN" 2>&1)
  assert_contains "$out" "sys-foo.service" "check_systemd_failed reports failed system unit"
  assert_contains "$out" "user-bar.service" "check_systemd_failed reports failed user unit"
}

# 19. pamac AUR helper and interactive (-i) flows
test_pamac_and_interactive() {
  local env_dir calls

  env_dir=$(setup_env "aur_pamac")
  cat >"$env_dir/bin/pamac" <<'EOF'
#!/usr/bin/env bash
printf "pamac %s\n" "$*" >>"${MOCK_LOG:?}"
EOF
  chmod +x "$env_dir/bin/pamac"
  run_in_env "$env_dir" "$KEYSTONE_BIN" >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "pamac upgrade --aur --no-confirm" "pamac invoked with upgrade --aur --no-confirm"

  # Interactive update_system omits --noconfirm; remove_orphans respects y/n
  env_dir=$(setup_env "interactive_flows")
  printf "y\n" | run_in_env "$env_dir" env MOCK_ORPHANS="orphan-1" "$KEYSTONE_BIN" -i >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_contains "$calls" "sudo -- pacman -Syu" "interactive update_system runs pacman -Syu"
  assert_not_contains "$calls" "pacman -Syu --noconfirm" "interactive update_system omits --noconfirm"
  assert_contains "$calls" "sudo -- pacman -Rns -- orphan-1" "interactive remove_orphans removes on y without --noconfirm"

  env_dir=$(setup_env "interactive_orphans_no")
  printf "n\n" | run_in_env "$env_dir" env MOCK_ORPHANS="orphan-1" "$KEYSTONE_BIN" -i >/dev/null 2>&1
  calls=$(cat "$env_dir/calls.log")
  assert_not_contains "$calls" "pacman -Rns" "interactive remove_orphans skips removal on n"
}

main() {
  printf "Running Keystone test suite...\n"
  test_syntax
  test_cli_basics
  test_root_refusal
  test_config_parser
  test_dry_run
  test_db_lock
  test_network
  test_system_update_failure
  test_aur_helpers
  test_flatpak
  test_orphans
  test_journal
  test_health_helpers
  test_cli_overrides
  test_config_inline_comments
  test_sudo_alive_cleanup
  test_update_mirrors
  test_maintenance_extras
  test_pamac_and_interactive

  printf "\nResults: %d passed, %d failed.\n" "$PASSED" "$FAILED"
  if [[ "$FAILED" -ne 0 ]]; then
    exit 1
  fi
}

main "$@"
