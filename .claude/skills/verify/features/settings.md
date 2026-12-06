# Settings window

## Sub-features
Eight panes in a sidebar: General, then Focus & Wellbeing (Screen Breaks, Smart Pause, Wellness Reminders), Behavior & Feedback (Alerts / Nudges, Sounds, Break Screen), OpenLookAway (About).

General also has the Screen Recording row: "Allowed" with a check, or an "Allow…" button. Controls use native macOS grouped-form buttons, with brand pink accents for toggles, sliders and selections.

## How to get to it (user POV)
The gear at the top right of the menu panel, or Cmd+, while the panel is open.

## Driving it with verify.sh
For each pane: `$S launch dark "<pane>"` then `$S shot settings-<pane> 400,60,1000,800`; repeat with `light`. Expect the grouped form with no clipped or overlapping controls. `launch` passes `-settingsHeight 800`; adding `-settingsHeight 1100` after the pane overrides it for long panes.
Crash check: `/tmp/openlookaway-verify/OLATest.app/Contents/MacOS/OLATest --snapshots <dir>` exits 0 while a launched copy exists, and writes `settings-<pane>.png` for every pane at 780x600, plus break, follower, panel-now, panel-stats and menubar.

## Gotchas
The window opens where macOS remembers it, so check the crop. A `sandbox_extension_issue_file_to_process` line from `--snapshots` is harmless.
