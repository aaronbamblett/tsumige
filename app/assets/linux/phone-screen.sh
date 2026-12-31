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

die() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

usage() {
  die "Usage: phone-screen.sh check | up W H | run W H -- CMD... | finish" 2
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

virtual_gone() {
  outputs | awk -v n="$VIRTUAL" '$1 == n && $2 == 1 { f = 1 } END { exit (f ? 1 : 0) }'
}

real_outputs() {
  outputs | awk -v n="$VIRTUAL" '$1 != n && $2 == 1 && $3 ~ /^[1-9][0-9]*$/ { print $1, $3 }'
}

virtual_origin() {
  outputs | awk -v n="$VIRTUAL" '$1 == n && $2 == 1 { print $4; exit }'
}

valid_dim() {
  [[ $1 =~ ^(0|[1-9][0-9]{0,3})$ ]] && [ "$1" -ge 320 ] && [ "$1" -le 7680 ]
}

fail_up() {
  rm -f "$STATE/live"
  systemctl --user stop "$UNIT" 9>&- >/dev/null 2>&1
  die "$1"
}

wait_run_lock() {
  exec 9>"$STATE/run.lock" || die "Could not open the run lock $STATE/run.lock."
  local i=0 t
  t=$(tick 0.1)
  while ! flock -n 9 2>/dev/null; do
    [ "$i" -ge 250 ] && die "A phone game is still running, so the screen stays up." 125
    rm -f "$STATE/live"
    sleep "$t"
    i=$((i + 1))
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

window_seen() {
  local pids=$1 uuid info pid
  for uuid in $(window_uuids); do
    info=$(busctl --user call org.kde.KWin /KWin org.kde.KWin getWindowInfo s "$uuid" 2>/dev/null) || continue
    pid=$(printf '%s\n' "$info" | field pid)
    case " $pids " in
      *" $pid "*) return 0 ;;
    esac
  done
  return 1
}

load_place() {
  local pids=$1 name=$2 js=$3 list id
  local -a arr
  read -ra arr <<<"$pids"
  list=$(IFS=,; printf '%s' "${arr[*]}")
  cat > "$js" <<EOF
var pids = [$list];
var out = workspace.screens.filter(function (s) { return s.name === "$VIRTUAL"; })[0];
function tsumigePlace(w) {
  if (!out || pids.indexOf(w.pid) < 0) return;
  workspace.sendClientToScreen(w, out);
  w.fullScreen = true;
  workspace.activeWindow = w;
}
workspace.windowList().forEach(tsumigePlace);
workspace.windowAdded.connect(tsumigePlace);
EOF
  id=$(busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting loadScript ss "$js" "$name" 2>/dev/null | awk '{ print $2 }') || return 1
  [[ $id =~ ^[0-9]+$ ]] || return 1
  busctl --user call org.kde.KWin "/Scripting/Script$id" org.kde.kwin.Script run >/dev/null 2>&1 || {
    unload_place "$name"
    return 1
  }
}

unload_place() {
  busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s "$1" >/dev/null 2>&1 || true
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

restore_needed() {
  local saved_list=$1 want_virt=$2 cur n pr
  cur=$(outputs) || return 0
  while read -r n pr; do
    [ -n "${n:-}" ] || continue
    printf '%s\n' "$cur" | awk -v a="$n" -v b="$pr" '$1 == a && $2 == 1 { if ($3 == b) f = 1 } END { exit !f }' || return 0
  done <<<"$saved_list"
  printf '%s\n' "$cur" | awk -v n="$VIRTUAL" -v b="$want_virt" '$1 == n && $2 == 1 { if ($3 == b) f = 1 } END { exit !f }' || return 0
  return 1
}

pid_gone() {
  kill -0 "$1" 2>/dev/null || return 0
  [ "$(awk '{ print $3 }' "/proc/$1/stat" 2>/dev/null)" = Z ]
}

CLOSE_CODE=0

close_child() {
  kill -TERM "$1" 2>/dev/null || true
  if poll 50 0.2 pid_gone "$1"; then
    wait "$1" 2>/dev/null
    CLOSE_CODE=$?
  else
    kill -KILL "$1" 2>/dev/null || true
    poll 50 0.1 pid_gone "$1" || true
    wait "$1" 2>/dev/null
    CLOSE_CODE=$?
  fi
}

wayland_display() {
  local WL=${WAYLAND_DISPLAY:-$(systemctl --user show-environment 2>/dev/null | sed -n 's/^WAYLAND_DISPLAY=//p')}
  [ -n "$WL" ] || return 1
  export WAYLAND_DISPLAY="$WL"
}

cmd_check() {
  [ $# -eq 0 ] || usage
  local t
  for t in krfb-virtualmonitor gamescope kscreen-doctor busctl systemd-run bwrap flock; do
    command -v "$t" >/dev/null 2>&1 || die "$t is not on PATH."
  done
  busctl --user list 2>/dev/null | awk '$1 == "org.kde.KWin" { f = 1 } END { exit !f }' ||
    die "KWin is not on the session bus."
  exit 0
}

cmd_up() {
  [ $# -eq 2 ] || usage
  local W=$1 H=$2 pw saved_list saved_main want_virt max
  { valid_dim "$W" && valid_dim "$H"; } || die "Width and height must be whole numbers from 320 to 7680." 2
  state_dir
  wayland_display || die "WAYLAND_DISPLAY is unknown, so the virtual screen cannot start."
  local unit_arg="''"
  local -a extra=(-p TimeoutStopSec=30)
  if [ -n "${TSUMIGE_SUNSHINE_UNIT:-}" ]; then
    [[ $TSUMIGE_SUNSHINE_UNIT =~ ^[A-Za-z0-9@._:-]+$ ]] || die "TSUMIGE_SUNSHINE_UNIT is not a valid unit name." 2
    unit_arg=$TSUMIGE_SUNSHINE_UNIT
    extra+=(-p "BindsTo=$TSUMIGE_SUNSHINE_UNIT" -p "After=$TSUMIGE_SUNSHINE_UNIT")
  fi
  extra+=(-p "ExecStopPost=/bin/sh -c 'if [ -e \"\$\$0/live\" ]; then rm -f \"\$\$0/live\"; if [ -n \"\$\$1\" ]; then systemctl --user stop --no-block \"\$\$1\"; fi; fi' $STATE $unit_arg")
  extra+=(-p "ExecStop=/bin/sh -c 'if [ -z \"\$\$MAINPID\" ]; then exit 0; fi; if [ ! -e \"\$\$0/live\" ]; then exit 0; fi; rm -f \"\$\$0/live\"; flock -w 25 \"\$\$0/run.lock\" true 2>/dev/null || true; if [ -n \"\$\$1\" ]; then systemctl --user stop --no-block \"\$\$1\"; fi' $STATE $unit_arg")

  rm -f "$STATE/live"
  wait_run_lock
  systemctl --user stop "$STOP_TIMER" 9>&- >/dev/null 2>&1
  systemctl --user stop "$STOP_UNIT.service" 9>&- >/dev/null 2>&1
  systemctl --user stop "$UNIT" 9>&- >/dev/null 2>&1
  poll 50 0.1 virtual_gone 9>&- || true
  saved_list=$(real_outputs 9>&-)
  saved_main=$(printf '%s\n' "$saved_list" | awk 'NR == 1 { m = $2 + 0; n = $1 } $2 + 0 < m { m = $2 + 0; n = $1 } END { if (NR) print n }')
  max=$(printf '%s\n' "$saved_list" | awk '{ if ($2 + 0 > m) m = $2 + 0 } END { print m + 0 }')
  want_virt=$((max + 1))

  pw=$(head -c 24 /dev/urandom | base64 | tr -d '/+=\n' | head -c 20)
  systemd-run --user --quiet --collect --unit=tsumige-screen ${extra[@]+"${extra[@]}"} \
    -E WAYLAND_DISPLAY="$WAYLAND_DISPLAY" -E QT_QPA_PLATFORM=wayland \
    bwrap --dev-bind / / --unshare-net --die-with-parent krfb-virtualmonitor \
    --resolution "${W}x${H}" --name tsumige --password "$pw" --port 5999 9>&- >/dev/null 2>&1 ||
    fail_up "The virtual screen service could not start."

  poll 50 0.1 virtual_ready 9>&- "$W" "$H" || fail_up "The virtual screen did not appear at ${W}x${H}."
  if restore_needed "$saved_list" "$want_virt"; then
    local -a args=()
    local n pr
    while read -r n pr; do
      [ -n "${n:-}" ] || continue
      args+=("output.$n.priority.$pr")
    done <<<"$saved_list"
    args+=("output.$VIRTUAL.priority.$want_virt")
    kscreen-doctor "${args[@]}" 9>&- >/dev/null 2>&1
    if [ -n "$saved_main" ]; then
      poll 50 0.1 primary_is 9>&- "$saved_main" || fail_up "The real monitor $saved_main could not be restored as primary."
    fi
  fi
  pw=$(head -c 24 /dev/urandom | base64 | tr -d '/+=\n' | head -c 20)
  printf '%s\n' "$pw" > "$STATE/live.tmp.$$"
  mv "$STATE/live.tmp.$$" "$STATE/live"
  exec 9>&-
  exit 0
}

cmd_run() {
  [ $# -ge 3 ] || usage
  local W=$1 H=$2
  { valid_dim "$W" && valid_dim "$H"; } || die "Width and height must be whole numbers from 320 to 7680." 2
  shift 2
  [ "${1:-}" = "--" ] || usage
  shift
  [ $# -ge 1 ] || usage
  state_dir
  exec 9>"$STATE/run.lock" || die "Could not open the run lock $STATE/run.lock."
  flock -n 9 || die "A phone game is already running." 125
  wayland_display || die "WAYLAND_DISPLAY is unknown, so nothing was started." 125
  local want origin child sig t code cur
  want=
  read -r want <"$STATE/live" 2>/dev/null || want=
  [ -n "$want" ] || die "No phone session is live, so nothing was started." 125
  origin=$(virtual_origin)
  [[ $origin =~ ^-?[0-9]+,-?[0-9]+$ ]] || die "The virtual screen position ${origin:-unknown} is not valid, so nothing was started." 125
  sig=0
  trap 'sig=143' TERM
  trap 'sig=130' INT
  trap 'sig=129' HUP
  gamescope -W "$W" -H "$H" -f -- "$@" 9>&- &
  child=$!
  local place_name place_js place_loaded
  place_name="tsumige-place-$$-$RANDOM"
  place_js=$STATE/place.js
  place_loaded=0
  if load_place "$child" "$place_name" "$place_js" >/dev/null 2>&1; then
    place_loaded=1
  fi
  local i=0 placed_ok=0 seen=0 seen_ticks=0
  t=$(tick 0.2)
  while true; do
    sleep "$t"
    i=$((i + 1))
    if [ "$sig" -ne 0 ]; then
      close_child "$child"
      unload_place "$place_name"
      if [ "$placed_ok" -eq 0 ]; then
        exit 125
      fi
      exit "$sig"
    fi
    if ! kill -0 "$child" 2>/dev/null; then
      wait "$child"
      code=$?
      unload_place "$place_name"
      if [ "$placed_ok" -eq 0 ]; then
        exit 125
      fi
      if [ "$code" -eq 125 ]; then
        code=1
      fi
      exit "$code"
    fi
    cur=
    read -r cur <"$STATE/live" 2>/dev/null || cur=
    if [ "$cur" != "$want" ]; then
      close_child "$child"
      unload_place "$place_name"
      if [ "$placed_ok" -eq 0 ]; then
        exit 125
      fi
      if [ "$CLOSE_CODE" -eq 125 ]; then
        CLOSE_CODE=1
      fi
      exit "$CLOSE_CODE"
    fi
    if [ "$placed_ok" -eq 0 ]; then
      if [ "$seen" -eq 0 ] && window_seen "$child" 2>/dev/null; then
        seen=1
        seen_ticks=0
      fi
      if [ "$seen" -eq 1 ]; then
        seen_ticks=$((seen_ticks + 1))
      fi
      if [ "$place_loaded" -eq 0 ] && [ $((i % 3)) -eq 0 ]; then
        if load_place "$child" "$place_name" "$place_js" >/dev/null 2>&1; then
          place_loaded=1
        fi
      fi
      if [ $((i % 3)) -eq 0 ]; then
        if placed "$child" "$origin" 2>/dev/null; then
          placed_ok=1
        elif [ "$seen" -eq 1 ] && [ "$seen_ticks" -ge 25 ]; then
          printf '%s\n' "The game window was not confirmed on $VIRTUAL." >&2
          close_child "$child" >/dev/null 2>&1 || true
          unload_place "$place_name"
          exit 125
        fi
      fi
    fi
  done
}

cmd_finish() {
  [ $# -eq 0 ] || usage
  state_dir
  rm -f "$STATE/live"
  wait_run_lock
  rm -f "$STATE/live"
  systemctl --user stop "$STOP_TIMER" >/dev/null 2>&1
  systemd-run --user --quiet --collect --on-active=3 --unit="$STOP_UNIT" \
    systemctl --user stop "$UNIT" >/dev/null 2>&1 ||
    { systemctl --user stop "$UNIT" >/dev/null 2>&1; die "The delayed stop could not be scheduled, so the screen was stopped now."; }
  exit 0
}

cmd=${1:-}
[ $# -gt 0 ] && shift
case $cmd in
  check) cmd_check "$@" ;;
  up) cmd_up "$@" ;;
  run) cmd_run "$@" ;;
  finish) cmd_finish "$@" ;;
  *) usage ;;
esac
