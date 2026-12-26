#!/usr/bin/env python3
"""Mock of PipeWire's org.pipewire.Telephony D-Bus API for testing `phone`.

Run:   mock_telephony.py serve
Ctl:   mock_telephony.py ctl <Method> [args...]

Env:   MOCK_BUS_NAME  (default org.example.MockTelephony)
       MOCK_CALLS_IN  phone|root|both : which ObjectManager(s) report calls (default phone)
       MOCK_STEP_MS   dialing->alerting->active step (default 400)
"""
import os
import sys

import dbus
import dbus.service

BUS_NAME = os.environ.get("MOCK_BUS_NAME", "org.example.MockTelephony")
ROOT = "/" + BUS_NAME.replace(".", "/")
CALLS_IN = os.environ.get("MOCK_CALLS_IN", "phone")
STEP_MS = int(os.environ.get("MOCK_STEP_MS", "400"))

IF_AG = "org.pipewire.Telephony.AudioGateway1"
IF_TR = "org.pipewire.Telephony.AudioGatewayTransport1"
IF_CALL = "org.pipewire.Telephony.Call1"
IF_OM = "org.freedesktop.DBus.ObjectManager"
IF_PROPS = "org.freedesktop.DBus.Properties"
CTL = "org.example.MockControl"


class TelErr(dbus.DBusException):
    def __init__(self, short, msg=""):
        self._dbus_error_name = "org.pipewire.Telephony.Error." + short
        super().__init__(msg)


LOG = []
FAIL_NEXT = {}  # method -> error short name


def note(s):
    LOG.append(s)
    print("mock:", s, file=sys.stderr, flush=True)


def maybe_fail(method):
    if method in FAIL_NEXT:
        raise TelErr(FAIL_NEXT.pop(method), "mock-injected failure")


class PropObj(dbus.service.Object):
    WRITABLE = set()

    def __init__(self, bus, path):
        super().__init__(bus, path)
        self.path = path
        self.props = {}

    @dbus.service.method(IF_PROPS, in_signature="ss", out_signature="v")
    def Get(self, iface, name):
        return self.props[iface][name]

    @dbus.service.method(IF_PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface):
        return dbus.Dictionary(self.props.get(iface, {}), signature="sv")

    @dbus.service.method(IF_PROPS, in_signature="ssv")
    def Set(self, iface, name, value):
        if (iface, name) not in self.WRITABLE:
            raise dbus.DBusException("read-only", name="org.freedesktop.DBus.Error.PropertyReadOnly")
        self.set_prop(iface, name, value)

    @dbus.service.signal(IF_PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, iface, changed, invalidated):
        pass

    def set_prop(self, iface, name, value):
        self.props[iface][name] = value
        self.PropertiesChanged(iface, dbus.Dictionary({name: value}, signature="sv"),
                               dbus.Array([], signature="s"))

    def managed(self):
        return dbus.Dictionary({i: dbus.Dictionary(p, signature="sv") for i, p in self.props.items()},
                               signature="sa{sv}")


class OMObj(PropObj):
    def children(self):
        return []

    @dbus.service.method(IF_OM, out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self):
        return dbus.Dictionary({dbus.ObjectPath(o.path): o.managed() for o in self.children()},
                               signature="oa{sa{sv}}")

    @dbus.service.signal(IF_OM, signature="oa{sa{sv}}")
    def InterfacesAdded(self, path, ifaces):
        pass

    @dbus.service.signal(IF_OM, signature="oas")
    def InterfacesRemoved(self, path, ifaces):
        pass


class Call(PropObj):
    def __init__(self, bus, phone, path, number, name, state):
        super().__init__(bus, path)
        self.phone = phone
        self.props = {IF_CALL: {
            "LineIdentification": dbus.String(number), "IncomingLine": dbus.String(""),
            "Name": dbus.String(name), "Multiparty": dbus.Boolean(False),
            "State": dbus.String(state)}}

    @property
    def state(self):
        return str(self.props[IF_CALL]["State"])

    def set_state(self, st):
        note("state %s -> %s" % (self.path, st))
        self.set_prop(IF_CALL, "State", dbus.String(st))

    @dbus.service.method(IF_CALL)
    def Answer(self):
        note("Answer %s" % self.path)
        maybe_fail("Answer")
        if self.state != "incoming":
            raise TelErr("InvalidState", "call is %s" % self.state)
        self.set_state("active")

    @dbus.service.method(IF_CALL)
    def Hangup(self):
        note("Hangup %s" % self.path)
        maybe_fail("Hangup")
        self.phone.end_call(self)


class Phone(OMObj):
    WRITABLE = {(IF_AG, "SpeakerVolume"), (IF_AG, "MicrophoneVolume"), (IF_TR, "RejectSCO")}

    def __init__(self, bus, root, path, address):
        super().__init__(bus, path)
        self.root = root
        self.calls = []
        self.n = 0
        self.props = {
            IF_AG: {"Address": dbus.String(address), "SpeakerVolume": dbus.Byte(15),
                    "MicrophoneVolume": dbus.Byte(15)},
            IF_TR: {"Codec": dbus.Byte(0), "State": dbus.String("idle"),
                    "RejectSCO": dbus.Boolean(False)},
        }

    def children(self):
        return list(self.calls) if CALLS_IN in ("phone", "both") else []

    def add_call(self, number, name, state):
        if os.environ.get("MOCK_REUSE_IDS"):  # PipeWire: lowest free id
            used = {c.path for c in self.calls}
            i = 1
            while "%s/call%d" % (self.path, i) in used:
                i += 1
            path = "%s/call%d" % (self.path, i)
        else:
            path = "%s/call%d" % (self.path, self.n)
            self.n += 1
        c = Call(self.bus_, self, path, number, name, state)
        self.calls.append(c)
        note("call added %s %s %s" % (path, state, number))
        if CALLS_IN in ("phone", "both"):
            self.InterfacesAdded(path, c.managed())
        if CALLS_IN in ("root", "both"):
            self.root.InterfacesAdded(path, c.managed())
        return c

    def end_call(self, c, remove_after_ms=200):
        if c not in self.calls or c.state == "disconnected":
            return
        c.set_state("disconnected")
        GLib.timeout_add(remove_after_ms, lambda: self.remove_call(c) and False)

    def remove_call(self, c):
        if c not in self.calls:
            return False
        self.calls.remove(c)
        note("call removed %s" % c.path)
        if CALLS_IN in ("phone", "both"):
            self.InterfacesRemoved(c.path, [IF_CALL])
        if CALLS_IN in ("root", "both"):
            self.root.InterfacesRemoved(c.path, [IF_CALL])
        c.remove_from_connection()
        return False

    def live(self, *states):
        return [c for c in self.calls if c.state in states]

    @dbus.service.method(IF_AG, in_signature="s")
    def Dial(self, number):
        note("Dial %s" % number)
        maybe_fail("Dial")
        if not number or any(ch not in "+0123456789*#" for ch in number):
            raise TelErr("InvalidFormat", "bad number")
        for a in self.live("active"):
            a.set_state("held")

        def create():
            c = self.add_call(number, "", "dialing")
            GLib.timeout_add(STEP_MS, lambda: (c.state == "dialing" and c.set_state("alerting")) and False)
            GLib.timeout_add(2 * STEP_MS, lambda: (c.state == "alerting" and c.set_state("active")) and False)
            return False
        GLib.timeout_add(100, create)  # object appears after Dial returns

    @dbus.service.method(IF_AG, in_signature="s")
    def SendTones(self, tones):
        note("SendTones %s" % tones)
        maybe_fail("SendTones")
        if not self.live("active"):
            raise TelErr("InvalidState", "no active call")
        if any(ch not in "0123456789*#ABCD" for ch in tones):
            raise TelErr("InvalidFormat", "bad tones")

    @dbus.service.method(IF_AG)
    def HangupAll(self):
        note("HangupAll")
        maybe_fail("HangupAll")
        for c in list(self.calls):
            self.end_call(c)

    @dbus.service.method(IF_AG)
    def HoldAndAnswer(self):
        note("HoldAndAnswer")
        w = self.live("waiting", "incoming")
        if not w:
            raise TelErr("InvalidState", "nothing waiting")
        for a in self.live("active"):
            a.set_state("held")
        w[0].set_state("active")

    @dbus.service.method(IF_AG)
    def ReleaseAndAnswer(self):
        note("ReleaseAndAnswer")
        w = self.live("waiting")
        if not w:
            raise TelErr("InvalidState", "nothing waiting")
        for a in self.live("active"):
            self.end_call(a)
        w[0].set_state("active")

    @dbus.service.method(IF_AG)
    def SwapCalls(self):
        note("SwapCalls")

    @dbus.service.method(IF_AG)
    def ReleaseAndSwap(self):
        note("ReleaseAndSwap")

    @dbus.service.method(IF_AG)
    def CreateMultiparty(self):
        note("CreateMultiparty")
        raise TelErr("NotSupported")

    @dbus.service.method(IF_TR)
    def Activate(self):
        note("Activate")
        self.set_prop(IF_TR, "State", dbus.String("active"))


class Root(OMObj):
    def __init__(self, bus):
        super().__init__(bus, ROOT)
        self.bus_ = bus
        self.phones = []
        self.n = 0

    stall = 0.0

    @dbus.service.method(IF_OM, out_signature="a{oa{sa{sv}}}", async_callbacks=("ok", "err"))
    def GetManagedObjects(self, ok, err):
        def reply():
            ok(dbus.Dictionary({dbus.ObjectPath(o.path): o.managed() for o in self.children()},
                               signature="oa{sa{sv}}"))
            return False
        if self.stall:
            s, self.stall = self.stall, 0.0
            note("stalling GetManagedObjects for %.1fs" % s)
            GLib.timeout_add(int(s * 1000), reply)
        else:
            reply()

    @dbus.service.method(CTL, in_signature="d")
    def StallNext(self, seconds):
        self.stall = float(seconds)

    @dbus.service.method(CTL, in_signature="ss")
    def SetNumber(self, call, number):
        self.call(call).set_prop(IF_CALL, "LineIdentification", dbus.String(number))

    def children(self):
        out = list(self.phones)
        if CALLS_IN in ("root", "both"):
            for p in self.phones:
                out += p.calls
        return out

    def phone(self, path):
        if not path:
            if not self.phones:
                raise dbus.DBusException("no phone", name="org.example.Error")
            return self.phones[0]
        for p in self.phones:
            if p.path == path:
                return p
        raise dbus.DBusException("no such phone", name="org.example.Error")

    def call(self, path):
        for p in self.phones:
            for c in p.calls:
                if c.path == path or (not path and c.state != "disconnected"):
                    return c
        raise dbus.DBusException("no such call", name="org.example.Error")

    @dbus.service.method(CTL, in_signature="s", out_signature="s")
    def ConnectPhone(self, address):
        path = "%s/ag%d" % (ROOT, self.n + 1)  # real service used ag1
        self.n += 1
        p = Phone(self.bus_, self, path, address)
        p.bus_ = self.bus_
        self.phones.append(p)
        note("phone connected %s" % path)
        self.InterfacesAdded(path, p.managed())
        return path

    @dbus.service.method(CTL, in_signature="s")
    def DisconnectPhone(self, path):
        p = self.phone(path)
        for c in list(p.calls):
            p.remove_call(c)
        self.phones.remove(p)
        self.InterfacesRemoved(p.path, [IF_AG, IF_TR])
        p.remove_from_connection()
        note("phone disconnected %s" % p.path)

    @dbus.service.method(CTL, in_signature="sss", out_signature="s")
    def IncomingCall(self, phone, number, name):
        p = self.phone(phone)
        st = "waiting" if p.live("active", "held", "dialing", "alerting") else "incoming"
        return p.add_call(number, name, st).path

    @dbus.service.method(CTL, in_signature="ss", out_signature="s")
    def ReplaceCall(self, call, number):
        """Old call vanishes and a new ringing call appears, back to back (same
        main-loop iteration), so a client sees both in one rescan."""
        c = self.call(call)
        p = c.phone
        p.remove_call(c)
        st = "waiting" if p.live("active", "held", "dialing", "alerting") else "incoming"
        return p.add_call(number, "", st).path

    @dbus.service.method(CTL, in_signature="s")
    def RemoteAnswer(self, call):
        self.call(call).set_state("active")

    @dbus.service.method(CTL, in_signature="s")
    def RemoteHangup(self, call):
        c = self.call(call)
        note("remote hangup %s" % c.path)
        c.phone.end_call(c)

    @dbus.service.method(CTL, in_signature="ss")
    def SetCallState(self, call, state):
        self.call(call).set_state(state)

    @dbus.service.method(CTL, in_signature="ss")
    def FailNext(self, method, err):
        FAIL_NEXT[method] = err

    @dbus.service.method(CTL, out_signature="as")
    def GetLog(self):
        return dbus.Array(LOG, signature="s")

    @dbus.service.method(CTL)
    def ClearLog(self):
        del LOG[:]

    @dbus.service.method(CTL)
    def Quit(self):
        GLib.idle_add(loop.quit)


def serve():
    global GLib, loop
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib as _G
    GLib = _G
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    Root(bus)
    name = dbus.service.BusName(BUS_NAME, bus, do_not_queue=True)  # noqa: F841
    loop = GLib.MainLoop()
    note("serving %s at %s (calls in %s)" % (BUS_NAME, ROOT, CALLS_IN))
    loop.run()


def ctl(method, *args):
    bus = dbus.SessionBus()
    obj = bus.get_object(BUS_NAME, ROOT, introspect=False)
    res = obj.get_dbus_method(method, CTL)(*args)
    if isinstance(res, (list, dbus.Array)):
        for r in res:
            print(r)
    elif res is not None:
        print(res)


if __name__ == "__main__":
    if sys.argv[1:2] == ["serve"]:
        serve()
    elif sys.argv[1:2] == ["ctl"]:
        ctl(*sys.argv[2:])
    else:
        print(__doc__)
        sys.exit(2)
