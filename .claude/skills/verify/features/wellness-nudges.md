# Wellness nudges (posture and blink)

## Sub-features
- Posture: an 80pt glass orb rises stretched with an up arrow, settles by about 1.6 s and leaves at 3.0 s. Setting `postureMinutes`, default 30 (Off, 15, 20, 30, 45, 60).
- Blink: an 80pt glass orb with a squeezed-eyes mascot that turns happy at 1.3 s and leaves at 2.7 s. Setting `blinkMinutes`, default 0 (off; options 10, 15, 20, 30).
- Both play on the same `Stage` as custom reminders, at the reminder spot, with a ripple on arrival. No buttons, no sound, never sticky.
- A new nudge or reminder makes the previous nudge leave, and a nudge folds an open sticky reminder into its orb.
- Waits, retrying every 1 s tick, while the heads-up, welcome pill or cursor countdown is showing. Not shown while on a break, manually paused, auto-paused, away or deferring for video playback.
- One item per tick, in the order blink, posture, custom reminder. Changing an interval restarts only that nudge's own clock.

## How to get to it (user POV)
Settings, Wellness Reminders: the Posture reminder and Blink reminder pickers, and the Preview posture and Preview blink buttons.

## Driving it with verify.sh
```
$S launch dark "Wellness Reminders" -showNudge posture; $S shot posture center
$S launch dark "Wellness Reminders" -showNudge blink;   $S shot blink center
```
Shoot in the same command line as `launch`. The nudge fires 1 s after start and starts leaving 2.7 s (blink) or 3.0 s (posture) later, finishing around 4.4 to 4.7 s after launch, and `launch` itself returns after about 3 s. Expect the orb with an arrow (posture) or the mascot face (blink).
Scheduler path: `$S guest 'defaults write com.yoelgal.openlookaway.test blinkMinutes -int 1'` before `launch` (without `-showNudge`). Shoot `center` once a second from about 59 s after launch; the blink lasts about 3 s.

## Gotchas
- `-showNudge` ignores anything other than `posture` or `blink`.
- The nudge settings are in Wellness Reminders, not Alerts / Nudges. That pane is for the heads-up.
- Preview buttons are skipped silently while a heads-up or countdown is up.
