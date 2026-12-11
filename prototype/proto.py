#!/usr/bin/env python3
"""Host for the graph prototype.

  proto.py                 interactive, full-screen on the fastest screen (or --screen NAME)
  proto.py --bench         scripted run of every physics mode, prints a table, writes .cache/bench.json
  proto.py --shot [CAT]    render one frame to .cache/shot.png (works with QT_QPA_PLATFORM=offscreen)
"""
import json, os, re, statistics, subprocess, sys, time
from pathlib import Path

from PySide6.QtCore import QObject, QTimer, QUrl, Qt, Slot
from PySide6.QtGui import QGuiApplication
from PySide6.QtQuick import QQuickView

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"
BENCH = "--bench" in sys.argv
SHOT = "--shot" in sys.argv
CLK = os.sysconf("SC_CLK_TCK")


def arg_after(flag):
    if flag in sys.argv:
        i = sys.argv.index(flag)
        if i + 1 < len(sys.argv) and not sys.argv[i + 1].startswith("--"):
            return sys.argv[i + 1]
    return None


def rss_mb():
    for line in open("/proc/self/status"):
        if line.startswith("VmRSS:"):
            return int(line.split()[1]) / 1024
    return 0.0


def proc_cpu_s(pid):
    f = open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()
    return (int(f[11]) + int(f[12])) / CLK


class Host(QObject):
    @Slot(result=float)
    def now(self):
        return time.perf_counter() * 1000.0


# refresh apps and wallpaper on every start (the day/night wallpaper changes over the day)
subprocess.run([sys.executable, "-I", str(HERE / "prepare.py")], check=True)

app = QGuiApplication(sys.argv)
host = Host()
swaps = []

view = QQuickView()
view.setColor(Qt.black)
view.rootContext().setContextProperty("host", host)
view.setSource(QUrl.fromLocalFile(str(HERE / "Graph.qml")))
if view.status() != QQuickView.Ready:
    for e in view.errors():
        print(e.toString())
    sys.exit(1)
root = view.rootObject()
root.setProperty("graph", json.loads((CACHE / "data.json").read_text()))
view.frameSwapped.connect(lambda: swaps.append(time.perf_counter()), Qt.DirectConnection)

want = arg_after("--screen")
screens = app.screens()
scr = next((s for s in screens if s.name() == want), None) or max(screens, key=lambda s: s.refreshRate())
HZ = scr.refreshRate() or 60.0
BUDGET = 1000 / HZ
view.setScreen(scr)
view.setGeometry(scr.geometry())
view.resize(2560, 1440)


def show_and_build():
    view.show() if SHOT else view.showFullScreen()
    root.build()


def interval_stats(t0, t1):
    ts = [t for t in swaps if t0 <= t < t1]
    return ts, [(b - a) * 1000 for a, b in zip(ts, ts[1:])]


# ---------------------------------------------------------------- one frame to a file
if SHOT:
    cat = arg_after("--shot")
    def snap():
        if cat:
            root.openByName(cat)
        QTimer.singleShot(1500, lambda: (view.grabWindow().save(str(CACHE / "shot.png")), app.quit()))
    QTimer.singleShot(0, show_and_build)
    QTimer.singleShot(1200, snap)
    sys.exit(app.exec())

# ---------------------------------------------------------------- interactive
if not BENCH:
    state = {"t": time.perf_counter(), "cpu": time.process_time()}

    def hud():
        now, cpu = time.perf_counter(), time.process_time()
        ts, iv = interval_stats(state["t"], now)
        ticks = root.property("physTicks") or 0
        phys = (root.property("physMs") or 0) / ticks if ticks else 0
        awake_max = root.property("awakeMax") or 0
        near_max = root.property("nearMax") or 0
        for k, v in (("physMs", 0), ("physTicks", 0), ("awakeMax", 0), ("nearMax", 0)):
            root.setProperty(k, v)
        late = sum(1 for x in iv if x > BUDGET * 1.5)
        lines = [f"frames drawn  {len(ts) / (now - state['t']):5.0f} /s   (screen {HZ:.0f} Hz; ~1/s = idle, only this box)",
                 f"worst frame   {max(iv) if iv else 0:5.1f} ms   late frames {late}",
                 f"physics       {phys:5.2f} ms per frame   (budget {BUDGET:.1f} ms)" if ticks else "physics       stopped (nothing moving)",
                 f"awake dots    {awake_max:5d}   of them pushing each other {near_max:4d}   (most at once, last second)",
                 f"push radius   {root.property('pushRadius'):5.0f} px   (WAKE-UP only; mouse wheel or +/-)",
                 f"CPU, whole test app  {(cpu - state['cpu']) / (now - state['t']) * 100:5.1f} % of one core"]
        root.setProperty("hudText", "\n".join(lines))
        state["t"], state["cpu"] = now, cpu

    t = QTimer()
    t.timeout.connect(hud)
    t.start(1000)
    QTimer.singleShot(0, show_and_build)
    sys.exit(app.exec())

# ---------------------------------------------------------------- benchmark
root.setProperty("showHud", False)
kwin = int(subprocess.run(["ps", "-C", "kwin_wayland", "-o", "pid="], capture_output=True, text=True).stdout.split()[0])
gq = subprocess.Popen(["nvidia-smi", "--query-gpu=timestamp,utilization.gpu,power.draw,clocks.gr", "--format=csv,noheader,nounits", "-lms", "250"],
                      stdout=open(CACHE / "gpu.log", "w"), stderr=subprocess.DEVNULL)
phases, cur, extra = [], {}, {}


def begin(name, moving=False):
    cur.clear()
    cur.update(name=name, moving=moving, t0=time.perf_counter(), w0=time.time(), cpu0=time.process_time(), k0=proc_cpu_s(kwin))
    for k, v in (("physMs", 0), ("physTicks", 0), ("awakeMax", 0), ("nearMax", 0)):
        root.setProperty(k, v)


def end():
    t1, w1 = time.perf_counter(), time.time()
    ts, iv = interval_stats(cur["t0"], t1)
    ticks = root.property("physTicks") or 0
    phases.append(dict(name=cur["name"], moving=cur["moving"], w0=cur["w0"], w1=w1, fps=len(ts) / (t1 - cur["t0"]),
                       worst=max((x for x in iv if x < 200), default=None), late=sum(1 for x in iv if BUDGET * 1.5 < x < 200),
                       cpu=(time.process_time() - cur["cpu0"]) / (t1 - cur["t0"]) * 100,
                       kwin=(proc_cpu_s(kwin) - cur["k0"]) / (t1 - cur["t0"]) * 100,
                       phys=(root.property("physMs") or 0) / ticks if ticks else 0.0,
                       awake=root.property("awakeMax") or 0, near=root.property("nearMax") or 0))


plan, T = [], [0.0]


def seq(dur, *fns):
    plan.append((T[0], fns))
    T[0] += dur


def phase(name, dur, start=None, stop=None, moving=False):
    seq(dur, lambda: begin(name, moving), *(fn for fn in [start] if fn))
    seq(0.0, end, *(fn for fn in [stop] if fn))


RADIUS_ONLY = arg_after("--bench") == "radius"
phase("closed (baseline)", 3.0)
seq(0.0, lambda: extra.update(rss_before=rss_mb()))
phase("first open (incl. layout)", 1.5, start=show_and_build)
phase("open, nothing moving", 3.0)
if RADIUS_ONLY:
    seq(0.3, lambda: root.setMode(1))
    for r in (100, 200, 350, 500):
        seq(0.0, lambda r=r: root.setProperty("pushRadius", r))
        phase(f"WAKE-UP r={r}: dragging centre", 4.0, start=lambda: root.startFakeDrag("hub", 320, 220), stop=root.stopFakeDrag, moving=True)
        phase(f"WAKE-UP r={r}: springing back", 2.0)
        phase(f"WAKE-UP r={r}: dragging Settings", 4.0, start=lambda: root.startFakeDrag("cat:Settings", 260, 180), stop=root.stopFakeDrag, moving=True)
        phase(f"WAKE-UP r={r}: springing back ", 2.0)
for m, label in (() if RADIUS_ONLY else ((0, "LIMITED"), (1, "WAKE-UP"), (2, "FULL"))):
    seq(0.3, lambda m=m: root.setMode(m))
    phase(f"{label}: dragging centre", 5.0, start=lambda: root.startFakeDrag("hub", 320, 220), stop=root.stopFakeDrag, moving=True)
    phase(f"{label}: springing back", 2.5)
    phase(f"{label}: dragging Settings", 5.0, start=lambda: root.startFakeDrag("cat:Settings", 260, 180), stop=root.stopFakeDrag, moving=True)
    phase(f"{label}: springing back ", 2.5)
seq(0.3, lambda: root.setMode(1))
for cat, n in (() if RADIUS_ONLY else (("Settings", 77), ("Games", 17))):
    phase(f"open {cat}: animation", 1.5, start=lambda cat=cat: root.openByName(cat), moving=True)
    phase(f"open {cat}: dragging a dot", 5.0, start=lambda cat=cat: root.startFakeDrag(f"dot:{cat}:3", 150, 110), stop=root.stopFakeDrag, moving=True)
    phase(f"open {cat}: settling", 2.0)
    seq(1.0, lambda: root.closeCategory(True))
if not RADIUS_ONLY: phase("opening animation x3", 3.0, start=lambda: (root.openAnim(), QTimer.singleShot(1000, root.openAnim), QTimer.singleShot(2000, root.openAnim)), moving=True)
seq(0.5, lambda: extra.update(rss_after=rss_mb()))
seq(0.0, lambda: (gq.terminate(), app.quit()))

timers = []
for delay, fns in plan:
    tm = QTimer()
    tm.setSingleShot(True)
    tm.timeout.connect(lambda fns=fns: [f() for f in fns])
    tm.start(int(delay * 1000))
    timers.append(tm)
app.exec()
settle = root.property("settleMs")
time.sleep(0.3)

gl = []
for line in open(CACHE / "gpu.log"):
    m = re.match(r"(\d+)/(\d+)/(\d+) (\d+):(\d+):(\d+)\.(\d+), (\d+), ([\d.]+), (\d+)", line.strip())
    if m:
        g = m.groups()
        y, mo, d, h, mi, s, ms, u = map(int, g[:8])
        gl.append((time.mktime((y, mo, d, h, mi, s, 0, 0, -1)) + ms / 1000, u, float(g[8]), int(g[9])))
for p in phases:
    g = [x for x in gl if p["w0"] + 0.3 <= x[0] <= p["w1"]]
    p["watt"] = statistics.mean(x[2] for x in g) if g else None
    p["mhz"] = statistics.mean(x[3] for x in g) if g else None

(CACHE / "bench.json").write_text(json.dumps(dict(hz=HZ, phases=phases, settle_ms=settle, **extra), indent=1))
fmt = lambda v, f="{:.1f}": "-" if v is None else f.format(v)
print(f"screen {scr.name()} @ {HZ:.0f} Hz, frame budget {BUDGET:.2f} ms")
print(f"{'phase':32} {'fps':>5} {'worst ms':>9} {'late':>5} {'CPU %':>6} {'kwin %':>7} {'physics ms':>11} {'awake':>6} {'push':>5} {'GPU W':>6} {'GPU MHz':>8}")
for p in phases:
    late = str(p["late"]) if p["moving"] else "-"
    print(f"{p['name']:32} {p['fps']:5.0f} {fmt(p['worst']):>9} {late:>5} {p['cpu']:6.1f} {p['kwin']:7.1f} {p['phys']:11.3f} {p['awake']:6d} {p['near']:5d} {fmt(p['watt']):>6} {fmt(p['mhz'], '{:.0f}'):>8}")
print(f"layout (once): {settle:.0f} ms;  RAM of test app {extra.get('rss_before', 0):.0f} MB -> {extra.get('rss_after', 0):.0f} MB")
