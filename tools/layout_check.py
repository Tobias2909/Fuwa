#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline check of the graph layout (plasmoid/contents/ui/layout.mjs).

Runs the layout the way Fuwa's WorkerScript does, in a plain QJSEngine, on made-up categories sized
like a real menu, and once more with one category big enough to be braided, and checks the result
independently of the layout's own bookkeeping:

  - overlaps: names against names, against category circles and names, against the favourites
    round the centre, and off the screen (overview); names against names (each opened category)
  - order: apps out of A-Z order, i.e. how many would have to move (spirals: down the right side,
    then up the left; rings, in the overview and opened: clockwise from 12 o'clock, and also by
    height on each side, as the names are read: the worse of the two counts; braids: strictly by
    the height of the dots, down the right side and up the left, as the zig-zag is read)
  - how long the layout took

    python3 -I tools/layout_check.py [seed ...]        (default: seeds 1-8)

Exit status 1 if any overlap or off-screen name is found.
"""
import bisect, json, math, os, random, re, sys, time
from PySide6.QtCore import QCoreApplication
from PySide6.QtQml import QJSEngine

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = open(os.path.join(HERE, "..", "plasmoid", "contents", "ui", "layout.mjs")).read()
RING_MIN = int(re.search(r"const RING_MIN = (\d+)", SRC).group(1))
BRAID_MIN = int(re.search(r"const BRAID_MIN = (\d+)", SRC).group(1))
SIZES = [17, 18, 6, 2, 22, 11, 3, 31, 25, 2]          # apps per category, like a real menu
BIG_SIZES = SIZES[:7] + [60] + SIZES[8:]               # the same with one category braided
W, H, CX, CY, LINE = 2560, 1440, 1280, 770, 17
FAV_A, FAV_B = 350, 215


def make_input(seed, sizes=None):
    rnd = random.Random(seed)
    cw = 7.8                                            # 13 px font, average advance
    cats = [{"r": 22 + n ** 0.5 * 4.2, "lw": rnd.randint(4, 11) * 12.0, "lwOpen": rnd.randint(4, 11) * 14.5,
             "w": [rnd.randint(4, 30) * cw for _ in range(n)]} for n in sizes or SIZES]
    return {"serial": 1, "width": W, "height": H, "cx": CX, "cy": CY,
            "geo": {"lineH": LINE, "catLabelH": 26, "catLabelHOpen": 31, "favA": FAV_A, "favB": FAV_B},
            "cats": cats}


def run_layout(msg):
    e = QJSEngine()
    e.evaluate('var result = ""; var WorkerScript = { sendMessage: function (r) { result = JSON.stringify(r); } };')
    r = e.evaluate(SRC)
    if r.isError():
        sys.exit("layout.mjs: " + r.toString())
    e.globalObject().setProperty("msgText", json.dumps(msg))
    t = time.time()
    r = e.evaluate("WorkerScript.onMessage(JSON.parse(msgText));")
    if r.isError():
        sys.exit("layout.mjs: " + r.toString())
    return json.loads(e.globalObject().property("result").toString()), (time.time() - t) * 1000


def app_box(x, y, w, side, opened):                     # as appBox() in layout.mjs
    body, gap = (17, 20) if opened else (6, 9)
    top, bottom = min(y - body, y - 10), max(y + body, y - 9 + LINE + 1)
    return (x - body, top, x + gap + w + 14, bottom) if side > 0 else (x - gap - w - 14, top, x + body, bottom)


def overlap(a, b):
    return min(a[2], b[2]) - max(a[0], b[0]) > 0.5 and min(a[3], b[3]) - max(a[1], b[1]) > 0.5


def hits_circle(b, px, py, rad):
    qx, qy = max(b[0], min(px, b[2])), max(b[1], min(py, b[3]))
    return math.hypot(qx - px, qy - py) < rad - 0.5


def check_overlaps(res, cats):
    boxes = [app_box(c["x"] + a["ox"], c["y"] + a["oy"], cats[ci]["w"][ai], a["side"], False)
             for ci, c in enumerate(res["cats"]) for ai, a in enumerate(c["apps"])]
    names = sum(overlap(boxes[i], boxes[j]) for i in range(len(boxes)) for j in range(i + 1, len(boxes)))
    circles = 0
    for b in boxes:
        for cj, c in enumerate(res["cats"]):
            r, lw = cats[cj]["r"], cats[cj]["lw"]
            label = (c["x"] - lw / 2 - 3, c["y"] + r + 5, c["x"] + lw / 2 + 3, c["y"] + r + 32)
            circles += hits_circle(b, c["x"], c["y"], r + 10) or overlap(b, label)
    favs = sum(((max(b[0], min(CX, b[2])) - CX) / FAV_A) ** 2 + ((max(b[1], min(CY, b[3])) - CY) / FAV_B) ** 2 < 0.99
               for b in boxes)
    off = sum(b[0] < 0 or b[2] > W or b[1] < 200 or b[3] > H - 40 for b in boxes)
    opened = 0
    for ci, c in enumerate(res["cats"]):
        fb = [app_box(a["fx"], a["fy"], cats[ci]["w"][ai], a["fside"], True) for ai, a in enumerate(c["apps"])]
        opened += sum(overlap(fb[i], fb[j]) for i in range(len(fb)) for j in range(i + 1, len(fb)))
    return {"names": names, "categories": circles, "favourites": favs, "off screen": off, "opened": opened}


def longest_run(seq):                                   # longest increasing subsequence
    t = []
    for v in seq:
        i = bisect.bisect_left(t, v)
        t[i:i + 1] = [v]
    return len(t)


def by_height(apps, sk, xk, yk):                        # down the right side, up the left, rows left to right
    def side(items, down):
        items = sorted(items, key=lambda it: it[1] if down else -it[1])
        rows, cur = [], []
        for it in items:
            if cur and abs(it[1] - cur[0][1]) > LINE * 0.7:
                rows.append(cur)
                cur = []
            cur.append(it)
        if cur:
            rows.append(cur)
        return [k for row in rows for (_, _, k) in sorted(row)]
    right = [(a[xk], a[yk], k) for k, a in enumerate(apps) if a[sk] > 0]
    left = [(a[xk], a[yk], k) for k, a in enumerate(apps) if a[sk] < 0]
    return side(right, True) + side(left, False)


def by_dot_height(apps, xk, yk):                        # a braid: its names point both ways
    right = sorted((k for k, a in enumerate(apps) if a[xk] >= 0), key=lambda k: apps[k][yk])
    left = sorted((k for k, a in enumerate(apps) if a[xk] < 0), key=lambda k: -apps[k][yk])
    return right + left


def clockwise(apps, xk, yk):
    clock = lambda a: (math.atan2(a[xk], -a[yk]) + 2 * math.pi) % (2 * math.pi)
    return [k for k, _ in sorted(enumerate(apps), key=lambda t: clock(t[1]))]


def check_order(res):
    over = opened = 0
    for c in res["cats"]:
        apps = c["apps"]
        if len(apps) < 6:
            continue
        ring = len(apps) >= RING_MIN
        def out_of_order(sk, xk, yk):
            if len(apps) >= BRAID_MIN:
                return len(apps) - longest_run(by_dot_height(apps, xk, yk))
            n = len(apps) - longest_run(by_height(apps, sk, xk, yk))
            return max(n, len(apps) - longest_run(clockwise(apps, xk, yk))) if ring else n
        over += out_of_order("side", "ox", "oy")
        opened += out_of_order("fside", "fx", "fy")
    return over, opened


def main():
    seeds = [int(s) for s in sys.argv[1:]] or list(range(1, 9))
    app = QCoreApplication([])
    bad = False
    for what, sizes in (("", SIZES), (f"braid of {max(BIG_SIZES)}, ", BIG_SIZES)):
        for seed in seeds:
            msg = make_input(seed, sizes)
            res, ms = run_layout(msg)
            o = check_overlaps(res, msg["cats"])
            over, opened = check_order(res)
            n = sum(n for n in sizes if n >= 6)
            bad |= any(o.values())
            print(f"{what}seed {seed}: {ms:4.0f} ms | overlaps: " + ", ".join(f"{k} {v}" for k, v in o.items())
                  + f" | out of A-Z order: overview {over} of {n}, opened {opened} of {n}")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
