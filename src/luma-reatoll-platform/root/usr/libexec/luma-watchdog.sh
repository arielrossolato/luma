#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# luma-watchdog: one read-only snapshot of the health of the running system,
# appended to /var/log/luma-watchdog.log every 25 s by luma-watchdog.timer.
#
# Why this exists: the silent-wedge hunt (laws/stability-remoteproc.md). The
# phone hard-freezes ~30-60 min after boot with the kernel alive (ping OK) and
# userspace dead. The journal is NOT a reliable witness on this phone (broken
# RTC, clock steps, entries vanish), so this file log is the primary witness.
#
# v3 (kit <= 0.6.18): per-tick snapshot (date+boot_id, loadavg, PSI, D-state
# processes, sshd/gdm/gnome-shell state+wchan, frozen cgroups, DSI DPMS state,
# explicit gap: line when the previous tick is 40 s..7 d old), bounded log
# (newest 20k lines above 10 MB), NO sync calls.
#
# v4 (kit 0.6.19), after wedge #6 was caught red-handed (2026-12-16): the
# wedge is a UFS write-path stall -- systemd-journal, auditd and luma-vitals
# all hung in D-state on ext4/jbd2 (ftruncate/fsync/fdatasync waiting on
# writeback) while the kernel kept printing to the serial console. So:
#   - a WITNESS marker goes to /dev/ttyGS0 FIRST, before any storage I/O:
#     the gadget serial path needs no disk, so during a storage stall the
#     markers keep flowing while the log append dies. Serial markers plus a
#     dead log = storage stall with userspace alive; both dead = full freeze.
#     The calimero-side luma-witness-watch alarms on marker age.
#   - every storage write is timeout-guarded: a stalled append can no longer
#     hang the tick and silence all later evidence (the timer chain survives).
#   - the cgroup scan uses one grep over the cgroup.freeze files instead of
#     one shell fork per cgroup; the tick-gap probe reads the log tail
#     instead of grepping the whole multi-MB file every 25 s.

LOG=/var/log/luma-watchdog.log
SNAP=/run/luma-watchdog.snap
GS=/dev/ttyGS0

# --- witness marker on the gadget serial console (NO storage I/O) ---
# timeout: an undrained ACM must never hang the tick; a failed write is
# itself diagnostic (gadget down or console stall) and lands in the snapshot.
mnow=$(date +%s)
mup=$(cut -d. -f1 /proc/uptime)
wmark="wmark: no-ttyGS0 (pre-gadget-bind)"
if [ -c "$GS" ]; then
  wmark="wmark: ok"
if ! timeout -k 1 3 sh -c "printf 'WITNESS $mnow $mup\n' > $GS" 2>/dev/null; then
    wmark="wmark: FAIL (write blocked)"
  fi
fi

# --- tick-gap detection (v3 semantics, v4 reads only the log tail) ---
gap=""
prev=$(tail -n 30 "$LOG" 2>/dev/null | grep -a '^--- luma-watchdog' | tail -1 | cut -d' ' -f3)
if [ -n "$prev" ]; then
  p=$(date -d "$prev" +%s 2>/dev/null)
  n=$(date +%s)
  if [ -n "$p" ] && [ -n "$n" ]; then
    age=$((n - p))
    if [ "$age" -gt 40 ] && [ "$age" -lt 604800 ]; then
      gap="gap: PREVIOUS TICK ${age}s AGO (timer starvation or hung tick)"
    fi
  fi
fi

# --- build the snapshot on tmpfs (all probes read-only) ---
{
echo "--- luma-watchdog $(date -Is) boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
[ -n "$gap" ] && echo "$gap"
echo "uptime: $(cut -d' ' -f1 /proc/uptime 2>/dev/null)s dpms: $(cat /sys/class/drm/card*-DSI-*/dpms 2>/dev/null | tr '\n' ' ')"
echo "loadavg: $(cat /proc/loadavg)"
echo "psi: $(grep -h full /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io 2>/dev/null | tr '\n' ' ')"
d="$(ps -eo pid,stat,comm | awk '$2 ~ /^D/ {print $1, $2, $3}' | tr '\n' ';')"
echo "dstate: ${d:-none}"
for p in sshd gdm gnome-shell; do
  pid="$(pgrep -x -o "$p")"
  if [ -n "$pid" ]; then
    echo "proc: $p pid=$pid state=$(awk '{print $3}' /proc/$pid/stat 2>/dev/null) wchan=$(cat /proc/$pid/wchan 2>/dev/null)"
  else
    echo "proc: $p MISSING"
  fi
done
frozen="$(find /sys/fs/cgroup -name cgroup.freeze -exec grep -l 1 {} + 2>/dev/null | head -5 | tr '\n' ';')"
echo "frozen: ${frozen:-none}"
echo "$wmark"
} > "$SNAP" 2>&1

# --- append, timeout-guarded: a UFS stall must not hang the timer chain ---
if ! timeout -k 2 10 cat "$SNAP" >> "$LOG" 2>/dev/null; then
  timeout -k 1 3 sh -c "printf 'WLOG-STALL $mup\n' > $GS" 2>/dev/null
fi

# --- bound the log: keep the newest 20k lines above 10 MB ---
sz=$(stat -c %s "$LOG" 2>/dev/null || echo 0)
if [ "$sz" -gt 10485760 ]; then
  if timeout -k 2 10 tail -n 20000 "$LOG" > "$LOG.tmp" 2>/dev/null; then
    mv "$LOG.tmp" "$LOG" 2>/dev/null
  else
    rm -f "$LOG.tmp" 2>/dev/null
  fi
fi
# v3: NO sync -- a blocking sync is what could silence the witness (wedge #3).
