#!/usr/bin/env bash
set -euo pipefail

BIN_DIR="$HOME/.local/bin"
NEMO_ACTION_DIR="$HOME/.local/share/nemo/actions"
LOCAL_APPS_DIR="$HOME/.local/share/applications"

show_help() {
    cat << 'EOF'
hive - Manage remote GUI worker nodes over Xpra from Linux Mint

USAGE:
  hive install                          Set up Linux Mint host, install packages & symlinks
  hive add-worker <name> <ip> [user]    Register and provision a new remote worker node
  hive sync                             Sync worker actions to all Cinnamon menu/panel apps
  hive run <worker> <target>            Launch an app, file, or .desktop shortcut on a worker
  hive --help                           Show this help and worker setup instructions

COMPATIBILITY SYMLINKS (created by 'hive install'):
  run-on-worker <worker> <target>       Alias for 'hive run'
  sync-worker-actions                   Alias for 'hive sync'

--------------------------------------------------------------------------------
WORKER NODE SETUP (Run on each new Ubuntu/Debian or WSL2 worker first)
--------------------------------------------------------------------------------
1. Install and start the OpenSSH daemon:
     sudo apt update && sudo apt install -y openssh-server
     sudo systemctl enable --now ssh          # Standard Linux / systemd
     sudo service ssh start                   # WSL2 without systemd

2. Allow SSH through the firewall (if UFW is enabled):
     sudo ufw allow ssh

3. Verify sshd is listening on port 22:
     ss -tlnp | grep :22

4. Find the worker's IP address:
     hostname -I | awk '{print $1}'
     (Note: For WSL2 without mirrored networking, use the Windows host LAN IP
      and ensure port 22 is forwarded to WSL2.)

5. Back on Linux Mint, register the worker:
     hive add-worker <Name> <IP> [remote-user]

   You will be prompted for the remote user's SSH password (to copy your key)
   and sudo password (to install Xpra, gtk3-nocsd, Mesa, and apply patches).
EOF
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
        local APP_CMD
        APP_CMD=$(ssh "$WORKER" "
            MIME=\$(xdg-mime query filetype '$REMOTE_FILE')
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
        CMD="${APP_CMD} \"${REMOTE_FILE}\""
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
        ICON_PATH=$(python3 - "$ICON_NAME" 2>/dev/null << 'ICON_PY'
import os, sys
name = sys.argv[1]
if os.path.isfile(name):
    print(name); sys.exit(0)
try:
    import gi
    gi.require_version("Gtk", "3.0")
    from gi.repository import Gtk
    info = Gtk.IconTheme.get_default().lookup_icon(name, 128, 0)
    if info:
        print(info.get_filename())
except Exception:
    pass
ICON_PY
        )
    fi

    ssh "$WORKER" "command -v gtk3-nocsd >/dev/null" && CMD="gtk3-nocsd $CMD"
    ssh "$WORKER" "[ -e /dev/dxg ]" && CMD="env GALLIUM_DRIVER=d3d12 $CMD"

    # Wrap in dbus-run-session on the worker so MPRIS & AppIndicators have a bus
    if ssh "$WORKER" "command -v dbus-run-session >/dev/null"; then
        local DBUS_FILE="/tmp/hive-dbus-${FREE_DISP}"
        CMD="dbus-run-session -- sh -c 'printf %s "\$DBUS_SESSION_BUS_ADDRESS" > ${DBUS_FILE}; exec ${CMD}'"
    fi

    # 2 & 3. Start local MPRIS media-key proxy + System Tray icon bridge
    local BRIDGE_PID=""
    python3 - "$WORKER" "$FREE_DISP" "$BIN" "${ICON_PATH:-application-x-executable}" >/dev/null 2>&1 << 'BRIDGE_PY' &
import os, re, subprocess, sys
worker, disp, app_bin, icon_path = sys.argv[1:5]
dbus_file = f"/tmp/hive-dbus-{disp}"

def remote_pctl(*args):
    cmd = f"export DBUS_SESSION_BUS_ADDRESS=$(cat {dbus_file} 2>/dev/null); playerctl " + " ".join(args)
    return subprocess.run(["ssh", "-o", "ConnectTimeout=2", worker, cmd],
                          capture_output=True, text=True)

try:
    import gi, dbus, dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    gi.require_version("Gtk", "3.0")
    from gi.repository import Gtk, GLib
    DBusGMainLoop(set_as_default=True)

    # --- MPRIS Proxy for Media Keys & Cinnamon Sound Applet ---
    safe = re.sub(r"[^a-zA-Z0-9_]", "_", f"{app_bin}_{disp}")
    bus = dbus.SessionBus()
    bus_name = dbus.service.BusName(f"org.mpris.MediaPlayer2.hive_{safe}", bus)

    class HiveMPRIS(dbus.service.Object):
        def __init__(self):
            super().__init__(bus_name, "/org/mpris/MediaPlayer2")
            self.status = "Stopped"
            self.meta = dbus.Dictionary({"mpris:trackid": dbus.ObjectPath("/org/mpris/MediaPlayer2/TrackList/NoTrack")}, signature="sv")

        @dbus.service.method("org.mpris.MediaPlayer2")
        def Raise(self): pass
        @dbus.service.method("org.mpris.MediaPlayer2")
        def Quit(self): subprocess.Popen(["ssh", worker, f"xpra stop :{disp}"])

        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def PlayPause(self): remote_pctl("play-pause")
        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Play(self): remote_pctl("play")
        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Pause(self): remote_pctl("pause")
        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Next(self): remote_pctl("next")
        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Previous(self): remote_pctl("previous")
        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Stop(self): remote_pctl("stop")

        @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
        def Get(self, iface, prop):
            return self.GetAll(iface)[prop]

        @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
        def GetAll(self, iface):
            if iface == "org.mpris.MediaPlayer2":
                return {"CanQuit": True, "CanRaise": False, "HasTrackList": False,
                        "Identity": f"{app_bin.capitalize()} ({worker})", "DesktopEntry": app_bin}
            return {"PlaybackStatus": self.status, "Metadata": self.meta,
                    "CanGoNext": True, "CanGoPrevious": True, "CanPlay": True,
                    "CanPause": True, "CanControl": True}

        @dbus.service.signal("org.freedesktop.DBus.Properties", signature="sa{sv}as")
        def PropertiesChanged(self, iface, changed, invalidated): pass

    mpris = HiveMPRIS()

    def poll_mpris():
        r = remote_pctl("metadata", "--format", "'{{status}}||{{title}}||{{artist}}||{{album}}'")
        if r.returncode == 0 and "||" in r.stdout:
            st, title, artist, album = (r.stdout.strip().split("||") + ["", "", "", ""])[:4]
            mpris.status = st if st in ("Playing", "Paused", "Stopped") else "Stopped"
            mpris.meta = dbus.Dictionary({
                "mpris:trackid": dbus.ObjectPath("/org/mpris/MediaPlayer2/Track/1"),
                "xesam:title": title, "xesam:artist": dbus.Array([artist], signature="s"), "xesam:album": album
            }, signature="sv")
            mpris.PropertiesChanged("org.mpris.MediaPlayer2.Player",
                                    {"PlaybackStatus": mpris.status, "Metadata": mpris.meta}, [])
        return True

    GLib.timeout_add_seconds(3, poll_mpris)

    # --- Local System Tray Icon ---
    menu = Gtk.Menu()
    for label, cb in [("Play / Pause", lambda _: remote_pctl("play-pause")),
                      (f"Quit {app_bin} ({worker})", lambda _: subprocess.Popen(["ssh", worker, f"xpra stop :{disp}"]))]:
        item = Gtk.MenuItem(label=label)
        item.connect("activate", cb)
        menu.append(item)
    menu.show_all()

    tray = None
    for mod in ("AyatanaAppIndicator3", "AppIndicator3"):
        try:
            gi.require_version(mod, "0.1")
            ai = __import__(f"gi.repository.{mod}", fromlist=[mod])
            tray = ai.Indicator.new(f"hive-{safe}", icon_path, ai.IndicatorCategory.APPLICATION_STATUS)
            tray.set_status(ai.IndicatorStatus.ACTIVE)
            tray.set_menu(menu)
            break
        except Exception:
            pass
    if tray is None:
        si = Gtk.StatusIcon()
        si.set_from_file(icon_path) if os.path.isfile(icon_path) else si.set_from_icon_name(icon_path)
        si.set_tooltip_text(f"{app_bin} on {worker}")
        si.connect("popup-menu", lambda i, b, t: menu.popup(None, None, None, None, b, t))

    Gtk.main()
except Exception:
    pass
BRIDGE_PY
    BRIDGE_PID=$!
    trap 'kill "$BRIDGE_PID" 2>/dev/null || true; rm -f "$LOG"' EXIT

    local XPRA_ARGS=(--ssh="ssh" --start-child="$CMD" --exit-with-children --system-tray=yes)
    [[ -n "$ICON_PATH" ]] && XPRA_ARGS+=(--window-icon="$ICON_PATH")

    if ! xpra start "ssh://${WORKER}/${FREE_DISP}" "${XPRA_ARGS[@]}"; then
        grep -q "Xpra .* server version" "$LOG" || show_error "Xpra failed to launch '$CMD' on $WORKER (display :${FREE_DISP})."
    fi
}

sync_worker_actions() {
    python3 - << 'PY_EOF'
import re
import subprocess
from pathlib import Path

HOME = Path.home()
SSH_CONFIG = HOME / ".ssh" / "config"
NEMO_ACTIONS = HOME / ".local" / "share" / "nemo" / "actions"
LOCAL_APPS = HOME / ".local" / "share" / "applications"
HIVE_SCRIPT = HOME / ".local" / "bin" / "hive"

SOURCE_DIRS = [
    Path("/usr/share/applications"),
    Path("/var/lib/flatpak/exports/share/applications"),
    HOME / ".local/share/flatpak/exports/share/applications",
    LOCAL_APPS,
]


def get_workers():
    workers = {}
    if not SSH_CONFIG.exists():
        return workers

    for line in SSH_CONFIG.read_text(errors="replace").splitlines():
        m = re.match(r"^\s*Host\s+(worker-\S+)\s*$", line)
        if m:
            workers[m.group(1)] = m.group(1)

    if NEMO_ACTIONS.exists():
        for nf in NEMO_ACTIONS.glob("*.nemo_action"):
            content = nf.read_text(errors="replace")
            name_m = re.search(r"^Name=(.+)$", content, re.M)
            exec_m = re.search(r"(?:run-on-worker|hive\s+run)\s+(worker-\S+)", content)
            if name_m and exec_m and exec_m.group(1) in workers:
                workers[exec_m.group(1)] = name_m.group(1).strip()

    return workers


def sync_file(src: Path, dst: Path, workers: dict):
    source_path = dst if dst.exists() else src
    text = source_path.read_text(errors="replace")

    preamble = []
    sections = []
    for line in text.splitlines():
        if line.startswith("[") and line.endswith("]"):
            sections.append([line, []])
        elif sections:
            sections[-1][1].append(line)
        else:
            preamble.append(line)

    entry = next((s for s in sections if s[0] == "[Desktop Entry]"), None)
    if not entry:
        return False

    kv = {}
    for l in entry[1]:
        if "=" in l and not l.lstrip().startswith("#"):
            k, v = l.split("=", 1)
            kv[k.strip()] = v.strip()

    if kv.get("Type") != "Application":
        return False
    if kv.get("NoDisplay", "").lower() == "true" or kv.get("Hidden", "").lower() == "true":
        return False

    removed_ids = set(workers.keys())
    kept_sections = []
    for header, lines in sections:
        m = re.match(r"^\[Desktop Action (.+)\]$", header)
        if m and any(("run-on-worker" in l or "hive run" in l) for l in lines):
            removed_ids.add(m.group(1))
            continue
        kept_sections.append([header, lines])

    worker_ids = list(workers.keys())
    actions_idx = next((i for i, l in enumerate(entry[1]) if l.startswith("Actions=")), None)
    if actions_idx is not None:
        existing = [a for a in entry[1][actions_idx].split("=", 1)[1].split(";") if a and a not in removed_ids]
        entry[1][actions_idx] = "Actions=" + ";".join(existing + worker_ids) + ";"
    else:
        entry[1].append("Actions=" + ";".join(worker_ids) + ";")

    for alias, label in workers.items():
        kept_sections.append([
            f"[Desktop Action {alias}]",
            [
                f"Name=Run on {label}",
                f'Exec={HIVE_SCRIPT} run {alias} "{dst}"',
            ],
        ])

    out_lines = list(preamble)
    for header, lines in kept_sections:
        if out_lines and out_lines[-1] != "":
            out_lines.append("")
        out_lines.append(header)
        out_lines.extend(lines)

    if dst.is_symlink():
        dst.unlink()
    dst.write_text("\n".join(out_lines) + "\n")
    return True


def main():
    LOCAL_APPS.mkdir(parents=True, exist_ok=True)
    workers = get_workers()
    if not workers:
        print("No 'Host worker-*' entries found in ~/.ssh/config.")
        return

    seen = set()
    count = 0
    for d in SOURCE_DIRS:
        if not d.exists():
            continue
        for f in sorted(d.glob("*.desktop")):
            if f.name in seen:
                continue
            seen.add(f.name)
            if sync_file(f, LOCAL_APPS / f.name, workers):
                count += 1

    subprocess.run(["update-desktop-database", str(LOCAL_APPS)], check=False)
    print(f"Synced {len(workers)} worker action(s) across {count} applications.")


if __name__ == "__main__":
    main()
PY_EOF
}

install_host() {
    echo "==> Installing host dependencies (xpra, zenity, openssh-client, python3)..."
    sudo apt-get update
    sudo apt-get install -y xpra zenity openssh-client python3

    mkdir -p "$BIN_DIR" "$NEMO_ACTION_DIR" "$LOCAL_APPS_DIR"

    # Install hive itself into ~/.local/bin/hive
    local self_path
    self_path="$(readlink -f "$0")"
    if [[ "$self_path" != "$BIN_DIR/hive" ]]; then
        cp "$self_path" "$BIN_DIR/hive"
        chmod +x "$BIN_DIR/hive"
        echo "==> Installed hive to $BIN_DIR/hive"
    fi

    # Create backwards-compatibility symlinks
    ln -sf "$BIN_DIR/hive" "$BIN_DIR/run-on-worker"
    ln -sf "$BIN_DIR/hive" "$BIN_DIR/sync-worker-actions"
    echo "==> Linked run-on-worker and sync-worker-actions -> $BIN_DIR/hive"

    # Create Local (Mint) Nemo action if missing
    if [[ ! -f "$NEMO_ACTION_DIR/worker-local.nemo_action" ]]; then
        cat << 'LOCAL_NEMO' > "$NEMO_ACTION_DIR/worker-local.nemo_action"
[Nemo Action]
Name=Local (Mint)
Comment=Open locally on Linux Mint
Exec=xdg-open %F
Selection=s
Extensions=any;
Quote=double
LOCAL_NEMO
    fi

    # Widen Cinnamon's draggable border for easier resizing
    if command -v gsettings >/dev/null; then
        gsettings set org.cinnamon.muffin draggable-border-width 20 || true
    fi

    # Ensure ~/.local/bin is in PATH
    if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
        echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
        echo "==> Added $BIN_DIR to ~/.bashrc (restart terminal or run: source ~/.bashrc)"
    fi

    sync_worker_actions || true
    echo "==> Hive host installation complete."
}

add_worker() {
    local name="${1:-}"
    local ip="${2:-}"
    local remote_user="${3:-$USER}"

    if [[ -z "$name" || -z "$ip" ]]; then
        echo "Usage: hive add-worker <name> <ip> [remote-user]" >&2
        exit 1
    fi

    local host_alias="worker-${name,,}"

    mkdir -p "$HOME/.ssh"
    touch "$HOME/.ssh/config"
    if ! grep -q "^Host ${host_alias}$" "$HOME/.ssh/config"; then
        cat << SSH_EOF >> "$HOME/.ssh/config"

Host ${host_alias}
    HostName ${ip}
    User ${remote_user}
SSH_EOF
        echo "==> Added ${host_alias} to ~/.ssh/config"
    else
        echo "==> ${host_alias} already exists in ~/.ssh/config"
    fi

    echo "==> Copying SSH key to ${host_alias} (you will be prompted for the remote password)..."
    ssh-copy-id "${host_alias}"

    echo "==> Provisioning ${host_alias} (you will be prompted for the remote sudo password)..."
    ssh -t "${host_alias}" '
        if command -v add-apt-repository >/dev/null; then
            sudo add-apt-repository -y universe || true
        fi
        sudo apt-get update &&
        sudo apt-get install -y xpra gtk3-nocsd xdg-utils mesa-utils eog playerctl &&
        DESK=$(basename "$(ls /usr/share/applications/*eog*.desktop | head -n1)") &&
        xdg-mime default "$DESK" image/png image/jpeg image/webp image/gif image/bmp &&
        if [ -f /etc/X11/Xsession.d/20x11-common_process-args ]; then
            sudo sed -i "s/command -v/which/g" /etc/X11/Xsession.d/20x11-common_process-args
        fi
    '

    mkdir -p "$NEMO_ACTION_DIR"
    cat << NEMO_EOF > "${NEMO_ACTION_DIR}/${host_alias}.nemo_action"
[Nemo Action]
Name=${name}
Comment=Run on ${host_alias} (${ip})
Exec=${BIN_DIR}/hive run ${host_alias} %F
Selection=s
Extensions=any;
Quote=double
NEMO_EOF

    sync_worker_actions
    echo "==> Done. Drag '${name}' into your 'Run on Worker' submenu in Nemo's Action Layout Editor."
}

# BusyBox-style dispatch for compatibility symlinks
INVOKED_AS="$(basename "$0")"
case "$INVOKED_AS" in
    run-on-worker)
        run_on_worker "$@"
        exit $?
        ;;
    sync-worker-actions)
        sync_worker_actions "$@"
        exit $?
        ;;
esac

# Standard 'hive' subcommand dispatch
case "${1:-}" in
    install)
        install_host
        ;;
    add-worker)
        shift
        add_worker "$@"
        ;;
    sync)
        sync_worker_actions
        ;;
    run)
        shift
        run_on_worker "$@"
        ;;
    -h|--help|help|"")
        show_help
        ;;
    *)
        echo "Unknown command: $1" >&2
        echo "Run 'hive --help' for usage." >&2
        exit 1
        ;;
esac
