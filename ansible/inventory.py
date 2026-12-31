#!/usr/bin/env python3
"""Ansible dynamic inventory, built from config.yml.

Ansible runs this itself, so there is no generated inventory file to go stale.

  ansible/inventory.py --check   validate the config and print a summary
  ansible/inventory.py --list    print the inventory as JSON (used by Ansible)

Set PI_RACK_CONFIG to read a different file.
"""
import ipaddress
import json
import os
import re
import sys
from pathlib import Path

import yaml

DEFAULT_CONFIG = Path(__file__).resolve().parent.parent / "config.yml"
SCHEMA_VERSION = 1
REQUIRED = {
    "lab": ["domain", "timezone"],
    "proxmox": ["node", "ip", "storage", "bridge"],
    "network": ["subnet", "gateway", "upstream_dns"],
    "defaults": ["cores", "memory", "disk"],
}
# Host names that would clash with groups or hosts in the inventory.
RESERVED = {"all", "ungrouped", "guests", "proxmox"}
LABEL = re.compile(r"[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")
ROLE = re.compile(r"[a-z][a-z0-9_]*")


class ConfigError(Exception):
    """The config can't be used. Holds one message per problem."""

    def __init__(self, problems):
        super().__init__("\n".join(problems))
        self.problems = problems


def is_positive_int(value):
    return isinstance(value, int) and not isinstance(value, bool) and value > 0


def validate(cfg):
    """Raise ConfigError listing every problem found."""
    if not isinstance(cfg, dict):
        raise ConfigError(["the file is empty or isn't a set of YAML keys"])

    problems = []
    if cfg.get("schema_version") != SCHEMA_VERSION:
        problems.append(f"schema_version must be {SCHEMA_VERSION}")
    for section, keys in REQUIRED.items():
        body = cfg.get(section)
        if not isinstance(body, dict):
            problems.append(f"{section}: section is missing")
            continue
        problems += [f"{section}.{k} is missing" for k in keys if body.get(k) is None]
    hosts = cfg.get("hosts")
    if not isinstance(hosts, dict) or not hosts:
        problems.append("hosts: at least one host is required")
    if problems:
        raise ConfigError(problems)  # the checks below need these to exist

    domain = str(cfg["lab"]["domain"])
    if not all(LABEL.fullmatch(part) for part in domain.split(".")):
        problems.append(f"lab.domain: {domain!r} is not a valid lowercase domain")
    if domain.split(".")[-1] == "local":
        problems.append("lab.domain: .local belongs to mDNS; try .internal")

    upstream = cfg["network"]["upstream_dns"]
    if not isinstance(upstream, list) or not upstream:
        problems.append("network.upstream_dns must be a list of addresses")
    else:
        for address in upstream:
            try:
                ipaddress.ip_address(str(address))
            except ValueError:
                problems.append(f"network.upstream_dns: {address!r} is not an IP address")

    try:
        subnet = ipaddress.IPv4Network(str(cfg["network"]["subnet"]))
    except ValueError as err:
        raise ConfigError(problems + [f"network.subnet: {err}"]) from err

    used_ips = {}

    def claim_ip(label, value):
        try:
            ip = ipaddress.IPv4Address(str(value))
        except ValueError:
            problems.append(f"{label}: {value!r} is not an IPv4 address")
            return
        if ip not in subnet or ip in (subnet.network_address, subnet.broadcast_address):
            problems.append(f"{label}: {ip} is not a usable address in {subnet}")
        if ip in used_ips:
            problems.append(f"{label}: {ip} is already used by {used_ips[ip]}")
        used_ips.setdefault(ip, label)

    claim_ip("network.gateway", cfg["network"]["gateway"])
    claim_ip("proxmox.ip", cfg["proxmox"]["ip"])

    used_vmids = {}
    role_hosts = {}
    for name, host in hosts.items():
        label = f"hosts.{name}"
        if not LABEL.fullmatch(str(name)) or name in RESERVED:
            problems.append(f"{label}: not a usable host name")
        if not isinstance(host, dict):
            problems.append(f"{label}: needs vmid, ip and roles")
            continue

        claim_ip(f"{label}.ip", host.get("ip"))

        vmid = host.get("vmid")
        if not is_positive_int(vmid) or vmid < 100:
            problems.append(f"{label}.vmid must be a whole number, 100 or higher")
        elif vmid in used_vmids:
            problems.append(f"{label}.vmid: {vmid} is already used by {used_vmids[vmid]}")
        else:
            used_vmids[vmid] = label

        for key in REQUIRED["defaults"]:
            if not is_positive_int(host.get(key, cfg["defaults"][key])):
                problems.append(f"{label}: {key} must be a whole number above 0")

        roles = host.get("roles")
        if not isinstance(roles, list) or not roles:
            problems.append(f"{label}.roles must be a list with at least one role")
            continue
        for role in roles:
            if not ROLE.fullmatch(str(role)):
                problems.append(f"{label}.roles: {role!r} is not a usable role name")
            else:
                role_hosts.setdefault(role, []).append(name)

    for role in ("control", "dns"):
        count = len(role_hosts.get(role, []))
        if count != 1:
            problems.append(f"exactly one host needs the {role} role; found {count}")

    if problems:
        raise ConfigError(problems)


def build_inventory(cfg):
    """Turn a valid config into Ansible's inventory structure."""
    hosts = cfg["hosts"]
    upstream = cfg["network"]["upstream_dns"]
    dns_ip = next(h["ip"] for h in hosts.values() if "dns" in h["roles"])
    prefix = ipaddress.IPv4Network(cfg["network"]["subnet"]).prefixlen

    hostvars = {"proxmox": {"ansible_host": cfg["proxmox"]["ip"]}}
    groups = {}
    for name, host in hosts.items():
        size = {k: host.get(k, cfg["defaults"][k]) for k in REQUIRED["defaults"]}
        hostvars[name] = {
            "ansible_host": host["ip"],  # an IP, so this works before DNS does
            "fqdn": f"{name}.{cfg['lab']['domain']}",
            "guest": {
                "vmid": host["vmid"],
                "cidr": f"{host['ip']}/{prefix}",
                "nameservers": upstream if "dns" in host["roles"] else [dns_ip],
                **size,
            },
        }
        if "control" in host["roles"]:
            hostvars[name]["ansible_connection"] = "local"
        for role in host["roles"]:
            # Prefixed so a "dns" host and the "dns" role don't clash.
            groups.setdefault(f"role_{role}", {"hosts": []})["hosts"].append(name)

    return {
        "_meta": {"hostvars": hostvars},
        "all": {
            "hosts": ["proxmox"],
            "children": ["guests"],
            "vars": {
                "lab": cfg["lab"],
                "network": cfg["network"],
                "proxmox_config": cfg["proxmox"],
            },
        },
        "guests": {"children": sorted(groups)},
        **groups,
    }


def load(path):
    try:
        cfg = yaml.safe_load(path.read_text())
    except FileNotFoundError:
        raise ConfigError(["file not found; copy config.example.yml to config.yml"]) from None
    except yaml.YAMLError as err:
        raise ConfigError([f"not valid YAML: {err}"]) from err
    validate(cfg)
    return cfg


def main(argv):
    path = Path(os.environ.get("PI_RACK_CONFIG", DEFAULT_CONFIG))
    if argv not in (["--check"], ["--list"]):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        cfg = load(path)
    except ConfigError as err:
        print(f"{path} has problems:", file=sys.stderr)
        for problem in err.problems:
            print(f"  - {problem}", file=sys.stderr)
        return 1

    if argv == ["--list"]:
        print(json.dumps(build_inventory(cfg), indent=2))
    else:
        print(f"{path} is valid: {len(cfg['hosts'])} hosts in {cfg['lab']['domain']}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
