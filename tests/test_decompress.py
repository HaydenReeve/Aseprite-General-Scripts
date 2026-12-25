from aseprite import ROOT, Layer, ScriptTestCase, read_image, run_script

SCRIPT = "Decompress to True-Scale/Decompress to True-Scale.lua"
CASES = ROOT / "Decompress to True-Scale/Tests"


class DecompressToTrueScale(ScriptTestCase):
    def test_upscaled_art_comes_back_as_the_approved_true_scale_image(self):
        for source, approved in [
            ("Test 1/Allison Token V1 001 Original.png", "Test 1/Pass/Allison Token V1 Correct 001.png"),
            ("Test 2/Colm Theron Token V3 Original 001.png", "Test 2/Pass/Colm Theron V1 Correct 001.png"),
            ("Test 3/Jardon Nash Token V1 Original 001.png", "Test 3/Pass/Jardon Nash Token V1 Correct 001.png"),
            ("Test 4/Squiggles Original 001.png", "Test 4/Pass/Squiggles Token V1 001 Pass001.png"),
            ("Test 5/Mudcrab - Alistar001 Original.png", "Test 5/Pass/Alistar Token V1 001 Pass001.png"),
            ("Test 6/Astantra Token V1 Original 001.png", "Test 6/Pass/Astantra Token V1 002.png"),
            ("Test 7/Targaen Forerunner Original 001.png", "Test 7/Pass/Targaen Forerunner.png"),
        ]:
            with self.subTest(source):
                expected = read_image(CASES / approved)
                if source.startswith("Test 3/"):
                    # Compression had already turned this cream pixel white in the source, as the script's README explains.
                    expected.putpixel((32, 31), (248, 248, 248, 255))

                run = run_script(SCRIPT, [Layer("Art", [read_image(CASES / source)])])

                self.assertSaved(run, "art/Token Output.png")
                self.assertSameImage(expected, run.saved["art/Token Output.png"].frames[0], "The true-scale image")

    def test_in_place_mode_snaps_every_frame_and_saves_over_the_sprite(self):
        frames = [read_image(CASES / f"Test 2/Colm Theron Token V3 Original 00{n}.png") for n in (1, 2)]

        run = run_script(SCRIPT, [Layer("Art", frames)], mode="in_place")

        self.assertSaved(run, "art/Token.aseprite")
        snapped = run.saved["art/Token.aseprite"].frames
        self.assertResult(2, len(snapped), "The sprite has the wrong number of frames.")
        for n, frame in enumerate(snapped, 1):
            self.assertSameImage(
                read_image(CASES / f"Test 2/Pass/Colm Theron V1 Correct 00{n}.png"), frame, f"Frame {n}"
            )
