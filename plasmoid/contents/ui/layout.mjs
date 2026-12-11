/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/

// Lays the graph out once, off the GUI thread. The categories start on an ellipse around the
// centre, each app on a spiral around its category; a short force simulation then pushes
// everything apart so nothing overlaps. Coordinates are in the graph's world space.
//
// In:  { serial, counts: [apps per category], width, height, cx, cy }
// Out: { serial, ms, cats: [{ x, y, apps: [{ ox, oy, fx, fy }] }] }
//      ox/oy: the app's place relative to its category in the overview;
//      fx/fy: its place when the category is opened (wider rings).

WorkerScript.onMessage = function (m) {
    const t0 = Date.now();
    const all = [], big = [], springs = [], cats = [];
    const hub = { x: m.cx, y: m.cy, vx: 0, vy: 0, q: 7, hx: m.cx, hy: m.cy };
    all.push(hub);
    big.push(hub);
    const n = m.counts.length;
    for (let i = 0; i < n; i++) {
        const a = -Math.PI / 2 + i * 2 * Math.PI / n;
        const c = { x: m.cx + Math.cos(a) * 760, y: m.cy + Math.sin(a) * 420, vx: 0, vy: 0, q: 5, apps: [] };
        c.hx = c.x;
        c.hy = c.y;
        all.push(c);
        big.push(c);
        cats.push(c);
        springs.push([hub, c, 480, 0.08]);
        for (let k = 0; k < m.counts[i]; k++) {
            const g = k * 2.39996, d = 52 + 18 * Math.sqrt(k + 1), fd = 120 + 40 * Math.sqrt(k + 1);
            const p = { x: c.x + Math.cos(g) * d, y: c.y + Math.sin(g) * d, vx: 0, vy: 0, q: 1,
                        fx: Math.cos(g) * fd, fy: Math.sin(g) * fd * 0.8 };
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

    WorkerScript.sendMessage({
        serial: m.serial,
        ms: Date.now() - t0,
        cats: cats.map(c => ({
            x: c.x, y: c.y,
            apps: c.apps.map(p => ({ ox: p.x - c.x, oy: p.y - c.y, fx: p.fx, fy: p.fy }))
        }))
    });
};
