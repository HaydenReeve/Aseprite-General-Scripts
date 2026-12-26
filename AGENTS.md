# AGENTS

These notes cover commits, layout, and upkeep for the whole repository.

## Commit Standard

All commits must use the `git-commit-standards` skill. Commits require user approval before pushing.

## Structure

Each script has a folder at the root, and the automated tests sit apart in `tests/`.

```
├── Compress Palette with Hue Shifting/  # Palette compression script
├── Decompress to True-Scale/   # Mixel decompression script (V5)
│   ├── Tests/                  # Test cases, most with pass images
│   ├── docs/                   # Research notes
│   ├── AGENTS.md               # Script-specific testing instructions
│   ├── CHANGELOG.md            # Version history
│   └── README.md               # Script documentation
├── Export For FoundryVTT/      # FoundryVTT export script
├── Import PDN to Aseprite/     # Paint.NET importer script
├── Sprite Animator/            # Animation extension
│   ├── main.lua                # Entry point, and the only file that calls Aseprite
│   ├── package.py              # Packs the extension into one file for Aseprite
│   ├── CHANGELOG.md            # Version history
│   └── README.md               # Install, use, and limits
├── tests/                      # Automated tests for every script
├── .gitignore
└── README.md                   # Project overview
```

## Maintenance

Follow these rules when you add or change a script.

- Each script lives in its own folder with one `.lua` entry point.
- Scripts are symlinked into `%APPDATA%\Aseprite\scripts` for development. Sprite Animator is an extension, and its [README](Sprite%20Animator/README.md#development) says how to link it.
- Test artefacts (output PNGs, trace files) and the packed extension are gitignored.
