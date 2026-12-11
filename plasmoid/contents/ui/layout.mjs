/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/

// Lays the graph out once, off the GUI thread. Coordinates are in the graph's world space.
//
// 1. The categories start on an ellipse around the centre, each app on a spiral around its
//    category, handed out A-Z the way the names are read; a short force simulation pushes the
//    dots apart.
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

// The places round a category for its n apps (alphabetical), relative to it, each [x, y, distance]:
// a spiral outwards from 12 o'clock, handed out the way the names are read, down the right side and
// then up the left side (by height, not by angle: names stand beside their dots). open: the wider
// places of an opened category, with its bigger icons: with RING_MIN apps or more they close a ring
// round it, as small as the spiral's start, wider where they would stand closer than its spacing.
// The ring starts half a step past 12 o'clock: A just right of the top and Z just left of it, their
// names pointing away from each other.
function places(n, open) {
    const s = open ? { r0: 140, ring: 66, arc: 58 } : { r0: 64, ring: 40, arc: 30 };
    const out = [];
    let th = 0;
    for (let k = 0; k < n; k++) {
        const r = s.r0 + s.ring * th / (2 * Math.PI);
        out.push([Math.cos(th - Math.PI / 2) * r, Math.sin(th - Math.PI / 2) * r, r]);
        th += s.arc / r;
    }
    if (open && n >= RING_MIN) {
        const R = Math.max(s.r0, n * s.arc / (2 * Math.PI));
        for (let k = 0; k < n; k++) {
            const a = -Math.PI / 2 + (k + 0.5) * 2 * Math.PI / n;
            out[k] = [Math.cos(a) * R, Math.sin(a) * R, R];
        }
    }
    const key = p => p[0] >= 0 ? p[1] : 1e6 - p[1];
    out.sort((p, q) => key(p) - key(q));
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

// The spots of a ring, clockwise from 12 o'clock: the way a ring is read.
function clockOrder(xs, ys) {
    const clock = i => (Math.atan2(xs[i], -ys[i]) + 2 * Math.PI) % (2 * Math.PI);
    return xs.map((x, i) => i).sort((i, j) => clock(i) - clock(j));
}

// Hand the spots the apps of A now stand on out again, A-Z in reading order (A is alphabetical);
// ring: round it clockwise instead.
function redeal(A, xk, yk, line, ring) {
    const xs = A.map(a => a[xk]), ys = A.map(a => a[yk]);
    const o = ring ? clockOrder(xs, ys) : readingOrder(xs, ys, line);
    for (let k = 0; k < A.length; k++) {
        A[k][xk] = xs[o[k]];
        A[k][yk] = ys[o[k]];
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
        const S = places(mc.w.length, false), F = places(mc.w.length, true);
        for (let k = 0; k < mc.w.length; k++) {
            const d = S[k][2];
            const p = { x: c.x + S[k][0], y: c.y + S[k][1], vx: 0, vy: 0, q: 1, cat: c, w: mc.w[k],
                        fx: F[k][0], fy: F[k][1] * 0.8 };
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
        for (const a of c.apps) {
            a.ox = a.x - c.x;
            a.oy = a.y - c.y;
        }
        redeal(c.apps, "ox", "oy", G.lineH);   // step 1 pushed dots past each other
        for (const a of c.apps) {
            a.tx = a.ox;
            a.ty = a.oy;
            a.side = a.ox < 0 ? -1 : 1;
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
                sideFor(a, a.ox);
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
            redeal(c.apps, "ox", "oy", G.lineH);
        for (const a of apps) {
            a.tx = a.ox;
            a.ty = a.oy;
            a.side = a.ox < 0 ? -1 : 1;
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
                a.fside = a.fx < 0 ? -1 : 1;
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
                    if (a.fx > 6) a.fside = 1;
                    else if (a.fx < -6) a.fside = -1;
                }
                if (t > pullRounds && hits === 0)
                    break;
            }
        };
        resolve(400, 120);
        for (let r = 0; r < 2; r++) {
            redeal(A, "fx", "fy", G.lineH, A.length >= RING_MIN);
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
