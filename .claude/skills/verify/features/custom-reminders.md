# Custom reminders

## Sub-features
- Up to five reminders, each with title, icon, size, interval, sound or none, a sticky option, and a `spot` (`ScreenSpot` raw value 0 to 8, row by row from top left, default 4 = center). Lists saved before `spot` existed load with every reminder at center, and a missing `sound` stays silent.
- Every reminder and nudge plays on one full-screen click-through `Stage` panel, drawn with Metal (`Glass.swift`). It arrives as a droplet that floats up into a glass pill (dark glass and white labels in dark mode, light glass and near-black labels in light mode) while the screen ripples, and leaves by shrinking back into a droplet.
- Non-sticky: the pill (icon and title) at its spot for 5 seconds. Center is centred and about a third of the way down the screen. The other spots keep the whole pill, its droplet and its ripple on screen.
- Sticky: after 1.6 s a check button (Settings calls it Done) buds out of the pill's end. It stays until the check is pressed, folds into an orb under the menu bar when another reminder or nudge appears, and the orb re-opens on click. The orb sits under the menu bar, in the pill's own column.
- Refraction and ripple: with Screen Recording allowed, the pill bevel refracts the screen inward with spectral dispersion and the screen ripples as a reminder arrives. Onboarding asks for Screen Recording, and Settings, General shows its state. Without it the glass falls back to solid glass and the ripple is a faint lit crest in dark mode or a faint dark shade in light mode.
- From the scheduler it waits rather than dropping while the heads-up or countdown is showing, while another sticky reminder is up (sticky reminders only; non-sticky ones fire and fold the open sticky pill), or when a nudge took that tick.

## How to get to it (user POV)
Settings, Reminders, Custom Reminders. With no reminders, a dashed box offers Create a reminder. Otherwise New Reminder sits by the heading, and each reminder is a card: an icon tile (click it for the icon popover), the title (edit it in place), play and delete buttons, a miniature screen looping the real pill at its spot (clicking it shows the reminder on screen), then Show every, Size, Sound, Volume (greyed out when Sound is None), Stay until Done and Position.

## Driving it with verify.sh
```
S=.claude/skills/verify/scripts/verify.sh
$S build
$S seed '[{"id":"11111111-1111-1111-1111-111111111111","title":"Drink some water","symbol":"drop.fill","size":"medium","minutes":30,"sound":"Glass","sticky":true},{"id":"22222222-2222-2222-2222-222222222222","title":"Stretch your legs","symbol":"figure.walk","size":"small","minutes":45,"sticky":false}]'
$S launch dark "Reminders" -showReminders YES
$S shot sticky-center center     # right after launch: sticky pill (in the VM the check buds just after)
sleep 4
$S shot collapsed-top top        # ~7 s in: collapsed orb under the menu bar
$S shot nonsticky-center center  # ~7 s in: second non-sticky pill at centre
```
Scheduler path: seed with `"minutes":1`, launch without `-showReminders`, screenshot at 60 to 65 seconds.
Editor: `launch light "Reminders"` and screenshot `full`; the seeded rows are listed under Custom Reminders.

To see the ripple bend the screen, launch with `VERIFY_DIRECT=1` so the copy inherits the VM's ssh Screen Recording grant. Motion needs video, not stills: `$S guest '.claude/skills/verify/scripts/parity/record.sh <name> <seconds> site/assets/wall-blue.jpg -showReminders YES'` records the VM screen over a fixed wallpaper to the evidence folder. The LookAway 2.5 post's videos were the reference for every timing.

## Gotchas
- A `launch` without `VERIFY_DIRECT=1` has no Screen Recording grant, so the ripple is a faint crest (dark) or faint shade (light) and Settings, General offers "Allow…".
- Check button and orb take real clicks: `$S click X Y` (top-left screen points). The orb sits at `864 50` in the VM; the check of a centred medium pill is about `991 356`; find the check with a `full` shot (full-shot pixels / 2 = points).
- `cleanup` deletes the test domain, seeded reminders included. Run `cleanup` before `seed`, never after.
- A sticky reminder's preview presses its own check 2.6 s after the check appears, so the loop goes on and follows the reminder's own timing.
- `-showReminders` calls each reminder once and does not retry, so a second sticky reminder is dropped while the first is up as a pill or an orb.
- Both reminders due on the same tick fire one per tick. A non-sticky second collapses the first a second later; a sticky second waits until the first is done.
- The play button and preview clicks are skipped silently while a heads-up, countdown or sticky reminder is up.
