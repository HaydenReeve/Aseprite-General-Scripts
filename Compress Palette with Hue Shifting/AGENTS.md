# AGENTS

These notes cover the palette compressor's status, layout, and checks.

## Status
Prototype v0.1, in active research.

`tests/test_compress.py`, in the repository root, checks the output against the committed `Tests/Sample Token *.png` frames. Judge a deliberate change to the look by eye on real sprites, then update those frames.

## Layout

The script is one Lua file. Its design and research sit beside it.

- `Compress Palette with Hue Shifting.lua`: single Lua entry point.
- `docs/design.md`: synthesised algorithm design.
- `research/`: four standalone research reports (OKLab, hue shifting, existing implementations, ramp detection). Treat as source of truth for algorithm decisions.
- `spikes/`: reserved for throwaway Python or Lua experiments. Empty in v0.1.

## Conventions

Follow these when you edit the script.

- Single `.lua` file at folder root; mirrors `Decompress to True-Scale`.
- `DEFAULT_CONFIG` table at the top; CLI params override via `parse_cli_params`.
- `COMMAND_TITLE` and `OUTPUT_LAYER_NAME` constants.
- `app.pixelColor` aliased as `pc`.
- `fail()` helper honouring `app.params.raise_errors` for CLI or batch runs.
- All sprite mutations inside `app.transaction(COMMAND_TITLE, function() ... end)`.
- OKLab matrices are Ottosson's reference values (see `research/01-oklab-color-science.md` §5).

## Manual testing
Check a change to the look by eye.

1. Open a representative RGB sprite (varied palette, ramps, transparency).
2. Run `File > Scripts > Compress Palette with Hue Shifting`.
3. Compare the new `Compressed (Hue-Shifted)` layer to the original.
4. Inspect the palette in `Window > Palette`. Ramps should be grouped by hue, dark-to-light.
5. Re-run with different `Strength`, `Ramps`, and `Stops per ramp` to verify behaviour.

CLI smoke test:

```powershell
aseprite -b ".\Tests\sample.aseprite" `
  --script-param raise_errors=true `
  --script ".\Compress Palette with Hue Shifting.lua"
```

## Known issues / follow-ups

These gaps remain open in v0.1.

- Indexed-mode support deferred (v0.1 rejects with a message).
- No animation-aware compression (all frames share one palette).
- Performance not yet measured on large sprites; `image:pixels()` iteration may need replacement with `image.bytes` for big sources.
- No preview mode; rely on `New layer` output for non-destructive evaluation.
- `Total colours` budget solver may undershoot target slightly when the per-ramp stop count is clamped to the [2, 8] range.
