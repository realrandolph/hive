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
    grep -Eq '^[0-9]+
    test "$(cat "$HIVE_TEST_OUTPUT")" = "$file"
    if [[ -n "$bus" ]]; then
        test "$(cat "$bus")" = 'unix:path=/tmp/test-bus'
    fi
done
echo 'Remote launch quoting checks passed.'
 "$tmp/pid"
    test "$(cat "$HIVE_TEST_OUTPUT")" = "$file"
    if [[ -n "$bus" ]]; then
        test "$(cat "$bus")" = 'unix:path=/tmp/test-bus'
    fi
done
echo 'Remote launch quoting checks passed.'
