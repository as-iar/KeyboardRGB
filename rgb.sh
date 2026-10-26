#!/bin/sh
# Starts the keyboard bridge and the music visualizer. Ctrl-C (or closing the window) stops both.
cd "$(dirname "$0")"
pgrep -x ColorHoster >/dev/null || ./ColorHoster --brightness --json ./URX_Core75_VIA.json >colorhoster.log 2>&1 &
trap 'pkill -x ColorHoster' EXIT
./rgbviz "$@"
