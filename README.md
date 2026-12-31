# Pi-Rack

Turn one mini PC running Proxmox into a complete home lab, described in a single
file and rebuilt with one command.

**Status: early development. It doesn't build a lab yet.** So far the repo has the
config format and the inventory built from it. Next is a script that sets up the
first containers. See the [plan](docs/PLAN.md).

## The idea

You describe the lab in `config.yml`:

```yaml
hosts:
  dns:
    vmid: 110
    ip: 10.10.0.10
    roles: [dns]
```

That one entry will become a Proxmox guest, a DNS record and a configured service.
To change the lab, edit the file and run it again.

## Layout

| Path | Purpose |
|---|---|
| `config.example.yml` | Example lab. Copy it to `config.yml`, which git ignores. |
| `ansible/inventory.py` | Validates the config and turns it into an Ansible inventory |
| `scripts/check.sh` | Runs every check, the same way CI does |
| `tests/` | Tests for the config rules |
| `docs/PLAN.md` | Milestones and decisions |

## Development

Needs Python 3.13 or newer.

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt
scripts/check.sh
```

## Licence

[MIT](LICENSE)
