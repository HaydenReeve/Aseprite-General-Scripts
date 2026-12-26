# Sprite Animator

An Aseprite extension that turns one still sprite into tagged idle, walk, attack, hit, and fall frames. It uses only the sprite's own colours, and puts each body part on its own layer so that you can edit it.

![A pixel-art guard with a sword, first still, and then in five small panels that play an idle, a walk, a sword swing, a flinch, and a fall](../assets/readme/sprite-animator.gif)

For the guard above, **Find parts** got most of the parts right. The edges of the torso and the hand on the sword were repainted before **Animate**.

## Install

The extension needs Aseprite 1.3 or later. It has never run on Windows or macOS, only in Aseprite 1.3.18.7 on Linux.

1. Clone the repository, or unpack its ZIP download.
2. From the repository root, run `python "Sprite Animator/package.py"`. It writes `sprite-animator.aseprite-extension` in this folder.
3. In Aseprite, open **Edit > Preferences > Extensions**, click **Add Extension**, and pick that file.
4. Restart Aseprite.

You can also install it without Python. Copy this folder into Aseprite's `extensions` folder, which is beside its `scripts` folder, then restart Aseprite. Delete the copy to remove it, because the **Uninstall** button works only for a packaged extension.

## Use

Work on a copy, or on a file that you have saved.

1. In your open sprite, click the layer that it's drawn on. If several sprites share a sheet, select one first.
2. Open **Sprite > Sprite Animator > Open panel**.
3. Pick the weapon. Leave **Facing** and **Body** on `auto`, unless the sprite wears a long robe or has four legs.
4. Click **Find parts**. A coloured layer covers your sprite, with one colour for each part.
5. Where a colour is wrong, click the right part's name in the panel and paint over the spot. Paint outside your sprite does nothing.
6. If an arm bends in the wrong place, drag its white joint box with the Slice tool (`Shift+C`). Click a part's name to go back to painting.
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
- The new layers go in a group named `Animation`. Your own layer is empty in the new frames.
- Layers with names such as `Head`, `Body`, `Cape`, `Arms`, `Legs`, or `Sword` become those parts, when there are two or more.
- Half-transparent pixels become solid or clear in the new frames, which changes a soft glow slightly.
- Undo is gone once you close the file. To animate it again later, delete the new frames and the `Animation` group, click your own layer, and start from **Find parts**.

## Limits

The parts are a first guess, and you have to check them.

- **Expect to repaint.** On 15 sprites of people that it had never seen, 9 needed a small repaint or none. One reviewer judged that by eye.
- **Always pick the weapon yourself.** `auto` often guesses wrong.
- **Some poses confuse it.** A weapon held across the body or beside the head, a second weapon, and a wide cape often need repainting.
- **It doesn't support wings, riders, or snakes.**
- **It never redraws a turned head or torso.** A fall tips the whole figure over stiffly, and a four-legged sprite only rocks and steps.
- **Greyscale sprites need converting** to RGB or indexed colour first.

## Run it from a script

The extension also loads in a headless run, and other scripts can call it.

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
