from aseprite import ROOT, ScriptTestCase, read_aseprite, read_image, run_script

SCRIPT = "Compress Palette with Hue Shifting/Compress Palette with Hue Shifting.lua"
CASES = ROOT / "Compress Palette with Hue Shifting/Tests"
SOURCE = CASES / "Original/Sample Token 001.aseprite"
BUDGET = {"size_mode": "Total colours", "target_colours": 64}


class CompressPalette(ScriptTestCase):
    def test_an_animated_sprite_is_recoloured_to_the_committed_hue_shifted_frames(self):
        run = run_script(SCRIPT, read_aseprite(SOURCE), output="In place", **BUDGET)

        self.assertResult(10, len(run.open.frames), "The sprite has the wrong number of frames.")
        for n, frame in enumerate(run.open.frames, 1):
            self.assertSameImage(read_image(CASES / f"Sample Token {n:03}.png"), frame, f"Frame {n}")

    def test_the_new_palette_fits_the_colour_budget_and_holds_every_colour_in_the_new_layer(self):
        sprite = run_script(SCRIPT, read_aseprite(SOURCE), **BUDGET).open

        colours = {pixel[:3] for image in sprite.layers[-1].images for pixel in image.get_flattened_data() if pixel[3]}
        self.assertLessEqual(len(sprite.palette), 64, "The palette is over the budget of 64 colours.")
        self.assertResult([], sorted(colours - set(sprite.palette)), "The new layer has colours outside the palette.")

    def test_by_default_a_new_layer_holds_the_recoloured_frames_and_the_original_layers_keep_their_pixels(self):
        original = read_aseprite(SOURCE)

        *kept, added = run_script(SCRIPT, original, **BUDGET).open.layers

        self.assertResult("Compressed (Hue-Shifted)", added.name, "The top layer isn't the recoloured one.")
        self.assertResult(10, len(added.images), "The sprite has the wrong number of frames.")
        for n, frame in enumerate(added.images, 1):
            # The committed frames show "In place" output, which recolours each layer and then blends them. A new layer
            # blends first, so 10 pixels of translucent art differ in each of frames 4 and 7.
            if n not in (4, 7):
                self.assertSameImage(
                    read_image(CASES / f"Sample Token {n:03}.png"), frame, f"Frame {n} of the new layer"
                )
        self.assertResult(
            [layer.name for layer in original], [layer.name for layer in kept], "The original layers changed."
        )
        for before, after in zip(original, kept):
            for n, (expected, actual) in enumerate(zip(before.images, after.images), 1):
                self.assertSameImage(expected, actual, f"Frame {n} of the original layer {before.name!r}")
