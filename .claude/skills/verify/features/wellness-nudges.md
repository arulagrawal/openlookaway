# Wellness nudges (posture and blink)

## Sub-features
- Posture: an 80pt glass orb rises stretched with an up arrow, settles by about 1.6 s and leaves at 3.0 s. Setting `postureMinutes`, default 30 (Off, 15, 20, 30, 45, 60).
- Blink: an 80pt glass orb with a squeezed-eyes mascot that turns happy at 1.3 s and leaves at 2.7 s. Setting `blinkMinutes`, default 0 (off; options 10, 15, 20, 30).
- Both play on the same `Stage` as custom reminders, with a ripple on arrival. No buttons, no sound, never sticky.
- Each nudge rests at its own spot on a 3x3 grid, `postureSpot` and `blinkSpot` (`ScreenSpot` raw values 0 to 8, row by row from top left, default 4 = center, the custom reminder spot). Top row sits 52pt below the menu bar, bottom row is as low as keeps posture's stretched arrival on screen, side columns 120pt from the edges.
- A new nudge or reminder makes the previous nudge leave, and a nudge folds an open sticky reminder into its orb.
- Waits, retrying every 1 s tick, while the heads-up, welcome pill or cursor countdown is showing. Not shown while on a break, manually paused, auto-paused, away or deferring for video playback.
- One item per tick, in the order blink, posture, custom reminder. Changing an interval restarts only that nudge's own clock.

## How to get to it (user POV)
Settings, Wellness Reminders: two cards, Posture Reminder and Blink Reminder. Each has a play button by its title, a miniature screen looping the real glass nudge at the chosen spot (clicking it plays the nudge on screen), then Enabled, Show every and a Position grid. Turning Enabled off sets the minutes to 0 and remembers the interval in `postureLastMinutes` / `blinkLastMinutes`; turning it back on restores it.

## Driving it with verify.sh
```
$S launch dark "Wellness Reminders" -showNudge posture; $S shot posture center
$S launch dark "Wellness Reminders" -showNudge blink;   $S shot blink center
$S launch dark "Wellness Reminders" -showNudge posture -postureSpot 8; $S shot posture-corner full
```
Shoot in the same command line as `launch`. The nudge fires 1 s after start and starts leaving 2.7 s (blink) or 3.0 s (posture) later, finishing around 4.4 to 4.7 s after launch, and `launch` itself returns after about 3 s. Expect the orb with an arrow (posture) or the mascot face (blink).
Scheduler path: `$S guest 'defaults write com.yoelgal.openlookaway.test blinkMinutes -int 1'` before `launch` (without `-showNudge`). Shoot `center` once a second from about 59 s after launch; the blink lasts about 3 s.

## Gotchas
- `-showNudge` ignores anything other than `posture` or `blink`.
- The nudge settings are in Wellness Reminders, not Alerts / Nudges. That pane is for the heads-up.
- The play buttons and preview clicks are skipped silently while a heads-up or countdown is up.
- The miniature previews only animate while the Settings window is visible and the cards are scrolled into view.
- A preview loop lasts about 6 s, and one `shot` takes about 40 ms, so a back-to-back burst covers a quarter second and can miss the orb entirely. Space shots with `sleep 0.5` across a whole loop before concluding a preview is empty.
