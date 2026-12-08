# Menu panel

## Sub-features
- Now tab: countdown ring with "until your next break" ("On a break" during a break, dimmed "paused" when paused), Take a break now (brand pink Liquid Glass capsule), Pause (a menu: 30 minutes, 1 hour, 2 hours, Until I resume; becomes Resume when paused), Skip next.
- When auto-paused (other than Away): Resume anyway, plus Ignore <app> when an identified app is using the mic.
- Status line under the ring: "Paused until <time>" after a timed pause.
- Menu bar label beside the icon: minutes left ("20m"), minutes and seconds in the last minute ("0:45"), or "Paused" when paused or auto-paused. Settings, General, "Show countdown in the menu bar" off hides it.
- Stats tab: Screen Score gauge, Breaks and Screen time sections.
- The Now and Stats tabs use a neutral Liquid Glass sliding capsule, and action buttons use native Liquid Glass capsules (`GlassPill`).
- Gear at the top right (Cmd+,) opens Settings. Footer: Quit, and the version or "Update to <v>" when an update is available.

## How to get to it (user POV)
Click the menu bar icon.

## Driving it with verify.sh
`$S launch dark "Sounds" -openPanel YES` then `$S shot panel 1078,0,650,460` (top right of the VM's 1728-point-wide screen). Expect the Now tab with the ring, the pink Liquid Glass Take a break now capsule, and glass Pause and Skip next capsules. Repeat with `light`. The panel is up by the time `launch` returns. Pause: `$S click 1460 348` opens its menu, `$S click 1444 381` picks 30 minutes; expect Resume, the dimmed ring, "Paused until <time>" and "Paused" in the menu bar (`$S shot mb 1300,0,428,30`).

## Gotchas
The panel closes when focus moves away, so screenshot promptly. The real menu bar icon may be hidden by a menu bar manager, which is why the flag uses a stand-in anchor. Under `-openPanel` the gear does nothing because the debug anchor omits `closePanel` and `showSettings`. `launch` also opens Settings, so a Settings window sits beside the panel.
