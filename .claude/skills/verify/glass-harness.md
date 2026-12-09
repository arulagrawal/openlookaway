# Render Metal glass offscreen without the live desktop or VM

Use the offscreen Metal harness to test changes to `Glass.swift` and `GlassInk` in under a second without booting the Tart VM or placing windows on the host desktop.

The harness compiles and executes the real Metal shader on the host GPU, generates mipmapped Display P3 backdrop and SwiftUI label textures, and composites the premultiplied glass output over four fixed backdrops. It tests visual rendering of static scenes. Run `.claude/skills/verify/scripts/verify.sh` in the VM before shipping to verify live springs, hover budding, click hit testing, and ScreenCaptureKit capture.

## Build the harness

Compile the binary once inside `/tmp/openlookaway-verify/glass-preview`. If you run inside a restricted sandbox, building stays sandboxed because `swiftc` writes its caches under `/tmp`.

```bash
.claude/skills/verify/scripts/glass-preview.sh build
```

## Render the live shader

Metal GPU access (`MTLCreateSystemDefaultDevice()`) requires running outside a GPU-restricted sandbox. When `--shader` is omitted, the harness extracts `GlassRenderer.shader` directly from `app/Sources/OpenLookAway/Glass/Glass.swift`.

```bash
/tmp/openlookaway-verify/glass-preview --repo . --out /tmp/openlookaway-verify/evidence/glass-light.png
```

Pass `--mode dark` to check dark-mode invariance and `--noback` to check the fallback used when Screen Recording permission is denied.

```bash
/tmp/openlookaway-verify/glass-preview --repo . --mode dark --out /tmp/openlookaway-verify/evidence/glass-dark.png
/tmp/openlookaway-verify/glass-preview --repo . --noback --out /tmp/openlookaway-verify/evidence/glass-noback.png
```

## Prototype a shader without editing live code

Write candidate shaders and ink overrides to an isolated directory under `/tmp` and pass them with `--shader` and `--ink`.

```bash
/tmp/openlookaway-verify/glass-preview \
	--repo . \
	--shader /tmp/glass-proto/glass.metal \
	--ink /tmp/glass-proto/ink.json \
	--title "Candidate A" \
	--out /tmp/glass-proto/preview.png
```

`ink.json` overrides the light-mode values of `GlassInk` in `app/Sources/OpenLookAway/UI/Style.swift`. Omit any field to keep the production default.

```json
{
	"colorR": 0.16,
	"colorG": 0.16,
	"colorB": 0.19,
	"colorA": 0.88,
	"shadowR": 1.0,
	"shadowG": 1.0,
	"shadowB": 1.0,
	"shadowA": 0.70,
	"shadowRadiusScale": 0.18,
	"shadowY": 0.0
}
```

## What each contact sheet covers

Each PNG is `1856 x 1586` pixels (2x Retina) and renders two scenes across four backdrops:

- Left column: heads-up pill (`17:43`, 52pt height) with three hovered snooze buds (`+1`, `+5`, `+15`, 10pt gap, shared melt group).
- Right column: medium custom reminder (`Drink water` with `drop.fill`, 64pt height) with its sticky check button.
- Row 1: dark browser and code editor UI (`#0d0d10` to `#262629`) with bright text and a green badge.
- Row 2: bright white document window (`#f0f0f5` to `#fcfcff`) with dark text and a blue badge.
- Row 3: `site/assets/wall-blue.jpg` (override with `--wallpaper <path>`).
- Row 4: vertical split edge with a dark window on the left, a pink divider, and a white window on the right.

## Fidelity and limits

- Color pipeline: matches `GlassRenderer` in `app/Sources/OpenLookAway/Glass/Glass.swift` (`bgra8Unorm` render target, Display P3 `CGColorSpace`, `rgba8Unorm` mipmapped backdrop and label textures, premultiplied source-over blending).
- Extra label bindings: `labelFragment` receives the backdrop texture at `texture(1)` and `backRect` at `buffer(5)`. Standard shaders that declare only `texture(0)` ignore those bindings. If a prototype reads `texture(1)` in `labelFragment`, you must add the matching two binding lines in `GlassRenderer.draw` when porting to `Glass.swift`.
- Run-to-run pixel variance: SwiftUI `ImageRenderer` text and JPEG antialiasing can vary by up to `3/255` on fewer than `0.2%` of pixels between identical runs. Treat `maxD <= 3` in automated `--mode dark` checks as invariant.
- Sandbox split: keep compilation (`glass-preview.sh build`) inside the sandbox and run only `/tmp/openlookaway-verify/glass-preview` unsandboxed when Metal requires host GPU access.
