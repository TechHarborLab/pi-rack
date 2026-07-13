#!/usr/bin/env bash
set -euo pipefail

# ── Config ────────────────────────────────────────────────────────
CTRL_ID=100
TMPL_ID=901
STORAGE="local-lvm"
CTRL_IP="10.0.0.150/24"
GATEWAY="10.0.0.1"

# ── Pretty output helpers ─────────────────────────────────────────
BOLD='\033[1m'; RED='\033[0;31m'; GRN='\033[0;32m'
YLW='\033[0;33m'; CYN='\033[0;36m'; RST='\033[0m'

STEP=0; TOTAL=4
step()  { STEP=$((STEP+1)); echo -e "\n${CYN}${BOLD}[${STEP}/${TOTAL}]${RST} ${BOLD}$1${RST}"; }
info()  { echo -e "  ${CYN}→${RST} $1"; }
ok()    { echo -e "  ${GRN}✔${RST} $1"; }
warn()  { echo -e "  ${YLW}⚠${RST} $1"; }
die()   { echo -e "  ${RED}✘ $1${RST}" >&2; exit 1; }

banner() {
cat <<'EOF'

████  ███      ████   ███   ███  █   █
█   █  █       █   █ █   █ █     █  █
████   █  ████ ████  █████ █     ███
█      █       █  █  █   █ █     █  █
█     ███      █   █ █   █  ███  █   █

      Proxmox Control Node Builder
EOF
echo -e "${CYN}This creates the control node used to manage all pi-rack containers.${RST}\n"
}

# ── Preflight ─────────────────────────────────────────────────────
banner

command -v pct >/dev/null || die "pct not found — is this a Proxmox host?"
[[ $EUID -eq 0 ]] || die "Run as root (pct/pveam need it)."

if pct status "$CTRL_ID" &>/dev/null; then
  die "VMID $CTRL_ID exists. Destroy it first or pick another ID."
fi

# ── Build ─────────────────────────────────────────────────────────
step "Cloning and starting CT from template with ID $TMPL_ID as CT ID $CTRL_ID"
pct clone "$TMPL_ID" "$CTRL_ID" --hostname control --full 0
pct set "$CTRL_ID" \
  --cores 2 --memory 2048 \
  --net0 name=eth0,bridge=vmbr0,ip="$CTRL_IP",gw="$GATEWAY" \
  --nameserver 1.1.1.1
pct start "$CTRL_ID"
ok "Control Node built and started"

# wait for network
info "Waiting for network to settle..."
until pct exec "$CTRL_ID" -- ping -c1 -W1 archive.ubuntu.com &>/dev/null; do
  sleep 2;
done
ok "Network is up"

# ── Terraform Install ─────────────────────────────────────────────────────────
# Terraform (HashiCorp apt repo)
step "Installing Terraform and Ansible"
pct exec "$CTRL_ID" -- bash -c '
  apt-get -qq update
  DEBIAN_FRONTEND=noninteractive apt-get -qq -y install gnupg software-properties-common curl git
  curl -fsSL https://apt.releases.hashicorp.com/gpg \
    | gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
  echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] \
    https://apt.releases.hashicorp.com $(lsb_release -cs) main" \
    > /etc/apt/sources.list.d/hashicorp.list
  apt-get -qq update
  DEBIAN_FRONTEND=noninteractive apt-get -qq -y install terraform ansible
'
ok "Terraform Installed"

# ── Generate SSH Keys ─────────────────────────────────────────────────────────
step "Generating SSH Keys"
# Two keypairs, two jobs
pct exec "$CTRL_ID" -- sudo -u ansible bash -c '
  ssh-keygen -t ed25519 -f ~/.ssh/pve.ed25519     -N "" -C "terraform@control" -q
'
ok "Keys generated"

# ── Install Keys ─────────────────────────────────────────────────────────
# Authorize the control node to SSH into this Proxmox host (bpg provider needs it)
step "Installing keys"
PVE_KEY=$(pct exec "$CTRL_ID" -- cat /home/ansible/.ssh/pve.ed25519.pub)
mkdir -p /root/.ssh && chmod 700 /root/.ssh
grep -qF "$PVE_KEY" /root/.ssh/authorized_keys 2>/dev/null \
  || echo "$PVE_KEY" >> /root/.ssh/authorized_keys
ok "Keys installed"

info "Control node ready.  Enter it with:  pct enter $CTRL_ID"

echo -e "\n${GRN}${BOLD}Done!${RST} Control Node Ready.  Enter it with:"
echo -e "  ${CYN}pct enter $CTRL_ID${RST}\n"
