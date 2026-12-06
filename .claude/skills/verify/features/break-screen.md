# Break screen

## Sub-features
- Full-screen overlay on every display: blurred live windows under a blurred wallpaper (or gradient or custom image), optional clock at the top, title, message, countdown (default 20 s; a long break every third is 5 minutes).
- Skip Break and Lock Screen glass buttons, "N snoozes left today", and the "Press Esc twice" hint.
- Break mode decides skipping: Casual skips any time, Balanced after 5 s, Hardcore hides Skip Break and the hint. Esc twice skips, or snoozes 5 minutes when the Esc action is set to snooze.
- Exercise breaks have no countdown and a Done button.

## How to get to it (user POV)
It starts when the work timer ends, or from Take a break now (menu panel) or Preview break screen (Settings, Break Screen).

## Driving it with verify.sh
`$S launch light "Break Screen" -showBreak YES`, then `$S shot break full`. Expect the title, a 00:19-ish timer, glass Skip Break and Lock Screen, "3 snoozes left today" and "Press Esc twice to skip". Repeat with `dark`. The break ends itself after its length. Hardcore: `defaults write com.yoelgal.openlookaway.test breakMode -int 2` before launch; expect only Lock Screen.

## Gotchas
- `$S cleanup` ends the break by killing the copy, not through the app, so it records nothing.
- The overlay covers the Settings window `launch` opens; that is the backdrop doing its job.
