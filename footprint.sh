#!/bin/bash
# Samples the running app. Usage: ./footprint.sh [minutes], default 5.
# CPU and IDLEW (idle wakeups) cover the 30 seconds before each line.
set -euo pipefail
pid=$(pgrep -x Unreads | head -1) || { echo "Unreads isn't running" >&2; exit 1; }
app=$(ps -o comm= -p "$pid")
echo "App size: $(du -sh "${app%/Contents/*}" | cut -f1)"
echo "Running for $(ps -o etime= -p "$pid" | xargs), CPU time used $(ps -o time= -p "$pid" | xargs)"
samples=$(( ${1:-5} * 2 + 1 ))
echo "PID    %CPU  IDLEW  MEM  THREADS"
# top's first sample has no interval behind it, so skip it.
top -l "$samples" -s 30 -pid "$pid" -stats pid,cpu,idlew,mem,th |
  awk -v pid="$pid" '$1 == pid && n++ { print; fflush() }'
