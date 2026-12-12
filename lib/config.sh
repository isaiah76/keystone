#!/usr/bin/env bash
# shellcheck shell=bash

init_defaults() {
  VERSION="1.1.0"

  # Overridable system paths (useful for testing)
  SYSTEM_CONFIG_FILE="${SYSTEM_CONFIG_FILE:-/etc/keystone.conf}"
  USER_CONFIG_FILE="${USER_CONFIG_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/keystone.conf}"
  PACMAN_LOCK_FILE="${PACMAN_LOCK_FILE:-/var/lib/pacman/db.lck}"
  PACMAN_LOG_FILE="${PACMAN_LOG_FILE:-/var/log/pacman.log}"
  PACMAN_CACHE_DIR="${PACMAN_CACHE_DIR:-/var/cache/pacman/pkg}"
  MIRRORLIST_FILE="${MIRRORLIST_FILE:-/etc/pacman.d/mirrorlist}"
  MODULES_DIR="${MODULES_DIR:-/usr/lib/modules}"
  PAC_SCAN_DIR="${PAC_SCAN_DIR:-/etc}"
  SYMLINK_CHECK_DIRS="${SYMLINK_CHECK_DIRS:-/etc:/usr}"

  # Configurable defaults
  LOG_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/keystone/keystone-$(date +%F).log"
  REFLECTOR_COUNTRY=""
  AUR_HELPERS=("paru" "yay" "pamac" "pikaur")
  CACHE_VER="2"
  JOURNAL_SIZE="100M"
  INTERACTIVE="false"
  DRY_RUN="false"
  UPDATE_MIRRORS="false"
  REMOVE_ORPHANS="false"

  # CLI override slots
  CLI_INTERACTIVE=""
  CLI_DRY_RUN=""
  CLI_UPDATE_MIRRORS=""
  CLI_REMOVE_ORPHANS=""
  CLI_REFLECTOR_COUNTRY=""
  CLI_LOG_FILE=""
}

trim_whitespace() {
  local val="$1"
  val="${val#"${val%%[![:space:]]*}"}"
  val="${val%"${val##*[![:space:]]}"}"
  printf "%s" "$val"
}

strip_inline_comment() {
  local val="$1"
  local i=0
  local len=${#val}
  local in_single="false"
  local in_double="false"
  local ch=""
  local prev=""

  while (( i < len )); do
    ch="${val:i:1}"
    if [[ "$ch" == "'" && "$in_double" == "false" ]]; then
      if [[ "$in_single" == "true" ]]; then
        in_single="false"
      else
        in_single="true"
      fi
    elif [[ "$ch" == '"' && "$in_single" == "false" ]]; then
      if [[ "$in_double" == "true" ]]; then
        in_double="false"
      else
        in_double="true"
      fi
    elif [[ "$ch" == "#" && "$in_single" == "false" && "$in_double" == "false" ]]; then
      if (( i == 0 )) || [[ "$prev" == " " || "$prev" == $'\t' ]]; then
        val="${val:0:i}"
        break
      fi
    fi
    prev="$ch"
    i=$((i + 1))
  done

  trim_whitespace "$val"
}

strip_quotes() {
  local val
  val=$(trim_whitespace "$1")
  if [[ ${#val} -ge 2 ]]; then
    if [[ ( "${val:0:1}" == '"' && "${val: -1}" == '"' ) || ( "${val:0:1}" == "'" && "${val: -1}" == "'" ) ]]; then
      val="${val:1:${#val}-2}"
    fi
  fi
  printf "%s" "$val"
}

expand_tilde() {
  local val="$1"
  if [[ "$val" == "~" ]]; then
    printf "%s" "$HOME"
  elif [[ "$val" == "~/"* ]]; then
    printf "%s/%s" "$HOME" "${val#\~/}"
  else
    printf "%s" "$val"
  fi
}

is_valid_bool() {
  [[ "$1" == "true" || "$1" == "false" ]]
}

parse_aur_helpers() {
  local raw="$1"
  raw=$(trim_whitespace "$raw")
  if [[ ${#raw} -ge 2 && "${raw:0:1}" == "(" && "${raw: -1}" == ")" ]]; then
    raw="${raw:1:${#raw}-2}"
  fi
  raw="${raw//,/ }"

  local parsed=()
  local raw_tokens=()
  local token
  read -r -a raw_tokens <<< "$raw"
  for token in "${raw_tokens[@]}"; do
    token=$(strip_quotes "$token")
    if [[ -n "$token" ]]; then
      parsed+=("$token")
    fi
  done

  if [[ ${#parsed[@]} -gt 0 ]]; then
    AUR_HELPERS=("${parsed[@]}")
  fi
}

load_config_file() {
  local cfg="$1"
  if [[ ! -f "$cfg" ]]; then
    return 0
  fi
  if [[ ! -r "$cfg" ]]; then
    print_warn "Config file is not readable: $cfg"
    return 0
  fi

  if [[ "$cfg" == "$SYSTEM_CONFIG_FILE" ]]; then
    local perms=""
    perms=$(stat -c %a "$cfg" 2>/dev/null || true)
    if [[ -n "$perms" ]]; then
      local other_perm=$((8#${perms: -1}))
      if (( other_perm & 2 )); then
        print_warn "System config $cfg is world-writable ($perms). Tighten permissions to 0644."
      fi
    fi
  fi

  local line_num=0
  local line key raw_val val
  while IFS= read -r line || [[ -n "$line" ]]; do
    line_num=$((line_num + 1))

    # Strip CR if CRLF
    line="${line%$'\r'}"

    # Skip empty lines and comments
    if [[ "$line" =~ ^[[:space:]]*$ || "$line" =~ ^[[:space:]]*# ]]; then
      continue
    fi

    if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      raw_val=$(strip_inline_comment "${BASH_REMATCH[2]}")
      val=$(strip_quotes "$raw_val")
    else
      print_warn "Ignoring malformed line $line_num in $cfg"
      continue
    fi

    case "$key" in
      INTERACTIVE)
        if is_valid_bool "$val"; then
          INTERACTIVE="$val"
        else
          print_warn "Invalid boolean for INTERACTIVE in $cfg: '$val'"
        fi
        ;;
      DRY_RUN)
        if is_valid_bool "$val"; then
          DRY_RUN="$val"
        else
          print_warn "Invalid boolean for DRY_RUN in $cfg: '$val'"
        fi
        ;;
      UPDATE_MIRRORS)
        if is_valid_bool "$val"; then
          UPDATE_MIRRORS="$val"
        else
          print_warn "Invalid boolean for UPDATE_MIRRORS in $cfg: '$val'"
        fi
        ;;
      REMOVE_ORPHANS)
        if is_valid_bool "$val"; then
          REMOVE_ORPHANS="$val"
        else
          print_warn "Invalid boolean for REMOVE_ORPHANS in $cfg: '$val'"
        fi
        ;;
      REFLECTOR_COUNTRY)
        REFLECTOR_COUNTRY="$val"
        ;;
      LOG_FILE)
        LOG_FILE=$(expand_tilde "$val")
        ;;
      CACHE_VER)
        if [[ "$val" =~ ^[0-9]+$ ]]; then
          CACHE_VER="$val"
        else
          print_warn "Invalid integer for CACHE_VER in $cfg: '$val'"
        fi
        ;;
      JOURNAL_SIZE)
        if [[ "$val" =~ ^([0-9]+[KMGTP]?)?$ ]]; then
          JOURNAL_SIZE="$val"
        else
          print_warn "Invalid size for JOURNAL_SIZE in $cfg: '$val'"
        fi
        ;;
      AUR_HELPERS)
        parse_aur_helpers "$raw_val"
        ;;
      COUNTRY)
        print_warn "Config key 'COUNTRY' in $cfg is deprecated; use 'REFLECTOR_COUNTRY'."
        REFLECTOR_COUNTRY="$val"
        ;;
      LOGFILE)
        print_warn "Config key 'LOGFILE' in $cfg is deprecated; use 'LOG_FILE'."
        LOG_FILE=$(expand_tilde "$val")
        ;;
      SKIP_MIRRORS)
        print_warn "Config key 'SKIP_MIRRORS' in $cfg is deprecated; use 'UPDATE_MIRRORS'."
        if [[ "$val" == "true" ]]; then
          UPDATE_MIRRORS="false"
        elif [[ "$val" == "false" ]]; then
          UPDATE_MIRRORS="true"
        else
          print_warn "Invalid boolean for SKIP_MIRRORS in $cfg: '$val'"
        fi
        ;;
      *)
        print_warn "Ignoring unknown config key '$key' in $cfg"
        ;;
    esac
  done <"$cfg"

  print_info "Loaded configuration from $cfg"
}

load_all_configs() {
  load_config_file "$SYSTEM_CONFIG_FILE"
  load_config_file "$USER_CONFIG_FILE"

  # CLI flags take highest precedence
  if [[ -n "$CLI_INTERACTIVE" ]]; then INTERACTIVE="$CLI_INTERACTIVE"; fi
  if [[ -n "$CLI_DRY_RUN" ]]; then DRY_RUN="$CLI_DRY_RUN"; fi
  if [[ -n "$CLI_UPDATE_MIRRORS" ]]; then UPDATE_MIRRORS="$CLI_UPDATE_MIRRORS"; fi
  if [[ -n "$CLI_REMOVE_ORPHANS" ]]; then REMOVE_ORPHANS="$CLI_REMOVE_ORPHANS"; fi
  if [[ -n "$CLI_REFLECTOR_COUNTRY" ]]; then REFLECTOR_COUNTRY="$CLI_REFLECTOR_COUNTRY"; fi
  if [[ -n "$CLI_LOG_FILE" ]]; then LOG_FILE=$(expand_tilde "$CLI_LOG_FILE"); fi
}
