# Copyright (C) 2026 TyHol
# SPDX-License-Identifier: GPL-2.0-or-later

"""
Runs main.qml outside QField (PySide6 offscreen, stand-in QField modules in stubs/,
Driver.qml playing QField) against a fake ADS-B server that logs every request, and checks
when the plugin asks for data: panning and zooming, pacing, the request limit, stopping.
Any QML warning or JavaScript error fails the run.

Needs PySide6 (pip install PySide6-Essentials). If it is installed somewhere other than
site-packages, set PYSIDE6_DIR to the folder that contains PySide6.

    python tests/qml/run_tests.py [another main.qml, e.g. an older release]
"""

import json
import math
import os
import shutil
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

try:
    sys.stdout.reconfigure(encoding="utf-8")
except AttributeError:
    pass
if os.environ.get("PYSIDE6_DIR"):
    sys.path.insert(0, os.environ["PYSIDE6_DIR"])
os.environ["QT_QPA_PLATFORM"] = "offscreen"
if os.name == "nt" and not os.environ.get("QT_QPA_FONTDIR"):
    os.environ["QT_QPA_FONTDIR"] = os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts")
os.environ["QT_QUICK_CONTROLS_STYLE"] = "Material"

from PySide6.QtCore import (QCoreApplication, QObject, QSettings, QMetaObject, QTimer, QUrl,  # noqa: E402
                            QtMsgType, Slot, qInstallMessageHandler)
from PySide6.QtGui import QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlApplicationEngine  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
SRC = sys.argv[1] if len(sys.argv) > 1 else os.path.join(REPO, "main.qml")

# test copy: the same plugin, with its settings reachable from the driver
TMP = tempfile.mkdtemp(prefix="at_qml_")
s = open(SRC, encoding="utf-8").read().replace("\r\n", "\n")
anchor = "Item {\n  id: plugin\n"
assert s.count(anchor) == 1, "plugin root not found"
s = s.replace(anchor, anchor + "  property alias testCfg: cfg\n")
os.makedirs(os.path.join(TMP, "plugin"))
MAIN = os.path.join(TMP, "plugin", "main.qml")
open(MAIN, "w", encoding="utf-8").write(s)
shutil.copy(os.path.join(REPO, "icon.svg"), os.path.join(TMP, "plugin", "icon.svg"))

# ── Fake ADS-B server (ADSBExchange v2 style) ────────────────────────────────
def ac(hexc, reg, flight, lat, lon):
    return {"hex": hexc, "r": reg, "flight": flight, "t": "A189", "lat": lat, "lon": lon,
            "alt_baro": 1500, "gs": 120.0, "track": 90.0, "seen_pos": 1.0}

AIRCRAFT = [ac("4caef0", "EI-IRD", "RESCUE116", 53.15, -8.05),   # yours, in the first view (17 km N)
            ac("4caf18", "EI-IRG", "RESCUE118", 53.15, -7.50),   # yours, east of the first view
            ac("aaa001", "EI-ABC", "EIN123", 52.95, -7.45),
            ac("aaa002", "G-ABCD", "BAW45", 54.00, -8.00)]
REQS = []                       # (time, path) of every data request
FAIL = {"n": 0, "code": 429}    # the next n requests get this status
SLOW = {"s": 0.0}               # replies held back this long


def dist_nm(lat1, lon1, lat2, lon2):
    r = math.pi / 180
    a = (math.sin((lat2 - lat1) * r / 2) ** 2
         + math.cos(lat1 * r) * math.cos(lat2 * r) * math.sin((lon2 - lon1) * r / 2) ** 2)
    return 2 * 3440.065 * math.asin(min(1, math.sqrt(a)))


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = urlparse(self.path).path
        REQS.append((time.time(), path))
        if FAIL["n"] > 0:
            FAIL["n"] -= 1
            return self._send(FAIL["code"], {"msg": "too many requests"})
        if SLOW["s"]:
            time.sleep(SLOW["s"])
        p = path.strip("/").split("/")
        if p[:2] == ["v2", "hex"]:
            want = p[2].lower().split(",")
            found = [a for a in AIRCRAFT if a["hex"] in want]
        elif p[:2] == ["v2", "point"]:
            lat, lon, nm = float(p[2]), float(p[3]), float(p[4])
            found = [a for a in AIRCRAFT if dist_nm(lat, lon, a["lat"], a["lon"]) <= nm]
        else:
            return self._send(404, {})
        self._send(200, {"ac": found, "now": int(time.time() * 1000), "total": len(found)})


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = "http://127.0.0.1:%d" % server.server_address[1]


class Srv(QObject):
    """The fake server, for the driver: what was asked, and what to do next."""
    def _times(self):
        return [t for t, _ in list(REQS)]

    @Slot(str, result=int)
    def count(self, prefix):
        return sum(1 for _, p in list(REQS) if p.startswith(prefix))

    @Slot(result=float)
    def minGap(self):
        ts = self._times()
        return min((b - a for a, b in zip(ts, ts[1:])), default=99.0)

    @Slot(result=float)
    def lastGap(self):
        ts = self._times()
        return ts[-1] - ts[-2] if len(ts) > 1 else 99.0

    @Slot(int, int)
    def fail(self, n, code):
        FAIL.update(n=n, code=code)

    @Slot(float)
    def slow(self, seconds):
        SLOW["s"] = seconds

    @Slot(result=str)
    def log(self):
        t0 = REQS[0][0] if REQS else 0
        return "; ".join("%.1f %s" % (t - t0, p.split("/")[2]) for t, p in list(REQS))


# ── QML engine ───────────────────────────────────────────────────────────────
LOG = []


def handler(mode, ctx, msg):
    LOG.append((mode, msg, "%s:%s" % (ctx.file, ctx.line) if ctx.file else ""))


qInstallMessageHandler(handler)
QSettings.setDefaultFormat(QSettings.Format.IniFormat)
QSettings.setPath(QSettings.Format.IniFormat, QSettings.Scope.UserScope, TMP)
QCoreApplication.setOrganizationName("ATTest")
QCoreApplication.setApplicationName("harness")
os.makedirs(os.path.join(TMP, "ATTest"))
with open(os.path.join(TMP, "ATTest", "harness.ini"), "w") as f:   # the fake server, never a real one
    f.write("[ircgHeliTracker]\nsource=custom\nbaseUrl=%s/v2\nshowMode=mine\npollSeconds=300\n"
            "autoStart=false\n" % URL)
app = QGuiApplication(sys.argv)

engine = QQmlApplicationEngine()
engine.addImportPath(os.path.join(HERE, "stubs"))
ctx = engine.rootContext()
ctx.setContextProperty("mainQmlUrl", QUrl.fromLocalFile(MAIN).toString())
srv = Srv()
ctx.setContextProperty("srv", srv)
engine.load(QUrl.fromLocalFile(os.path.join(HERE, "Driver.qml")))
if not engine.rootObjects():
    for m in LOG:
        print(m[1], m[2])
    sys.exit("Driver.qml failed to load")
root = engine.rootObjects()[0]
ctx.setContextProperty("iface", root.property("ifaceObj"))
QTimer.singleShot(240000, lambda: (print("FAIL  timeout"), app.exit(3)))
QMetaObject.invokeMethod(root, "startTests")
rc = app.exec()
print("requests (s from the first, kind): " + srv.log())
server.shutdown()

problems = []
for mode, msg, where in LOG:
    if msg.startswith(("PASS", "FAIL", "RESULT")):
        print(msg)
    elif msg.startswith("TOAST") or msg.startswith("QFontDatabase"):
        continue
    elif mode in (QtMsgType.QtWarningMsg, QtMsgType.QtCriticalMsg, QtMsgType.QtFatalMsg):
        problems.append("%s  (%s)" % (msg, where))
if problems:
    print("\nQML warnings / errors (%d):" % len(problems))
    for p in problems:
        print("  " + p)
print("\nExit code %d, %d QML warning(s)/error(s)" % (rc, len(problems)))
sys.exit(1 if rc or problems else 0)
