#!/usr/bin/env python3
"""End-to-end tests for the biomonitoring system.

Starts the Blood binaries built in ./build (see README.md):

  * mock_e2e          server + mock module + probe: runtime attach/detach, control
                        commands, topic stream, simulated skin-contact loss, multiple
                        clients, no data after disconnect
  * tgam_pty          server + biomon-tgam reading TGAM1 frames from a pseudo terminal
                        in direct mode (--rf off, 57600 8N1)
  * tgam_dongle       server + biomon-tgam with an emulated RF-USB dongle
                        over a pseudo terminal (115200 8N1): dongle standby rows 0xD4,
                        RF auto-connect 0xC2, RF connect by id 0xC0, disconnect 0xC1,
                        headset connected/not found/denied/disconnected rows 0xD0..0xD3,
                        and --rf on
  * lua_client        the LÖVE client's Lua protocol layer against server + mock
  * love_smoke        opens the LÖVE UI, waits for data and saves a screenshot

Usage:
  python3 tests/integration_test.py [--no-build] [--skip-love] [TEST...]
"""
import argparse
import os
import pty
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import tty

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(REPO, "build")
SERVER_BIN = os.path.join(BUILD, "biomon-server")
TGAM_BIN = os.path.join(BUILD, "biomon-tgam")
MOCK_BIN = os.path.join(BUILD, "biomon-mock-module")
PROBE_BIN = os.path.join(BUILD, "biomon-probe")
BLOOD = shutil.which("blood") or os.path.expanduser("~/.blood/bin/blood")

processes = []
tempdir = tempfile.mkdtemp(prefix="biomon-test-")

PASS = 0
FAIL = 0
FAILURES = []


def check(cond, label, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"  ok   {label}")
    else:
        FAIL += 1
        FAILURES.append(f"{label}{(' (' + str(detail) + ')') if detail else ''}")
        print(f"  FAIL {label}{(' (' + str(detail) + ')') if detail else ''}")
    return bool(cond)


def eq(got, want, label):
    return check(got == want, label, f"got {got!r}, want {want!r}")


def contains(haystack, needle, label):
    return check(needle in haystack, label, f"missing {needle!r} in {haystack[:300]!r}")


def stop_all():
    for p in processes:
        try:
            p.send_signal(signal.SIGTERM)
        except Exception:
            pass
    for p in processes:
        try:
            p.wait(timeout=2)
        except Exception:
            try:
                p.kill()
            except Exception:
                pass
    processes.clear()
    # let listening sockets go away
    time.sleep(0.2)


def start(name, argv, log_name=None):
    log_path = os.path.join(tempdir, log_name or (name + ".log"))
    log = open(log_path, "w")
    p = subprocess.Popen(argv, stdout=log, stderr=subprocess.STDOUT, cwd=REPO)
    p._log_path = log_path
    processes.append(p)
    return p


def probe(*args, timeout=20):
    r = subprocess.run([PROBE_BIN, *args], capture_output=True, text=True, timeout=timeout, cwd=REPO)
    return r.returncode, r.stdout, r.stderr


def read_log(p):
    try:
        with open(p._log_path) as f:
            return f.read()
    except Exception:
        return ""


def wait_status(module_id, needles, timeout=4.0):
    """Poll `probe status <module>` until every needle is present or timeout."""
    deadline = time.time() + timeout
    last = ""
    while time.time() < deadline:
        rc, out, _ = probe("status", module_id)
        last = out
        if rc == 0 and all(n in out for n in needles):
            return True, out
        time.sleep(0.1)
    return False, last


def build_all():
    print("== building Blood binaries")
    for pkg, out in [
        ("apps/server", "biomon-server"),
        ("apps/tgam", "biomon-tgam"),
        ("apps/mock-module", "biomon-mock-module"),
        ("apps/probe", "biomon-probe"),
    ]:
        r = subprocess.run([BLOOD, "build", pkg, "-o", os.path.join(BUILD, out)], capture_output=True, text=True, cwd=REPO)
        if r.returncode != 0:
            print(r.stdout)
            print(r.stderr)
            raise SystemExit(f"build failed for {pkg}")


# ---------------------------------------------------------------------------
# TGAM frame helpers
# ---------------------------------------------------------------------------
def make_eeg_row(bands):
    # CODE 0x83, VLENGTH = 24, then 8 x 3-byte big-endian values
    out = bytearray([0x83, len(bands) * 3])
    for b in bands:
        out += bytes([(b >> 16) & 0xFF, (b >> 8) & 0xFF, b & 0xFF])
    return bytes(out)


def make_raw_row(v):
    # CODE 0x80, VLENGTH = 2, then signed 16-bit big-endian
    v &= 0xFFFF
    return bytes([0x80, 0x02, (v >> 8) & 0xFF, v & 0xFF])


def make_packet(payload: bytes) -> bytes:
    return bytes([0xAA, 0xAA, len(payload)]) + payload + bytes([(~sum(payload)) & 0xFF])


# ---------------------------------------------------------------------------
# mock_e2e
# ---------------------------------------------------------------------------
def test_mock_e2e():
    print("== test: mock_e2e (server + mock module + probe)")
    stop_all()
    # Start with only the tgam module configured, then attach the mock at runtime
    # through the control API (module.attach).
    srv = start("server", [
        SERVER_BIN, "--verbose",
        "--module", "tgam:req=tcp://127.0.0.1:5561,pub=tcp://127.0.0.1:5560",
    ])
    chk = start("mock", [MOCK_BIN])
    time.sleep(0.7)

    rc, out, _ = probe("attach", "mock", "tcp://127.0.0.1:5571", "tcp://127.0.0.1:5570", "eeg", "synthetic_eeg_mock")
    eq(rc, 0, "attach mock exit code")
    contains(out, '"ok": true', "attach mock ok")
    contains(out, '"cmd": "module.attach"', "attach reply cmd")

    rc, out, _ = probe("hello")
    eq(rc, 0, "hello exit code")
    contains(out, '"server": "biomon-server"', "hello names the server")
    contains(out, '"version": "0.1.0"', "hello has version")

    rc, out, _ = probe("list")
    eq(rc, 0, "list exit code")
    check('"module": "mock"' in out and '"online": true' in out, "mock module is online in module.list")
    contains(out, '"device": "synthetic_eeg_mock"', "mock module uses synthetic_eeg_mock device label")
    check('"module": "tgam"' in out and out.count('"online": false') == 1, "tgam module is listed offline")

    rc, out, _ = probe("connect", "mock")
    eq(rc, 0, "connect exit code")
    contains(out, '"ok": true', "connect ok")
    contains(out, '"state": "connected"', "connect state connected")
    contains(out, '"skin_contact": true', "connect skin contact true")
    contains(out, '"module": "mock"', "connect names module")

    rc, out, _ = probe("connect", "nope")
    eq(rc, 1, "connect unknown module exit code")
    contains(out, "unknown module: nope", "connect unknown module error")

    rc, out, _ = probe("send", '{"cmd":"bogus"}')
    eq(rc, 1, "unknown command exit code")
    contains(out, "unknown command: bogus", "unknown command error")

    rc, out, _ = probe("signals", "mock")
    eq(rc, 0, "signals exit code")
    for sig in ["attention", "meditation", "eeg", "delta", "theta", "alpha_low", "alpha_high", "beta_low", "beta_high", "blink", "raw", "status"]:
        contains(out, f'"{sig}"', f"signals lists {sig}")

    # Two clients can subscribe at the same time and both receive the stream.
    w1 = subprocess.Popen([PROBE_BIN, "watch", "biomon/mock/attention", "--seconds", "1.2"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, cwd=REPO)
    w2 = subprocess.Popen([PROBE_BIN, "watch", "biomon/mock/attention", "--seconds", "1.2"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, cwd=REPO)
    o1, _ = w1.communicate(timeout=10)
    o2, _ = w2.communicate(timeout=10)
    check(w1.returncode == 0 and w2.returncode == 0, "two concurrent watch clients exit 0")
    check(o1.count("biomon/mock/attention") > 5, "first client received attention", f"lines={len(o1.splitlines())}")
    check(o2.count("biomon/mock/attention") > 5, "second client received attention", f"lines={len(o2.splitlines())}")

    # Watch the stream long enough to see data and the simulated loss of skin contact
    # (mock: no contact at ticks 180..189 = 9.0..9.5 s after connect).
    rc, out, err = probe("watch", "biomon/mock/", "--seconds", "10.6", timeout=25)
    eq(rc, 0, "watch exit code")
    lines = [l for l in out.splitlines() if l.strip()]
    check(len(lines) > 100, "watch received many messages", f"lines={len(lines)}")
    topics = {}
    for line in lines:
        t = line.split(" ", 1)[0]
        topics[t] = topics.get(t, 0) + 1
    for t in [
        "biomon/mock/poor_signal",
        "biomon/mock/attention",
        "biomon/mock/meditation",
        "biomon/mock/raw",
        "biomon/mock/eeg",
        "biomon/mock/delta",
        "biomon/mock/theta",
        "biomon/mock/alpha_low",
        "biomon/mock/alpha_high",
        "biomon/mock/beta_low",
        "biomon/mock/beta_high",
        "biomon/mock/gamma_low",
        "biomon/mock/gamma_high",
        "biomon/mock/status",
    ]:
        check(topics.get(t, 0) > 0, f"watch saw {t}", f"count={topics.get(t, 0)}")
    check(topics.get("biomon/mock/blink", 0) > 0, "watch saw blink", f"count={topics.get('biomon/mock/blink', 0)}")
    joined = "\n".join(lines)
    contains(joined, '"state":"no_contact"', "watch saw no_contact status")
    contains(joined, '"skin_contact":false', "watch saw skin_contact false")
    contains(joined, '"state":"connected"', "watch saw connected status")

    # A status query after the no-contact window should be connected again.
    rc, out, _ = probe("status", "mock")
    eq(rc, 0, "status exit code")
    contains(out, '"ok": true', "status ok")

    rc, out, _ = probe("disconnect", "mock")
    eq(rc, 0, "disconnect exit code")
    contains(out, '"state": "disconnected"', "disconnect state disconnected")

    # After disconnect no signal data should be published (only control remains).
    rc, out, _ = probe("watch", "biomon/mock/raw", "--seconds", "0.6")
    eq(rc, 0, "post-disconnect watch exit code")
    eq(len([l for l in out.splitlines() if l.strip()]), 0, "no raw data after disconnect")

    # Detach the mock module at runtime; it disappears from the registry.
    rc, out, _ = probe("detach", "mock")
    eq(rc, 0, "detach mock exit code")
    contains(out, '"ok": true', "detach mock ok")
    rc, out, _ = probe("status", "mock")
    eq(rc, 1, "status after detach exit code")
    contains(out, "unknown module: mock", "status after detach is unknown module")

    log = read_log(srv)
    check("biomon-server 0.1.0" in log, "server started")
    stop_all()


# ---------------------------------------------------------------------------
# tgam_pty (direct TGAM1 serial, --rf off)
# ---------------------------------------------------------------------------
def test_tgam_pty():
    print("== test: tgam_pty (biomon-tgam reading TGAM1 frames from a pty, --rf off)")
    stop_all()
    master, slave = pty.openpty()
    slave_name = os.ttyname(slave)
    tty.setraw(slave)

    srv = start("server", [SERVER_BIN, "--verbose"])
    mod = start("tgam", [TGAM_BIN, "--port", slave_name, "--baud", "57600", "--rf", "off"])
    time.sleep(0.7)

    try:
        rc, out, _ = probe("list")
        eq(rc, 0, "list exit code")
        check('"module": "tgam"' in out and '"online": true' in out, "tgam module is online")

        rc, out, _ = probe("connect", "tgam")
        eq(rc, 0, "connect exit code")
        contains(out, '"ok": true', "connect ok")
        contains(out, '"state": "connected"', "connect state connected")
        contains(out, f'"port": "{slave_name}"', "connect reports pty port")

        stop_flag = threading.Event()

        def writer():
            tick = 0
            while not stop_flag.is_set():
                payload = bytearray()
                # lose skin contact for ticks 20..29 (1.0 s .. 1.5 s)
                poor = 200 if 20 <= tick < 30 else 0
                payload += bytes([0x02, poor])
                payload += bytes([0x04, 77])   # attention
                payload += bytes([0x05, 44])   # meditation
                if tick % 5 == 0:
                    payload += bytes([0x16, 88])  # blink
                for i in range(5):
                    payload += make_raw_row(-100 + (tick * 5 + i) % 200)
                if tick % 10 == 0:
                    payload += make_eeg_row([1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000])
                try:
                    os.write(master, make_packet(bytes(payload)))
                except OSError:
                    break
                tick += 1
                time.sleep(0.05)

        t = threading.Thread(target=writer, daemon=True)
        t.start()
        time.sleep(0.1)

        watch = subprocess.Popen([PROBE_BIN, "watch", "biomon/tgam/", "--seconds", "2.4"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, cwd=REPO)
        wout, werr = watch.communicate(timeout=15)
        eq(watch.returncode, 0, "watch exit code")
        stop_flag.set()
        t.join(timeout=2)

        lines = [l for l in wout.splitlines() if l.strip()]
        joined = "\n".join(lines)
        check(len(lines) > 50, "watch received many messages", f"lines={len(lines)}")
        contains(joined, 'biomon/tgam/attention {"v":77,', "attention 77 decoded")
        contains(joined, 'biomon/tgam/meditation {"v":44,', "meditation 44 decoded")
        contains(joined, 'biomon/tgam/blink {"v":88,', "blink 88 decoded")
        contains(joined, 'biomon/tgam/eeg {"module":"tgam"', "combined eeg message")
        contains(joined, '"delta":1000', "eeg delta 1000")
        contains(joined, '"gamma_high":8000', "eeg gamma_high 8000")
        contains(joined, 'biomon/tgam/delta {"v":1000,', "delta alias")
        contains(joined, 'biomon/tgam/alpha_high {"v":4000,', "alpha_high alias")
        check(any(l.startswith("biomon/tgam/raw ") for l in lines), "raw samples published")
        contains(joined, '"state":"no_contact"', "no_contact status published")
        contains(joined, '"skin_contact":false', "skin_contact false published")
        contains(joined, '"v":200', "poor signal 200 published")
        contains(joined, '"state":"connected"', "returned to connected")

        rc, out, _ = probe("disconnect", "tgam")
        eq(rc, 0, "disconnect exit code")
        contains(out, '"state": "disconnected"', "disconnect state disconnected")

        # No more data after disconnect (writer still pushes bytes to the pty; module closed it).
        rc, out, _ = probe("watch", "biomon/tgam/", "--seconds", "0.5")
        eq(len([l for l in out.splitlines() if l.strip()]), 0, "no data after disconnect")
    finally:
        try:
            os.close(master)
            os.close(slave)
        except OSError:
            pass
        stop_all()


# ---------------------------------------------------------------------------
# tgam_dongle (emulated RF-USB dongle on a pty)
# ---------------------------------------------------------------------------
class DongleEmulator:
    """Emulates the RF-USB dongle on the master side of a pty.

    Writes standby rows (0xD4 0x01 0x00) every 100 ms, records command bytes the
    module writes (0xC0/0xC1/0xC2), can report connected/not found/denied/disconnected
    and can stream normal TGAM data.
    """

    def __init__(self, master):
        self.master = master
        self.commands = bytearray()
        self.send_standby = True
        self.streaming = False
        self._stop = threading.Event()
        self._lock = threading.Lock()
        self._last_standby = 0.0
        self._last_data = 0.0
        self._tick = 0
        self._thread = threading.Thread(target=self._run, daemon=True)

    def start(self):
        self._thread.start()

    def stop(self):
        self._stop.set()
        self._thread.join(timeout=2)

    def write(self, data: bytes):
        os.write(self.master, data)

    def clear_commands(self):
        with self._lock:
            self.commands.clear()

    def command_bytes(self) -> bytes:
        with self._lock:
            return bytes(self.commands)

    def wait_command(self, expected: bytes, timeout=4.0) -> bool:
        deadline = time.time() + timeout
        while time.time() < deadline:
            if expected in self.command_bytes():
                return True
            time.sleep(0.01)
        return False

    def _run(self):
        while not self._stop.is_set():
            r, _, _ = select.select([self.master], [], [], 0.01)
            if r:
                try:
                    chunk = os.read(self.master, 256)
                    if chunk:
                        with self._lock:
                            self.commands.extend(chunk)
                except OSError:
                    pass
            now = time.time()
            if self.send_standby and not self.streaming and now - self._last_standby >= 0.1:
                try:
                    self.write(make_packet(bytes([0xD4, 0x01, 0x00])))
                except OSError:
                    return
                self._last_standby = now
            if self.streaming and now - self._last_data >= 0.05:
                payload = bytearray()
                poor = 200 if 20 <= (self._tick % 40) < 30 else 0
                payload += bytes([0x02, poor])
                payload += bytes([0x04, 66])   # attention
                payload += bytes([0x05, 55])   # meditation
                if self._tick % 5 == 0:
                    payload += bytes([0x16, 99])  # blink
                for i in range(5):
                    payload += make_raw_row(-50 + (self._tick * 5 + i) % 100)
                if self._tick % 10 == 0:
                    payload += make_eeg_row([10, 20, 30, 40, 50, 60, 70, 80])
                try:
                    self.write(make_packet(bytes(payload)))
                except OSError:
                    return
                self._tick += 1
                self._last_data = now


def test_tgam_dongle():
    print("== test: tgam_dongle (emulated RF-USB dongle, 115200, --rf auto)")
    stop_all()
    master, slave = pty.openpty()
    slave_name = os.ttyname(slave)
    tty.setraw(slave)

    srv = start("server", [SERVER_BIN, "--verbose"])
    mod = start("tgam", [TGAM_BIN, "--port", slave_name])  # defaults: 115200, --rf auto
    time.sleep(0.7)
    dongle = DongleEmulator(master)
    dongle.start()

    try:
        # 1. connect -> module waits for the dongle
        rc, out, _ = probe("connect", "tgam")
        eq(rc, 0, "connect exit code")
        contains(out, '"ok": true', "connect ok")
        contains(out, '"state": "searching"', "connect starts in searching state")
        contains(out, f'"port": "{slave_name}"', "connect reports pty port")

        # 2. the dongle's standby row (0xD4) makes the module send RF auto-connect (0xC2)
        check(dongle.wait_command(b"\xc2", 4.0), "module sends RF auto-connect 0xC2")

        # 3. dongle reports headset 0x0505 connected
        dongle.write(make_packet(bytes([0xD0, 0x02, 0x05, 0x05])))
        ok, out = wait_status("tgam", ['"state": "connected"', '"headset_id": "0x0505"'])
        check(ok, "status becomes connected with headset_id 0x0505", out[:300])
        contains(out, '"skin_contact": true', "skin contact true after headset connect")

        # 4. TGAM data streams through the same decoder
        dongle.streaming = True
        watch = subprocess.Popen([PROBE_BIN, "watch", "biomon/tgam/", "--seconds", "2.2"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, cwd=REPO)
        wout, _ = watch.communicate(timeout=15)
        dongle.streaming = False
        eq(watch.returncode, 0, "watch exit code")
        joined = wout
        check(len([l for l in joined.splitlines() if l.strip()]) > 50, "watch received many messages", f"lines={len(joined.splitlines())}")
        contains(joined, 'biomon/tgam/attention {"v":66,', "attention 66 decoded")
        contains(joined, 'biomon/tgam/meditation {"v":55,', "meditation 55 decoded")
        contains(joined, 'biomon/tgam/blink {"v":99,', "blink 99 decoded")
        contains(joined, 'biomon/tgam/eeg {"module":"tgam"', "eeg bands decoded")
        contains(joined, '"delta":10', "eeg delta 10")
        check(any(l.startswith("biomon/tgam/raw ") for l in joined.splitlines()), "raw samples published")
        contains(joined, '"state":"no_contact"', "no_contact status during streaming")
        contains(joined, '"state":"connected"', "status returns to connected")

        # 5. disconnect sends 0xC1 and puts the module in disconnected state
        dongle.clear_commands()
        rc, out, _ = probe("disconnect", "tgam")
        eq(rc, 0, "disconnect exit code")
        contains(out, '"state": "disconnected"', "disconnect state disconnected")
        check(dongle.wait_command(b"\xc1", 2.0), "module sends RF disconnect 0xC1")

        # 6. connect to a specific headset id -> 0xC0 0x05 0x05
        dongle.clear_commands()
        rc, out, _ = probe("send", '{"cmd":"module.connect","module":"tgam","headset_id":"0x0505"}')
        eq(rc, 0, "connect by headset_id exit code")
        contains(out, '"ok": true', "connect by headset_id ok")
        check(dongle.wait_command(b"\xc0\x05\x05", 4.0), "module sends RF connect 0xC0 0x05 0x05")
        dongle.write(make_packet(bytes([0xD0, 0x02, 0x05, 0x05])))
        ok, out = wait_status("tgam", ['"state": "connected"', '"headset_id": "0x0505"'])
        check(ok, "connected after headset-specific connect", out[:300])

        # 7. headset disconnects -> module reports disconnected and the headset id
        dongle.write(make_packet(bytes([0xD2, 0x02, 0x05, 0x05])))
        ok, out = wait_status("tgam", ['"state": "disconnected"', '"message": "headset disconnected"', '"headset_id": "0x0505"'])
        check(ok, "headset disconnected row updates status", out[:300])

        # 8. auto-connect again, dongle reports not found -> error
        dongle.clear_commands()
        rc, out, _ = probe("send", '{"cmd":"module.connect","module":"tgam"}')
        eq(rc, 0, "reconnect exit code")
        check(dongle.wait_command(b"\xc2", 4.0), "module sends auto-connect after reconnect")
        dongle.write(make_packet(bytes([0xD1, 0x00])))
        ok, out = wait_status("tgam", ['"state": "error"', 'headset not found'])
        check(ok, "not found row moves to error", out[:300])

        # 9. request denied -> error
        dongle.clear_commands()
        rc, out, _ = probe("send", '{"cmd":"module.connect","module":"tgam"}')
        eq(rc, 0, "connect before request denied exit code")
        check(dongle.wait_command(b"\xc2", 4.0), "module sends auto-connect before denial")
        dongle.write(make_packet(bytes([0xD3, 0x00])))
        ok, out = wait_status("tgam", ['"state": "error"', 'denied'])
        check(ok, "request denied row moves to error", out[:300])
    finally:
        dongle.stop()
        try:
            os.close(master)
            os.close(slave)
        except OSError:
            pass
        stop_all()


def test_tgam_dongle_on():
    print("== test: tgam_dongle_on (--rf on sends 0xC2 immediately)")
    stop_all()
    master, slave = pty.openpty()
    slave_name = os.ttyname(slave)
    tty.setraw(slave)

    srv = start("server", [SERVER_BIN])
    mod = start("tgam", [TGAM_BIN, "--port", slave_name, "--rf", "on"])
    time.sleep(0.7)
    dongle = DongleEmulator(master)
    dongle.send_standby = False  # no standby rows: --rf on must not wait for them
    dongle.start()
    try:
        rc, out, _ = probe("connect", "tgam")
        eq(rc, 0, "connect exit code")
        contains(out, '"state": "searching"', "connect state searching")
        check(dongle.wait_command(b"\xc2", 2.0), "module sends 0xC2 immediately with --rf on")
        dongle.write(make_packet(bytes([0xD0, 0x02, 0x12, 0x34])))
        ok, out = wait_status("tgam", ['"state": "connected"', '"headset_id": "0x1234"'])
        check(ok, "dongle headset 0x1234 connected", out[:300])
    finally:
        dongle.stop()
        try:
            os.close(master)
            os.close(slave)
        except OSError:
            pass
        stop_all()


# ---------------------------------------------------------------------------
# lua_client
# ---------------------------------------------------------------------------
def test_lua_client():
    print("== test: lua_client (clients/love/src against server + mock)")
    stop_all()
    luajit = shutil.which("luajit")
    if not luajit:
        check(False, "luajit is installed")
        return
    start("server", [SERVER_BIN])
    start("mock", [MOCK_BIN])
    time.sleep(0.7)
    r = subprocess.run([luajit, "../../tests/lua_client_test.lua"], cwd=os.path.join(REPO, "clients", "love"), capture_output=True, text=True, timeout=30)
    print(r.stdout.strip())
    if r.stderr.strip():
        print(r.stderr.strip())
    eq(r.returncode, 0, "lua_client_test.lua exit code")
    stop_all()


# ---------------------------------------------------------------------------
# love_smoke
# ---------------------------------------------------------------------------
def test_love_smoke():
    print("== test: love_smoke (LÖVE UI screenshot)")
    stop_all()
    love = shutil.which("love")
    if not love:
        check(False, "love is installed")
        return
    if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
        print("  skipped: no display")
        return
    start("server", [SERVER_BIN])
    start("mock", [MOCK_BIN])
    time.sleep(0.7)
    probe("connect", "mock")
    shot = os.path.join(tempdir, "love.png")
    env = dict(os.environ)
    env["BIOMON_SCREENSHOT"] = shot
    env["BIOMON_SCREENSHOT_AT"] = "3.0"
    r = subprocess.run([love, "clients/love"], cwd=REPO, env=env, capture_output=True, text=True, timeout=25)
    print(r.stdout.strip())
    if r.stderr.strip():
        print(r.stderr.strip())
    eq(r.returncode, 0, "love exit code")
    check(os.path.exists(shot) and os.path.getsize(shot) > 1000, "screenshot saved", shot)
    print(f"  screenshot: {shot}")
    stop_all()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-build", action="store_true")
    parser.add_argument("--skip-love", action="store_true")
    parser.add_argument("tests", nargs="*")
    opts = parser.parse_args()

    if not opts.no_build:
        build_all()

    available = {
        "mock_e2e": test_mock_e2e,
        "tgam_pty": test_tgam_pty,
        "tgam_dongle": test_tgam_dongle,
        "tgam_dongle_on": test_tgam_dongle_on,
        "lua_client": test_lua_client,
        "love_smoke": test_love_smoke,
    }
    selected = opts.tests or list(available.keys())
    if opts.skip_love and "love_smoke" in selected:
        selected.remove("love_smoke")

    try:
        for name in selected:
            if name not in available:
                print(f"unknown test: {name}")
                return 2
            available[name]()
    finally:
        stop_all()

    print()
    print(f"integration tests: {PASS} passed, {FAIL} failed")
    if FAIL:
        for f in FAILURES:
            print(f"  - {f}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
