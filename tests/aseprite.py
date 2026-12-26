"""Runs this repository's Aseprite scripts, unchanged, against the stand-in in aseprite.lua."""

import struct
import unittest
import zlib
from dataclasses import dataclass, field
from pathlib import Path

from lupa.lua54 import LuaRuntime
from PIL import Image, ImageChops

TESTS = Path(__file__).parent
ROOT = TESTS.parent
FIXTURES = TESTS / "fixtures"


@dataclass
class Layer:
    name: str
    images: list  # One canvas-sized image per frame.
    visible: bool = True
    opacity: int = 255
    background: bool = False
    blend_mode: str = "NORMAL"
    data: str = ""


class Sprite:
    """A sprite as a script saved it or left it open."""

    def __init__(self, lua, sprite):
        self._lua, self._sprite = lua, sprite
        self.palette = [(color.r, color.g, color.b) for color in sprite.palettes[1].colors.values()]
        self._numbers = range(1, len(sprite.frames) + 1)

    def _image(self, image):
        data = self._lua.globals().hostBytes(image).encode("latin-1")
        return Image.frombytes("RGBA", (image.width, image.height), data)

    def _frame(self, number):
        canvas = self._lua.globals().Image(self._sprite.spec)
        canvas.drawSprite(canvas, self._sprite, number)
        return self._image(canvas)

    def _layer_frame(self, layer, number):
        canvas = Image.new("RGBA", (self._sprite.width, self._sprite.height))
        cel = layer.cel(layer, number)
        if cel:
            canvas.paste(self._image(cel.image), (cel.position.x, cel.position.y))
        return canvas

    def _flatten(self, layers, group=""):
        for layer in layers.values():
            if layer.isGroup:
                yield from self._flatten(layer.layers, f"{layer.name}/")
            else:
                yield group + layer.name, layer

    @property
    def tags(self):
        """The frame numbers that each tag covers."""
        return {
            tag.name: range(tag.fromFrame.frameNumber, tag.toFrame.frameNumber + 1)
            for tag in self._sprite.tags.values()
        }

    @property
    def frames(self):
        """Each frame as a user sees it, with the visible layers drawn together."""
        return [self._frame(n) for n in self._numbers]

    @property
    def layers(self):
        """Every image layer, bottom to top. A layer in a group is named `Group/Layer`."""
        return [
            Layer(
                name,
                [self._layer_frame(layer, n) for n in self._numbers],
                layer.isVisible,
                layer.opacity,
                bool(layer.isBackground),
                layer.blendMode,
                layer.data,
            )
            for name, layer in self._flatten(self._sprite.layers)
        ]


@dataclass
class Run:
    open: Sprite = None
    saved: dict = field(default_factory=dict)
    printed: str = ""
    alerts: list = field(default_factory=list)


def _open_aseprite(layers, filename):
    """Starts the stand-in with a sprite open, and records what a script does in it."""
    lua = LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
    api, run = lua.globals(), Run()

    def save(path, sprite):
        run.saved[path] = Sprite(lua, sprite)

    def show(*values):
        run.printed += " ".join(map(str, values)) + "\n"

    api.hostSave, api.print, api.hostAlert = save, show, run.alerts.append
    lua.execute((TESTS / "aseprite.lua").read_bytes())
    if layers:
        first = layers[0].images[0]
        sprite = api.Sprite(first.width, first.height)
        sprite.filename = filename
        sprite.deleteLayer(sprite, sprite.layers[1])
        for _ in layers[0].images[1:]:
            sprite.newEmptyFrame(sprite)
        for layer in layers:
            new = sprite.newLayer(sprite)
            new.name, new.isVisible, new.opacity, new.isBackground = (
                layer.name,
                layer.visible,
                layer.opacity,
                layer.background,
            )
            for number, image in enumerate(layer.images, 1):
                pixels = api.hostImage(image.width, image.height, image.tobytes())
                sprite.newCel(sprite, new, number, pixels, api.Point(0, 0))
        api.app.activeSprite, api.app.layer = sprite, new
    return lua, run


def run_script(script, layers=None, filename="art/Token.aseprite", **params):
    """Runs a script as `aseprite -b <filename> --script-param <params> --script <script>` does."""
    lua, run = _open_aseprite(layers, filename)
    api = lua.globals()
    for key, value in params.items():
        api.app.params[key] = str(value)
    lua.execute((ROOT / script).read_bytes(), name=f"={Path(script).name}")
    if api.app.activeSprite:
        run.open = Sprite(lua, api.app.activeSprite)
    return run


class Extension:
    """An extension running in Aseprite with a sprite open, on the sprite's top layer."""

    def __init__(self, folder, layers, filename="art/Token.aseprite"):
        self.lua, self._run = _open_aseprite(layers, filename)
        self.api = self.lua.globals()
        folder = ROOT / folder
        self._commands = self.api.hostExtension(str(folder).encode(), (folder / "main.lua").read_bytes())

    @property
    def sprite(self):
        return Sprite(self.lua, self.api.app.activeSprite)

    def click(self, command):
        """Chooses a menu command, and returns the message that it shows, if any."""
        shown = len(self._run.alerts)
        self._commands[command]()
        return "\n".join(self._run.alerts[shown:])


def read_image(path):
    return Image.open(path).convert("RGBA")


def read_aseprite(path):
    """Reads the layers of an RGB .aseprite file. The format is documented in Aseprite's `docs/ase-file-specs.md`."""
    file = path.read_bytes()
    frame_count, width, height, depth = struct.unpack_from("<4H", file, 6)
    assert depth == 32, f"{path.name} isn't an RGB sprite."
    layers, position = [], 128
    for frame in range(frame_count):
        frame_size, chunk_count = struct.unpack_from("<I8xI", file, position)
        chunk, position = position + 16, position + frame_size
        for _ in range(chunk_count):
            size, kind = struct.unpack_from("<IH", file, chunk)
            body = file[chunk + 6 : chunk + size]
            chunk += size
            if kind == 0x2004:
                flags, layer_type, blend_mode, opacity, name_size = struct.unpack_from("<HH6xHB3xH", body)
                assert (layer_type, blend_mode) == (0, 0), f"{path.name} has a layer that the stand-in can't draw."
                blank = [Image.new("RGBA", (width, height)) for _ in range(frame_count)]
                name = body[18 : 18 + name_size].decode()
                layers.append(Layer(name, blank, bool(flags & 1), opacity, bool(flags & 8)))
            elif kind == 0x2005:
                index, x, y, opacity, cel_type = struct.unpack_from("<HhhBH", body)
                images = layers[index].images
                if cel_type == 1:
                    images[frame] = images[struct.unpack_from("<H", body, 16)[0]]
                    continue
                assert (opacity, cel_type) == (255, 2), f"{path.name} has a cel that the stand-in can't draw."
                cel_size = struct.unpack_from("<HH", body, 16)
                images[frame].paste(Image.frombytes("RGBA", cel_size, zlib.decompress(body[20:])), (x, y))
    return layers


class ScriptTestCase(unittest.TestCase):
    def assertResult(self, expected, actual, problem):
        if expected != actual:
            self.fail(f"{problem} Expected {expected!r}, got {actual!r}.")

    def assertSaved(self, run, *paths):
        """The script wrote exactly these files."""
        self.assertResult(list(paths), list(run.saved), "The script saved the wrong files.")

    def assertSameImage(self, expected, actual, what="The image"):
        """Every pixel matches. The colour stored under a fully transparent pixel doesn't count, because nobody sees it."""
        if expected.size != actual.size:
            self.fail(f"{what} has the wrong size. Expected {expected.size}, got {actual.size}.")
        clear = Image.new("RGBA", expected.size)
        expected, actual = (
            Image.composite(image, clear, image.getchannel("A").point(bool, "1")) for image in (expected, actual)
        )
        pairs = zip(expected.get_flattened_data(), actual.get_flattened_data())
        different = [(i, pair) for i, pair in enumerate(pairs) if pair[0] != pair[1]]
        if different:
            index, (want, got) = different[0]
            largest = max(high for _, high in ImageChops.difference(expected, actual).getextrema())
            y, x = divmod(index, expected.width)
            self.fail(
                f"{what} has {len(different)} wrong pixels, and the largest channel difference is {largest} of 255. "
                f"The first is at ({x}, {y}). Expected {want}, got {got}."
            )
