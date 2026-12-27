#!/bin/bash
# run.sh <app>: measures each scenario.
APP="$1/Contents/MacOS/ProductivityTime"
HERE="$(cd "$(dirname "$0")" && pwd)"
swift "$HERE/mode.swift" set
xcrun swiftc -O "$HERE/usage.swift" -o /tmp/usage || exit 1
SECONDS_MEASURED=${SECONDS_MEASURED:-20}
system_profiler SPDisplaysDataType | grep -i -E "resolution|refresh|chipset|UI Looks" ; sysctl -n machdep.cpu.brand_string hw.ncpu
measure() {
  local name="$1"; shift
  rm -f ~/Library/Application\ Support/default.store*
  # In pairs, because AppKit takes a lone argument for a file to open, and then shows no window.
  local args=(); for a in "$@"; do args+=("-perf${#args[@]}" "$a"); done
  "$APP" -fixture --ui-test-fixture -ApplePersistenceIgnoreState YES "${args[@]}" >/tmp/app.log 2>&1 &
  local pid=$!
  sleep 12
  echo "== $name"
  sudo /tmp/usage "$SECONDS_MEASURED" $pid "$(pgrep -x WindowServer)" | sed '1s/^/app    /;2s/^/server /'
  case " $SHOTS " in *" $name "*) screencapture -x -t jpg /tmp/s.jpg; sips -Z 700 -s formatOptions 45 /tmp/s.jpg >/dev/null; echo "SHOT $name $(base64 -i /tmp/s.jpg | tr -d '\n')";; esac
  case " $STACKS " in *" $name "*) sample $pid 5 -mayDie -file /tmp/sample.txt >/dev/null 2>&1; echo "-- stacks $name"; awk '/Sort by top of stack/{p=1} /Binary Images/{p=0} p' /tmp/sample.txt | head -25; grep -E "ProductivityTime\)" /tmp/sample.txt | sed 's/^[ +!:|]*//' | sort -rn | head -30;; esac
  kill -0 $pid 2>/dev/null || { echo "APP DIED"; cat /tmp/app.log; }
  kill $pid; wait $pid 2>/dev/null
  return 0
}
sleep_before=14
measure closed paused-stopwatch=10900 perf-closed
measure reopened paused-stopwatch=10900 perf-reopened
measure uncovered paused-stopwatch=10900 perf-uncovered
