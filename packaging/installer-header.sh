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

# File managers can execute scripts without providing a terminal.
# Relaunch in a real terminal before reading the embedded archive.
launch_terminal() {
    local self runner
    self="$(readlink -f "$0")"
    runner='
        export HIVE_INSTALLER_TERMINAL=1
        bash "$@"
        status=$?
        printf "\n"
        if (( status == 0 )); then
            printf "Hive installation completed successfully.\n"
        else
            printf "Hive installation failed (exit code %s). Review the output above.\n" "$status"
        fi
        printf "\nPress Enter to close this window."
        read -r _
        exit "$status"
    '
    if command -v gnome-terminal >/dev/null; then
        exec gnome-terminal --title="Hive Installer" -- bash -c "$runner" hive "$self" "$@"
    elif command -v x-terminal-emulator >/dev/null; then
        exec x-terminal-emulator -e bash -c "$runner" hive "$self" "$@"
    elif command -v xfce4-terminal >/dev/null; then
        exec xfce4-terminal --title="Hive Installer" --execute bash -c "$runner" hive "$self" "$@"
    elif command -v xterm >/dev/null; then
        exec xterm -T "Hive Installer" -e bash -c "$runner" hive "$self" "$@"
    fi
    local message="No terminal emulator found. Open a terminal and run: bash \"$self\""
    if command -v zenity >/dev/null; then
        zenity --error --title="Hive Installer" --text="$message" || true
    elif command -v notify-send >/dev/null; then
        notify-send -u critical "Hive Installer" "$message" || true
    fi
    printf '%s\n' "$message" >&2
    exit 1
}

# --help and --check remain usable in unattended builds.
case "${1:---host}" in
    --host|--worker)
        if [[ ! -t 0 && ! -t 1 && "${HIVE_INSTALLER_TERMINAL:-}" != 1 &&
              ( -n "${DISPLAY:-}" || -n "${WAYLAND_DISPLAY:-}" ) ]]; then
            launch_terminal "$@"
        fi
        ;;
esac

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

    if [[ "$mode" == --host ]]; then
        printf "Hive: installing or upgrading this Linux Mint computer...\n"
    elif [[ "$mode" == --worker ]]; then
        printf "Hive: preparing this computer as a worker...\n"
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
            test "$(bash "$work/hive.sh" --version)" = "$(cat "$work/VERSION")"
            test "$(bash "$work/hive.sh" -v)" = "$(cat "$work/VERSION")"
            echo "Hive installer payload verified."
            ;;
    esac
}
