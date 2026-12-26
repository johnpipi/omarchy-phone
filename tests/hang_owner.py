import dbus, dbus.service, dbus.mainloop.glib, time
from gi.repository import GLib
dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
b=dbus.SessionBus(); n=dbus.service.BusName("org.example.Hang", b)
time.sleep(60)
