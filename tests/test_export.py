from aseprite import FIXTURES, ROOT, Layer, ScriptTestCase, read_aseprite, read_image, run_script
from PIL import Image

SCRIPT = "Export For FoundryVTT/Export For FoundryVTT.lua"
SAMPLE = ROOT / "Compress Palette with Hue Shifting/Tests/Original"
PLAIN = {"upscale": "false", "whiteOutline": "false"}

COLOURS = {".": (0, 0, 0, 0), "R": (200, 30, 30, 255), "W": (255, 255, 255, 255)}


def drawing(*rows):
    image = Image.new("RGBA", (len(rows[0]), len(rows)))
    image.putdata([COLOURS[letter] for row in rows for letter in row])
    return image


class ExportForFoundryVTT(ScriptTestCase):
    def test_each_frame_becomes_a_numbered_png_beside_the_sprite(self):
        run = run_script(SCRIPT, read_aseprite(SAMPLE / "Sample Token 001.aseprite"), "art/Slime.aseprite", **PLAIN)

        self.assertSaved(run, *(f"art/Slime{n:03}.png" for n in range(1, 11)))
        for n, png in enumerate(run.saved.values(), 1):
            self.assertSameImage(read_image(SAMPLE / f"Sample Token {n:03}.png"), png.frames[0], f"Frame {n}")

    def test_a_name_that_ends_in_a_number_keeps_counting_from_it(self):
        dot = drawing("R")

        run = run_script(SCRIPT, [Layer("Art", [dot, dot, dot])], name="Goblin 09")

        self.assertSaved(run, "art/Goblin 09.png", "art/Goblin 10.png", "art/Goblin 11.png")

    def test_by_default_the_token_gains_a_white_outline_and_is_ten_times_larger(self):
        run = run_script(SCRIPT, [Layer("Art", [read_image(FIXTURES / "export/token.png")])])

        self.assertSaved(run, "art/Token001.png")
        expected = read_image(ROOT / "Decompress to True-Scale/Tests/Test 10/Farland Hampton Token V1 001.png")
        self.assertSameImage(expected, run.saved["art/Token001.png"].frames[0], "The token")

    def test_an_8_way_outline_also_fills_the_corners(self):
        run = run_script(
            SCRIPT, [Layer("Art", [drawing(".....", "..R..", "..R..", ".....")])], outline="8-way", upscale="false"
        )

        self.assertSaved(run, "art/Token001.png")
        expected = drawing(".WWW.", ".WRW.", ".WRW.", ".WWW.")
        self.assertSameImage(expected, run.saved["art/Token001.png"].frames[0], "The token")

    def test_the_background_layer_is_left_out(self):
        art = drawing("R.", ".R")

        run = run_script(
            SCRIPT, [Layer("Background", [drawing("WW", "WW")], background=True), Layer("Art", [art])], **PLAIN
        )

        self.assertSaved(run, "art/Token001.png")
        self.assertSameImage(art, run.saved["art/Token001.png"].frames[0], "The token")
