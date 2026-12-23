#!/usr/bin/env bash
# Safe live test: start a nested sway, lock it with zwaylocky -f inside, verify
# the ready-fd ordering, second-instance denial and capture a host screenshot.
# Never touches the real session's lock state. Uses --pam-service (default:
# swaylock, which exists on NixOS with programs.sway; set ZWAYLOCKY_PAM_SERVICE
# and ZWAYLOCKY_PAM_CONFDIR to override).
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

if [ -z "${WAYLAND_DISPLAY:-}" ]; then
    echo "nested_check: skipped (no WAYLAND_DISPLAY)"
    exit 0
fi
for tool in sway swaymsg grim; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "nested_check: skipped ($tool not found)"
        exit 0
    fi
done

zig build
bin="$root/zig-out/bin/zwaylocky"
out="$root/${ZWAYLOCKY_LIVE_DIR:-zig-out/live}"
rm -rf "$out"
mkdir -p "$out"
pam_service="${ZWAYLOCKY_PAM_SERVICE:-swaylock}"
pam_confdir="${ZWAYLOCKY_PAM_CONFDIR:-}"

cat > "$out/run_lock.sh" <<SCRIPT
#!/bin/sh
echo "\$WAYLAND_DISPLAY" > "$out/wl_display"
"$bin" -f --pam-service "$pam_service" ${pam_confdir:+--pam-confdir "$pam_confdir"} --ready-fd 3 --debug 3>"$out/ready.txt" 2>"$out/lock.log"
echo "parent_exit=\$?" > "$out/parent.txt"
SCRIPT
chmod +x "$out/run_lock.sh"
cat > "$out/config" <<CONFIG
output * bg #1e1e2e solid_color
exec $out/run_lock.sh
CONFIG

( sway -c "$out/config" > "$out/sway.log" 2>&1 & echo $! > "$out/sway.pid" )
sway_pid=$(cat "$out/sway.pid")
child_pid=""
cleanup() {
    if [ -n "$child_pid" ] && kill -0 "$child_pid" 2>/dev/null; then
        kill "$sway_pid" 2>/dev/null || true
        for _ in $(seq 1 30); do kill -0 "$child_pid" 2>/dev/null || break; sleep 0.1; done
        if kill -0 "$child_pid" 2>/dev/null; then kill "$child_pid" 2>/dev/null || true; fi
    fi
    kill "$sway_pid" 2>/dev/null || true
    wait "$sway_pid" 2>/dev/null || true
}
trap cleanup EXIT

for _ in $(seq 1 80); do
    if [ -s "$out/ready.txt" ] && [ -s "$out/parent.txt" ]; then break; fi
    if ! kill -0 "$sway_pid" 2>/dev/null; then break; fi
    sleep 0.1
done

if [ ! -s "$out/ready.txt" ]; then
    echo "nested_check: FAILED: ready-fd was not written"
    echo "--- lock.log ---"; cat "$out/lock.log" 2>/dev/null || true
    echo "--- sway.log ---"; tail -20 "$out/sway.log" 2>/dev/null || true
    exit 1
fi
ready_hex=$(od -An -tx1 "$out/ready.txt" | tr -d ' \n')
if [ "$ready_hex" != "0a" ]; then
    echo "nested_check: FAILED: ready-fd content was '$ready_hex' (expected 0a)"
    exit 1
fi
if ! grep -q 'parent_exit=0' "$out/parent.txt" 2>/dev/null; then
    echo "nested_check: FAILED: daemonize parent did not exit 0 after locked"
    cat "$out/parent.txt" 2>/dev/null || true
    cat "$out/lock.log" 2>/dev/null || true
    exit 1
fi
if ! grep -q 'session locked' "$out/lock.log"; then
    echo "nested_check: FAILED: log has no 'session locked'"
    cat "$out/lock.log" 2>/dev/null || true
    exit 1
fi
child_pid=$(pgrep -n -x zwaylocky || true)
if [ -z "$child_pid" ]; then
    echo "nested_check: FAILED: daemon child not running after locked"
    exit 1
fi
wl_display=$(cat "$out/wl_display")
echo "nested_check: locked (display $wl_display, child pid $child_pid)"

# Second instance against the already-locked nested compositor must be denied.
set +e
WAYLAND_DISPLAY="$wl_display" timeout 3 "$bin" --pam-service "$pam_service" ${pam_confdir:+--pam-confdir "$pam_confdir"} --debug >"$out/second.log" 2>&1
second_rc=$?
set -e
if [ "$second_rc" -eq 0 ] || [ "$second_rc" -eq 124 ]; then
    echo "nested_check: FAILED: second instance exit $second_rc (expected denial)"
    cat "$out/second.log"
    exit 1
fi
echo "nested_check: second instance denied (exit $second_rc)"

# Capture a real screenshot of the nested lock screen from the host session.
if [ -f "$out/wl_display" ]; then
    sleep 0.3
    if grim "$out/nested-lock.png" 2>/dev/null; then
        echo "nested_check: screenshot zig-out/live/nested-lock.png"
    else
        echo "nested_check: warning: host grim failed (no screenshot)"
    fi
fi

echo "nested_check: OK (inspect $out/nested-lock.png and $out/lock.log)"
