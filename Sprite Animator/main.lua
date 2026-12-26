-- Sprite Animator turns one still sprite into tagged idle, walk, attack, hit, and fall frames.
-- Aseprite runs this file, and it's the only one that calls Aseprite. The others are plain Lua.
--
--   finder.lua  Finds which way the figure faces, and calls parts.lua.
--   parts.lua   Labels each pixel with a body part.
--   motion.lua  Lists the poses of each action.
--   rig.lua     Finds the joints and draws each pose.
--   pixels.lua  Has the image format and the pixel helpers that they all use.
--
-- Finding the parts adds a coloured layer over the drawing, with one key colour for each part. Animating reads that
-- layer back, so whatever the user has repainted decides the parts.

local finder = require("finder")
local motion = require("motion")
local parts = require("parts")
local px = require("pixels")
local rig = require("rig")

local TITLE = "Sprite Animator"
local PARTS_LAYER = "Parts (repaint me)"
local RESULT_GROUP = "Animation"
local NOTE_NAME = "sprite-animator"

-- The longest side of a sprite, and of a square canvas. At these sizes, a step can take about 15 seconds and 1 GB of
-- memory, and more for each other visible layer.
local MAX_ART, MAX_CANVAS = 200, 2048

-- Each joint that the user can move, with the name of its slice.
local JOINTS = {
    { key = "shoulder", slice = "joint: weapon shoulder" },
    { key = "elbow", slice = "joint: weapon elbow" },
    { key = "hand", slice = "joint: weapon hand" },
    { key = "shoulder2", slice = "joint: other shoulder" },
    { key = "hand2", slice = "joint: other hand" },
    { key = "neck", slice = "joint: neck" },
    { key = "hip", slice = "joint: hips" },
    { key = "tip", slice = "joint: weapon tip" },
}

-- Other scripts reach the two commands through this table, as `SpriteAnimator.find` and `SpriteAnimator.animate`.
SpriteAnimator = {}

-- Pixels in and out

-- Returns a function that turns one of the sprite's stored pixels into a solid packed colour, or 0 for clear.
local function decoder(sprite)
    if sprite.colorMode == ColorMode.INDEXED then
        local palette, clear, known = sprite.palettes[1], sprite.transparentColor, {}
        return function(index)
            if index == clear then
                return 0
            end
            if not known[index] then
                local color = index < #palette and palette:getColor(index)
                known[index] = (color and color.alpha > 127) and px.pack(color.red, color.green, color.blue) or 0
            end
            return known[index]
        end
    elseif sprite.colorMode == ColorMode.GRAY then
        return function(value)
            if (value >> 8) & 255 < 128 then
                return 0
            end
            local grey = value & 255
            return px.pack(grey, grey, grey)
        end
    end
    return function(value)
        return (value >> 24) & 255 > 127 and (value | 0xff000000) or 0
    end
end

-- The reverse of `decoder`.
local function encoder(sprite)
    if sprite.colorMode == ColorMode.INDEXED then
        local palette, indexes = sprite.palettes[1], {}
        for i = #palette - 1, 0, -1 do
            if i ~= sprite.transparentColor then
                local color = palette:getColor(i)
                if color.alpha > 127 then
                    indexes[px.pack(color.red, color.green, color.blue)] = i
                end
            end
        end
        return function(packed)
            return packed ~= 0 and indexes[packed] or sprite.transparentColor
        end
    elseif sprite.colorMode == ColorMode.GRAY then
        return function(packed)
            return packed == 0 and 0 or ((packed & 255) | 0xff00)
        end
    end
    return function(packed)
        return packed
    end
end

-- Reads one layer into an image the size of the canvas.
local function layerPixels(sprite, layer, frame)
    local im = px.new(sprite.width, sprite.height)
    local cel = layer:cel(frame)
    if not cel then
        return im
    end
    local decode = decoder(sprite)
    for pixel in cel.image:pixels() do
        local color = decode(pixel())
        if color ~= 0 then
            px.set(im, pixel.x + cel.position.x, pixel.y + cel.position.y, color)
        end
    end
    return im
end

-- Returns an Aseprite image cropped to its art, and its place on the canvas. An empty image gives nil.
local function toImage(sprite, im)
    local x0, y0, x1, y1 = px.bounds(im)
    if not x0 then
        return nil
    end
    local encode = encoder(sprite)
    local image = Image(ImageSpec({
        width = x1 - x0 + 1,
        height = y1 - y0 + 1,
        colorMode = sprite.colorMode,
        transparentColor = sprite.transparentColor,
    }))
    image:clear(encode(0))
    for y = y0, y1 do
        for x = x0, x1 do
            local color = px.get(im, x, y)
            if color ~= 0 then
                image:drawPixel(x - x0, y - y0, encode(color))
            end
        end
    end
    return image, Point(x0, y0)
end

-- Layers

-- A layer whose name has one of these words is that part. The first match wins, so arms and legs come before
-- weapons.
local PART_WORDS = {
    { part = parts.ARM, "weapon arm", "front arm", "near arm" },
    { part = parts.OFFARM, "other arm", "back arm", "far arm", "off arm" },
    { part = parts.LEGF, "front leg", "near leg" },
    { part = parts.LEGB, "back leg", "far leg" },
    {
        part = parts.WEAPON,
        "weapon",
        "sword",
        "axe",
        "spear",
        "bow",
        "staff",
        "hammer",
        "dagger",
        "blade",
        "lance",
        "mace",
    },
    { part = parts.CAPE, "cape", "cloak" },
    { part = parts.TAIL, "tail" },
    { part = parts.ITEM, "shield", "item", "quiver", "book" },
    { part = parts.HEAD, "head", "face", "hair", "helm", "helmet", "hat", "hood" },
    { part = parts.TORSO, "torso", "body", "chest", "armour", "armor", "cloth", "clothes", "clothing", "robe" },
}

-- Returns the part that a layer's name stands for, or "arms" or "legs" for a layer that holds both. Only whole words
-- count, or their plurals, so `Swordsman` isn't a sword. `FrontLeg` and `front_leg` are two words each.
local function partNamed(name)
    name = name:gsub("(%l)(%u)", "%1 %2"):gsub("%A+", " "):lower()
    local function has(word)
        return name:find("%f[%a]" .. word .. "%f[%A]")
    end
    if has("arms") or name:find("^arm$") then
        return "arms"
    elseif has("legs") or name:find("^leg$") then
        return "legs"
    end
    for _, entry in ipairs(PART_WORDS) do
        for _, word in ipairs(entry) do
            if has(word .. "s?") then
                return entry.part
            end
        end
    end
end

-- Lists the visible image layers, bottom to top, and looks inside visible groups.
local function visibleImages(layers, found)
    found = found or {}
    for _, layer in ipairs(layers) do
        if layer.isGroup and layer.isVisible then
            visibleImages(layer.layers, found)
        elseif layer.isImage and layer.isVisible then
            found[#found + 1] = layer
        end
    end
    return found
end

local function isDrawing(layer)
    return layer.name ~= PARTS_LAYER and not layer.isBackground and layer.name:lower() ~= "background"
end

-- Returns the layers to animate, bottom to top, and whether their names give the parts. Two or more layers with part
-- names win. Otherwise it's the layer or the group that the user is on, then the top layer with art.
local function sourceLayers(sprite, layer)
    local nearby = sprite.layers
    if layer and layer.isGroup then
        nearby = layer.layers
    elseif layer and layer.parent and layer.parent ~= sprite and layer.parent.layers then
        nearby = layer.parent.layers
    end
    local candidates, named = visibleImages(nearby), {}
    for _, candidate in ipairs(candidates) do
        if candidate.name ~= PARTS_LAYER and not candidate.isBackground and partNamed(candidate.name) then
            named[#named + 1] = candidate
        end
    end
    if #named >= 2 then
        return named, true
    elseif layer and layer.isGroup then
        return candidates, false
    elseif layer and layer.isImage and isDrawing(layer) then
        return { layer }, false
    end
    for i = #candidates, 1, -1 do
        if isDrawing(candidates[i]) and candidates[i]:cel(app.frame or 1) then
            return { candidates[i] }, false
        end
    end
end

-- Stacks the layers into one image. `isInside(x, y)` picks the pixels that count, and nil counts them all.
-- `owner[i]` is the number of the layer that a pixel came from. `covered[i]` is the pixel under it, as {layer, colour}.
local function stackLayers(sprite, layers, frame, isInside)
    local im, owner, covered = px.new(sprite.width, sprite.height), {}, {}
    for number, layer in ipairs(layers) do
        local pixels = layerPixels(sprite, layer, frame)
        for i = 1, #pixels do
            if pixels[i] ~= 0 and (not isInside or isInside((i - 1) % im.w, (i - 1) // im.w)) then
                if im[i] ~= 0 then
                    covered[i] = { owner[i], im[i] }
                end
                im[i] = pixels[i]
                owner[i] = number
            end
        end
    end
    return im, owner, covered
end

-- Returns a message when the canvas or the art is too big to work on.
local function sizeProblem(sprite, art)
    if sprite.width * sprite.height > MAX_CANVAS * MAX_CANVAS then
        return ("This canvas is %d x %d pixels, and the limit is %d x %d. Copy your sprite to a smaller file."):format(
            sprite.width,
            sprite.height,
            MAX_CANVAS,
            MAX_CANVAS
        )
    elseif art and math.max(art.w, art.h) - 2 > MAX_ART then
        return ("This sprite is %d x %d pixels, and the limit is %d x %d. Select one sprite, or shrink enlarged art."):format(
            art.w - 2,
            art.h - 2,
            MAX_ART,
            MAX_ART
        )
    end
end

-- Crops to the art and a one-pixel margin, so a sprite on a big sheet stays fast. Returns the crop and its place.
local function trim(im)
    local x0, y0, x1, y1 = px.bounds(im)
    if x0 then
        return px.crop(im, x0 - 1, y0 - 1, x1 - x0 + 3, y1 - y0 + 3), x0 - 1, y0 - 1
    end
end

-- Moves a sparse table of pixels from an image `width` wide to a crop of it at x0, y0.
local function cropTable(pixels, width, x0, y0, crop)
    local moved = {}
    for i, value in pairs(pixels) do
        local x, y = (i - 1) % width - x0, (i - 1) // width - y0
        if x >= 0 and y >= 0 and x < crop.w and y < crop.h then
            moved[y * crop.w + x + 1] = value
        end
    end
    return moved
end

-- The parts layer, and what it remembers

local function partsLayer(sprite)
    for _, layer in ipairs(sprite.layers) do
        if layer.name == PARTS_LAYER then
            return layer
        end
    end
end

local function resultGroup(sprite)
    for _, layer in ipairs(sprite.layers) do
        if layer.name == RESULT_GROUP and layer.isGroup then
            return layer
        end
    end
end

-- The parts layer's user data holds a note such as `sprite-animator;weapon=blade;dir=-1`. A saved file keeps it.
local function writeNote(values)
    local note = { NOTE_NAME }
    for _, key in ipairs({ "weapon", "body", "dir", "frame", "type", "layers", "pal", "sel" }) do
        note[#note + 1] = key .. "=" .. tostring(values[key])
    end
    return table.concat(note, ";")
end

local function readNote(layer)
    local values = {}
    for key, value in layer.data:gmatch("(%w+)=([^;]*)") do
        values[key] = value
    end
    return values
end

-- A layer's name with the groups that it's in, as the note stores it: `Knight/Body`. The characters that the note uses
-- become `_`.
local function notedPath(sprite, layer)
    local path = layer.name:gsub("[;|/]", "_")
    if layer.parent == sprite then
        return path
    end
    return notedPath(sprite, layer.parent) .. "/" .. path
end

-- Finds the drawing again by the layer paths in the note, bottom to top. Returns nil and a message when a path fits more
-- layers than the note has.
local function notedLayers(sprite, note)
    local layers, wanted = {}, {}
    for path in (note.layers or ""):gmatch("[^|]+") do
        wanted[path] = (wanted[path] or 0) + 1
    end
    for _, layer in ipairs(visibleImages(sprite.layers)) do
        local path = notedPath(sprite, layer)
        if wanted[path] and layer:cel(tonumber(note.frame) or 1) then
            if wanted[path] == 0 then
                return nil, ('Two layers are both named "%s". Rename one, then run Find parts again.'):format(path)
            end
            wanted[path] = wanted[path] - 1
            layers[#layers + 1] = layer
        end
    end
    return layers
end

-- Lists the selected area as boxes of {x, y, width, height}. A selection from the lasso or the wand can need many.
local function selectionBoxes(selection)
    local area, boxes, above = selection.bounds, {}, {}
    for y = area.y, area.y + area.height - 1 do
        local row, x, right = {}, area.x, area.x + area.width
        while x < right do
            local start = x
            while x < right and selection:contains(Point(x, y)) do
                x = x + 1
            end
            if x > start then
                -- A run right under one of the same width makes that box taller.
                local key = start .. "," .. x
                local box = above[key]
                if box then
                    box[4] = box[4] + 1
                else
                    box = { start, y, x - start, 1 }
                    boxes[#boxes + 1] = box
                end
                row[key] = box
            end
            x = x + 1
        end
        above = row
    end
    return boxes
end

-- Writes boxes for the note, moved by dx, dy. `readBoxes` does the reverse.
local function writeBoxes(boxes, dx, dy)
    local written = {}
    for i, box in ipairs(boxes) do
        written[i] = table.concat({ box[1] + dx, box[2] + dy, box[3], box[4] }, ",")
    end
    return table.concat(written, " ")
end

local function readBoxes(text)
    local boxes = {}
    for x, y, width, height in (text or ""):gmatch("(-?%d+),(-?%d+),(%d+),(%d+)") do
        boxes[#boxes + 1] = { tonumber(x), tonumber(y), tonumber(width), tonumber(height) }
    end
    return boxes
end

local function partColor(part)
    return Color(table.unpack(parts.info[part].rgb))
end

local function partKey(part)
    return px.pack(table.unpack(parts.info[part].rgb))
end

local function deleteJoints(sprite)
    for i = #sprite.slices, 1, -1 do
        for _, joint in ipairs(JOINTS) do
            if sprite.slices[i] and sprite.slices[i].name == joint.slice then
                sprite:deleteSlice(sprite.slices[i])
            end
        end
    end
end

-- The size of the palette without the key colours that `addKeyColors` put after the sprite's own. Once the user sorts or
-- changes the palette, so that it doesn't end with those colours in order, each colour in it counts as the sprite's own.
local function ownPaletteSize(sprite, overlay)
    local palette, before = sprite.palettes[1], overlay and tonumber(readNote(overlay).pal)
    if not before or #palette ~= before + #parts.info then
        return #palette
    end
    for part = 1, #parts.info do
        local color = palette:getColor(before + part - 1)
        if px.pack(color.red, color.green, color.blue, color.alpha) ~= partKey(part) then
            return #palette
        end
    end
    return before
end

-- Returns whether any layer but the parts layer has a pixel whose palette index is `size` or more. A tilemap's pixels
-- are in its tileset.
local function usesColorsPast(sprite, size, overlay)
    local images = {}
    for _, cel in ipairs(sprite.cels) do
        if cel.layer ~= overlay and not cel.layer.isTilemap then
            images[#images + 1] = cel.image
        end
    end
    for _, tileset in ipairs(sprite.tilesets) do
        for i = 0, #tileset - 1 do
            images[#images + 1] = tileset:getTile(i)
        end
    end
    for _, image in ipairs(images) do
        for pixel in image:pixels() do
            if pixel() >= size then
                return true
            end
        end
    end
    return false
end

-- Finding the parts

-- Replaces the labels of pixels that came from a layer with a part's name.
local function labelFromNames(found, layers, owner)
    local w = found.labels.w
    for i, number in pairs(owner) do
        local x, y = (i - 1) % w, (i - 1) // w
        local facingX = found.dir < 0 and w - 1 - x or x
        local part, label = partNamed(layers[number].name), found.labels[i]
        if found.figure.body[y * w + facingX + 1] == 0 then
            part = nil -- This pixel is a white sticker outline, and belongs to no part.
        end
        local isFront = facingX > found.proposal.axis
        if part == "arms" then
            if label ~= parts.ARM and label ~= parts.OFFARM then
                found.labels[i] = isFront == (found.proposal.side ~= -1) and parts.ARM or parts.OFFARM
            end
        elseif part == "legs" then
            if label ~= parts.LEGF and label ~= parts.LEGB then
                found.labels[i] = isFront and parts.LEGF or parts.LEGB
            end
        elseif part then
            found.labels[i] = part
        end
    end
end

-- Adds the key colours to an indexed sprite's palette until the user animates. The parts layer needs them there.
local function addKeyColors(sprite, size)
    if sprite.colorMode ~= ColorMode.INDEXED then
        return
    end
    local palette = Palette(sprite.palettes[1])
    palette:resize(size + #parts.info)
    for part = 1, #parts.info do
        palette:setColor(size + part - 1, partColor(part))
    end
    sprite:setPalette(palette)
end

local function addPartsLayer(sprite, frame, labels, x0, y0)
    local overlay = px.new(sprite.width, sprite.height)
    for i = 1, labels.w * labels.h do
        if labels[i] > 0 then
            px.set(overlay, (i - 1) % labels.w + x0, (i - 1) // labels.w + y0, partKey(labels[i]))
        end
    end
    local layer = sprite:newLayer()
    layer.name = PARTS_LAYER
    layer.opacity = 165
    layer.color = Color(255, 0, 220)
    sprite:newCel(layer, frame, toImage(sprite, overlay))
    return layer
end

-- Marks each joint with a small slice. The slice's data records where the joint was found, which tells a later run
-- whether the user moved it.
local function addJoints(sprite, joints, dir, w, x0, y0)
    local places = { neck = { joints.axis, joints.neck }, hip = { joints.axis, joints.hip } }
    if joints.weaponArm then
        places.shoulder, places.elbow, places.hand =
            joints.weaponArm.shoulder, joints.weaponArm.elbow, joints.weaponArm.hand
    end
    if joints.otherArm then
        places.shoulder2, places.hand2 = joints.otherArm.shoulder, joints.otherArm.hand
    end
    if joints.weapon then
        places.tip = joints.weapon.tip
    end
    for _, joint in ipairs(JOINTS) do
        local place = places[joint.key]
        if place then
            local x, y = px.round(place[1]), px.round(place[2]) + y0
            x = (dir < 0 and w - 1 - x or x) + x0
            local slice = sprite:newSlice(Rectangle(x - 1, y - 1, 3, 3))
            slice.name = joint.slice
            slice.color = Color(255, 255, 255)
            slice.data = x .. "," .. y
        end
    end
end

-- Adds the coloured parts layer and the joint slices, and leaves the drawing alone.
-- `options` can set `weapon`, `facing`, and `body`. Returns what it found, or nil and a message for the user.
function SpriteAnimator.find(sprite, options)
    options = options or {}
    local frame = app.frame and app.frame.frameNumber or 1
    if sprite.colorMode == ColorMode.GRAY then
        return nil, "Change the sprite to RGB or Indexed first (Sprite > Color Mode)."
    elseif sprite.colorMode == ColorMode.INDEXED and #sprite.palettes > 1 then
        return nil, "The palette changes between frames. Change the sprite to RGB first (Sprite > Color Mode)."
    end
    local problem = sizeProblem(sprite)
    if problem then
        return nil, problem
    end
    local layer, old, result = app.layer, partsLayer(sprite), resultGroup(sprite)
    local paletteSize = ownPaletteSize(sprite, old)
    if sprite.colorMode == ColorMode.INDEXED and paletteSize + #parts.info > 256 then
        return nil,
            "The palette has no room for the parts' colours. Change the sprite to RGB first (Sprite > Color Mode)."
    end
    if
        sprite.colorMode == ColorMode.INDEXED
        and (sprite.transparentColor >= paletteSize or usesColorsPast(sprite, #sprite.palettes[1], old))
    then
        return nil,
            "The sprite uses colour numbers past the end of its palette. Change it to RGB first (Sprite > Color Mode)."
    end
    if old and (layer == old or not layer) then
        local noted, mismatch = notedLayers(sprite, readNote(old))
        if not noted then
            return nil, mismatch
        end
        layer = noted[1] or layer
    end
    if layer and layer ~= old and result and (layer == result or layer.parent == result) then
        return nil,
            'That layer is in the "Animation" group, which is for the finished frames. Click the layer you drew on. '
                .. "If this is it, rename the group."
    end
    if layer and layer.isImage and layer ~= old and not layer.isVisible then
        return nil, "That layer is hidden. Show it, then try again."
    end
    local layers, isNamed = sourceLayers(sprite, layer)
    if not layers then
        return nil,
            sprite.backgroundLayer
                    and "Your sprite is on the Background layer. Use Layer > Convert To > Layer, then erase what's behind it."
                or "Click the layer that holds your sprite, then try again."
    end

    local selection = sprite.selection
    if selection and selection.isEmpty then
        selection = nil
    end
    local im, owner = stackLayers(sprite, layers, frame, selection and function(x, y)
        return selection:contains(Point(x, y))
    end)
    local art, x0, y0 = trim(im)
    if not art then
        return nil, "That layer is empty on this frame."
    end
    problem = sizeProblem(sprite, art)
    if problem then
        return nil, problem
    end
    local note, paths = { frame = frame, pal = paletteSize }, {}
    for i, source in ipairs(layers) do
        paths[i] = notedPath(sprite, source)
    end
    note.layers = table.concat(paths, "|")
    local matches, mismatch = notedLayers(sprite, note)
    if not matches then
        return nil, mismatch
    end
    local found
    found, problem = finder.find(art, options)
    if not found then
        return nil, problem
    end
    if isNamed then
        labelFromNames(found, layers, cropTable(owner, im.w, x0, y0, art))
    end
    local joints = rig.joints(found.figure, px.mirrorTo(found.dir, found.labels), found.type)
    note.weapon, note.body, note.type, note.dir = found.kind, found.type, found.type, found.dir
    note.sel = selection and writeBoxes(selectionBoxes(selection), 0, 0) or ""

    app.transaction("Find parts", function()
        if old then
            sprite:deleteLayer(old)
        end
        deleteJoints(sprite)
        addKeyColors(sprite, paletteSize)
        local overlay = addPartsLayer(sprite, frame, found.labels, x0, y0)
        overlay.data = writeNote(note)
        if found.type ~= "beast" then
            addJoints(sprite, joints, found.dir, art.w, x0, y0)
        end
        app.layer = overlay
        app.frame = frame
    end)
    return { kind = found.kind, type = found.type, dir = found.dir, named = isNamed }
end

-- Animating

-- Clears each separate piece of art that the parts layer doesn't touch, such as a neighbour on the same sheet.
local function clearNeighbours(im, painted)
    local pieces = px.comps(im.w, im.h, function(i)
        return im[i] ~= 0
    end)
    for _, piece in ipairs(pieces) do
        local isPainted = false
        for _, i in ipairs(piece) do
            isPainted = isPainted or painted[i] ~= 0
        end
        if not isPainted then
            for _, i in ipairs(piece) do
                im[i] = 0
            end
        end
    end
end

-- Turns the painted colours back into parts. A colour that isn't a key takes the nearest key, and a pixel without paint
-- joins its neighbour.
local function readLabels(figure, painted)
    local w, h = figure.w, figure.h
    local BARE = -2
    local labels, nearest = { w = w, h = h }, {}
    local function nearestPart(color)
        local best, bestDistance = parts.TORSO, math.huge
        for part = 1, #parts.info do
            local distance = px.dist(color, partKey(part))
            if distance < bestDistance then
                best, bestDistance = part, distance
            end
        end
        return best
    end
    for i = 1, w * h do
        local color = painted[i]
        if figure.body[i] == 0 then
            labels[i] = 0
        elseif color == 0 then
            labels[i] = BARE
        else
            nearest[color] = nearest[color] or nearestPart(color)
            labels[i] = nearest[color]
        end
    end
    repeat
        local spread = {}
        for i = 1, w * h do
            if labels[i] == BARE then
                for _, j in ipairs({ i - 1, i + 1, i - w, i + w }) do
                    if (labels[j] or 0) > 0 then
                        spread[i] = labels[j]
                        break
                    end
                end
            end
        end
        for i, label in pairs(spread) do
            labels[i] = label
        end
    until not next(spread)
    for i = 1, w * h do
        if labels[i] == BARE then
            labels[i] = parts.TORSO
        end
    end
    return labels
end

-- Returns the joints that the user has moved since they were found. Their places are in the crop, facing right.
local function movedJoints(sprite, dir, w, x0, y0)
    local moved = {}
    for _, slice in ipairs(sprite.slices) do
        for _, joint in ipairs(JOINTS) do
            if slice.name == joint.slice and slice.bounds then
                local bounds = slice.bounds
                local x, y = bounds.x + (bounds.width - 1) / 2, bounds.y + (bounds.height - 1) / 2
                local foundX, foundY = (slice.data or ""):match("^(-?%d+),(-?%d+)$")
                if not foundX or math.abs(x - foundX) > 0.6 or math.abs(y - foundY) > 0.6 then
                    x = x - x0
                    moved[joint.key] = { dir < 0 and w - 1 - x or x, y - y0 }
                end
            end
        end
    end
    return moved
end

-- Sorts the pixels that other layers cover by part. A moving arm then uncovers what the artist drew under it.
local function hiddenPixels(layers, covered, dir, w)
    local hidden = {}
    for i, pixel in pairs(covered) do
        local part = partNamed(layers[pixel[1]].name)
        if type(part) == "number" then
            local x, y = (i - 1) % w, (i - 1) // w
            hidden[part] = hidden[part] or {}
            hidden[part][y * w + (dir < 0 and w - 1 - x or x) + 1] = pixel[2]
        end
    end
    return hidden
end

-- Hides the parts layer. In an indexed sprite, it deletes the layer instead, and takes the key colours back out. They
-- stay when the user has sorted them in among the sprite's own, or has drawn with one.
local function putPartsAway(sprite, overlay)
    local paletteSize = ownPaletteSize(sprite, overlay)
    if
        sprite.colorMode == ColorMode.INDEXED
        and paletteSize < #sprite.palettes[1]
        and not usesColorsPast(sprite, paletteSize, overlay)
    then
        sprite:deleteLayer(overlay)
        local palette = Palette(sprite.palettes[1])
        palette:resize(paletteSize)
        sprite:setPalette(palette)
    else
        overlay.isVisible = false
    end
    deleteJoints(sprite)
end

-- Lists the visible layers that aren't part of the drawing, such as a floor.
local function otherLayers(sprite, layers)
    local others = {}
    for _, layer in ipairs(visibleImages(sprite.layers)) do
        local isOther = layer.name ~= PARTS_LAYER and not layer.isReference
        for _, drawn in ipairs(layers) do
            isOther = isOther and layer ~= drawn
        end
        if isOther then
            others[#others + 1] = layer
        end
    end
    return others
end

-- Adds empty frames at the end, and repeats what `others` show in `frame`. Returns the first new frame's number.
local function addFrames(sprite, count, others, frame)
    local first, ends = #sprite.frames + 1, {}
    for i, tag in ipairs(sprite.tags) do
        ends[i] = tag.toFrame.frameNumber
    end
    for _ = 1, count do
        sprite:newEmptyFrame(#sprite.frames + 1)
    end
    -- Aseprite stretches a tag that ends on the last frame over each frame added after it.
    for i, tag in ipairs(sprite.tags) do
        tag.toFrame = ends[i]
    end
    for _, layer in ipairs(others) do
        local cel = layer:cel(frame)
        for at = first, cel and #sprite.frames or 0 do
            local copy = sprite:newCel(layer, at, cel.image, cel.position)
            copy.opacity, copy.zIndex = cel.opacity, cel.zIndex
        end
    end
    return first
end

local function addTags(sprite, tags, first)
    for _, tag in ipairs(tags) do
        local added = sprite:newTag(first, first + #tag.frames - 1)
        first = first + #tag.frames
        added.name = tag.name
        if tag.name ~= "idle" and tag.name ~= "walk" then
            added.repeats = 1
        end
    end
end

-- Adds the result group right above the drawing, with one layer for each part that any frame draws. Returns the layers by
-- part.
local function addResultLayers(sprite, frames, drawing, opacity)
    while drawing.parent ~= sprite do
        drawing = drawing.parent
    end
    local group, layers = sprite:newGroup(), {}
    group.stackIndex = drawing.stackIndex + 1
    group.name = RESULT_GROUP
    local bottomToTop = { rig.STICKER, table.unpack(rig.order) }
    for _, part in ipairs(bottomToTop) do
        local isDrawn = false
        for _, frame in ipairs(frames) do
            isDrawn = isDrawn or frame.layers[part] ~= nil
        end
        if isDrawn then
            local layer = sprite:newLayer()
            layer.name = rig.names[part]
            layer.opacity = opacity
            layer.parent = group
            layer.stackIndex = #group.layers
            if parts.info[part] then
                layer.color = partColor(part)
            end
            layers[part] = layer
        end
    end
    -- Opening the group also makes the open timeline read the layers' order again, which moving a layer doesn't do.
    group.isExpanded = true
    return layers
end

-- Adds the tagged frames after the sprite's own, with one layer for each part.
-- `options` can set `actions`, such as {idle = 4, walk = 0}, `speed`, where 1 is normal, and `grow`, where false keeps
-- the canvas size. Its `weapon` and `facing` override what was found. Returns what it added, or nil and a message.
function SpriteAnimator.animate(sprite, options)
    options = options or {}
    local overlay = partsLayer(sprite)
    if not overlay then
        -- Both steps go in one transaction, so one undo takes back both.
        local result, problem
        app.transaction("Animate sprite", function()
            result, problem = SpriteAnimator.find(sprite, options)
            if result then
                result, problem = SpriteAnimator.animate(sprite, options)
            end
        end)
        return result, problem
    end
    local note = readNote(overlay)
    local frame = tonumber(note.frame) or 1
    if not overlay:cel(frame) then
        return nil, "The Parts layer is empty. Run Find parts again."
    end
    local layers, problem = notedLayers(sprite, note)
    if not layers then
        return nil, problem
    elseif #layers == 0 then
        return nil, "The layer with your drawing is hidden or was renamed. Run Find parts again."
    end

    -- The selection that was there for Find parts counts, whatever is selected by now.
    local painted, boxes = layerPixels(sprite, overlay, frame), readBoxes(note.sel)
    local selected = #boxes > 0 and px.new(sprite.width, sprite.height)
    for _, box in ipairs(boxes) do
        for y = box[2], box[2] + box[4] - 1 do
            for x = box[1], box[1] + box[3] - 1 do
                px.set(selected, x, y, 1)
            end
        end
    end
    local im, _, covered = stackLayers(sprite, layers, frame, selected and function(x, y)
        return px.get(selected, x, y) ~= 0
    end)
    if selected then
        clearNeighbours(im, painted)
    end
    local art, x0, y0 = trim(im)
    if not art then
        return nil, "Nothing to animate."
    end
    problem = sizeProblem(sprite, art)
    if problem then
        return nil, problem
    end

    local dir = ({ left = -1, right = 1 })[options.facing] or tonumber(note.dir) or 1
    local weapon = options.weapon
    if not weapon or weapon == "auto" then
        weapon = note.weapon
    end
    local figure = parts.read(px.mirrorTo(dir, art))
    local labels = readLabels(figure, px.mirrorTo(dir, px.crop(painted, x0, y0, art.w, art.h)))
    local hidden = hiddenPixels(layers, cropTable(covered, im.w, x0, y0, art), dir, art.w)
    local built = rig.build(figure, labels, note.type, weapon, movedJoints(sprite, dir, art.w, x0, y0), hidden)
    local sheet = motion.make(built, { dir = dir, actions = options.actions, speed = options.speed })
    local frames = {}
    for _, tag in ipairs(sheet.tags) do
        table.move(tag.frames, 1, #tag.frames, #frames + 1, frames)
    end
    if #frames == 0 then
        return nil, "Every action is set to 0 frames."
    end

    local first
    app.transaction("Animate sprite", function()
        -- The sheet's top left corner on the canvas, which grows when a swing reaches past its edge.
        local sheetX, sheetY = x0 - sheet.originX, y0 - sheet.originY
        if options.grow ~= false then
            local growLeft, growTop = math.max(0, -sheetX), math.max(0, -sheetY)
            local right, bottom = math.max(sprite.width, sheetX + sheet.w), math.max(sprite.height, sheetY + sheet.h)
            if growLeft > 0 or growTop > 0 or right > sprite.width or bottom > sprite.height then
                sprite:crop(-growLeft, -growTop, right + growLeft, bottom + growTop)
                sheetX, sheetY = sheetX + growLeft, sheetY + growTop
                note.sel = writeBoxes(boxes, growLeft, growTop)
                overlay.data = writeNote(note)
            end
        end
        putPartsAway(sprite, overlay)
        first = addFrames(sprite, #frames, otherLayers(sprite, layers), frame)
        -- Tags go in before layers, because Aseprite's open timeline makes room for tag names only when its rows
        -- change.
        addTags(sprite, sheet.tags, first)
        local rows = addResultLayers(sprite, frames, layers[#layers], #layers == 1 and layers[1].opacity or 255)
        for number, drawn in ipairs(frames) do
            local at = first + number - 1
            sprite.frames[at].duration = drawn.ms / 1000
            for part, layer in pairs(rows) do
                local image = drawn.layers[part]
                if image then
                    sprite:newCel(layer, at, toImage(sprite, image), Point(image.x + sheetX, image.y + sheetY))
                end
            end
        end
        app.frame = first
    end)
    return { first = first, frames = #frames, kind = weapon, type = note.type }
end

-- The panel

-- The words that the panel shows for the names in the code. Any other name shows as it is.
local WEAPONS = { ["axe or hammer"] = "axe", ["staff or spell"] = "staff" }
local BODIES = { ["person"] = "humanoid", ["long robe"] = "robe", ["four-legged"] = "beast" }
local BODY_LABELS = { humanoid = "person", robe = "long robe", beast = "four-legged" }

local START_MESSAGE = "Click your sprite's layer,\nthen press Find parts."

-- The size of one part button. The panel draws these itself, because Aseprite's own buttons can't show a colour.
local PART_WIDTH, PART_HEIGHT, PART_COLUMNS = 80, 14, 2

local openPanel

-- Draws the grid of part buttons. `isActive(part)` says which ones look pressed.
local function drawPartButtons(graphics, isActive)
    for part, info in ipairs(parts.info) do
        local x, y = (part - 1) % PART_COLUMNS * PART_WIDTH, (part - 1) // PART_COLUMNS * PART_HEIGHT
        local active, colors = isActive(part), app.theme.color
        graphics:drawThemeRect(active and "button_selected" or "button_normal", x, y, PART_WIDTH, PART_HEIGHT)
        graphics.color = Color(0, 0, 0)
        graphics:fillRect(Rectangle(x + 4, y + 3, 7, 7))
        graphics.color = partColor(part)
        graphics:fillRect(Rectangle(x + 5, y + 4, 5, 5))
        graphics.color = active and colors.button_selected_text or colors.button_normal_text
        graphics:fillText(info.name, x + 14, y + 3)
    end
end

-- Returns the part whose button is under the mouse.
local function partAt(event)
    local column, row = event.x // PART_WIDTH, event.y // PART_HEIGHT
    if column >= 0 and column < PART_COLUMNS then
        local part = row * PART_COLUMNS + column + 1
        return parts.info[part] and part
    end
end

local function describe(found)
    local facing = "facing " .. (found.dir < 0 and "left" or "right")
    if found.type == "beast" then
        return "Found: four-legged, " .. facing
    end
    return ("Found: %s, %s, %s\nWhite joint boxes: Slice tool (Shift+C)."):format(
        BODY_LABELS[found.type],
        found.kind,
        facing
    )
end

local function showPanel(plugin)
    if openPanel then
        openPanel:close()
    end
    local saved = plugin.preferences
    local sprite, pressedPart, chosenPart, watcher = app.sprite, nil, nil, nil

    local dialog
    dialog = Dialog({
        title = TITLE,
        onclose = function()
            saved.x, saved.y = dialog.bounds.x, dialog.bounds.y
            app.events:off(watcher)
            if openPanel == dialog then
                openPanel = nil
            end
        end,
    })

    -- Shows a message of one or two lines.
    local function say(message)
        local first, second = message:match("^(.-)\n(.*)$")
        dialog:modify({ id = "message1", text = first or message })
        dialog:modify({ id = "message2", text = second or "" })
    end

    -- A button or a list that keeps the keyboard would swallow Enter, which plays the animation, and the artist's
    -- shortcuts. The part grid ignores keys, so it takes the focus back.
    local function releaseKeyboard()
        dialog:modify({ id = "parts", focus = true })
    end

    local function choosePart(part)
        chosenPart = part
        dialog:repaint()
    end

    -- Reads the settings, and remembers the frame counts and the speed for next time.
    local function readOptions()
        local data, actions = dialog.data, {}
        for _, action in ipairs(motion.actions) do
            actions[action] = data[action]
            saved[action] = data[action]
        end
        saved.speed = data.speed
        return {
            weapon = WEAPONS[data.weapon] or data.weapon,
            facing = data.facing,
            body = BODIES[data.body] or data.body,
            speed = data.speed / 100,
            grow = data.grow,
            actions = actions,
        }
    end

    -- Runs one of the two commands. `report(result)` gives the message to show when it works.
    local function run(command, report)
        releaseKeyboard()
        if not app.sprite then
            return say("Open a sprite first.")
        end
        local finished, result, problem = pcall(command, app.sprite, readOptions())
        if not finished then
            local text = { "Something went wrong. Nothing was changed.", tostring(result) }
            return app.alert({ title = TITLE, text = text })
        elseif not result then
            return app.alert({ title = TITLE, text = problem })
        end
        choosePart(nil)
        say(report(result))
        app.refresh()
    end

    -- Picks the pencil and the part's colour, on the parts layer.
    local function startPainting(part)
        local overlay = app.sprite and partsLayer(app.sprite)
        if not overlay then
            return say("Run Find parts first.")
        end
        local isAnimated = not overlay.isVisible
        overlay.isVisible = true
        app.layer = overlay
        app.frame = tonumber(readNote(overlay).frame) or 1
        app.fgColor = partColor(part)
        app.tool = "pencil"
        choosePart(part)
        app.refresh()
        say("Painting: " .. parts.info[part].name .. (isAnimated and "\nAnimate adds frames at the end." or ""))
    end

    -- Asks before it adds a second animation, unless the user is repainting the parts.
    local function confirmAnother()
        local overlay = app.sprite and partsLayer(app.sprite)
        if not app.sprite or not resultGroup(app.sprite) or (overlay and overlay.isVisible) then
            return true
        end
        return app.alert({
            title = TITLE,
            text = { "This sprite is already animated.", "To replace the animation, cancel and undo it first." },
            buttons = { "Cancel", "Add another" },
        }) == 2
    end

    local function addList(id, label, options)
        dialog:combobox({ id = id, label = label, option = options[1], options = options, onchange = releaseKeyboard })
    end

    dialog:separator({ text = "1. Find parts" })
    addList("weapon", "Weapon", { "auto", "blade", "axe or hammer", "spear", "bow", "staff or spell", "unarmed" })
    addList("facing", "Facing", { "auto", "left", "right" })
    addList("body", "Body", { "auto", "person", "long robe", "four-legged" })
    dialog:button({
        text = "Find parts",
        onclick = function()
            run(SpriteAnimator.find, describe)
        end,
    })

    dialog:separator({ text = "2. Pick a part and paint over it" })
    dialog:canvas({
        id = "parts",
        width = PART_WIDTH * PART_COLUMNS,
        height = PART_HEIGHT * math.ceil(#parts.info / PART_COLUMNS),
        autoscaling = true,
        hexpand = false,
        vexpand = false,
        onkeydown = function() end, -- Takes the focus and does nothing with it.
        onpaint = function(event)
            drawPartButtons(event.context, function(part)
                return part == pressedPart or part == chosenPart
            end)
        end,
        onmousedown = function(event)
            pressedPart = partAt(event)
            dialog:repaint()
        end,
        onmouseup = function(event)
            local part = partAt(event)
            local isClick = part and part == pressedPart
            pressedPart = nil
            dialog:repaint()
            if isClick then
                startPainting(part)
            end
        end,
    })

    dialog:separator({ text = "3. Frames for each action" })
    for _, action in ipairs(motion.actions) do
        dialog:slider({
            id = action,
            label = action:sub(1, 1):upper() .. action:sub(2),
            min = 0,
            max = 12,
            value = saved[action] or motion.defaults[action],
            onrelease = releaseKeyboard,
        })
    end
    dialog:slider({
        id = "speed",
        label = "Speed %",
        min = 50,
        max = 200,
        value = saved.speed or 100,
        onrelease = releaseKeyboard,
    })
    dialog:check({
        id = "grow",
        label = "Canvas",
        text = "Grow to fit the swing",
        selected = true,
        onclick = releaseKeyboard,
    })
    dialog:button({
        text = "Animate",
        onclick = function()
            if not confirmAnother() then
                return releaseKeyboard()
            end
            run(SpriteAnimator.animate, function(result)
                app.command.Timeline({ open = true })
                return result.frames .. " frames added from frame " .. result.first .. ".\nUndo once to go back."
            end)
        end,
    })
    dialog:label({ id = "message1", text = " " })
    dialog:newrow()
    dialog:label({ id = "message2", text = " " })
    say(START_MESSAGE)

    -- A message about one sprite would mislead beside another.
    watcher = app.events:on("sitechange", function()
        if app.sprite ~= sprite then
            sprite = app.sprite
            choosePart(nil)
            say(START_MESSAGE)
        end
    end)
    openPanel = dialog
    dialog:show({ wait = false })
    releaseKeyboard()

    -- The panel opens beside the drawing, and afterwards where the user last left it.
    local bounds, window = dialog.bounds, app.window
    bounds.x = math.max(0, math.min(saved.x or 84, window.width - bounds.width))
    bounds.y = math.max(0, math.min(saved.y or 58, window.height - bounds.height))
    dialog.bounds = bounds
    dialog:repaint()
end

-- Aseprite calls this when it starts, or when the user enables the extension.
function init(plugin)
    plugin:newMenuGroup({ id = "sprite_animator", title = TITLE, group = "sprite_properties" })

    local function addCommand(id, title, onclick)
        plugin:newCommand({
            id = id,
            title = title,
            group = "sprite_animator",
            onclick = onclick,
            onenabled = function()
                return app.sprite ~= nil
            end,
        })
    end
    local function runAlone(command)
        return function()
            local result, problem = command(app.sprite)
            if not result then
                app.alert(problem)
            end
            app.refresh()
        end
    end
    addCommand("SpriteAnimatorPanel", "Open panel...", function()
        if app.isUIAvailable then
            showPanel(plugin)
        end
    end)
    addCommand("SpriteAnimatorFind", "Find parts", runAlone(SpriteAnimator.find))
    addCommand("SpriteAnimatorAnimate", "Animate", runAlone(SpriteAnimator.animate))
end
