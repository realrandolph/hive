#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
tmp=$(mktemp -d)
trap 'if [[ -s "$tmp/bridge.pid" ]]; then kill "$(cat "$tmp/bridge.pid")" 2>/dev/null || true; fi; if [[ -s "$tmp/session" ]]; then rm -rf "$(cat "$tmp/session")"; fi; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
export HIVE_TEST_DIR="$tmp"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/ssh" <<'MOCK'
#!/bin/bash
cmd="${@: -1}"
case "$cmd" in
    "command -v 'xeyes'"*) exit 0 ;;
    'for d in '*) echo 101 ;;
    'command -v gtk3-nocsd'*) exit 1 ;;
    '[ -e /dev/dxg ]') exit 1 ;;
    'command -v dbus-run-session'*) exit 1 ;;
    'mktemp -d /tmp/hive-launch.'*) d=$(bash -c "$cmd"); echo "$d" > "$HIVE_TEST_DIR/session"; echo "$d" ;;
    'cat > /tmp/hive-launch.'*|'rm -rf -- /tmp/hive-launch.'*) exec bash -c "$cmd" ;;
    'pid=$(cat /tmp/hive-launch.'*) printf '%s\n' "$cmd" > "$HIVE_TEST_DIR/remote-stop"; exit 0 ;;
    'tail -n 30 '*) exit 0 ;;
    *) exit 1 ;;
esac
MOCK
cat > "$tmp/bin/xpra" <<'MOCK'
#!/bin/bash
printf '%s\n' "$@" > "$HIVE_TEST_DIR/xpra.args"
if [[ "$HIVE_TEST_MODE" == failure ]]; then
    exit 1
fi
echo 'Xpra GTK3 X11 server version 3.1.5'
if [[ "$HIVE_TEST_MODE" == interrupt ]]; then
    exec sleep 60
fi
sleep 1.5
MOCK
cat > "$tmp/bin/python3" <<'MOCK'
#!/bin/bash
if [[ "$1" == */media_bridge.py ]]; then
    echo "$$" > "$HIVE_TEST_DIR/bridge.pid"
    exec sleep 60
fi
exit 0
MOCK
cat > "$tmp/bin/zenity" <<'MOCK'
#!/bin/bash
for arg; do
    case "$arg" in
        --filename=*) cat "${arg#--filename=}" >&2 ;;
    esac
done
exit 0
MOCK
chmod +x "$tmp/bin/"*
export HOME="$tmp"
mkdir -p "$HOME/.local/share/applications"
export HIVE_TEST_MODE=failure
if timeout 15 bash "$root/hive.sh" run worker-test xeyes; then
    echo 'Failed launch unexpectedly succeeded' >&2
    exit 1
fi
test ! -e "$tmp/bridge.pid"
test -s "$tmp/session"
test ! -e "$(cat "$tmp/session")"
export HIVE_TEST_MODE=success
timeout 15 bash "$root/hive.sh" run worker-test xeyes
test -s "$tmp/bridge.pid"
grep -Fxq -- "--exit-with-client=yes" "$tmp/xpra.args"
grep -Fxq -- "--terminate-children=yes" "$tmp/xpra.args"
grep -Fxq -- "--tray=no" "$tmp/xpra.args"
grep -Fxq -- "--system-tray=yes" "$tmp/xpra.args"
if kill -0 "$(cat "$tmp/bridge.pid")" 2>/dev/null; then
    echo 'Bridge survived client exit' >&2
    exit 1
fi
test ! -e "$(cat "$tmp/session")"
# Simulate a terminal interrupt to the entire foreground process group.
rm -f "$tmp/bridge.pid" "$tmp/remote-stop"
export HIVE_TEST_MODE=interrupt
/usr/bin/python3 - "$root" "$tmp" <<'PY'
import os
import pathlib
import signal
import subprocess
import sys
import time

root, tmp = sys.argv[1:]
tmp = pathlib.Path(tmp)
with subprocess.Popen(["bash", root + "/hive.sh", "run", "worker-test", "xeyes"],
                      start_new_session=True, stdout=subprocess.DEVNULL,
                      stderr=subprocess.DEVNULL) as process:
    try:
        deadline = time.monotonic() + 10
        while not (tmp / "bridge.pid").exists():
            if process.poll() is not None or time.monotonic() > deadline:
                raise AssertionError("Bridge did not start")
            time.sleep(0.05)
        os.killpg(process.pid, signal.SIGINT)
        assert process.wait(timeout=15) in (130, -signal.SIGINT)
        deadline = time.monotonic() + 10
        while not (tmp / "remote-stop").exists() or pathlib.Path((tmp / "session").read_text().strip()).exists():
            if time.monotonic() > deadline:
                raise AssertionError("Remote stop or cleanup did not run")
            time.sleep(0.05)
        assert "xpra stop :101" in (tmp / "remote-stop").read_text()
    finally:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
PY
echo 'Launch lifecycle checks passed.'
