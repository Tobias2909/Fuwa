/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/

// Lays the graph out once, off the GUI thread. Coordinates are in the graph's world space.
//
// 1. The categories start on an ellipse around the centre, the apps round their category in the
//    places an opened category has, scaled down (a ring read clockwise for RING_MIN apps or more,
//    else a spiral read down the right and up the left), handed out A-Z; a short force simulation
//    pushes the dots apart.
// 2. The names: every app's name goes on the side of its dot that faces away from its category,
//    and the dots are moved until no name overlaps another name, a dot, a category (its circle and
//    its name) or the favourites around the centre. Where two categories' apps collide, the whole
//    categories move apart. As all that can move dots past each other, each category's spots are
//    dealt out A-Z again before and after.
// 3. The same for each category opened: bigger icons, its apps on a wider spiral.
//
// In:  { serial, width, height, cx, cy,
//        geo: { lineH, catLabelH, catLabelHOpen, favA, favB },
//        cats: [{ r, lw, lwOpen, w: [name width of each app] }] }
// Out: { serial, ms, overlaps,
//        cats: [{ x, y, fext: { l, t, r, b }, apps: [{ ox, oy, side, fx, fy, fside }] }] }
//      ox/oy, side: the app's place relative to its category in the overview and the side of its
//      name (1 right, -1 left); fx/fy, fside: the same when the category is opened; fext: how far
//      the opened category reaches, names included.

const GAP = 3;
const RING_MIN = 10;        // fewer apps would stand too far apart on a ring: they keep the spiral
const OVERVIEW = 0.5;       // the overview's places are an opened category's, scaled by this
const SQUASH = 0.8;         // places are squashed to this much of their height
const BRAID_MIN = 48;       // from this many apps a ring is braided (see braidPlaces)
const BRAID_GAP = 40;       // between the two rows of dots of a braid: an icon (34 px) and some air
const BRAID_BOW = 0.12;     // how much a braid's rows bend in at the top and bottom
const RING_LINE = 42;       // the least height between two neighbours on one side of an opened ring:
                            // an icon (34 px) and some air; the overview's half of it, 21, is a line
                            // of text (19 px) and some air

// how far box a has to move to clear box b (along the shorter way), or null
function boxOut(a, b) {
    const ox = Math.min(a[2], b[2]) - Math.max(a[0], b[0]);
    const oy = Math.min(a[3], b[3]) - Math.max(a[1], b[1]);
    if (ox <= 0 || oy <= 0)
        return null;
    if (oy <= ox)
        return [0, (a[1] + a[3] >= b[1] + b[3] ? 1 : -1) * (oy + GAP)];
    return [(a[0] + a[2] >= b[0] + b[2] ? 1 : -1) * (ox + GAP), 0];
}

// how far box b has to move to clear the circle (px, py, R), or null
function circleOut(b, px, py, R) {
    const qx = Math.max(b[0], Math.min(px, b[2])), qy = Math.max(b[1], Math.min(py, b[3]));
    const dx = qx - px, dy = qy - py, d = Math.sqrt(dx * dx + dy * dy);
    if (d >= R)
        return null;
    if (d > 0.01) {
        const k = (R - d + GAP) / d;
        return [dx * k, dy * k];
    }
    const bx = (b[0] + b[2]) / 2 - px, by = (b[1] + b[3]) / 2 - py, l = Math.sqrt(bx * bx + by * by) || 1;
    return [bx / l * R * 0.5, by / l * R * 0.5];
}

// how far box b has to move to leave the ellipse (a, e) around (px, py), or null
function ellipseOut(b, px, py, a, e) {
    const qx = Math.max(b[0], Math.min(px, b[2])) - px, qy = Math.max(b[1], Math.min(py, b[3])) - py;
    const v = (qx / a) * (qx / a) + (qy / e) * (qy / e);
    if (v >= 1 || v < 1e-6)
        return null;
    const k = 1 / Math.sqrt(v) - 1;
    return [qx * k + Math.sign(qx) * GAP, qy * k + Math.sign(qy) * GAP];
}

// The box an app takes: its dot (or icon) and its name on one side. Must match the dot delegate
// in Graph.qml: the name starts 9 px from the dot (20 px from an icon), 9 px above its centre.
function appBox(x, y, w, side, lineH, open) {
    const body = open ? 17 : 6, gap = open ? 20 : 9;
    const top = Math.min(y - body, y - 10), bottom = Math.max(y + body, y - 9 + lineH + 1);
    // room after the end of a name, so two names never read as one
    return side > 0 ? [x - body, top, x + gap + w + 14, bottom]
                    : [x - gap - w - 14, top, x + body, bottom];
}

// The places round an opened category for its n apps (alphabetical), relative to it, each
// [x, y, side of the name]: with BRAID_MIN apps or more a braid (braidPlaces), with RING_MIN or more a
// closed ring (ringPlaces); fewer apps: a spiral outwards from 12 o'clock, handed out the way the
// names are read, down the right side and then up the left side (by height, not by angle: names
// stand beside their dots). The overview has the same places scaled by k (OVERVIEW), so zooming in
// shows the order and the shape that opening shows; only a braid is a little wider in the overview,
// where its names take relatively more room (w: the names' widths).
function places(n, k, hub, w) {
    if (n >= BRAID_MIN)
        return braidPlaces(n, hub, w, k).map(p => [p[0] * k, p[1] * k, p[2]]);
    if (n >= RING_MIN)
        return ringPlaces(n, hub).map(p => [p[0] * k, p[1] * k, p[0] < 0 ? -1 : 1]);
    const s = { r0: 140, ring: 66, arc: 58 };
    const out = [];
    let th = 0;
    for (let i = 0; i < n; i++) {
        const r = s.r0 + s.ring * th / (2 * Math.PI);
        out.push([Math.cos(th - Math.PI / 2) * r, Math.sin(th - Math.PI / 2) * r]);
        th += s.arc / r;
    }
    const key = p => p[0] >= 0 ? p[1] : 1e6 - p[1];
    out.sort((p, q) => key(p) - key(q));
    return out.map(p => [p[0] * k, p[1] * SQUASH * k, p[0] < 0 ? -1 : 1]);
}

// A ring of many apps, braided: down the right side and up the left the apps take turns on two rows
// of dots side by side, the outer row's names pointing out and the inner row's pointing in, so the eye
// zig-zags along the dots: A out, B in, C out. Neighbours are half a line apart, which makes a braid
// half as tall as a ring; the inner names fill the middle a ring leaves empty, and that sets its width:
// each clears the category's circle and name. The overview and the opened category each get the width
// their own names need (names keep their size when the overview halves the distances, so the overview's
// braid is relatively wider), and each side puts the parity with the shorter names inside (as the overview
// sees it, so a name keeps its side when its category opens).
// The rows bow like brackets, x = A (1 - BRAID_BOW (y/B)^2): gently enough that a row never bends
// into the other one between two neighbours.
// Returns [x, y, side] in opened units; k is OVERVIEW or 1.
function braidPlaces(n, hub, w, k) {
    const h = RING_LINE / 2;
    const nr = Math.ceil(n / 2);
    const sides = [{ idx: Array.from({ length: nr }, (_, i) => i), sign: 1 },
                   { idx: Array.from({ length: n - nr }, (_, i) => n - 1 - i), sign: -1 }];   // top to bottom
    const B = (nr - 1) * h / 2 + h;
    const f = y => 1 - BRAID_BOW * (y / B) * (y / B);       // as in railX
    // how far from the middle line a name box from y0 to y1 must stay: the circle, the name, 4 px
    const clear = (y0, y1, R, lw, ly0, ly1) => {
        const yc = Math.max(y0, Math.min(0, y1));
        let c = Math.abs(yc) < R ? Math.sqrt(R * R - yc * yc) : 0;
        if (y1 > ly0 && y0 < ly1) c = Math.max(c, lw / 2 + 3);
        return c + 4;
    };
    // the width the inner name of app j at height y asks for, in opened units
    const need = (j, y, kk) => {
        if (kk < 1) {    // overview (half size): box from the dot 23 + w towards the middle, 10 up, 11 down
            const yo = y / 2;
            const ov = clear(yo - 10, yo + 11, hub.r + 10, hub.lw, hub.r + 5, hub.r + 6 + hub.lh);
            return 2 * (ov + 23 + w[j] + BRAID_GAP / 4) / f(y);
        }               // opened: 34 + w, the circle r + 16 and the bigger name
        const op = clear(y - 17, y + 17, hub.r + 16, hub.lwOpen, hub.r + 5, hub.r + 6 + hub.lhOpen);
        return (op + 34 + w[j] + BRAID_GAP / 2) / f(y);
    };
    const spots = [];
    let A = 0;
    for (const sd of sides) {
        const half = (sd.idx.length - 1) * h / 2;
        const rows = sd.idx.map((j, i) => ({ j: j, y: -half + i * h, t: sd.sign > 0 ? i : sd.idx.length - 1 - i }));
        const widest = (par, kk) => Math.max(0, ...rows.filter(r => r.t % 2 === par).map(r => need(r.j, r.y, kk)));
        // the parity with the shorter names goes inside; the overview chooses, so no name changes side
        const par = widest(1, OVERVIEW) <= widest(0, OVERVIEW) ? 1 : 0;
        A = Math.max(A, widest(par, k));
        for (const r of rows)
            spots.push({ k: r.j, y: r.y, sign: sd.sign, inner: r.t % 2 === par });
    }
    const out = new Array(n);
    for (const sp of spots)
        out[sp.k] = [railX({ A: A, B: B, gap: BRAID_GAP }, sp.sign, sp.inner, sp.y), sp.y, sp.inner ? -sp.sign : sp.sign];
    return out;
}

// x of a braid's row at height y: on the side sign (1 right, -1 left), the inner or the outer row
function railX(rows, sign, inner, y) {
    return sign * (rows.A * (1 - BRAID_BOW * (y / rows.B) * (y / rows.B)) + (inner ? -1 : 1) * rows.gap / 2);
}

// A ring of n apps on an ellipse round the category, read clockwise from 12 o'clock: A just right of
// the top, Z just left of it, their names pointing away from each other; down the right side, up the
// left. Names stand beside their dots, so on each side every name gets a line of its own: two
// neighbours on a side are at least RING_LINE apart in height, otherwise as evenly spread round the
// ring as they can be, and the ellipse grows taller when a side is too short for all its lines.
// That way the ring reads the same by angle and by height, and nothing has to be pushed later.
// hub: the category's own circle and name in the overview, { r, lw, lh }; the ring grows (keeping
// its shape) until they fit inside it, as its lowest lines would otherwise run into the name.
function ringPlaces(n, hub) {
    const a0 = Math.max(140, n * 58 / (2 * Math.PI));
    const b0 = Math.max(a0 * SQUASH, (Math.ceil(n / 2) - 1) * RING_LINE / (2 * Math.cos(Math.PI / n)));
    // in the overview (half size, where they are tightest): the label's corner, dot and line included
    const lx = (hub.lw / 2 + 3 + 6 + 2) * 2, ly = (hub.r + 6 + hub.lh + 10 + 2) * 2;
    let grow = Math.max(1, 1.04 * Math.sqrt((lx / a0) * (lx / a0) + (ly / b0) * (ly / b0)));
    for (let i = 0; i < 40; i++, grow *= 1.03) {
        const out = ringAt(n, a0 * grow, b0 * grow);
        if (!out.some(q => ringHitsHub(q[0] / 2, q[1] / 2, hub)))
            return out;
    }
    return ringAt(n, a0 * grow, b0 * grow);
}

// does an overview dot at (x, y), with its name pointing away, touch its category's circle or name?
function ringHitsHub(x, y, hub) {
    const b = [x - 6, y - 10, x + 6, y + 9];      // the dot and the height of its line
    const label = [-hub.lw / 2 - 3, hub.r + 5, hub.lw / 2 + 3, hub.r + 6 + hub.lh];
    return circleOut(b, 0, 0, hub.r + 10) !== null || boxOut(b, label) !== null;
}

function ringAt(n, a, b) {
    const step = 2 * Math.PI / n;
    const nr = Math.ceil(n / 2), nl = n - nr;
    // the top and bottom dot of a side stay half a step away from the middle line
    const ymax = b * Math.cos(step / 2);
    const out = new Array(n);
    // each side's places from top to bottom: the right side clockwise, the left side the other way
    const right = Array.from({ length: nr }, (_, i) => i);
    const left = Array.from({ length: nl }, (_, i) => n - 1 - i);
    for (const [side, sign] of [[right, 1], [left, -1]]) {
        const ys = spaced(side.map(k => -b * Math.cos((k + 0.5) * step)), RING_LINE, -ymax, ymax);
        side.forEach((k, i) => {
            const v = ys[i] / b;
            out[k] = [sign * a * Math.sqrt(Math.max(0, 1 - v * v)), ys[i]];
        });
    }
    return out;
}

// Heights as close to want (ascending) as they can be, least squares, with at least gap between
// neighbours and all within lo..hi (pool adjacent violators on want[i] - i * gap).
function spaced(want, gap, lo, hi) {
    const blocks = [];
    for (let i = 0; i < want.length; i++) {
        blocks.push({ sum: want[i] - i * gap, n: 1 });
        while (blocks.length > 1) {
            const p = blocks[blocks.length - 2], q = blocks[blocks.length - 1];
            if (p.sum / p.n <= q.sum / q.n)
                break;
            p.sum += q.sum;
            p.n += q.n;
            blocks.pop();
        }
    }
    const top = hi - (want.length - 1) * gap, out = [];
    for (const bl of blocks)
        for (let j = 0; j < bl.n; j++)
            out.push(Math.max(lo, Math.min(top, bl.sum / bl.n)) + out.length * gap);
    return out;
}

// The spots of one category's apps, in the order the names are read: down the right side, then
// up the left side, left to right within one line. Returns the spots' indices in that order.
function readingOrder(xs, ys, line) {
    const side = (idx, down) => {
        idx.sort((i, j) => down ? ys[i] - ys[j] : ys[j] - ys[i]);
        const out = [];
        for (let s = 0; s < idx.length;) {
            let e = s + 1;
            while (e < idx.length && Math.abs(ys[idx[e]] - ys[idx[s]]) <= line * 0.7)
                e++;
            out.push(...idx.slice(s, e).sort((i, j) => xs[i] - xs[j]));
            s = e;
        }
        return out;
    };
    const right = [], left = [];
    for (let i = 0; i < xs.length; i++)
        (xs[i] < 0 ? left : right).push(i);
    return side(right, true).concat(side(left, false));
}

// The spots by height: down the right side, then up the left (a braid zig-zags between its rows).
function heightOrder(xs, ys) {
    const right = [], left = [];
    for (let i = 0; i < xs.length; i++)
        (xs[i] < 0 ? left : right).push(i);
    return right.sort((i, j) => ys[i] - ys[j]).concat(left.sort((i, j) => ys[j] - ys[i]));
}

// The spots of a ring, clockwise from 12 o'clock: the way a ring is read.
function clockOrder(xs, ys) {
    const clock = i => (Math.atan2(xs[i], -ys[i]) + 2 * Math.PI) % (2 * Math.PI);
    return xs.map((x, i) => i).sort((i, j) => clock(i) - clock(j));
}

// Hand the spots the apps of A now stand on out again, A-Z in reading order (A is alphabetical);
// ring: round it clockwise instead; "braid": by height, each spot keeping its name side sk.
function redeal(A, xk, yk, line, ring, sk) {
    const xs = A.map(a => a[xk]), ys = A.map(a => a[yk]), ss = sk ? A.map(a => a[sk]) : null;
    const o = ring === "braid" ? heightOrder(xs, ys) : ring ? clockOrder(xs, ys) : readingOrder(xs, ys, line);
    for (let k = 0; k < A.length; k++) {
        A[k][xk] = xs[o[k]];
        A[k][yk] = ys[o[k]];
        if (ss) A[k][sk] = ss[o[k]];        // a braid's spot keeps its name side
    }
}

function sideFor(a, ox) {
    if (ox > 6) a.side = 1;
    else if (ox < -6) a.side = -1;
}

WorkerScript.onMessage = function (m) {
    const t0 = Date.now();
    const G = m.geo;
    const all = [], big = [], springs = [], cats = [];
    const hub = { x: m.cx, y: m.cy, vx: 0, vy: 0, q: 7, hx: m.cx, hy: m.cy };
    all.push(hub);
    big.push(hub);
    const n = m.cats.length;

    // ---- 1. dots only
    for (let i = 0; i < n; i++) {
        const mc = m.cats[i];
        const a = -Math.PI / 2 + i * 2 * Math.PI / n;
        const c = { x: m.cx + Math.cos(a) * 760, y: m.cy + Math.sin(a) * 420, vx: 0, vy: 0, q: 5, apps: [],
                    r: mc.r, lw: mc.lw, lwOpen: mc.lwOpen };
        c.hx = c.x;
        c.hy = c.y;
        all.push(c);
        big.push(c);
        cats.push(c);
        springs.push([hub, c, 480, 0.08]);
        const hubParts = { r: mc.r, lw: mc.lw, lh: G.catLabelH, lwOpen: mc.lwOpen, lhOpen: G.catLabelHOpen };
        const S = places(mc.w.length, OVERVIEW, hubParts, mc.w), F = places(mc.w.length, 1, hubParts, mc.w);
        c.ring = mc.w.length >= RING_MIN;
        c.braid = mc.w.length >= BRAID_MIN;
        c.deal = c.braid ? "braid" : c.ring;            // how its spots are dealt out A-Z
        for (let k = 0; k < mc.w.length; k++) {
            const d = Math.sqrt(S[k][0] * S[k][0] + S[k][1] * S[k][1]);
            const p = { x: c.x + S[k][0], y: c.y + S[k][1], vx: 0, vy: 0, q: 1, cat: c, w: mc.w[k],
                        sx: S[k][0], sy: S[k][1], side: S[k][2], fx: F[k][0], fy: F[k][1], fside: F[k][2] };
            c.apps.push(p);
            all.push(p);
            springs.push([c, p, d, 0.25]);
        }
    }

    const x0 = 40, x1 = m.width - 40, y0 = 260, y1 = m.height - 70;
    let alpha = 1;
    for (let t = 0; t < 200; t++) {
        const K = 1200 * alpha;
        for (let i = 0; i < all.length; i++) {
            const p = all[i];
            for (let j = i + 1; j < all.length; j++) {
                const o = all[j];
                let dx = o.x - p.x, dy = o.y - p.y;
                const d2 = dx * dx + dy * dy + 1;
                if (d2 > 62500)
                    continue;
                const f = K * p.q * o.q / (d2 * Math.sqrt(d2));
                dx *= f;
                dy *= f;
                p.vx -= dx; p.vy -= dy; o.vx += dx; o.vy += dy;
            }
        }
        for (const sp of springs) {
            const p = sp[0], o = sp[1], dx = o.x - p.x, dy = o.y - p.y, d = Math.sqrt(dx * dx + dy * dy) || 1;
            const k = (d - sp[2]) / d * sp[3] * alpha * 0.5;
            p.vx += dx * k; p.vy += dy * k; o.vx -= dx * k; o.vy -= dy * k;
        }
        for (const p of big) {
            const k = p === hub ? 0.1 : 0.05;
            p.vx += (p.hx - p.x) * k;
            p.vy += (p.hy - p.y) * k;
        }
        for (const p of all) {
            p.vx *= 0.6; p.vy *= 0.6;
            p.x = Math.max(x0, Math.min(x1, p.x + p.vx));
            p.y = Math.max(y0, Math.min(y1, p.y + p.vy));
        }
        alpha *= 0.978;
    }

    // ---- 2. names in the overview
    const apps = [];
    for (const c of cats) {
        c.px = c.x;                 // where step 1 put it: a weak pull back keeps the shape
        c.py = c.y;
        for (const a of c.apps) {           // a ring starts exactly on its places
            a.ox = c.ring ? a.sx : a.x - c.x;
            a.oy = c.ring ? a.sy : a.y - c.y;
        }
        redeal(c.apps, "ox", "oy", G.lineH, c.deal, c.braid ? "side" : null);   // step 1 pushed dots past each other
        for (const a of c.apps) {
            a.tx = a.ox;
            a.ty = a.oy;
            if (!c.braid) a.side = a.ox < 0 ? -1 : 1;
            apps.push(a);
        }
    }
    const box = a => appBox(a.cat.x + a.ox, a.cat.y + a.oy, a.w, a.side, G.lineH, false);
    const labelBox = (c, open) => {
        const w = open ? c.lwOpen : c.lw, h = open ? G.catLabelHOpen : G.catLabelH;
        return [c.x - w / 2 - 3, c.y + c.r + 5, c.x + w / 2 + 3, c.y + c.r + 6 + h];
    };
    // move app a by (dx, dy): its own share, and the rest moves its whole category
    const moveApp = (a, d, own) => {
        a.ox += d[0] * own; a.oy += d[1] * own;
        a.cat.x += d[0] * (1 - own); a.cat.y += d[1] * (1 - own);
    };
    // ROUNDS at most; the first SETTLE of them pull back towards the places
    let overlaps = 0;
    const settle = (ROUNDS, SETTLE) => {
        for (let t = 0; t < ROUNDS; t++) {
            const pull = t < SETTLE ? 0.04 * (1 - t / SETTLE) : 0;
            overlaps = 0;
            // apps against apps: sweep along x
            const B = apps.map(a => ({ a: a, b: box(a) }));
            B.sort((p, q) => p.b[0] - q.b[0]);
            for (let i = 0; i < B.length; i++) {
                const A = B[i];
                for (let j = i + 1; j < B.length && B[j].b[0] < A.b[2] + 12; j++) {
                    if (B[j].b[1] > A.b[3] + 12 || B[j].b[3] < A.b[1] - 12)
                        continue;           // far apart vertically (boxes from the start of this round)
                    const o = B[j].a, ba = box(A.a), bo = box(o);
                    const d = boxOut(ba, bo);
                    if (!d) continue;
                    overlaps++;
                    const own = A.a.cat === o.cat ? 1 : 0.5;
                    moveApp(A.a, [d[0] / 2, d[1] / 2], own);
                    moveApp(o, [-d[0] / 2, -d[1] / 2], own);
                }
            }
            // apps against categories (circle and name), the centre and the favourites
            for (const a of apps) {
                const ax = a.cat.x + a.ox, ay = a.cat.y + a.oy;
                for (const c of cats) {
                    // too far away to touch this category's circle or name
                    if (Math.abs(ax - c.x) > c.r + a.w + c.lw / 2 + 50 || Math.abs(ay - c.y) > c.r + 80)
                        continue;
                    let d = circleOut(box(a), c.x, c.y, c.r + 10);
                    if (d) {
                        overlaps++;
                        if (c === a.cat) moveApp(a, d, 1);
                        else { moveApp(a, [d[0] / 2, d[1] / 2], 0.5); c.x -= d[0] / 2; c.y -= d[1] / 2; }
                    }
                    d = boxOut(box(a), labelBox(c, false));
                    if (d) {
                        overlaps++;
                        if (c === a.cat) moveApp(a, d, 1);
                        else { moveApp(a, [d[0] / 2, d[1] / 2], 0.5); c.x -= d[0] / 2; c.y -= d[1] / 2; }
                    }
                }
                const d = ellipseOut(box(a), m.cx, m.cy, G.favA, G.favB);
                if (d) { overlaps++; moveApp(a, d, 0.5); }
            }
            // categories against each other: circle with name as one box
            for (let i = 0; i < cats.length; i++)
                for (let j = i + 1; j < cats.length; j++) {
                    const c = cats[i], o = cats[j];
                    const bc = [c.x - c.r - 12, c.y - c.r - 12, c.x + c.r + 12, labelBox(c, false)[3]];
                    const bo = [o.x - o.r - 12, o.y - o.r - 12, o.x + o.r + 12, labelBox(o, false)[3]];
                    const d = boxOut(bc, bo);
                    if (!d) continue;
                    overlaps++;
                    c.x += d[0] / 2; c.y += d[1] / 2; o.x -= d[0] / 2; o.y -= d[1] / 2;
                }
            // pull back towards the spiral and the categories' places, and stay on screen
            for (const a of apps) {
                a.ox += (a.tx - a.ox) * pull;
                a.oy += (a.ty - a.oy) * pull;
                if (!a.cat.braid) sideFor(a, a.ox);
            }
            for (const c of cats) {
                c.x += (c.px - c.x) * pull * 0.25;
                c.y += (c.py - c.y) * pull * 0.25;
                // its circle and name inside x0..x1, y0..y1 and its apps' names on screen: the whole
                // category moves, as names pushed back one by one jam against the edge
                const cb = [c.x - c.r - 4, c.y - c.r - 4, c.x + c.r + 4, labelBox(c, false)[3]];
                const lo = [x0 - cb[0], y0 - cb[1]], hi = [x1 - cb[2], y1 - cb[3]];
                for (const a of c.apps) {
                    const b = box(a);
                    lo[0] = Math.max(lo[0], 20 - b[0]);
                    lo[1] = Math.max(lo[1], y0 - 20 - b[1]);
                    hi[0] = Math.min(hi[0], m.width - 20 - b[2]);
                    hi[1] = Math.min(hi[1], m.height - 50 - b[3]);
                }
                const shift = k => lo[k] > hi[k] ? (lo[k] + hi[k]) / 2 : Math.max(lo[k], Math.min(hi[k], 0));
                c.x += shift(0);
                c.y += shift(1);
            }
            for (const a of apps) {         // only for a category too big for the screen
                const b = box(a);
                if (b[0] < 20) a.ox += 20 - b[0];
                if (b[2] > m.width - 20) a.ox -= b[2] - (m.width - 20);
                if (b[1] < y0 - 20) a.oy += y0 - 20 - b[1];
                if (b[3] > m.height - 50) a.oy -= b[3] - (m.height - 50);
            }
            if (t > SETTLE && overlaps === 0)
                break;
        }
    };
    settle(500, 160);
    for (let r = 0; r < 2; r++) {   // the passes moved dots past each other: deal the spots out again
        for (const c of cats)
            redeal(c.apps, "ox", "oy", G.lineH, c.deal, c.braid ? "side" : null);
        for (const a of apps) {
            a.tx = a.ox;
            a.ty = a.oy;
            if (!a.cat.braid) a.side = a.ox < 0 ? -1 : 1;
        }
        settle(300, 0);
    }

    // ---- 3. names in each opened category (alone on screen: only its own parts matter)
    for (const c of cats) {
        const A = c.apps;
        const fbox = a => appBox(a.fx, a.fy, a.w, a.fside, G.lineH, true);
        const circle = c.r + 16, lw = c.lwOpen, lab = [-lw / 2 - 3, c.r + 5, lw / 2 + 3, c.r + 6 + G.catLabelHOpen];
        const resolve = (rounds, pullRounds) => {
            for (const a of A) {
                a.tfx = a.fx;
                a.tfy = a.fy;
                if (!c.braid) a.fside = a.fx < 0 ? -1 : 1;
            }
            for (let t = 0; t < rounds; t++) {
                const pull = t < pullRounds ? 0.04 * (1 - t / pullRounds) : 0;
                let hits = 0;
                for (let i = 0; i < A.length; i++)
                    for (let j = i + 1; j < A.length; j++) {
                        if (Math.abs(A[i].fy - A[j].fy) > 40 || Math.abs(A[i].fx - A[j].fx) > A[i].w + A[j].w + 60)
                            continue;
                        const d = boxOut(fbox(A[i]), fbox(A[j]));
                        if (!d) continue;
                        hits++;
                        A[i].fx += d[0] / 2; A[i].fy += d[1] / 2; A[j].fx -= d[0] / 2; A[j].fy -= d[1] / 2;
                    }
                for (const a of A) {
                    let d = circleOut(fbox(a), 0, 0, circle);
                    if (d) { hits++; a.fx += d[0]; a.fy += d[1]; }
                    d = boxOut(fbox(a), lab);
                    if (d) { hits++; a.fx += d[0]; a.fy += d[1]; }
                    a.fx += (a.tfx - a.fx) * pull;
                    a.fy += (a.tfy - a.fy) * pull;
                    if (!c.braid) {         // a braid's names keep their sides
                        if (a.fx > 6) a.fside = 1;
                        else if (a.fx < -6) a.fside = -1;
                    }
                }
                if (t > pullRounds && hits === 0)
                    break;
            }
        };
        resolve(400, 120);
        for (let r = 0; r < 2; r++) {
            redeal(A, "fx", "fy", G.lineH, c.deal, c.braid ? "fside" : null);
            resolve(200, 0);
        }
        const ext = { l: -circle, t: -circle, r: circle, b: lab[3] };
        for (const a of A) {
            const b = fbox(a);
            ext.l = Math.min(ext.l, b[0]); ext.t = Math.min(ext.t, b[1]);
            ext.r = Math.max(ext.r, b[2]); ext.b = Math.max(ext.b, b[3]);
        }
        c.fext = ext;
    }

    WorkerScript.sendMessage({
        serial: m.serial,
        ms: Date.now() - t0,
        overlaps: overlaps,
        cats: cats.map(c => ({
            x: c.x, y: c.y, fext: c.fext,
            apps: c.apps.map(p => ({ ox: p.ox, oy: p.oy, side: p.side, fx: p.fx, fy: p.fy, fside: p.fside }))
        }))
    });
};
