"""Packs the extension into one file that Aseprite can install. It writes the file beside this script."""

import zipfile
from pathlib import Path

FOLDER = Path(__file__).parent
PACKAGE = FOLDER / "sprite-animator.aseprite-extension"

with zipfile.ZipFile(PACKAGE, "w", zipfile.ZIP_DEFLATED) as package:
    for path in [FOLDER / "package.json", *sorted(FOLDER.glob("*.lua"))]:
        package.write(path, path.name)
print(f"Wrote {PACKAGE.name}")
