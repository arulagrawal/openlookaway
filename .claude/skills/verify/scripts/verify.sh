#!/bin/bash
# Drives an isolated copy of OpenLookAway inside a Tart macOS VM, so nothing appears on the host desktop.
# Usage: .claude/skills/verify/scripts/verify.sh <command> [args]
#   build                       build dist/OpenLookAway.app (release, universal) and the VNC and backdrop tools, on the host
#   vm <up|down>                boot the VM (cloning and setting it up on first use) or stop it; other commands boot it as needed
#   launch <light|dark> <pane> [app flags...]   start the isolated copy in the VM (kills only the previous isolated copy)
#   seed '<customReminders json>'              write test reminders into the isolated defaults domain
#   doctor                      is the isolated copy up, and is it the build you just made?
#   shot <name> [center|top|full|X,Y,W,H]       VM screenshot to the evidence dir (points for X,Y,W,H)
#   click X Y | move x0 y0 x1 y1 seconds | key <name|a+b> | type <text>   VM pointer and keyboard, top-left points
#   guest <shell command>       run a command in the VM from the repo root (defaults, lsof, record.sh, ...)
#   cleanup                     stop the isolated copy and wipe its defaults; evidence stays
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
WORK=/tmp/openlookaway-verify
APP=$WORK/OLATest.app
EXE=OLATest
DOMAIN=com.yoelgal.openlookaway.test
EVIDENCE=$WORK/evidence
TOOLS=$ROOT/.claude/skills/verify/scripts/parity
VM=ola-verify
IMAGE=ghcr.io/cirruslabs/macos-golden-gate-vanilla:27.2
GUEST_ROOT="/Volumes/My Shared Files/repo"
# The VM screen matches a 16-inch MacBook Pro in points, so coordinates in the feature docs hold. VNC works in pixels.
SCREEN_W=1728 SCREEN_H=1117 SCALE=2
mkdir -p "$WORK" "$EVIDENCE"
pids() { pgrep -f "$APP/Contents/MacOS/$EXE" || true; }

tools() {
  for t in vnc backdrop; do
    [ "$TOOLS/bin/$t" -nt "$TOOLS/$t.swift" ] || { mkdir -p "$TOOLS/bin"; swiftc -O "$TOOLS/$t.swift" -o "$TOOLS/bin/$t"; }
  done
}
vnc() { "$TOOLS/bin/vnc" "$(cat "$WORK/vnc-url")" "$@"; }
px() { for v in "$@"; do echo $((v * SCALE)); done; }
ssh_guest() {
  [ -x "$WORK/askpass" ] || { printf '#!/bin/sh\necho admin\n' > "$WORK/askpass"; chmod +x "$WORK/askpass"; }
  SSH_ASKPASS="$WORK/askpass" SSH_ASKPASS_REQUIRE=force ssh -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    admin@"$(tart ip "$VM")" "$@"
}
# The guest's evidence dir links to the shared one; relinking on every call survives the guest's /tmp cleanup.
guest() {
  vm_up
  ssh_guest "mkdir -p $WORK && ln -sfn '/Volumes/My Shared Files/evidence' $EVIDENCE && cd '$GUEST_ROOT' &&
    export VERIFY_GUEST=1 ${VERIFY_DIRECT:+VERIFY_DIRECT=1} ${VERIFY_BACKGROUND:+VERIFY_BACKGROUND=1} && $*"
}

# Converges the VM to: exists, running with our shares and a VNC server, logged in at full size, Screen Recording
# granted to ssh. Each step checks real state first, so rerunning it is cheap and safe.
vm_up() {
  tools
  # Fast path: the VNC server from our `tart run` answers at full size, so the VM is up and set up.
  [ -s "$WORK/vnc-url" ] && [ "$(vnc size 2>/dev/null)" = "$(px $SCREEN_W $SCREEN_H | xargs)" ] && return
  command -v tart >/dev/null || { echo "Tart is not installed: brew install openai/tools/tart" >&2; exit 1; }
  if ! tart get "$VM" >/dev/null 2>&1; then
    echo "creating VM $VM from $IMAGE (one-time download, about 28 GB)" >&2
    tart clone "$IMAGE" "$VM"
    tart set "$VM" --disk-size 80
  fi
  local running=; tart get "$VM" --format json | grep -q '"Running" : true' && running=1
  # The VNC URL is only printed by the `tart run` that started the VM, so a VM booted some other way is restarted.
  if [ -n "$running" ] && ! { [ -s "$WORK/vnc-url" ] && vnc size >/dev/null 2>&1; }; then
    tart stop "$VM" >/dev/null; running=
  fi
  if [ -z "$running" ]; then
    tart set "$VM" --display ${SCREEN_W}x${SCREEN_H}pt
    rm -f "$WORK/vnc-url"
    nohup tart run "$VM" --no-graphics --no-audio --vnc-experimental \
      --dir=repo:"$ROOT":ro --dir=evidence:"$EVIDENCE" > "$WORK/vm.log" 2>&1 &
    for _ in $(seq 60); do grep -o 'vnc://[^ ]*' "$WORK/vm.log" > "$WORK/vnc-url" && break; sleep 1; done
    [ -s "$WORK/vnc-url" ] || { cat "$WORK/vm.log" >&2; exit 1; }
    tart ip "$VM" --wait 120 >/dev/null
    for _ in $(seq 60); do ssh_guest true 2>/dev/null && break; sleep 2; done
  fi
  # The screen reports 1280x720 until the auto-login session is up.
  for _ in $(seq 60); do [ "$(vnc size)" = "$(px $SCREEN_W $SCREEN_H | xargs)" ] && break; sleep 1; done
  # A click that misses onto the wallpaper would otherwise slide every window off screen.
  ssh_guest "defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false"
  ssh_guest "screencapture -x /tmp/probe.png" 2>/dev/null || grant_screen_recording
}

# Adds sshd-keygen-wrapper to Screen & System Audio Recording through System Settings, so commands run over ssh
# (screencapture, VERIFY_DIRECT launches) can capture the screen. The positions are for this image at 1728x1117.
grant_screen_recording() {
  echo "granting Screen Recording to ssh in the VM (one-time)" >&2
  ssh_guest 'open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"'; sleep 4
  vnc click $(px 758 304); sleep 2                # + under Screen & System Audio Recording
  vnc type admin; vnc click $(px 864 560); sleep 2.5   # password, Modify Settings
  vnc type /; sleep 1.5; vnc type usr/libexec/sshd-keygen-wrapper; sleep 1
  vnc key return; sleep 1.5; vnc key return; sleep 2   # Go to the file, Open
  ssh_guest 'screencapture -x /tmp/probe.png; osascript -e "quit app \"System Settings\"" 2>/dev/null' || true; sleep 1.5
  vnc click $(px 864 527); sleep 1                # Allow on "com.apple.sshd-session is requesting to bypass the system private window picker"
  vnc click $(px 430 185)                         # close the Finder window the image boots with
  ssh_guest "screencapture -x /tmp/probe.png" ||
    echo "Screen Recording grant failed; VERIFY_DIRECT and record.sh will not capture. See SKILL.md, VM." >&2
}

cmd=${1:-}; shift || true
if [ -z "${VERIFY_GUEST:-}" ]; then
  case "$cmd" in
    launch|seed|doctor|cleanup)
      # The app treats 5 idle minutes as Away and pauses, and nothing touches the VM between drives. A Shift tap
      # resets the idle time without moving the pointer.
      [ "$cmd" = launch ] && vm_up && vnc key shift
      guest ".claude/skills/verify/scripts/verify.sh $cmd $(printf '%q ' "$@")"; exit ;;
  esac
fi
case "$cmd" in
  build)
    (cd "$ROOT" && scripts/build.sh >/dev/null 2>&1) && tools &&
      echo "built $(stat -f %Sm "$ROOT/dist/OpenLookAway.app/Contents/MacOS/OpenLookAway")" ;;
  vm)
    case "${1:-}" in
      up) vm_up; echo "VM $VM up, screen $(vnc size)" ;;
      down) tart stop "$VM"; rm -f "$WORK/vnc-url" ;;
      *) echo "usage: verify.sh vm <up|down>" >&2; exit 2 ;;
    esac ;;
  guest)
    guest "$*" ;;
  launch)
    appearance=${1:-light}; pane=${2:-Breaks}; shift $(( $# >= 2 ? 2 : $# ))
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
    # VERIFY_DIRECT=1 runs the executable from the ssh session, so it inherits ssh's Screen Recording grant
    # (the reminder ripple needs it). `open` would make the copy ask for its own.
    if [ -n "${VERIFY_DIRECT:-}" ]; then nohup "$APP/Contents/MacOS/$EXE" "${args[@]}" >"$WORK/app.log" 2>&1 &
    # VERIFY_BACKGROUND=1 leaves the frontmost app in front, as when a reminder fires over a fullscreen video.
    elif [ -n "${VERIFY_BACKGROUND:-}" ]; then open -g -n "$APP" --args "${args[@]}"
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
    vm_up
    name=$1; where=${2:-center}
    out=$EVIDENCE/$name.png
    case "$where" in
      full)   vnc shot "$out" ;;
      center) vnc shot "$out" $(px $((SCREEN_W/2-450)) $((SCREEN_H*32/100-220)) 900 440) ;;
      top)    vnc shot "$out" $(px $((SCREEN_W/2-450)) 0 900 160) ;;
      *)      vnc shot "$out" $(px ${where//,/ }) ;;
    esac
    echo "$out" ;;
  click) vm_up; vnc click $(px "$@") ;;
  move)  vm_up; vnc move $(px "${@:1:4}") "$5" ;;
  key)   vm_up; vnc key "$1" ;;
  type)  vm_up; vnc type "$1" ;;
  cleanup)
    for p in $(pids); do kill "$p"; done
    defaults delete $DOMAIN 2>/dev/null || true
    rm -rf "$APP"; echo "cleaned; evidence kept in $EVIDENCE" ;;
  *) sed -n '2,14p' "$0"; exit 2 ;;
esac
