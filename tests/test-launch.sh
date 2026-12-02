#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source lib/hive/launch.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/dbus-run-session" <<'MOCK'
#!/bin/sh
export DBUS_SESSION_BUS_ADDRESS='unix:path=/tmp/test-bus'
[ "$1" = -- ] && shift
exec "$@"
MOCK
cat > "$tmp/bin/test-app" <<'MOCK'
#!/bin/sh
printf '%s' "$1" > "$HIVE_TEST_OUTPUT"
MOCK
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
export HIVE_TEST_OUTPUT="$tmp/output"
file="$tmp/a file's name.png"
for bus in "$tmp/dbus" ''; do
    script="$tmp/launch.sh"
    hive_write_launch_script "test-app $(hive_shell_quote "$file")" "$bus" "$tmp/pid" > "$script"
    sh -n "$script"
    sh "$script"
    test ! -e "$script"
    grep -Eq '^[0-9]+$' "$tmp/pid"
    test "$(cat "$HIVE_TEST_OUTPUT")" = "$file"
    if [[ -n "$bus" ]]; then
        test "$(cat "$bus")" = 'unix:path=/tmp/test-bus'
    fi
done
# Exercise the real supervisor's TERM handling with a real child process.
cat > "$tmp/bin/long-app" <<'MOCK'
#!/bin/sh
echo "$$" > "$HIVE_TEST_OUTPUT"
exec sleep 60
MOCK
chmod +x "$tmp/bin/long-app"
rm -f "$HIVE_TEST_OUTPUT"
hive_write_launch_script "long-app" "$tmp/dbus" "$tmp/pid" > "$tmp/launch.sh"
sh "$tmp/launch.sh" &
supervisor=$!
for _ in $(seq 1 100); do
    [[ -s "$HIVE_TEST_OUTPUT" ]] && break
    sleep 0.05
done
test -s "$HIVE_TEST_OUTPUT"
app_pid=$(cat "$HIVE_TEST_OUTPUT")
kill -TERM "$supervisor"
status=0
wait "$supervisor" || status=$?
test "$status" = 143
if kill -0 "$app_pid" 2>/dev/null; then
    echo 'Remote application survived supervisor termination' >&2
    kill -KILL "$app_pid" 2>/dev/null || true
    exit 1
fi
# Worker-side mount cleanup runs even without a second SSH command.
mkdir -p "$tmp/share-session/files"
touch "$tmp/share-session/files/neighbor"
cat > "$tmp/bin/mountpoint" <<'MOCK'
#!/bin/sh
test -d "$2"
MOCK
cat > "$tmp/bin/fusermount3" <<'MOCK'
#!/bin/sh
# Model an unmounted directory without touching the actual source file.
mv "$2/neighbor" "$HIVE_TEST_OUTPUT.neighbor"
MOCK
chmod +x "$tmp/bin/mountpoint" "$tmp/bin/fusermount3"
hive_write_launch_script "test-app $(hive_shell_quote "$file")" "" "$tmp/share-session/pid" "$tmp/share-session/files" > "$tmp/share-session/start.sh"
sh "$tmp/share-session/start.sh"
test ! -e "$tmp/share-session"
test -f "$HIVE_TEST_OUTPUT.neighbor"
echo 'Remote launch quoting and termination checks passed.'
