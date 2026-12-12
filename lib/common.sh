#!/usr/bin/env bash
# shellcheck shell=bash

# Runtime state
START_TIME=$(date +%s)
LOG_ENABLED="false"
SUDO_LOOP_PID=""
REBOOT_REQUIRED="false"
FAILED_STEPS=()

log_write() {
  if [[ "${LOG_ENABLED:-false}" == "true" && -n "${LOG_FILE:-}" ]]; then
    printf "%s\n" "$*" >>"$LOG_FILE"
  fi
}

print_step() {
  printf "\n==> %s\n" "$*"
  log_write ""
  log_write "==> $*"
}

print_info() {
  printf "    ➜ %s\n" "$*"
  log_write "    ➜ $*"
}

print_success() {
  printf "    ✔ %s\n" "$*"
  log_write "    ✔ $*"
}

print_warn() {
  printf "    ▲ %s\n" "$*"
  log_write "    ▲ $*"
}

print_error() {
  printf "    ✖ %s\n" "$*" >&2
  log_write "    ✖ $*"
}

record_failure() {
  FAILED_STEPS+=("$1")
}

init_logging() {
  if [[ "${DRY_RUN:-false}" == "true" ]]; then
    return 0
  fi

  local log_dir
  log_dir=$(dirname "$LOG_FILE")
  if ! mkdir -p "$log_dir"; then
    print_error "Could not create log directory: $log_dir"
    exit 1
  fi
  if ! touch "$LOG_FILE"; then
    print_error "Could not write to log file: $LOG_FILE"
    exit 1
  fi

  LOG_ENABLED="true"
  local current_user
  current_user="${USER:-$(id -un)}"
  log_write "Log started at $(date) for user $current_user"
}

sudo_alive() {
  local parent_pid="$$"
  local sleep_pid=""
  (
    trap 'if [[ -n "$sleep_pid" ]]; then kill "$sleep_pid" 2>/dev/null || true; wait "$sleep_pid" 2>/dev/null || true; fi; exit 0' TERM INT
    while kill -0 "$parent_pid" 2>/dev/null; do
      sudo -n true || exit 0
      sleep 45 &
      sleep_pid=$!
      wait "$sleep_pid" 2>/dev/null || true
      sleep_pid=""
    done
  ) >/dev/null 2>&1 &
  SUDO_LOOP_PID=$!
}

kill_sudo() {
  if [[ -n "${SUDO_LOOP_PID:-}" ]]; then
    kill "$SUDO_LOOP_PID" 2>/dev/null || true
    wait "$SUDO_LOOP_PID" 2>/dev/null || true
    SUDO_LOOP_PID=""
  fi
}

init_sudo() {
  if [[ "${DRY_RUN:-false}" == "true" ]]; then
    return 0
  fi

  if ! command -v sudo &>/dev/null; then
    print_error "'sudo' is required for privileged maintenance steps."
    exit 1
  fi

  print_info "Acquiring sudo credentials..."
  if ! sudo -v; then
    print_error "Failed to acquire sudo credentials."
    exit 1
  fi

  sudo_alive
}

on_exit() {
  local rc=${1:-$?}
  kill_sudo

  if [[ ${#FAILED_STEPS[@]} -gt 0 ]]; then
    print_error "Failed steps: ${FAILED_STEPS[*]}"
  fi

  if [[ "$rc" -ne 0 ]]; then
    print_error "Keystone exited with status $rc."
  else
    print_success "Keystone finished successfully."
  fi

  local end_time
  end_time=$(date +%s)
  local runtime=$((end_time - START_TIME))
  print_step "Total execution time: $((runtime / 60)) minutes and $((runtime % 60)) seconds."

  if [[ "${REBOOT_REQUIRED:-false}" == "true" ]]; then
    print_warn "Reboot required: running kernel modules were replaced during this update."
  else
    print_info "Reboot if kernel or core system components were updated."
  fi

  log_write "Log finished at $(date)"
}

prompt_user() {
  local msg="$1"
  if [[ "${INTERACTIVE:-false}" == "true" && "${DRY_RUN:-false}" != "true" ]]; then
    local resp=""
    read -r -p "    ? ${msg} [y/N] " resp
    case "$resp" in
      [yY]|[yY][eE][sS]) return 0 ;;
      *) return 1 ;;
    esac
  fi
  return 1
}

run_cmd() {
  if [[ "${DRY_RUN:-false}" == "true" ]]; then
    printf "    [DRY-RUN] %s\n" "$(printf '%q ' "$@")"
    return 0
  fi

  if [[ "${LOG_ENABLED:-false}" == "true" ]]; then
    "$@" 2>&1 | tee -a "$LOG_FILE"
  else
    "$@"
  fi
}

run_sudo() {
  run_cmd sudo -- "$@"
}

run_tty() {
  if [[ "${DRY_RUN:-false}" == "true" ]]; then
    printf "    [DRY-RUN] %s\n" "$(printf '%q ' "$@")"
    return 0
  fi

  log_write "[CMD] $*"
  local rc=0
  "$@" || rc=$?
  log_write "[EXIT] $rc"
  return "$rc"
}

run_sudo_tty() {
  run_tty sudo -- "$@"
}
