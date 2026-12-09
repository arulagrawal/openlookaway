---
name: verify
description: Drive and screenshot the OpenLookAway macOS menu bar app (Settings window, menu panel, heads-up pill, break screen, custom reminders, wellness nudges) in an isolated copy inside a Tart macOS VM, in light and dark. Use to prove a UI or scheduler change works in the real app, not just that it compiles.
---

# Verify OpenLookAway

OpenLookAway is a menu bar app (SwiftUI, `LSUIElement`, no Dock icon, no main window). The Settings window and the floating panels are the UI. Prove a change by running the real app, looking at screenshots, and reading what the scheduler does. There are no unit tests, so `swift build` only proves it compiles.

All commands go through one helper: `.claude/skills/verify/scripts/verify.sh`. Run it from anywhere in the repo.

## VM

The app runs in a Tart macOS VM, never on the host desktop, so a verification run does not take over the user's screen, pointer or keyboard. `build` runs on the host. `launch`, `seed`, `doctor`, `cleanup` and `guest` run inside the VM over ssh. `shot`, `click`, `move`, `key` and `type` go through the VM's VNC server from the host. Any command boots the VM when it is not running.

```
$S vm up      # boot; the first run downloads the image (about 28 GB) and sets the VM up, later boots take about 20 s
$S vm down    # stop the VM; it keeps its state on disk
```

- The VM is `ola-verify`, cloned from `ghcr.io/cirruslabs/macos-golden-gate-vanilla:27.2` (macOS 27.2). Its screen is 1728 x 1117 points, a 16-inch MacBook Pro, at 2x. It has no notch, so its menu bar is shorter.
- The repo is shared read-only at `/Volumes/My Shared Files/repo`, and `/tmp/openlookaway-verify/evidence` is shared read-write, so evidence lands on the host.
- First setup grants Screen Recording to `sshd-keygen-wrapper` by driving System Settings over VNC, so `screencapture` and `VERIFY_DIRECT=1` launches over ssh can capture. If it prints "Screen Recording grant failed", run `$S shot setup full`, read it, and finish the grant with `click`, `type` and `key`.
- A running VM uses 4 CPUs and 8 GB of memory. Run `$S vm down` when you finish.
- Requires Tart: `brew install openai/tools/tart`.

## Launch

```
S=.claude/skills/verify/scripts/verify.sh
$S build                                   # release build into dist/, about 20s
$S seed '<customReminders JSON>'           # optional: reminders to test with
$S launch <light|dark> "<Settings pane>" [-showReminders YES] [-showNudge posture|blink] [-showBreak YES] [-showHeadsUp YES] [-showFollower YES] [-openPanel YES] [-showOnboarding YES]
```

`launch` copies `dist/OpenLookAway.app` to `/tmp/openlookaway-verify/OLATest.app` under bundle ID `com.yoelgal.openlookaway.test`, with the executable renamed to `OLATest`, and starts it. Ready means `launch` printed a pid and the surface you asked for is on screen (it waits about 3 seconds).

Panes: `General`, `Breaks`, `Pre-Break Alerts`, `Smart Pause`, `Reminders`, `About`. Breaks has tabs in the window toolbar; open one with `-breaksTab Schedule|Rules|Look|Text|Sound`. Old pane names still resolve (`Break Screen` opens Breaks › Look).

Why a copy: the real app shares the bundle ID `com.yoelgal.openlookaway`, so a plain launch would write test settings into the user's real preferences, and the user's own running app would start firing your test reminders. `make install` runs `pkill -x OpenLookAway`, which is also why the copy has its own executable name. Never run the real `dist` app or touch process 'OpenLookAway'.

## Doctor

`$S doctor` prints the pid and says whether the running copy is the latest build. If it says STALE, run `build` then `launch` again. Run it first whenever a screenshot does not show your change.

## Drive

Drive with launch flags and the scheduler first. They are deterministic. The flags (handled in `App.swift`):

| Flag | Shows |
| --- | --- |
| `-showReminders YES` | each seeded custom reminder in turn, 4 seconds apart (a sticky one collapses to an orb when the next appears) |
| `-showHeadsUp YES` | the heads-up pill |
| `-showFollower YES` | the cursor countdown pill |
| `-showNudge posture` or `-showNudge blink` | that wellness nudge, on the reminder stage |
| `-showBreak YES` | the break screen (full screen; Esc twice, Skip Break, waiting out its length, or `$S cleanup` leaves it in Casual mode) |
| `-openPanel YES` | the menu panel, from a stand-in anchor at the top right |
| `-showOnboarding YES` | the first-launch window with the Screen Recording step, on top of Settings. Get Started or Not Now closes it and shows the welcome pill |

To prove the real scheduler path, seed a reminder with `"minutes":1`, launch, and screenshot at about 60 seconds. Blink and posture nudges work the same way: `$S guest 'defaults write com.yoelgal.openlookaway.test blinkMinutes -int 1'`.

Pointer and keyboard input goes to the VM as real input events, so it is safe to use:

```
$S click X Y                      # top-left screen points
$S move x0 y0 x1 y1 seconds       # glide the pointer; hover needs a glide, not a jump
$S key escape                     # escape, return, space, tab, delete, left, up, right, down, one character, or a combo such as cmd+a
$S type 'some text'
$S guest '<shell command>'        # runs in the VM from the repo root, e.g. defaults write, lsof, record.sh
```

Reminders, nudges and the heads-up live on one click-through stage panel, so they need these real pointer events. A `full` shot is retina pixels, so halve its coordinates to get points. A click on an inactive window may only activate it, so click again if nothing changed. In the macOS password prompt, `delete` did nothing; cancel the prompt and type the password into a fresh one.

## Evidence

`$S shot <name> [center|top|full|X,Y,W,H]` captures the VM screen to `/tmp/openlookaway-verify/evidence/<name>.png` on the host and prints the path. `X,Y,W,H` is in points. Read the PNG to look at it. `center` is where reminders appear, `top` is the strip where a collapsed orb sits. Take both light and dark for any UI change.

Proof standards: show the surface appearing from the real trigger (a launch flag or the scheduler), not by calling views directly. Capture the state change too (a sticky reminder collapsing, a Done press removing it), not just a static frame. Confirm what existed before your change still works: open the menu panel, the break screen and the Settings panes you did not touch.

The `--snapshots <dir>` mode of the binary renders every pane offscreen to PNG. It is a crash check, not proof of how things look: its sidebar renders dim and the glass renders flat.

For rapid Metal shader and `GlassInk` iteration across dark, light, wallpaper, split-edge, and no-backdrop scenes without booting the VM, use the offscreen Metal harness in [glass-harness.md](glass-harness.md) (`.claude/skills/verify/scripts/glass-preview.sh`). Use the VM afterward to verify live animation, hover, and ScreenCaptureKit capture.

## Cleanup

`$S cleanup` stops only the copy it started, deletes its defaults domain and its app copy. Evidence stays in `/tmp/openlookaway-verify/evidence`. Run it after every drive, including failed ones.

## Gotchas

- Reminders, nudges and the heads-up are drawn with Metal (`Glass.swift`), not Liquid Glass. With Screen Recording allowed, the glass bevel refracts the screen inward with spectral dispersion and the arrival ripple bends a capture of the screen. Without `VERIFY_DIRECT=1` the copy has no grant, so the glass falls back to solid dark or light glass and the ripple is a faint lit crest in dark mode or a faint dark shade in light mode. Judge the look from a real screenshot, not from the code.
- Nudges last about 3 s, so shoot in the same command line as `launch`.
- The VM starts slower than the host. Timed shots, such as the collapsed orb after `-showReminders`, land about 2 s later than they would on the host, and later again on the first launch after a boot. When a timed shot misses, shoot a series a second apart instead of guessing a longer sleep.
- `-settingsPane` pins the pane through the argument domain, so clicking another sidebar item moves the highlight but keeps the pane. Launch with the pane you want.
- `record.sh` runs in the VM: `$S guest '.claude/skills/verify/scripts/parity/record.sh <name> <seconds> site/assets/wall-blue.jpg [flags]'`. The `.mov` lands in the evidence folder. `$S build` compiles its `backdrop` tool, because the VM has no Swift compiler.
- The app treats 5 minutes without input as Away and shows "Paused". Nothing touches the VM between drives, so `launch` taps Shift first to reset its idle time. A long `sleep` in a scheduler drive can still cross 5 minutes.
- Do not use `osascript` to talk to other apps in the VM. The Automation prompt has no one to answer it, so the call hangs.
- Features and how to prove each: `features/README.md`.
