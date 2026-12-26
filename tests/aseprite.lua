-- A stand-in for the part of Aseprite's scripting API that this repository's scripts call.
-- README.md, beside this file, lists what it leaves out.

local function noOp() end

-- Makes a table that scripts call like a constructor, such as `Image(width, height)`.
local function constructor(new)
    return setmetatable({}, { __call = function(_, ...) return new(...) end })
end

-- Values

ColorMode = { RGB = 0, GRAY = 1, INDEXED = 2 }

-- Aseprite's own names, so a script that asks for any other mode gets nil, as it does in Aseprite.
BlendMode = {}
for name in ([[NORMAL SRC MULTIPLY SCREEN OVERLAY DARKEN LIGHTEN COLOR_DODGE COLOR_BURN HARD_LIGHT SOFT_LIGHT DIFFERENCE
    EXCLUSION HSL_HUE HSL_SATURATION HSL_COLOR HSL_LUMINOSITY ADDITION SUBTRACT DIVIDE]]):gmatch("%S+") do
    BlendMode[name] = name
end

function Color(red, green, blue, alpha)
    if type(red) == "table" then return Color(red.r, red.g, red.b, red.a) end
    alpha = alpha or 255
    return { r = red, g = green, b = blue, a = alpha, red = red, green = green, blue = blue, alpha = alpha }
end
function ImageSpec(spec) return spec end
function Point(x, y) return { x = x, y = y } end
function Rectangle(x, y, width, height) return { x = x, y = y, width = width, height = height } end
function Dialog() error("The stand-in runs headless, so it has no dialogs.") end

local pixelColor = {
    rgba = function(r, g, b, a) return r | g << 8 | b << 16 | (a or 255) << 24 end,
    rgbaR = function(pixel) return pixel & 255 end,
    rgbaG = function(pixel) return pixel >> 8 & 255 end,
    rgbaB = function(pixel) return pixel >> 16 & 255 end,
    rgbaA = function(pixel) return pixel >> 24 & 255 end,
}

-- `Selection()` is empty, and `Selection(rectangle)` has one box, or `selection:add(rectangle)` adds one.
Selection = constructor(function(box)
    local places, selection = {}, { isEmpty = true, bounds = Rectangle(0, 0, 0, 0) }
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
    function selection:add(added)
        for y = added.y, added.y + added.height - 1 do
            for x = added.x, added.x + added.width - 1 do places[x .. "," .. y] = true end
        end
        left, top = math.min(left, added.x), math.min(top, added.y)
        right, bottom = math.max(right, added.x + added.width), math.max(bottom, added.y + added.height)
        self.isEmpty, self.bounds = false, Rectangle(left, top, right - left, bottom - top)
    end
    function selection:contains(point) return places[point.x .. "," .. point.y] ~= nil end
    if box then selection:add(box) end
    return selection
end)

-- Images: `buffer[y * width + x]` is one packed RGBA pixel, or a palette index in an indexed sprite. Nil means 0.

local ImageMethods = {}
local imageMeta = { __index = ImageMethods }

function imageMeta.__newindex(image, key, value)
    if key ~= "bytes" then return rawset(image, key, value) end
    for i = 0, image.width * image.height - 1 do
        image.buffer[i] = string.unpack("<I4", value, i * 4 + 1)
    end
end

local function newImage(width, height)
    return setmetatable({ width = width, height = height, colorMode = ColorMode.RGB, buffer = {} }, imageMeta)
end

function ImageMethods:getPixel(x, y)
    if x < 0 or y < 0 or x >= self.width or y >= self.height then return 0 end
    return self.buffer[y * self.width + x] or 0
end

function ImageMethods:drawPixel(x, y, pixel)
    if x >= 0 and y >= 0 and x < self.width and y < self.height then self.buffer[y * self.width + x] = pixel end
end

function ImageMethods:clone()
    return Image(self, Rectangle(0, 0, self.width, self.height))
end

function ImageMethods:clear(pixel)
    for i = 0, self.width * self.height - 1 do self.buffer[i] = pixel end
end

function ImageMethods:pixels()
    local index, last = -1, self.width * self.height - 1
    local pixel = setmetatable({}, { __call = function(_, new)
        if new then self.buffer[index] = new else return self.buffer[index] or 0 end
    end })
    return function()
        index = index + 1
        pixel.x, pixel.y = index % self.width, index // self.width
        if index <= last then return pixel end
    end
end

-- `Image(width, height)`, `Image(spec)`, or `Image(image, bounds)`.
Image = constructor(function(source, second)
    if type(source) == "number" then return newImage(source, second) end
    if not source.buffer then return newImage(source.width, source.height) end
    local image = newImage(second.width, second.height)
    for y = 0, image.height - 1 do
        for x = 0, image.width - 1 do image:drawPixel(x, y, source:getPixel(x + second.x, y + second.y)) end
    end
    return image
end)

-- Multiplies two values from 0 to 255 as if they ran from 0 to 1, rounding as Aseprite does.
local function multiply(a, b)
    local t = a * b + 128
    return ((t >> 8) + t) >> 8
end

-- Aseprite's Normal blend.
local function blend(below, above, opacity)
    local aboveAlpha, belowAlpha = multiply(above >> 24, opacity), below >> 24
    if aboveAlpha == 0 then return below end
    if belowAlpha == 0 then return above & 0xffffff | aboveAlpha << 24 end
    local alpha = aboveAlpha + belowAlpha - multiply(belowAlpha, aboveAlpha)
    local result = alpha << 24
    for shift = 0, 16, 8 do
        local from, to = below >> shift & 255, above >> shift & 255
        local change = (to - from) * aboveAlpha
        change = change >= 0 and change // alpha or -(-change // alpha)
        result = result | (from + change) << shift
    end
    return result
end

-- Returns the colour that Aseprite shows for a sprite's stored pixel. An index past the palette's end is clear.
local function shown(sprite, pixel)
    if sprite.colorMode ~= ColorMode.INDEXED then return pixel end
    local color = pixel ~= sprite.transparentColor and sprite.palettes[1]:getColor(pixel)
    return color and pixelColor.rgba(color.r, color.g, color.b, color.a) or 0
end

function ImageMethods:drawSprite(sprite, frame, group)
    for _, layer in ipairs((group or sprite).layers) do
        if layer.isGroup and layer.isVisible then self:drawSprite(sprite, frame, layer) end
        local cel = layer.isImage and layer.isVisible and layer:cel(frame)
        if cel then
            assert(layer.blendMode == BlendMode.NORMAL, "The stand-in draws only layers in Normal mode.")
            for y = 0, cel.image.height - 1 do
                for x = 0, cel.image.width - 1 do
                    local toX, toY = x + cel.position.x, y + cel.position.y
                    local pixel = shown(sprite, cel.image:getPixel(x, y))
                    self:drawPixel(toX, toY, blend(self:getPixel(toX, toY), pixel, layer.opacity))
                end
            end
        end
    end
end

-- Sprites

local LayerMethods = {}
local layerMeta = {}

-- The sprite or the group that each layer is in.
local holders = setmetatable({}, { __mode = "k" })

function layerMeta.__index(layer, key)
    if key == "parent" then return holders[layer] end
    if key == "stackIndex" then
        for i, sibling in ipairs(holders[layer].layers) do
            if sibling == layer then return i end
        end
    end
    return LayerMethods[key]
end

local function place(layer, holder, index)
    for i, sibling in ipairs(holders[layer].layers) do
        if sibling == layer then table.remove(holders[layer].layers, i) end
    end
    holders[layer] = holder
    table.insert(holder.layers, index or #holder.layers + 1, layer)
end

function layerMeta.__newindex(layer, key, value)
    if key == "parent" then
        place(layer, value)
    elseif key == "stackIndex" then
        place(layer, holders[layer], value)
    else
        rawset(layer, key, value)
    end
end

-- The frame is a number, or one of the sprite's frames.
function LayerMethods:cel(frame)
    frame = type(frame) == "table" and frame.frameNumber or frame
    for _, cel in ipairs(self.cels) do
        if cel.frameNumber == frame then return cel end
    end
end

-- `Palette(size)`, or `Palette(palette)` for a copy. Every colour starts black, so a colour that a script never sets is
-- wrong instead of missing.
Palette = constructor(function(source)
    local colors, size = {}, 0
    local palette = { colors = colors }
    function palette:resize(new)
        for i = size, new - 1 do colors[i] = Color(0, 0, 0) end
        for i = new, size - 1 do colors[i] = nil end
        size = new
    end
    function palette:getColor(index) return colors[index] end
    function palette:setColor(index, color) colors[index] = color end
    palette:resize(type(source) == "number" and source or #source)
    if type(source) ~= "number" then
        for i = 0, size - 1 do colors[i] = source:getColor(i) end
    end
    return setmetatable(palette, { __len = function() return size end })
end)

local SpriteMethods = {}
local spriteMeta = {}

function spriteMeta.__index(sprite, key)
    if key == "spec" then return { width = sprite.width, height = sprite.height, colorMode = sprite.colorMode } end
    if key == "backgroundLayer" then
        for _, layer in ipairs(sprite.layers) do
            if layer.isBackground then return layer end
        end
    end
    if key == "cels" then
        local cels = {}
        local function collect(layers)
            for _, layer in ipairs(layers) do
                table.move(layer.cels, 1, #layer.cels, #cels + 1, cels)
                collect(layer.layers or {})
            end
        end
        collect(sprite.layers)
        return cels
    end
    return SpriteMethods[key]
end

function SpriteMethods:newLayer()
    local layer = setmetatable({
        name = "Layer " .. #self.layers + 1, cels = {}, data = "", opacity = 255, blendMode = BlendMode.NORMAL,
        isImage = true, isVisible = true, isEditable = true,
    }, layerMeta)
    holders[layer] = self
    table.insert(self.layers, layer)
    return layer
end

function SpriteMethods:newGroup()
    local group = self:newLayer()
    group.isImage, group.isGroup, group.layers = false, true, {}
    return group
end

-- A script sets a tag's end to a number, and reads back a frame.
function SpriteMethods:newTag(from, to)
    local ends = { fromFrame = self.frames[from], toFrame = self.frames[to] }
    local tag = setmetatable({}, { __index = ends, __newindex = function(tag, key, value)
        if ends[key] then ends[key] = self.frames[value] else rawset(tag, key, value) end
    end })
    table.insert(self.tags, tag)
    return tag
end

function SpriteMethods:newSlice(bounds)
    local slice = { bounds = bounds, data = "" }
    table.insert(self.slices, slice)
    return slice
end

function SpriteMethods:deleteSlice(slice)
    for i, candidate in ipairs(self.slices) do
        if candidate == slice then return table.remove(self.slices, i) end
    end
end

function SpriteMethods:deleteLayer(layer)
    for i, candidate in ipairs(self.layers) do
        if candidate == layer then return table.remove(self.layers, i) end
    end
end

-- Adds a frame at the end. As in Aseprite, a tag that ends on the last frame stretches over the new one, and a Background
-- layer is solid there.
function SpriteMethods:newEmptyFrame(number)
    local last = #self.frames
    assert(number == nil or number == last + 1, "The stand-in adds frames only at the end.")
    table.insert(self.frames, { frameNumber = last + 1 })
    for _, tag in ipairs(self.tags) do
        if tag.toFrame.frameNumber == last then tag.toFrame = last + 1 end
    end
    if self.backgroundLayer then
        local solid = newImage(self.width, self.height)
        solid:clear(pixelColor.rgba(0, 0, 0))
        self:newCel(self.backgroundLayer, last + 1, solid, Point(0, 0))
    end
end

-- A cel that is already there gives way to the new one.
function SpriteMethods:newCel(layer, frame, image, position)
    local cel = {
        layer = layer, frameNumber = frame, image = image:clone(), position = position, opacity = 255, zIndex = 0,
    }
    for i, old in ipairs(layer.cels) do
        if old.frameNumber == frame then table.remove(layer.cels, i) end
    end
    table.insert(layer.cels, cel)
    return cel
end

-- `crop(bounds)`, or `crop(x, y, width, height)`.
function SpriteMethods:crop(bounds, ...)
    if type(bounds) == "number" then bounds = Rectangle(bounds, ...) end
    self.width, self.height = bounds.width, bounds.height
    local function move(layers)
        for _, layer in ipairs(layers) do
            for _, cel in ipairs(layer.cels) do
                cel.position = Point(cel.position.x - bounds.x, cel.position.y - bounds.y)
            end
            move(layer.layers or {})
        end
    end
    move(self.layers)
end

function SpriteMethods:setPalette(palette) self.palettes = { palette } end
function SpriteMethods:saveCopyAs(path) hostSave(path, Sprite(self)) end
function SpriteMethods:saveAs(path)
    self.filename = path
    self:saveCopyAs(path)
end
SpriteMethods.close = noOp

local function newSprite(width, height)
    return setmetatable({
        width = width, height = height, colorMode = ColorMode.RGB, transparentColor = 0, filename = "", tilesets = {},
        frames = { { frameNumber = 1 } }, layers = {}, slices = {}, tags = {}, palettes = { Palette(256) },
    }, spriteMeta)
end

-- `Sprite(width, height)` starts with one empty layer, and `Sprite(sprite)` copies a whole sprite.
Sprite = constructor(function(source, height)
    if type(source) == "number" then
        local sprite = newSprite(source, height)
        sprite:newLayer()
        return sprite
    end
    local copy = newSprite(source.width, source.height)
    copy.filename, copy.palettes = source.filename, source.palettes
    for _ = 2, #source.frames do copy:newEmptyFrame() end
    for _, layer in ipairs(source.layers) do
        local newLayer = copy:newLayer()
        for key, value in pairs(layer) do
            if key ~= "cels" then newLayer[key] = value end
        end
        for _, cel in ipairs(layer.cels) do copy:newCel(newLayer, cel.frameNumber, cel.image, cel.position) end
    end
    return copy
end)

-- The application

-- Outlines the open sprite's first frame. "circle" also covers the pixels beside the art, and "square" its corners too.
local function outline(options)
    local sprite = app.activeSprite
    local art, outlined = Image(sprite.spec), Image(sprite.spec)
    art:drawSprite(sprite, 1)
    outlined:drawSprite(sprite, 1)
    local color = pixelColor.rgba(options.color.r, options.color.g, options.color.b, options.color.a)
    for y = 0, art.height - 1 do
        for x = 0, art.width - 1 do
            for dy = -1, 1 do
                for dx = -1, 1 do
                    local reaches = options.matrix == "square" or dx == 0 or dy == 0
                    if reaches and art:getPixel(x, y) >> 24 == 0 and art:getPixel(x + dx, y + dy) >> 24 ~= 0 then
                        outlined:drawPixel(x, y, color)
                    end
                end
            end
        end
    end
    sprite.layers[1].cels[1].image = outlined
end

-- Scales the open sprite's first frame up by a whole number, with nearest-neighbour sampling.
local function spriteSize(options)
    local sprite = app.activeSprite
    local cel, scaled = sprite.layers[1].cels[1], newImage(options.width, options.height)
    for y = 0, scaled.height - 1 do
        for x = 0, scaled.width - 1 do
            local pixel = cel.image:getPixel(x * sprite.width // scaled.width, y * sprite.height // scaled.height)
            scaled:drawPixel(x, y, pixel)
        end
    end
    cel.image, sprite.width, sprite.height = scaled, scaled.width, scaled.height
end

app = {
    isUIAvailable = false,
    params = {},
    pixelColor = pixelColor,
    refresh = noOp,
    transaction = function(_, change) change() end,
    alert = function(message) hostAlert(message) end,
    command = {
        BackgroundFromLayer = function() app.activeLayer.isBackground = true end,
        ColorQuantization = noOp,
        Outline = outline,
        SpriteSize = spriteSize,
    },
    fs = {
        fileName = function(path) return path:match("[^/\\]*$") end,
        filePath = function(path) return path:match("^(.*)[/\\]") or "" end,
        fileTitle = function(path) return path:match("([^/\\]+)%.[^./\\]*$") or path:match("[^/\\]*$") end,
        joinPath = function(folder, name) return folder .. "/" .. name end,
    },
}

-- `app.sprite` is another name for `app.activeSprite`. A script sets `app.frame` to a number and reads back a frame.
local activeFrame = 1
setmetatable(app, {
    __index = function(_, key)
        if key == "sprite" then return app.activeSprite end
        if key == "frame" and app.activeSprite then return app.activeSprite.frames[activeFrame] end
    end,
    __newindex = function(_, key, value)
        if key == "frame" then activeFrame = value else rawset(app, key, value) end
    end,
})

-- Starts an extension from its folder, as Aseprite does. Returns its menu commands by their ids.
function hostExtension(folder, main)
    local commands = {}
    package.path = folder .. "/?.lua"
    load(main, "=main.lua")()
    init { path = folder, preferences = {}, newMenuGroup = noOp, newCommand = function(_, command)
        commands[command.id] = command.onclick
    end }
    return commands
end

-- Whole images cross to and from Python as RGBA bytes.

function hostImage(width, height, bytes)
    local image = newImage(width, height)
    image.bytes = bytes
    return image
end

function hostBytes(image)
    local pixels = {}
    for i = 0, image.width * image.height - 1 do pixels[i + 1] = string.pack("<I4", image.buffer[i] or 0) end
    return table.concat(pixels)
end
