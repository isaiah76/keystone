#!/usr/bin/env bash
# shellcheck shell=bash

remove_orphans() {
  print_step "Checking orphan packages..."
  local orphans=()
  mapfile -t orphans < <(pacman -Qtdq 2>/dev/null || true)

  if [[ ${#orphans[@]} -eq 0 ]]; then
    print_success "No orphan packages found."
    return 0
  fi

  print_info "Found ${#orphans[@]} orphan package(s):"
  local pkg
  for pkg in "${orphans[@]}"; do
    print_info "  $pkg"
  done

  if [[ "$INTERACTIVE" == "true" ]]; then
    if prompt_user "Remove these ${#orphans[@]} orphan package(s)?"; then
      if ! run_sudo_tty pacman -Rns -- "${orphans[@]}"; then
        print_error "Failed to remove some orphan packages."
        record_failure "remove_orphans"
      else
        print_success "Orphan packages successfully removed."
      fi
    else
      print_info "Skipped orphan removal."
    fi
  elif [[ "$REMOVE_ORPHANS" == "true" ]]; then
    if ! run_sudo pacman -Rns --noconfirm -- "${orphans[@]}"; then
      print_error "Failed to remove some orphan packages."
      record_failure "remove_orphans"
    else
      print_success "Orphan packages successfully removed."
    fi
  else
    print_info "Skipping automatic orphan removal (re-run with --remove-orphans or -i to remove them)."
  fi
}

clean_package_cache() {
  print_step "Cleaning package cache..."
  if ! command -v paccache &>/dev/null; then
    print_info "'paccache' not found. Install 'pacman-contrib' to enable this feature."
    return 0
  fi

  print_info "Keeping last $CACHE_VER version(s) of installed packages..."
  if ! run_sudo paccache -rk"$CACHE_VER"; then
    print_error "paccache failed."
    record_failure "clean_package_cache"
  else
    print_success "Installed package cache cleaned."
  fi

  print_info "Removing cached versions of uninstalled packages..."
  if ! run_sudo paccache -ruk0; then
    print_error "paccache (uninstalled clean) failed."
    record_failure "clean_package_cache"
  else
    print_success "Uninstalled package cache cleaned."
  fi
}

clean_journal() {
  print_step "Cleaning systemd journal..."
  if [[ -z "$JOURNAL_SIZE" ]]; then
    print_info "Journal cleanup disabled (JOURNAL_SIZE is empty)."
    return 0
  fi

  if ! command -v journalctl &>/dev/null; then
    print_info "'journalctl' not found. Skipping journal cleanup."
    return 0
  fi

  print_info "Vacuuming journal logs down to $JOURNAL_SIZE..."
  if ! run_sudo journalctl --vacuum-size="$JOURNAL_SIZE"; then
    print_error "journalctl vacuum failed."
    record_failure "clean_journal"
  else
    print_success "Systemd journal vacuumed."
  fi
}

handle_pac_files() {
  print_step "Checking for .pacnew and .pacsave files..."
  if ! command -v pacdiff &>/dev/null; then
    print_info "'pacdiff' not found. Install 'pacman-contrib' for interactive merging."
    local pacfiles=""
    pacfiles=$(find "$PAC_SCAN_DIR" -type f \( -name '*.pacnew' -o -name '*.pacsave' \) 2>/dev/null || true)
    if [[ -n "$pacfiles" ]]; then
      print_warn "Found .pacnew/.pacsave files. Please review them manually:"
      local line
      while IFS= read -r line; do
        print_info "  $line"
      done <<< "$pacfiles"
    else
      print_success "No .pacnew/.pacsave files found in $PAC_SCAN_DIR."
    fi
    return 0
  fi

  local pacfiles=""
  pacfiles=$(pacdiff -o 2>/dev/null || true)
  if [[ -z "$pacfiles" ]]; then
    print_success "No .pacnew/.pacsave files found."
    return 0
  fi

  print_warn "Found .pacnew/.pacsave files:"
  if [[ "$INTERACTIVE" == "true" && "$DRY_RUN" != "true" ]]; then
    print_info "Launching 'pacdiff' to resolve conflicts..."
    if ! run_sudo_tty pacdiff; then
      print_error "pacdiff exited with an error."
      record_failure "handle_pac_files"
    else
      print_success "Pacdiff session finished."
    fi
  else
    local line
    while IFS= read -r line; do
      print_info "  $line"
    done <<< "$pacfiles"
    print_info "Run 'sudo pacdiff' (or keystone -i) to merge these files."
  fi
}

check_db_consistency() {
  print_step "Checking pacman database consistency..."
  local db_output=""
  if ! db_output=$(pacman -Dk 2>&1); then
    print_error "Pacman database consistency check failed:"
    local line
    while IFS= read -r line; do
      print_info "  $line"
    done <<< "$db_output"
    record_failure "check_db_consistency"
  else
    print_success "Pacman database is consistent."
  fi
}

check_broken_symlinks() {
  print_step "Checking for broken symbolic links..."
  local raw_dirs=()
  local scan_dirs=()
  local dir
  IFS=':' read -r -a raw_dirs <<< "$SYMLINK_CHECK_DIRS"
  for dir in "${raw_dirs[@]}"; do
    if [[ -n "$dir" ]]; then
      scan_dirs+=("$dir")
    fi
  done

  if [[ ${#scan_dirs[@]} -eq 0 ]]; then
    print_success "No broken symbolic links found."
    return 0
  fi

  local broken_links=()
  mapfile -t broken_links < <(find "${scan_dirs[@]}" -xtype l 2>/dev/null || true)

  if [[ ${#broken_links[@]} -eq 0 ]]; then
    print_success "No broken symbolic links found."
  else
    print_warn "Found ${#broken_links[@]} broken symbolic link(s). Review and fix manually:"
    local link
    for link in "${broken_links[@]}"; do
      print_info "  $link"
    done
  fi
}

check_kernels() {
  print_step "Checking installed kernels..."
  local current_kernel
  current_kernel=$(uname -r)
  print_info "Currently running kernel: $current_kernel"

  if [[ ! -d "$MODULES_DIR/$current_kernel" ]]; then
    REBOOT_REQUIRED="true"
    print_warn "Kernel modules directory missing ($MODULES_DIR/$current_kernel). A reboot is required."
  fi

  local kernel_regex='^linux(-lts|-zen|-hardened|-rt|-rt-lts|-cachyos|-xanmod|-tkg|-g14|-surface)?$|^linux[0-9]+$'
  local repo_kernel_regex='^linux(-lts|-zen|-hardened|-rt|-rt-lts)?$|^linux[0-9]+$'
  local installed_kernels=()
  mapfile -t installed_kernels < <(pacman -Qq 2>/dev/null | grep -E "$kernel_regex" || true)

  if [[ ${#installed_kernels[@]} -eq 0 ]]; then
    print_info "No standard kernel packages detected."
    return 0
  fi

  print_info "Installed kernel packages:"
  local k
  for k in "${installed_kernels[@]}"; do
    print_info "  $k"
  done

  local available_kernels=()
  mapfile -t available_kernels < <(pacman -Slq 2>/dev/null | grep -E "$kernel_regex" || true)

  local missing_kernels=()
  mapfile -t missing_kernels < <(comm -23 <(printf "%s\n" "${installed_kernels[@]}" | sort -u) <(printf "%s\n" "${available_kernels[@]}" | sort -u) || true)

  local eol_kernels=()
  local custom_kernels=()
  for k in "${missing_kernels[@]}"; do
    if [[ "$k" =~ $repo_kernel_regex ]]; then
      eol_kernels+=("$k")
    else
      custom_kernels+=("$k")
    fi
  done

  if [[ ${#eol_kernels[@]} -gt 0 ]]; then
    print_warn "Installed kernel(s) are EOL or no longer in repositories:"
    for k in "${eol_kernels[@]}"; do
      print_info "  $k"
    done
    print_info "Consider switching to a supported kernel and removing EOL packages."
  fi

  if [[ ${#custom_kernels[@]} -gt 0 ]]; then
    print_info "Installed custom/AUR kernel(s) not in sync repositories (EOL status not verified):"
    for k in "${custom_kernels[@]}"; do
      print_info "  $k"
    done
  fi

  if [[ ${#eol_kernels[@]} -eq 0 ]]; then
    if [[ ${#custom_kernels[@]} -eq 0 ]]; then
      print_success "All installed kernels are supported."
    else
      print_success "All repository kernels are supported."
    fi
  fi
}

check_systemd_failed() {
  print_step "Checking for failed systemd units..."
  if ! command -v systemctl &>/dev/null; then
    print_info "'systemctl' not found. Skipping."
    return 0
  fi

  local failed_units=""
  local failed_user_units=""
  failed_units=$(systemctl list-units --failed --no-legend --no-pager 2>/dev/null || true)
  failed_user_units=$(systemctl --user list-units --failed --no-legend --no-pager 2>/dev/null || true)

  if [[ -z "$failed_units" && -z "$failed_user_units" ]]; then
    print_success "No failed systemd units."
    return 0
  fi

  local line
  if [[ -n "$failed_units" ]]; then
    print_warn "Found failed systemd unit(s):"
    while IFS= read -r line; do
      print_info "  $line"
    done <<< "$failed_units"
  fi

  if [[ -n "$failed_user_units" ]]; then
    print_warn "Found failed systemd user unit(s):"
    while IFS= read -r line; do
      print_info "  $line"
    done <<< "$failed_user_units"
  fi
}
