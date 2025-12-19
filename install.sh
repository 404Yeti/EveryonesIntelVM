#!/usr/bin/env bash
set -euo pipefail

EI_ROOT="/opt/everyonesintel"
PACKS_DIR="$EI_ROOT/packs"
LOG_DIR="$EI_ROOT/logs"
TMP_DIR="$EI_ROOT/tmp"
BIN_DIR="$EI_ROOT/bin"
STATE_DIR="$EI_ROOT/state"
INSTALLED_LIST="$STATE_DIR/installed-packs.txt"

mkdir -p "$LOG_DIR" "$PACKS_DIR" "$TMP_DIR" "$BIN_DIR" "$STATE_DIR"
touch "$INSTALLED_LIST"

LOG="$LOG_DIR/install-$(date +%F_%H-%M-%S).log"
exec > >(tee -a "$LOG") 2>&1

require_rootless_user() {
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    echo "[-] Please run as a normal user (not root). The script will use sudo when needed."
    exit 1
  fi
}

usage() {
  cat <<EOF
Everyone’s Intel Installer
Log: $LOG

Usage:
  $0                      (menu)
  $0 --list
  $0 --pack <name>        (install)
  $0 --remove <name>      (uninstall pack safely)
  $0 --recommended        (opsec + osint + cleanup)
  $0 --cleanup
  $0 --deep-clean
  $0 --kaboom
EOF
  exit 0
}

pack_desc() {
  local p="$1" desc
  desc="$(grep -m1 '^# DESC:' "$p" 2>/dev/null | cut -d: -f2- | sed 's/^ *//')"
  [[ -z "${desc:-}" ]] && desc="(no description)"
  echo "$desc"
}

pack_path() { echo "$PACKS_DIR/$1.sh"; }
pack_exists() { [[ -f "$(pack_path "$1")" ]]; }

is_pack_installed() { grep -Fxq "$1" "$INSTALLED_LIST"; }

mark_pack_installed() {
  local name="$1"
  is_pack_installed "$name" || echo "$name" >> "$INSTALLED_LIST"
}

mark_pack_removed() {
  local name="$1"
  grep -Fxv "$name" "$INSTALLED_LIST" > "$INSTALLED_LIST.tmp" || true
  mv "$INSTALLED_LIST.tmp" "$INSTALLED_LIST"
  rm -f "$STATE_DIR/$name.packages" 2>/dev/null || true
}

wait_for_apt_lock() {
  local tries=0
  while sudo fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || sudo fuser /var/lib/dpkg/lock >/dev/null 2>&1; do
    tries=$((tries+1))
    [[ $tries -gt 60 ]] && echo "[-] dpkg lock busy too long. Try again later." && return 1
    echo "[i] Waiting for apt/dpkg lock..."
    sleep 2
  done
  return 0
}

# -----------------------
# SAFETY RAILS (NEW)
# -----------------------
# Never purge these packages via pack removal.
# Keep conservative; add more if you decide they are "always-on" foundations.
PROTECTED_PKGS=(
  apt dpkg
  sudo
  bash
  coreutils util-linux findutils grep sed gawk
  libc6 libstdc++6
  systemd systemd-sysv
  ca-certificates
  iproute2 netbase
  network-manager
  openssh-client
)

is_protected_pkg() {
  local p="$1"
  for x in "${PROTECTED_PKGS[@]}"; do
    [[ "$p" == "$x" ]] && return 0
  done
  return 1
}

is_manual_pkg() {
  local p="$1"
  apt-mark showmanual 2>/dev/null | grep -Fxq "$p"
}

# -----------------------
# LIST/STATE
# -----------------------
list_packs() {
  echo "Available Packs:"
  shopt -s nullglob
  local found=0
  for p in "$PACKS_DIR"/*.sh; do
    found=1
    local name desc
    name="$(basename "$p" .sh)"
    desc="$(pack_desc "$p")"
    printf " - %-20s %s\n" "$name" "$desc"
  done
  shopt -u nullglob
  [[ "$found" -eq 0 ]] && echo " (no packs yet) -> add scripts in: $PACKS_DIR"
}

get_pack_packages() {
  local name="$1"
  local p; p="$(pack_path "$name")"
  [[ ! -f "$p" ]] && echo "[-] Pack not found: $name" && exit 1
  bash "$p" --print-packages
}

save_pack_packages() {
  local name="$1"
  local pkgs
  pkgs="$(get_pack_packages "$name")"
  echo "$pkgs" > "$STATE_DIR/$name.packages"
}

read_pack_packages_file() {
  local name="$1"
  local f="$STATE_DIR/$name.packages"
  [[ -f "$f" ]] && cat "$f" || get_pack_packages "$name"
}

# -------- Pack ops --------
install_pack() {
  local name="$1"
  [[ -z "$name" ]] && echo "[-] No pack specified." && return 1
  local p; p="$(pack_path "$name")"
  [[ ! -f "$p" ]] && echo "[-] Pack not found: $name" && return 1
  [[ -x "$p" ]] || chmod +x "$p" || true

  wait_for_apt_lock || return 1
  echo "[*] Installing pack: $name"

  # NEW: save intended package list BEFORE install so uninstall stays deterministic
  save_pack_packages "$name"

  bash "$p"
  mark_pack_installed "$name"
  echo "[+] Pack installed: $name"
}

packages_required_by_others() {
  local target="$1"
  local required=()
  while IFS= read -r pack; do
    [[ -z "$pack" ]] && continue
    [[ "$pack" == "$target" ]] && continue
    local pfile="$STATE_DIR/$pack.packages"
    if [[ -f "$pfile" ]]; then
      read -r -a arr <<<"$(cat "$pfile")"
      required+=("${arr[@]}")
    elif pack_exists "$pack"; then
      read -r -a arr <<<"$(get_pack_packages "$pack")"
      required+=("${arr[@]}")
    fi
  done < "$INSTALLED_LIST"

  printf "%s\n" "${required[@]}" | awk 'NF' | sort -u
}

remove_pack() {
  local name="$1"
  [[ -z "$name" ]] && echo "[-] No pack specified." && return 1

  if ! pack_exists "$name" && [[ ! -f "$STATE_DIR/$name.packages" ]]; then
    echo "[-] Pack not found and no state found: $name"
    return 1
  fi

  wait_for_apt_lock || return 1

  local owned_line required_list
  owned_line="$(read_pack_packages_file "$name")"
  local owned_pkgs=()
  read -r -a owned_pkgs <<<"$owned_line"

  required_list="$(packages_required_by_others "$name")"

  local purge_pkgs=()
  for pkg in "${owned_pkgs[@]}"; do
    # NEW: never purge protected packages
    is_protected_pkg "$pkg" && continue

    # NEW: if user later marked it manual, don't purge it
    is_manual_pkg "$pkg" && continue

    # Don't purge if another installed pack needs it
    grep -Fxq "$pkg" <<<"$required_list" || purge_pkgs+=("$pkg")
  done

  echo "[!] Uninstalling pack: $name"
  echo "[i] Owned packages (from state): ${#owned_pkgs[@]}"
  echo "[i] Purging candidates (safe-filtered): ${#purge_pkgs[@]}"

  if [[ "${#purge_pkgs[@]}" -eq 0 ]]; then
    echo "[i] Nothing to purge (everything is protected/shared/manual)."
    mark_pack_removed "$name"
    return 0
  fi

  echo
  echo "[i] Will purge:"
  printf "  - %s\n" "${purge_pkgs[@]}"
  echo

  read -rp "Type 'REMOVE' to confirm purge: " confirm
  [[ "$confirm" != "REMOVE" ]] && echo "[i] Cancelled." && return 0

  sudo apt-get purge -y "${purge_pkgs[@]}" || true

  # NEW: autoremove is opt-in (prevents surprise cascades)
  read -rp "Run 'apt-get autoremove' too? Type 'YES' to confirm: " ar
  if [[ "$ar" == "YES" ]]; then
    sudo apt-get autoremove -y || true
  else
    echo "[i] Skipping autoremove."
  fi

  sudo apt-get clean || true

  mark_pack_removed "$name"
  echo "[+] Pack removed: $name"
}

cleanup() {
  echo "[*] Running safe cleanup..."
  wait_for_apt_lock || true
  sudo apt-get clean || true
  sudo apt-get autoremove -y || true
  rm -rf ~/.cache/* 2>/dev/null || true
  rm -rf ~/.local/share/Trash/* 2>/dev/null || true
  sudo find /tmp -mindepth 1 -maxdepth 1 ! -name 'systemd-private-*' -exec rm -rf {} + 2>/dev/null || true
  echo "[+] Cleanup complete"
}

deep_clean() {
  echo "[!] DEEP CLEAN MODE"
  read -rp "Type 'yes' to continue: " confirm
  [[ "$confirm" != "yes" ]] && echo "[i] Cancelled." && return 0
  wait_for_apt_lock || true
  sudo apt-get autoremove -y || true
  sudo apt-get autoclean -y || true
  sudo apt-get clean || true
  rm -rf ~/.cache/* 2>/dev/null || true
  rm -rf ~/.local/share/Trash/* 2>/dev/null || true
  sudo journalctl --vacuum-time=3d 2>/dev/null || true
  sudo find /tmp -mindepth 1 -maxdepth 1 ! -name 'systemd-private-*' -exec rm -rf {} + 2>/dev/null || true
  echo "[+] Deep clean complete"
}

recommended_install() {
  echo "[*] Recommended install: opsec + osint + cleanup"
  install_pack "opsec"
  install_pack "osint"
  cleanup
  echo "[+] Recommended install complete"
}

kaboom_reset() {
  echo "[!] KABOOM (Kaboom-lite reset inside VM)"
  echo "[!] Removes portable tools and runs deep-clean. Does NOT revert host snapshots."
  read -rp "Type 'KABOOM' to confirm: " confirm
  [[ "$confirm" != "KABOOM" ]] && echo "[i] Cancelled." && return 0
  sudo rm -rf "$BIN_DIR"/* 2>/dev/null || true
  deep_clean
  echo "[+] Kaboom reset complete"
}

# -------- Menu UI --------
menu_header() {
  clear || true
  echo "========================================"
  echo " Everyone’s Intel Installer (Menu)"
  echo "----------------------------------------"
  echo " Log: $LOG"
  echo "========================================"
  echo
}

build_pack_menu() {
  MENU_KEYS=()
  MENU_DESCS=()
  shopt -s nullglob
  for p in "$PACKS_DIR"/*.sh; do
    local name desc
    name="$(basename "$p" .sh)"
    desc="$(pack_desc "$p")"
    MENU_KEYS+=("$name")
    MENU_DESCS+=("$desc")
  done
  shopt -u nullglob
}

print_menu() {
  menu_header
  echo "Packs:"
  for i in "${!MENU_KEYS[@]}"; do
    printf "  %2d) %-18s %s\n" "$((i+1))" "${MENU_KEYS[$i]}" "${MENU_DESCS[$i]}"
  done
  echo
  echo "Actions:"
  echo "  i) Install a pack"
  echo "  u) Uninstall a pack"
  echo "  r) Recommended install (OPSEC + OSINT + Cleanup)"
  echo "  c) Cleanup (safe/fast)"
  echo "  d) Deep Clean (aggressive)"
  echo "  k) Kaboom reset (inside VM)"
  echo "  l) List packs"
  echo "  q) Quit"
  echo
}

normalize_pack_choice() {
  local choice="$1"
  choice="$(echo "$choice" | tr -d '[:space:]')"
  [[ -z "$choice" ]] && echo "" && return 0

  if [[ "$choice" =~ ^[0-9]+$ ]]; then
    local idx=$((choice - 1))
    if [[ $idx -ge 0 && $idx -lt ${#MENU_KEYS[@]} ]]; then
      echo "${MENU_KEYS[$idx]}"
      return 0
    fi
    echo ""
    return 0
  fi

  pack_exists "$choice" && echo "$choice" || echo ""
}

menu_install() {
  echo
  echo "Install a pack:"
  for i in "${!MENU_KEYS[@]}"; do
    printf "  %2d) %s\n" "$((i+1))" "${MENU_KEYS[$i]}"
  done
  echo
  read -rp "Enter pack name or number (blank to cancel): " sel
  local pname
  pname="$(normalize_pack_choice "$sel")"
  if [[ -z "$pname" ]]; then
    echo "[i] Cancelled (or invalid selection)."
    read -rp "Press Enter..." _
    return
  fi
  install_pack "$pname"
  echo
  read -rp "Press Enter to return to menu..." _
}

menu_uninstall() {
  echo
  echo "Installed packs:"
  if [[ ! -s "$INSTALLED_LIST" ]]; then
    echo "  (none)"
    read -rp "Press Enter..." _
    return
  fi
  nl -w2 -s') ' "$INSTALLED_LIST" || true
  echo
  read -rp "Enter pack name to uninstall (blank to cancel): " pname
  pname="$(echo "${pname:-}" | tr -d '[:space:]')"
  [[ -z "$pname" ]] && return
  remove_pack "$pname"
  echo
  read -rp "Press Enter to return to menu..." _
}

menu_loop() {
  while true; do
    build_pack_menu
    print_menu
    read -rp "Choose an option: " choice
    choice="$(echo "${choice:-}" | tr -d '[:space:]')"

    case "$choice" in
      q|Q) echo "Bye."; exit 0 ;;
      l|L) echo; list_packs; echo; read -rp "Press Enter..." _ ;;
      r|R) echo; recommended_install; echo; read -rp "Press Enter..." _ ;;
      i|I) menu_install ;;
      u|U) menu_uninstall ;;
      c|C) echo; cleanup; echo; read -rp "Press Enter..." _ ;;
      d|D) echo; deep_clean; echo; read -rp "Press Enter..." _ ;;
      k|K) echo; kaboom_reset; echo; read -rp "Press Enter..." _ ;;
      '' ) ;;
      * )
        if [[ "$choice" =~ ^[0-9]+$ ]]; then
          local idx=$((choice - 1))
          if [[ $idx -ge 0 && $idx -lt ${#MENU_KEYS[@]} ]]; then
            echo
            install_pack "${MENU_KEYS[$idx]}"
            echo
            read -rp "Press Enter..." _
          else
            echo "[!] Invalid selection."; sleep 1
          fi
        else
          echo "[!] Invalid selection."; sleep 1
        fi
        ;;
    esac
  done
}

# -------- Entry --------
require_rootless_user
echo "[+] Everyone’s Intel Installer"
echo "[+] Log: $LOG"
echo

case "${1:-}" in
  --list) list_packs ;;
  --pack) shift; install_pack "${1:-}" ;;
  --remove) shift; remove_pack "${1:-}" ;;
  --recommended) recommended_install ;;
  --cleanup) cleanup ;;
  --deep-clean) deep_clean ;;
  --kaboom) kaboom_reset ;;
  "" ) menu_loop ;;
  * ) usage ;;
esac
