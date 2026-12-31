#!/usr/bin/env bash
# Run every check. CI runs this same script.
# Setup: pip install -r requirements-dev.txt
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

export PI_RACK_CONFIG="$PWD/config.example.yml"

echo "== shellcheck"
find . -name '*.sh' -not -path './.*' -print0 | xargs -0 shellcheck

echo "== config"
ansible/inventory.py --check

echo "== tests"
pytest -q tests

echo "== ansible inventory"
(cd ansible && ansible-inventory --graph)

echo "== ansible-lint"
ansible-lint --offline
