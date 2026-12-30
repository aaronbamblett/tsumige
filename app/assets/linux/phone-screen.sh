#!/usr/bin/env bash
# Copyright (c) 2026 Aaron Bamblett
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

set -u

VIRTUAL=Virtual-tsumige
UNIT=tsumige-screen.service
STOP_TIMER=tsumige-screen-stop.timer
STOP_UNIT=tsumige-screen-stop
PROC=${TSUMIGE_PROC_ROOT:-/proc}

die() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

usage() {
  die "Usage: phone-screen.sh check | up W H | down [--now] | place TAG | close TAG | finish TAG" 2
}

tick() {
  printf '%s' "${TSUMIGE_TICK:-$1}"
}

poll() {
  local tries=$1 t=$2 i
  shift 2
  for ((i = 0; i < tries; i++)); do
    "$@" && return 0
    sleep "$(tick "$t")"
  done
  return 1
}

state_dir() {
  [ -n "${XDG_RUNTIME_DIR:-}" ] || die "XDG_RUNTIME_DIR is not set, so the state folder cannot be found."
  STATE=$XDG_RUNTIME_DIR/tsumige-phone
  case $STATE in
    *[!A-Za-z0-9/._-]*) die "The state folder path contains characters this script does not allow." ;;
  esac
  mkdir -p "$STATE" || die "Could not create the state folder $STATE."
  chmod 700 "$STATE"
}

set_stopping() {
  printf '%s\n' "$1" > "$STATE/stopping"
}

outputs() {
  kscreen-doctor -o 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | awk '
    function flush() {
      if (name != "") print name, (conn ? 1 : 0), (prio == "" ? "-" : prio), (origin == "" ? "-" : origin), (size == "" ? "-" : size)
    }
    $1 == "Output:" { flush(); name = $3; conn = 0; prio = ""; origin = ""; size = "" }
    $1 == "connected" { conn = 1 }
    $1 == "priority" { prio = $2 }
    $1 == "Geometry:" { origin = $2; size = $3 }
    END { flush() }'
}

primary_name() {
  outputs | awk '$3 == 1 { print $1; exit }'
}

primary_is() {
  [ "$(primary_name)" = "$1" ]
}

virtual_ready() {
  outputs | awk -v n="$VIRTUAL" -v s="$1x$2" '$1 == n && $2 == 1 && $5 == s { f = 1 } END { exit !f }'
}

virtual_origin() {
  outputs | awk -v n="$VIRTUAL" '$1 == n && $2 == 1 { print $4; exit }'
}

valid_dim() {
  [[ $1 =~ ^(0|[1-9][0-9]{0,3})$ ]] && [ "$1" -ge 320 ] && [ "$1" -le 7680 ]
}

valid_tag() {
  [[ $1 =~ ^[A-Za-z0-9-]{1,64}$ ]]
}

fail_up() {
  set_stopping yes
  systemctl --user stop "$UNIT" >/dev/null 2>&1
  die "$1"
}

gamescope_pids() {
  grep -lszxF -- "TSUMIGE_RUN=$1" "$PROC"/[0-9]*/environ 2>/dev/null | while IFS= read -r f; do
    local pid=${f#"$PROC"/}
    pid=${pid%%/*}
    [ "$(cat "$PROC/$pid/comm" 2>/dev/null)" = gamescopereaper ] || continue
    local ppid
    ppid=$(awk '/^PPid:/ { print $2 }' "$PROC/$pid/status" 2>/dev/null)
    [ -n "$ppid" ] && printf '%s\n' "$ppid"
  done
}

window_uuids() {
  busctl --user call org.kde.KWin /WindowsRunner org.kde.krunner1 Match s gamescope 2>/dev/null |
    grep -oE '"[0-9]+_\{[^"]*\}"' | sed 's/^"[0-9]*_//; s/"$//'
}

field() {
  awk -v k="\"$1\"" '{ for (i = 1; i < NF; i++) if ($i == k) { print $(i + 2); exit } }'
}

num_eq() {
  awk -v a="$1" -v b="$2" 'BEGIN { exit !(a != "" && a + 0 == b + 0) }'
}

move_windows() {
  local pids=$1 js=$STATE/place.js name=tsumige-place-$$-$RANDOM id list
  local -a arr
  read -ra arr <<<"$pids"
  list=$(IFS=,; printf '%s' "${arr[*]}")
  cat > "$js" <<EOF
var pids = [$list];
var out = workspace.screens.filter(function (s) { return s.name === "$VIRTUAL"; })[0];
workspace.windowList().forEach(function (w) {
  if (!out || pids.indexOf(w.pid) < 0) return;
  workspace.sendClientToScreen(w, out);
  w.fullScreen = true;
  workspace.activeWindow = w;
});
EOF
  id=$(busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting loadScript ss "$js" "$name" 2>/dev/null | awk '{ print $2 }')
  [ -n "$id" ] || return 1
  busctl --user call org.kde.KWin "/Scripting/Script$id" org.kde.kwin.Script run >/dev/null 2>&1
  busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s "$name" >/dev/null 2>&1
}

placed() {
  local pids=$1 origin=$2 uuid info pid x y fs
  local ox=${origin%,*} oy=${origin#*,}
  for uuid in $(window_uuids); do
    info=$(busctl --user call org.kde.KWin /KWin org.kde.KWin getWindowInfo s "$uuid" 2>/dev/null) || continue
    pid=$(printf '%s\n' "$info" | field pid)
    x=$(printf '%s\n' "$info" | field x)
    y=$(printf '%s\n' "$info" | field y)
    fs=$(printf '%s\n' "$info" | field fullscreen)
    case " $pids " in
      *" $pid "*) ;;
      *) continue ;;
    esac
    [ "$fs" = true ] && num_eq "$x" "$ox" && num_eq "$y" "$oy" && return 0
  done
  return 1
}

cmd_check() {
  [ $# -eq 0 ] || usage
  local t
  for t in krfb-virtualmonitor gamescope kscreen-doctor busctl systemd-run bwrap; do
    command -v "$t" >/dev/null 2>&1 || die "$t is not on PATH."
  done
  busctl --user list 2>/dev/null | awk '$1 == "org.kde.KWin" { f = 1 } END { exit !f }' ||
    die "KWin is not on the session bus."
  exit 0
}

cmd_up() {
  [ $# -eq 2 ] || usage
  local W=$1 H=$2 WL pw saved SELF
  { valid_dim "$W" && valid_dim "$H"; } || die "Width and height must be whole numbers from 320 to 7680." 2
  state_dir
  WL=${WAYLAND_DISPLAY:-$(systemctl --user show-environment 2>/dev/null | sed -n 's/^WAYLAND_DISPLAY=//p')}
  [ -n "$WL" ] || die "WAYLAND_DISPLAY is unknown, so the virtual screen cannot start."
  case $0 in
    /*) SELF=$0 ;;
    *) SELF=$PWD/$0 ;;
  esac
  case $SELF in
    *[!A-Za-z0-9/._-]*) die "The script path $SELF contains characters this script does not allow." ;;
  esac
  local unit_arg="''"
  local -a extra=(-p TimeoutStopSec=30)
  if [ -n "${TSUMIGE_SUNSHINE_UNIT:-}" ]; then
    [[ $TSUMIGE_SUNSHINE_UNIT =~ ^[A-Za-z0-9@._:-]+$ ]] || die "TSUMIGE_SUNSHINE_UNIT is not a valid unit name." 2
    unit_arg=$TSUMIGE_SUNSHINE_UNIT
    extra+=(-p "BindsTo=$TSUMIGE_SUNSHINE_UNIT" -p "After=$TSUMIGE_SUNSHINE_UNIT")
  fi
  extra+=(-p "ExecStopPost=/bin/sh -c 'grep -qx yes \"\$0/stopping\" || { [ -z \"\$1\" ] || systemctl --user stop --no-block \"\$1\"; /bin/bash \"\$2\" close phone; }' $STATE $unit_arg $SELF")

  set_stopping yes
  systemctl --user stop "$STOP_TIMER" >/dev/null 2>&1
  systemctl --user stop "$UNIT" >/dev/null 2>&1
  saved=$(primary_name)
  [ "$saved" = "$VIRTUAL" ] && saved=

  pw=$(head -c 24 /dev/urandom | base64 | tr -d '/+=\n' | head -c 20)
  set_stopping no
  systemd-run --user --quiet --collect --unit=tsumige-screen ${extra[@]+"${extra[@]}"} \
    -E WAYLAND_DISPLAY="$WL" -E QT_QPA_PLATFORM=wayland \
    bwrap --dev-bind / / --unshare-net --die-with-parent krfb-virtualmonitor \
    --resolution "${W}x${H}" --name tsumige --password "$pw" --port 5999 >/dev/null 2>&1 ||
    fail_up "The virtual screen service could not start."

  poll 50 0.1 virtual_ready "$W" "$H" || fail_up "The virtual screen did not appear at ${W}x${H}."
  if [ -n "$saved" ] && ! primary_is "$saved"; then
    kscreen-doctor "output.$saved.priority.1" "output.$VIRTUAL.priority.2" >/dev/null 2>&1
    poll 50 0.1 primary_is "$saved" || fail_up "The real monitor $saved could not be restored as primary."
  fi
  exit 0
}

cmd_down() {
  local now=0
  case ${1:-} in
    '') ;;
    --now) now=1 ;;
    *) usage ;;
  esac
  [ $# -le 1 ] || usage
  state_dir
  set_stopping yes
  systemctl --user stop "$STOP_TIMER" >/dev/null 2>&1
  if [ "$now" -eq 1 ]; then
    systemctl --user stop "$UNIT" >/dev/null 2>&1
    exit 0
  fi
  systemd-run --user --quiet --collect --on-active=3 --unit="$STOP_UNIT" \
    systemctl --user stop "$UNIT" >/dev/null 2>&1 ||
    { systemctl --user stop "$UNIT" >/dev/null 2>&1; die "The delayed stop could not be scheduled, so the screen was stopped now."; }
  exit 0
}

cmd_place() {
  [ $# -eq 1 ] || usage
  valid_tag "$1" || die "The tag must be 1 to 64 letters, digits or hyphens." 2
  state_dir
  local TAG=$1 origin pids i
  origin=$(virtual_origin)
  [ -n "$origin" ] || die "The virtual screen $VIRTUAL is not present."
  for ((i = 0; i < 60; i++)); do
    pids=$(gamescope_pids "$TAG" | tr '\n' ' ')
    if [ -n "$pids" ]; then
      move_windows "$pids"
      placed "$pids" "$origin" && exit 0
    fi
    sleep "$(tick 0.5)"
  done
  die "The game window for $TAG was not confirmed on $VIRTUAL."
}

pid_gone() {
  kill -0 "$1" 2>/dev/null || return 0
  [ "$(awk '{ print $3 }' "/proc/$1/stat" 2>/dev/null)" = Z ]
}

cmd_close() {
  [ $# -eq 1 ] || usage
  valid_tag "$1" || die "The tag must be 1 to 64 letters, digits or hyphens." 2
  state_dir
  local pids pid comm
  pids=$(gamescope_pids "$1" | tr '\n' ' ')
  for pid in $pids; do
    comm=$(cat "/proc/$pid/comm" 2>/dev/null)
    case $comm in
      gamescope*) ;;
      *) continue ;;
    esac
    kill -TERM "$pid" 2>/dev/null
    poll 100 0.1 pid_gone "$pid" || die "gamescope $pid did not exit after SIGTERM."
  done
  exit 0
}

cmd_finish() {
  [ $# -eq 1 ] || usage
  valid_tag "$1" || die "The tag must be 1 to 64 letters, digits or hyphens." 2
  local tag=$1 close_rc=0 down_rc=0
  ( cmd_close "$tag" ) || close_rc=$?
  ( cmd_down ) || down_rc=$?
  [ "$close_rc" -ne 0 ] && exit 1
  [ "$down_rc" -ne 0 ] && exit "$down_rc"
  exit 0
}

cmd=${1:-}
[ $# -gt 0 ] && shift
case $cmd in
  check) cmd_check "$@" ;;
  up) cmd_up "$@" ;;
  down) cmd_down "$@" ;;
  place) cmd_place "$@" ;;
  close) cmd_close "$@" ;;
  finish) cmd_finish "$@" ;;
  *) usage ;;
esac
