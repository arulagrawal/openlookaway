#!/bin/bash
# Drives an isolated copy of OpenLookAway. Usage: .claude/skills/verify/scripts/verify.sh <command> [args]
#   build                       build dist/OpenLookAway.app (release, universal)
#   launch <light|dark> <pane> [app flags...]   start the isolated copy (kills only the previous isolated copy)
#   seed '<customReminders json>'              write test reminders into the isolated defaults domain
#   doctor                      is the isolated copy up, and is it the build you just made?
#   shot <name> [center|top|full|X,Y,W,H]       screenshot to the evidence dir (points for X,Y,W,H)
#   cleanup                     stop the isolated copy and wipe its defaults; evidence stays
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
WORK=/tmp/openlookaway-verify
APP=$WORK/OLATest.app
EXE=OLATest
DOMAIN=com.yoelgal.openlookaway.test
EVIDENCE=$WORK/evidence
mkdir -p "$WORK" "$EVIDENCE"
pids() { pgrep -f "$APP/Contents/MacOS/$EXE" || true; }
cmd=${1:-}; shift || true
case "$cmd" in
  build)
    (cd "$ROOT" && scripts/build.sh >/dev/null 2>&1) && echo "built $(stat -f %Sm "$ROOT/dist/OpenLookAway.app/Contents/MacOS/OpenLookAway")" ;;
  launch)
    appearance=${1:-light}; pane=${2:-Sounds}; shift $(( $# >= 2 ? 2 : $# ))
    for p in $(pids); do kill "$p"; done; sleep 1
    rm -rf "$APP"; ditto "$ROOT/dist/OpenLookAway.app" "$APP"
    # A separate bundle ID keeps the test defaults away from the real app, and a separate executable name
    # keeps `make install` (pkill -x OpenLookAway) from killing the test copy.
    mv "$APP/Contents/MacOS/OpenLookAway" "$APP/Contents/MacOS/$EXE"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $DOMAIN" -c "Set :CFBundleExecutable $EXE" "$APP/Contents/Info.plist"
    codesign --force --sign - "$APP" >/dev/null 2>&1
    stat -f %m "$ROOT/dist/OpenLookAway.app/Contents/MacOS/OpenLookAway" > "$WORK/launched-from"
    defaults write $DOMAIN launched -bool true
    args=(-openSettings YES -settingsPane "$pane" -settingsHeight 800 -appearance "$appearance" "$@")
    # VERIFY_DIRECT=1 runs the executable from this shell, so it inherits the terminal's Screen Recording grant
    # (the reminder ripple needs it). `open` would make the copy ask for its own.
    if [ -n "${VERIFY_DIRECT:-}" ]; then nohup "$APP/Contents/MacOS/$EXE" "${args[@]}" >"$WORK/app.log" 2>&1 &
    else open -n "$APP" --args "${args[@]}"; fi
    for _ in $(seq 20); do [ -n "$(pids)" ] && break; sleep 0.5; done
    sleep 3; echo "pid $(pids)" ;;
  seed)
    defaults write $DOMAIN customReminders -string "$1" ;;
  doctor)
    p=$(pids | head -1)
    [ -n "$p" ] || { echo "NOT RUNNING"; exit 1; }
    built=$(stat -f %m "$ROOT/dist/OpenLookAway.app/Contents/MacOS/OpenLookAway")
    echo "running pid $p, domain $DOMAIN"
    # launch records the mtime of the dist binary it copied; a newer dist binary means a rebuild since.
    [ "$built" = "$(cat "$WORK/launched-from")" ] && echo "build: current" || { echo "build: STALE (run build, then launch)"; exit 1; } ;;
  shot)
    name=$1; where=${2:-center}
    out=$EVIDENCE/$name.png
    read -r W H < <(osascript -e 'tell application "Finder" to get bounds of window of desktop' | awk -F', ' '{print $3, $4}')
    case "$where" in
      full)   screencapture -x "$out" ;;
      center) screencapture -x -R$((W/2-450)),$((H*32/100-220)),900,440 "$out" ;;
      top)    screencapture -x -R$((W/2-450)),0,900,160 "$out" ;;
      *)      screencapture -x -R"$where" "$out" ;;
    esac
    echo "$out" ;;
  cleanup)
    for p in $(pids); do kill "$p"; done
    defaults delete $DOMAIN 2>/dev/null || true
    rm -rf "$APP"; echo "cleaned; evidence kept in $EVIDENCE" ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
