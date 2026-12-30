/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick
import QtQuick.Shapes
import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.components as KirigamiComponents

// The graph: the user in the centre, the categories around it, every app as a dot around its
// category, the favourites on a ring between centre and categories.
//
// Physics (WAKE-UP): a dot that has to move gets its own spring back to its place; dots within
// pushRadius of the dragged node also push each other. Settled dots sleep and cost nothing.
// The physics runs in fixed steps of 1/165 s, so it feels the same on every screen.
//
// All motion (physics, zoom, the opening burst) runs in one frame loop that is driven by the
// window's own frame swaps. Qt Quick's own animations are not used for it: inside the Plasma
// shell Qt can pace them by the refresh rate of a different screen. With nothing moving, the
// loop stops and the graph costs nothing.
Item {
    id: g

    // ---- set by Fuwa.qml
    property Window win: null
    property string fontFamily: "monospace"
    property color accent: "#8b6cf0"
    property bool dotNames: true
    property string userName: ""
    property url userFace: ""
    property real speed: 1                  // KDE's animation speed: 1 = normal, 0 = no animations
    property var highlight: null            // while searching: { storageId: true } of the matches
    property bool animateChanges: false     // Fuwa is on screen: a new model shows as motion
    readonly property bool pressed: mouse.pressed

    signal launchRequested(var entry)
    signal contextRequested(var entry, real x, real y)
    signal categoryContextRequested(var entry, real x, real y)
    signal emptyContextRequested(real x, real y)
    signal closeRequested()
    signal hubClicked()
    signal built()                          // a new graph is there; its icons are not drawn yet

    // ---- world space: the layout is made for this size and scaled to the screen
    readonly property real worldW: 2560
    readonly property real worldH: 1440
    readonly property real cx: worldW / 2
    readonly property real cy: worldH / 2 + 50
    readonly property real pushRadius: 350
    readonly property real stepMs: 1000 / 165

    // ---- view (zoom and pan); the frame loop moves view* towards goal*
    property real viewS: 1
    property real viewX: 0
    property real viewY: 0
    property real goalS: 1
    property real goalX: 0
    property real goalY: 0
    property real viewTau: 70               // ms; how quickly the view follows its goal
    readonly property real fitS: Math.min(width / worldW, height / worldH)
    readonly property real zoomRel: fitS > 0 ? viewS / fitS : 1
    // dots turn into icons between 1.5x and 2x
    readonly property real iconT: Math.max(0, Math.min(1, (zoomRel - 1.5) / 0.5))
    // the size of an app's icon in the overview (full size 30, see build)
    property real overviewIcon: 30
    readonly property bool zoomed: goalS > fitS * 1.01
    // The view shows the whole graph (no zoom by the user). A new screen size then fits it again;
    // "zoomed" can not tell, because the fitted scale itself changes with the size.
    property bool fitted: true

    // ---- state
    property var sim: null
    property var focusCat: null             // the opened category (a sim node) or null
    property real burstS: 1                 // opening burst: the graph grows out of the centre
    property real burstO: 1
    property var tweens: []
    property bool hot: false                // physics running
    property bool looping: false
    property double lastT: 0
    property double acc: 0
    property var hoverNode: null

    // ---- numbers for the debug overlay
    property bool collectStats: false
    property int statFrames: 0
    property real statPhysMs: 0
    property int statSteps: 0
    property int statAwake: 0
    property int statPush: 0
    property string statsText: ""

    // ------------------------------------------------------------------ model and layout
    property var pendingModel: null
    property int layoutSerial: 0

    function setModel(m): void {
        if (keepGraph(m)) return;
        pendingModel = m;
        layoutSerial++;
        if (animateChanges && sim) updateFavourites(m);
        // the layout keeps the names apart, so it gets their sizes (fonts as in the delegates below)
        layoutWorker.sendMessage({
            serial: layoutSerial, width: worldW, height: worldH, cx: cx, cy: cy,
            geo: { lineH: Math.ceil(fmApp.height), catLabelH: Math.ceil(fmCat.height),
                   catLabelHOpen: Math.ceil(fmCatOpen.height), favA: 350, favB: 215 },
            cats: m.cats.map(c => ({ r: catRadius(c.apps.length), lw: fmCat.advanceWidth(c.name),
                                     lwOpen: fmCatOpen.advanceWidth(c.name),
                                     w: c.apps.map(a => fmApp.advanceWidth(a.name)) }))
        });
    }
    // KDE's menu often reports a change that changes nothing Fuwa shows. The graph then stays as it is
    // (drawn and ready) and only takes over the new entries, which know the new rows of the models.
    property string builtKey: ""
    function modelKey(m): string {
        const part = e => [e.id, e.name, e.icon, e.desc, e.color || ""];
        return JSON.stringify([m.cats.map(c => [c.name, c.icon, c.color, c.apps.map(part)]),
                               m.favs.map(f => part(f).concat(f.catIdx))]);
    }
    function keepGraph(m): bool {
        const key = modelKey(m);
        if (!sim || key !== builtKey) return false;
        layoutSerial++;                     // a layout still being worked out is for an older menu
        sim.cats.forEach((c, i) => {
            c.entry = m.cats[i];
            const byId = {};
            for (const a of m.cats[i].apps) byId[a.id] = a;
            for (const p of c.apps) {
                p.entry = byId[p.entry.id] || p.entry;
                p.item.isNew = p.entry.isNew;
            }
        });
        const favs = {};
        for (const f of m.favs) favs[f.id] = f;
        for (const n of sim.favs) n.entry = favs[n.entry.id] || n.entry;
        return true;
    }
    FontMetrics { id: fmApp; font.family: g.fontFamily; font.pixelSize: 13 }
    FontMetrics { id: fmFav; font.family: g.fontFamily; font.pixelSize: 12 }
    FontMetrics { id: fmCat; font.family: g.fontFamily; font.pixelSize: 20; font.bold: true }
    FontMetrics { id: fmCatOpen; font.family: g.fontFamily; font.pixelSize: 24; font.bold: true }

    WorkerScript {
        id: layoutWorker
        source: "layout.mjs"
        onMessage: msg => {
            if (msg.serial === g.layoutSerial)
                g.build(g.pendingModel, msg);
        }
    }

    function catRadius(n) { return 22 + Math.sqrt(n) * 4.2; }

    function build(m, lay): void {
        const before = animateChanges && sim ? snapshot() : null;
        builtKey = modelKey(m);
        cancelMorphs("item");
        stopDrawingIcons();
        iconsDrawn = false;
        destroyItems();
        focusCat = null;
        hot = false;                        // the new graph starts at rest
        const s = { big: [], cats: [], apps: [], favs: [], clusters: [], dots: [],
                    alpha: 0, alphaTarget: 0, drag: null, awakeList: [] };
        const hub = { kind: 0, x: cx, y: cy, vx: 0, vy: 0, q: 7, hx: cx, hy: cy, apps: [] };
        s.hub = hub;
        s.big.push(hub); s.clusters.push(hub);
        for (let i = 0; i < m.cats.length; i++) {
            const mc = m.cats[i], lc = lay.cats[i];
            const c = { kind: 1, entry: mc, x: lc.x, y: lc.y, hx: lc.x, hy: lc.y, vx: 0, vy: 0, q: 5,
                        r: catRadius(mc.apps.length), fext: lc.fext, apps: [] };
            s.big.push(c); s.cats.push(c); s.clusters.push(c);
            for (let k = 0; k < mc.apps.length; k++) {
                const l = lc.apps[k];
                const p = { kind: 2, entry: mc.apps[k], cat: c, ox: l.ox, oy: l.oy, fx: l.fx, fy: l.fy,
                            side: l.side, fside: l.fside,
                            sx: l.ox, sy: l.oy, x: c.x + l.ox, y: c.y + l.oy, vx: 0, vy: 0, q: 1, awake: false };
                c.apps.push(p); s.apps.push(p); s.dots.push(p);
            }
        }
        for (const sp of favouriteSpots(m.favs, f => f.catIdx >= 0 ? s.cats[f.catIdx] : null)) {
            const n = favNode(sp, hub);
            hub.apps.push(n); s.favs.push(n); s.dots.push(n);
        }
        // In the overview the apps sit closer than in an opened category, too close in a ring for
        // full-size icons. Every overview icon gets the room the tightest two neighbours leave (two
        // squares touch when they are nearer than their size both across and down), less 2 px and at
        // most the full 30: so no icon ever covers another, and a hover never re-stacks them.
        let room = 32;
        for (const c of s.cats)
            for (let i = 0; i < c.apps.length; i++)
                for (let j = i + 1; j < c.apps.length; j++) {
                    const a = c.apps[i], b = c.apps[j];
                    room = Math.min(room, Math.max(Math.abs(a.ox - b.ox), Math.abs(a.oy - b.oy)));
                }
        overviewIcon = Math.max(12, Math.floor(room - 2));
        sim = s;
        createItems();
        applyHighlight();
        if (before) morphFrom(before);
        if (animateChanges) drawIconsSoon();
        built();
    }

    // Favourites sit on a ring a third of the way from the centre to the categories, each in the
    // direction of its own category. Where several want the same spot they slide along the ring.
    // catOf(favourite entry): its category's node, or null. Returns [{ entry, x, y }], relative to
    // the centre.
    function favouriteSpots(favs, catOf) {
        const a = 760 / 3, b = 420 / 3;
        const list = favs.map(f => {
            const c = catOf(f);
            const t = c ? Math.atan2((c.hy - cy) / 420, (c.hx - cx) / 760) : Math.PI / 2;
            return { entry: f, target: t, t: t, w: Math.max(44, fmFav.advanceWidth(f.name)) };
        });
        list.sort((p, q) => p.target - q.target);
        const pos = t => [a * Math.cos(t), b * Math.sin(t)];
        for (let it = 0; it < 400; it++) {
            let moved = false;
            for (let i = 0; i < list.length; i++) {
                for (let j = i + 1; j < list.length; j++) {
                    const p = pos(list[i].t), q = pos(list[j].t);
                    if (Math.abs(p[0] - q[0]) < (list[i].w + list[j].w) / 2 + 12 && Math.abs(p[1] - q[1]) < 66) {
                        let d = list[j].t - list[i].t;
                        while (d > Math.PI) d -= 2 * Math.PI;
                        while (d < -Math.PI) d += 2 * Math.PI;
                        const step = d >= 0 ? 0.012 : -0.012;
                        list[i].t -= step;
                        list[j].t += step;
                        moved = true;
                    }
                }
            }
            for (const f of list) {
                let d = f.target - f.t;
                while (d > Math.PI) d -= 2 * Math.PI;
                while (d < -Math.PI) d += 2 * Math.PI;
                f.t += d * 0.01;
            }
            if (!moved && it > 40)
                break;
        }
        return list.map(f => { const p = pos(f.t); return { entry: f.entry, x: p[0], y: p[1] }; });
    }
    function favNode(sp, hub) {
        return { kind: 3, entry: sp.entry, cat: hub, ox: sp.x, oy: sp.y, sx: sp.x, sy: sp.y,
                 x: cx + sp.x, y: cy + sp.y, vx: 0, vy: 0, q: 2, awake: false };
    }

    // ------------------------------------------------------------------ changes while on screen
    // A new favourite comes out of the centre to its place on the ring, a removed one goes back
    // into the centre and vanishes, the others slide along the ring: at once (updateFavourites).
    // The categories follow when the new layout is ready, about half a second later (build, then
    // morphFrom): their dots glide from where they were to their new places, an app that is back
    // from the favourites grows in. These motions keep their length whatever KDE's animation
    // speed is (only "animations off" makes them instant), so they stay visible.
    readonly property int morphMs: 450

    function updateFavourites(m): void {
        const s = sim, byName = {}, old = {};
        builtKey = "";                      // not what was built any more
        for (const c of s.cats) byName[c.entry.name] = c;
        for (const f of s.favs) old[f.entry.id] = f;
        const spots = favouriteSpots(m.favs, f => f.catIdx >= 0 ? byName[m.cats[f.catIdx].name] || null : null);
        const next = [], slide = [], born = [], leaving = [];
        for (const sp of spots) {
            let n = old[sp.entry.id];
            if (n) {
                delete old[sp.entry.id];
                n.entry = sp.entry;
                n.ox = n.sx = sp.x; n.oy = n.sy = sp.y;
                slide.push({ item: n.item, x0: n.item.x, y0: n.item.y, x1: sp.x, y1: sp.y });
            } else {
                n = favNode(sp, s.hub);
                makeFavItem(n);
                born.push({ item: n.item, x0: 0, y0: 0, x1: sp.x, y1: sp.y, s0: 0.4, s1: 1, f0: 0, f1: 1, edge: n.edge });   // from under the avatar
                // its dot in its category shrinks away; the new layout leaves it out
                const d = s.apps.find(p => p.entry.id === sp.entry.id);
                if (d) {
                    leaving.push({ item: d.item, x0: d.item.x, y0: d.item.y, x1: d.item.x, y1: d.item.y,
                                   s0: d.item.scale, s1: 0, f0: d.item.fade, f1: 0, edge: d.edge });
                    dropNodes(new Set([d]));
                }
            }
            next.push(n);
        }
        const gone = new Set(Object.values(old));
        for (const n of gone) {
            n.item.parent = ghostLayer;
            n.edge.parent = ghostLayer;
            const item = n.item, edge = n.edge;
            morph([{ item: item, x0: item.x, y0: item.y, x1: 0, y1: 0, s0: item.scale, s1: 0.3, f0: item.fade, f1: 0, edge: edge }],
                  morphMs, inCubic, () => { edge.destroy(); item.destroy(50); }, "ghost");   // the line first: it binds to the item
        }
        s.favs = next;
        s.hub.apps = next;
        s.dots = s.apps.concat(next);
        dropNodes(gone);
        morph(slide, morphMs, outCubic);
        morph(born, morphMs + 100, outBack);
        morph(leaving, 250, outCubic);
        applyHighlight();
    }

    // take nodes out of the physics and the hit test
    function dropNodes(set): void {
        if (!set.size) return;
        const s = sim, keep = p => !set.has(p);
        s.apps = s.apps.filter(keep);
        s.dots = s.dots.filter(keep);
        s.awakeList = s.awakeList.filter(keep);
        for (const c of s.cats) c.apps = c.apps.filter(keep);
        if (hoverNode && set.has(hoverNode)) setHover(null);
    }

    // where everything is drawn right now, by category name and app id
    function snapshot() {
        const out = { cats: {}, apps: {}, favs: {} };
        const at = it => ({ x: it.x, y: it.y, s: it.scale, f: it.fade });
        for (const c of sim.cats) {
            out.cats[c.entry.name] = { x: c.item.x, y: c.item.y };
            for (const p of c.apps) out.apps[c.entry.name + "\n" + p.entry.id] = at(p.item);
        }
        for (const f of sim.favs) out.favs[f.entry.id] = at(f.item);
        return out;
    }

    function morphFrom(before): void {
        const moves = [], grows = [];
        for (const c of sim.cats) {
            const o = before.cats[c.entry.name];
            if (o) moves.push({ item: c.item, x0: o.x, y0: o.y, x1: c.x, y1: c.y });
            for (const p of c.apps) {
                const q = before.apps[c.entry.name + "\n" + p.entry.id];
                if (q) moves.push({ item: p.item, x0: q.x, y0: q.y, x1: p.sx, y1: p.sy, s0: q.s, s1: 1, f0: q.f, f1: 1, edge: p.edge });
                else grows.push({ item: p.item, x0: p.sx, y0: p.sy, x1: p.sx, y1: p.sy, s0: 0, s1: 1, f0: 0, f1: 1, edge: p.edge });
            }
        }
        for (const f of sim.favs) {
            const q = before.favs[f.entry.id];
            if (q) moves.push({ item: f.item, x0: q.x, y0: q.y, x1: f.sx, y1: f.sy, s0: q.s, s1: 1, f0: q.f, f1: 1, edge: f.edge });
            else grows.push({ item: f.item, x0: 0, y0: 0, x1: f.sx, y1: f.sy, s0: 0.4, s1: 1, f0: 0, f1: 1, edge: f.edge });
        }
        morph(moves, morphMs, outCubic);
        morph(grows, morphMs, outBack);
    }

    // One tween that moves a list of items: { item, x0, y0, x1, y1, and optionally s0, s1 (scale),
    // f0, f1 (fade of the item and its line) }. kind "item": cancelled when the items are rebuilt;
    // "ghost": items that leave, destroyed by done.
    function morph(list, ms, ease, done, kind): void {
        if (!list.length) { if (done) done(); return; }
        const tw = tween(0, 1, ms, ease, u => {
            for (const m of list) {
                const it = m.item;
                it.x = m.x0 + (m.x1 - m.x0) * u;
                it.y = m.y0 + (m.y1 - m.y0) * u;
                if (m.s0 !== undefined) it.scale = Math.max(0, m.s0 + (m.s1 - m.s0) * u);
                if (m.f0 !== undefined) {
                    const f = Math.max(0, Math.min(1, m.f0 + (m.f1 - m.f0) * u));
                    it.fade = f;
                    if (m.edge) m.edge.fade = f;
                }
            }
        }, done, true);
        if (tw) tw.morph = kind || "item";
    }
    function cancelMorphs(kind): void {
        tweens = tweens.filter(tw => tw.morph !== kind);
    }
    // jump every morph to its end, e.g. before the physics takes the items over
    function finishMorphs(): void {
        const left = [], finished = [];
        for (const tw of tweens) {
            if (!tw.morph) { left.push(tw); continue; }
            tw.set(tw.to);
            if (tw.done) finished.push(tw.done);
        }
        if (left.length === tweens.length) return;
        tweens = left;
        for (const done of finished) done();
    }

    // ------------------------------------------------------------------ physics pieces
    // push-apart between every pair in N that is closer than sqrt(reach2)
    function repel(N, K, reach2): void {
        const n = N.length;
        for (let i = 0; i < n; i++) {
            const p = N[i];
            for (let j = i + 1; j < n; j++) {
                const o = N[j];
                let dx = o.x - p.x, dy = o.y - p.y;
                const d2 = dx * dx + dy * dy + 1;
                if (d2 > reach2)
                    continue;
                const f = K * p.q * o.q / (d2 * Math.sqrt(d2));
                dx *= f; dy *= f;
                p.vx -= dx; p.vy -= dy; o.vx += dx; o.vy += dy;
            }
        }
    }
    function bigForces(): void {
        const s = sim, a = s.alpha, h = s.hub;
        for (const c of s.cats) {
            const dx = c.x - h.x, dy = c.y - h.y, d = Math.sqrt(dx * dx + dy * dy) || 1;
            const k = (d - 480) / d * 0.04 * a;
            h.vx += dx * k; h.vy += dy * k; c.vx -= dx * k; c.vy -= dy * k;
            c.vx += (c.hx - c.x) * 0.04; c.vy += (c.hy - c.y) * 0.04;
        }
        h.vx += (h.hx - h.x) * 0.08; h.vy += (h.hy - h.y) * 0.08;
    }
    function slotSprings(D): void {
        for (const p of D) {
            p.vx += (p.cat.x + p.sx - p.x) * 0.06;
            p.vy += (p.cat.y + p.sy - p.y) * 0.06;
        }
    }
    // returns the largest speed, so the caller knows when everything has come to rest
    function integrate(N, clamp): real {
        let maxV = 0;
        const x0 = 40, x1 = worldW - 40, y0 = 260, y1 = worldH - 70;
        for (const p of N) {
            if (p === sim.drag) { p.vx = p.vy = 0; continue; }
            p.vx *= 0.6; p.vy *= 0.6; p.x += p.vx; p.y += p.vy;
            if (clamp) { p.x = Math.max(x0, Math.min(x1, p.x)); p.y = Math.max(y0, Math.min(y1, p.y)); }
            const v = Math.abs(p.vx) + Math.abs(p.vy);
            if (v > maxV) maxV = v;
        }
        return maxV;
    }
    function wake(p): void {
        if (p.awake) return;
        p.awake = true;
        p.x = p.cat.x + p.sx; p.y = p.cat.y + p.sy; p.vx = p.vy = 0;
        sim.awakeList.push(p);
    }
    function sleepAll(): void {
        for (const p of sim.dots) {
            p.awake = false;
            p.x = p.cat.x + p.sx; p.y = p.cat.y + p.sy; p.vx = p.vy = 0;
            if (p.item) { p.item.x = p.sx; p.item.y = p.sy; }
        }
        sim.awakeList = [];
    }

    // one fixed physics step; returns true when everything is at rest
    function step(): bool {
        const s = sim, K = 1200 * s.alpha;
        let maxV = 0;
        if (focusCat) {
            const N = [focusCat].concat(focusCat.apps);
            repel(N, K, 90000);
            slotSprings(focusCat.apps);
            focusCat.vx += (focusCat.hx - focusCat.x) * 0.08;
            focusCat.vy += (focusCat.hy - focusCat.y) * 0.08;
            maxV = integrate(N, false);
            statAwake = focusCat.apps.length;
            statPush = focusCat.apps.length;
            return maxV < 0.03;
        }
        const d = s.drag, r2 = pushRadius * pushRadius;
        for (const c of s.clusters) {
            const fast = Math.abs(c.vx) + Math.abs(c.vy) > 1.5;
            for (const p of c.apps) {
                if (p.awake) continue;
                if (fast || c === d) { wake(p); continue; }
                if (d) {
                    const dx = c.x + p.sx - d.x, dy = c.y + p.sy - d.y;
                    if (dx * dx + dy * dy < r2) wake(p);
                }
            }
        }
        const A = s.awakeList, near = [];
        if (d)
            for (const p of A) {
                const dx = p.x - d.x, dy = p.y - d.y;
                if (dx * dx + dy * dy < r2) near.push(p);
            }
        repel(near.length ? near.concat(s.big) : s.big, K, 62500);
        bigForces();
        slotSprings(A);
        maxV = Math.max(integrate(s.big, true), integrate(A, true));
        // settled dots go back to sleep, snapped into their place
        const still = [];
        for (const p of A) {
            const ex = p.cat.x + p.sx - p.x, ey = p.cat.y + p.sy - p.y;
            const c = p.cat, catSlow = Math.abs(c.vx) + Math.abs(c.vy) < 0.2;
            let isNear = false;
            if (d) { const dx = p.x - d.x, dy = p.y - d.y; isNear = dx * dx + dy * dy < r2; }
            if (p !== d && !isNear && catSlow && ex * ex + ey * ey < 0.4 && Math.abs(p.vx) + Math.abs(p.vy) < 0.05) {
                p.awake = false;
                p.item.x = p.sx; p.item.y = p.sy;
            } else {
                still.push(p);
            }
        }
        s.awakeList = still;
        statAwake = still.length;
        statPush = near.length;
        return still.length === 0 && maxV < 0.03;
    }

    function writeItems(): void {
        const s = sim, h = s.hub;
        hubItem.x = h.x; hubItem.y = h.y;
        for (const c of s.cats) { c.item.x = c.x; c.item.y = c.y; }
        for (const p of s.awakeList) { p.item.x = p.x - p.cat.x; p.item.y = p.y - p.cat.y; }
        if (focusCat)
            for (const p of focusCat.apps) { p.item.x = p.x - focusCat.x; p.item.y = p.y - focusCat.y; }
    }

    function heat(target): void {
        sim.alphaTarget = target;
        sim.alpha = Math.max(sim.alpha, target, 0.12);
        hot = true;
        kick();
    }

    // ------------------------------------------------------------------ icons drawn once in advance
    // An app's icon is not seen in the overview, and its picture takes about 2 ms to load: all of them
    // in one frame would hold up the first opening by a third of a second, and passing the icon
    // threshold (1.5x) shows them all in one frame. So a picture is loaded when it is first needed, and
    // each icon is drawn once unseen (opacity 0.004) in advance, two a frame: while Fuwa makes itself
    // ready (warmUp in Fuwa.qml), or, if it is opened before that, soon after the opening.
    property bool iconsDrawn: false
    property var warmQueue: []
    property var warmBatch: []
    property var warmLast: []               // the batch before: a frame may already be on its way when a
                                            // batch is set, so each one stays for two
    property bool drawingIcons: false
    onAnimateChangesChanged: {
        if (animateChanges) {
            drawIconsSoon();
        } else {
            stopDrawingIcons();
        }
    }
    function drawIconsSoon(): void {
        if (!iconsDrawn && sim) warmDelay.restart();
    }
    function stopDrawingIcons(): void {
        warmDelay.stop();
        drawingIcons = false;
        for (const it of warmLast.concat(warmBatch)) it.warm = false;
        warmBatch = [];
        warmLast = [];
        warmQueue = [];
    }
    function drawIcons(): void {
        warmQueue = sim.apps.map(p => p.item).filter(it => it && it.iconLevel < 1);
        drawingIcons = true;
        drawNextIcons();
    }
    function drawNextIcons(): void {
        for (const it of warmLast) it.warm = false;
        warmLast = warmBatch;
        warmBatch = warmQueue.splice(0, 2);
        for (const it of warmBatch) it.warm = true;
        if (!warmBatch.length && !warmLast.length) {
            drawingIcons = false;
            iconsDrawn = true;
        }
        if (win) win.update();
    }
    Connections {
        target: g.win
        enabled: g.drawingIcons
        function onFrameSwapped(): void { g.drawNextIcons(); }
    }
    Timer {
        id: warmDelay
        interval: 400                       // after the opening fade
        onTriggered: g.drawIcons()
    }

    // ------------------------------------------------------------------ the frame loop
    function kick(): void {
        if (!looping) {
            looping = true;
            lastT = Date.now();
            acc = 0;
        }
        if (win) win.update();
    }

    Connections {
        target: g.win
        enabled: g.looping
        function onFrameSwapped(): void { g.frame(); }
    }

    function frame(): void {
        const t = Date.now();
        const dt = Math.min(100, t - lastT);
        lastT = t;
        let busy = runTweens(t);
        busy = followView(dt) || busy;
        if (hot && sim) {
            const t0 = Date.now();
            acc += dt;
            let n = 0, rest = false;
            while (acc >= stepMs && n < 6) {
                sim.alpha += (sim.alphaTarget - sim.alpha) * 0.03;
                rest = step();
                acc -= stepMs;
                n++;
            }
            if (n === 6) acc = 0;
            writeItems();
            if (!sim.drag && sim.alpha < 0.01 && rest) hot = false;
            if (collectStats) { statPhysMs += Date.now() - t0; statSteps += n; }
            busy = busy || hot;
        }
        if (collectStats) statFrames++;
        if (busy) win.update();
        else looping = false;
    }

    // tweens: { t0, dur, from, to, ease, set }
    // unscaled: the duration ignores KDE's animation speed (only "animations off" makes it instant)
    function tween(from, to, dur, ease, set, done, unscaled) {
        const d = unscaled ? (speed > 0 ? dur : 0) : dur * speed;
        if (d <= 0) { set(to); if (done) done(); return null; }
        const tw = { t0: Date.now(), dur: d, from: from, to: to, ease: ease, set: set, done: done };
        tweens.push(tw);
        set(from);
        kick();
        return tw;
    }
    function cancelTween(tw): void {
        if (tw) tweens = tweens.filter(x => x !== tw);
    }
    function runTweens(t): bool {
        if (!tweens.length) return false;
        const left = [], finished = [];
        for (const tw of tweens) {
            const u = Math.min(1, (t - tw.t0) / tw.dur);
            tw.set(tw.from + (tw.to - tw.from) * tw.ease(u));
            if (u < 1) left.push(tw);
            else if (tw.done) finished.push(tw.done);
        }
        tweens = left;
        for (const done of finished) done();     // after the list is updated: a callback may add tweens
        return tweens.length > 0;
    }
    function outCubic(u) { return 1 - Math.pow(1 - u, 3); }
    function inCubic(u) { return u * u * u; }
    function outBack(u) { const c = 1.2, c3 = c + 1; return 1 + c3 * Math.pow(u - 1, 3) + c * Math.pow(u - 1, 2); }

    function followView(dt): bool {
        const ds = goalS - viewS, dx = goalX - viewX, dy = goalY - viewY;
        if (Math.abs(ds) < 0.0005 && Math.abs(dx) < 0.3 && Math.abs(dy) < 0.3) {
            if (ds !== 0 || dx !== 0 || dy !== 0) { viewS = goalS; viewX = goalX; viewY = goalY; }
            return false;
        }
        const k = speed > 0 ? 1 - Math.exp(-dt / (viewTau * speed)) : 1;
        viewS += ds * k; viewX += dx * k; viewY += dy * k;
        return true;
    }

    // ------------------------------------------------------------------ view
    function fitGoal(): void {
        fitted = true;
        goalS = fitS;
        goalX = (width - worldW * fitS) / 2;
        goalY = (height - worldH * fitS) / 2;
    }
    function clampGoal(): void {
        if (goalS <= fitS * 1.001) { fitGoal(); return; }
        goalX = Math.max(width / 2 - worldW * goalS, Math.min(width / 2, goalX));
        goalY = Math.max(height / 2 - worldH * goalS, Math.min(height / 2, goalY));
    }
    function zoomAt(mx, my, factor): void {
        const s = Math.max(fitS, Math.min(fitS * 3, goalS * factor));
        const wx = (mx - goalX) / goalS, wy = (my - goalY) / goalS;
        goalS = s; goalX = mx - wx * s; goalY = my - wy * s;
        fitted = false;
        viewTau = 70;
        clampGoal();
        if (focusCat && goalS < fitS * 1.3) closeCategory(false);
        kick();
    }
    function zoomOut(): void {
        if (focusCat) closeCategory(true);
        viewTau = 110;
        fitGoal();
        kick();
    }
    onWidthChanged: if (fitted) { fitGoal(); viewS = goalS; viewX = goalX; viewY = goalY; }
    onHeightChanged: if (fitted) { fitGoal(); viewS = goalS; viewX = goalX; viewY = goalY; }

    // ------------------------------------------------------------------ opening and resetting
    function prepareOpen(): void {
        finishMorphs();
        settleFades();
        tweens = [];
        if (sim) {
            if (focusCat) closeCategory(false);
            sim.drag = null;
            for (const c of sim.big) { c.x = c.hx; c.y = c.hy; c.vx = c.vy = 0; }
            sleepAll();
            writeItems();
            sim.alpha = 0;
            hot = false;
        }
        setHover(null);
        settleFades();
        fitGoal();
        viewS = goalS; viewX = goalX; viewY = goalY;
        burstS = 0.05; burstO = 0.07;
    }
    property var burstTween: null
    function playOpening(): void {
        cancelTween(burstTween);
        burstTween = tween(0.05, 1, 250, outBack, v => { burstS = v; burstO = Math.min(1, v * 1.4); }, null, true);
    }
    function playClosing(): void {
        cancelTween(burstTween);
        burstTween = tween(burstS, 0.94, 140, outCubic, v => burstS = v, null, true);
    }
    function playReopening(): void {
        cancelTween(burstTween);
        burstO = 1;
        burstTween = tween(burstS, 1, 140, outCubic, v => burstS = v, null, true);
    }
    // hidden: drop running tweens and stop the frame loop
    function halt(): void {
        finishMorphs();
        settleFades();
        tweens = [];
        burstTween = null;
        hot = false;
        looping = false;
    }

    // ------------------------------------------------------------------ opening a category
    function openCategory(c): void {
        if (focusCat === c) return;
        if (focusCat) closeCategory(false);
        for (const p of c.apps) { wake(p); p.sx = p.fx; p.sy = p.fy; }
        sim.awakeList = sim.awakeList.filter(p => p.cat !== c);   // the focus path owns these now
        focusCat = c;
        // zoom onto it as far as its icons and names still fit below the search field
        const e = c.fext || { l: -300, t: -300, r: 300, b: 300 };
        const midY = (height + 120) / 2;
        const fitX = (width / 2 - 30) / Math.max(-e.l, e.r, 1);
        const fitY = Math.min((midY - 190) / Math.max(-e.t, 1), (height - midY - 50) / Math.max(e.b, 1));
        const s = Math.max(fitS * 1.1, Math.min(fitS * 2, fitX, fitY));
        goalS = s;
        fitted = false;
        goalX = width / 2 - c.hx * s;
        goalY = (height + 120) / 2 - c.hy * s;
        viewTau = 110;
        heat(0.25);
        sim.alphaTarget = 0;
    }
    function closeCategory(zoomBack): void {
        if (!focusCat) return;
        const c = focusCat;
        focusCat = null;
        for (const p of c.apps) { p.sx = p.ox; p.sy = p.oy; if (!sim.awakeList.includes(p)) sim.awakeList.push(p); }
        heat(0.1);
        if (zoomBack) { viewTau = 110; fitGoal(); }
    }
    onFocusCatChanged: {
        if (!sim) return;
        for (const c of sim.cats) {
            c.item.opened = c === focusCat;
            c.item.dimmed = focusCat !== null && c !== focusCat;
            for (const p of c.apps) {
                p.item.big = c === focusCat;
                p.item.hushed = focusCat !== null && c !== focusCat;
            }
        }
        favLayer.dimmed = focusCat !== null;
    }

    // ------------------------------------------------------------------ search highlight
    onHighlightChanged: applyHighlight()
    function applyHighlight(): void {
        if (!sim) return;
        const on = highlight !== null;
        for (const p of sim.dots) p.item.lit = !on ? 0 : (highlight[p.entry.id] ? 1 : -1);
        // the path from the centre: centre → category → app, and centre → favourite
        for (const c of sim.cats) {
            let any = false;
            for (const p of c.apps) {
                p.edge.lit = p.item.lit;
                if (p.item.lit > 0) any = true;
            }
            c.edge.lit = !on ? 0 : (any ? 1 : -1);
        }
        for (const f of sim.favs) f.edge.lit = f.item.lit;
    }

    // ------------------------------------------------------------------ hover
    // What can be clicked answers the pointer quietly: an app or favourite gets a faint glow round its
    // icon and name and its line brightens a little; a category or the centre brightens a little, with
    // its line. All of it fades in and out: hoverT (0..1) on the item, moved in the frame loop.
    function setHover(n): void {
        if (n === hoverNode) return;
        lightHover(hoverNode, false);
        hoverNode = n;
        lightHover(n, true);
        if (n && n.item && (n.kind === 2 || n.kind === 3)) descTimer.restart();
        else descTimer.stop();
    }
    function lightHover(n, on): void {
        const it = !n ? null : n.kind === 0 ? hubItem : n.item;
        if (!it) return;
        const isDot = it.showDesc !== undefined;
        it.hovered = on;
        if (on && isDot) { it.showDesc = false; it.descT = 0; }
        cancelTween(it.hoverTween);
        it.hoverTween = tween(it.hoverT, on ? 1 : 0, on ? 160 : 260, outCubic, v => it.hoverT = v, () => {
            it.hoverTween = null;
            if (!on && isDot) it.showDesc = false;
        }, true);
        if (it.hoverTween) it.hoverTween.settle = true;
    }
    // An app's icon grows to full size while its category opens, and back to the overview's size
    // (overviewIcon) while it closes.
    function growIcon(it): void {
        cancelTween(it.bigTween);
        it.bigTween = tween(it.bigT, it.big ? 1 : 0, 300, outCubic, v => it.bigT = v, () => it.bigTween = null, true);
        if (it.bigTween) it.bigTween.settle = true;
    }
    // the hover fades and icon growths jump to their end: before the tweens are dropped, and before
    // items are rebuilt (else one would stay half done)
    function settleFades(): void {
        const fades = tweens.filter(tw => tw.settle);
        if (!fades.length) return;
        tweens = tweens.filter(tw => !tw.settle);
        for (const tw of fades) { tw.set(tw.to); if (tw.done) tw.done(); }
    }
    Timer {
        id: descTimer
        interval: 500
        onTriggered: {
            const it = g.hoverNode && g.hoverNode.item;
            if (!it) return;
            it.showDesc = true;
            const tw = g.tween(0, 1, 180, g.outCubic, v => it.descT = v, null, true);
            if (tw) tw.settle = true;
        }
    }

    readonly property color glowColor: Qt.rgba(accent.r, accent.g, accent.b, 0.045)

    // The glow under the pointer, as { cx, cy, paths }: a round halo behind the icon that flows into a
    // pill behind the name (the smooth union of a circle and a capsule), whether the name sits beside
    // the icon or under it. The outer outline is walked in even steps along the edge of that shape, each
    // step pulled back onto it by its distance field; two more outlines 2 and 4 px further in give the
    // glow a soft edge. Worked out for the hovered dot only, again each frame of a zoom.
    function glowOutline(d, t) {
        const R = 4.5 + (d.iconSize / 2 - 4.5) * d.iconLevel + 8;
        const h = t.implicitHeight * 0.36 + 7, ty = t.y + t.implicitHeight / 2;
        let xa = t.x + h - 6, xb = t.x + t.implicitWidth - h + 6;
        if (xa > xb) xa = xb = (xa + xb) / 2;
        const k = 16;
        const dc = (x, y) => Math.hypot(x, y) - R;
        const dp = (x, y) => Math.hypot(x - Math.max(xa, Math.min(xb, x)), y - ty) - h;
        const sdf = (x, y) => {
            const c = dc(x, y), p = dp(x, y), m = Math.max(k - Math.abs(c - p), 0) / k;   // smooth minimum
            return Math.min(c, p) - m * m * k / 4;
        };
        // the point deepest inside both, on the way from the icon's centre to the nearest point of the
        // pill's spine
        const nx = Math.max(xa, Math.min(xb, 0));
        let cx = 0, cy = 0, deepest = 1e9;
        for (let i = 0; i <= 40; i++) {
            const x = nx * i / 40, y = ty * i / 40, v = Math.max(dc(x, y), dp(x, y));
            if (v < deepest) { deepest = v; cx = x; cy = y; }
        }
        const grad = (x, y) => {
            const gx = sdf(x + 0.5, y) - sdf(x - 0.5, y), gy = sdf(x, y + 0.5) - sdf(x, y - 0.5);
            const n = Math.hypot(gx, gy) || 1;
            return [gx / n, gy / n];
        };
        // start straight above the point deepest inside both
        let lo = 0, hi = 4;
        while (hi < 1000 && sdf(cx, cy - hi) < 0) { lo = hi; hi += 4; }
        for (let j = 0; j < 10; j++) { const mid = (lo + hi) / 2; if (sdf(cx, cy - mid) < 0) lo = mid; else hi = mid; }
        const step = 2.5, x0 = cx, y0 = cy - lo, paths = [[], [], []];
        let x = x0, y = y0;
        for (let i = 0; i < 2000; i++) {
            const n = grad(x, y);
            for (let l = 0; l < 3; l++) paths[l].push(Qt.point(x - n[0] * 2 * l, y - n[1] * 2 * l));
            x += -n[1] * step; y += n[0] * step;             // along the edge
            for (let j = 0; j < 2; j++) { const v = sdf(x, y); x -= n[0] * v; y -= n[1] * v; }   // back onto it
            if (i > 8 && Math.hypot(x - x0, y - y0) < step) break;
        }
        for (const p of paths) p.push(p[0]);
        return { cx: cx, cy: cy, paths: paths };
    }

    // ------------------------------------------------------------------ items
    Item {
        id: world
        x: g.viewX
        y: g.viewY
        scale: g.viewS
        transformOrigin: Item.TopLeft

        Item {
            id: burst
            opacity: g.burstO
            transform: Scale { origin.x: g.cx; origin.y: g.cy; xScale: g.burstS; yScale: g.burstS }

            Item {
                id: hubEdgeLayer
                opacity: g.focusCat ? 0.15 : 1
            }
            Item { id: clusterLayer }
            Item {
                id: favLayer
                property bool dimmed: false
                x: hubItem.x
                y: hubItem.y
                opacity: dimmed ? 0.18 : 1
                Item { id: favEdgeLayer }
                Item { id: favOrigin }
                Item { id: ghostLayer }     // favourites on their way into the centre
            }
        }

        Item {
            id: hubItem
            property bool hovered: false
            property real hoverT: 0              // 0..1, follows hovered with a short fade (see lightHover)
            property var hoverTween: null
            x: g.cx
            y: g.cy
            opacity: g.focusCat ? 0.3 : 1
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    readonly property real r: 70 + index * 13
                    x: -r; y: -r; width: r * 2; height: r * 2; radius: r
                    color: g.accent
                    opacity: (0.10 + 0.04 * hubItem.hoverT) / (index + 1)
                }
            }
            Rectangle {
                x: -60; y: -60; width: 120; height: 120; radius: 60
                color: Qt.darker(g.accent, 2.6)
                border.color: Qt.lighter(g.accent, 1.3 + 0.12 * hubItem.hoverT)
                border.width: 4 + 0.5 * hubItem.hoverT
            }
            KirigamiComponents.Avatar {
                x: -54; y: -54; width: 108; height: 108
                source: g.userFace
                name: g.userName
                cache: false
            }
            Text {
                anchors.horizontalCenter: parent.left
                y: 70
                text: g.userName
                font.family: g.fontFamily
                font.pixelSize: 22
                font.bold: true
                color: "#ece6ff"
                style: Text.Outline
                styleColor: "#0b0b14"
            }
        }
    }

    Component {
        id: edgeComp
        Rectangle {     // a line from item a to item b, both in this line's coordinate space
            id: edge
            property Item a
            property Item b
            property color col
            property real baseOpacity: 0.5
            property real baseHeight: 1
            property int lit: 0                  // search: 1 leads to a match, -1 does not, 0 no search
            // under the pointer the line to that dot, favourite or category brightens a little
            readonly property real hoverT: b && b.hoverT ? b.hoverT : 0
            readonly property real shine: lit > 0 ? 1 : 0.4 * hoverT    // 1: as lit as a search makes it
            property real fade: 1                // 0..1 while its dot comes or goes
            x: a.x
            y: a.y - height / 2
            width: Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y))
            // a lit line stays a hairline: a little thicker and brighter, with a faint halo
            height: baseHeight + 0.4 * shine
            rotation: Math.atan2(b.y - a.y, b.x - a.x) * 57.29578
            transformOrigin: Item.Left
            antialiasing: true
            color: shine > 0 ? Qt.lighter(col, 1 + 0.12 * shine) : col
            opacity: fade * ((lit < 0 ? baseOpacity * 0.22 : baseOpacity) * (1 - shine) + 0.9 * shine)
            Rectangle {     // the halo
                visible: edge.lit > 0
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: parent.height * 3 + 3
                radius: height / 2
                color: edge.col
                opacity: 0.07
            }
        }
    }

    Component {
        id: clusterComp
        Item {
            id: cl
            property string label
            property string icon
            property color col
            property real r
            property bool opened: false
            property bool dimmed: false
            property bool hovered: false
            property real hoverT: 0              // 0..1, follows hovered with a short fade (see lightHover)
            property var hoverTween: null
            readonly property Item origin: originItem
            readonly property Item labelItem: catLabel
            property alias edges: edgeLayer
            property alias dots: dotLayer
            opacity: dimmed ? 0.18 : 1
            scale: dimmed ? 0.8 : 1
            Item { id: originItem }
            Item { id: edgeLayer }
            Item { id: dotLayer }
            Repeater {
                model: 3
                Rectangle {
                    required property int index
                    readonly property real gr: cl.r + 7 + index * 8 + (cl.opened ? 10 : 0)
                    x: -gr; y: -gr; width: gr * 2; height: gr * 2; radius: gr
                    color: cl.col
                    opacity: (cl.opened ? 0.12 : 0.07) * (1 + 0.6 * cl.hoverT) / (index + 1)
                }
            }
            Rectangle {
                x: -cl.r; y: -cl.r; width: 2 * cl.r; height: 2 * cl.r; radius: cl.r
                color: Qt.darker(cl.col, cl.opened ? 1.15 : 1.7 - 0.2 * cl.hoverT)
                border.color: Qt.lighter(cl.col, 1.2 + 0.15 * cl.hoverT)
                border.width: cl.opened ? 4 : 2.5 + 0.5 * cl.hoverT
            }
            Kirigami.Icon {
                // drawn at twice the size and scaled down, so it stays sharp when zoomed in
                width: cl.r * 2.2; height: width
                x: -width / 2; y: -height / 2
                scale: 0.5
                source: cl.icon
            }
            Text {
                id: catLabel
                anchors.horizontalCenter: parent.left
                y: cl.r + 6
                visible: !cl.dimmed         // behind an opened category its name would cross the opened one's
                text: cl.label
                font.family: g.fontFamily
                font.pixelSize: cl.opened ? 24 : 20
                font.bold: true
                color: cl.hoverT > 0 ? Qt.lighter(cl.col, 1 + 0.12 * cl.hoverT) : cl.col
                style: Text.Outline
                styleColor: "#0b0b14"
            }
        }
    }

    Component {
        id: dotComp
        Item {
            id: dot
            property string label
            property string desc
            property string icon
            property color col
            property bool isNew: false
            property bool fav: false             // favourites are always icons
            property bool big: false             // inside the opened category
            property bool hushed: false          // in a category behind the opened one: no name
            property int side: 1                 // the name right (1) or left (-1) of the dot
            property int bigSide: 1              // the same inside the opened category
            readonly property int nameSide: big ? bigSide : side
            property int lit: 0                  // search: 1 match, -1 no match, 0 no search
            property bool hovered: false
            property real hoverT: 0              // 0..1, follows hovered with a short fade (see lightHover)
            property var hoverTween: null
            property bool showDesc: false
            property real descT: 0               // 0..1 while the description fades in
            property real fade: 1                // 0..1 while it comes or goes
            property bool warm: false            // being drawn once unseen (see drawIcons)
            readonly property real iconLevel: fav || big ? 1 : g.iconT
            readonly property bool iconShown: iconLevel > 0.01 || warm
            property bool iconLoaded: false      // from the first time it is needed
            onIconShownChanged: if (iconShown) iconLoaded = true
            Component.onCompleted: if (iconShown) iconLoaded = true
            // The icon's picture is always made at full size (twice 40 or 30, sharp when zoomed in) and
            // only scaled, so a change of size never reloads it. In the overview an app's icon covers
            // the room its neighbours leave (g.overviewIcon); it grows to full size when its category opens.
            readonly property real iconFull: fav ? 40 : 30
            property real bigT: 0                // 0..1 while it grows inside the opened category
            property var bigTween: null
            readonly property real iconSize: fav ? 40 : g.overviewIcon + (30 - g.overviewIcon) * bigT
            onBigChanged: g.growIcon(dot)
            readonly property Item nameItem: nameText
            opacity: fade * (lit < 0 ? 0.16 + 0.84 * hoverT : 1)
            z: hovered ? 2 : hoverT > 0 ? 1 : 0

            Rectangle {     // glow: search match or newly installed
                visible: dot.lit > 0 || dot.isNew
                readonly property real gr: dot.iconLevel > 0.5 ? Math.max(14, dot.iconSize * 0.75) : 14
                x: -gr; y: -gr; width: gr * 2; height: gr * 2; radius: gr
                color: dot.lit > 0 ? g.accent : dot.col
                opacity: dot.lit > 0 ? 0.35 : 0.22
            }
            Loader {        // under the pointer: a faint glow round the icon and the name together
                active: dot.hoverT > 0 && !dot.hushed
                sourceComponent: Shape {
                    id: glowShape
                    preferredRendererType: Shape.CurveRenderer
                    readonly property var glow: g.glowOutline(dot, nameText)
                    opacity: dot.hoverT
                    transform: Scale {
                        origin.x: glowShape.glow.cx; origin.y: glowShape.glow.cy
                        xScale: 0.96 + 0.04 * dot.hoverT; yScale: 0.85 + 0.15 * dot.hoverT
                    }
                    // three layers, each 2 px smaller than the last: a soft edge
                    ShapePath { strokeColor: "transparent"; fillColor: g.glowColor; PathPolyline { path: glowShape.glow.paths[0] } }
                    ShapePath { strokeColor: "transparent"; fillColor: g.glowColor; PathPolyline { path: glowShape.glow.paths[1] } }
                    ShapePath { strokeColor: "transparent"; fillColor: g.glowColor; PathPolyline { path: glowShape.glow.paths[2] } }
                }
            }
            Rectangle {
                visible: dot.iconLevel < 1
                x: -4.5; y: -4.5; width: 9; height: 9; radius: 4.5
                color: dot.col
                opacity: 0.9 * (1 - dot.iconLevel)
            }
            Kirigami.Icon {
                visible: dot.iconShown
                width: dot.iconFull * 2; height: width
                x: -width / 2; y: -height / 2
                scale: dot.iconSize / width
                opacity: dot.iconLevel > 0.01 ? dot.iconLevel : 0.004
                source: dot.iconLoaded ? dot.icon : ""
            }
            Text {
                id: nameText
                readonly property real gap: 9 + (dot.iconSize / 2 - 4) * dot.iconLevel
                x: dot.fav ? -implicitWidth / 2 : dot.nameSide > 0 ? gap : -gap - implicitWidth
                y: dot.fav ? dot.iconSize / 2 + 2 : -9
                text: dot.label
                font.family: g.fontFamily
                font.pixelSize: dot.fav ? 12 : 13
                color: "#ece8f8"
                style: Text.Outline
                styleColor: "#0b0b14"
                readonly property real base: dot.fav ? 0.8 : (g.dotNames || dot.iconLevel > 0.3 ? 0.5 + 0.4 * dot.iconLevel : 0)
                opacity: dot.hushed ? 0 : dot.lit > 0 ? 1 : base + (1 - base) * dot.hoverT
            }
            Text {
                id: descText
                visible: dot.showDesc && dot.desc !== ""
                opacity: dot.descT * dot.hoverT
                x: dot.fav ? -width / 2 : dot.nameSide > 0 ? nameText.x : nameText.x + nameText.width - width
                y: nameText.y + nameText.height
                width: Math.min(implicitWidth, 300)
                horizontalAlignment: dot.nameSide < 0 && !dot.fav ? Text.AlignRight : Text.AlignLeft
                text: dot.desc
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.family: g.fontFamily
                font.pixelSize: 11
                color: "#c9c2e0"
                style: Text.Outline
                styleColor: "#0b0b14"
            }
        }
    }

    function destroyItems(): void {
        lightHover(hoverNode, false);
        settleFades();
        for (const layer of [hubEdgeLayer, clusterLayer, favEdgeLayer]) {
            for (const ch of layer.children) ch.destroy();
        }
        for (const ch of favLayer.children) if (ch !== favEdgeLayer && ch !== favOrigin && ch !== ghostLayer) ch.destroy();
        hoverNode = null;
    }

    function createItems(): void {
        const s = sim;
        for (const c of s.cats) {
            const e = c.entry;
            c.item = clusterComp.createObject(clusterLayer, { label: e.name, icon: e.icon, col: e.color, r: c.r, x: c.x, y: c.y });
            c.edge = edgeComp.createObject(hubEdgeLayer, { a: hubItem, b: c.item, baseHeight: 2, col: e.color, baseOpacity: 0.55 });
            for (const p of c.apps) {
                const a = p.entry;
                p.item = dotComp.createObject(c.item.dots, { label: a.name, desc: a.desc, icon: a.icon, col: e.color,
                                                              isNew: a.isNew, x: p.sx, y: p.sy, side: p.side, bigSide: p.fside });
                p.edge = edgeComp.createObject(c.item.edges, { a: c.item.origin, b: p.item, baseHeight: 1, col: e.color, baseOpacity: 0.25 });
            }
        }
        for (const f of s.favs) makeFavItem(f);
        s.awakeList = [];
    }
    function makeFavItem(f): void {
        const e = f.entry;
        f.item = dotComp.createObject(favLayer, { label: e.name, desc: e.desc, icon: e.icon, col: e.color,
                                                   fav: true, x: f.sx, y: f.sy });
        f.edge = edgeComp.createObject(favEdgeLayer, { a: favOrigin, b: f.item, baseHeight: 1.5, col: e.color, baseOpacity: 0.45 });
    }

    // the entry of the app or favourite with this storage id, or null
    function entryFor(id) {
        if (!sim || !id) return null;
        const n = sim.dots.find(p => p.entry.id === id);
        return n ? n.entry : null;
    }

    // ------------------------------------------------------------------ mouse
    function toWorld(mx, my) { return [(mx - viewX) / viewS, (my - viewY) / viewS]; }

    function pick(mx, my) {
        if (!sim) return null;
        const s = sim, w = toWorld(mx, my), wx = w[0], wy = w[1];
        if (!focusCat && Math.hypot(wx - hubItem.x, wy - hubItem.y) < 62) return s.hub;
        let best = null, bd = 1e9;
        for (const c of s.cats) {
            if (focusCat && c !== focusCat) continue;
            const d = Math.hypot(wx - c.item.x, wy - c.item.y);
            if (d < c.r + 6 && d < bd) { best = c; bd = d; }
        }
        if (best) return best;
        // A dot is hit on its drawn size first; its wider click zone around that comes after the
        // names, so a name passing close to another dot still opens its own app. Where drawn dots
        // overlap, the one drawn on top wins: the hovered one, else the later one (dots are drawn in
        // A-Z order, category after category, the favourites last). In the click zones the hovered
        // dot wins too, else the nearest. So the hover moves on only when the pointer reaches the
        // next icon, and a nudge of the mouse between two cannot swap them back and forth.
        const iconR = 8 + 12 * iconT;
        let loose = null, ld = 1e9;
        for (const c of s.cats) {
            if (focusCat && c !== focusCat) continue;
            for (const p of c.apps) {
                const d = Math.hypot(wx - (c.item.x + p.item.x), wy - (c.item.y + p.item.y));
                const drawn = p.item.big ? 22 : p.item.iconLevel > 0.5 ? p.item.iconSize / 2 : 6;
                const r = p.item.big ? 22 : iconR;
                if (d < drawn) { if (!best || best !== hoverNode) best = p; }
                else if (d < r && (p === hoverNode || ((!loose || loose !== hoverNode) && d < ld))) { loose = p; ld = d; }
            }
        }
        if (!focusCat)
            for (const f of s.favs) {
                const d = Math.hypot(wx - (hubItem.x + f.item.x), wy - (hubItem.y + f.item.y));
                if (d < 21) { if (!best || best !== hoverNode) best = f; }
                else if (d < 26 && (f === hoverNode || ((!loose || loose !== hoverNode) && d < ld))) { loose = f; ld = d; }
            }
        if (best) return best;
        // No dot under the pointer: a visible name counts as its dot. Where names overlap, the one
        // drawn on top wins, so the walk follows the drawing order: a category's app names, then
        // its own name, category after category, then the favourites.
        for (const c of s.cats) {
            if (focusCat && c !== focusCat) continue;
            for (const p of c.apps)
                if (onLabel(p.item.nameItem, wx - (c.item.x + p.item.x), wy - (c.item.y + p.item.y))) best = p;
            if (onLabel(c.item.labelItem, wx - c.item.x, wy - c.item.y)) best = c;
        }
        if (!focusCat)
            for (const f of s.favs)
                if (onLabel(f.item.nameItem, wx - (hubItem.x + f.item.x), wy - (hubItem.y + f.item.y))) best = f;
        return best || loose;
    }
    // Is (lx, ly), relative to a dot, on that dot's visible name?
    function onLabel(t, lx, ly): bool {
        if (!t || t.opacity < 0.05 || !t.visible) return false;
        const pad = 3;
        return lx >= t.x - pad && lx <= t.x + t.width + pad && ly >= t.y - pad && ly <= t.y + t.height + pad;
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        property var picked: null
        property bool panning: false
        property real px: 0
        property real py: 0
        property real startX: 0
        property real startY: 0
        property bool moved: false

        onWheel: w => g.zoomAt(w.x, w.y, w.angleDelta.y > 0 ? 1.18 : 1 / 1.18)

        onPressed: m => {
            g.finishMorphs();
            px = m.x; py = m.y; startX = g.goalX; startY = g.goalY; moved = false;
            if (m.button === Qt.RightButton) { panning = g.zoomed; return; }   // the right button never pulls dots
            picked = g.pick(m.x, m.y);
            if (!picked) { panning = g.zoomed; return; }
            const s = g.sim;
            if ((picked.kind === 2 || picked.kind === 3) && !picked.awake && picked.cat !== g.focusCat) g.wake(picked);
            s.drag = picked;
            g.heat(0.3);
        }
        onPositionChanged: m => {
            if (Math.abs(m.x - px) + Math.abs(m.y - py) > 6) moved = true;
            if (picked) {
                const w = g.toWorld(m.x, m.y);
                picked.x = w[0]; picked.y = w[1];
                if (picked.kind === 2 && picked.cat === g.focusCat) { /* focus path moves it */ }
                g.kick();
            } else if (panning && (pressedButtons & (Qt.LeftButton | Qt.RightButton))) {
                g.goalX = startX + m.x - px;
                g.goalY = startY + m.y - py;
                g.viewTau = 25;
                g.clampGoal();
                g.kick();
            } else if (!pressed) {
                g.setHover(g.pick(m.x, m.y));
            }
        }
        onExited: g.setHover(null)
        onReleased: m => {
            if (m.button === Qt.RightButton) {
                panning = false;
                if (moved) return;      // that was a drag, not a click
                const n = g.pick(m.x, m.y);
                if (n && (n.kind === 2 || n.kind === 3)) g.contextRequested(n.entry, m.x, m.y);
                else if (n && n.kind === 1) g.categoryContextRequested(n.entry, m.x, m.y);
                else if (!n) g.emptyContextRequested(m.x, m.y);
                return;
            }
            const p = picked;
            picked = null;
            panning = false;
            if (p) { g.sim.drag = null; g.heat(0); }
            if (moved) return;
            if (!p) {
                if (g.zoomed || g.focusCat) g.zoomOut();
                else g.closeRequested();
            } else if (p.kind === 0) {
                g.hubClicked();
            } else if (p.kind === 1) {
                if (p === g.focusCat) g.zoomOut(); else g.openCategory(p);
            } else {
                g.launchRequested(p.entry);
            }
        }
    }

    // ------------------------------------------------------------------ debug numbers
    Timer {
        interval: 1000
        repeat: true
        running: g.collectStats
        onTriggered: {
            const f = g.statFrames;
            g.statsText = f + " fps   physics " + (g.statSteps ? (g.statPhysMs / Math.max(1, f)).toFixed(2) : "0.00")
                        + " ms/frame   " + g.statSteps + " steps/s   awake " + g.statAwake + "   pushing " + g.statPush
                        + "   zoom " + g.zoomRel.toFixed(2) + "x";
            g.statFrames = 0; g.statPhysMs = 0; g.statSteps = 0;
        }
    }
}
