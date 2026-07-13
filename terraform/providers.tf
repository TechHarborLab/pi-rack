terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox", version = "~> 0.66" }
  }
}

provider "proxmox" {
  # endpoint / api_token / insecure read from PROXMOX_VE_* env vars

  ssh {
    agent       = false
    username    = "root"
    private_key = file("/home/ansible/.ssh/pve.ed25519")
  }
}
