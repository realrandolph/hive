"""MPRIS integration with a fallback tray for remote media applications."""
import os
import re
import shlex
import subprocess
import sys
import time
from hashlib import sha256


class RemoteSession:
    def __init__(self, worker, display, directory):
        if not re.fullmatch(r"worker-[A-Za-z0-9_.-]+", worker):
            raise ValueError("Invalid worker")
        if not re.fullmatch(r"[0-9]+", display):
            raise ValueError("Invalid display")
        if not re.fullmatch(r"/tmp/hive-launch\.[A-Za-z0-9]{10}", directory):
            raise ValueError("Invalid session directory")
        self.worker = worker
        self.display = display
        self.directory = directory
        # Check the unique launch's PID before touching its display or bus.
        self.guard = (
            f'pid=$(cat {directory}/pid 2>/dev/null) || exit 42; '
            'case "$pid" in ""|*[!0-9]*) exit 42;; esac; '
            'kill -0 "$pid" 2>/dev/null || exit 42; '
        )
        self.bus = (
            f'address=$(cat {directory}/bus 2>/dev/null) || exit 0; '
            '[ -n "$address" ] || exit 0; '
            'export DBUS_SESSION_BUS_ADDRESS="$address"; '
        )

    def remote(self, command):
        try:
            return subprocess.run(
                ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2",
                 self.worker, command],
                capture_output=True, text=True, timeout=4,
            )
        except (OSError, subprocess.TimeoutExpired):
            return subprocess.CompletedProcess([], 255, "", "SSH unavailable")

    def probe(self):
        result = self.remote(self.guard + self.bus + "playerctl -l 2>/dev/null || true")
        if result.returncode == 42:
            return False, []
        if result.returncode:
            return None, []
        return True, [line.strip() for line in result.stdout.splitlines() if line.strip()]

    def native_tray(self):
        # Xpra 3.1.5 exposes windows.<id>.tray in the server info.
        # A private Xpra session belongs to one Hive launch. If its server
        # reports a tray window, leave its presentation entirely to Xpra.
        result = self.remote(self.guard + f"xpra info :{self.display}")
        if result.returncode:
            return None
        return native_tray_from_info(result.stdout)

    def playerctl(self, player, *args):
        if not player:
            return subprocess.CompletedProcess([], 1, "", "")
        command = shlex.join(["playerctl", "--player", player, *args])
        return self.remote(self.guard + self.bus + command)

    def stop(self):
        result = self.remote(self.guard + f"xpra stop :{self.display}")
        # The app already ended; there is no session left for this bridge to stop.
        return result.returncode in (0, 42)


def native_tray_from_info(info):
    """True if native tray present; False if explicitly absent; None if unknown."""
    flags = re.findall(r"(?im)^\s*windows\.\d+\.tray\s*=\s*(true|false|1|0)\s*$", info)
    if not flags:
        return None
    return any(value.lower() in ("true", "1") for value in flags)


def fallback_tray_visible(player, native_tray):
    # Do not create duplicates if Xpra cannot report window information.
    return bool(player) and native_tray is False


def process_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def main():
    worker, disp, app_bin, icon_path, directory, client = sys.argv[1:7]
    session = RemoteSession(worker, disp, directory)
    client = int(client)
    parent = os.getppid()

    def connected():
        return os.getppid() == parent and parent != 1 and process_alive(client)

    # The client handshake happened, but the remote child may still be starting.
    # Never create a tray icon for a failed or not-yet-running launch.
    deadline = time.monotonic() + 12
    while connected() and time.monotonic() < deadline:
        alive, players = session.probe()
        if alive is True:
            break
        time.sleep(0.5)
    else:
        return

    import gi
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    gi.require_version("Gtk", "3.0")
    from gi.repository import Gtk, GLib
    GLib.set_prgname("hive-media-bridge")
    DBusGMainLoop(set_as_default=True)
    if not connected():
        return

    safe = sha256(f"{worker}:{directory}".encode()).hexdigest()[:20]
    bus = dbus.SessionBus()
    bus_name = None
    proxy = None
    player = None
    quitting = False
    misses = 0
    native_tray = None
    # Allow apps time to register their native tray before offering a fallback.
    next_tray_check = time.monotonic() + 5

    def request_quit(*_):
        nonlocal quitting
        quitting = True
        Gtk.main_quit()

    def pctl(*args):
        return session.playerctl(player, *args)

    class HiveMPRIS(dbus.service.Object):
        def __init__(self, name):
            super().__init__(name, "/org/mpris/MediaPlayer2")
            self.status = "Stopped"
            self.meta = dbus.Dictionary(
                {"mpris:trackid": dbus.ObjectPath("/org/mpris/MediaPlayer2/TrackList/NoTrack")},
                signature="sv")

        @dbus.service.method("org.mpris.MediaPlayer2")
        def Raise(self):
            pass

        @dbus.service.method("org.mpris.MediaPlayer2")
        def Quit(self):
            request_quit()

        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def PlayPause(self):
            pctl("play-pause")

        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Play(self):
            pctl("play")

        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Pause(self):
            pctl("pause")

        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Next(self):
            pctl("next")

        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Previous(self):
            pctl("previous")

        @dbus.service.method("org.mpris.MediaPlayer2.Player")
        def Stop(self):
            pctl("stop")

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
        def PropertiesChanged(self, iface, changed, invalidated):
            pass

    menu = Gtk.Menu()
    play_item = Gtk.MenuItem(label="Play / Pause")
    play_item.set_no_show_all(True)
    play_item.connect("activate", lambda _: pctl("play-pause"))
    menu.append(play_item)
    quit_item = Gtk.MenuItem(label=f"Quit {app_bin} ({worker})")
    quit_item.connect("activate", request_quit)
    menu.append(quit_item)
    menu.show_all()

    service_name = f"org.mpris.MediaPlayer2.hive_{safe}"

    def remove_proxy():
        nonlocal proxy, bus_name
        if proxy is not None:
            proxy.remove_from_connection()
            proxy = None
        if bus_name is not None:
            bus.release_name(service_name)
            bus_name = None

    def update_player(players):
        nonlocal player, proxy, bus_name
        player = player if player in players else (players[0] if players else None)
        if player is None:
            play_item.hide()
            remove_proxy()
            return
        play_item.show()
        if proxy is None:
            bus_name = dbus.service.BusName(service_name, bus)
            proxy = HiveMPRIS(bus_name)
        result = pctl("metadata", "--format", "{{status}}||{{title}}||{{artist}}||{{album}}")
        if result.returncode == 0 and "||" in result.stdout:
            status, title, artist, album = (result.stdout.strip().split("||", 3) + ["", "", "", ""])[:4]
            proxy.status = status if status in ("Playing", "Paused", "Stopped") else "Stopped"
            proxy.meta = dbus.Dictionary({
                "mpris:trackid": dbus.ObjectPath("/org/mpris/MediaPlayer2/Track/1"),
                "xesam:title": title, "xesam:artist": dbus.Array([artist], signature="s"),
                "xesam:album": album}, signature="sv")
            proxy.PropertiesChanged("org.mpris.MediaPlayer2.Player",
                                    {"PlaybackStatus": proxy.status, "Metadata": proxy.meta}, [])

    tray = None
    status_icon = None
    indicator_status = None
    for mod in ("AyatanaAppIndicator3", "AppIndicator3"):
        try:
            gi.require_version(mod, "0.1")
            ai = __import__(f"gi.repository.{mod}", fromlist=[mod])
            tray = ai.Indicator.new(f"hive-{safe}", icon_path, ai.IndicatorCategory.APPLICATION_STATUS)
            indicator_status = ai.IndicatorStatus
            tray.set_status(ai.IndicatorStatus.PASSIVE)
            tray.set_title(f"{app_bin} ({worker})")
            tray.set_menu(menu)
            break
        except Exception:
            tray = None
    if tray is None:
        status_icon = Gtk.StatusIcon()
        status_icon.set_visible(False)
        if os.path.isfile(icon_path):
            status_icon.set_from_file(icon_path)
        else:
            status_icon.set_from_icon_name(icon_path)
        status_icon.set_tooltip_text(f"{app_bin} on {worker}")
        status_icon.connect("popup-menu", lambda i, b, t: menu.popup(None, None, None, None, b, t))

    def refresh_tray():
        visible = fallback_tray_visible(player, native_tray)
        if tray is not None:
            tray.set_status(indicator_status.ACTIVE if visible else indicator_status.PASSIVE)
        if status_icon is not None:
            status_icon.set_visible(visible)

    def poll():
        nonlocal misses, native_tray, next_tray_check
        if not connected():
            Gtk.main_quit()
            return False
        alive, players = session.probe()
        if alive is False:
            Gtk.main_quit()
            return False
        if alive is None:
            misses += 1
            update_player([])
            native_tray = None
            refresh_tray()
            if misses >= 2:
                Gtk.main_quit()
                return False
        else:
            misses = 0
            update_player(players)
            if player is None:
                native_tray = None
            elif time.monotonic() >= next_tray_check:
                native_tray = session.native_tray()
                next_tray_check = time.monotonic() + 5
            refresh_tray()
        return True

    try:
        update_player(players)
        refresh_tray()
        GLib.timeout_add_seconds(2, poll)
        Gtk.main()
    finally:
        if tray is not None:
            tray.set_status(indicator_status.PASSIVE)
        if status_icon is not None:
            status_icon.set_visible(False)
        remove_proxy()
        if quitting and not session.stop():
            subprocess.Popen(["notify-send", "-u", "critical", "Hive",
                              f"Could not stop {app_bin} on {worker}. The media bridge was closed."])


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"Hive media bridge: {exc}", file=sys.stderr)
