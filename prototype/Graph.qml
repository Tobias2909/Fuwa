import QtQuick

// Throwaway prototype of the graph launcher: look + physics only, nothing launches.
//
// Physics modes (Tab cycles):
//   LIMITED  only the centre and the categories are simulated; dots ride along as one rigid group
//   WAKE-UP  like LIMITED, but a dot wakes up (own spring + local push-apart) when the dragged
//            node comes near it or its category moves fast, and falls asleep again once settled
//   FULL     every node is simulated and every node pushes every other node
// Clicking a category opens it: the view moves onto it and all its dots get full physics.
Item {
    id: root
    width: 2560; height: 1440
    focus: true

    property var graph: ({ user: "", cats: [] })
    property int mode: 1
    readonly property var modeNames: ["LIMITED", "WAKE-UP", "FULL"]
    readonly property var modeColors: ["#5fc9b4", "#e0b25a", "#f0646e"]
    readonly property var modeInfo: ["11 big nodes simulated, dots ride along",
                                     "moving dots get a spring, dots near your hand push each other",
                                     "all nodes simulated, everyone pushes everyone"]
    property bool showHud: true
    property string hudText: ""
    property string fontFamily: "Hack"

    // stats, read and reset by the host once per second
    property real physMs: 0
    property int physTicks: 0
    property int awakeMax: 0
    property int awakeNow: 0
    property int nearNow: 0
    property int nearMax: 0
    property real settleMs: 0

    readonly property real cx: width / 2
    readonly property real cy: height / 2 + 50
    property real pushRadius: 350          // WAKE-UP: dots this close to your hand react and push each other
    property real ringFlash: 0             // >0 shows the radius ring for a moment after a change

    property var sim: null
    property bool hot: false
    property var focusCat: null           // the opened category (a sim node) or null
    property string focusName: focusCat ? graph.cats[focusCat.idx].name : ""
    property bool animatePan: true

    // ------------------------------------------------------------------ model + layout
    function catRadius(n) { return 16 + Math.sqrt(n) * 4.2; }

    function build() {
        const cats = graph.cats, nC = cats.length;
        const s = { all: [], big: [], cats: [], apps: [], springs: [], alpha: 1, alphaTarget: 0, drag: null };
        const hub = { kind: 0, x: cx, y: cy, vx: 0, vy: 0, q: 7, hx: cx, hy: cy, item: hubItem };
        s.hub = hub; s.all.push(hub); s.big.push(hub);
        for (let i = 0; i < nC; i++) {
            const a = -Math.PI / 2 + i * 2 * Math.PI / nC;
            const c = { kind: 1, idx: i, x: cx + Math.cos(a) * 760, y: cy + Math.sin(a) * 420, vx: 0, vy: 0, q: 5,
                        r: catRadius(cats[i].apps.length), apps: [] };
            c.hx = c.x; c.hy = c.y;
            s.all.push(c); s.big.push(c); s.cats.push(c);
            s.springs.push([hub, c, 480, 0.08]);
            const list = cats[i].apps;
            for (let k = 0; k < list.length; k++) {
                const g = k * 2.39996, d = 52 + 18 * Math.sqrt(k + 1), fd = 120 + 40 * Math.sqrt(k + 1);
                const p = { kind: 2, cat: c, name: list[k], x: c.x + Math.cos(g) * d, y: c.y + Math.sin(g) * d,
                            vx: 0, vy: 0, q: 1, awake: false, fx: Math.cos(g) * fd, fy: Math.sin(g) * fd * 0.8 };
                c.apps.push(p); s.all.push(p); s.apps.push(p);
                s.springs.push([c, p, d, 0.25]);
            }
        }
        // settle once, before showing (a real launcher would keep this layout on disk)
        sim = s;
        const t0 = host.now();
        for (let t = 0; t < 200; t++) { layoutStep(); s.alpha *= 0.978; }
        settleMs = host.now() - t0;
        for (const n of s.all) n.vx = n.vy = 0;
        for (const c of s.big) { c.hx = c.x; c.hy = c.y; }
        for (const p of s.apps) { p.ox = p.x - p.cat.x; p.oy = p.y - p.cat.y; p.sx = p.ox; p.sy = p.oy; }
        s.alpha = 0;
        createItems();
    }

    function layoutStep() {
        const s = sim;
        repel(s.all, 1200 * s.alpha, 62500);
        for (const sp of s.springs) {
            const p = sp[0], o = sp[1], dx = o.x - p.x, dy = o.y - p.y, d = Math.sqrt(dx * dx + dy * dy) || 1;
            const k = (d - sp[2]) / d * sp[3] * s.alpha * 0.5;
            p.vx += dx * k; p.vy += dy * k; o.vx -= dx * k; o.vy -= dy * k;
        }
        for (const p of s.big) { const k = p.kind === 0 ? 0.1 : 0.05; p.vx += (p.hx - p.x) * k; p.vy += (p.hy - p.y) * k; }
        integrate(s.all, true);
    }

    // ------------------------------------------------------------------ physics pieces
    // push-apart between every pair in N that is closer than sqrt(reach2) px
    function repel(N, K, reach2) {
        const n = N.length;
        for (let i = 0; i < n; i++) {
            const p = N[i];
            for (let j = i + 1; j < n; j++) {
                const o = N[j];
                let dx = o.x - p.x, dy = o.y - p.y, d2 = dx * dx + dy * dy + 1;
                if (d2 > reach2) continue;
                const f = K * p.q * o.q / (d2 * Math.sqrt(d2)); dx *= f; dy *= f;
                p.vx -= dx; p.vy -= dy; o.vx += dx; o.vy += dy;
            }
        }
    }
    function bigForces() {
        const s = sim, a = s.alpha;
        for (const c of s.cats) {
            const h = s.hub, dx = c.x - h.x, dy = c.y - h.y, d = Math.sqrt(dx * dx + dy * dy) || 1;
            const k = (d - 480) / d * 0.04 * a;
            h.vx += dx * k; h.vy += dy * k; c.vx -= dx * k; c.vy -= dy * k;
            c.vx += (c.hx - c.x) * 0.04; c.vy += (c.hy - c.y) * 0.04;          // back home
        }
        s.hub.vx += (s.hub.hx - s.hub.x) * 0.08; s.hub.vy += (s.hub.hy - s.hub.y) * 0.08;
    }
    function slotSprings(D) {
        for (const p of D) { p.vx += (p.cat.x + p.sx - p.x) * 0.06; p.vy += (p.cat.y + p.sy - p.y) * 0.06; }
    }
    // returns the largest speed, so the caller knows when everything has come to rest
    function integrate(N, clamp) {
        let maxV = 0;
        const x0 = 40 - panX, x1 = width - 40 - panX, y0 = 260 - panY, y1 = height - 70 - panY;
        for (const p of N) {
            if (p === sim.drag) { p.vx = p.vy = 0; continue; }
            p.vx *= 0.6; p.vy *= 0.6; p.x += p.vx; p.y += p.vy;
            if (clamp) { p.x = Math.max(x0, Math.min(x1, p.x)); p.y = Math.max(y0, Math.min(y1, p.y)); }
            const v = Math.abs(p.vx) + Math.abs(p.vy); if (v > maxV) maxV = v;
        }
        return maxV;
    }

    function wake(p) {
        if (p.awake) return;
        p.awake = true; p.x = p.cat.x + p.item.x; p.y = p.cat.y + p.item.y; p.vx = p.vy = 0;
        sim.awakeList.push(p);
    }
    function sleepAll() {
        for (const p of sim.apps) { p.awake = false; p.item.x = p.sx; p.item.y = p.sy; p.x = p.cat.x + p.sx; p.y = p.cat.y + p.sy; }
        sim.awakeList = [];
    }

    // one frame of physics
    function tick() {
        const s = sim, K = 1200 * s.alpha;
        let maxV = 0, rest = false;
        if (focusCat) {
            // opened category: it and all its dots, full physics among themselves; the rest is frozen
            const N = [focusCat].concat(focusCat.apps);
            repel(N, K, 90000);
            slotSprings(focusCat.apps);
            focusCat.vx += (focusCat.hx - focusCat.x) * 0.08; focusCat.vy += (focusCat.hy - focusCat.y) * 0.08;
            maxV = integrate(N, true);
            focusCat.item.x = focusCat.x; focusCat.item.y = focusCat.y;
            for (const p of focusCat.apps) { p.item.x = p.x - focusCat.x; p.item.y = p.y - focusCat.y; }
            awakeNow = focusCat.apps.length;
            rest = maxV < 0.03;
        } else if (mode === 2) {
            repel(s.all, K, 62500);
            bigForces(); slotSprings(s.apps);
            maxV = integrate(s.all, true);
            pushBig();
            for (const p of s.apps) { p.item.x = p.x - p.cat.x; p.item.y = p.y - p.cat.y; }
            awakeNow = s.apps.length;
            rest = maxV < 0.03;
        } else {
            // LIMITED and WAKE-UP share this path; LIMITED just never wakes a dot by itself
            const d = s.drag;
            if (mode === 1) {
                for (const c of s.cats) {
                    const fast = Math.abs(c.vx) + Math.abs(c.vy) > 1.5;
                    for (const p of c.apps) {
                        if (p.awake) continue;
                        if (fast || c === d) { wake(p); continue; }
                        if (d) {
                            const dx = c.x + p.item.x - d.x, dy = c.y + p.item.y - d.y;
                            if (dx * dx + dy * dy < pushRadius * pushRadius) wake(p);
                        }
                    }
                }
            }
            const A = s.awakeList, near = [];
            if (d && mode === 1)
                for (const p of A) { const dx = p.x - d.x, dy = p.y - d.y; if (dx * dx + dy * dy < pushRadius * pushRadius) near.push(p); }
            repel(near.length ? near.concat(s.big) : s.big, K, 62500);
            nearNow = near.length;
            bigForces(); slotSprings(A);
            maxV = Math.max(integrate(s.big, true), integrate(A, true));
            pushBig();
            // settled dots go back to sleep: snapped into their slot, no more work per frame
            const still = [];
            for (const p of A) {
                const ex = p.cat.x + p.sx - p.x, ey = p.cat.y + p.sy - p.y;
                const c = p.cat, catSlow = Math.abs(c.vx) + Math.abs(c.vy) < 0.2;
                let near = false;
                if (d && mode === 1) { const dx = p.x - d.x, dy = p.y - d.y; near = dx * dx + dy * dy < pushRadius * pushRadius; }
                if (p !== d && !near && catSlow && ex * ex + ey * ey < 0.4 && Math.abs(p.vx) + Math.abs(p.vy) < 0.05) {
                    p.awake = false; p.item.x = p.sx; p.item.y = p.sy;
                } else {
                    p.item.x = p.x - p.cat.x; p.item.y = p.y - p.cat.y; still.push(p);
                }
            }
            s.awakeList = still;
            awakeNow = still.length;
            rest = still.length === 0 && maxV < 0.03;
        }
        if (awakeNow > awakeMax) awakeMax = awakeNow;
        if (focusCat) nearNow = focusCat.apps.length; else if (mode === 2) nearNow = s.apps.length; else if (mode === 0) nearNow = 0;
        if (nearNow > nearMax) nearMax = nearNow;
        return rest;
    }

    function pushBig() {
        const s = sim;
        s.hub.item.x = s.hub.x; s.hub.item.y = s.hub.y;
        for (const c of s.cats) { c.item.x = c.x; c.item.y = c.y; }
    }

    function heat(target) { sim.alphaTarget = target; sim.alpha = Math.max(sim.alpha, target, 0.12); hot = true; }

    property var fake: null      // scripted drag for the benchmark
    FrameAnimation {
        running: root.hot
        onTriggered: {
            const s = sim, t0 = host.now();
            if (fake) {
                fake.t += frameTime;
                s.drag.x = fake.x + Math.cos(fake.t * Math.PI) * fake.rx;
                s.drag.y = fake.y + Math.sin(fake.t * Math.PI) * fake.ry;
            }
            s.alpha += (s.alphaTarget - s.alpha) * 0.03;
            const rest = tick();
            physMs += host.now() - t0; physTicks++;
            if (!s.drag && s.alpha < 0.01 && rest) hot = false;
        }
    }

    // ------------------------------------------------------------------ opening a category
    property real panX: 0
    property real panY: 0
    function openCategory(c) {
        if (focusCat === c) return;
        if (focusCat) closeCategory(false);
        for (const p of c.apps) { wake(p); p.sx = p.fx; p.sy = p.fy; }
        sim.awakeList = sim.awakeList.filter(p => p.cat !== c);       // the focus path owns these now
        focusCat = c;
        panX = cx - c.hx; panY = cy - c.hy;
        heat(0.25); sim.alphaTarget = 0;
    }
    function closeCategory(animated) {
        if (!focusCat) return;
        const c = focusCat;
        focusCat = null;
        animatePan = animated; panX = 0; panY = 0; animatePan = true;
        for (const p of c.apps) { p.sx = p.ox; p.sy = p.oy; }
        if (mode === 2) return heat(0.1);
        for (const p of c.apps) if (!sim.awakeList.includes(p)) sim.awakeList.push(p);   // spring home, then sleep
        heat(0.1);
    }

    // ------------------------------------------------------------------ items
    Image { anchors.fill: parent; source: ".cache/bg.png"; fillMode: Image.PreserveAspectCrop }
    Rectangle { anchors.fill: parent; color: "#0b0b14"; opacity: 0.70 }

    Item {
        id: world
        x: root.panX; y: root.panY
        Behavior on x { enabled: root.animatePan; NumberAnimation { duration: 450; easing.type: Easing.OutCubic } }
        Behavior on y { enabled: root.animatePan; NumberAnimation { duration: 450; easing.type: Easing.OutCubic } }

        Item { id: hubEdgeLayer; opacity: root.focusCat ? 0.12 : 1; Behavior on opacity { OpacityAnimator { duration: 300 } } }
        Item { id: clusterLayer }
        Item {
            id: hubItem
            x: root.cx; y: root.cy
            opacity: root.focusCat ? 0.25 : 1
            Behavior on opacity { OpacityAnimator { duration: 300 } }
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    readonly property real g: 70 + index * 13
                    x: -g; y: -g; width: g * 2; height: g * 2; radius: g; color: "#8b6cf0"; opacity: 0.10 / (index + 1)
                }
            }
            Rectangle { x: -60; y: -60; width: 120; height: 120; radius: 60; color: "#3b2d6e"; border.color: "#c4b2ff"; border.width: 4 }
            Image { id: avatar; x: -54; y: -54; width: 108; height: 108; source: ".cache/avatar.png"; smooth: true }
            Text { visible: avatar.status !== Image.Ready; anchors.centerIn: parent; text: root.graph.user.charAt(0).toUpperCase(); font.family: root.fontFamily; font.pixelSize: 54; font.bold: true; color: "#e6dcff" }
            Text { anchors.horizontalCenter: parent.left; y: 70; text: root.graph.user; font.family: root.fontFamily; font.pixelSize: 22; font.bold: true; color: "#ece6ff" }
        }
    }

    Component {
        id: edgeComp
        Rectangle {     // a line from item a to item b (same coordinate space)
            property Item a; property Item b
            x: a.x; y: a.y - height / 2
            width: Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y))
            rotation: Math.atan2(b.y - a.y, b.x - a.x) * 57.29578
            transformOrigin: Item.Left
            antialiasing: true
        }
    }
    Component {
        id: clusterComp
        Item {
            id: cl
            property string label; property color col; property real r; property int count
            property bool opened: false
            property bool dimmed: false
            readonly property Item origin: originItem
            property alias edges: edgeLayer
            property alias dots: dotLayer
            Item {
            opacity: cl.dimmed ? 0.12 : 1
            Behavior on opacity { OpacityAnimator { duration: 300 } }
            Item { id: originItem }
            Item { id: edgeLayer }
            Item { id: dotLayer }
            Repeater {
                model: 3
                Rectangle {
                    required property int index
                    readonly property real g: r + 7 + index * 8 + (cl.opened ? 10 : 0)
                    x: -g; y: -g; width: g * 2; height: g * 2; radius: g; color: col; opacity: (cl.opened ? 0.12 : 0.07) / (index + 1)
                }
            }
            Rectangle { x: -r; y: -r; width: 2 * r; height: 2 * r; radius: r; color: Qt.darker(col, cl.opened ? 1.15 : 1.6); border.color: Qt.lighter(col, 1.2); border.width: cl.opened ? 4 : 2.5 }
            Text { anchors.horizontalCenter: parent.left; anchors.verticalCenter: parent.top; text: count; font.family: root.fontFamily; font.pixelSize: 13; color: "#f4f0ff" }
            Text { anchors.horizontalCenter: parent.left; y: r + 6; text: label; font.family: root.fontFamily; font.pixelSize: cl.opened ? 26 : 20; font.bold: true; color: col; style: Text.Outline; styleColor: "#0b0b14" }
            }
        }
    }
    Component {
        id: dotComp
        Item {
            id: dot
            property string label; property color col
            property bool big: false
            scale: dot.big ? 1.35 : 1
            Rectangle { x: -4.5; y: -4.5; width: 9; height: 9; radius: 4.5; color: col; opacity: 0.9 }
            Text { x: 9; y: -9; text: label; font.family: root.fontFamily; font.pixelSize: 13; color: "#e6e1f6"; opacity: dot.big ? 0.95 : 0.55 }
        }
    }

    function createItems() {
        const s = sim;
        for (const c of s.cats) {
            const g = graph.cats[c.idx];
            c.item = clusterComp.createObject(clusterLayer, { label: g.name, col: g.color, r: c.r, count: g.apps.length, x: c.x, y: c.y });
            edgeComp.createObject(hubEdgeLayer, { a: hubItem, b: c.item, height: 2, color: "#b9a7f5", opacity: 0.7 });
            for (const p of c.apps) {
                p.item = dotComp.createObject(c.item.dots, { label: p.name, col: g.color, x: p.ox, y: p.oy });
                edgeComp.createObject(c.item.edges, { a: c.item.origin, b: p.item, height: 1, color: g.color, opacity: 0.22 });
            }
        }
        s.awakeList = [];
        openAnim();
    }
    onFocusCatChanged: {
        if (!sim) return;
        for (const c of sim.cats) {
            c.item.opened = c === focusCat;
            c.item.dimmed = focusCat !== null && c !== focusCat;
            for (const p of c.apps) p.item.big = c === focusCat;
            for (const e of c.item.edges.children) e.opacity = c === focusCat ? 0.5 : 0.22;
        }
    }

    // ------------------------------------------------------------------ opening "explosion"
    function openAnim() {
        closeCategory(false);
        hot = false; sim.drag = null; fake = null;
        for (const c of sim.cats) { c.x = c.hx; c.y = c.hy; c.vx = c.vy = 0; }
        sim.hub.x = cx; sim.hub.y = cy; hubItem.x = cx; hubItem.y = cy;
        if (mode === 2) for (const p of sim.apps) { p.awake = true; p.x = p.cat.x + p.ox; p.y = p.cat.y + p.oy; p.vx = p.vy = 0; p.item.x = p.ox; p.item.y = p.oy; }
        else sleepAll();
        opening.restart();
    }
    property real openT: 1
    NumberAnimation { id: opening; target: root; property: "openT"; from: 0; to: 1; duration: 480; easing.type: Easing.OutBack; easing.overshoot: 1.2 }
    onOpenTChanged: {
        if (!sim) return;
        for (const c of sim.cats) if (c.item) {
            c.item.x = cx + (c.hx - cx) * openT; c.item.y = cy + (c.hy - cy) * openT;
            c.item.scale = Math.max(0.05, openT); c.item.opacity = Math.min(1, openT * 1.4);
        }
    }

    function setMode(m) {
        closeCategory(false);
        mode = m;
        if (m === 2) {
            for (const p of sim.apps) { p.awake = true; p.x = p.cat.x + p.item.x; p.y = p.cat.y + p.item.y; p.vx = p.vy = 0; }
            sim.awakeList = [];
        } else sleepAll();
    }

    function changeRadius(step) {
        pushRadius = Math.max(0, Math.min(800, pushRadius + step));
        ringFlash = 1; ringFade.restart();
    }
    NumberAnimation { id: ringFade; target: root; property: "ringFlash"; from: 1; to: 0; duration: 1400; easing.type: Easing.InQuad }

    // ------------------------------------------------------------------ mouse
    property bool dragging: false
    property real mouseX: cx
    property real mouseY: cy
    Rectangle {
        x: root.mouseX - root.pushRadius; y: root.mouseY - root.pushRadius
        width: root.pushRadius * 2; height: width; radius: width / 2
        color: "transparent"; border.color: "#e0b25a"; border.width: 2
        visible: root.mode === 1 && !root.focusCat && opacity > 0.01
        opacity: Math.max(root.ringFlash, root.dragging ? 0.35 : 0) * 0.8
    }
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onWheel: (w) => { if (root.mode === 1) root.changeRadius(w.angleDelta.y > 0 ? 25 : -25); }
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        property var picked: null
        property real px: 0
        property real py: 0
        property bool moved: false
        function pick(mx, my) {
            const s = sim, wx = mx - world.x, wy = my - world.y;
            if (!focusCat && Math.hypot(wx - s.hub.x, wy - s.hub.y) < 62) return s.hub;
            let best = null, bd = 1e9;
            for (const c of s.cats) {
                if (focusCat && c !== focusCat) continue;
                const d = Math.hypot(wx - c.item.x, wy - c.item.y);
                if (d < c.r + 6 && d < bd) { best = c; bd = d; }
            }
            if (best) return best;
            for (const p of s.apps) {
                if (focusCat && p.cat !== focusCat) continue;
                const d = Math.hypot(wx - (p.cat.item.x + p.item.x), wy - (p.cat.item.y + p.item.y));
                if (d < (p.item.big ? 20 : 14) && d < bd) { best = p; bd = d; }
            }
            return best;
        }
        onPressed: (m) => {
            if (m.button === Qt.RightButton) { closeCategory(true); return; }
            px = m.x; py = m.y; moved = false;
            picked = pick(m.x, m.y);
            if (!picked) return;
            if (picked.kind === 2 && !picked.awake && !focusCat) wake(picked);
            sim.drag = picked; heat(0.3); root.dragging = true;
        }
        onPositionChanged: (m) => {
            root.mouseX = m.x; root.mouseY = m.y;
            if (!picked) return;
            if (Math.abs(m.x - px) + Math.abs(m.y - py) > 6) moved = true;
            picked.x = m.x - world.x; picked.y = m.y - world.y;
        }
        onReleased: (m) => {
            if (m.button === Qt.RightButton) return;
            const p = picked; picked = null; root.dragging = false;
            if (p) { sim.drag = null; heat(0); }
            if (moved) return;
            if (p && p.kind === 1) { if (p === focusCat) closeCategory(true); else openCategory(p); }
            else if (!p && focusCat) closeCategory(true);
        }
    }

    // ------------------------------------------------------------------ keys, HUD, captions
    Keys.onPressed: (e) => {
        if (e.key === Qt.Key_Escape) { if (focusCat) closeCategory(true); else Qt.quit(); }
        else if (e.key === Qt.Key_Backspace) closeCategory(true);
        else if (e.key === Qt.Key_Tab) setMode((mode + 1) % 3);
        else if (e.key === Qt.Key_R) openAnim();
        else if (e.key === Qt.Key_H) showHud = !showHud;
        else if (e.key === Qt.Key_Plus || e.key === Qt.Key_Equal) changeRadius(25);
        else if (e.key === Qt.Key_Minus) changeRadius(-25);
        e.accepted = true;
    }

    Rectangle {
        visible: root.showHud
        x: 40; y: 36; width: hud.width + 36; height: hud.height + 28; radius: 14
        color: "#14121f"; opacity: 0.92; border.color: root.modeColors[root.mode]; border.width: 2
        Text { id: hud; x: 18; y: 14; text: root.hudText; font.family: root.fontFamily; font.pixelSize: 19; color: "#e6e2f5"; lineHeight: 1.15 }
    }
    Text {
        anchors.horizontalCenter: parent.horizontalCenter; y: 205
        text: root.focusCat ? root.focusName + " opened  ·  " + root.focusCat.apps.length + " dots, full physics among them"
                            : root.modeNames[root.mode] + " physics  ·  " + root.modeInfo[root.mode]
        font.family: root.fontFamily; font.pixelSize: 30; font.bold: true; color: root.modeColors[root.mode]
    }
    Text {
        anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: 30
        text: root.focusCat ? "drag any dot      click the category, empty space, right-click or Esc: back      Tab: physics mode"
                            : "drag any node      click a category: open it      Tab: LIMITED / WAKE-UP / FULL      wheel or +/-: radius      R: replay      H: numbers      Esc: close"
        font.family: root.fontFamily; font.pixelSize: 18; color: "#a49dc4"
    }

    // ------------------------------------------------------------------ hooks for the scripted benchmark
    function nodeBySpec(spec) {        // "hub" | "cat:<name>" | "dot:<category>:<index>"
        const f = spec.split(":");
        if (f[0] === "hub") return sim.hub;
        const c = sim.cats.find(c => graph.cats[c.idx].name === f[1]);
        return f[0] === "cat" ? c : c.apps[parseInt(f[2])];
    }
    function startFakeDrag(spec, rx, ry) {
        const n = nodeBySpec(spec);
        if (n.kind === 2 && !n.awake && !focusCat) wake(n);
        if (n.kind === 2) { n.x = n.cat.item.x + n.item.x; n.y = n.cat.item.y + n.item.y; }
        fake = { t: 0, x: n.x - rx, y: n.y, rx: rx, ry: ry };
        sim.drag = n; heat(0.3);
    }
    function stopFakeDrag() { fake = null; sim.drag = null; heat(0); }
    function openByName(name) { openCategory(sim.cats.find(c => graph.cats[c.idx].name === name)); }
}
