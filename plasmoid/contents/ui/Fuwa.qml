/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import QtQml.Models
import QtCore
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.private.kicker as Kicker
import org.kde.plasma.workspace.dbus as DBus
import org.kde.coreaddons as KCoreAddons
import org.kde.kcmutils as KCM
import org.kde.layershell as LayerShell

// The launcher: a full-screen window on the screen in use, with the graph, the search field,
// the recent apps and the power menu. It is created once and only shown
// and hidden, so it opens instantly. The data comes from KDE's own launcher models, the same ones
// Kickoff uses: apps and categories, favourites, recent apps, search, session actions.
Item {
    id: fuwa
    visible: false

    readonly property bool devMode: Qt.application.name !== "plasmashell"
    readonly property color fuwaBlue: "#8b6cf0"
    // KDE's accent colour as chosen in System Settings, read from kdeglobals through the shell
    // (see shellScript). The theme colours seen from the panel are those of a window that is never
    // active, and the inactive colours can differ from the accent.
    property color kdeAccent: fuwaBlue
    readonly property color accent: Plasmoid.configuration.accentMode === 1 ? fuwaBlue : kdeAccent
    readonly property string fontFamily: Kirigami.Theme.fixedWidthFont.family
    readonly property real speed: Kirigami.Units.longDuration / 200
    readonly property bool searching: searchField.text !== ""

    // ------------------------------------------------------------------ open and close
    readonly property bool isOpen: win.visible && !closing && !warming

    function toggle(): void {
        if (isOpen) close();
        else open();
    }

    function open(): void {
        if (closing) { cancelClose(); return; }
        dbusCall("org.kde.KWin", "/KWin", "org.kde.KWin", "activeOutputName", [], name => {
            const screens = Qt.application.screens;
            const scr = screens.find(s => s.name === String(name)) || screens[0];
            if (devMode) console.warn("Fuwa: KWin's active screen " + name + ", opening on " + scr.name);
            showOn(scr);
        }, () => showOn(Qt.application.screens[0]));
    }

    function showOn(scr): void {
        endWarmUp();
        if (win.visible) return;
        searchField.text = "";
        ctxMenu.close();
        powerMenu.open = false;
        hintsVisible = !Plasmoid.configuration.hintsSeen;
        panelShown = false;
        placeOn(scr);
        graph.prepareOpen();
        // Not 0: the scene graph skips fully transparent items and would only prepare them on the
        // next frame. The fade starts once the first frame is on screen (startOpening).
        shown = 0.003;
        awaitingFirstFrame = true;
        firstFrameGuard.restart();
        win.grabbing = true;
        win.show();
        win.requestActivate();
        searchField.forceActiveFocus();
        if (devMode) devShot.restart();
    }

    function placeOn(scr): void {
        screenX = scr.virtualX;
        screenY = scr.virtualY;
        screenW = scr.width;
        screenH = scr.height;
        pickWallpaper();
        win.screen = scr;
        win.x = scr.virtualX;
        win.y = scr.virtualY;
        win.width = scr.width;
        win.height = scr.height;
    }

    // ------------------------------------------------------------------ made ready in advance
    // The first time a window is drawn costs far more than later ones: its graphics context, the
    // pictures of the icons, the letters, the wallpaper's blur. So once a new graph is there (after
    // login, or when apps came or went) and the shell has been left alone for a moment, the window is
    // shown once unseen: fully transparent, below all windows, without mouse or keyboard. It draws
    // everything in small steps (the longest, the first, takes about 0.1 s) and hides again. All of it stays
    // loaded, so the next opening is as quick as any other. If Fuwa is opened before or during that,
    // it just opens.
    property bool warming: false
    property int warmFrames: 0

    Timer {
        id: warmTimer
        interval: 1500
        onTriggered: fuwa.warmUp()
    }
    function warmUp(): void {
        if (win.visible || !graph.sim || graph.iconsDrawn) return;
        warming = true;
        warmFrames = 0;
        placeOn(Qt.application.screens.find(s => s.name === fuwaApplet.Screen.name) || Qt.application.screens[0]);
        graph.prepareOpen();
        graph.burstS = graph.burstO = 1;
        shown = 0.0015;                     // rounds to 0 in every pixel; 0 itself would not be drawn at all
        win.grabbing = false;
        win.show();
        warmGuard.restart();
        graph.drawIcons();
    }
    function endWarmUp(): void {
        if (!warming) return;
        warmGuard.stop();
        graph.stopDrawingIcons();
        win.hide();
        graph.halt();
        shown = 0;
        warming = false;
    }
    // done when the icons and the wallpaper are drawn, and two frames later
    Connections {
        target: win
        enabled: fuwa.warming
        function onFrameSwapped(): void {
            if (!graph.iconsDrawn || wallImg.status === Image.Loading) return;
            if (++fuwa.warmFrames > 2) fuwa.endWarmUp();
            else win.update();
        }
    }
    // no frames, e.g. the screen is off: give up, Fuwa then loads what is missing when it opens
    Timer {
        id: warmGuard
        interval: 10000
        onTriggered: fuwa.endWarmUp()
    }

    // 0 = hidden, 1 = shown. The whole window fades with it and the wallpaper blurs in. Opening
    // and closing keep their own length whatever KDE's animation speed is, so they stay visible.
    property real shown: 0
    property bool closing: false
    property var shownTween: null
    property bool awaitingFirstFrame: false

    function fadeTo(target, ms, done): void {
        graph.cancelTween(shownTween);
        shownTween = graph.tween(shown, target, ms, graph.outCubic, v => shown = v, () => {
            shownTween = null;
            if (done) done();
        }, true);
    }

    function startOpening(): void {
        awaitingFirstFrame = false;
        firstFrameGuard.stop();
        graph.playOpening();
        // the shell answers on the thread that draws Fuwa: ask when the opening is over
        fadeTo(1, 180, () => shellInfoTimer.restart());
    }
    Timer {
        id: shellInfoTimer
        interval: 150
        onTriggered: fuwa.fetchShellInfo()
    }

    // if the first frame never reports back, open anyway rather than stay invisible
    Timer {
        id: firstFrameGuard
        interval: 300
        onTriggered: if (fuwa.awaitingFirstFrame) fuwa.startOpening()
    }
    Connections {
        target: win
        enabled: fuwa.awaitingFirstFrame
        function onFrameSwapped(): void { fuwa.startOpening(); }
    }

    function close(): void {
        if (!win.visible || closing) return;
        closing = true;
        awaitingFirstFrame = false;
        firstFrameGuard.stop();
        ctxMenu.close();
        powerMenu.open = false;
        if (hintsVisible) Plasmoid.configuration.hintsSeen = true;
        graph.playClosing();
        fadeTo(0, 140, () => Qt.callLater(finishClose));
    }

    function finishClose(): void {
        if (!closing) return;
        closing = false;
        win.hide();
        panelShown = false;
        graph.halt();
        shown = 0;
        searchField.text = "";
        if (!graph.iconsDrawn) warmTimer.restart();     // closed before all was drawn
    }

    // Meta pressed again while fading out: fade back in
    function cancelClose(): void {
        closing = false;
        win.grabbing = true;
        win.requestActivate();
        searchField.forceActiveFocus();
        graph.playReopening();
        fadeTo(1, 140);
    }

    // Esc: menus first, then the search, then the zoom, then Fuwa itself
    function goBack(): void {
        if (ctxMenu.visible) ctxMenu.close();
        else if (powerMenu.open) powerMenu.open = false;
        else if (searching) searchField.text = "";
        else if (graph.zoomed || graph.focusCat) graph.zoomOut();
        else close();
    }

    // ------------------------------------------------------------------ D-Bus
    function dbusCall(service, path, iface, member, args, done, failed): void {
        const reply = DBus.SessionBus.asyncCall({ service: service, path: path, iface: iface, member: member, arguments: args });
        reply.finished.connect(() => {
            if (reply.isError) {
                console.warn("Fuwa: " + member + ": " + reply.error.message);
                if (failed) failed();
            } else if (done) {
                done(reply.value);
            }
        });
    }

    // ------------------------------------------------------------------ facts from the shell
    // Wallpapers and screens of all desktops, KDE's accent colour and the apps pinned to
    // task managers, read through the Plasma shell's scripting interface: at the start and after each
    // opening. The last answer is kept, so an opening never waits for it.
    property var shellInfo: ({ desktops: [], launchers: [] })
    property real screenX: 0
    property real screenY: 0
    property real screenW: 0
    property real screenH: 0
    property url wallpaper: ""

    readonly property string shellScript: [
        'var out = { desktops: [], launchers: [], accent: "" };',
        'var kg = ConfigFile("kdeglobals");',
        'kg.group = "General"; out.accent = String(kg.readEntry("AccentColor") || "");',
        'if (!out.accent) { kg.group = "Colors:Window"; out.accent = String(kg.readEntry("DecorationFocus") || ""); }',
        'var ds = desktops();',
        'for (var i = 0; i < ds.length; i++) {',
        '  var d = ds[i], g = screenGeometry(d.screen);',
        '  d.currentConfigGroup = ["Wallpaper", d.wallpaperPlugin, "General"];',
        '  var cfg = {}, keys = d.configKeys;',
        '  for (var k = 0; k < keys.length; k++) cfg[keys[k]] = String(d.readConfig(keys[k]));',
        '  out.desktops.push({ x: g.x, y: g.y, plugin: d.wallpaperPlugin, cfg: cfg });',
        '}',
        'var ps = panels();',
        'for (var j = 0; j < ps.length; j++) {',
        '  var ws = ps[j].widgets();',
        '  for (var n = 0; n < ws.length; n++) {',
        '    var w = ws[n];',
        '    w.currentConfigGroup = ["General"];',
        '    if (w.type == "org.kde.plasma.icontasks" || w.type == "org.kde.plasma.taskmanager")',
        '      out.launchers = out.launchers.concat(String(w.readConfig("launchers", "")).split(","));',
        '  }',
        '}',
        'print(JSON.stringify(out));'
    ].join("\n")

    function fetchShellInfo(): void {
        dbusCall("org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell", "evaluateScript", [shellScript], text => {
            try {
                shellInfo = JSON.parse(text);
            } catch (e) {
                console.warn("Fuwa: unexpected answer from the shell: " + e);
                return;
            }
            const c = parseColor(shellInfo.accent || "");
            if (c) kdeAccent = c;
            pickWallpaper();
            rebuildRecent();
        });
    }

    // "233,58,154" or "#e93a9a"
    function parseColor(s) {
        const m = /^\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/.exec(s);
        if (m) return Qt.rgba(m[1] / 255, m[2] / 255, m[3] / 255, 1);
        return /^#[0-9a-fA-F]{6}$/.test(s) ? s : null;
    }

    function pickWallpaper(): void {
        let best = null, bd = 1e9;
        for (const d of shellInfo.desktops) {
            const dd = Math.abs(d.x - screenX) + Math.abs(d.y - screenY);
            if (dd < bd) { bd = dd; best = d; }
        }
        const path = best ? wallpaperOf(best) : "";
        const url = path === "" ? "" : (path.startsWith("/") ? "file://" + path : path);
        if (String(wallpaper) !== url) wallpaper = url;
        wallpaperTimer.stop();
        if (best && best.plugin === "org.kde.plasma.dynamicwallpaper" && best.cfg.TimingMode === "1") {
            wallpaperTimer.interval = untilNextSlot(best.cfg);
            wallpaperTimer.start();
        }
    }
    // The day/night wallpaper changes a few times a day: load the next picture when its time comes, not
    // when Fuwa is opened.
    Timer {
        id: wallpaperTimer
        onTriggered: fuwa.pickWallpaper()
    }

    // Supported: a single picture and the day/night wallpaper with its fixed switch times (its
    // sun-position mode shows the day picture). Anything else gets the plain dark gradient.
    function wallpaperOf(d): string {
        const c = d.cfg;
        if (d.plugin === "org.kde.image") return c.Image || "";
        if (d.plugin === "org.kde.plasma.dynamicwallpaper") return c[c.TimingMode === "1" ? dayNightKey(c) : "DayImage"] || "";
        return "";
    }

    readonly property var daySlots: [["Dawn", "06:00"], ["EarlyMorning", "07:30"], ["Day", "09:00"],
                                     ["Evening", "18:00"], ["Dusk", "20:00"], ["Night", "22:00"]]
    // ms until the next switch time (2 s past it)
    function untilNextSlot(c): int {
        const now = new Date();
        let next = 24 * 3600;
        for (const s of daySlots) {
            const parts = String(c[s[0] + "Time"] || s[1]).split(":");
            const at = parseInt(parts[0]) * 3600 + parseInt(parts[1]) * 60
                       - now.getHours() * 3600 - now.getMinutes() * 60 - now.getSeconds();
            if (!isNaN(at)) next = Math.min(next, at > 0 ? at : at + 24 * 3600);
        }
        return (next + 2) * 1000;
    }
    function dayNightKey(c): string {
        const slots = daySlots;
        const now = new Date(), minutes = now.getHours() * 60 + now.getMinutes();
        let slot = "Night";     // before dawn and after night
        for (const s of slots) {
            const parts = String(c[s[0] + "Time"] || s[1]).split(":");
            const h = parseInt(parts[0]), m = parseInt(parts[1]);
            if (isNaN(h) || isNaN(m)) return "DayImage";
            if (minutes >= h * 60 + m) slot = s[0];
        }
        return slot + "Image";
    }

    // ------------------------------------------------------------------ KDE's launcher models
    KCoreAddons.KUser { id: kuser }

    Kicker.RootModel {
        id: rootModel
        autoPopulate: false
        appletInterface: fuwaApplet
        appNameFormat: 0
        flat: true
        sorted: true
        showSeparators: false
        showTopLevelItems: false
        showAllApps: false
        showAllAppsCategorized: false
        showRecentApps: false
        showRecentDocs: false
        showPowerSession: false
        showFavoritesPlaceholder: false
        highlightNewlyInstalledApps: true
        Component.onCompleted: {
            favoritesModel.initForClient("io.github.tobias2909.fuwa.favorites");
            refresh();
        }
        onRefreshed: fuwa.scheduleRebuild()
    }

    Kicker.RunnerModel {
        id: runnerModel
        appletInterface: fuwaApplet
        favoritesModel: rootModel.favoritesModel
        mergeResults: true
        query: searchField.text
    }

    Kicker.RecentUsageModel {
        id: recentModel
        favoritesModel: rootModel.favoritesModel
        shownItems: Kicker.RecentUsageModel.OnlyApps
        ordering: Kicker.RecentUsageModel.Recent
    }

    Kicker.SystemModel {
        id: systemModel
        favoritesModel: rootModel.systemFavoritesModel
    }

    Kicker.ProcessRunner { id: processRunner }

    function storageId(fid): string {
        const s = String(fid || "");
        return s.startsWith("applications:") ? s.substring(13) : s;
    }

    // categories and their apps
    Instantiator {
        id: catInst
        model: rootModel
        onObjectAdded: fuwa.scheduleRebuild()
        onObjectRemoved: fuwa.scheduleRebuild()
        delegate: Instantiator {
            required property int index
            required property string display
            required property var decoration
            model: rootModel.modelForRow(index)
            onObjectAdded: fuwa.scheduleRebuild()
            onObjectRemoved: fuwa.scheduleRebuild()
            delegate: QtObject {
                required property int index
                required property var model
            }
        }
    }

    Instantiator {
        id: favInst
        model: rootModel.favoritesModel
        onObjectAdded: fuwa.scheduleRebuild()
        onObjectRemoved: fuwa.scheduleRebuild()
        delegate: QtObject {
            required property int index
            required property var model
        }
    }

    Instantiator {
        id: recentInst
        model: recentModel
        onObjectAdded: fuwa.rebuildRecent()
        onObjectRemoved: fuwa.rebuildRecent()
        delegate: QtObject {
            required property int index
            required property var model
        }
    }

    Instantiator {
        id: resultInst
        model: runnerModel.count > 0 ? runnerModel.modelForRow(0) : null
        onObjectAdded: highlightTimer.restart()
        onObjectRemoved: highlightTimer.restart()
        delegate: QtObject {
            required property int index
            required property var model
        }
    }

    Instantiator {
        id: systemInst
        model: systemModel
        onObjectAdded: fuwa.rebuildPower()
        onObjectRemoved: fuwa.rebuildPower()
        delegate: QtObject {
            required property int index
            required property var model
        }
    }

    // Category colours are spread around the colour wheel so no two look alike.
    readonly property var colorByIcon: ({
        "applications-multimedia": "#f06b6b", "applications-games": "#eab04d",
        "applications-education": "#f39256", "applications-development": "#b5d65a",
        "applications-utilities": "#5fd38e", "applications-internet": "#4cc9e0",
        "applications-office": "#6c95f7", "preferences-system": "#9d86f7",
        "applications-system": "#cf7ff0", "applications-graphics": "#f27fbf",
        "applications-science": "#7fd6c2"
    })
    readonly property var spareColors: ["#9d86f7", "#f39256", "#d6c45a", "#7fd6c2", "#9a9aa8", "#c9a27a"]

    property var appCategory: ({})          // storage id -> { name, color }
    property var favIds: ({})

    Timer {
        id: rebuildTimer
        interval: 200
        onTriggered: fuwa.rebuild()
    }
    // on screen (a favourite added or removed in Fuwa) the change shows at once
    function scheduleRebuild(): void {
        rebuildTimer.interval = win.visible ? 30 : 200;
        rebuildTimer.restart();
    }

    function rebuild(): void {
        const cats = [], appCat = {}, favs = [], fIds = {};
        const used = {};
        let spare = 0;
        for (let i = 0; i < favInst.count; i++) {
            const o = favInst.objectAt(i);
            if (!o) continue;
            const m = o.model, id = storageId(m.favoriteId);
            fIds[id] = true;
            favs.push({ kind: "fav", name: m.display, icon: String(m.decoration), id: id, desc: m.description || "",
                        row: o.index, obj: o, catIdx: -1, color: "#c4b2ff" });
        }
        for (let i = 0; i < catInst.count; i++) {
            const ci = catInst.objectAt(i);
            if (!ci || ci.count === 0) continue;
            const icon = String(ci.decoration);
            const key = icon.replace(/-symbolic$/, "");
            let color = colorByIcon[key];
            if (!color || used[color]) {
                while (used[spareColors[spare % spareColors.length]] && spare < spareColors.length) spare++;
                color = spareColors[spare % spareColors.length];
                spare++;
            }
            used[color] = true;
            const cat = { name: ci.display, icon: icon, color: color, row: ci.index, apps: [] };
            for (let k = 0; k < ci.count; k++) {
                const o = ci.objectAt(k);
                if (!o) continue;
                const m = o.model, id = storageId(m.favoriteId);
                if (!appCat[id]) appCat[id] = { name: cat.name, color: color, catIdx: cats.length };
                if (fIds[id]) continue;
                cat.apps.push({ kind: "app", name: m.display, icon: String(m.decoration), id: id, desc: m.description || "",
                                isNew: !!m.isNewlyInstalled, catRow: ci.index, row: o.index, obj: o });
            }
            cats.push(cat);
        }
        for (const f of favs) {
            const c = appCat[f.id];
            if (c) { f.catIdx = c.catIdx; f.color = c.color; }
        }
        appCategory = appCat;
        favIds = fIds;
        graph.setModel({ cats: cats, favs: favs });
        rebuildRecent();
    }

    // ------------------------------------------------------------------ recent apps
    // the most recently used apps, leaving out favourites and apps pinned to any task manager
    property var recentList: []
    function rebuildRecent(): void {
        const pinned = {};
        for (const l of shellInfo.launchers) {
            const s = String(l).trim();
            if (s.startsWith("applications:")) pinned[s.substring(13)] = true;
            else if (s.startsWith("file://")) pinned[s.substring(s.lastIndexOf("/") + 1)] = true;
        }
        const out = [], max = Plasmoid.configuration.recentCount;
        for (let i = 0; i < recentInst.count && out.length < max; i++) {
            const o = recentInst.objectAt(i);
            if (!o) continue;
            const m = o.model, id = storageId(m.favoriteId);
            if (!id || favIds[id] || pinned[id]) continue;
            out.push({ kind: "recent", name: m.display, icon: String(m.decoration), id: id, row: o.index, obj: o });
        }
        recentList = out;
    }

    // ------------------------------------------------------------------ session actions
    property var powerEntries: []
    function rebuildPower(): void {
        const byId = {};
        for (let i = 0; i < systemInst.count; i++) {
            const o = systemInst.objectAt(i);
            if (o && !o.model.disabled) byId[o.model.favoriteId] = { text: o.model.display, icon: String(o.model.decoration), row: o.index };
        }
        const order = ["lock-screen", "suspend", "reboot", "shutdown", "|", "logout", "switch-user", "hibernate"];
        const out = [];
        for (const id of order) {
            if (id === "|") { if (out.length) out.push({ separator: true }); }
            else if (byId[id]) out.push(byId[id]);
        }
        if (out.length && out[out.length - 1].separator) out.pop();
        powerEntries = out;
    }

    // ------------------------------------------------------------------ launching
    function sourceModel(e) {
        if (e.kind === "fav") return rootModel.favoritesModel;
        if (e.kind === "recent") return recentModel;
        if (e.kind === "result") return runnerModel.modelForRow(0);
        return rootModel.modelForRow(e.catRow);
    }
    function launch(e): void {
        const m = sourceModel(e);
        close();
        if (m) m.trigger(e.row, "", null);
    }

    // ------------------------------------------------------------------ search
    Timer {
        id: highlightTimer
        interval: 60
        onTriggered: {
            if (!fuwa.searching) { graph.highlight = null; return; }
            const ids = {};
            for (let i = 0; i < resultInst.count && i < 40; i++) {
                const o = resultInst.objectAt(i);
                if (o) ids[fuwa.storageId(o.model.favoriteId)] = true;
            }
            graph.highlight = ids;
        }
    }
    onSearchingChanged: highlightTimer.restart()

    // ------------------------------------------------------------------ right-click menus
    function appMenu(e, x, y): void {
        const items = [];
        const m = sourceModel(e);
        const list = e.obj && e.obj.model.hasActionList ? Array.from(e.obj.model.actionList || []) : [];
        // the app's own actions come first, before the first separator
        let own = [];
        let rest = list;
        const firstSep = list.findIndex(a => a && a.type === "separator");
        const isAddTo = a => a && ["addToDesktop", "addToTaskManager", "addToPanel"].includes(a.actionId);
        if (firstSep > 0 && !list.slice(0, firstSep).some(isAddTo)) {
            own = list.slice(0, firstSep);
            rest = list.slice(firstSep + 1);
        }
        const toItem = a => a.type === "separator" ? { separator: true }
                                                     : { text: a.text, icon: a.icon || "", run: () => { close(); m.trigger(e.row, a.actionId, a.actionArgument); } };
        const shown = own.length > 5 ? own.slice(0, 4) : own;
        for (const a of shown) items.push(toItem(a));
        if (own.length > shown.length) {
            const more = own.slice(4);
            items.push({ text: more.length + " more", icon: "overflow-menu", keep: true,
                         run: () => { const at = ctxMenu.items.findIndex(it => it.keep);
                                      const copy = ctxMenu.items.slice();
                                      copy.splice(at, 1, ...more.map(toItem));
                                      ctxMenu.items = copy; } });
        }
        if (items.length) items.push({ separator: true });
        // the favourite comes out of the centre or goes back into it: zoom out so the centre shows
        const favs = rootModel.favoritesModel, fid = e.obj ? e.obj.model.favoriteId : "";
        const showCentre = () => { ctxMenu.close(); if (graph.zoomed || graph.focusCat) graph.zoomOut(); };
        if (fid && favs.isFavorite(fid))
            items.push({ text: "Remove from favourites", icon: "bookmark-remove", run: () => { showCentre(); favs.removeFavorite(fid); } });
        else if (fid)
            items.push({ text: "Add to favourites", icon: "bookmark-new", run: () => { showCentre(); favs.addFavorite(fid, -1); } });
        for (const a of rest) {
            if (a.type === "separator" && (!items.length || items[items.length - 1].separator)) continue;   // never two in a row
            items.push(toItem(a));
        }
        while (items.length && items[items.length - 1].separator) items.pop();
        if (items.length) ctxMenu.show(items, x, y);
    }
    // A search result that is an app in the graph gets the very menu of its dot or favourite;
    // anything else (a settings page, a file, ...) the actions the search gives it.
    function resultMenu(row, m, x, y): void {
        const e = graph.entryFor(storageId(m.favoriteId));
        appMenu(e || { kind: "result", row: row, obj: { model: m } }, x, y);
    }
    function categoryMenu(e, x, y): void {
        ctxMenu.show([{ text: "Edit in menu editor", icon: "kmenuedit", run: () => { close(); processRunner.runMenuEditor(); } }], x, y);
    }
    function emptyMenu(x, y): void {
        ctxMenu.show([{ text: "Settings…", icon: "configure", run: () => {
            close();
            const a = Plasmoid.internalAction("configure");
            if (a) a.trigger();
        } }], x, y);
    }

    property bool hintsVisible: false

    // ------------------------------------------------------------------ the taskbar
    // The pointer at the bottom edge shows the panel: Fuwa's window then leaves out the panel's
    // place (KWin fits it into the screen minus the panel, as for a maximised window) and drops
    // from the overlay layer to the panels' own layer, so the panel's tooltips and window
    // previews show above Fuwa. Fuwa's content keeps the screen's size and is only cut off.
    // The pointer back over Fuwa covers the panel again.
    property bool panelShown: false
    onPanelShownChanged: win.update()       // layer-shell changes take effect with the next frame

    // ------------------------------------------------------------------ the window
    // A layer-shell surface above everything, covering one whole screen. Unlike a normal window
    // it goes exactly onto the screen it is given and gets the keyboard without having to be
    // activated by KWin.
    Window {
        id: win
        title: "Fuwa"
        flags: Qt.FramelessWindowHint | (fuwa.warming ? Qt.WindowTransparentForInput : 0)
        color: "transparent"
        visible: false
        LayerShell.Window.scope: "fuwa"
        LayerShell.Window.layer: fuwa.warming ? LayerShell.Window.LayerBackground
                                 : fuwa.panelShown ? LayerShell.Window.LayerTop : LayerShell.Window.LayerOverlay
        LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorBottom
                                   | LayerShell.Window.AnchorLeft | LayerShell.Window.AnchorRight
        LayerShell.Window.exclusionZone: fuwa.panelShown ? 0 : -1
        // Exclusive only until it has the keyboard; then on-demand, so a click on another window
        // takes the keyboard away and Fuwa closes.
        property bool grabbing: true
        LayerShell.Window.keyboardInteractivity: fuwa.closing || fuwa.warming ? LayerShell.Window.KeyboardInteractivityNone
                                                 : grabbing ? LayerShell.Window.KeyboardInteractivityExclusive
                                                            : LayerShell.Window.KeyboardInteractivityOnDemand
        LayerShell.Window.activateOnShow: !fuwa.warming
        onActiveChanged: {
            if (active) grabbing = false;
            else if (visible && !grabbing && !fuwa.warming) fuwa.close();
        }

        Item {
            id: content
            width: fuwa.screenW || parent.width       // the screen's size, also while the panel shows
            height: fuwa.screenH || parent.height
            opacity: fuwa.shown

            // Watches the pointer for the taskbar: the bottom 2 px show the panel, 8 px above the
            // window's (then shorter) bottom hide it again. Not while a button is held (dragging a
            // dot or the view). It sits on this root rather than on an item above the others: Qt
            // hands a hover only to the topmost hovered item and its parents, so an item above
            // would take it from everything below (the graph, the buttons, the results).
            HoverHandler {
                onPointChanged: {
                    if (fuwa.closing || fuwa.warming || graph.pressed) return;
                    const y = point.position.y;
                    if (!fuwa.panelShown && y >= win.height - 2) fuwa.panelShown = true;
                    else if (fuwa.panelShown && y < win.height - 8) fuwa.panelShown = false;
                }
            }

            // while fading out, clicks and the wheel do nothing
            MouseArea {
                anchors.fill: parent
                z: 1000
                visible: fuwa.closing
                acceptedButtons: Qt.AllButtons
                hoverEnabled: true
                onWheel: w => w.accepted = true
            }

            // background: the wallpaper of this screen, blurred and darkened
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0; color: "#1b1830" }
                    GradientStop { position: 1; color: "#08080e" }
                }
            }
            Image {
                id: wallImg
                anchors.fill: parent
                source: fuwa.wallpaper
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: 1280
                asynchronous: true
                retainWhileLoading: true    // the old picture stays until the new one is there
                visible: false
            }
            MultiEffect {
                anchors.fill: parent
                source: wallImg
                visible: wallImg.status === Image.Ready || (wallImg.status === Image.Loading && wallImg.implicitWidth > 0)
                blurEnabled: true
                blur: 0.2 + 0.8 * fuwa.shown
                blurMax: 48
                autoPaddingEnabled: false
            }
            Rectangle {
                anchors.fill: parent
                color: "#05050a"
                opacity: Plasmoid.configuration.darkness / 100
            }

            Graph {
                id: graph
                anchors.fill: parent
                win: win
                fontFamily: fuwa.fontFamily
                accent: fuwa.accent
                dotNames: Plasmoid.configuration.dotNames
                userName: kuser.fullName || kuser.loginName
                userFace: kuser.faceIconUrl
                speed: fuwa.speed
                animateChanges: win.visible && !fuwa.closing && !fuwa.warming
                onBuilt: {
                    if (fuwa.warming) graph.drawIcons();       // the menu changed meanwhile: draw the new graph
                    else if (!win.visible) warmTimer.restart();
                }
                opacity: fuwa.searching ? 0.9 : 1
                onLaunchRequested: e => fuwa.launch(e)
                onContextRequested: (e, x, y) => fuwa.appMenu(e, x, y)
                onCategoryContextRequested: (e, x, y) => fuwa.categoryMenu(e, x, y)
                onEmptyContextRequested: (x, y) => fuwa.emptyMenu(x, y)
                onCloseRequested: fuwa.close()
                onHubClicked: { fuwa.close(); KCM.KCMLauncher.openSystemSettings("kcm_users"); }
            }

            // ---- top-right: one power button that opens a list
            TopButton {
                id: powerButton
                x: parent.width - width - 28; y: 24
                icon: "system-shutdown-symbolic"
                tip: "Power"
                accent: fuwa.accent
                active: powerMenu.open
                onClicked: { ctxMenu.close(); powerMenu.open = !powerMenu.open; }
            }

            // ---- search field
            Item {
                id: searchBox
                width: Math.min(680, parent.width - 400)
                height: 46
                anchors.horizontalCenter: parent.horizontalCenter
                y: 34

                WheelStop {}

                TextInput {
                    id: searchField
                    anchors.fill: parent
                    anchors.leftMargin: 44
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: fuwa.fontFamily
                    font.pixelSize: 22
                    color: "#f2eeff"
                    selectionColor: fuwa.accent
                    selectedTextColor: "#ffffff"
                    clip: true
                    focus: true
                    onTextChanged: results.currentIndex = 0
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Escape) { fuwa.goBack(); e.accepted = true; }
                        else if (e.key === Qt.Key_Down && fuwa.searching) { results.step(1); e.accepted = true; }
                        else if (e.key === Qt.Key_Up && fuwa.searching) { results.step(-1); e.accepted = true; }
                        else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && fuwa.searching) { results.activate(); e.accepted = true; }
                        else if (e.key === Qt.Key_F12) { graph.collectStats = !graph.collectStats; e.accepted = true; }
                    }
                }
                Kirigami.Icon {
                    x: 8; width: 24; height: 24
                    anchors.verticalCenter: parent.verticalCenter
                    source: "search-symbolic"
                    color: "#cfc8ea"
                    isMask: true
                    opacity: 0.7
                }
                Text {
                    anchors.fill: searchField
                    verticalAlignment: Text.AlignVCenter
                    visible: searchField.text === ""
                    text: "find an app or setting, or type 2+2"
                    font: searchField.font
                    color: "#a39cc0"
                    opacity: 0.8
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 2
                    radius: 1
                    color: fuwa.accent
                    opacity: searchField.text === "" ? 0.55 : 0.95
                }
            }

            // ---- under the search field: recent apps, or the results while typing
            WheelStop {
                anchors.fill: recentRow
                visible: recentRow.visible
            }
            Row {
                id: recentRow
                visible: !fuwa.searching && fuwa.recentList.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                y: searchBox.y + searchBox.height + 18
                spacing: 10
                Repeater {
                    model: fuwa.recentList
                    MouseArea {
                        id: rec
                        required property var modelData
                        width: 88; height: 74
                        hoverEnabled: true
                        onClicked: fuwa.launch(modelData)
                        Rectangle {
                            anchors.fill: parent
                            radius: 10
                            color: fuwa.accent
                            opacity: rec.containsMouse ? 0.18 : 0
                        }
                        Kirigami.Icon {
                            width: 36; height: 36
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 8
                            source: rec.modelData.icon
                        }
                        Text {
                            width: parent.width - 8
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 50
                            horizontalAlignment: Text.AlignHCenter
                            text: rec.modelData.name
                            elide: Text.ElideRight
                            font.family: fuwa.fontFamily
                            font.pixelSize: 11
                            color: "#ddd7f0"
                            opacity: rec.containsMouse ? 1 : 0.75
                        }
                    }
                }
            }

            Rectangle {
                id: resultsPanel
                visible: fuwa.searching && results.count > 0
                width: searchBox.width
                height: Math.min(results.contentHeight, 8 * 48) + 12
                anchors.horizontalCenter: parent.horizontalCenter
                y: searchBox.y + searchBox.height + 12
                radius: 12
                color: "#14121f"
                opacity: 0.96
                border.color: Qt.rgba(fuwa.accent.r, fuwa.accent.g, fuwa.accent.b, 0.4)
                border.width: 1

                // takes the wheel when the list is already at its end, or too short to scroll
                WheelStop {}

                ListView {
                    id: results
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    model: runnerModel.count > 0 ? runnerModel.modelForRow(0) : null
                    currentIndex: 0
                    boundsBehavior: Flickable.StopAtBounds
                    highlightMoveDuration: 0
                    function step(d): void {
                        if (count === 0) return;
                        currentIndex = Math.max(0, Math.min(count - 1, currentIndex + d));
                        positionViewAtIndex(currentIndex, ListView.Contain);
                    }
                    function activate(): void {
                        if (count === 0 || !model) return;
                        const m = model;
                        const row = Math.max(0, currentIndex);
                        fuwa.close();
                        m.trigger(row, "", null);
                    }
                    delegate: MouseArea {
                        id: res
                        required property int index
                        required property var model
                        readonly property var cat: fuwa.appCategory[fuwa.storageId(model.favoriteId)]
                        width: ListView.view.width
                        height: 48
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: m => {
                            results.currentIndex = index;
                            if (m.button === Qt.RightButton) {
                                const p = mapToItem(content, m.x, m.y);
                                fuwa.resultMenu(index, model, p.x, p.y);
                            } else {
                                results.activate();
                            }
                        }
                        onContainsMouseChanged: if (containsMouse) results.currentIndex = index
                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: fuwa.accent
                            opacity: res.ListView.isCurrentItem ? 0.28 : 0
                        }
                        Kirigami.Icon {
                            x: 12; width: 28; height: 28
                            anchors.verticalCenter: parent.verticalCenter
                            source: res.model.decoration
                        }
                        Text {
                            x: 52
                            width: parent.width - 52 - catLabel.width - 24
                            anchors.verticalCenter: parent.verticalCenter
                            text: res.model.display
                            elide: Text.ElideRight
                            font.family: fuwa.fontFamily
                            font.pixelSize: 16
                            color: "#f2eeff"
                        }
                        Row {
                            id: catLabel
                            anchors.right: parent.right
                            anchors.rightMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8
                            Rectangle {
                                visible: !!res.cat
                                width: 9; height: 9; radius: 4.5
                                anchors.verticalCenter: parent.verticalCenter
                                color: res.cat ? res.cat.color : "transparent"
                            }
                            Text {
                                text: res.cat ? res.cat.name : (res.model.group || "")
                                font.family: fuwa.fontFamily
                                font.pixelSize: 13
                                color: res.cat ? res.cat.color : "#a39cc0"
                            }
                        }
                    }
                }
            }

            // ---- power list
            Rectangle {
                id: powerMenu
                property bool open: false
                visible: open
                x: parent.width - width - 24
                y: powerButton.y + powerButton.height + 8
                width: 230
                height: powerCol.height + 12
                radius: 12
                color: "#14121f"
                opacity: 0.97
                border.color: Qt.rgba(fuwa.accent.r, fuwa.accent.g, fuwa.accent.b, 0.4)
                border.width: 1
                WheelStop {}
                Column {
                    id: powerCol
                    x: 6; y: 6
                    width: parent.width - 12
                    Repeater {
                        model: fuwa.powerEntries
                        MenuRow {
                            required property var modelData
                            width: powerCol.width
                            entry: modelData
                            accent: fuwa.accent
                            fontFamily: fuwa.fontFamily
                            onClicked: {
                                const row = modelData.row;
                                fuwa.close();
                                systemModel.trigger(row, "", null);
                            }
                        }
                    }
                }
            }

            // ---- right-click menu, drawn in Fuwa's own style
            MouseArea {
                anchors.fill: parent
                visible: ctxMenu.visible
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onPressed: ctxMenu.close()
                onWheel: w => w.accepted = true
            }
            Rectangle {
                id: ctxMenu
                property var items: []
                visible: false
                width: 290
                height: ctxCol.height + 12
                radius: 12
                color: "#14121f"
                opacity: 0.97
                border.color: Qt.rgba(fuwa.accent.r, fuwa.accent.g, fuwa.accent.b, 0.4)
                border.width: 1
                function show(list, px, py): void {
                    powerMenu.open = false;
                    items = list;
                    x = Math.min(px, content.width - width - 8);
                    visible = true;
                    y = Math.max(8, Math.min(py, content.height - height - 8));
                }
                function close(): void { visible = false; }
                Column {
                    id: ctxCol
                    x: 6; y: 6
                    width: parent.width - 12
                    Repeater {
                        model: ctxMenu.items
                        MenuRow {
                            required property var modelData
                            width: ctxCol.width
                            entry: modelData
                            accent: fuwa.accent
                            fontFamily: fuwa.fontFamily
                            onClicked: modelData.run()
                        }
                    }
                }
            }

            // ---- first-time key hints
            Text {
                visible: fuwa.hintsVisible
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 26
                text: "type to search    drag the dots    wheel zooms    click a category to open it    right-click for more    Esc closes"
                font.family: fuwa.fontFamily
                font.pixelSize: 15
                color: "#b4add0"
            }

            // ---- debug numbers (F12)
            Text {
                visible: graph.collectStats
                x: 28; y: parent.height - 50
                text: graph.statsText
                font.family: fuwa.fontFamily
                font.pixelSize: 15
                color: "#e0b25a"
            }
        }

    }

    // ------------------------------------------------------------------ development only
    // In plasmawindowed, a picture of the window is saved shortly after it opens.
    Timer {
        id: devShot
        interval: 1500
        onTriggered: {
            const dir = String(StandardPaths.writableLocation(StandardPaths.TempLocation)).replace("file://", "");
            content.grabToImage(r => {
                r.saveToFile(dir + "/fuwa-dev.png");
                console.warn("Fuwa: saved " + dir + "/fuwa-dev.png, window active: " + win.active);
            });
        }
    }

    Component.onCompleted: fetchShellInfo()
}
