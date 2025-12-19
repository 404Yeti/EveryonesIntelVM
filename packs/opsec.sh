#!/usr/bin/env bash
# DESC: OPSEC essentials for privacy, encryption, and system hygiene (non-destructive, no prompts)
set -euo pipefail

PACKAGES=(
  # Firewall & monitoring
  ufw
  fail2ban
  net-tools
  lynis

  # Identity & crypto
  keepassxc
  gnupg
  cryptsetup
  gocryptfs

  # Privacy & hygiene
  proxychains4
  macchanger
  mat2
  bleachbit

  # Tor (installed but not forced)
  tor

  # Core utilities
  ca-certificates curl wget git
)

# Optional APT packages (install if available)
OPTIONAL_PACKAGES=(
  torbrowser-launcher
)

if [[ "${1:-}" == "--print-packages" ]]; then
  printf "%s\n" "${PACKAGES[*]}"
  exit 0
fi

if [[ "${1:-}" == "--self-test" ]]; then
  echo "[*] OPSEC self-test (requires sudo):"
  sudo ufw status verbose || true
  sudo fail2ban-client status || true
  tor --version | head -n 2 || true
  proxychains4 true || true
  echo "[*] Self-test complete."
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive

echo "[+] Installing OPSEC pack..."
sudo apt-get update

# Prevent macchanger debconf popup forever
echo "macchanger macchanger/automatically_run boolean false" | sudo debconf-set-selections

sudo apt-get install -y "${PACKAGES[@]}"

# Optional packages (best-effort)
sudo apt-get install -y "${OPTIONAL_PACKAGES[@]}" 2>/dev/null || true

# -------------------------
# Firewall (safe enable)
# -------------------------
echo "[+] Configuring UFW (safe defaults)..."

sudo ufw default allow outgoing

# Allow SSH if ssh service exists (prevents accidental lockout on systems where SSH is used)
if systemctl list-unit-files | grep -q '^ssh\.service'; then
  sudo ufw allow ssh || true
fi

sudo ufw --force enable || true
sudo ln -sf /usr/sbin/ufw /usr/bin/ufw

# -------------------------
# Fail2ban (safe defaults)
# -------------------------
echo "[+] Configuring fail2ban (safe defaults)..."

if [[ ! -f /etc/fail2ban/jail.local ]]; then
  sudo tee /etc/fail2ban/jail.local >/dev/null <<'CONF'
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5

[sshd]
enabled = true
CONF
fi

sudo systemctl enable fail2ban >/dev/null 2>&1 || true
sudo systemctl restart fail2ban >/dev/null 2>&1 || true

# -------------------------
# Proxychains (safe mode)
# -------------------------
echo "[+] Configuring proxychains (dynamic_chain + proxy_dns)..."

if [[ -f /etc/proxychains4.conf ]]; then
  sudo sed -i 's/^#\?dynamic_chain/dynamic_chain/' /etc/proxychains4.conf || true
  sudo sed -i 's/^strict_chain/# strict_chain/' /etc/proxychains4.conf || true
  sudo sed -i 's/^#\?proxy_dns/proxy_dns/' /etc/proxychains4.conf || true
fi

# -------------------------
# OPSEC documentation (local)
# -------------------------
echo "[+] Writing OPSEC quick guide..."

sudo mkdir -p /opt/everyonesintel/docs

sudo tee /opt/everyonesintel/docs/OPSEC.md >/dev/null <<'DOC'
# Everyone’s Intel — OPSEC Guidelines

## This VM does NOT make you anonymous.
OPSEC is about reducing mistakes, not hiding from nation states.

### Key Rules
- Do not reuse personal accounts
- Compartmentalize personas
- Separate OSINT vs Malware vs Daily Browsing
- Use Tor/VPN intentionally, not blindly

### Tools in this Pack
- ufw / fail2ban: system hygiene
- KeePassXC: credential isolation
- GPG: identity control
- MAT2: metadata stripping
- ProxyChains: controlled routing
- Tor: optional routing tool (not auto-enabled)

### Common Mistakes
- Logging into personal Google accounts
- Assuming Tor = safe
- Mixing investigation personas
DOC

# -------------------------
# Final status
# -------------------------
echo "[+] OPSEC pack installed successfully"
echo "[i] Verify with:"
echo "    sudo ufw status verbose"
echo "    sudo fail2ban-client status"
echo "    tor --version"
echo "    proxychains4 true"
echo "[i] Or run: bash /opt/everyonesintel/packs/opsec.sh --self-test"
echo "[i] Docs: /opt/everyonesintel/docs/OPSEC.md"
echo "[i] Note: torbrowser-launcher is optional and may not exist on Debian repos"
