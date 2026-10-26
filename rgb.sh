#!/bin/sh
# Music lighting for the URX Core75.  Usage: rgb.sh on | off | toggle (default)
cd "$(dirname "$0")"

stop() {
  pkill -x rgbviz
  pkill -INT -x ColorHoster # Ctrl-C lets it release the keyboard cleanly
  for _ in 1 2 3 4 5 6; do pgrep -qx ColorHoster || { sleep 2; return 0; }; sleep 0.5; done # the keyboard needs a moment to be released
  pkill -9 -x ColorHoster # a stuck bridge ignores SIGTERM and keeps the keyboard busy for the next start
  sleep 1
}

start() {
  for _ in 1 2; do
    stop
    nohup ./ColorHoster --brightness --json ./URX_Core75_VIA.json >colorhoster.log 2>&1 &
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      if nc -z 127.0.0.1 6742 2>/dev/null; then
        nohup ./rgbviz >viz.log 2>&1 &
        echo on
        return 0
      fi
      sleep 0.5
    done
  done
  stop
  echo failed
}

case "$1" in
  on) start ;;
  off) stop; echo off ;;
  *) if pgrep -qx rgbviz; then stop; echo off; else start; fi ;;
esac
