#!/usr/bin/env bash
# DESC: OSINT essentials: browser-first investigation + expected recon tools (Debian-safe, no prompts)
set -euo pipefail

# Resolve target user (so we don't accidentally install user tools to /root)
if [[ $EUID -eq 0 && -n "${SUDO_USER-}" && "${SUDO_USER}" != "root" ]]; then
  TARGET_USER="${SUDO_USER}"
  TARGET_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
else
  TARGET_USER="${USER}"
  TARGET_HOME="${HOME}"
fi

PACKAGES=(
  firefox-esr
  ca-certificates curl wget git jq unzip
  exiftool
  whois dnsutils
  nmap

  # Python tooling
  python3 python3-pip python3-venv python3-dev pipx

  # Go tooling (Amass)
  golang-go

  # Build deps (safe/common)
  build-essential
  libssl-dev libffi-dev
  zlib1g-dev

  # Key fix: use Debian's prebuilt lxml to avoid pip compiling it
  python3-lxml
  libxml2 libxslt1.1
)

# Optional APT packages (install if available)
OPTIONAL_PACKAGES=(
  brave-browser
  chromium
)

if [[ "${1:-}" == "--print-packages" ]]; then
  printf "%s\n" "${PACKAGES[*]}"
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive

echo "[+] Installing OSINT pack (Debian-safe)..."
sudo apt-get update
sudo apt-get install -y "${PACKAGES[@]}"

# Optional browsers (best-effort)
sudo apt-get install -y "${OPTIONAL_PACKAGES[@]}" 2>/dev/null || true

# Ensure user-local bin is always on PATH (now + future shells)
sudo -u "${TARGET_USER}" bash -lc 'grep -q "HOME/.local/bin" ~/.bashrc || echo "export PATH=\"\$HOME/.local/bin:\$PATH\"" >> ~/.bashrc'
export PATH="${TARGET_HOME}/.local/bin:$PATH"

# pipx setup (as target user)
sudo -u "${TARGET_USER}" bash -lc 'python3 -m pipx ensurepath >/dev/null 2>&1 || true'

echo "[+] Installing OSINT pipx tools (idempotent) as ${TARGET_USER}..."
sudo -u "${TARGET_USER}" bash -lc '
  set -e
  export PATH="$HOME/.local/bin:$PATH"
  pipx install sherlock-project >/dev/null 2>&1 || pipx upgrade sherlock-project >/dev/null 2>&1 || true
  pipx install maigret >/dev/null 2>&1 || pipx upgrade maigret >/dev/null 2>&1 || true
  pipx install holehe >/dev/null 2>&1 || pipx upgrade holehe >/dev/null 2>&1 || true
'

echo "[+] Installing Amass (Go) as ${TARGET_USER}..."
sudo -u "${TARGET_USER}" bash -lc '
  set -e
  mkdir -p "$HOME/.local/bin"
  export GOBIN="$HOME/.local/bin"
  export GOPATH="$HOME/go"
  export PATH="$GOBIN:$PATH"
  go install github.com/owasp-amass/amass/v4/...@latest >/dev/null 2>&1 || true
'

# ---------------------------
# theHarvester: uv (as requested)
# ---------------------------
echo "[+] Installing uv (system-wide)..."
if ! command -v uv >/dev/null 2>&1; then
  # Install uv into /usr/local/bin so it is available to all users
  sudo env UV_INSTALL_DIR=/usr/local/bin sh -c 'curl -LsSf https://astral.sh/uv/install.sh | sh'
fi

echo "[+] Installing theHarvester via uv..."
# Keep repo in /opt but make it writable by TARGET_USER so uv can create venv/cache safely
sudo mkdir -p /opt/theHarvester
sudo chown -R "${TARGET_USER}:${TARGET_USER}" /opt/theHarvester

if [[ ! -d /opt/theHarvester/.git ]]; then
  sudo -u "${TARGET_USER}" git clone https://github.com/laramies/theHarvester /opt/theHarvester
else
  sudo -u "${TARGET_USER}" git -C /opt/theHarvester pull --ff-only || true
fi

# Sync deps and run entrypoint via uv (creates .venv as needed)
sudo -u "${TARGET_USER}" bash -lc '
  set -e
  cd /opt/theHarvester
  uv sync
'

# Stable launcher (system-wide)
sudo tee /usr/local/bin/theHarvester >/dev/null <<'SH'
#!/usr/bin/env bash
set -euo pipefail
cd /opt/theHarvester
exec uv run theHarvester "$@"
SH
sudo chmod +x /usr/local/bin/theHarvester

# -------------------------
# SpiderFoot: GitHub + venv using system lxml
# -------------------------
echo "[+] Installing SpiderFoot (GitHub + venv using system lxml)..."
sudo mkdir -p /opt/spiderfoot

if [[ ! -d /opt/spiderfoot/.git ]]; then
  sudo git clone --depth 1 https://github.com/smicallef/spiderfoot.git /opt/spiderfoot
else
  sudo git -C /opt/spiderfoot pull --ff-only
fi

sudo rm -rf /opt/spiderfoot/.venv
sudo python3 -m venv --system-site-packages /opt/spiderfoot/.venv
sudo /opt/spiderfoot/.venv/bin/pip install -U pip wheel setuptools

# Install SpiderFoot requirements but skip lxml (Debian provides python3-lxml)
sudo /opt/spiderfoot/.venv/bin/python - <<'PY' \
| sudo /opt/spiderfoot/.venv/bin/pip install -r /dev/stdin
import pathlib
req_path = pathlib.Path("/opt/spiderfoot/requirements.txt")
lines = req_path.read_text().splitlines()
filtered = []
for line in lines:
    s = line.strip()
    if not s or s.startswith("#"):
        continue
    if s.lower().startswith("lxml"):
        continue
    filtered.append(s)
print("\n".join(filtered))
PY

sudo tee /usr/local/bin/spiderfoot >/dev/null <<'SH'
#!/usr/bin/env bash
exec /opt/spiderfoot/.venv/bin/python /opt/spiderfoot/sf.py "$@"
SH
sudo chmod +x /usr/local/bin/spiderfoot

sudo tee /usr/local/bin/spiderfoot-start >/dev/null <<'SH'
#!/usr/bin/env bash
exec /opt/spiderfoot/.venv/bin/python /opt/spiderfoot/sf.py -l 127.0.0.1:5001
SH
sudo chmod +x /usr/local/bin/spiderfoot-start

# -------------------------
# Firefox hardening policy
# -------------------------
echo "[+] Applying Firefox OSINT defaults..."
sudo mkdir -p /etc/firefox/policies
sudo tee /etc/firefox/policies/policies.json >/dev/null <<'JSON'
{
  "policies": {
    "DisableTelemetry": true,
    "DisableFirefoxStudies": true,
    "DisablePocket": true,
    "DNSOverHTTPS": { "Enabled": true },
    "Preferences": {
      "media.peerconnection.enabled": { "Value": false, "Status": "locked" },
      "privacy.trackingprotection.enabled": { "Value": true, "Status": "locked" }
    }
  }
}
JSON

# Set timezone to UTC (best-effort)
if command -v timedatectl >/dev/null 2>&1; then
  sudo timedatectl set-timezone UTC || true
fi

echo "[+] OSINT pack installed (Debian-safe)"
echo "[i] Commands available:"
echo "    - theHarvester ... (uv-based)"
echo "    - spiderfoot ... (CLI)"
echo "    - spiderfoot-start (Web UI: http://127.0.0.1:5001)"
echo "    - amass ..."
echo "    - sherlock / maigret / holehe ..."
