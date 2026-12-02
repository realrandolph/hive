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
