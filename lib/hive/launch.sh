# POSIX shell quoting, including literal apostrophes in filenames.
hive_shell_quote() {
    local value="$1"
    printf "'%s'" "${value//\'/\'\\\'\'}"
}

# Xpra 3.x interpolates --start-child into its SSH bootstrap shell.
# Send the complex command as a script instead; Xpra only sees a simple path.
hive_write_launch_script() {
    local command="$1" dbus_file="$2" body
    printf '%s\n' '#!/bin/sh' 'rm -f -- "$0"'
    if [[ -n "$dbus_file" ]]; then
        body='printf %s "$DBUS_SESSION_BUS_ADDRESS" > '"$(hive_shell_quote "$dbus_file")"'; exec '"$command"
        printf 'exec dbus-run-session -- sh -c %s\n' "$(hive_shell_quote "$body")"
    else
        printf 'exec %s\n' "$command"
    fi
}
run_on_worker() {
    set +euo pipefail
    local WORKER="${1:-}"
    local TARGET="${2:-}"
    local FREE_DISP=""

    local LOG
    LOG=$(mktemp /tmp/run-on-worker.XXXXXX.log)
    trap 'rm -f "$LOG"' EXIT

    show_error() {
        local msg="$1"
        {
            echo "=== Error ==="
            echo "$msg"
            echo ""
            if [[ -n "${FREE_DISP:-}" && -n "${WORKER:-}" ]]; then
                echo "=== Remote Xpra Log (:${FREE_DISP}) ==="
                ssh -o ConnectTimeout=3 "$WORKER" "tail -n 30 /run/user/\$(id -u)/xpra/:${FREE_DISP}.log 2>&1" || true
            fi
        } >> "$LOG"

        if command -v zenity >/dev/null; then
            zenity --text-info \
                --title="Run on Worker Failed (${WORKER:-unknown})" \
                --width=750 --height=450 \
                --filename="$LOG"
        else
            notify-send -u critical "Run on Worker Failed" "$msg (see $LOG)"
        fi
        exit 1
    }

    if [[ -z "$WORKER" || -z "$TARGET" ]]; then
        show_error "Usage: hive run <worker> <target>"
    fi

    exec > >(tee -a "$LOG") 2>&1

    local CMD=""
    if [[ "$TARGET" == *.desktop && -f "$TARGET" ]]; then
        CMD=$(grep -m1 '^Exec=' "$TARGET" | sed 's/^Exec=//; s/ *%[fFuUdDnNickvm]//g')
    elif [[ -f "$TARGET" && ! -x "$TARGET" ]]; then
        local REMOTE_DIR="/tmp/xpra-files"
        local REMOTE_FILE="${REMOTE_DIR}/$(basename "$TARGET")"
        ssh "$WORKER" "mkdir -p '$REMOTE_DIR'" || show_error "SSH connection to $WORKER failed."
        scp -q "$TARGET" "${WORKER}:${REMOTE_FILE}" || show_error "Failed to copy $TARGET to $WORKER."
        local APP_CMD REMOTE_QUOTED
        REMOTE_QUOTED=$(hive_shell_quote "$REMOTE_FILE")
        APP_CMD=$(ssh "$WORKER" "
            MIME=\$(xdg-mime query filetype $REMOTE_QUOTED)
            DESK=\$(xdg-mime query default \"\$MIME\")
            for d in \"\$HOME/.local/share/applications\" /usr/share/applications; do
                if [ -f \"\$d/\$DESK\" ]; then
                    grep -m1 '^Exec=' \"\$d/\$DESK\" | sed 's/^Exec=//; s/ *%[fFuUdDnNickvm]//g'
                    break
                fi
            done
        ")
        if [[ -z "$APP_CMD" ]]; then
            show_error "No default application found on $WORKER for $REMOTE_FILE"
        fi
        CMD="$APP_CMD $REMOTE_QUOTED"
    else
        CMD="$TARGET"
    fi

    # --- Dynamic package discovery (local) & remote check ---
    local BIN
    BIN=$(awk '{print $1}' <<< "$CMD")
    local IS_FLATPAK=false
    local FLATPAK_ID=""

    if [[ "$CMD" == *"flatpak run"* ]]; then
        IS_FLATPAK=true
        FLATPAK_ID=$(sed -n 's/.*flatpak run [^ ]* *\([a-zA-Z0-9_.-]\+\.[a-zA-Z0-9_.-]\+\).*/\1/p' <<< "$CMD")
        [[ -z "$FLATPAK_ID" ]] && FLATPAK_ID=$(awk '{for(i=1;i<=NF;i++) if($i=="run") print $(i+1)}' <<< "$CMD")
    fi

    is_installed_remotely() {
        if $IS_FLATPAK && [[ -n "$FLATPAK_ID" ]]; then
            ssh "$WORKER" "flatpak info '$FLATPAK_ID' >/dev/null 2>&1"
        else
            ssh "$WORKER" "command -v '$BIN' >/dev/null 2>&1"
        fi
    }

    if ! is_installed_remotely; then
        if ! command -v zenity >/dev/null; then
            show_error "Command '$BIN' is not installed on $WORKER."
        fi

        local DETECTED_MGR="apt"
        local DETECTED_PKG="$BIN"
        local DETECTED_NOTE="Fallback to binary name"

        if $IS_FLATPAK && [[ -n "$FLATPAK_ID" ]]; then
            DETECTED_MGR="flatpak"
            DETECTED_PKG="$FLATPAK_ID"
            DETECTED_NOTE="Detected locally via Flatpak"
        else
            local LOCAL_PATH
            LOCAL_PATH=$(command -v "$BIN" 2>/dev/null || true)
            if [[ "$LOCAL_PATH" == /snap/bin/* ]]; then
                DETECTED_MGR="snap"
                DETECTED_PKG=$(basename "$LOCAL_PATH")
                DETECTED_NOTE="Detected locally via Snap"
            elif [[ -n "$LOCAL_PATH" ]]; then
                local REAL_PATH DPKG_PKG
                REAL_PATH=$(realpath "$LOCAL_PATH" 2>/dev/null || echo "$LOCAL_PATH")
                DPKG_PKG=$(dpkg -S "$REAL_PATH" 2>/dev/null | head -n1 | cut -d: -f1 || true)
                if [[ -n "$DPKG_PKG" ]]; then
                    DETECTED_MGR="apt"
                    DETECTED_PKG="$DPKG_PKG"
                    DETECTED_NOTE="Detected locally via dpkg/apt"
                fi
            fi
        fi

        local REMOTE_MGRS
        REMOTE_MGRS=$(ssh "$WORKER" 'for m in apt snap flatpak; do command -v "$m" >/dev/null 2>&1 && echo "$m"; done')

        local RADIOLIST=()
        local mgr
        for mgr in apt snap flatpak; do
            if grep -qx "$mgr" <<< "$REMOTE_MGRS"; then
                if [[ "$mgr" == "$DETECTED_MGR" ]]; then
                    RADIOLIST+=(TRUE "$mgr" "$DETECTED_PKG" "$DETECTED_NOTE")
                else
                    RADIOLIST+=(FALSE "$mgr" "$BIN" "Available on $WORKER")
                fi
            fi
        done

        if [[ ${#RADIOLIST[@]} -eq 0 ]]; then
            show_error "No supported package managers (apt, snap, flatpak) found on $WORKER."
        fi

        local CHOICE
        CHOICE=$(zenity --list --radiolist \
            --title="Not Installed on $WORKER" \
            --text="'$BIN' is not installed on $WORKER.\nChoose how to install it:" \
            --width=540 --height=280 \
            --column="Use" --column="Manager" --column="Package" --column="Source" \
            --ok-label="Install" --cancel-label="Cancel" \
            "${RADIOLIST[@]}") || exit 1

        [[ -z "$CHOICE" ]] && exit 1

        local PKG="$BIN"
        [[ "$CHOICE" == "$DETECTED_MGR" ]] && PKG="$DETECTED_PKG"

        if [[ "$CHOICE" == "flatpak" ]]; then
            (
                ssh "$WORKER" "flatpak install -y flathub '$PKG'" >> "$LOG" 2>&1
            ) | zenity --progress --pulsate --no-cancel --auto-close \
                --title="Installing $PKG" \
                --text="Installing '$PKG' via flatpak on $WORKER..."
        else
            local PASS REMOTE_INSTALL=""
            PASS=$(zenity --password --title="Sudo Password for $WORKER") || exit 1
            if [[ "$CHOICE" == "apt" ]]; then
                REMOTE_INSTALL="sudo -S -p '' sh -c 'apt update && DEBIAN_FRONTEND=noninteractive apt install -y \"$PKG\"'"
            elif [[ "$CHOICE" == "snap" ]]; then
                REMOTE_INSTALL="sudo -S -p '' snap install '$PKG'"
            fi

            (
                printf '%s\n' "$PASS" | ssh "$WORKER" "$REMOTE_INSTALL" >> "$LOG" 2>&1
            ) | zenity --progress --pulsate --no-cancel --auto-close \
                --title="Installing $PKG" \
                --text="Installing '$PKG' via $CHOICE on $WORKER..."
        fi

        if ! is_installed_remotely; then
            show_error "Failed to install '$PKG' via $CHOICE on $WORKER."
        fi
    fi

    FREE_DISP=$(ssh "$WORKER" 'for d in $(seq 100 199); do [ ! -e "/tmp/.X11-unix/X$d" ] && [ ! -e "/tmp/.X${d}-lock" ] && echo $d && break; done')
    FREE_DISP="${FREE_DISP:-100}"

    # 1. Resolve local application icon for taskbar & tray
    local ICON_NAME="" ICON_PATH=""
    if [[ "$TARGET" == *.desktop && -f "$TARGET" ]]; then
        ICON_NAME=$(grep -m1 '^Icon=' "$TARGET" | cut -d= -f2-)
    else
        local MATCH_DESK
        MATCH_DESK=$(grep -rlm1 "^Exec=.*\b${BIN}\b" "$HOME/.local/share/applications" /usr/share/applications 2>/dev/null | head -n1 || true)
        [[ -n "$MATCH_DESK" ]] && ICON_NAME=$(grep -m1 '^Icon=' "$MATCH_DESK" | cut -d= -f2-)
    fi
    if [[ -n "$ICON_NAME" ]]; then
        ICON_PATH=$(python3 "$HIVE_LIB_DIR/icons.py" "$ICON_NAME" 2>/dev/null
        )
    fi

    ssh "$WORKER" "command -v gtk3-nocsd >/dev/null" && CMD="gtk3-nocsd $CMD"
    ssh "$WORKER" "[ -e /dev/dxg ]" && CMD="env GALLIUM_DRIVER=d3d12 $CMD"

    # Transfer a small, private launch script via SSH. The script removes
    # itself once started, and the EXIT trap removes it on launch failure.
    local DBUS_FILE="" REMOTE_LAUNCH
    if ssh "$WORKER" "command -v dbus-run-session >/dev/null"; then
        DBUS_FILE="/tmp/hive-dbus-${FREE_DISP}"
    fi
    REMOTE_LAUNCH=$(ssh "$WORKER" 'mktemp /tmp/hive-launch.XXXXXXXXXX') || show_error "Could not create remote launcher."
    if [[ ! "$REMOTE_LAUNCH" =~ ^/tmp/hive-launch\.[A-Za-z0-9]{10}$ ]]; then
        show_error "Invalid remote launcher path: $REMOTE_LAUNCH"
    fi
    trap 'ssh -o ConnectTimeout=3 "$WORKER" "rm -f -- $REMOTE_LAUNCH" >/dev/null 2>&1; rm -f "$LOG"' EXIT
    if ! hive_write_launch_script "$CMD" "$DBUS_FILE" | ssh "$WORKER" "cat > $REMOTE_LAUNCH"; then
        show_error "Could not transfer remote launcher."
    fi
    # 2 & 3. Start local MPRIS media-key proxy + System Tray icon bridge
    local BRIDGE_PID=""
    python3 "$HIVE_LIB_DIR/media_bridge.py" "$WORKER" "$FREE_DISP" "$BIN" "${ICON_PATH:-application-x-executable}" >/dev/null 2>&1 &
    BRIDGE_PID=$!
    trap 'kill "$BRIDGE_PID" 2>/dev/null || true; ssh -o ConnectTimeout=3 "$WORKER" "rm -f -- $REMOTE_LAUNCH" >/dev/null 2>&1; rm -f "$LOG"' EXIT

    local XPRA_ARGS=(--ssh="ssh" --start-child="sh $REMOTE_LAUNCH" --exit-with-children --system-tray=yes)
    [[ -n "$ICON_PATH" ]] && XPRA_ARGS+=(--window-icon="$ICON_PATH")

    if ! xpra start "ssh://${WORKER}/${FREE_DISP}" "${XPRA_ARGS[@]}"; then
        grep -q "Xpra .* server version" "$LOG" || show_error "Xpra failed to launch '$CMD' on $WORKER (display :${FREE_DISP})."
    fi
}
