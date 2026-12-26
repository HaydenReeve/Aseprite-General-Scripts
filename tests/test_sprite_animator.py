import struct
from itertools import combinations
from math import dist

from aseprite import FIXTURES, Extension, Layer, ScriptTestCase, read_image
from PIL import Image

GUARD = read_image(FIXTURES / "animator/guard.png")
HEAD_COLOUR, CAPE_COLOUR = (255, 80, 80, 255), (140, 60, 220, 255)
WEAPON_COLOUR, OUTLINE_COLOUR = (255, 0, 220, 255), (34, 28, 44, 255)


def on_canvas(art, sprite):
    """Places the art where the drawing is now, because the canvas grows when a swing needs room."""
    canvas = Image.new("RGBA", sprite.frames[0].size)
    left, top, *_ = sprite.frames[0].getbbox()
    canvas.paste(art.crop(art.getbbox()), (left, top))
    return canvas


def pixels(image):
    """The places of the pixels that show."""
    return {divmod(i, image.width)[::-1] for i, pixel in enumerate(image.get_flattened_data()) if pixel[3]}


def touches(one, other):
    return any((x + dx, y + dy) in other for x, y in one for dx in (-1, 0, 1) for dy in (-1, 0, 1))


def is_one_piece(places):
    left, edge = set(places), [next(iter(places))]
    while edge:
        x, y = edge.pop()
        near = {(x + dx, y + dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1)} & left
        left -= near
        edge += near
    return not left


def length(places):
    return max(dist(a, b) for a, b in combinations(places, 2))


def in_red(image):
    red = Image.new("RGBA", image.size, (200, 30, 30, 255))
    return Image.composite(red, Image.new("RGBA", image.size), image.getchannel("A"))


def make_indexed(aseprite):
    """Gives the guard's sprite a palette of a transparent index 0, 12 colours that it doesn't use, and its own colours.

    One unused colour is a clear copy of the outline's. Returns the palette's size.
    """
    api = aseprite.api
    spare = [(*OUTLINE_COLOUR[:3], 0), *((i, i, i, 255) for i in range(1, 12))]
    colours = [(0, 0, 0, 0), *spare, *sorted({pixel for pixel in GUARD.get_flattened_data() if pixel[3]})]
    palette = api.Palette(len(colours))
    for i, colour in enumerate(colours):
        palette.setColor(palette, i, api.Color(*colour))
    indexes = [colours.index(pixel) if pixel[3] else 0 for pixel in GUARD.get_flattened_data()]
    sprite = api.app.sprite
    sprite.colorMode, sprite.palettes = api.ColorMode.INDEXED, aseprite.lua.table(palette)
    sprite.layers[1].cels[1].image = api.hostImage(*GUARD.size, struct.pack(f"<{len(indexes)}I", *indexes))
    return len(colours)


def reverse_palette(aseprite):
    """Reverses the palette after index 0, and changes the pixels to match, as sorting it does."""
    api = aseprite.api
    sprite = api.app.sprite
    old = sprite.palettes[1]
    last = len(aseprite.sprite.palette) - 1
    palette = api.Palette(old)
    for i in range(1, last + 1):
        palette.setColor(palette, i, old.getColor(old, last + 1 - i))
    sprite.palettes = aseprite.lua.table(palette)
    for cel in sprite.cels.values():
        image = cel.image
        for y in range(image.height):
            for x in range(image.width):
                index = image.getPixel(image, x, y)
                image.drawPixel(image, x, y, index and last + 1 - index)


class SpriteAnimator(ScriptTestCase):
    def animate(self, art=GUARD, **options):
        aseprite = Extension("Sprite Animator", [Layer("Guard", [art])])
        frames = self.run_command(aseprite, "animate", **options).frames
        self.assertResult(len(aseprite.sprite.frames) - 1, frames, "It reports the wrong number of frames.")
        return aseprite.sprite

    def run_command(self, aseprite, command, weapon="blade", actions=None, **options):
        options = aseprite.lua.table(weapon=weapon, actions=actions and aseprite.lua.table(**actions), **options)
        returned = aseprite.api.SpriteAnimator[command](aseprite.api.app.sprite, options)
        result, problem = returned if isinstance(returned, tuple) else (returned, None)
        self.assertIsNone(problem)
        return result

    def test_the_drawing_keeps_its_pixels_and_the_animation_starts_from_it(self):
        sprite = self.animate()

        drawing = next(layer for layer in sprite.layers if layer.name == "Guard")
        guard = on_canvas(GUARD, sprite)
        self.assertSameImage(guard, drawing.images[0], "The drawing")
        self.assertSameImage(guard, sprite.frames[0], "The first frame of the file")
        for action in ("idle", "attack"):
            self.assertSameImage(guard, sprite.frames[sprite.tags[action][0] - 1], f"The first frame of {action}")
        for n, image in enumerate(drawing.images[1:], 2):
            self.assertIsNone(image.getbbox(), f"The drawing's own layer isn't empty in frame {n}.")

    def test_each_action_has_a_tag_with_the_chosen_number_of_frames_and_the_body_shows_in_all_of_them(self):
        sprite = self.animate(actions={"idle": 2, "walk": 0, "attack": 1, "hit": 5, "fall": 9})

        self.assertResult(
            {"idle": range(2, 4), "attack": range(4, 5), "hit": range(5, 10), "fall": range(10, 19)},
            sprite.tags,
            "The tags are wrong.",
        )
        body = next(layer for layer in sprite.layers if layer.name == "Animation/Torso").images
        still = len(pixels(body[1]))
        for n, image in enumerate(body[1:], 2):
            self.assertGreater(len(pixels(image)), still / 2, f"Most of the torso is missing in frame {n}.")

    def test_the_sword_stays_whole_and_in_the_hand_through_the_attack(self):
        sprite = self.animate(actions={"attack": 8})

        layers = {layer.name: layer.images for layer in sprite.layers}
        still = length(pixels(layers["Animation/Weapon"][1]))
        for n in sprite.tags["attack"]:
            sword, arm = pixels(layers["Animation/Weapon"][n - 1]), pixels(layers["Animation/Weapon arm"][n - 1])
            self.assertTrue(is_one_piece(sword), f"The sword is in pieces in frame {n}.")
            self.assertAlmostEqual(still, length(sword), delta=2.5, msg=f"The sword changes length in frame {n}.")
            self.assertTrue(touches(sword, arm), f"The sword leaves the hand in frame {n}.")

    def test_no_frame_has_a_colour_that_the_drawing_lacks(self):
        sprite = self.animate()

        allowed = {pixel for pixel in GUARD.get_flattened_data() if pixel[3]}
        for n, frame in enumerate(sprite.frames, 1):
            colours = {pixel for pixel in frame.get_flattened_data() if pixel[3]}
            self.assertResult([], sorted(colours - allowed), f"Frame {n} has new colours.")

    def test_the_swing_leaves_its_streak_once_and_never_before_it(self):
        for count in (8, 9, 11):
            with self.subTest(frames=count):
                sprite = self.animate(actions={"attack": count})
                streaks = next(layer for layer in sprite.layers if layer.name == "Animation/Swing and effects").images
                wide = [n for n, image in enumerate(streaks, 1) if len(pixels(image)) > 80]
                self.assertResult(1, len(wide), "The wide streak shows in the wrong number of frames.")
                self.assertIsNone(streaks[wide[0] - 2].getbbox(), "A streak shows before the swing.")

    def test_the_dropped_sword_gets_lower_in_each_frame_until_it_lies_on_the_ground(self):
        sprite = self.animate(actions={"fall": 6})

        sword = next(layer for layer in sprite.layers if layer.name == "Animation/Weapon").images
        ground = sprite.frames[1].getbbox()[3]
        bottoms = [sword[n - 1].getbbox()[3] for n in sprite.tags["fall"]][2:]
        self.assertResult([ground, ground], bottoms[2:], "The sword doesn't end on the ground.")
        self.assertLess(bottoms[0], bottoms[1], "The sword hangs in the air.")
        self.assertLess(bottoms[1], ground, "The sword snaps to the ground.")
        self.assertLess(ground - bottoms[1], (ground - bottoms[0]) * 0.75, "The sword hangs in the air.")

    def test_a_bow_attack_works_whatever_the_user_does_to_the_bow(self):
        def move_the_elbow_away(aseprite):
            for joint in aseprite.api.app.sprite.slices.values():
                if joint.name == "joint: weapon elbow":
                    joint.bounds = aseprite.api.Rectangle(70, 70, 3, 3)

        def leave_a_gap_in_the_bow(aseprite):
            parts = aseprite.api.app.layer
            cel, pink = parts.cel(parts, 1), aseprite.api.app.pixelColor.rgba(*WEAPON_COLOUR)
            cel.image.drawPixel(cel.image, 10, 0, pink)  # The top of the hat, far above the rest of the bow.

        for change in (move_the_elbow_away, leave_a_gap_in_the_bow):
            with self.subTest(change.__name__):
                aseprite = Extension("Sprite Animator", [Layer("Guard", [GUARD])])
                self.run_command(aseprite, "find", weapon="bow")
                change(aseprite)
                self.assertResult(5, self.run_command(aseprite, "animate", None, {"attack": 5}).frames, "It stopped.")

    def test_the_users_own_tags_and_slices_stay_as_they_are(self):
        aseprite = Extension("Sprite Animator", [Layer("Guard", [GUARD, GUARD, GUARD])])
        sprite = aseprite.api.app.sprite
        for name, first in (("all", 1), ("end", 3)):
            sprite.newTag(sprite, first, 3).name = name
        sprite.newSlice(sprite, aseprite.api.Rectangle(1, 1, 4, 4)).name = "joint: knee"

        self.run_command(aseprite, "animate", actions={"idle": 2})

        tags = {"all": range(1, 4), "end": range(3, 4), "idle": range(4, 6)}
        self.assertResult(tags, aseprite.sprite.tags, "The tags are wrong.")
        self.assertResult(["joint: knee"], [s.name for s in sprite.slices.values()], "The slices are wrong.")

    def test_the_other_visible_layers_repeat_in_the_new_frames(self):
        meadow = Image.new("RGBA", GUARD.size, (10, 200, 10, 255))
        floor, wall, notes = (Image.new("RGBA", GUARD.size) for _ in range(3))
        floor.paste((90, 60, 30, 255), (0, 46, 48, 48))
        wall.paste((99, 99, 99, 255), (0, 30, 48, 48))
        notes.paste((9, 9, 9, 255), (0, 0, 48, 48))
        layers = [
            Layer("Background", [meadow], background=True),
            Layer("Floor", [floor]),
            Layer("Guard", [GUARD]),
            Layer("Wall", [wall], opacity=128),
            Layer("Notes", [notes], visible=False),
        ]
        aseprite = Extension("Sprite Animator", layers)
        aseprite.api.app.layer = aseprite.api.app.sprite.layers[3]

        self.run_command(aseprite, "animate", actions={"idle": 1})

        still, idle = aseprite.sprite.frames
        self.assertSameImage(still, idle, "The first frame of idle")

    def test_an_indexed_drawing_keeps_its_look_whatever_the_user_does_to_the_palette(self):
        def change_nothing(aseprite):
            pass

        def draw_with_a_part_colour(aseprite):
            image, last = aseprite.api.app.sprite.layers[1].cels[1].image, len(aseprite.sprite.palette) - 1
            image.drawPixel(image, 20, 20, last)

        cases = [(change_nothing, 0), (reverse_palette, 12), (draw_with_a_part_colour, 12)]
        for change, colours_left in cases:
            with self.subTest(change.__name__):
                aseprite = Extension("Sprite Animator", [Layer("Guard", [GUARD])])
                size = make_indexed(aseprite)
                self.run_command(aseprite, "find")
                change(aseprite)
                aseprite.api.app.layer.isVisible = False
                before = aseprite.sprite.frames[0]

                self.run_command(aseprite, "animate", actions={"idle": 1}, grow=False)

                after, idle = aseprite.sprite.frames
                self.assertSameImage(before, after, "The drawing")
                self.assertSameImage(before, idle, "The first frame of idle")
                self.assertResult(
                    size + colours_left, len(aseprite.sprite.palette), "The palette has the wrong number of colours."
                )

    def test_a_translucent_drawing_stays_translucent(self):
        aseprite = Extension("Sprite Animator", [Layer("Guard", [GUARD], opacity=128)])
        self.run_command(aseprite, "animate", actions={"idle": 1}, grow=False)
        self.assertSameImage(*aseprite.sprite.frames, "The first frame of idle")

    def test_only_the_drawing_that_the_user_clicked_is_animated(self):
        neighbour = in_red(GUARD)
        cases = [
            ("its layer has the same name as one in another group", "Layer 1", "Layer 1"),
            ("names that only start with a weapon's name", "Swordsman", "Bowman"),
        ]
        for name, clicked, other in cases:
            with self.subTest(name):
                layers = [Layer(other, [neighbour]), Layer(clicked, [GUARD])]
                aseprite = Extension("Sprite Animator", layers)
                sprite = aseprite.api.app.sprite
                if clicked == other:
                    for group_name, layer in zip(("Red", "Guard"), list(sprite.layers.values())):
                        group = sprite.newGroup(sprite)
                        group.name, layer.parent = group_name, group

                self.run_command(aseprite, "animate", actions={"idle": 1})

                drawn = [layer.images[1] for layer in aseprite.sprite.layers if layer.name.startswith("Animation/")]
                self.assertGreater(len(drawn), 4, "It doesn't find the parts.")
                colours = {pixel for image in drawn for pixel in image.get_flattened_data() if pixel[3]}
                self.assertNotIn((200, 30, 30, 255), colours, "It animates the other drawing.")

    def test_a_selection_keeps_its_shape_and_its_place_on_the_sheet(self):
        grass = Image.new("RGBA", GUARD.size)
        grass.paste((0, 250, 0, 255), (0, 36, 48, 48))
        aseprite = Extension("Sprite Animator", [Layer("Sheet", [Image.alpha_composite(grass, GUARD)])])
        sprite = aseprite.api.app.sprite
        sprite.selection = aseprite.api.Selection()
        for x, y in pixels(GUARD):
            sprite.selection.add(sprite.selection, aseprite.api.Rectangle(x, y, 1, 1))

        # The first swing makes the canvas grow, and the second run starts from the grown canvas.
        for run in ("first", "second"):
            result = self.run_command(aseprite, "animate", actions={"idle": 1, "attack": 8})
            frame = aseprite.sprite.frames[result.first - 1]
            self.assertResult(len(pixels(GUARD)), len(pixels(frame)), f"The {run} run cuts the figure wrongly.")
            self.assertNotIn((0, 250, 0, 255), frame.get_flattened_data(), f"The {run} run takes the grass along.")

    def test_a_part_that_the_user_repaints_moves_as_the_new_part(self):
        aseprite = Extension("Sprite Animator", [Layer("Guard", [GUARD])])
        self.assertResult("", aseprite.click("SpriteAnimatorFind"), "Finding the parts failed.")
        parts = aseprite.api.app.layer
        found = aseprite.sprite.layers[-1].images[0]
        head = {place for place in pixels(found) if found.getpixel(place) == HEAD_COLOUR}
        self.assertTrue(head, "It finds no head.")

        cape = aseprite.api.app.pixelColor.rgba(*CAPE_COLOUR)
        cel = parts.cel(parts, 1)
        for x, y in head:
            cel.image.drawPixel(cel.image, x - cel.position.x, y - cel.position.y, cape)
        self.assertResult("", aseprite.click("SpriteAnimatorAnimate"), "Animating failed.")

        layers = {layer.name: layer.images for layer in aseprite.sprite.layers}
        self.assertNotIn("Animation/Head", layers)
        self.assertResult(len(head), len(pixels(layers["Animation/Cape"][1])), "The cape isn't what was painted.")

    def test_a_sprite_that_it_cannot_animate_gets_a_plain_message(self):
        def hide(aseprite):
            aseprite.api.app.layer.isVisible = False

        def turn_grey(aseprite):
            aseprite.api.app.sprite.colorMode = aseprite.api.ColorMode.GRAY

        def animate_first(aseprite):
            aseprite.click("SpriteAnimatorAnimate")
            aseprite.api.app.layer = aseprite.api.app.sprite.layers[2].layers[1]

        def fill_the_palette(aseprite):
            aseprite.api.app.sprite.colorMode = aseprite.api.ColorMode.INDEXED

        def use_a_transparent_colour_past_the_palette(aseprite):
            aseprite.api.app.sprite.transparentColor = make_indexed(aseprite) + 4

        def use_a_colour_past_the_palette(aseprite):
            size, image = make_indexed(aseprite), aseprite.api.app.sprite.layers[1].cels[1].image
            image.drawPixel(image, 20, 20, size + 4)

        def add_a_palette(aseprite):
            make_indexed(aseprite)
            aseprite.api.app.sprite.palettes[2] = aseprite.api.Palette(16)

        def name_a_group_animation(aseprite):
            sprite = aseprite.api.app.sprite
            group = sprite.newGroup(sprite)
            group.name, sprite.layers[1].parent = "Animation", group

        def widen_the_canvas(aseprite):
            aseprite.api.app.sprite.width = 90_000

        def use_the_background(aseprite):
            aseprite.api.app.layer.isBackground = True

        def add_a_twin(aseprite):
            sprite = aseprite.api.app.sprite
            twin = sprite.newLayer(sprite)
            twin.name = "Guard"
            sprite.newCel(sprite, twin, 1, sprite.layers[1].cels[1].image, aseprite.api.Point(0, 0))

        def leave(aseprite):
            pass

        past = (
            "The sprite uses colour numbers past the end of its palette. Change it to RGB first (Sprite > Color Mode)."
        )
        in_result = (
            'That layer is in the "Animation" group, which is for the finished frames. Click the layer you drew on. '
            "If this is it, rename the group."
        )
        empty, huge = Image.new("RGBA", (16, 16)), Image.new("RGBA", (201, 9), (9, 9, 9, 255))
        cases = [
            ("an empty layer", empty, leave, "That layer is empty on this frame."),
            ("a hidden layer", GUARD, hide, "That layer is hidden. Show it, then try again."),
            ("greyscale", GUARD, turn_grey, "Change the sprite to RGB or Indexed first (Sprite > Color Mode)."),
            (
                "a full palette",
                GUARD,
                fill_the_palette,
                "The palette has no room for the parts' colours. Change the sprite to RGB first (Sprite > Color Mode).",
            ),
            ("a transparent colour past the palette", GUARD, use_a_transparent_colour_past_the_palette, past),
            ("a colour past the palette", GUARD, use_a_colour_past_the_palette, past),
            (
                "two palettes",
                GUARD,
                add_a_palette,
                "The palette changes between frames. Change the sprite to RGB first (Sprite > Color Mode).",
            ),
            (
                "a huge canvas",
                GUARD,
                widen_the_canvas,
                "This canvas is 90000 x 48 pixels, and the limit is 2048 x 2048. Copy your sprite to a smaller file.",
            ),
            (
                "a huge sprite",
                huge,
                leave,
                "This sprite is 201 x 9 pixels, and the limit is 200 x 200. Select one sprite, or shrink enlarged art.",
            ),
            (
                "only a Background",
                GUARD,
                use_the_background,
                "Your sprite is on the Background layer. Use Layer > Convert To > Layer, then erase what's behind it.",
            ),
            (
                "two layers with one name",
                GUARD,
                add_a_twin,
                'Two layers are both named "Guard". Rename one, then run Find parts again.',
            ),
            ("its own animation", GUARD, animate_first, in_result),
            ("the user's own Animation group", GUARD, name_a_group_animation, in_result),
        ]
        for name, art, prepare, message in cases:
            with self.subTest(name):
                aseprite = Extension("Sprite Animator", [Layer("Guard", [art])])
                prepare(aseprite)
                before = [layer.name for layer in aseprite.sprite.layers]
                self.assertResult(message, aseprite.click("SpriteAnimatorFind"), "The message is wrong.")
                self.assertResult(before, [layer.name for layer in aseprite.sprite.layers], "It changed the layers.")
