#!/bin/sh
# Hands-on prototype. Default runs through XWayland, because native-Wayland Qt is held at 60 fps on
# some multi-monitor setups; --native shows that native behaviour. Extra arguments go to proto.py.
cd "$(dirname "$0")" || exit 1
if [ "$1" = "--native" ]; then
    shift
    exec python3 -I proto.py "$@"
fi
QT_QPA_PLATFORM=xcb exec python3 -I proto.py "$@"
