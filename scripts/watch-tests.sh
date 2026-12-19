#!/bin/bash
# Reports where the app is stuck when a test makes no progress, and ends it so that the other tests can run.
# The longest test takes about 9 minutes. UI tests print a line for each step, so only a frozen one is silent.
set -uo pipefail
log="$1"
quiet="${2:-300}"
while sleep 20; do
  [[ -s "$log" ]] || continue
  grep -q "Test Case.*started" "$log" || continue
  last="$(grep -E "Test Case|    t = " "$log" | tail -1)"
  if [[ "$last" == "${previous:-}" ]]; then
    waited=$((waited + 20))
  else
    previous="$last"
    waited=0
  fi
  (( waited >= quiet )) || continue
  echo "::warning::No test progress for $waited seconds after: $last"
  for pid in $(pgrep -x StreamOneTV); do
    sample "$pid" 3 -mayDie 2>/dev/null | sed -n '1,220p'
    kill -9 "$pid"
  done
  waited=0
done
