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
           "$env_dir/etc" "$env_dir/cache" "$env_dir/modules/6.12.1-arch1-1"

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
  out=$(run_in_env "$env_dir" env MOCK_INSTALLED_KERNELS="linux linux515" MOCK_AVAILABLE_KERNELS="linux" bash -c '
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
  assert_contains "$out" "REBOOT=true" "check_kernels sets REBOOT_REQUIRED when modules dir is missing"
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

  printf "\nResults: %d passed, %d failed.\n" "$PASSED" "$FAILED"
  if [[ "$FAILED" -ne 0 ]]; then
    exit 1
  fi
}

main "$@"
