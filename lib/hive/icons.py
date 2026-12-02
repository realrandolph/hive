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
