#!/bin/bash
# runcapture.sh - run a graphical app, capture its window, kill it.
#
# Usage:  runcapture.sh <binary> [args...] <output_png>
#
# Env overrides:
#   CAPTURE_DELAY  seconds to wait after window appears before capture (default 3)
#   WINDOW_WAIT    seconds to wait for the window to appear (default 10)
#   APP_TITLE      window title substring to match (default: binary basename)
#
# Behaviour:
#   - Last argument is always the output PNG path; everything before it is
#     the binary and its arguments.
#   - Start the app in the background, stdout/stderr to <png>.log.
#   - Poll up to WINDOW_WAIT seconds for a window whose title contains APP_TITLE.
#     Fallback: match by class, then by PID, then capture the root window.
#   - If the app exits before a window appears (crash), report and exit non-zero.
#   - Sleep CAPTURE_DELAY seconds so the app can finish drawing.
#   - import -window <WID> <png>; on failure, fall back to import -window root.
#   - Terminate the app (TERM, then KILL after 2s) and reap it.
#
# Every wait is bounded so the script never hangs indefinitely.

set -u

# ── arg parsing: last arg = PNG, rest = binary + args ──
if [ $# -lt 2 ]; then
  echo "Usage: $0 <binary> [args...] <output_png>" >&2
  exit 2
fi
ARGS=("$@")
LAST=$((${#ARGS[@]} - 1))
PNG="${ARGS[$LAST]}"
unset 'ARGS[$LAST]'
if [ ${#ARGS[@]} -eq 0 ]; then
  echo "Usage: $0 <binary> [args...] <output_png>" >&2
  exit 2
fi
BIN="${ARGS[0]}"
BIN_ARGS=("${ARGS[@]:1}")

# ── config ──
CAPTURE_DELAY="${CAPTURE_DELAY:-3}"
WINDOW_WAIT="${WINDOW_WAIT:-10}"
APP_TITLE="${APP_TITLE:-$(basename "$BIN")}"
LOG="${PNG}.log"
IMPORT_ERR="/tmp/opencode/import_$$.err"

echo "[runcapture] bin=$BIN args=[${BIN_ARGS[*]:-}] png=$PNG title=[$APP_TITLE] delay=${CAPTURE_DELAY}s winwait=${WINDOW_WAIT}s"

# ── pre-flight: kill any leftover instance of the same binary name ──
binbase=$(basename "$BIN")
if pgrep -x "$binbase" >/dev/null 2>&1; then
  echo "[runcapture] leftover $binbase instance found; killing it"
  pkill -KILL -x "$binbase" 2>/dev/null
  sleep 0.3
fi

# ── start the app ──
"$BIN" "${BIN_ARGS[@]}" >"$LOG" 2>&1 &
APP_PID=$!
echo "[runcapture] started pid=$APP_PID (log: $LOG)"

# ── wait for window or early exit ──
WID=""
for i in $(seq 1 "$WINDOW_WAIT"); do
  if ! kill -0 "$APP_PID" 2>/dev/null; then
    echo "[runcapture] app exited before opening a window (crash?)"
    echo "[runcapture] ---- log ----"
    tail -20 "$LOG" 2>/dev/null | sed 's/^/  /'
    echo "[runcapture] ---- end log ----"
    exit 1
  fi
  # Strategy 1: match by window title substring
  WID=$(xdotool search --name "$APP_TITLE" 2>/dev/null | head -1)
  [ -n "$WID" ] && break
  # Strategy 2: match by class
  WID=$(xdotool search --class "$APP_TITLE" 2>/dev/null | head -1)
  [ -n "$WID" ] && break
  # Strategy 3: match by PID (the app's own windows)
  WID=$(xdotool search --pid "$APP_PID" 2>/dev/null | head -1)
  [ -n "$WID" ] && break
  # Strategy 4: the app may set a custom window title (e.g. "CEG Line AA Test").
  # Match any top-level window whose PID matches the app process tree.
  for child_pid in $(pgrep -P "$APP_PID" 2>/dev/null); do
    WID=$(xdotool search --pid "$child_pid" 2>/dev/null | head -1)
    [ -n "$WID" ] && break
  done
  [ -n "$WID" ] && break
  # Strategy 5: newest top-level window (last resort) -- only if the app
  # is still running, since we cannot otherwise prove ownership.  We grab
  # the highest window ID above 0x100000 that has a non-empty name
  # AND is not a known window-manager / desktop shell window.
  WID=$(xdotool search "" 2>/dev/null \
        | awk '$1 > 524288 { print $1 }' \
        | sort -n | tail -1)
  if [ -n "$WID" ]; then
    wname_check=$(xdotool getwindowname "$WID" 2>/dev/null)
    # Skip window-manager / desktop / panel windows
    case "$wname_check" in
      *Weston*|*WM*|*desktop*|*root*|*panel*|*bar*|*shell*) WID="" ;;
    esac
    [ -n "$wname_check" ] || WID=""
  fi
  [ -n "$WID" ] && break
  sleep 1
done

if [ -z "$WID" ]; then
  echo "[runcapture] no window found by title/class/pid after ${WINDOW_WAIT}s"
  echo "[runcapture] visible windows:"
  xdotool search "" 2>/dev/null | while read -r w; do
    n=$(xdotool getwindowname "$w" 2>/dev/null)
    echo "  $w : $n"
  done
  echo "[runcapture] falling back to root window capture"
  WID="root"
else
  wname=$(xdotool getwindowname "$WID" 2>/dev/null || echo "?")
  echo "[runcapture] window=$WID name=[$wname]"
fi

# ── let the app finish drawing ──
sleep "$CAPTURE_DELAY"

# ── capture ──
if ! import -window "$WID" "$PNG" 2>"$IMPORT_ERR"; then
  echo "[runcapture] import -window $WID failed: $(cat "$IMPORT_ERR" 2>/dev/null)"
  echo "[runcapture] trying import -window root"
  if ! import -window root "$PNG" 2>"$IMPORT_ERR"; then
    echo "[runcapture] root capture also failed: $(cat "$IMPORT_ERR" 2>/dev/null)"
    kill -KILL "$APP_PID" 2>/dev/null
    wait "$APP_PID" 2>/dev/null
    exit 1
  fi
  WID="root"
fi
echo "[runcapture] captured $WID -> $PNG"
identify "$PNG" 2>/dev/null | sed 's/^/  /' || echo "[runcapture] WARNING: identify failed"

# ── kill the app (TERM, then KILL) ──
kill -TERM "$APP_PID" 2>/dev/null
for i in 1 2 3 4 5; do
  kill -0 "$APP_PID" 2>/dev/null || break
  sleep 0.4
done
if kill -0 "$APP_PID" 2>/dev/null; then
  echo "[runcapture] TERM did not stop it; sending KILL"
  kill -KILL "$APP_PID" 2>/dev/null
fi
wait "$APP_PID" 2>/dev/null
echo "[runcapture] app stopped"

# ── final sanity: any leftover process with the same comm? ──
if pgrep -x "$binbase" >/dev/null 2>&1; then
  echo "[runcapture] WARNING: leftover $binbase process(es); force-killing"
  pkill -KILL -x "$binbase" 2>/dev/null
fi

rm -f "$IMPORT_ERR"
echo "[runcapture] done: $PNG"
exit 0
