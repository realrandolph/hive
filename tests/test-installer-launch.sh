#!/usr/bin/env bash
# Simulate a file-manager launch without installing anything.
set -euo pipefail
installer="$(readlink -f "$1")"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
mkdir -p "$temp/bin"
cat > "$temp/bin/gnome-terminal" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$HIVE_TEST_ARGS"
MOCK
chmod +x "$temp/bin/gnome-terminal"
export HIVE_TEST_ARGS="$temp/args"
export PATH="$temp/bin:$PATH"
export DISPLAY=:99
unset HIVE_INSTALLER_TERMINAL
"$installer" </dev/null >"$temp/output" 2>&1
grep -Fxq -- '--title=Hive Installer' "$HIVE_TEST_ARGS"
grep -Fxq -- "$installer" "$HIVE_TEST_ARGS"
grep -Fq -- 'Press Enter to close this window.' "$HIVE_TEST_ARGS"
"$installer" --worker </dev/null >"$temp/output" 2>&1
grep -Fxq -- '--worker' "$HIVE_TEST_ARGS"
rm "$HIVE_TEST_ARGS"
"$installer" --check </dev/null >"$temp/output" 2>&1
test ! -e "$HIVE_TEST_ARGS"
grep -Fq 'Hive installer payload verified.' "$temp/output"
echo "Installer launch checks passed."
