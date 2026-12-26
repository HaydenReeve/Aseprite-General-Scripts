# Sprite Animator

An Aseprite extension that turns one still sprite into tagged idle, walk, attack, hit, and fall frames. It uses only the sprite's own colours, and puts each body part on its own layer so that you can edit it.

![A pixel-art guard with a sword, first still, and then in five small panels that play an idle, a walk, a sword swing, a flinch, and a fall](../assets/readme/sprite-animator.gif)

For the guard above, **Find parts** got most of the parts right. The edges of the torso and the hand on the sword were repainted before **Animate**.

## Install

The extension needs Aseprite 1.3 or later. It has run only in Aseprite 1.3.18.7 on Linux, and never on Windows or macOS.

1. Clone the repository, or unpack its ZIP download.
2. This step needs Python. Open a terminal in the folder that you cloned or unpacked, and run `python "Sprite Animator/package.py"`. It writes `sprite-animator.aseprite-extension` into the `Sprite Animator` folder.
3. In Aseprite, open **Edit > Preferences > Extensions**, click **Add Extension**, and pick that file.
4. Restart Aseprite.

You can also install it without Python. Copy the `Sprite Animator` folder into Aseprite's `extensions` folder, then restart Aseprite. The `extensions` folder is beside the `scripts` folder, and the [main README](../README.md#install) says where that is. Delete the copy to remove it, because the **Uninstall** button works only for a packaged extension.

## Use

Work on a copy, or on a file that you have saved.

1. In your open sprite, click the layer that it's drawn on. If several sprites share a sheet, select one first, with any selection tool.
2. Open **Sprite > Sprite Animator > Open panel**.
3. Pick the weapon. Leave **Facing** and **Body** on `auto`. If the sprite wears a long robe or has four legs, set **Body** to **long robe** or **four-legged**.
4. Click **Find parts**. A coloured layer covers your sprite, with one colour for each part.
5. Where a colour is wrong, click the right part's name in the panel and paint over the spot. Paint outside your sprite does nothing.
6. If a white joint box is in the wrong place, such as at the elbow, drag it with the Slice tool (`Shift+C`). Click a part's name to go back to painting.
7. Set the number of frames for each action, and the speed. Set an action to 0 to skip it.
8. Click **Animate**. The new frames follow your own, with a tag for each action.
9. To play an action, click one of its frames in the timeline and press `Enter`.
10. Save as `.aseprite`, which keeps the layers and the tags.

If the result looks wrong, undo once, fix the colours, and click **Animate** again.

![The panel beside a sprite under its coloured parts layer, where the head is red, the torso is blue, the weapon is pink, and white boxes mark the joints](../assets/readme/sprite-animator-panel.png)

Check the weapon and the arm that holds it first, because they move the most. If the hilt has the arm's colour, the blade bends.

## What it changes

Your drawing's pixels stay as they are, and one undo takes back a whole step.

- The canvas grows when a swing needs room. Clear **Grow to fit the swing** to stop that.
- The new layers go in a group named `Animation`, right above your drawing. Your own layer is empty in the new frames.
- If your drawing is in a group, the `Animation` group goes above that whole group. A layer in front of your drawing in the same group then ends up behind the animation. Move that layer out of the group first.
- If your drawing is on one layer, the new layers copy its opacity. Below 100%, parts show through each other where they overlap.
- Your other visible layers, such as a background or a floor, repeat in every new frame. Hide a layer first to leave it out.
- An indexed palette contains the parts' colours until you click **Animate**. They stay in it, and the coloured layer is hidden instead of deleted, if you sort or change the palette or draw on your own layer with one of them.
- Your own tags keep their frames, and your own slices stay.
- Layers with names such as `Head`, `Body`, `Cape`, `Arms`, `Legs`, or `Sword` become those parts, when there are two or more. The name must have the whole word, so `Swordsman` isn't a sword.
- Half-transparent pixels become solid or clear in the new frames, which changes a soft glow slightly.
- Undo is gone once you close the file. To animate it again later, delete the new frames and the `Animation` group, click your own layer, and start from **Find parts**.

## Limits

The parts are a first guess, and you have to check them.

- **Expect to repaint.** On 15 sprites of people that played no part in building it, 9 needed a small repaint or none, and the other 6 needed a larger one. One reviewer judged that by eye.
- **Always pick the weapon yourself.** `auto` often guesses wrong.
- **Some poses confuse it.** A weapon held across the body or beside the head, a second weapon, and a wide cape often need repainting.
- **It doesn't support wings, riders, or snakes.**
- **It never turns the head or torso to a new angle.** A fall tips the whole figure over stiffly, and a four-legged sprite only rocks and steps.
- **A sprite can be up to 200 × 200 pixels**, on a canvas of up to 2048 × 2048. At that size, each step took about 15 seconds, and animating took about 1 GB of memory, in a test with the default frames. More frames take longer. Each other visible layer as large as the canvas added about 400 MB, so hide large layers first. If pixel art was saved enlarged, [Decompress to True-Scale](../README.md#decompress-to-true-scale) shrinks it.
- **Greyscale sprites need converting** to RGB or indexed colour first.
- **An indexed palette needs 12 free places** out of its 256 for the parts' colours. Convert a fuller one to RGB. Also convert a sprite that uses colour numbers past the end of its palette, or whose palette changes between frames.
- **Your drawing can't be in a group named `Animation`** at the top of the layer list, because the new frames use that name. Rename yours first.
- **A `Background` layer needs converting** with **Layer > Convert To > Layer** when your sprite is on it. Then erase what's behind the sprite.
- **Your drawing's layer needs its own name** within its group. If another layer there has the same name, rename one.

## Run it from a script

You can also run it from the command line, without opening Aseprite's window, or call it from your own scripts.

```lua
-- animate.lua
local result, problem = SpriteAnimator.animate(app.sprite, {
    weapon = "blade",
    actions = { idle = 4, attack = 8 },
})
if not result then
    error(problem)
end
app.sprite:saveAs("guard.aseprite")
```

```text
aseprite -b "guard.png" --script animate.lua
```

`SpriteAnimator.find` takes the same options, and stops after the parts so that you can repaint them.

| Option | What it does |
| --- | --- |
| `weapon` | `auto`, `blade`, `axe`, `spear`, `bow`, `staff`, or `unarmed` |
| `facing` | `auto`, `left`, or `right` |
| `body` | `auto`, `humanoid`, `robe`, or `beast` |
| `actions` | The number of frames for `idle`, `walk`, `attack`, `hit`, and `fall`. An action that you leave out is skipped. |
| `speed` | `1` is normal, and `2` is twice as fast. |
| `grow` | `false` keeps the canvas size. |

## Development

`main.lua` is the only file that calls Aseprite, and its first lines describe the others.

Link the files into Aseprite's `extensions` folder to run them from the clone. Restart Aseprite after each change. On Linux, Aseprite skips a linked folder, so make a real one and link the files in it. Run this from the repository root:

```bash
mkdir -p ~/.config/aseprite/extensions/sprite-animator
ln -s "$PWD/Sprite Animator/"* ~/.config/aseprite/extensions/sprite-animator/
```

On Windows, a link to the whole folder should work, but nobody has tried it:

```powershell
New-Item -ItemType SymbolicLink `
    -Path "$env:APPDATA\Aseprite\extensions\sprite-animator" `
    -Target "$PWD\Sprite Animator"
```

The repository's [tests](../tests/README.md) run the extension on the guard without Aseprite.
