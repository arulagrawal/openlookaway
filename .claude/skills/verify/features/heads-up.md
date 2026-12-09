# Heads-up and countdown

## Sub-features
- Heads-up: a glass pill under the menu bar with only the countdown. It is light or dark to match the appearance. It appears once per cycle when the break is "Show a heads-up" away (default 1 minute; Never turns it off).
- "Play a sound" (default None) plays a chime as the pill appears: a bundled chime from app/Sounds, a macOS alert sound, or one of seven macOS alert tones (Bamboo..Pulse, from the private ToneLibrary framework, listed only when present), at its Volume row times the master Volume in General. A sound that no longer loads plays Glass instead. The bundled chimes are also offered in Breaks › Sound and in custom reminders.
- Hovering it buds round +1, +5, +15 snooze buttons off its end, away from the screen edge it is pinned to (none when no snoozes are left). They grow rightward for Top left and Top center, leftward for Top right.
- It stays for "Keep it visible for" (default 8 s, at least 3 s), longer while hovered. Moving the pointer off folds the buttons back and keeps the pill until its visible time ends; once that time has passed, moving off makes it leave. Tapping a button snoozes and the pill leaves as a droplet.
- Countdown: with "Show a countdown next to the cursor for the last 5 seconds" on (default), a "Starting break in 05".."01" pill follows the pointer, below and right of it. It replaces a heads-up still showing.

## How to get to it (user POV)
It appears on its own before a break. Settings, Pre-Break Alerts (the Menu Bar Pill card) sets position (Top left, Top center, Top right), lead time, visible time, the chime and its Volume, and the cursor countdown, and has Preview heads-up.

## Driving it with verify.sh
```
$S move 300 500 300 700 0.1                       # park the pointer away from the pill first
$S guest 'defaults write com.yoelgal.openlookaway.test headsUpVisible -int 5'
$S launch dark "Pre-Break Alerts" -showHeadsUp YES; $S shot headsup top     # pill only
$S move 300 700 864 88 0.4; sleep 0.8; $S shot headsup-hover top            # +1 +5 +15 beside it
$S move 864 88 300 700 0.3; sleep 2.5; $S shot headsup-left top             # gone (after 5 s visible time)
```
Fold: write `headsUpVisible -int 20` instead, then glide on and off the same way. The buttons fold and the pill stays.
`move x0 y0 x1 y1 seconds` glides the pointer in top-left screen points; `864 88` is the pill centre in the VM (1728-point-wide screen, default centre position). Run the whole block as one command line: the pill leaves 5 s after `launch`. A single jump does not count as hover; glide onto it. For the other edges, `$S guest 'defaults write com.yoelgal.openlookaway.test alertPosition -int 0'` (left) or `2` (right) before launch, and use `full` or an edge crop (e.g. `0,0,520,160` for left) instead of `top` (which only captures the centre 900 points; left also avoids notch overlays).
Chime: `$S guest 'defaults write com.yoelgal.openlookaway.test headsUpSound -string Kalimba'`, start `$S launch dark "Breaks" -showHeadsUp YES` in the background, and poll `$S guest 'lsof -p $(pgrep -x OLATest) | grep m4a'` right away. The open file and a `pmset -g assertions` audio-out entry for that pid prove it played. Short chimes finish before `launch` returns, so poll from the moment of launch.
Countdown: `$S launch dark "Breaks" -showFollower YES` then `$S shot follower full`. Expect the pill just below and right of the pointer.

## Gotchas
- `-showFollower` shows the full remaining time ("Starting break in 1197"), not the last 5 seconds. That number is expected for a debug flag.
- While a heads-up or countdown is up, nudges and custom reminders wait.
