-- Finds the parts of a still sprite, and labels each pixel with one.
--
-- Everything here works on a figure that faces right. The caller mirrors the sprite when it faces left. Most sizes are
-- a share of the figure's height, so they fit a 32-pixel sprite and a 64-pixel one.
--
-- Labelling takes three steps. The first finds the weapon, the height, the neck, the hips, and the hands. The next
-- plants a line of seeds along each part and grows them outwards until every pixel has a label. The last one sorts out
-- whatever was too far from its part, such as a cape.

local px = require("pixels")

local M = {}

local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt

M.HEAD, M.TORSO, M.ARM, M.OFFARM, M.LEGF, M.LEGB = 1, 2, 3, 4, 5, 6
M.WEAPON, M.CAPE, M.TAIL, M.ITEM, M.HINDF, M.HINDB = 7, 8, 9, 10, 11, 12

-- The name of each part, and the key colour that stands for it on the parts layer.
M.info = {
    { name = "Head", rgb = { 255, 80, 80 } },
    { name = "Torso", rgb = { 70, 120, 255 } },
    { name = "Weapon arm", rgb = { 255, 170, 0 } },
    { name = "Other arm", rgb = { 255, 240, 60 } },
    { name = "Front leg", rgb = { 0, 200, 90 } },
    { name = "Back leg", rgb = { 0, 120, 60 } },
    { name = "Weapon", rgb = { 255, 0, 220 } },
    { name = "Cape", rgb = { 140, 60, 220 } },
    { name = "Tail", rgb = { 150, 90, 40 } },
    { name = "Shield or item", rgb = { 0, 220, 230 } },
    { name = "Front hind leg", rgb = { 170, 255, 120 } },
    { name = "Back hind leg", rgb = { 90, 140, 60 } },
}

-- Labels that a pixel has only for a while: too far from every part, or waiting to join its neighbour.
local LEFTOVER, CRUMB = -1, -2

-- Mixes a and b, and stops at either end.
local function lerp(a, b, t)
    return a + (b - a) * max(0, min(1, t))
end

local function distance(a, b)
    return sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2)
end

local function median(list)
    table.sort(list)
    return list[#list // 2 + 1]
end

local function largest(pieces)
    local best
    for _, piece in ipairs(pieces) do
        if not best or #piece > #best then
            best = piece
        end
    end
    return best
end

-- The drawing, and its outline

-- Counts the colours that touch clear pixels. Returns those pixels, and the count of each colour.
local function readEdge(im)
    local pixels, counts = {}, {}
    for i = 1, im.w * im.h do
        if im[i] ~= 0 then
            local x, y = (i - 1) % im.w, (i - 1) // im.w
            for _, step in ipairs(px.N4) do
                if px.get(im, x + step[1], y + step[2]) == 0 then
                    pixels[#pixels + 1] = i
                    counts[im[i]] = (counts[im[i]] or 0) + 1
                    break
                end
            end
        end
    end
    return pixels, counts
end

-- Reads an image into a figure: its body, the colour of its dark outline, and which pixels are about as dark as that. A
-- one-pixel light outline round the whole sprite, as on a sticker, goes in `sticker` and not in the body.
function M.read(im)
    local w, h = im.w, im.h
    local body, sticker, stickerColor = px.copy(im), px.new(w, h), nil
    local edge, counts = readEdge(im)
    local common, most = 0, 0
    for color, count in pairs(counts) do
        if count > most or (count == most and color < common) then
            common, most = color, count
        end
    end
    if most / max(1, #edge) > 0.7 and px.lum(common) > 190 then
        stickerColor = common
        for _, i in ipairs(edge) do
            if im[i] == common then
                sticker[i], body[i] = common, 0
            end
        end
    end

    -- The outline is the colour that's common on the edge and dark. Without one, it's the darkest colour.
    local _, bodyCounts = readEdge(body)
    local outline, best = 0, -1
    for color, count in pairs(bodyCounts) do
        local score = count * (1.15 - px.lum(color) / 255)
        if score > best or (score == best and color < outline) then
            outline, best = color, score
        end
    end
    local darkest, darkestLum = nil, math.huge
    for i = 1, w * h do
        if body[i] ~= 0 and px.lum(body[i]) < darkestLum then
            darkest, darkestLum = body[i], px.lum(body[i])
        end
    end
    if px.lum(outline) > 110 then
        outline = darkest
    end
    local darkLimit, dark = max(px.lum(outline) + 12, darkestLum + 22), {}
    for i = 1, w * h do
        dark[i] = body[i] ~= 0 and px.lum(body[i]) <= darkLimit
    end
    return {
        w = w,
        h = h,
        body = body,
        dark = dark,
        darkLimit = darkLimit,
        outline = outline,
        sticker = sticker,
        stickerColor = stickerColor,
    }
end

-- Whether a colour could be skin.
function M.skin(color)
    if color == 0 then
        return false
    end
    local hue, saturation, value = px.hsv(color)
    return hue >= 8 and hue <= 46 and saturation > 0.14 and saturation < 0.62 and value > 165
end

-- Whether a colour could be metal: grey, or a pale blue.
local function isMetal(color)
    if color == 0 then
        return false
    end
    local hue, saturation, value = px.hsv(color)
    local isWarm = saturation > 0.1 and hue > 20 and hue < 85
    return value > 95 and not isWarm and (saturation < 0.2 or (saturation < 0.42 and hue > 170 and hue < 250))
end

-- Shapes

-- Returns the pixels that a disc of radius r covers while it stays inside the body. Anything thinner drops out.
local function thickPixels(figure, r)
    local w, h, thick, disc = figure.w, figure.h, {}, {}
    for dy = -r, r do
        for dx = -r, r do
            if dx * dx + dy * dy <= r * r + 1 then
                disc[#disc + 1] = { dx, dy }
            end
        end
    end
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            local fits = true
            for _, step in ipairs(disc) do
                if px.get(figure.body, x + step[1], y + step[2]) == 0 then
                    fits = false
                    break
                end
            end
            for _, step in ipairs(fits and disc or {}) do
                thick[(y + step[2]) * w + x + step[1] + 1] = true
            end
        end
    end
    return thick
end

-- Lists the runs of body pixels in a row, as {first x, last x}. `skip` marks pixels to leave out.
local function runsInRow(figure, y, skip)
    local runs, first = {}, nil
    for x = 0, figure.w do
        local i = y * figure.w + x + 1
        local isBody = x < figure.w and figure.body[i] ~= 0 and not (skip and skip[i])
        if isBody then
            first = first or x
        elseif first then
            runs[#runs + 1] = { first, x - 1 }
            first = nil
        end
    end
    return runs
end

-- A four-legged body is wide, its thick middle is wide too, and it stands on three feet or more.
local function isFourLegged(figure, box)
    local width, height = box.x1 - box.x0 + 1, box.y1 - box.y0 + 1
    local thick, middle, soles = thickPixels(figure, max(2, floor(height * 0.09))), {}, {}
    for i = 1, figure.w * figure.h do
        if thick[i] then
            middle[#middle + 1] = i
        end
        if figure.body[i] ~= 0 and (i - 1) // figure.w >= floor(box.y1 - height * 0.16) then
            soles[#soles + 1] = i
        end
    end
    local thickBox, soleBox = px.box(middle, figure.w), px.box(soles, figure.w)
    if
        not thickBox
        or thickBox.x1 - thickBox.x0 + 1 <= 1.12 * (thickBox.y1 - thickBox.y0 + 1)
        or width <= 1.05 * height
        or soleBox.x1 - soleBox.x0 <= width * 0.55
    then
        return false
    end
    for y = box.y1, floor(box.y1 - (box.y1 - box.y0) * 0.28), -1 do
        local feet = 0
        for _, run in ipairs(runsInRow(figure, y)) do
            local length = run[2] - run[1]
            if length >= 1 and length < (box.x1 - box.x0) * 0.3 then
                feet = feet + 1
            end
        end
        if feet >= 3 then
            return true
        end
    end
    return false
end

-- The weapon
--
-- A weapon's line is {a =, b =, length =, seeds =}: its two ends, and the pixels on it that surely belong to the
-- weapon.

-- Finds the longest straight, thin run of pixels. It can pass behind the hands and the body.
-- `penalty(x, y)` marks down the places where a weapon is unlikely.
local function findLine(figure, height, weapon, penalty)
    local w, h, body, dark = figure.w, figure.h, figure.body, figure.dark
    local isBlade = weapon == "blade"
    local widest = (isBlade and 5 or 4) + (height > 32 and (isBlade and 2 or 1) or 0)

    -- Counts the pixels from x, y to the shape's edge. Also returns whether clear space lies past it.
    local function toEdge(x, y, dx, dy)
        for step = 1, widest + 1 do
            local u, v = px.round(x + dx * step), px.round(y + dy * step)
            if px.get(body, u, v) == 0 then
                return step - 1, true
            elseif dark[v * w + u + 1] then
                local isFree = false
                for next = step + 1, step + 2 do
                    isFree = isFree or px.get(body, px.round(x + dx * next), px.round(y + dy * next)) == 0
                end
                return step - 1, isFree
            end
        end
        return widest + 2, false
    end
    -- Returns how thick the shape is across the line at a pixel, and whether each side is free.
    local function thickness(x, y, acrossX, acrossY)
        local one, isOneFree = toEdge(x, y, acrossX, acrossY)
        local other, isOtherFree = toEdge(x, y, -acrossX, -acrossY)
        return one + other + 1, isOneFree, isOtherFree
    end
    local function score(x, y, acrossX, acrossY)
        local color = px.get(body, x, y)
        if color == 0 then
            return -3
        end
        local thick, isOneFree, isOtherFree = thickness(x, y, acrossX, acrossY)
        if thick > widest then
            return -0.8 - penalty(x, y)
        end
        local isFree = isOneFree and isOtherFree
        if dark[y * w + x + 1] then
            return (isFree and 0.9 or 0.05) - penalty(x, y)
        end
        return 0.55
            + (isFree and 0.8 or (isOneFree or isOtherFree) and 0.1 or -0.15)
            + (isMetal(color) and 0.35 or 0)
            - (M.skin(color) and 0.9 or 0)
            - penalty(x, y)
    end

    -- Tries every line at one angle, half a pixel apart, and keeps the run with the highest total score.
    local best
    local centreX, centreY, reach = w / 2, h / 2, floor(sqrt(w * w + h * h) / 2) + 1
    local function tryAngle(degrees, firstOffset, lastOffset)
        local dx, dy = math.cos(math.rad(degrees)), math.sin(math.rad(degrees))
        for offset = firstOffset, lastOffset, 0.5 do
            local total, start = 0, nil
            for step = -reach, reach do
                local x, y = centreX - dy * offset + dx * step, centreY + dx * offset + dy * step
                total = total + score(px.round(x), px.round(y), -dy, dx)
                if total <= 0 then
                    total, start = 0, nil
                else
                    start = start or step
                    if not best or total > best.score then
                        best = {
                            score = total,
                            length = step - start + 1,
                            degrees = degrees,
                            offset = offset,
                            a = { centreX - dy * offset + dx * start, centreY + dx * offset + dy * start },
                            b = { x, y },
                        }
                    end
                end
            end
        end
    end
    for degrees = 0, 174, 6 do
        tryAngle(degrees, -reach, reach)
    end
    if not best then
        return nil
    end
    local degrees, offset = best.degrees, best.offset
    for near = degrees - 5, degrees + 5 do
        if near ~= degrees then
            tryAngle(near, offset - 3, offset + 3)
        end
    end

    local dx, dy = math.cos(math.rad(best.degrees)), math.sin(math.rad(best.degrees))
    best.seeds = {}
    for step = 0, floor(best.length + 0.5) do
        local x, y = px.round(best.a[1] + dx * step), px.round(best.a[2] + dy * step)
        local color = px.get(body, x, y)
        if color ~= 0 and thickness(x, y, -dy, dx) <= widest and not M.skin(color) then
            table.insert(best.seeds, y * w + x + 1)
        end
    end

    -- Follow the line on past the hands, the body, and the head, to pick up the far end of a shaft. That end must be
    -- thin, with clear space on both sides, and have the colours found so far.
    local function isSameShaft(x, y)
        local color, matches = px.get(body, x, y), 0
        if color == 0 or M.skin(color) then
            return false
        end
        for _, i in ipairs(best.seeds) do
            if body[i] == color or px.dist(body[i], color) < 24 then
                matches = matches + 1
                if matches == 2 then
                    break
                end
            end
        end
        local thick, isOneFree, isOtherFree = thickness(x, y, -dy, dx)
        return matches >= 2 and thick <= widest and isOneFree and isOtherFree
    end
    if isBlade and best.length <= height * 0.2 then
        return best
    end
    for _, finish in ipairs({ { "a", -1 }, { "b", 1 } }) do
        local key, sign = finish[1], finish[2]
        local from, gap, found, last = best[key], 0, {}, nil
        for step = 1, floor(height * 1.3) do
            local spot = { from[1] + dx * step * sign, from[2] + dy * step * sign }
            local x, y = px.round(spot[1]), px.round(spot[2])
            if isSameShaft(x, y) then
                gap, last = 0, spot
                found[#found + 1] = y * w + x + 1
            else
                gap = gap + 1
                if (#found > 0 and gap > 2) or gap > height * 0.8 then
                    break
                end
            end
        end
        if #found >= max(4, height * 0.1) then
            best[key] = last
            table.move(found, 1, #found, #best.seeds + 1, best.seeds)
        end
    end
    best.length = distance(best.a, best.b)
    return best
end

-- Carries a line on through a wide staff head or butt, while it's clear of the body.
local function extendLine(figure, line, bulk)
    local length = max(1, distance(line.a, line.b))
    local dx, dy = (line.b[1] - line.a[1]) / length, (line.b[2] - line.a[2]) / length
    for _, finish in ipairs({ { "a", -1 }, { "b", 1 } }) do
        local key, sign = finish[1], finish[2]
        local from = line[key]
        for step = 1, floor(bulk.height * 0.35) do
            local spot = { from[1] + dx * step * sign, from[2] + dy * step * sign }
            local x, y = px.round(spot[1]), px.round(spot[2])
            if px.get(figure.body, x, y) == 0 or abs(spot[1] - bulk.x) < bulk.height * 0.24 then
                break
            end
            line[key] = spot
            table.insert(line.seeds, y * figure.w + x + 1)
        end
    end
end

-- Looks for a big metal axe head away from the body, which beats a thin line elsewhere. Returns the axe's own line.
local function findAxe(figure, line, bulk)
    local w, h, body = figure.w, figure.h, figure.body
    local lower = {}
    for _, i in ipairs(bulk.pixels) do
        if (i - 1) // w > bulk.bottom - bulk.height * 0.45 then
            lower[#lower + 1] = (i - 1) % w
        end
    end
    local waist = { median(lower) or bulk.x, bulk.bottom - bulk.height * 0.45 }

    local head, centre
    local plates = px.comps(w, h, function(i)
        return body[i] ~= 0 and not figure.dark[i] and isMetal(body[i]) and px.lum(body[i]) > 120
    end, px.N4)
    for _, plate in ipairs(plates) do
        local x, y = 0, 0
        for _, i in ipairs(plate) do
            x, y = x + (i - 1) % w, y + (i - 1) // w
        end
        local middle = { x / #plate, y / #plate }
        local isBig = #plate > bulk.height * bulk.height * 0.012 and #plate > (head and #head or 0)
        if isBig and distance(middle, waist) > bulk.height * 0.3 then
            head, centre = plate, middle
        end
    end
    if not head then
        return nil
    end
    if line then
        local isBeside = px.segdist(centre[1], centre[2], { line.a, line.b }) > bulk.height * 0.16
        local isFar = min(distance(line.a, centre), distance(line.b, centre)) > bulk.height * 0.4
        if not isBeside or (line.length >= bulk.height * 0.9 and not isFar) then
            return nil
        end
    end

    -- The shaft is the longest thin run that leaves the head. Without one, it points at the waist.
    local toWaist = distance(centre, waist)
    local dx, dy = (waist[1] - centre[1]) / toWaist, (waist[2] - centre[2]) / toWaist
    local length, shaft = max(toWaist * 0.72, 4), {}
    for degrees = 0, 354, 6 do
        local ux, uy = math.cos(math.rad(degrees)), math.sin(math.rad(degrees))
        local gap, last, run = 0, 0, {}
        for step = 1, floor(bulk.height * 1.3) do
            local x, y = centre[1] + ux * step, centre[2] + uy * step
            if px.get(body, px.round(x), px.round(y)) == 0 then
                gap = gap + 1
                if gap > 2 then
                    break
                end
            else
                local freeSides = 0
                for _, side in ipairs({ 1, -1 }) do
                    for out = 1, 4 do
                        if px.get(body, px.round(x - uy * side * out), px.round(y + ux * side * out)) == 0 then
                            freeSides = freeSides + 1
                            break
                        end
                    end
                end
                if freeSides == 2 then
                    gap, last = 0, step
                    run[#run + 1] = px.round(y) * w + px.round(x) + 1
                end
            end
        end
        if #run >= bulk.height * 0.22 and #run > #shaft then
            dx, dy, length, shaft = ux, uy, last, run
        end
    end
    local seeds = table.move(shaft, 1, #shaft, #head + 1, head)
    return { a = { centre[1] + dx * length, centre[2] + dy * length }, b = centre, length = length, seeds = seeds }
end

-- Finds a bow: the tallest thin piece, and then the rest of it in the same upright band, by its colours.
-- Returns {pixels =, x0 =, x1 =, y0 =, y1 =}.
local function findBow(figure, bulk, boxHeight)
    local w, h, body, dark = figure.w, figure.h, figure.body, figure.dark
    local thick = thickPixels(figure, boxHeight > 32 and 3 or 2)
    local band, main, best = nil, {}, nil
    local pieces = px.comps(w, h, function(i)
        return body[i] ~= 0 and not thick[i]
    end)
    for _, piece in ipairs(pieces) do
        local box = px.box(piece, w)
        local score = box.y1 - box.y0 + 0.5 * abs((box.x0 + box.x1) / 2 - bulk.x)
        if not best or score > best then
            band, main, best = box, piece, score
        end
    end
    if not band then
        return nil
    end

    -- How far a pixel is from the middle of the body, on the bow's side.
    local side = (band.x0 + band.x1) / 2 > bulk.x and 1 or -1
    local function out(i)
        return side * ((i - 1) % w - bulk.x)
    end
    local function isInBand(i, slack)
        local x = (i - 1) % w
        return x >= band.x0 - slack and x <= band.x1 + slack
    end
    local isMain, isBow, pixels = {}, {}, {}
    local function add(i)
        isBow[i] = true
        pixels[#pixels + 1] = i
    end
    for _, i in ipairs(main) do
        isMain[i] = true
    end
    for i = 1, w * h do
        local isOutlying = isMain[i] or out(i) > bulk.height * 0.42
        if body[i] ~= 0 and out(i) > 0 and isInBand(i, 1) and isOutlying and not M.skin(body[i]) then
            add(i)
        end
    end

    -- Follow the bow's own colours to the parts of it that touch the body.
    local counts = {}
    for _, i in ipairs(pixels) do
        if not dark[i] then
            counts[body[i]] = (counts[body[i]] or 0) + 1
        end
    end
    local function isBowColor(color)
        return (counts[color] or 0) >= 3
    end
    for i = 1, w * h do
        if not isBow[i] and isInBand(i, 1) and isBowColor(body[i]) then
            if out(i) > bulk.height * (thick[i] and 0.22 or 0.12) then
                add(i)
            end
        end
    end
    local next = 1
    while pixels[next] do
        local i = pixels[next]
        next = next + 1
        local x, y = (i - 1) % w, (i - 1) // w
        for _, step in ipairs(dark[i] and {} or px.N8) do
            local color, j = px.get(body, x + step[1], y + step[2]), i + step[2] * w + step[1]
            if color ~= 0 and not isBow[j] and out(j) > bulk.height * 0.12 and isInBand(j, 2) then
                if isBowColor(color) or (dark[j] and not bulk.thick[j]) then
                    add(j)
                end
            end
        end
    end
    local box = px.box(pixels, w)
    if not box then
        return nil
    end
    return { pixels = pixels, x0 = band.x0, x1 = band.x1, y0 = box.y0, y1 = box.y1 }
end

-- Finds the weapon that `kind` names. Returns its line or its bow, the kind, and a mask of the axe's own pixels, which
-- can be thick enough to pass for a body.
local function findWeapon(figure, kind, bulk, boxHeight)
    if kind == "unarmed" then
        return nil, nil, kind, {}
    elseif kind == "bow" then
        return nil, findBow(figure, bulk, boxHeight), kind, {}
    end
    -- Legs, heads, and the trunk make poor weapons.
    local line = findLine(figure, boxHeight, kind, function(x, y)
        if abs(x - bulk.x) > bulk.height * 0.24 then
            return 0
        elseif y > bulk.bottom - bulk.height * 0.33 then
            return 0.8
        elseif y < bulk.top + bulk.height * 0.25 then
            return 0.6
        end
        return 0.15
    end)
    if line and kind == "auto" and (line.score < 9 + boxHeight * 0.12 or line.length < boxHeight * 0.28) then
        return nil, nil, "unarmed", {}
    end
    if line and line.score < 5 then
        line = nil
    end
    if line and kind ~= "blade" then
        extendLine(figure, line, bulk)
    end
    local axe, axeMask = kind == "axe" and findAxe(figure, line, bulk), {}
    if axe then
        for _, i in ipairs(axe.seeds) do
            for dy = -2, 2 do
                for dx = -2, 2 do
                    axeMask[i + dy * figure.w + dx] = true
                end
            end
        end
    end
    return axe or line, nil, kind, axeMask
end

-- Growing the parts
--
-- A seed is {part =, path =, radius =}: the part's middle line, and how far it reaches from there. `radiusAt(x, y)` can
-- replace the radius, `pixels` can replace the path as the place to start, and `cost` gives it a late start.

local function seedRadius(seed, x, y)
    return seed.radiusAt and seed.radiusAt(x, y) or seed.radius
end

-- Grows every seed at once, and returns the number of the seed that reaches each pixel first. Crossing a dark line, a
-- jump in colour, or the edge of the seed's radius costs extra.
local function grow(figure, seeds)
    local w, body, dark = figure.w, figure.body, figure.dark
    local costs, reached, isDone = {}, {}, {}

    -- A queue that gives back its cheapest entry first, as a binary heap of {cost, pixel, seed}.
    local heap = {}
    local function push(cost, i, number)
        heap[#heap + 1] = { cost, i, number }
        local child = #heap
        while child > 1 and heap[child // 2][1] > heap[child][1] do
            heap[child], heap[child // 2] = heap[child // 2], heap[child]
            child = child // 2
        end
    end
    local function pop()
        local first, last = heap[1], table.remove(heap)
        if #heap == 0 then
            return first
        end
        heap[1] = last
        local parent = 1
        while parent * 2 <= #heap do
            local child = parent * 2
            if child < #heap and heap[child + 1][1] < heap[child][1] then
                child = child + 1
            end
            if heap[child][1] >= heap[parent][1] then
                break
            end
            heap[child], heap[parent] = heap[parent], heap[child]
            parent = child
        end
        return first
    end
    local function offer(cost, i, number)
        if not costs[i] or cost < costs[i] then
            costs[i] = cost
            push(cost, i, number)
        end
    end

    for number, seed in ipairs(seeds) do
        for _, i in ipairs(seed.pixels or {}) do
            offer(0, i, number)
        end
        for bone = 1, seed.pixels and 0 or #seed.path - 1 do
            px.line(seed.path[bone], seed.path[bone + 1], function(x, y)
                if px.get(body, x, y) ~= 0 then
                    offer(seed.cost or 0, y * w + x + 1, number)
                end
            end)
        end
    end
    while #heap > 0 do
        local entry = pop()
        local cost, i, number = entry[1], entry[2], entry[3]
        if not isDone[i] then
            isDone[i], reached[i] = true, number
            local x, y, seed = (i - 1) % w, (i - 1) // w, seeds[number]
            for direction, step in ipairs(px.N8) do
                local u, v = x + step[1], y + step[2]
                local color, j = px.get(body, u, v), v * w + u + 1
                if color ~= 0 and not isDone[j] then
                    local price = direction > 4 and 1.5 or 1
                    if dark[j] and not dark[i] then
                        price = price + 2.5
                    elseif not dark[j] and not dark[i] then
                        price = price + min(3, px.dist(body[i], color) / 28)
                    end
                    local away = px.segdist(u, v, seed.path) / seedRadius(seed, u, v)
                    offer(cost + price * (1 + 2.2 * max(0, away - 1)), j, number)
                end
            end
        end
    end
    return reached
end

-- Joins crumbs to their neighbours, so every part is one clean piece.
local function tidy(figure, labels)
    local w, h = figure.w, figure.h
    -- Gives a piece the label that most of its neighbours have.
    local function join(piece, own)
        local votes, best = {}, nil
        for _, i in ipairs(piece) do
            local x, y = (i - 1) % w, (i - 1) // w
            for _, step in ipairs(px.N4) do
                local label = px.get(labels, x + step[1], y + step[2])
                if label > 0 and label ~= own then
                    votes[label] = (votes[label] or 0) + 1
                end
            end
        end
        for part = 1, #M.info do
            if votes[part] and votes[part] > (votes[best] or 0) then
                best = part
            end
        end
        for _, i in ipairs(best and piece or {}) do
            labels[i] = best
        end
    end
    for _ = 1, 3 do
        local unlabelled = px.comps(w, h, function(i)
            return labels[i] < 0
        end)
        for _, piece in ipairs(unlabelled) do
            join(piece)
        end
        for part = 1, #M.info do
            local pieces = px.comps(w, h, function(i)
                return labels[i] == part
            end)
            local main = #(largest(pieces) or {})
            for _, piece in ipairs(pieces) do
                if #piece < main * (part == M.WEAPON and 0.12 or 0.4) or #piece < 3 then
                    join(piece, part)
                end
            end
        end
    end
    for i = 1, w * h do
        if figure.body[i] ~= 0 and labels[i] <= 0 then
            labels[i] = M.TORSO
        end
    end
end

-- People

-- Finds the feet, the height, the neck, and the hips. Adds them to the proposal P, with some measurements that the
-- later steps need: `P.core` marks the solid middle of the body, and `P.weaponMask` the pixels near the weapon.
local function measure(figure, P, bulk, box, body)
    local w, dark = figure.w, figure.dark
    local core = P.core
    local rows = px.box(P.corePixels, w)

    -- The feet are the lowest row with something wide enough that isn't the weapon.
    local foot = rows.y1
    for y = rows.y1, box.y1 do
        for _, run in ipairs(runsInRow(figure, y, P.weaponMask)) do
            if run[2] > run[1] then
                foot = y
            end
        end
    end
    -- The head sits over the body, so a raised fist or a tall staff to one side doesn't count.
    local top = rows.y1
    for _, i in ipairs(P.corePixels) do
        local x = (i - 1) % w
        if x >= floor(bulk.x - bulk.height * 0.13) and x <= floor(bulk.x + bulk.height * 0.13) then
            top = min(top, (i - 1) // w)
        end
    end
    top = max(box.y0, top - 1)
    local height = foot - top + 1
    -- From 0 for a tall figure in the style of a 64-pixel sprite, to 1 for a big-headed one in 32 pixels.
    local chibi = max(0, min(1, (31 - height) / 10))

    -- The body's middle column over a range of rows.
    local middles = {}
    for y = top, foot do
        local columns = {}
        for x = 0, w - 1 do
            if core[y * w + x + 1] and abs(x - bulk.x) < bulk.height * 0.34 then
                columns[#columns + 1] = x
            end
        end
        middles[y] = median(columns)
    end
    local function axis(from, to)
        local columns = {}
        for y = floor(from), floor(to) do
            columns[#columns + 1] = middles[y]
        end
        return median(columns) or (box.x0 + box.x1) / 2
    end

    -- The neck is the row with the highest score for the head's usual share of the height, a narrow and dark row, and
    -- the chin.
    local usual = height * lerp(0.24, 0.43, chibi)
    local headX, halfHead = axis(top, top + usual * 0.8), height * 0.16
    local chin, faceRows = nil, {}
    for y = top, min(foot, floor(top + usual * 1.5)) do
        for x = floor(headX - halfHead), floor(headX + halfHead) do
            if M.skin(px.get(figure.body, x, y)) then
                faceRows[#faceRows + 1] = y
            end
        end
    end
    for _, y in ipairs(#faceRows >= 4 and faceRows or {}) do
        if y <= (chin or y) + 1 then
            chin = y
        else
            break
        end
    end
    local neck, best = floor(top + usual), math.huge
    for y = floor(top + usual * 0.72), floor(top + usual * 1.3) do
        local count, darkCount, half = 0, 0, floor(halfHead)
        for x = floor(headX - half), floor(headX + half) do
            if px.get(figure.body, x, y) ~= 0 then
                count = count + 1
                darkCount = darkCount + (dark[y * w + x + 1] and 1 or 0)
            end
        end
        local score = count / (2 * half + 1)
            - 0.8 * darkCount / max(1, count)
            + 1.6 * abs(y - (top + usual)) / usual
            + ((chin and abs(chin + 1 - y) <= 1) and -0.35 or 0)
        if score < best then
            neck, best = y, score
        end
    end

    -- Climb from the feet through the gap between the legs. A dark seam counts as half a gap when the legs touch.
    local middle = axis(neck + 1, neck + height * 0.25)
    P.legRuns = {}
    for y = foot, floor(foot - height * 0.45), -1 do
        P.legRuns[y] = {}
        for _, run in ipairs(runsInRow(figure, y, P.weaponMask)) do
            if run[2] > middle - height * 0.33 and run[1] < middle + height * 0.33 and run[2] > run[1] then
                table.insert(P.legRuns[y], run)
            end
        end
    end
    local function findGap(y, near)
        local runs, gap = P.legRuns[y], nil
        for n = 1, #runs - 1 do
            local x, width = (runs[n][2] + runs[n + 1][1]) / 2, runs[n + 1][1] - runs[n][2]
            if abs(x - middle) < height * 0.2 and (not gap or width > gap.width) then
                gap = { x = x, width = width }
            end
        end
        if gap then
            return gap
        end
        for x = floor(middle - height * 0.13), floor(middle + height * 0.13) do
            local i = y * w + x + 1
            local isSeam = dark[i]
                and not (dark[i - 1] and dark[i + 1])
                and not dark[i - 2]
                and not dark[i + 2]
                and px.get(figure.body, x - 3, y) ~= 0
                and px.get(figure.body, x + 3, y) ~= 0
            local aim = near or middle
            if isSeam and (not near or abs(x - near) <= 1.6) and (not gap or abs(x - aim) < abs(gap.x - aim)) then
                gap = { x = x, width = 0 }
            end
        end
        return gap
    end
    local gaps, lowGaps, gapTop, gapX = 0, 0, nil, nil
    for y = foot, floor(foot - height * 0.42), -1 do
        local gap = findGap(y, gapX)
        if gap and (not gapX or abs(gap.x - gapX) < height * 0.12) then
            gaps = gaps + (gap.width > 0 and 1 or 0.5)
            if gap.width > 0 and y > foot - height * 0.16 then
                lowGaps = lowGaps + 1
            end
            gapTop, gapX = y, gapX and (gapX * 0.6 + gap.x * 0.4) or gap.x
        elseif gaps >= 2 and gapTop - y > 2 then
            break
        end
    end

    P.isRobe = body == "robe"
    if body == "auto" and lowGaps < (height < 27 and 1 or 2) then
        P.isRobe = gaps < max(2, height * 0.07) or gaps / (foot - gapTop + 1) < 0.25
    end
    P.hip = floor(foot - height * lerp(0.42, 0.27, chibi))
    if gapTop and not P.isRobe then
        P.hip = max(floor(foot - height * 0.5), min(P.hip, gapTop - 1))
    end
    P.height, P.top, P.neck, P.foot, P.axis, P.chibi = height, top, neck, foot, middle, chibi
    P.headX, P.headHeight, P.legGapX = headX, neck - top, gapX or middle
    P.skirtAxis = axis(P.hip, foot)
    P.halfShoulders = height * lerp(0.105, 0.17, chibi)
    P.shoulderY = neck + height * lerp(0.055, 0.05, chibi)
    P.armLength = height * lerp(0.36, 0.3, chibi)
end

-- Finds the weapon's business end, and the place on its line where a hand most likely holds it. Sets `P.weaponLine`
-- from the butt to the tip, `P.grip`, and `P.side`, which is 1 for a weapon at the front and -1 behind.
local function findGrip(figure, P, line)
    local w, body, core = figure.w, figure.body, P.core
    local axis, height = P.axis, P.height
    local function isCore(x, y)
        return core[px.round(y) * w + px.round(x) + 1]
    end

    -- The business end is far from the chest, and looks heavy.
    local chest = { axis, P.neck + height * 0.2 }
    local function heaviness(spot)
        local total, reach = 0, height * 0.14
        for y = floor(spot[2] - reach), floor(spot[2] + reach) do
            for x = floor(spot[1] - reach), floor(spot[1] + reach) do
                local color = px.get(body, x, y)
                if color ~= 0 and not core[y * w + x + 1] then
                    total = total + (isMetal(color) and 1.6 or 0.6)
                end
            end
        end
        return total
    end
    local butt, tip = line.a, line.b
    local buttScore, tipScore = distance(butt, chest), distance(tip, chest)
    if P.kind ~= "blade" then
        buttScore = buttScore + heaviness(butt) * 0.35
        tipScore = tipScore + heaviness(tip) * 0.35
    end
    if buttScore > tipScore then
        butt, tip = tip, butt
    end

    local length = distance(butt, tip)
    local function along(step)
        local t = step / length
        return butt[1] + (tip[1] - butt[1]) * t, butt[2] + (tip[2] - butt[2]) * t
    end
    -- The hand is near where the weapon leaves the body.
    local exit = 0
    for step = 0, floor(length) do
        if isCore(along(step)) then
            exit = step
        end
    end
    if exit > length * 0.75 then
        exit = floor(length * 0.5)
    end
    local best = math.huge
    for step = 0, floor(length) do
        local x, y = along(step)
        for _, side in ipairs({ 1, -1 }) do
            local reach = distance({ x, y }, { axis + side * P.halfShoulders, P.shoulderY })
            local out, tipOut = side * (x - axis), side * (tip[1] - axis)
            local score = abs(reach - 0.72 * P.armLength) / P.armLength * 6
                + (y < P.neck - 1 and 2 or 0)
                + (out < -1 and 3 or 0)
                + (tipOut < 0 and 1 or 0)
            score = score + abs(step - exit) * (P.kind == "blade" and 0.5 or 0.12)
            score = score - (M.skin(px.get(body, px.round(x), px.round(y))) and 1 or 0)
            score = score + ((tipOut > height * 0.2 and out < 1) and 4 or 0)
            score = score + (isCore(x, y) and 0 or 0.4)
            if score < best then
                best, P.grip, P.side = score, { x, y }, side
            end
        end
    end
    P.weaponLine, P.tip = { butt, tip }, tip
end

-- A bow is held at chest height, on its side nearest the body.
local function findBowGrip(figure, P)
    local best = math.huge
    P.side = (P.bow.x0 + P.bow.x1) / 2 > P.axis and 1 or -1
    for _, i in ipairs(P.bow.pixels) do
        local spot = px.spot(i, figure.w)
        local score = abs(spot[2] - (P.shoulderY + P.height * 0.06)) + 0.25 * abs(spot[1] - P.axis)
        if score < best then
            best, P.grip = score, spot
        end
    end
end

-- Finds an empty hand on one side: skin, or whatever reaches furthest from the shoulder.
local function findHand(figure, P, side)
    local w, best, hand = figure.w, nil, nil
    local shoulder = { P.axis + side * P.halfShoulders, P.shoulderY }
    for y = floor(P.shoulderY + P.height * 0.08), floor(min(P.foot - 2, P.hip + P.height * 0.1)) do
        for x = 0, w - 1 do
            local i, out = y * w + x + 1, side * (x - P.axis)
            local reach = distance({ x, y }, shoulder)
            if
                figure.body[i] ~= 0
                and not P.weaponMask[i]
                and out > P.halfShoulders * 0.3
                and reach <= P.armLength * 1.15
            then
                local score = (M.skin(figure.body[i]) and 1.6 or 0)
                    + 1.2 * min(1, reach / P.armLength)
                    + 0.5 * out / P.armLength
                    - (figure.dark[i] and 0.5 or 0)
                    + (P.core[i] and 0 or 0.2)
                if not best or score > best then
                    best, hand = score, { x, y }
                end
            end
        end
    end
    return hand or { P.axis + side * (P.halfShoulders + 1), P.shoulderY + P.armLength * 0.8 }
end

-- Bends the arm to the side that keeps it over the drawing.
local function findElbow(figure, P, shoulder, hand)
    local bone = max(P.armLength, distance(shoulder, hand) * 1.02) / 2
    local best, elbow
    for _, bend in ipairs({ 1, -1 }) do
        local candidate, score = px.ik(shoulder, hand, bone, bone, bend), 0
        local function count(x, y)
            if px.get(figure.body, x, y) ~= 0 then
                score = score + 1 + (abs(x - P.axis) > P.halfShoulders and 0.3 or 0)
            else
                score = score - 1.5
            end
        end
        px.line(shoulder, candidate, count)
        px.line(candidate, hand, count)
        if not best or score > best then
            best, elbow = score, candidate
        end
    end
    return elbow
end

-- Follows the middle of one leg down to its foot. `side` is 1 for the front leg, or -1. Returns its path and its
-- radius.
local function findLeg(P, side)
    local path = { { P.axis + side * P.halfShoulders * 0.5, P.hip } }
    local width, count, split = 0, 0, floor(P.legGapX)
    for y = P.hip + 1, P.foot do
        local widest
        for _, run in ipairs(P.legRuns[y] or {}) do
            local first = max(run[1], floor(P.axis - P.height * 0.26), side > 0 and split + 1 or run[1])
            local last = min(run[2], floor(P.axis + P.height * 0.26), side > 0 and run[2] or split)
            if last >= first and (not widest or last - first > widest[2] - widest[1]) then
                widest = { first, last }
            end
        end
        if widest then
            width, count = width + widest[2] - widest[1] + 1, count + 1
            if (y - P.hip) % 3 == 0 or y == P.foot then
                path[#path + 1] = { (widest[1] + widest[2]) / 2, y }
            end
        end
    end
    if #path == 1 then
        path[2] = { P.axis + side * P.halfShoulders * 0.6, P.foot - 1 }
    end
    return path, count > 0 and min(P.height * 0.13, max(1.6, width / count / 2)) or P.height * 0.06
end

-- Plants the seeds of a person. The first two are always the head and the torso.
local function plantSeeds(figure, P, line)
    local axis, neck, hip, halfShoulders = P.axis, P.neck, P.hip, P.halfShoulders
    local headPath = { { P.headX, P.top + P.headHeight * 0.35 }, { P.headX, P.top + P.headHeight * 0.7 } }
    local seeds = {
        { part = M.HEAD, path = headPath, radius = P.headHeight * 0.55 },
        {
            part = M.TORSO,
            path = { { axis, neck + 2 }, { (axis + P.legGapX) / 2, hip - 1 } },
            radius = halfShoulders * 1.05,
        },
    }
    local armRadius = lerp(P.height * 0.05, P.height * 0.075, P.chibi)
    for _, side in ipairs({ P.side, -P.side }) do
        local isWeaponArm = side == P.side
        local shoulder = { axis + side * halfShoulders, P.shoulderY }
        local hand = isWeaponArm and P.grip or findHand(figure, P, side)
        seeds[#seeds + 1] = {
            part = isWeaponArm and M.ARM or M.OFFARM,
            path = { shoulder, findElbow(figure, P, shoulder, hand), hand },
            radius = armRadius,
            cost = 0.5,
        }
    end
    if P.isRobe then
        seeds[2].path = { { axis, neck + 2 }, { axis, hip }, { P.skirtAxis, P.foot - 1 } }
        seeds[2].radiusAt = function(_, y)
            return lerp(halfShoulders, halfShoulders * 1.9, (y - neck) / (P.foot - neck))
        end
    else
        for _, leg in ipairs({ { M.LEGF, 1 }, { M.LEGB, -1 } }) do
            local path, radius = findLeg(P, leg[2])
            seeds[#seeds + 1] = { part = leg[1], path = path, radius = radius }
        end
    end

    if line then
        local pixels, radius = {}, P.kind == "blade" and lerp(3, 2.2, P.chibi) or 1.8
        for _, i in ipairs(line.seeds) do
            if P.kind ~= "blade" or not P.core[i] then
                pixels[#pixels + 1] = i
            end
        end
        local seed = { part = M.WEAPON, path = P.weaponLine, radius = radius, pixels = pixels }
        if P.kind == "axe" or P.kind == "staff" or P.kind == "auto" then
            -- The head of the weapon is wider than its shaft.
            local headRadius = P.height * (P.kind == "axe" and 0.26 or 0.13)
            seed.radiusAt = function(x, y)
                return distance({ x, y }, P.tip) < headRadius * 1.3 and headRadius or radius
            end
        end
        seeds[#seeds + 1] = seed
    elseif P.bow then
        local x = (P.bow.x0 + P.bow.x1) / 2
        seeds[#seeds + 1] = {
            part = M.WEAPON,
            pixels = P.bow.pixels,
            path = { { x, P.bow.y0 }, { x, P.bow.y1 } },
            radius = max(2, (P.bow.x1 - P.bow.x0) / 2),
        }
    end
    return seeds
end

-- Picks the part that a leftover piece most likely is, from its place, its size, and its shape. Returns nil for a
-- crumb.
local function guessLeftover(P, piece, w)
    local box, x, y = px.box(piece, w), 0, 0
    for _, i in ipairs(piece) do
        x, y = x + (i - 1) % w, y + (i - 1) // w
    end
    local height, width = box.y1 - box.y0 + 1, box.x1 - box.x0 + 1
    local out, tall, y0 = x / #piece - P.axis, height / P.height, y / #piece
    local isBehind = out * P.side < 0
    if #piece < P.height * 0.35 then
        return nil
    elseif y0 < P.neck + P.height * 0.12 and abs(out) > P.height * 0.24 and #piece > P.height * 0.45 then
        return isBehind and M.CAPE or nil
    elseif y0 < P.neck then
        return M.HEAD
    elseif tall > 0.3 and box.y1 > P.hip and box.y0 < P.hip + P.height * 0.08 then
        return M.CAPE
    elseif y0 > P.hip and #piece / (width * height) < 0.5 and max(width, height) - 1 > P.height * 0.2 then
        return M.TAIL
    elseif y0 > P.hip - P.height * 0.02 then
        return M.CAPE
    end
    return (isBehind or tall > 0.2) and M.ITEM or nil
end

-- Runs a cape on through its own colours, up to the body.
local function growCape(figure, P, labels, piece)
    local w, body, dark = figure.w, figure.body, figure.dark
    local colors, x = {}, 0
    for _, i in ipairs(piece) do
        x = x + (i - 1) % w
        if not dark[i] then
            colors[body[i]] = true
        end
    end
    local side = x / #piece > P.axis and 1 or -1
    local next = 1
    while piece[next] do
        local i = piece[next]
        next = next + 1
        for _, step in ipairs(px.N4) do
            local u, v = (i - 1) % w + step[1], (i - 1) // w + step[2]
            local label, j = px.get(labels, u, v), v * w + u + 1
            if
                label > 0
                and label ~= M.CAPE
                and label ~= M.WEAPON
                and label ~= M.ARM
                and (colors[body[j]] or (dark[j] and not dark[i]))
                and not M.skin(body[j])
                and side * (u - P.axis) > P.halfShoulders * 1.15
            then
                labels[j] = M.CAPE
                piece[#piece + 1] = j
            end
        end
    end
end

local function sortLeftovers(figure, P, labels)
    local pieces = px.comps(figure.w, figure.h, function(i)
        return labels[i] == LEFTOVER
    end)
    for _, piece in ipairs(pieces) do
        local part = guessLeftover(P, piece, figure.w)
        for _, i in ipairs(piece) do
            labels[i] = part or CRUMB
        end
        if part == M.CAPE then
            growCape(figure, P, labels, piece)
        end
    end
end

-- Labels anything thin on the weapon's own line as weapon, even past the head. Returns whether it found any.
local function followWeapon(figure, P, labels, headPath)
    local butt, tip, found = P.weaponLine[1], P.weaponLine[2], false
    local length = max(1, distance(butt, tip))
    local acrossX, acrossY = -(tip[2] - butt[2]) / length, (tip[1] - butt[1]) / length
    for i = 1, figure.w * figure.h do
        local label, x, y = labels[i], (i - 1) % figure.w, (i - 1) // figure.w
        if
            (label == M.HEAD or label == M.CAPE or label == LEFTOVER)
            and not P.core[i]
            and not M.skin(figure.body[i])
            and abs((x - butt[1]) * acrossX + (y - butt[2]) * acrossY) <= 2
            and px.segdist(x, y, headPath) > P.headHeight * 0.6
            and abs(x - P.axis) > P.halfShoulders
        then
            labels[i], found = M.WEAPON, true
        end
    end
    return found
end

-- Drops the weapon's pieces that lie on the body, unless one of its ends is on them.
local function dropFalseWeapon(figure, P, labels, isFollowed)
    local w = figure.w
    local pieces = px.comps(w, figure.h, function(i)
        return labels[i] == M.WEAPON
    end)
    for _, piece in ipairs(pieces) do
        local free, hasEnd = (#piece >= 5 and isFollowed) and 0.1 or 0, false
        for _, i in ipairs(piece) do
            local x, y = (i - 1) % w, (i - 1) // w
            free = free + (P.core[i] and 0 or 1)
            for _, finish in ipairs(P.weaponLine) do
                hasEnd = hasEnd or (abs(x - finish[1]) < 2 and abs(y - finish[2]) < 2)
            end
        end
        if not hasEnd and free < #piece * 0.5 and #piece < P.height then
            for _, i in ipairs(piece) do
                labels[i] = CRUMB
            end
        end
    end
end

-- Guesses the kind of weapon from its shape and its colours.
local function guessKind(figure, P, line, labels)
    if not line then
        return "unarmed"
    end
    local count, metalCount, wideCount = 0, 0, 0
    for i = 1, figure.w * figure.h do
        if labels[i] == M.WEAPON and not figure.dark[i] then
            local fromLine = px.segdist((i - 1) % figure.w, (i - 1) // figure.w, P.weaponLine)
            count = count + 1
            metalCount = metalCount + (isMetal(figure.body[i]) and 1 or 0)
            wideCount = wideCount + (fromLine > 3.2 and 1 or 0)
        end
    end
    if wideCount > count * 0.28 then
        return "axe"
    elseif metalCount > count * 0.6 and line.length < P.height * 0.95 then
        return "blade"
    elseif line.length > P.height * 0.6 then
        local isUpright = abs(P.weaponLine[2][1] - P.weaponLine[1][1]) < line.length * 0.2
        return isUpright and metalCount < count * 0.3 and "staff" or "spear"
    end
    return "blade"
end

local function proposePerson(figure, box, kind, body)
    local w, h = figure.w, figure.h
    local boxHeight = box.y1 - box.y0 + 1

    -- The bulk is the largest thick piece. It gives a first idea of the body, before the weapon is known.
    local thick = thickPixels(figure, max(1, px.round(min(boxHeight, 50) * 0.05)))
    local bulkPixels = largest(px.comps(w, h, function(i)
        return thick[i]
    end))
    local NO_BODY = "No body found. Check the layer, and the selection if there is one."
    if not bulkPixels then
        return nil, NO_BODY
    end
    local bulkBox, columns = px.box(bulkPixels, w), {}
    for _, i in ipairs(bulkPixels) do
        columns[#columns + 1] = (i - 1) % w
    end
    local bulk = {
        pixels = bulkPixels,
        thick = thick,
        x = median(columns),
        top = bulkBox.y0,
        bottom = bulkBox.y1,
        height = bulkBox.y1 - bulkBox.y0 + 1,
    }

    local line, bow, axeMask
    line, bow, kind, axeMask = findWeapon(figure, kind, bulk, boxHeight)
    local P = { type = "humanoid", kind = kind, bow = bow, weaponMask = {}, core = {} }
    for i = 1, w * h do
        if line and figure.body[i] ~= 0 then
            local fromLine = px.segdist((i - 1) % w, (i - 1) // w, { line.a, line.b })
            P.weaponMask[i] = fromLine <= 2.2
        end
    end
    for _, i in ipairs(bow and bow.pixels or {}) do
        P.weaponMask[i] = true
    end
    P.corePixels = largest(px.comps(w, h, function(i)
        return thick[i] and not axeMask[i] and not (bow and P.weaponMask[i])
    end))
    if not P.corePixels then
        return nil, NO_BODY
    end
    for _, i in ipairs(P.corePixels) do
        P.core[i] = true
    end

    measure(figure, P, bulk, box, body)
    if line then
        findGrip(figure, P, line)
    elseif bow then
        findBowGrip(figure, P)
    end
    if P.grip and abs(P.grip[1] - P.axis) > 1 then
        P.side = P.grip[1] > P.axis and 1 or -1
    end
    P.side = P.side or 1

    local seeds = plantSeeds(figure, P, line)
    local reached, labels = grow(figure, seeds), px.new(w, h)
    for i = 1, w * h do
        if figure.body[i] ~= 0 then
            local x, y, seed = (i - 1) % w, (i - 1) // w, seeds[reached[i] or 2]
            local limit = seedRadius(seed, x, y) * (seed.part == M.HEAD and 1.4 or 1.75) + 1.2
            labels[i] = px.segdist(x, y, seed.path) > limit and LEFTOVER or seed.part
        end
    end
    local isFollowed = line and followWeapon(figure, P, labels, seeds[1].path)
    -- Whatever is low and wide of the face is a shoulder.
    local halfHead = max(P.headHeight * 0.62, P.halfShoulders * 0.9)
    for i = 1, w * h do
        local x, y = (i - 1) % w, (i - 1) // w
        local isLow = y > P.top + P.headHeight * 0.62
        if labels[i] == M.HEAD and isLow and abs(x - P.headX) > halfHead + (P.neck - y) * 0.35 then
            labels[i] = (x > P.axis) == (P.side > 0) and M.ARM or M.OFFARM
        end
    end
    sortLeftovers(figure, P, labels)
    tidy(figure, labels)
    if line then
        dropFalseWeapon(figure, P, labels, isFollowed)
        tidy(figure, labels)
    end

    P.labels = labels
    if P.isRobe then
        P.type = "robe"
    end
    if kind == "auto" then
        P.kind = guessKind(figure, P, line, labels)
    end
    return P
end

-- Four-legged bodies

-- Finds up to four feet, from left to right: runs in the lowest rows, joined from row to row.
local function findFeet(figure, box, belly)
    local width, height = box.x1 - box.x0 + 1, box.y1 - box.y0 + 1
    local feet = {}
    for y = box.y1, floor(lerp(box.y1, belly, height < 26 and 0.95 or 0.6)), -1 do
        for _, run in ipairs(runsInRow(figure, y)) do
            local x, foot = (run[1] + run[2]) / 2, nil
            if run[2] - run[1] < width * 0.3 then
                for _, known in ipairs(feet) do
                    if x >= known.x0 - 1 and x <= known.x1 + 1 then
                        foot = known
                    end
                end
                if foot then
                    foot.rows, foot.top = foot.rows + 1, { x, y }
                    foot.x0, foot.x1 = min(foot.x0, run[1]), max(foot.x1, run[2])
                else
                    feet[#feet + 1] = { sole = { x, y }, top = { x, y }, x0 = run[1], x1 = run[2], rows = 1 }
                end
            end
        end
    end
    table.sort(feet, function(a, b)
        return a.rows == b.rows and a.sole[1] < b.sole[1] or a.rows > b.rows
    end)
    local kept = {}
    for n = 1, min(4, #feet) do
        if feet[n].rows >= (height < 26 and 1 or 2) then
            kept[#kept + 1] = feet[n]
        end
    end
    table.sort(kept, function(a, b)
        return a.sole[1] < b.sole[1]
    end)
    return kept
end

local function proposeBeast(figure, box)
    local w, h, body = figure.w, figure.h, figure.body
    local width, height = box.x1 - box.x0 + 1, box.y1 - box.y0 + 1
    local thick = thickPixels(figure, max(2, floor(height * 0.1)))
    local trunk = largest(px.comps(w, h, function(i)
        return thick[i]
    end))
    -- A body without a thick piece is odd enough that its whole width stands in for the trunk.
    local trunkBox = px.box(trunk or {}, w) or box
    local x0, x1 = trunkBox.x0, trunkBox.x1

    -- The belly is the lowest row in the middle third, and the back is the highest.
    local bottoms, tops = {}, {}
    for x = floor(lerp(x0, x1, 0.35)), floor(lerp(x0, x1, 0.65)) do
        for y = box.y1, box.y0, -1 do
            if px.get(body, x, y) ~= 0 then
                bottoms[#bottoms + 1] = y
                break
            end
        end
    end
    table.sort(bottoms)
    local belly = bottoms[max(1, floor(#bottoms * 0.3))] or floor(lerp(box.y0, box.y1, 0.65))
    belly = min(belly, floor(box.y1 - height * 0.2))
    for x = floor(lerp(x0, x1, 0.3)), floor(lerp(x0, x1, 0.6)) do
        for y = box.y0, box.y1 do
            if thick[y * w + x + 1] then
                tops[#tops + 1] = y
                break
            end
        end
    end
    local back = median(tops) or box.y0
    local middle = (back + belly) / 2

    -- The head is the mass at the front, above the belly.
    local headX, headY, count = 0, 0, 0
    for i = 1, w * h do
        local x, y = (i - 1) % w, (i - 1) // w
        if body[i] ~= 0 and x > lerp(box.x0, box.x1, 0.8) and y < belly then
            headX, headY, count = headX + x, headY + y, count + 1
        end
    end
    if count > 0 then
        headX, headY = headX / count, headY / count
    else
        headX, headY = box.x1, middle
    end
    local shoulderX, rumpX = lerp(x0, x1, 0.74), lerp(x0, x1, 0.16)
    local seeds = {
        {
            part = M.TORSO,
            path = { { lerp(x0, x1, 0.12), middle }, { shoulderX, middle } },
            radius = (belly - back) / 2 + 1,
        },
        {
            part = M.HEAD,
            path = { { lerp(shoulderX, headX, 0.75), lerp(middle, headY, 0.75) }, { headX, headY } },
            radius = height * 0.17,
        },
    }

    local front, hind = {}, {}
    for _, foot in ipairs(findFeet(figure, box, belly)) do
        table.insert(foot.top[1] > (x0 + x1) / 2 and front or hind, foot)
    end
    local function plantLeg(part, foot, hipX)
        if foot then
            seeds[#seeds + 1] = {
                part = part,
                path = { { lerp(foot.top[1], hipX, 0.3), belly + 1 }, foot.top, foot.sole },
                radius = max(1.5, height * 0.07),
            }
        end
    end
    plantLeg(M.LEGF, front[2] or front[1], shoulderX)
    plantLeg(M.LEGB, front[2] and front[1], shoulderX)
    plantLeg(M.HINDF, hind[1], rumpX)
    plantLeg(M.HINDB, hind[2], rumpX)

    -- Whatever is left over at the rear is tail.
    local reached, labels = grow(figure, seeds), px.new(w, h)
    for i = 1, w * h do
        if body[i] ~= 0 then
            local x, y, seed = (i - 1) % w, (i - 1) // w, seeds[reached[i] or 1]
            local isFar = px.segdist(x, y, seed.path) > seed.radius * 1.8 + 1
            labels[i] = isFar and x < lerp(x0, x1, 0.3) and LEFTOVER or seed.part
        end
    end
    local pieces = px.comps(w, h, function(i)
        return labels[i] == LEFTOVER
    end)
    for _, piece in ipairs(pieces) do
        for _, i in ipairs(piece) do
            labels[i] = #piece > height * 0.3 and M.TAIL or CRUMB
        end
    end
    -- The rear columns that are thinner than the trunk are tail too.
    local trunkHeight = belly - back + 1
    local rear = hind[1] and min(hind[1].x0, hind[2] and hind[2].x0 or math.huge) or box.x0
    local lastTail = box.x0 - 1
    for x = box.x0, floor(lerp(box.x0, box.x1, 0.4)) do
        local rows = 0
        for y = box.y0, box.y1 do
            local i = y * w + x + 1
            if body[i] ~= 0 and labels[i] ~= M.HINDF and labels[i] ~= M.HINDB then
                rows = rows + 1
            end
        end
        if rows >= trunkHeight * 0.62 and x >= rear - trunkHeight * 0.35 then
            break
        end
        lastTail = x
    end
    if lastTail - box.x0 >= width * 0.07 then
        for i = 1, w * h do
            if (i - 1) % w <= lastTail and labels[i] == M.TORSO then
                labels[i] = M.TAIL
            end
        end
    end
    tidy(figure, labels)
    return { type = "beast", kind = "beast", labels = labels, axis = (x0 + x1) / 2 }
end

-- Proposes a part for every pixel of a figure that faces right. `options.weapon` is auto, blade, axe, spear, bow,
-- staff, or unarmed, and `options.body` is auto, humanoid, robe, or beast. Returns the labels, the type of body, the
-- kind of weapon, the middle column, and for a person its other measurements. Without a body, it returns nil and a
-- message.
function M.propose(figure, options)
    local x0, y0, x1, y1 = px.bounds(figure.body)
    local box, body = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }, options.body or "auto"
    if body == "beast" or (body == "auto" and isFourLegged(figure, box)) then
        return proposeBeast(figure, box)
    end
    return proposePerson(figure, box, options.weapon or "auto", body)
end

return M
