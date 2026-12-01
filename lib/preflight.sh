#!/usr/bin/env bash
# shellcheck shell=bash

check_not_root() {
  local current_euid="${KEYSTONE_EUID:-$EUID}"
  if [[ "$current_euid" -eq 0 ]]; then
    print_error "Do not run Keystone as root or with sudo. Run as your normal user; Keystone elevates with sudo when needed."
    exit 1
  fi
}

last_update() {
  print_step "Checking last system update..."
  if [[ ! -f "$PACMAN_LOG_FILE" ]]; then
    print_info "Pacman log not found ($PACMAN_LOG_FILE). Cannot determine last update time."
    return 0
  fi

  local last_line=""
  last_line=$(grep -F "starting full system upgrade" "$PACMAN_LOG_FILE" 2>/dev/null | tail -n 1 || true)

  local last_ts_display=""
  local last_epoch=""
  if [[ "$last_line" =~ ^\[([^]]+)\] ]]; then
    local raw_ts="${BASH_REMATCH[1]}"
    last_epoch=$(date -d "$raw_ts" +%s 2>/dev/null || true)
    if [[ -n "$last_epoch" ]]; then
      last_ts_display=$(date -d "@$last_epoch" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || printf "%s" "$raw_ts")
    fi
  fi

  if [[ -z "$last_epoch" ]]; then
    last_ts_display=$(stat -c %y "$PACMAN_LOG_FILE" | cut -d '.' -f1)
    last_epoch=$(stat -c %Y "$PACMAN_LOG_FILE")
  fi

  local current_epoch
  current_epoch=$(date +%s)
  local days_ago=$(( (current_epoch - last_epoch) / 86400 ))
  print_success "Last full system update detected on: $last_ts_display ($days_ago days ago)."
}

check_network() {
  print_step "Checking network connectivity..."
  if ping -c 1 -W 2 "archlinux.org" &>/dev/null; then
    print_success "Network OK (archlinux.org is reachable)."
    return 0
  fi

  if command -v curl &>/dev/null && curl -fsI --max-time 3 "https://archlinux.org" &>/dev/null; then
    print_success "Network OK (archlinux.org reachable via HTTPS)."
    return 0
  fi

  print_error "Network check failed (archlinux.org unreachable)."
  if [[ "$INTERACTIVE" == "true" ]]; then
    prompt_user "Continue anyway?" || exit 1
  else
    exit 1
  fi
}

check_db_lock() {
  print_step "Checking for pacman database lock..."
  if [[ ! -f "$PACMAN_LOCK_FILE" ]]; then
    print_success "Pacman database is not locked."
    return 0
  fi

  if [[ "$DRY_RUN" == "true" ]]; then
    print_warn "Pacman lock file exists: $PACMAN_LOCK_FILE"
    print_info "[DRY-RUN] Would inspect lock with sudo lsof/fuser and abort if locked."
    return 0
  fi

  local has_lsof="false"
  local has_fuser="false"
  if command -v lsof &>/dev/null; then has_lsof="true"; fi
  if command -v fuser &>/dev/null; then has_fuser="true"; fi

  if [[ "$has_lsof" != "true" && "$has_fuser" != "true" ]]; then
    print_error "Pacman lock exists at $PACMAN_LOCK_FILE, but neither 'lsof' nor 'fuser' is installed to verify it safely."
    exit 1
  fi

  local raw_pids=""
  if [[ "$has_lsof" == "true" ]]; then
    raw_pids=$(sudo lsof -t "$PACMAN_LOCK_FILE" 2>/dev/null || true)
  fi
  if [[ -z "$raw_pids" && "$has_fuser" == "true" ]]; then
    raw_pids=$(sudo fuser "$PACMAN_LOCK_FILE" 2>/dev/null || true)
  fi

  local pids=()
  local raw_tokens=()
  local token
  read -r -a raw_tokens <<< "${raw_pids//$'\n'/ }"
  for token in "${raw_tokens[@]}"; do
    if [[ "$token" =~ ^[0-9]+$ ]]; then
      pids+=("$token")
    fi
  done

  if [[ ${#pids[@]} -gt 0 ]]; then
    print_error "Pacman DB lock is held by PID(s): ${pids[*]}"
    local pid cmd
    for pid in "${pids[@]}"; do
      cmd=$(ps -o comm= -p "$pid" 2>/dev/null || echo "unknown")
      print_info "PID $pid -> $cmd"
    done

    if [[ "$INTERACTIVE" != "true" ]]; then
      print_error "Refusing to kill active pacman process(es) in non-interactive mode. Wait for them to finish or re-run with -i."
      exit 1
    fi

    if prompt_user "Attempt to terminate PID(s) ${pids[*]} and remove the lock?"; then
      print_info "Sending TERM signal (15) to PID(s) ${pids[*]}..."
      run_sudo kill -15 "${pids[@]}"
      sleep 2
      for pid in "${pids[@]}"; do
        if ps -p "$pid" >/dev/null 2>&1; then
          print_info "Process $pid still running. Sending KILL signal (9)."
          run_sudo kill -9 "$pid"
        fi
      done
      run_sudo rm -f "$PACMAN_LOCK_FILE"
      print_success "Terminated process(es) and removed lock."
    else
      print_error "Cannot proceed with a locked database. Exiting."
      exit 1
    fi
  else
    print_error "A stale pacman DB lock file was found at $PACMAN_LOCK_FILE."
    if [[ "$INTERACTIVE" != "true" ]]; then
      print_info "Remove it manually (sudo rm -f $PACMAN_LOCK_FILE) or re-run with -i."
      exit 1
    fi

    if prompt_user "Remove stale lock file '$PACMAN_LOCK_FILE'?"; then
      run_sudo rm -f "$PACMAN_LOCK_FILE"
      print_success "Removed stale lock file."
    else
      print_error "Cannot proceed with a locked database. Exiting."
      exit 1
    fi
  fi
}

clean_partial() {
  print_step "Cleaning partial package downloads..."
  local partial_files=()
  mapfile -t partial_files < <(find "$PACMAN_CACHE_DIR" -maxdepth 1 -type f -iname "*.part" 2>/dev/null || true)

  if [[ ${#partial_files[@]} -eq 0 ]]; then
    print_success "No partial download files found."
    return 0
  fi

  print_info "Found ${#partial_files[@]} partial download(s):"
  local f
  for f in "${partial_files[@]}"; do
    print_info "  $f"
  done

  if ! run_sudo rm -f -- "${partial_files[@]}"; then
    print_error "Failed to remove partial downloads."
    record_failure "clean_partial"
  else
    print_success "Removed partial download(s)."
  fi
}
