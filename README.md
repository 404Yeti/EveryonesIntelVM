# Everyone’s Intel VM
**Modular. Quiet. Mission-Focused.**

![Everyone’s Intel Banner](https://github.com/user-attachments/assets/5774df26-04c6-4d3a-9d0e-5258a3834257)

---

**Everyone’s Intel** is a modular security research virtual machine designed for people who want **control — not bloat**.

You install **only the tools you need**, when you need them — and remove them just as cleanly.

- No auto-running tools  
- No mystery services  
- No locked-in workflows  

This VM stays **thin, quiet, and adaptable**.

---

## Mission Profile

![Mission Profile](https://github.com/user-attachments/assets/014deba9-82dd-4aa2-b3a6-c6392fa5996d)

Everyone’s Intel is built for:

- **OSINT investigations**
- **OPSEC & privacy hygiene**
- **Malware analysis**
- **Digital forensics**
- **Training, labs, and research**

Whether you’re a **student, analyst, investigator, or hobbyist**, this VM adapts to your mission.

---

## Core Philosophy

> **Tools are loadouts — not baggage.**

- One clean base VM  
- Multiple **installable packs**  
- Safe removal without breaking the system  
- Shared dependencies handled automatically  

You decide the flavor.  
You decide when to switch.

---

## Modular Tool Packs

Each pack installs **only what belongs to that discipline**.

---

### OPSEC Pack  
*Privacy, system hygiene, and defensive posture*

- UFW (Firewall)
- Fail2Ban
- Tor *(installed, disabled by default)*
- ProxyChains
- Encryption tools (LUKS, gocryptfs)
- MAC address control
- System auditing utilities

---

### OSINT Pack  
*Collection and investigation tooling*

- theHarvester
- SpiderFoot
- Amass
- Sherlock / Maigret
- Holehe
- Supporting utilities and configurations

---

### Malware Analysis Pack  
*Static analysis and safe triage*

- `strings` / `hexdump`
- CAPA
- FLOSS
- oletools
- ClamAV
- File identification & hashing
- Safe triage helpers *(no auto-execution)*

---

### Digital Forensics Pack  
*Disk, memory, and network analysis*

- Volatility 3
- The Sleuth Kit
- Autopsy
- TestDisk
- Foremost
- Wireshark / tshark

---

## Switching Flavors (Recommended Workflow)

Best practice is to run **one primary pack at a time**.

**Example workflow:**
Uninstall OSINT pack
Install Malware pack
Run Cleanup
Continue work


- Only pack-owned tools are removed  
- Shared dependencies remain intact automatically  

This keeps the VM **fast, clean, and purpose-driven**.

---

## Getting Started

### Download the VM

Due to size constraints, the VM image is hosted externally.

**Download Everyone’s Intel VM (v1.0.0)**  
[Download Here](https://sourceforge.net/projects/everyones-intel/files/v1.0.0/)

SHA256 checksums are provided for integrity verification.
```0724FE62B31C4EC4333C8872DC3311AB28EFDAB0795183759B402E2818D8B37A```

---

### Import & Run

1. Import the `.ova` into **VirtualBox 7.x**
2. Boot the VM
3. Launch the installer:
   ```bash
   /opt/everyonesintel/install.sh
---
   
Default Credentials

These credentials are provided for training and initial access:

Username: everyonesintel

Password: everyone

---

System Requirements

Hypervisor: VirtualBox 7.x (tested)

RAM: 16 GB recommended

Disk: 20 GB minimum

Network: Internet required for pack installatio
