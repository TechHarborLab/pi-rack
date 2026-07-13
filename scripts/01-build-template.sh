#!/usr/bin/env bash
set -euo pipefail

# ── Config ────────────────────────────────────────────────────────
TMPL_ID=901
STORAGE="local-lvm"
KEYFILE="$HOME/.ssh/ansible.ed25519"

# ── Pretty output helpers ─────────────────────────────────────────
BOLD='\033[1m'; RED='\033[0;31m'; GRN='\033[0;32m'
YLW='\033[0;33m'; CYN='\033[0;36m'; RST='\033[0m'

STEP=0; TOTAL=9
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

      Proxmox Template Builder
EOF
echo -e "${CYN}This creates the golden CT template all pi-rack containers clone from.${RST}\n"
}

# ── Preflight ─────────────────────────────────────────────────────
banner

command -v pct >/dev/null || die "pct not found — is this a Proxmox host?"
[[ $EUID -eq 0 ]] || die "Run as root (pct/pveam need it)."

if pct status "$TMPL_ID" &>/dev/null; then
  die "VMID $TMPL_ID already exists. Destroy it first or pick another ID."
fi

# ── Build ─────────────────────────────────────────────────────────
step "Refreshing template catalog"
pveam update >/dev/null
TMPL_FILE=$(pveam available --section system | awk '/ubuntu-24.04-standard/ {print $2}' | sort -V | tail -1)
[[ -n "$TMPL_FILE" ]] || die "Couldn't find an ubuntu-24.04-standard template in the catalog."
ok "Latest: $TMPL_FILE"

step "Downloading base image"
if pveam list local | grep -q "$TMPL_FILE"; then
  ok "Already downloaded — skipping"
else
  pveam download local "$TMPL_FILE"
  ok "Downloaded"
fi

step "Creating container $TMPL_ID"
pct create "$TMPL_ID" "local:vztmpl/$TMPL_FILE" \
  --hostname ubuntu-tmpl --cores 2 --memory 1024 --swap 512 \
  --rootfs "$STORAGE":4 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp \
  --unprivileged 1 --features nesting=1 --start 1 >/dev/null
ok "Container created and started"

info "Waiting for network..."
until pct exec "$TMPL_ID" -- ping -c1 -W1 archive.ubuntu.com &>/dev/null; do
  sleep 2
done
ok "Network is up"

step "Configuring locale"
pct exec "$TMPL_ID" -- bash -c "
  DEBIAN_FRONTEND=noninteractive apt-get -qq -y install locales &&
  locale-gen en_US.UTF-8 &&
  update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
"
ok "en_US.UTF-8 generated"

step "Updating base system"
pct exec "$TMPL_ID" -- bash -c "apt-get -qq update && DEBIAN_FRONTEND=noninteractive apt-get -qq -y dist-upgrade"
ok "System updated"

step "Installing baseline packages"
pct exec "$TMPL_ID" -- bash -c "DEBIAN_FRONTEND=noninteractive apt-get -qq -y install openssh-server sudo curl vim python3"
ok "Packages installed"

step "Creating ansible service account"
pct exec "$TMPL_ID" -- useradd -m -s /bin/bash -G sudo ansible
ok "User created"

if [[ -f "$KEYFILE" ]]; then
  warn "Reusing existing key: $KEYFILE"
else
  info "Generating SSH keypair"
  ssh-keygen -t ed25519 -f "$KEYFILE" -N "" -C "ansible@pi-rack" -q
  ok "Keypair generated: $KEYFILE"
fi

ANSIBLE_KEY=$(cat "${KEYFILE}.pub")
pct exec "$TMPL_ID" -- bash -c "
  mkdir -p /home/ansible/.ssh &&
  echo '$ANSIBLE_KEY' > /home/ansible/.ssh/authorized_keys &&
  chmod 700 /home/ansible/.ssh &&
  chmod 600 /home/ansible/.ssh/authorized_keys &&
  chown -R ansible:ansible /home/ansible/.ssh
"
ok "SSH key installed"

pct exec "$TMPL_ID" -- bash -c "echo 'ansible ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ansible && chmod 440 /etc/sudoers.d/ansible"
ok "Passwordless sudo configured"

step "Generalizing image"
pct exec "$TMPL_ID" -- bash -c "
  apt-get clean &&
  rm -f /etc/ssh/ssh_host_* &&
  truncate -s 0 /etc/machine-id &&
  rm -f /var/lib/dbus/machine-id &&
  ln -s /etc/machine-id /var/lib/dbus/machine-id &&
  rm -rf /tmp/* /var/tmp/*
"
pct exec "$TMPL_ID" -- bash -c 'cat > /etc/systemd/system/regen-ssh-keys.service <<EOF
[Unit]
Description=Regenerate SSH host keys
Before=ssh.service
ConditionFileNotEmpty=!/etc/ssh/ssh_host_ed25519_key

[Service]
Type=oneshot
ExecStart=/usr/bin/ssh-keygen -A
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q regen-ssh-keys.service'
ok "Image generalized, host-key regen unit installed"

step "Converting to template"
pct stop "$TMPL_ID"
pct template "$TMPL_ID"
ok "VMID $TMPL_ID is now a template"

echo -e "\n${GRN}${BOLD}Done!${RST} Clone with:"
echo -e "  ${CYN}pct clone $TMPL_ID <new-id> --hostname <name> --full 0${RST}\n"

