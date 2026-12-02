#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/dist/hive-linux.run"
if (( $# )); then out="$1"; fi
mkdir -p "$(dirname "$out")"
tmp="$(mktemp "$(dirname "$out")/.hive-build.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
cat "$root/packaging/installer-header.sh" > "$tmp"
printf '%s\n' '' "main \"\$@\" 3<&0 <<'HIVE_PAYLOAD'" >> "$tmp"
(
    cd "$root"
    tar -czf - hive.sh setup-worker.sh VERSION README.md LICENSE lib/hive/*.sh lib/hive/*.py lib/hive/sigstore-requirements.txt
) | base64 >> "$tmp"
printf 'HIVE_PAYLOAD\n' >> "$tmp"
chmod 755 "$tmp"
mv -f "$tmp" "$out"
archive="$(dirname "$out")/$(basename "$out" .run).tar.gz"
tar -czf "$archive" -C "$(dirname "$out")" "$(basename "$out")"
printf 'Built %s and %s\n' "$out" "$archive"
