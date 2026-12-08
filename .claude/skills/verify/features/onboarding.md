# Onboarding

## Sub-features
- On first launch the app turns on start at login and opens a welcome window with the mascot and one step: Screen Recording.
- The step explains why the glass needs it. "Allow Screen Recording" shows the system prompt the first time, then opens the Privacy pane in System Settings.
- The window checks the permission every second. Once it is allowed, the step shows "Allowed" with a check, the Allow button and its caption go away, and "Not Now" becomes "Get Started".
- "Get Started" or "Not Now" closes the window and shows the "OpenLookAway is running in your menu bar" pill.

## How to get to it (user POV)
It opens once on first launch. Afterwards, Settings, General has the Screen Recording row.

## Driving it with verify.sh
```
$S launch light General -showOnboarding YES; $S shot onboarding 590,120,560,620          # not allowed
VERIFY_DIRECT=1 $S launch light General -showOnboarding YES; $S shot onboarding-ok 590,120,560,620   # allowed
$S click 864 570; sleep 1.5; $S shot welcome 600,40,530,120          # Get Started, then the pill
```
The window is centred, so the crop and the Get Started point assume the VM's 1728 x 1117-point screen.

## Gotchas
- Do not press "Allow Screen Recording" in a copy launched without `VERIFY_DIRECT=1`. It would add a real permission entry for the test bundle.
- `launch` always writes `launched=true`, so the real first launch (start at login, onboarding on its own) is not driven. Only `-showOnboarding` reaches the window.
- The flag opens the window 1.2 s after launch, after Settings, so it lands on top.
