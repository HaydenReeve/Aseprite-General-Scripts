# AGENTS

Before committing, run `python -m unittest discover -s tests` from the repository root.

It checks Tests 1 to 7 pixel for pixel without Aseprite. Judge Tests 8 to 12 by eye, for the reasons the [tests README](../tests/README.md#art-that-needs-a-person) gives.

## Test Fixtures

Treat the test art and expected outputs as read-only.

- `*.aseprite`: source files (read-only)
- `*Original*.png`: exported source PNGs for Python prototype (read-only)
- `Pass/*.png`: expected correct output (read-only)
- `Tests/compare_images.py`: pixel comparison utility (exit 0 = pass)
- `Tests/content_anchored.py`: Python reference implementation

## Checking Tests 8 to 12 in Aseprite

Run the script on a test's sprite, then compare its output with the expected image.

```powershell
$aseprite = "<path-to-aseprite>\aseprite.exe"
Start-Process -FilePath $aseprite -ArgumentList "-b `"Tests\Test N\file.aseprite`" --script `"Decompress to True-Scale.lua`"" -Wait -NoNewWindow
python Tests\compare_images.py "Tests\Test N\file Output.png" "Tests\Test N\Pass\expected.png"
```

## Architecture

Sampling paths in priority order:

1. **Content-anchored elastic grid**: detects opaque bbox, row transitions, derives compression ratio, anchors output grid using centre-based positioning. Majority-vote resampling with 30% opaque threshold.
2. **Elastic grid**: fallback when content-anchored fails. Transition-based boundaries with majority vote.
3. **Regularised DP walker**: used when profile pitch matches run-length pitch and frame is not bottom-anchored.
4. **Split point sampling**: last resort. Binary-split offset heuristic with repair pass.
