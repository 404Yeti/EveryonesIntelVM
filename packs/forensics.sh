#!/usr/bin/env bash
# DESC: Forensics pack for disk, memory, and artifact analysis (read-only, evidence-safe, no prompts)
set -euo pipefail

# Resolve target user (important for pipx installs)
if [[ $EUID -eq 0 && -n "${SUDO_USER-}" && "${SUDO_USER}" != "root" ]]; then
  TARGET_USER="${SUDO_USER}"
  TARGET_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
else
  TARGET_USER="${USER}"
  TARGET_HOME="${HOME}"
fi

PACKAGES=(
  # Core forensic tooling
  sleuthkit
  autopsy
  foremost
  testdisk

  # Disk image formats
  ewf-tools
  afflib-tools

  # Network & artifacts
  wireshark
  tshark
  sqlite3
  exiftool
  jq

  # Utilities
  ca-certificates
  curl
  wget
  git
  unzip

  # Python base
  python3
  python3-pip
  python3-venv
  pipx
)

# Optional packages (repo availability varies)
OPTIONAL_PACKAGES=(
  plaso
  bulk-extractor
)

if [[ "${1:-}" == "--print-packages" ]]; then
  printf "%s\n" "${PACKAGES[*]}"
  exit 0
fi

if [[ "${1:-}" == "--self-test" ]]; then
  echo "[*] Forensics self-test (read-only checks):"

  # Autopsy on Debian is commonly a wrapper; it doesn't support --version.
  if command -v autopsy >/dev/null 2>&1; then
    echo "[OK] autopsy found: $(command -v autopsy)"
    # Print usage header (safe)
    autopsy -h 2>&1 | head -n 8 || true
  else
    echo "[WARN] autopsy: not found"
  fi

  command -v foremost >/dev/null 2>&1 && (foremost -V 2>&1 | head -n 3 || true) || echo "[WARN] foremost: not found"
  command -v testdisk >/dev/null 2>&1 && (testdisk /version 2>&1 | head -n 3 || true) || echo "[WARN] testdisk: not found"
  command -v tsk_recover >/dev/null 2>&1 && (tsk_recover -V 2>&1 | head -n 2 || true) || echo "[WARN] sleuthkit: not found"
  command -v tshark >/dev/null 2>&1 && (tshark --version 2>&1 | head -n 2 || true) || echo "[WARN] tshark: not found"
  command -v vol >/dev/null 2>&1 && (vol -h 2>&1 | head -n 3 || true) || echo "[WARN] volatility3 (vol): not found"

  command -v log2timeline >/dev/null 2>&1 && (log2timeline -h 2>&1 | head -n 3 || true) || echo "[INFO] log2timeline: optional / not installed"
  command -v bulk_extractor >/dev/null 2>&1 && (bulk_extractor -h 2>&1 | head -n 3 || true) || echo "[INFO] bulk_extractor: optional / not installed"

  echo "[*] Self-test complete."
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive

echo "[+] Installing Forensics pack..."
sudo apt-get update

# Prevent Wireshark/dumpcap interactive prompt (blue screen)
echo "wireshark-common wireshark-common/install-setuid boolean false" | sudo debconf-set-selections

sudo apt-get install -y "${PACKAGES[@]}"

# Optional packages (best-effort)
sudo apt-get install -y "${OPTIONAL_PACKAGES[@]}" 2>/dev/null || true

# If dpkg was left half-configured by previous attempts, finish configuration (best-effort)
sudo dpkg --configure -a >/dev/null 2>&1 || true

# -------------------------
# pipx tools (as target user)
# -------------------------
echo "[+] Installing forensic Python tools (pipx) as ${TARGET_USER}..."
sudo -u "${TARGET_USER}" bash -lc '
  set -e
  export PATH="$HOME/.local/bin:$PATH"
  python3 -m pipx ensurepath >/dev/null 2>&1 || true
  pipx install volatility3 >/dev/null 2>&1 || pipx upgrade volatility3 >/dev/null 2>&1 || true
'

# -------------------------
# Evidence-safe defaults (best-effort)
# -------------------------
echo "[+] Applying evidence-safe defaults (best-effort)..."
if command -v gsettings >/dev/null 2>&1; then
  gsettings set org.gnome.desktop.media-handling automount false >/dev/null 2>&1 || true
  gsettings set org.gnome.desktop.media-handling automount-open false >/dev/null 2>&1 || true
fi

# -------------------------
# Case folder template
# -------------------------
echo "[+] Creating forensic case template..."
sudo mkdir -p /opt/everyonesintel/forensics-case-template/{images,memory,artifacts,timeline,notes,reports}

sudo tee /opt/everyonesintel/forensics-case-template/README.md >/dev/null <<'DOC'
# Forensics Case Template

## Folder Purpose
- images/     Disk images (E01, AFF, raw)
- memory/     Memory dumps
- artifacts/  Parsed artifacts
- timeline/   log2timeline / plaso output
- notes/      Analyst notes (markdown)
- reports/    Final reports

## Rules
- Never analyze originals directly
- Mount images read-only
- Hash before and after
- Document every step
DOC

# -------------------------
# Documentation
# -------------------------
echo "[+] Writing Forensics quick guide..."
sudo mkdir -p /opt/everyonesintel/docs

sudo tee /opt/everyonesintel/docs/FORENSICS.md >/dev/null <<'DOC'
# Everyone’s Intel — Forensics Guidelines

## Core Principles
- Preserve evidence
- Work from copies
- Maintain chain of custody
- Document everything

## Typical Workflow
1. Acquisition
2. Verification (hashing)
3. Analysis
4. Correlation
5. Reporting

## Tools Included
- Autopsy / Sleuth Kit
- Volatility 3 (vol)
- Plaso (log2timeline) if available
- Bulk Extractor (optional)
- Foremost / TestDisk
- Wireshark/Tshark (installed without setuid capture)

## Common Mistakes
- Mounting images read-write
- Skipping hashes
- Mixing case data across folders
DOC

# -------------------------
# Final status
# -------------------------
echo "[+] Forensics pack installed successfully"
echo "[i] Case template: /opt/everyonesintel/forensics-case-template"
echo "[i] Docs: /opt/everyonesintel/docs/FORENSICS.md"
echo "[i] Verify with:"
echo "    bash /opt/everyonesintel/packs/forensics.sh --self-test"
echo "[i] Note: Wireshark setuid capture is DISABLED by default (safer)."
