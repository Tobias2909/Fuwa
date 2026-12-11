#!/usr/bin/env python3
"""Collect this machine's apps, System Settings pages, wallpaper and avatar into .cache/ for the prototype.

Everything written here is personal to the machine it runs on, which is why .cache/ is gitignored.
"""
import configparser
import getpass
import json
import os
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"

APP_DIRS = [Path.home() / ".local/share/applications",
            Path("/var/lib/flatpak/exports/share/applications"),
            Path.home() / ".local/share/flatpak/exports/share/applications",
            Path("/usr/share/applications")]

# first match wins, so every app has exactly one home in the graph
CATEGORIES = [("Games", {"Game"}, "#e0b25a"), ("Code", {"Development"}, "#b6d36a"),
              ("Create", {"Graphics"}, "#f08fb6"), ("Media", {"AudioVideo", "Audio", "Video"}, "#f0646e"),
              ("Internet", {"Network"}, "#5fc9b4"), ("Work", {"Office"}, "#7aa2f7"),
              ("Learn", {"Education", "Science"}, "#9d8cf0"), ("Settings", {"Settings"}, "#8fa3e8"),
              ("System", {"System"}, "#a77bdb"), ("Tools", {"Utility"}, "#6fd1c9")]
OTHER_COLOR = "#9a9aa8"


def desktop_entry(path):
    cp = configparser.RawConfigParser(strict=False, interpolation=None)
    try:
        cp.read(path, encoding="utf-8")
        return cp["Desktop Entry"]
    except Exception:
        return None


def collect_apps():
    seen, groups, settings_pages = set(), {name: [] for name, _, _ in CATEGORIES}, []
    groups["Other"] = []
    for base in APP_DIRS:
        if not base.is_dir():
            continue
        for f in sorted(base.rglob("*.desktop")):
            desktop_id = f.relative_to(base).as_posix().replace("/", "-")
            if desktop_id in seen:          # earlier dirs override later ones, like XDG does
                continue
            seen.add(desktop_id)
            e = desktop_entry(f)
            if e is None or e.get("Type") != "Application":
                continue
            if desktop_id.startswith("kcm_"):   # a System Settings page
                if e.get("Name"):
                    settings_pages.append(e.get("Name"))
                continue
            if e.get("NoDisplay", "").lower() == "true" or e.get("Hidden", "").lower() == "true":
                continue
            only = e.get("OnlyShowIn", "")
            if (only and "KDE" not in only.split(";")) or "KDE" in e.get("NotShowIn", "").split(";"):
                continue
            cats = set(e.get("Categories", "").split(";"))
            home = next((name for name, keys, _ in CATEGORIES if cats & keys), "Other")
            groups[home].append(e.get("Name", desktop_id))
    groups["Settings"] += settings_pages
    colors = {name: col for name, _, col in CATEGORIES} | {"Other": OTHER_COLOR}
    return [{"name": k, "color": colors[k], "apps": sorted(set(v), key=str.lower)}
            for k, v in groups.items() if v]


def find_wallpaper():
    """First existing image named in Plasma's desktop config (plain or day/night wallpaper)."""
    rc = Path.home() / ".config/plasma-org.kde.plasma.desktop-appletsrc"
    if not rc.exists():
        return None
    for line in rc.read_text(errors="replace").splitlines():
        m = re.match(r"(Image|DayImage)=(.+)", line.strip())
        if m:
            p = Path(m.group(2).removeprefix("file://"))
            if p.is_file() and p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}:
                return p
    return None


def find_avatar(user):
    for p in (Path("/var/lib/AccountsService/icons") / user, Path.home() / ".face.icon", Path.home() / ".face"):
        if p.is_file():
            return p
    return None


def main():
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    from PySide6.QtCore import Qt
    from PySide6.QtGui import QGuiApplication, QImage, QPainter, QPainterPath

    app = QGuiApplication([])  # noqa: F841  (QImage scaling wants an app object)
    CACHE.mkdir(exist_ok=True)
    user = getpass.getuser()
    cats = collect_apps()
    (CACHE / "data.json").write_text(json.dumps({"user": user, "cats": cats}, indent=1))

    wall = find_wallpaper()
    if wall:
        # cheap blur: shrink hard, scale back up smoothly
        img = QImage(str(wall)).scaled(160, 90, Qt.KeepAspectRatioByExpanding, Qt.SmoothTransformation)
        img.scaled(2560, 1440, Qt.KeepAspectRatioByExpanding, Qt.SmoothTransformation).save(str(CACHE / "bg.png"))

    avatar = find_avatar(user)
    if avatar:
        src = QImage(str(avatar)).scaled(224, 224, Qt.KeepAspectRatioByExpanding, Qt.SmoothTransformation)
        out = QImage(224, 224, QImage.Format_ARGB32_Premultiplied)
        out.fill(Qt.transparent)
        p = QPainter(out)
        p.setRenderHint(QPainter.Antialiasing)
        clip = QPainterPath()
        clip.addEllipse(0, 0, 224, 224)
        p.setClipPath(clip)
        p.drawImage(0, 0, src)
        p.end()
        out.save(str(CACHE / "avatar.png"))

    dots = sum(len(c["apps"]) for c in cats)
    print(f"{len(cats)} categories, {dots} dots, wallpaper: {'yes' if wall else 'no'}, avatar: {'yes' if avatar else 'no'}")


if __name__ == "__main__":
    main()
