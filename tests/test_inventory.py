import copy
import sys
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "ansible"))
import inventory  # noqa: E402

EXAMPLE = yaml.safe_load((ROOT / "config.example.yml").read_text())


@pytest.fixture
def cfg():
    return copy.deepcopy(EXAMPLE)


def problems(cfg):
    with pytest.raises(inventory.ConfigError) as err:
        inventory.validate(cfg)
    return str(err.value)


def test_example_is_valid(cfg):
    inventory.validate(cfg)


def test_one_host_entry_produces_guest_and_group(cfg):
    inv = inventory.build_inventory(cfg)
    dns = inv["_meta"]["hostvars"]["dns"]
    assert dns["fqdn"] == "dns.lab.example.com"
    assert dns["guest"]["cidr"] == "10.10.0.10/24"
    assert inv["role_dns"]["hosts"] == ["dns"]
    assert inv["guests"]["children"] == ["role_control", "role_dns"]


def test_dns_host_uses_upstream_and_others_use_dns_host(cfg):
    hostvars = inventory.build_inventory(cfg)["_meta"]["hostvars"]
    assert hostvars["dns"]["guest"]["nameservers"] == ["1.1.1.1", "9.9.9.9"]
    assert hostvars["control"]["guest"]["nameservers"] == ["10.10.0.10"]


def test_host_overrides_defaults(cfg):
    hostvars = inventory.build_inventory(cfg)["_meta"]["hostvars"]
    assert hostvars["control"]["guest"]["memory"] == 2048
    assert hostvars["dns"]["guest"]["memory"] == 1024


@pytest.mark.parametrize(
    ("path", "value", "expected"),
    [
        (("schema_version",), 2, "schema_version must be 1"),
        (("lab", "domain"), "lab.local", "belongs to mDNS"),
        (("lab", "domain"), "Not A Domain", "not a valid lowercase domain"),
        (("network", "subnet"), "10.10.0.5/24", "network.subnet"),
        (("network", "upstream_dns"), ["nope"], "not an IP address"),
        (("network", "upstream_dns"), "1.1.1.1", "must be a list"),
        (("proxmox", "ip"), None, "proxmox.ip is missing"),
        (("proxmox", "ip"), "10.10.0.1", "already used by network.gateway"),
        (("hosts",), {}, "at least one host"),
        (("hosts", "dns", "ip"), "10.0.0.150", "not a usable address"),
        (("hosts", "dns", "ip"), "10.10.0.255", "not a usable address"),
        (("hosts", "dns", "ip"), "10.10.0.5", "already used by hosts.control.ip"),
        (("hosts", "dns", "vmid"), 100, "already used by hosts.control"),
        (("hosts", "dns", "vmid"), 99, "100 or higher"),
        (("hosts", "dns", "memory"), "lots", "memory must be a whole number"),
        (("hosts", "dns", "roles"), ["web"], "exactly one host needs the dns role"),
        (("hosts", "dns", "roles"), ["dns", "Bad Role"], "not a usable role name"),
    ],
)
def test_bad_values_are_reported(cfg, path, value, expected):
    target = cfg
    for key in path[:-1]:
        target = target[key]
    target[path[-1]] = value
    assert expected in problems(cfg)


def test_all_problems_are_reported_together(cfg):
    cfg["hosts"]["dns"].update(ip="10.0.0.1", vmid=1)
    message = problems(cfg)
    assert "not a usable address" in message
    assert "100 or higher" in message


def test_empty_file():
    assert "empty" in problems(None)


def test_missing_file_explains_what_to_do(tmp_path):
    with pytest.raises(inventory.ConfigError, match="copy config.example.yml"):
        inventory.load(tmp_path / "config.yml")
