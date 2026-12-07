---
name: verify
description: Drive and screenshot the OpenLookAway macOS menu bar app (Settings window, menu panel, heads-up pill, break screen, custom reminders, wellness nudges) in an isolated copy, in light and dark. Use to prove a UI or scheduler change works in the real app, not just that it compiles.
---

# Verify OpenLookAway

OpenLookAway is a menu bar app (SwiftUI, `LSUIElement`, no Dock icon, no main window). The Settings window and the floating panels are the UI. Prove a change by running the real app, looking at screenshots, and reading what the scheduler does. There are no unit tests, so `swift build` only proves it compiles.

All commands go through one helper: `.claude/skills/verify/scripts/verify.sh`. Run it from anywhere in the repo.

## Launch

```
S=.claude/skills/verify/scripts/verify.sh
$S build                                   # release build into dist/, about 20s
$S seed '<customReminders JSON>'           # optional: reminders to test with
$S launch <light|dark> "<Settings pane>" [-showReminders YES] [-showNudge posture|blink] [-showBreak YES] [-showHeadsUp YES] [-showFollower YES] [-openPanel YES] [-showOnboarding YES]
```

`launch` copies `dist/OpenLookAway.app` to `/tmp/openlookaway-verify/OLATest.app` under bundle ID `com.yoelgal.openlookaway.test`, with the executable renamed to `OLATest`, and starts it. Ready means `launch` printed a pid and the surface you asked for is on screen (it waits about 3 seconds).

Panes: `General`, `Screen Breaks`, `Smart Pause`, `Wellness Reminders`, `Alerts / Nudges`, `Sounds`, `Break Screen`, `About`.

Why a copy: the real app shares the bundle ID `com.yoelgal.openlookaway`, so a plain launch would write test settings into the user's real preferences, and the user's own running app would start firing your test reminders. `make install` runs `pkill -x OpenLookAway`, which is also why the copy has its own executable name. Never run the real `dist` app or touch process 'OpenLookAway'.

## Doctor

`$S doctor` prints the pid and says whether the running copy is the latest build. If it says STALE, run `build` then `launch` again. Run it first whenever a screenshot does not show your change.

## Drive

Drive with launch flags and the scheduler, not with clicks. Synthetic clicks go to whatever window is on top, which is usually the user's terminal, and a click on an inactive window may only activate it. The flags (handled in `App.swift`):

| Flag | Shows |
| --- | --- |
| `-showReminders YES` | each seeded custom reminder in turn, 4 seconds apart (a sticky one collapses to an orb when the next appears) |
| `-showHeadsUp YES` | the heads-up pill |
| `-showFollower YES` | the cursor countdown pill |
| `-showNudge posture` or `-showNudge blink` | that wellness nudge, on the reminder stage |
| `-showBreak YES` | the break screen (full screen; Esc twice, Skip Break, waiting out its length, or `$S cleanup` leaves it in Casual mode) |
| `-openPanel YES` | the menu panel, from a stand-in anchor at the top right |
| `-showOnboarding YES` | the first-launch window with the Screen Recording step, on top of Settings. Get Started or Not Now closes it and shows the welcome pill |

To prove the real scheduler path, seed a reminder with `"minutes":1`, launch, and screenshot at about 60 seconds. Blink and posture nudges work the same way: `defaults write com.yoelgal.openlookaway.test blinkMinutes -int 1`.

Reminders, nudges and the heads-up live on one click-through stage panel, so they need real pointer events. `.claude/skills/verify/scripts/parity/bin/click X Y` clicks and `.claude/skills/verify/scripts/parity/bin/move x0 y0 x1 y1 seconds` glides the pointer (hover needs a glide, not a jump), both in top-left screen points. They build on the first `.claude/skills/verify/scripts/parity/record.sh` run, or `swiftc -O .claude/skills/verify/scripts/parity/<tool>.swift -o .claude/skills/verify/scripts/parity/bin/<tool>`. A `full` shot is retina pixels, so halve its coordinates. For Settings controls, find the position with System Events (`osascript ... get position of UI element`) and screenshot first to confirm your window is on top.

## Evidence

`$S shot <name> [center|top|full|X,Y,W,H]` writes `/tmp/openlookaway-verify/evidence/<name>.png` and prints the path. Read the PNG to look at it. `center` is where reminders appear, `top` is the strip where a collapsed orb sits. Take both light and dark for any UI change.

Proof standards: show the surface appearing from the real trigger (a launch flag or the scheduler), not by calling views directly. Capture the state change too (a sticky reminder collapsing, a Done press removing it), not just a static frame. Confirm what existed before your change still works: open the menu panel, the break screen and the Settings panes you did not touch.

The `--snapshots <dir>` mode of the binary renders every pane offscreen to PNG. It is a crash check, not proof of how things look: its sidebar renders dim and the glass renders flat.

## Cleanup

`$S cleanup` stops only the copy it started, deletes its defaults domain and its app copy. Evidence stays in `/tmp/openlookaway-verify/evidence`. Run it after every drive, including failed ones.

## Gotchas

- Reminders, nudges and the heads-up are drawn with Metal (`Glass.swift`), not Liquid Glass. With Screen Recording allowed, the glass bevel refracts the screen inward with spectral dispersion and the arrival ripple bends a capture of the screen. Without `VERIFY_DIRECT=1` the copy has no grant, so the glass falls back to solid dark or light glass and the ripple is a faint lit crest in dark mode or a faint dark shade in light mode. Judge the look from a real screenshot, not from the code.
- Nudges last about 3 s, so shoot in the same command line as `launch`.
- The screenshot covers whatever is behind the panel, including the user's terminal and their own running app's heads-up card. That is expected. Do not close their windows.
- Screen Recording permission is needed for `screencapture`; if the PNG is only a wallpaper, grant it to the terminal.
- Features and how to prove each: `features/README.md`.
