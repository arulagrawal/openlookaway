# Custom reminders

## Sub-features
- Up to five reminders, each with title, icon, size, interval, sound or none, and a sticky option.
- Every reminder and nudge plays on one full-screen click-through `Stage` panel, drawn with Metal (`Glass.swift`). It arrives as a droplet that floats up into a glass pill (dark glass and white labels in dark mode, light glass and near-black labels in light mode) while the screen ripples, and leaves by shrinking back into a droplet.
- Non-sticky: the pill (icon and title), centred and about a third of the way down the screen, for 5 seconds.
- Sticky: after 1.6 s a check button (Settings calls it Done) buds out of the pill's end. It stays until the check is pressed, folds into an orb under the menu bar when another reminder or nudge appears, and the orb re-opens on click.
- Ripple and lens: with "Ripple the screen when reminders appear" on and Screen Recording allowed, the glass refracts a capture of the screen. Without the permission it is plain dark glass with a lit rim.
- From the scheduler it waits rather than dropping while the heads-up or countdown is showing, while another sticky one is up, or when a nudge took that tick.

## How to get to it (user POV)
Settings, Wellness Reminders, Custom Reminders, Create New. Expand a row to edit it. Preview shows it now.

## Driving it with verify.sh
```
S=.claude/skills/verify/scripts/verify.sh
$S build
$S seed '[{"id":"11111111-1111-1111-1111-111111111111","title":"Drink some water","symbol":"drop.fill","size":"medium","minutes":30,"sound":"Glass","sticky":true},{"id":"22222222-2222-2222-2222-222222222222","title":"Stretch your legs","symbol":"figure.walk","size":"small","minutes":45,"sticky":false}]'
$S launch dark "Wellness Reminders" -showReminders YES
$S shot sticky-center center     # 2 to 4 s: the sticky pill and check button
$S shot collapsed-top top        # after 5 s: orb at the top, non-sticky pill at centre
```
Scheduler path: seed with `"minutes":1`, launch without `-showReminders`, screenshot at 60 to 65 seconds.
Editor: `launch light "Wellness Reminders"` and screenshot `full`; the seeded rows are listed under Custom Reminders.

To see the ripple and lens, launch with `VERIFY_DIRECT=1` so the copy inherits the terminal's Screen Recording grant. Motion needs video, not stills: `scripts/parity/record.sh` records the screen over a fixed wallpaper (and `bin/click`, `bin/move` post real pointer events). The LookAway 2.5 post's videos were the reference for every timing.

## Gotchas
- A `launch` without `VERIFY_DIRECT=1` has no Screen Recording grant, so it shows the no-refraction look and the Settings row offers "Allow Screen Recording…".
- Check button and orb take real clicks even with the terminal in front: `scripts/parity/bin/click X Y` (top-left screen points). The orb sits at screen centre, menu bar height + about 26; find the check with a `full` shot (full-shot pixels / 2 = points).
- `-showReminders` calls each reminder once and does not retry, so a second sticky reminder is dropped while the first is up as a pill or an orb.
- Both reminders due on the same tick fire one per tick, so the second collapses the first a second later.
