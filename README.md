# Fuwa

A node-graph app launcher for KDE Plasma: press Meta and your apps appear as a graph around you,
grouped into categories, with search, recent apps and session actions.

Status: early prototype. `prototype/` holds a throwaway test of the look and the physics; it does not
launch anything yet.

## Prototype

```sh
prototype/play.sh            # full-screen on the fastest screen; Esc closes
prototype/play.sh --native   # native Wayland instead of XWayland
python3 prototype/proto.py --bench   # scripted measurement of every physics mode
```

The first run collects the installed apps, System Settings pages, wallpaper and avatar of the current
user into `prototype/.cache/`, which stays out of git.

Needs Python 3 with PySide6 (Qt 6.5 or newer).
