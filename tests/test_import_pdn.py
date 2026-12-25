from pathlib import Path
from tempfile import TemporaryDirectory

from aseprite import FIXTURES, ScriptTestCase, read_image, run_script

SCRIPT = "Import PDN to Aseprite/Import PDN to Aseprite.lua"
PDN = FIXTURES / "pdn"


class ImportPdnToAseprite(ScriptTestCase):
    def assertImported(self, name, *settings):
        """The Paint.NET file opens as a saved .aseprite file that holds the expected layers, from the bottom up."""
        run = run_script(SCRIPT, file=(PDN / f"{name}.pdn").as_posix())

        self.assertSaved(run, (PDN / f"{name}.aseprite").as_posix())
        layers = run.saved[(PDN / f"{name}.aseprite").as_posix()].layers
        self.assertResult(
            list(settings),
            [(layer.name, layer.background, layer.visible, layer.opacity, layer.blend_mode) for layer in layers],
            "The layers have the wrong name, background setting, visibility, opacity, or blend mode.",
        )
        for layer in layers:
            self.assertSameImage(
                read_image(PDN / f"{name} {layer.name}.png"), layer.images[0], f"The layer {layer.name!r}"
            )
        self.assertResult("", run.printed, "The import warned about a file that it supports.")

    def test_a_drawing_from_paint_net_3_opens_with_its_layers_intact(self):
        self.assertImported(
            "oldPDN3510", ("Background", True, True, 255, "NORMAL"), ("Layer 2", False, True, 255, "NORMAL")
        )

    def test_a_drawing_from_paint_net_4_keeps_its_layer_opacity_and_blend_mode(self):
        self.assertImported(
            "Untitled3", ("Background", True, True, 255, "NORMAL"), ("Layer 2", False, True, 161, "ADDITION")
        )

    def test_a_hidden_layer_stays_hidden_and_a_blend_mode_that_aseprite_lacks_becomes_normal_with_a_warning(self):
        # Paint.NET stores a layer's visibility, background flag, and opacity together, and its blend mode 10 bytes later.
        # This turns the second layer of Untitled3.pdn from visible and Additive (2) to hidden and Reflect (5).
        shown, hidden = (
            bytes([visible, 0, 161, 1, 0xDA, *b"\xff\xff\xff\xdf\xff\xff\xff", mode])
            for visible, mode in ((1, 2), (0, 5))
        )
        original = (PDN / "Untitled3.pdn").read_bytes()
        self.assertEqual(1, original.count(shown), "Untitled3.pdn no longer holds the layer that this test changes.")

        with TemporaryDirectory() as folder:
            file = Path(folder, "Reflect.pdn")
            file.write_bytes(original.replace(shown, hidden))
            run = run_script(SCRIPT, file=file.as_posix())

        self.assertSaved(run, file.with_suffix(".aseprite").as_posix())
        _, layer = run.saved[file.with_suffix(".aseprite").as_posix()].layers
        self.assertResult(False, layer.visible, "The hidden layer became visible.")
        self.assertResult("NORMAL", layer.blend_mode, "The layer has the wrong blend mode.")
        self.assertResult(
            "Original PDN blend mode: Reflect", layer.data, "The layer's user data doesn't record the original."
        )
        warning = 'Layer "Layer 2" used unsupported PDN blend mode "Reflect". Imported as Normal.\n'
        self.assertResult(warning, run.printed, "The import gave the wrong warning.")
