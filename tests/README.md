# Tests

These tests run each script from start to finish, unchanged, and compare what a user would get with an expected result. The root [README](../README.md#tests) gives the commands.

- `aseprite.lua` stands in for the part of Aseprite's scripting API that the scripts call.
- `aseprite.py` opens a sprite in the stand-in, runs a script or an extension on it, and compares images pixel by pixel.
- Each `test_*.py` file covers one script.
- `fixtures/` has the inputs and expected images that the scripts' own `Tests` folders don't have.

## Art that needs a person

Decompress to True-Scale has twelve test folders, and these tests use the first seven.

For Tests 8 to 10, the script and the expected image disagree, and nobody has decided which is right. Tests 11 and 12 have no approved image.

| Folder | Why it's left out |
| --- | --- |
| Test 8 | The script gives a 64×64 image, and the `Pass` image is 130×130. |
| Test 9 | The script's figure comes out larger than the one in the `Pass` image. |
| Test 10 | The script gives a 64×64 image, and the sprite's `Step 5 - Pass!` layer is 66×66. |
| Test 11 | The script matches the sprite's `Decompressed` layer, but nothing marks that layer as approved. |
| Test 12 | It has no expected image. |

## Limits of the stand-in

A pass means that, in the cases these tests cover, the script's output still matches the expected result inside the stand-in. Run the script in Aseprite as well when a change touches any of these:

- **Menus and dialogs.** Every test runs headless, with script parameters. For Sprite Animator, the tests run the menu commands and never open the panel.
- **Slices.** No test exports a sliced sprite.
- **Sprites and layers.** The stand-in has no greyscale sprites or tilemaps, and an indexed sprite in it has one palette. It can make a layer group, but it can't open or save one. It adds frames only at the end, and a `Background` layer doesn't grow with the canvas.
- **Blend modes.** It draws only layers in Normal mode, and raises an error for any other.
- **Palette rebuilding.** Import PDN asks Aseprite to build a palette from the picture, and the stand-in ignores the request.
- **Outlining and scaling.** The stand-in imitates both of these Aseprite commands.
- **Files and undo.** It records what a script saves but doesn't write a file, so it can't show that Aseprite opens the result. It has no undo.
- **Selections.** When the canvas grows, Aseprite moves a selection with it, and the stand-in leaves the selection where it is.
- **Speed and memory.** No test measures either. Time a sprite of 200 × 200 pixels in Aseprite when you change the limit.

The images also miss some changes inside the scripts. A different `kSeed` in Decompress to True-Scale, a different `kmeans_seed` in Compress Palette, or an `integerSamplerMinPitch` of 30 changes none of them.

## What only a person can judge in Sprite Animator

The tests animate one guard with a sword, facing right. They don't show that a movement looks good, or that the extension finds the right parts of another sprite.

Run the extension in Aseprite on sprites with other weapons, a robe, four legs, and both directions when you change how it finds parts or draws poses.

## Fixtures

The tests compare each script's output with saved images.

- The Compress Palette tests compare with the frames in that script's `Tests` folder. Those frames record what the current version does. Replace them when you change the look on purpose. They show `In place` output, so the `New layer` test skips frames 4 and 7, where 10 translucent pixels blend differently.
- `fixtures/animator/guard.png` is a sprite drawn for these tests and for the pictures in the READMEs.
- `fixtures/export/token.png` is what Decompress to True-Scale gives today for `Test 10/Original.png`, with a one-pixel transparent border added. The expected result is the 660×660 PNG in that folder. If a decision on Test 10 replaces that PNG, give the Export test a new pair of images.
- `fixtures/pdn/` contains two Paint.NET files from [pypdn](https://github.com/addisonElliott/pypdn) by Addison Elliott, under the [MIT licence](fixtures/pdn/LICENSE) beside them. Each PNG is one layer as pypdn 1.0.6 reads it.
