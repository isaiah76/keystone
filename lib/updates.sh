#!/usr/bin/env bash
# shellcheck shell=bash

update_mirrors() {
  print_step "Updating pacman mirrorlist..."
  if command -v pacman-mirrors &>/dev/null; then
    print_info "Detected 'pacman-mirrors' (Manjaro)."
    print_info "Ranking the 3 fastest mirrors..."
    if ! run_sudo pacman-mirrors --fasttrack 3; then
      print_error "pacman-mirrors failed. Mirrorlist was not updated."
      record_failure "update_mirrors"
    else
      print_success "Mirrorlist successfully updated by pacman-mirrors."
    fi
  elif command -v reflector &>/dev/null; then
    print_info "Detected 'reflector' (Arch Linux)."
    local country_arg=()
    if [[ -n "$REFLECTOR_COUNTRY" ]]; then
      country_arg=(--country "$REFLECTOR_COUNTRY")
      print_info "Using country: $REFLECTOR_COUNTRY"
    else
      print_info "No country specified; using global mirrors..."
    fi

    print_info "Backing up current mirrorlist to ${MIRRORLIST_FILE}.bak"
    if ! run_sudo cp "$MIRRORLIST_FILE" "${MIRRORLIST_FILE}.bak"; then
      print_error "Failed to back up mirrorlist."
      record_failure "update_mirrors"
      return 1
    fi

    print_info "Querying for the 10 latest fastest HTTPS mirrors..."
    local reflector_cmd=(
      reflector
      "${country_arg[@]}"
      --latest 10
      --sort rate
      --save "$MIRRORLIST_FILE"
      --protocol https
    )
    if ! run_sudo "${reflector_cmd[@]}"; then
      print_error "Reflector failed. Restoring backup mirrorlist..."
      run_sudo mv "${MIRRORLIST_FILE}.bak" "$MIRRORLIST_FILE" || true
      record_failure "update_mirrors"
    else
      print_success "Mirrorlist successfully updated."
    fi
  else
    print_info "Neither 'reflector' nor 'pacman-mirrors' found. Skipping mirror update."
  fi
}

update_system() {
  print_step "Performing full system update..."
  local pacman_cmd=(pacman -Syu)
  local rc=0

  if [[ "$INTERACTIVE" == "true" ]]; then
    run_sudo_tty "${pacman_cmd[@]}" || rc=$?
  else
    pacman_cmd+=(--noconfirm)
    run_sudo "${pacman_cmd[@]}" || rc=$?
  fi

  if [[ "$rc" -ne 0 ]]; then
    print_error "System update failed. This could be due to file conflicts or mirror errors."
    print_info "If errors mention 'exists in filesystem', manual intervention is required."
    print_info "See: https://wiki.archlinux.org/title/Pacman#'Failed_to_commit_transaction_(conflicting_files)'"
    record_failure "update_system"
    return 1
  fi

  print_success "System successfully updated."
  return 0
}

update_aur() {
  print_step "Updating AUR packages..."
  local aur_helper=""
  local helper
  for helper in "${AUR_HELPERS[@]}"; do
    if command -v "$helper" &>/dev/null; then
      aur_helper="$helper"
      break
    fi
  done

  if [[ -z "$aur_helper" ]]; then
    print_info "No supported AUR helper found. Skipping."
    return 0
  fi
  print_info "Found AUR helper: $aur_helper"

  local aur_cmd=()
  case "$aur_helper" in
    paru|yay|pikaur)
      aur_cmd=("$aur_helper" -Sua)
      ;;
    pamac)
      aur_cmd=("pamac" "upgrade" "--aur")
      ;;
    *)
      print_error "Unsupported AUR helper: $aur_helper"
      record_failure "update_aur"
      return 1
      ;;
  esac

  local rc=0
  if [[ "$INTERACTIVE" != "true" ]]; then
    case "$aur_helper" in
      paru|yay|pikaur) aur_cmd+=("--noconfirm") ;;
      pamac) aur_cmd+=("--no-confirm") ;;
    esac
    print_info "Running AUR update: ${aur_cmd[*]}"
    run_cmd "${aur_cmd[@]}" || rc=$?
  else
    print_info "Running AUR update: ${aur_cmd[*]}"
    run_tty "${aur_cmd[@]}" || rc=$?
  fi

  if [[ "$rc" -ne 0 ]]; then
    print_error "AUR helper failed."
    record_failure "update_aur"
  else
    print_success "AUR successfully updated."
  fi
}

update_flatpak() {
  print_step "Updating Flatpak packages..."
  if ! command -v flatpak &>/dev/null; then
    print_info "Flatpak not found. Skipping..."
    return 0
  fi

  local flatpak_flags=()
  if [[ "$INTERACTIVE" != "true" ]]; then
    flatpak_flags+=(--noninteractive)
  fi

  local failed="false"
  if [[ "$INTERACTIVE" == "true" ]]; then
    run_tty flatpak update --user "${flatpak_flags[@]}" || failed="true"
    run_tty flatpak uninstall --user --unused "${flatpak_flags[@]}" || failed="true"
    run_sudo_tty flatpak update --system "${flatpak_flags[@]}" || failed="true"
    run_sudo_tty flatpak uninstall --system --unused "${flatpak_flags[@]}" || failed="true"
  else
    run_cmd flatpak update --user "${flatpak_flags[@]}" || failed="true"
    run_cmd flatpak uninstall --user --unused "${flatpak_flags[@]}" || failed="true"
    run_sudo flatpak update --system "${flatpak_flags[@]}" || failed="true"
    run_sudo flatpak uninstall --system --unused "${flatpak_flags[@]}" || failed="true"
  fi

  if [[ "$failed" == "true" ]]; then
    print_error "One or more Flatpak operations failed."
    record_failure "update_flatpak"
  else
    print_success "Flatpak packages updated."
  fi
}
