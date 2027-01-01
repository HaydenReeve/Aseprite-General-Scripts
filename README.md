# Aseprite General Scripts

Lua scripts for Aseprite that snap upscaled pixel art back to its true grid, rebuild its palette as hue-shifted ramps, import Paint.NET files, and export tokens for FoundryVTT. An extension also animates a still sprite.

![Illustration of a slime sprite snapped from an uneven upscale to true scale, recoloured with hue-shifted ramps, and exported with a white outline](assets/readme/hero.svg)

All but one of the scripts are single `.lua` files. Run these from the **File > Scripts** menu in Aseprite, or headless with `aseprite -b`. [Sprite Animator](#sprite-animator) is an extension with its own panel.

The scripts serve a workflow that turns pixel art into tokens for tabletop campaigns in FoundryVTT, and they work on any pixel art.

## Install

You can install one script without the others. Sprite Animator [installs as an extension](Sprite%20Animator/README.md#install) instead.

1. Clone the repository, or download the script's `.lua` file, then copy or symlink that file into Aseprite's scripts folder.
   - Windows: `%APPDATA%\Aseprite\scripts`
   - macOS: `~/Library/Application Support/Aseprite/scripts`
   - Linux: `~/.config/aseprite/scripts`
2. In Aseprite, run **File > Scripts > Rescan Scripts**, or restart Aseprite.
3. Run the script from **File > Scripts**.

The command-line examples below run from the repository root. Each `--script-param` sets one key, and the examples put every `--script-param` before `--script`.

## Decompress to True-Scale

Snaps pixel art drawn on an uneven grid back to one pixel per art pixel. Upload hosts that re-encode images, image generators, and nearest-neighbour upscales with an offset grid all leave art like this.

From the menu, set **Colours** and click **Snap**. **Colours** is how many colours the script reduces the art to before it searches for the grid, and it starts at the current frame's colour count. The script processes every frame, replaces the sprite's layers with one output layer, and crops the canvas to the detected size.

```text
aseprite -b "token.aseprite" --script-param kColors=16 --script "Decompress to True-Scale/Decompress to True-Scale.lua"
```

| Key | What it does |
| --- | --- |
| `kColors` | The same count as **Colours** in the menu. Headless runs default to `32`. |
| `mode` | `in_place` processes every frame and saves the result over the source file. Without it, the script processes the first frame only and saves `<name> Output.png` beside an `.aseprite` source. With any other source, such as a `.png` or `.ase` file, it writes that result over the source file. |
| `target` | With `mode=in_place`, resizes the canvas to a centred square this many pixels wide. |

The script's [README](Decompress%20to%20True-Scale/README.md) explains how it finds the grid.

## Compress Palette with Hue Shifting

Reduces an RGB sprite's palette to a few hue ramps that run from cool shadows to warm highlights, in the style of hand-built pixel-art palettes.

The script measures colour in OKLab, a colour space built so that equal distances look equally different. By default, it keeps rare, vivid colours such as eye glints as their own palette entries, and gives each ramp its own highlight. Indexed and greyscale sprites need converting to RGB first.

From the menu, choose the options and click **Apply**. The default output is a new layer. This keeps the pixels in the original layers. Either output replaces the sprite's palette, and one undo reverts the whole run.

The script saves nothing itself. The headless example therefore ends with `--save-as`.

```text
aseprite -b "sprite.aseprite" --script-param "size_mode=Total colours" --script-param target_colours=16 --script "Compress Palette with Hue Shifting/Compress Palette with Hue Shifting.lua" --save-as "sprite compressed.aseprite"
```

| Key | What it does |
| --- | --- |
| `mode` | `Hybrid` applies the shift that `strength` sets. `Stylise` sets `strength` to `1` and overrides the `strength` key. |
| `size_mode` | `Ramps x Stops` sets both counts directly. `Total colours` sets one palette budget and fits the ramps to it. |
| `target_colours` | The palette budget when `size_mode` is `Total colours`. |
| `ramps` | How many hue ramps to build. `0` picks a count from the art. |
| `stops` | Colours per ramp when `size_mode` is `Ramps x Stops`. `0` picks a count from the art. |
| `strength` | From `0`, which keeps the sprite's own hues and lightness range, to `1`, which applies the full warm-highlight, cool-shadow shift across a set lightness range. The menu shows it as a slider from 0 to 100. |
| `accent_detection` | `true` keeps rare, vivid colours as their own palette entries. |
| `max_accent_slots` | The most palette entries the accents can take. |
| `preserve_contrast` | `true` gives each ramp its own highlight, so neighbouring regions stay distinct. |
| `output` | `New layer` writes the result to a new layer. `In place` rewrites the visible, editable cels of top-level layers. |

The script's [README](Compress%20Palette%20with%20Hue%20Shifting/README.md) lists the tuning keys and the steps of the algorithm.

## Export For FoundryVTT

Exports a saved sprite as PNG files beside it, one per frame. A sprite with slices exports each slice that holds pixels, and a sprite without slices exports whole.

The export leaves out background layers. By default, it adds a one-pixel white outline and then scales each PNG up ten times with nearest-neighbour sampling. The outline stays inside each export's bounds, so a slice cropped close to its art can clip it.

The script names each file after the sprite and adds a three-digit number that counts up across frames and slices, such as `slime001.png`. A name that ends in a number keeps counting from that number.

```text
aseprite -b "token.aseprite" --script-param name=Goblin --script-param outline=8-way --script "Export For FoundryVTT/Export For FoundryVTT.lua"
```

The menu dialog asks for every key except `quiet`. Setting any key skips the dialog.

| Key | What it does |
| --- | --- |
| `name` | The base file name. Defaults to the sprite's file name. |
| `sliceNames` | `true` names each slice's files `<slice> Token <folder> 001.png`, where `<folder>` is the name of the sprite's folder. |
| `upscale` | `true` scales each PNG up ten times. Defaults to `true`. |
| `whiteOutline` | `true` adds the white outline. Defaults to `true`. |
| `outline` | `4-way` or `8-way` outline. Defaults to `4-way`. |
| `quiet` | `true` skips the completion alert. Defaults to `true` headless. |

## Import PDN to Aseprite

Opens a Paint.NET `.pdn` file as a new RGB sprite and saves it as an `.aseprite` file beside the source.

From the menu, choose the `.pdn` file, set the name, and click **Import**.

Bitmap layers keep their names, visibility, opacity, and blend mode. The script skips other layer types with a warning. A blend mode that Aseprite lacks becomes Normal, and the layer's user data records the original.

```text
aseprite -b --script-param file="art.pdn" --script "Import PDN to Aseprite/Import PDN to Aseprite.lua"
```

| Key | What it does |
| --- | --- |
| `file` | The `.pdn` file to import. Headless runs need it. |
| `name` | The sprite's name and the `.aseprite` file's name. Defaults to the `.pdn` file's name. |
| `save` | `true` writes the `.aseprite` file at once. Defaults to `true`. |

## Sprite Animator

Turns one still sprite into tagged idle, walk, attack, hit, and fall frames, in the sprite's own colours, with each body part on its own layer.

![A pixel-art guard with a sword, first still, and then in five small panels that play an idle, a walk, a sword swing, a flinch, and a fall](assets/readme/sprite-animator.gif)

From **Sprite > Sprite Animator > Open panel**, pick the weapon and click **Find parts**. The extension covers your sprite with one colour for each part. Paint over any part that it got wrong, then click **Animate**. Your drawing's pixels stay as they are.

The parts are a first guess. On 15 sprites of people that played no part in building it, 9 needed a small repaint or none, and the other 6 needed a larger one. One reviewer judged that by eye. Sprite Animator doesn't support wings, riders, snakes, or sprites over 200 × 200 pixels.

It has never run on Windows or macOS. Its [README](Sprite%20Animator/README.md) covers the install, each step, and the limits.

## Gists

These scripts also exist as GitHub Gists. The maintained versions are in this repository.

- [Decompress to True-Scale](https://gist.github.com/HaydenReeve/fb2aaa86d2701e4e5cb20767b3c80cb7)
- [Export For FoundryVTT](https://gist.github.com/HaydenReeve/bc42a9748dc73beaa14b708774acf5db)
- [Import PDN to Aseprite](https://gist.github.com/HaydenReeve/d1f75e4bb4aa9d38c1fc86c592976ae2)

## Tests

The tests run each script, unchanged, against a small stand-in for Aseprite's scripting API. They compare the result with images in this repository, and need Python 3.11 or later but not Aseprite.

Install the test packages once, then run the tests. Both commands run from the repository root.

```bash
python -m pip install -r tests/requirements.txt
python -m unittest discover -s tests
```

The [tests README](tests/README.md) lists what the tests leave out and the limits of the stand-in.

## Contributing

Each script lives in its own folder. Run the [tests](#tests) before you commit.

For Decompress to True-Scale, its [agent notes](Decompress%20to%20True-Scale/AGENTS.md) also cover the art that a person has to judge.

The repository's leak guard blocks commits and pushes that hold personal or machine-specific data. Set it up once in each clone, as the [hooks README](https://github.com/HaydenReeve/.github/blob/main/.githooks/README.md#setup) describes. The shared checks in [`HaydenReeve/.github`](https://github.com/HaydenReeve/.github) read every pull request, and a leak, a failing unit test, a new linter finding, or new text that breaks the prose rules blocks the merge.

## Credits

Two of the scripts reuse other people's work.

- Decompress to True-Scale builds on a Lua port of [SpriteFusion PixelSnapper](https://github.com/Hugo-Dz/spritefusion-pixel-snapper) by Hugo Duprez, under the MIT licence.
- Import PDN to Aseprite adapts its parser from pypdn by Addison Elliott and its decompression from lua-compress-deflatelua by David Manura, both under the MIT licence.

## Licence

This repository uses the GNU Affero General Public License, version 3 only (`AGPL-3.0-only`). See [LICENSE](LICENSE).

Code taken from the projects under Credits keeps its MIT notice. Passages that research notes quote from other projects keep their own terms.
