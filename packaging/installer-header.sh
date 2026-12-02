#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'HELP'
Hive Linux installer
  bash hive-linux.run          Install or upgrade the Linux Mint host
  bash hive-linux.run --worker Prepare a Debian/Ubuntu or WSL2 worker
  bash hive-linux.run --check  Verify the embedded files (no installation)
  bash hive-linux.run --help   Show this help

Run as your normal user. The installer requests sudo when needed.
An internet connection or configured APT mirror is required for dependencies.
HELP
}

main() {
    local mode=--host
    if (( $# > 1 )); then usage >&2; return 2; fi
    if (( $# )); then mode="$1"; fi
    case "$mode" in
        -h|--help) usage; return 0 ;;
        --host|--worker|--check) ;;
        *) usage >&2; return 2 ;;
    esac
    if [[ "$mode" != --check && "$EUID" -eq 0 ]]; then
        echo "Run the installer as your normal user, not with sudo." >&2
        return 1
    fi

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    base64 --decode | tar -xzf - -C "$work"
    # Restore original stdin for SSH/sudo prompts after extracting the payload.
    case "$mode" in
        --host) bash "$work/hive.sh" install <&3 ;;
        --worker) bash "$work/setup-worker.sh" <&3 ;;
        --check)
            for script in "$work/hive.sh" "$work/setup-worker.sh" "$work"/lib/hive/*.sh; do
                bash -n "$script"
            done
            bash "$work/hive.sh" --help >/dev/null
            echo "Hive installer payload verified."
            ;;
    esac
}
