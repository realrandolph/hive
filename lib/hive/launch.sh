# POSIX shell quoting, including literal apostrophes in filenames.
hive_shell_quote() {
    local value="$1"
    printf "'%s'" "${value//\'/\'\\\'\'}"
}

# Xpra 3.x interpolates --start-child into its SSH bootstrap shell.
# Send the complex command as a script instead; Xpra only sees a simple path.
hive_write_launch_script() {
    local command="$1" dbus_file="$2" body pid_file="${3:-}" share_mount="${4:-}"
    printf '%s\n' '#!/bin/sh' 'rm -f -- "$0"' 'umask 077'
    # Xpra terminates its tracked child, which is this supervisor. Run the
    # application and its private D-Bus daemon in a separate process group
    # so the supervisor can terminate both, including subprocesses.
    if [[ -n "$share_mount" ]]; then
        printf 'share_mount=%s\n' "$(hive_shell_quote "$share_mount")"
        cat <<'CLEANUP'
cleanup_share() {
    cd /
    if mountpoint -q "$share_mount"; then
        if command -v fusermount3 >/dev/null; then
            fusermount3 -uz "$share_mount" || return
        else
            fusermount -uz "$share_mount" || return
        fi
    fi
    rmdir "$share_mount" 2>/dev/null || :
    session_dir=${share_mount%/files}
    rm -f -- "$session_dir/pid" "$session_dir/bus"
    rmdir "$session_dir" 2>/dev/null || :
}
trap cleanup_share EXIT
mountpoint -q "$share_mount" && cd -- "$share_mount" || exit 1
CLEANUP
    fi
    cat <<'SUPERVISOR'
child=""
stop_child() {
    trap '' INT TERM HUP
    if [ -n "$child" ]; then
        /bin/kill -TERM -- "-$child" 2>/dev/null || /bin/kill -TERM "$child" 2>/dev/null || :
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            /bin/kill -0 -- "-$child" 2>/dev/null || break
            sleep 0.2
        done
        /bin/kill -KILL -- "-$child" 2>/dev/null || :
        wait "$child" 2>/dev/null || :
    fi
}
trap 'stop_child; exit 143' TERM
trap 'stop_child; exit 130' INT
trap 'stop_child; exit 129' HUP
SUPERVISOR
    if [[ -n "$pid_file" ]]; then
        printf 'printf "%%s\\n" "$$" > %s || exit 1\n' "$(hive_shell_quote "$pid_file")"
    fi
    if [[ -n "$dbus_file" ]]; then
        body='printf %s "$DBUS_SESSION_BUS_ADDRESS" > '"$(hive_shell_quote "$dbus_file")"'; exec '"$command"
        printf 'setsid dbus-run-session -- sh -c %s &\n' "$(hive_shell_quote "$body")"
    else
        printf 'setsid sh -c %s &\n' "$(hive_shell_quote "exec $command")"
    fi
    cat <<'SUPERVISOR'
child=$!
wait "$child"
status=$?
stop_child
exit "$status"
SUPERVISOR
}
run_on_worker() (
    set +euo pipefail
    local WORKER="${1:-}"
    local TARGET="${2:-}"
    local FREE_DISP=""

    local LOG BRIDGE_PID="" XPRA_PID="" REMOTE_SESSION="" SHARE_PID="" SHARE_MOUNT=""
    LOG=$(mktemp /tmp/run-on-worker.XXXXXX.log) || exit 1
    exec 3>&2

    # A subshell keeps the cleanup trap and its local variables alive together.
    cleanup_launch() {
        trap - EXIT
        trap '' INT TERM HUP
        # Stop the owned remote session before deleting its identity marker.
        # The PID marker prevents stopping unrelated sessions on reused displays.
        if [[ "$REMOTE_SESSION" =~ ^/tmp/hive-launch\.[A-Za-z0-9]{10}$ && "$FREE_DISP" =~ ^[0-9]+$ ]]; then
            if ! timeout --kill-after=2 8 ssh -o BatchMode=yes -o ConnectTimeout=3 "$WORKER" \
                "pid=\$(cat $REMOTE_SESSION/pid 2>/dev/null) || exit 0; case \"\$pid\" in ''|*[!0-9]*) exit 1;; esac; kill -0 \"\$pid\" 2>/dev/null || exit 0; xpra stop :$FREE_DISP || ! kill -0 \"\$pid\" 2>/dev/null" >/dev/null 2>&1; then
                printf 'Hive: could not confirm shutdown of %s display :%s.\n' "$WORKER" "$FREE_DISP" >&3
            fi
        fi
        if [[ -n "$BRIDGE_PID" ]]; then
            kill "$BRIDGE_PID" 2>/dev/null || true
            wait "$BRIDGE_PID" 2>/dev/null || true
        fi
        if [[ -n "$XPRA_PID" ]]; then
            kill "$XPRA_PID" 2>/dev/null || true
            wait "$XPRA_PID" 2>/dev/null || true
        fi
        if [[ -n "$SHARE_PID" ]]; then
            kill "$SHARE_PID" 2>/dev/null || true
            wait "$SHARE_PID" 2>/dev/null || true
        fi
        if [[ -n "$SHARE_MOUNT" ]]; then
            # Never recursively delete a mounted directory.
            timeout 5 ssh -o BatchMode=yes -o ConnectTimeout=3 "$WORKER" "if mountpoint -q $SHARE_MOUNT; then if command -v fusermount3 >/dev/null; then fusermount3 -uz $SHARE_MOUNT; else fusermount -uz $SHARE_MOUNT; fi; fi; ! mountpoint -q $SHARE_MOUNT" >/dev/null 2>&1 || {
                printf 'Hive: could not confirm directory unmount on %s.\n' "$WORKER" >&3
                rm -f "$LOG"
                return
            }
        fi
        if [[ "$REMOTE_SESSION" =~ ^/tmp/hive-launch\.[A-Za-z0-9]{10}$ ]]; then
            timeout 5 ssh -o BatchMode=yes -o ConnectTimeout=3 "$WORKER" "rm -f -- $REMOTE_SESSION/start.sh $REMOTE_SESSION/pid $REMOTE_SESSION/bus; rmdir $REMOTE_SESSION/files 2>/dev/null || :; rmdir $REMOTE_SESSION" >/dev/null 2>&1 || true
        fi
        rm -f "$LOG"
    }
    trap cleanup_launch EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP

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

    # Each launch owns a private directory, avoiding stale bus addresses when
    # a display number is reused. Existing workers need no new installation.
    REMOTE_SESSION=$(ssh "$WORKER" 'mktemp -d /tmp/hive-launch.XXXXXXXXXX') || show_error "Could not create remote launcher."
    if [[ ! "$REMOTE_SESSION" =~ ^/tmp/hive-launch\.[A-Za-z0-9]{10}$ ]]; then
        show_error "Invalid remote launcher directory: $REMOTE_SESSION"
    fi
    local CMD=""
    if [[ "$TARGET" == *.desktop && -f "$TARGET" ]]; then
        CMD=$(grep -m1 '^Exec=' "$TARGET" | sed 's/^Exec=//; s/ *%[fFuUdDnNickvm]//g')
    elif [[ -f "$TARGET" && ! -x "$TARGET" ]]; then
        # Mount only the selected file's containing directory on the worker.
        # The SFTP transport uses the existing outbound SSH connection.
        local SOURCE_DIR REMOTE_FILE
        SOURCE_DIR=$(cd -- "$(dirname -- "$TARGET")" && pwd -P) || show_error "Could not resolve the source directory."
        SHARE_MOUNT="$REMOTE_SESSION/files"
        REMOTE_FILE="$SHARE_MOUNT/$(basename -- "$TARGET")"
        command -v rclone >/dev/null || show_error "Install the latest Hive host release (rclone is required for directory sharing)."
        if ! ssh "$WORKER" 'command -v sshfs >/dev/null && test -c /dev/fuse && command -v mountpoint >/dev/null && (command -v fusermount3 >/dev/null || command -v fusermount >/dev/null)'; then
            show_error "Directory sharing requires SSHFS and FUSE on $WORKER. Run sudo apt install -y sshfs on that worker."
        fi
        python3 "$HIVE_LIB_DIR/file_share.py" "$WORKER" "$SOURCE_DIR" "$SHARE_MOUNT" &
        SHARE_PID=$!
        local ready=false share_deadline=$((SECONDS + 25))
        while kill -0 "$SHARE_PID" 2>/dev/null && (( SECONDS < share_deadline )); do
            if timeout 3 ssh -o BatchMode=yes -o ConnectTimeout=2 "$WORKER" "mountpoint -q $SHARE_MOUNT && test -r $(hive_shell_quote "$REMOTE_FILE")"; then
                ready=true
                break
            fi
            sleep 0.2
        done
        $ready || show_error "Could not mount the source directory on $WORKER or read the selected file."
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

    local DBUS_FILE="" REMOTE_LAUNCH
    REMOTE_LAUNCH="$REMOTE_SESSION/start.sh"
    if ssh "$WORKER" "command -v dbus-run-session >/dev/null"; then
        DBUS_FILE="$REMOTE_SESSION/bus"
    fi
    if ! (set -o pipefail; hive_write_launch_script "$CMD" "$DBUS_FILE" "$REMOTE_SESSION/pid" "$SHARE_MOUNT" | ssh "$WORKER" "cat > $REMOTE_LAUNCH"); then
        show_error "Could not transfer remote launcher."
    fi

    local XPRA_ARGS=(--ssh="ssh" --start-child="sh $REMOTE_LAUNCH" --exit-with-children --exit-with-client=yes --terminate-children=yes --tray=no --system-tray=yes)
    [[ -n "$ICON_PATH" ]] && XPRA_ARGS+=(--window-icon="$ICON_PATH")

    # Wait for a real client/server handshake, not just an Xpra client process.
    xpra start "ssh://$WORKER/$FREE_DISP" "${XPRA_ARGS[@]}" &
    XPRA_PID=$!
    local deadline=$((SECONDS + 60))
    while kill -0 "$XPRA_PID" 2>/dev/null; do
        if grep -q 'Xpra .* server version' "$LOG"; then
            break
        fi
        if (( SECONDS >= deadline )); then
            kill "$XPRA_PID" 2>/dev/null || true
            show_error "Xpra did not connect within 60 seconds."
        fi
        sleep 0.2
    done
    if kill -0 "$XPRA_PID" 2>/dev/null && grep -q 'Xpra .* server version' "$LOG"; then
        python3 "$HIVE_LIB_DIR/media_bridge.py" "$WORKER" "$FREE_DISP" "$BIN" "${ICON_PATH:-application-x-executable}" "$REMOTE_SESSION" "$XPRA_PID" >/dev/null 2>&1 &
        BRIDGE_PID=$!
    fi
    local status
    wait "$XPRA_PID"
    status=$?
    XPRA_PID=""
    if [[ -n "$BRIDGE_PID" ]]; then
        kill "$BRIDGE_PID" 2>/dev/null || true
        wait "$BRIDGE_PID" 2>/dev/null || true
        BRIDGE_PID=""
    fi
    if ! grep -q 'Xpra .* server version' "$LOG"; then
        show_error "Xpra failed to launch '$CMD' on $WORKER (display :$FREE_DISP)."
    fi
    return "$status"
)
