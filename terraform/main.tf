locals {
  cfg   = yamldecode(file("${path.module}/../config.yml"))
  hosts = local.cfg.hosts
}

resource "proxmox_virtual_environment_container" "lab" {
  for_each = local.hosts
  # ...as sketched previously, keyed off each.value
}
