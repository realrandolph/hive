#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
for script in hive.sh setup-worker.sh lib/hive/*.sh tests/check.sh; do
    bash -n "$script"
done
python3 - <<'PY'
import ast
from pathlib import Path
for path in Path("lib/hive").glob("*.py"):
    ast.parse(path.read_text(), filename=str(path))
PY
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
export XDG_CONFIG_HOME="$tmp/.config"
export XDG_DATA_HOME="$tmp/.local/share"
test "$(bash hive.sh --version)" = "$(cat VERSION)"
test "$(bash hive.sh -v)" = "$(cat VERSION)"
bash hive.sh --help >"$tmp/help"
grep -Fq 'hive add-worker' "$tmp/help"
grep -Fq 'https://github.com/realrandolph/hive/releases/latest' "$tmp/help"
grep -Fq 'bash hive-linux.run' "$tmp/help"
grep -Fq 'tar -xzf hive-linux.tar.gz && bash hive-linux.run --worker' "$tmp/help"
grep -Fq 'hive run worker-office xeyes' "$tmp/help"
grep -Fq 'Run on...' "$tmp/help"
grep -Fq 'Existing workers are kept' "$tmp/help"
if bash hive.sh invalid-command >"$tmp/error" 2>&1; then
    echo "Unknown command unexpectedly succeeded" >&2
    exit 1
fi
grep -q 'Unknown command' "$tmp/error"
bash hive.sh sync | grep -q "No 'Host worker-"
# Simulate the installed layout without installing packages or changing real user settings.
mkdir -p "$tmp/.local/bin" "$tmp/.local/lib/hive"
cp hive.sh "$tmp/.local/bin/hive"
chmod +x "$tmp/.local/bin/hive"
cp lib/hive/*.sh lib/hive/*.py lib/hive/sigstore-requirements.txt VERSION "$tmp/.local/lib/hive/"
test "$("$tmp/.local/bin/hive" --version)" = "$(cat VERSION)"
test "$("$tmp/.local/bin/hive" -v)" = "$(cat VERSION)"
ln -s hive "$tmp/.local/bin/sync-worker-actions"
"$tmp/.local/bin/hive" --help | grep -q 'hive add-worker'
"$tmp/.local/bin/sync-worker-actions" | grep -q "No 'Host worker-"
python3 tests/test_nemo.py
bash tests/test-launch.sh
python3 tests/test_media_bridge.py
python3 tests/test_file_share.py
python3 tests/test_update.py
bash tests/test-launch-lifecycle.sh
echo "Hive checks passed."
