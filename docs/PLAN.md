# Pi-Rack plan

Drafted 2026-12-30. Status: milestone 0 built.

## What we're building

A free, MIT-licensed kit that turns one mini PC into a working home lab: a parts
list, one config file, one command, and docs. Affiliate links and possibly paid
extras come after it works.

**First release: Single Box.** Pi Cluster, Full Rack and the AI Add-on wait until
people are using it.

**Why someone would pick this.** The Proxmox community helper scripts (about 30k
GitHub stars) already install individual apps well. Pi-Rack describes the *whole
lab* in one file: hosts, DNS, TLS, remote access and backups that work together
and can be rebuilt from scratch. A feature that doesn't serve that is out of scope.

## Start over, keep the idea

| Existing piece | Decision | Reason |
|---|---|---|
| `config.yml` | Keep, trim | One declaration producing container, DNS record and inventory is the best idea here. |
| Control container | Keep, rewrite | Keeps tooling off the Proxmox host. |
| Terraform | Drop | `main.tf` is a stub. For about six guests on one host it adds state, an API token and a root SSH key. Ansible can create the guests too. |
| Golden template | Drop | Proxmox can inject an SSH key into a stock template, so there is no image to build or maintain. |
| `gen-inventory.py` | Rewrite | Good logic, but it looks for `config.yml` one folder above the repo. |

Problems the rewrite must not repeat:

- The scripts hardcode values that `config.yml` also defines, and they disagree
  (`10.0.0.150` against `10.10.0.0/24`).
- The Ansible key is created on the Proxmox host and never reaches the control
  container, where `ansible.cfg` expects it.
- The scripts stop if their container already exists, so they are not idempotent
  as the site promises.

## How it works

1. **Install Proxmox VE 9** on the box. By hand at first, from a prepared USB
   stick in milestone 3.
2. **Clone the GitHub repo on the host and run the bootstrap script.** It detects the network and storage, asks for
   what it can't detect, writes `config.yml`, and creates the control container.
3. **Ansible in the control container** creates every other guest and configures it.
4. **To change the lab,** edit `config.yml` and run it again.

Secrets (Tailscale key, DNS provider token) go in a separate git-ignored file.

### Proposed services

| Service | Job |
|---|---|
| AdGuard Home | Lab DNS plus ad blocking. Replaces CoreDNS, for something visible on day one. |
| Caddy | HTTPS for every service |
| Homepage | Dashboard |
| Uptime Kuma | Monitoring |
| Tailscale | Remote access |
| Docker host | Your own apps. A VM, not a container, for cleaner isolation. |

Backups use Proxmox's built-in job and need a second disk or a NAS. A backup on
the same disk doesn't count.

## Milestones

Each one ends with a test, not a date.

### 0. Clean up
- New repo layout, with the old scripts and Terraform removed.
- MIT licence and README.
- CI: shellcheck, ansible-lint, config validation and tests.

The website is out of scope here. Its terminal window is a mock-up, not a spec.

**Done when:** every CI check passes.

### 1. One container, end to end
Bootstrap, control container, and DNS only.

**Done when:** on a freshly wiped box, one command gives working lab DNS, and a
second run reports zero changes.

### 2. The whole lab
The other services, HTTPS, backups, and an uninstall command.

**Done when:** three wipe-and-rebuild runs in a row pass, and a deleted container
is restored from backup.

### 3. Hands-off install
A script that prepares a Proxmox USB stick using Proxmox's own automated installer.

**Done when:** the box goes from blank disk to dashboard with no keyboard attached
after boot. Record the real time and use it on the site.

### 4. Public release
- Full rebuild passes on a real mini PC, not only on the test laptop.
- Parts list containing only hardware the kit has run on, with dated prices.
- Step-by-step docs and troubleshooting, then one video.
- A tagged GitHub release. Installing means cloning that tag.
- One outside tester completes it using only the docs.
- Update the website to match what shipped (see below).
- Then email the waitlist and post to r/homelab.

### 5. Choose what's next
Use what people ask for to pick the next kit. The Pi Cluster needs its own
automation, because Proxmox doesn't officially support Raspberry Pi.

### 6. Hosted install command
Last, once the GitHub version is proven: serve the script from a subdomain of
`pi-rack.com`, always from a tagged release, with a published checksum.

## Testing

- **Daily work:** Proxmox inside a VM on the desktop, rolled back by snapshot.
- **Milestone checks:** the test box, with its Proxmox disk wiped each time.

### Test box

A spare laptop with two drives. One holds an existing system that must survive;
Proxmox goes on the other.

- **Pick the install disk by serial number,** never by a name like `sda`. This
  matters most in milestone 3, where nobody is there to confirm the disk.
- **Use wired Ethernet.** Proxmox's normal bridged network doesn't work over Wi-Fi.
- **Ignore the lid switch,** or closing the laptop suspends the lab.
- **Test the ZFS mirror path in a VM,** since Proxmox only gets one disk here.
- **Keep backups on another machine.**
- **A laptop proves the software, not the parts list.** Test on a real mini PC
  before milestone 4.

## Website updates, at release

The site is a concept page. Before announcing, bring these in line with the kit:

- Proxmox version (8.2 on the page; version 8 reached end of life in August 2026)
- The terminal mock-up: real steps, real setup time, and no `.local` address
- ZFS mirror shown as optional, since it needs two disks
- "Launch pricing" and "Most popular", unless they are true by then
- The bare `pi-rack.com` domain, which currently doesn't resolve

## Risks

- **Part prices.** Memory prices pushed a 16GB Pi 5 to $385 in November 2026, and
  mini PCs rose too. Specify requirements first and exact models second.
- **Upkeep.** Six services means six sets of upgrades. Pin versions and add
  services slowly.
- **The name.** Check Raspberry Pi's trademark rules before selling anything as
  "Pi-Rack", especially as the first kit contains no Pi.

## Open questions

1. Is the test box's wired port on the LAN, and which subnet should the lab use?
2. How many people are on the waitlist?
3. Where should backups go?
