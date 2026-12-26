-- Turns a labelled still into posed frames.
-- Real pixels move in whole steps. Turned limbs are rebuilt from their own colours with a fresh line round them.
--
-- The figure faces right here. These short names run through the file.
--
--   R        The rig that `build` makes from one still, on a canvas W by H with a margin on every side.
--   J        Its joints and measurements, from `joints`.
--   p        One pose, from motion.lua.
--   L        One frame's layers, as an image for each part.
-- A joint or a point is {x, y}. Pixels are indexed as pixels.lua describes.

local parts = require("parts")
local px = require("pixels")

local M = {}

local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt
local round = px.round

local HEAD, TORSO, ARM, OFFARM = parts.HEAD, parts.TORSO, parts.ARM, parts.OFFARM
local LEGF, LEGB, HINDF, HINDB = parts.LEGF, parts.LEGB, parts.HINDF, parts.HINDB
local WEAPON, CAPE, TAIL, ITEM = parts.WEAPON, parts.CAPE, parts.TAIL, parts.ITEM

-- The effects and the white sticker outline that some sprites have are layers too, after the body parts.
M.EFFECTS, M.STICKER = #parts.info + 1, #parts.info + 2

-- The parts from bottom to top.
M.order = { CAPE, TAIL, HINDB, LEGB, HINDF, LEGF, TORSO, HEAD, OFFARM, ITEM, M.EFFECTS, WEAPON, ARM }

M.names = { [M.EFFECTS] = "Swing and effects", [M.STICKER] = "White outline" }
for part, info in ipairs(parts.info) do
    M.names[part] = info.name
end

local function distance(a, b)
    return sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2)
end

-- The average place of a list of pixels, or nil for an empty list.
local function mean(list, w)
    if #list == 0 then
        return nil
    end
    local x, y = 0, 0
    for _, i in ipairs(list) do
        x = x + (i - 1) % w
        y = y + (i - 1) // w
    end
    return { x / #list, y / #list }
end

-- The pixels of a list that lie within `reach` of a point.
local function within(list, w, point, reach)
    local near = {}
    for _, i in ipairs(list) do
        if distance(px.spot(i, w), point) < reach then
            near[#near + 1] = i
        end
    end
    return near
end

-- Joints from the painted parts

-- The pixels of `part` that touch `other`.
local function touching(J, labels, part, other)
    local w, found = labels.w, {}
    for _, i in ipairs(J.pixels[part]) do
        for _, j in ipairs({ i - 1, i + 1, i - w, i + w }) do
            if labels[j] == other then
                found[#found + 1] = i
                break
            end
        end
    end
    return found
end

-- Finds an arm's shoulder, elbow, and hand. `held` is the part that its hand holds.
local function armJoints(J, labels, part, held)
    local w, arm = labels.w, J.pixels[part]
    if #arm < 5 then
        return nil
    end
    local side = mean(arm, w)[1] >= J.axis and 1 or -1

    -- The shoulder is the end nearest the corner of the torso.
    local corner = { J.axis + side * J.halfShoulders * 0.8, J.neck + 1 }
    local start, nearest = arm[1], math.huge
    for _, i in ipairs(arm) do
        local d = distance(px.spot(i, w), corner)
        if d < nearest then
            start, nearest = i, d
        end
    end
    local reach, around = max(1.6, J.height * 0.055), {}
    for _, i in ipairs(arm) do
        if distance(px.spot(i, w), px.spot(start, w)) <= reach then
            around[#around + 1] = i
        end
    end
    local shoulder = mean(around, w)

    -- Walk outwards through the arm from the shoulder, and count the steps to each pixel.
    local steps, walked, next = { [start] = 0 }, { start }, 1
    while walked[next] do
        local i = walked[next]
        next = next + 1
        local x, y = (i - 1) % w, (i - 1) // w
        for _, step in ipairs(px.N8) do
            local u, v = x + step[1], y + step[2]
            local j = v * w + u + 1
            if u >= 0 and v >= 0 and u < w and v < labels.h and labels[j] == part and not steps[j] then
                steps[j] = steps[i] + 1
                walked[#walked + 1] = j
            end
        end
    end
    local length = steps[walked[#walked]]

    -- The hand is where the arm touches what it holds, or else its far end.
    local hand
    local contact = held and touching(J, labels, part, held) or {}
    if #contact > 0 then
        local furthest, last = 0, {}
        for _, i in ipairs(contact) do
            furthest = max(furthest, steps[i] or 0)
        end
        for _, i in ipairs(contact) do
            if (steps[i] or 0) >= furthest - J.height * 0.12 then
                last[#last + 1] = i
            end
        end
        hand = mean(last, w)
    else
        local last = {}
        for _, i in ipairs(walked) do
            if steps[i] >= length - max(1.5, J.height * 0.05) then
                last[#last + 1] = i
            end
        end
        hand = mean(last, w)
    end

    -- The elbow is halfway there.
    local toHand, middle = 0, {}
    for _, i in ipairs(walked) do
        if distance(px.spot(i, w), hand) < 1.6 then
            toHand = max(toHand, steps[i])
        end
    end
    if toHand < 2 then
        toHand = length
    end
    for _, i in ipairs(walked) do
        if abs(steps[i] - toHand / 2) <= 1 then
            middle[#middle + 1] = i
        end
    end
    local elbow = mean(middle, w) or { (shoulder[1] + hand[1]) / 2, (shoulder[2] + hand[2]) / 2 }
    if distance(shoulder, hand) < 1.5 then
        hand = { shoulder[1] + side * 1.5, shoulder[2] + J.height * 0.12 }
    end
    return { shoulder = shoulder, elbow = elbow, hand = hand }
end

-- Finds where the weapon is held, its business end, and its angle.
local function weaponJoints(J, labels)
    local w, weapon = labels.w, J.pixels[WEAPON]
    if #weapon <= 2 then
        return nil
    end
    local hand = J.weaponArm and J.weaponArm.hand or { J.axis, J.neck + J.height * 0.2 }
    local contact = J.weaponArm and touching(J, labels, WEAPON, ARM) or {}
    local atHand = within(contact, w, hand, J.height * 0.16)
    local grip = mean(#atHand > 0 and atHand or contact, w)
    if not grip then
        local nearest = math.huge
        for _, i in ipairs(weapon) do
            local d = distance(px.spot(i, w), hand)
            if d < nearest then
                grip, nearest = px.spot(i, w), d
            end
        end
    end

    -- The tip is the furthest pixel from the grip, and the butt is the furthest one on the other side.
    local tip, length = nil, -1
    for _, i in ipairs(weapon) do
        local d = distance(px.spot(i, w), grip)
        if d > length then
            tip, length = px.spot(i, w), d
        end
    end
    local butt, buttLength = nil, -1
    for _, i in ipairs(weapon) do
        local spot = px.spot(i, w)
        local along = (spot[1] - grip[1]) * (tip[1] - grip[1]) + (spot[2] - grip[2]) * (tip[2] - grip[2])
        local d = distance(spot, grip)
        if along < 0 and d > buttLength then
            butt, buttLength = spot, d
        end
    end
    -- A weapon held near its middle has two candidates for the business end: the one that points ahead, or else the
    -- heavier one.
    if butt and buttLength > length * 0.45 and #weapon > 6 then
        local reach, ahead = (length + buttLength) * 0.24, J.height * 0.12
        local tipMass, buttMass = #within(weapon, w, tip, reach), #within(weapon, w, butt, reach)
        local tipX, buttX = tip[1] - grip[1], butt[1] - grip[1]
        local buttLeads, tipLeads = buttX > ahead and tipX < -ahead, tipX > ahead and buttX < -ahead
        if buttLeads or (buttMass > tipMass * 1.12 and not tipLeads) then
            tip, length = butt, buttLength
        end
    end

    -- The angle follows the spread of all the pixels, so an axe head doesn't skew it.
    local middle = mean(weapon, w)
    local xx, xy, yy = 0, 0, 0
    for _, i in ipairs(weapon) do
        local x, y = (i - 1) % w - middle[1], (i - 1) // w - middle[2]
        xx = xx + x * x
        xy = xy + x * y
        yy = yy + y * y
    end
    local angle = 0.5 * math.atan(2 * xy, xx - yy)
    local ux, uy = math.cos(angle), math.sin(angle)
    if ux * (tip[1] - grip[1]) + uy * (tip[2] - grip[2]) < 0 then
        ux, uy = -ux, -uy
    end
    return { grip = grip, tip = tip, angle = math.deg(math.atan(uy, ux)), length = length, middle = middle }
end

-- Measures the figure and finds its joints. `moved` holds the joints that the user placed, and those win.
function M.joints(figure, labels, type, moved)
    local w, h = figure.w, figure.h
    local J = { pixels = {}, boxes = {} }
    for part = 1, #parts.info do
        J.pixels[part] = {}
    end
    for i = 1, w * h do
        if labels[i] > 0 then
            table.insert(J.pixels[labels[i]], i)
        end
    end
    for part = 1, #parts.info do
        J.boxes[part] = px.box(J.pixels[part], w)
    end

    local torso = J.boxes[TORSO] or J.boxes[HEAD] or { x0 = 0, y0 = 0, x1 = w - 1, y1 = h - 1 }
    local headTop = (J.boxes[HEAD] or torso).y0
    J.foot = -1
    for _, part in ipairs({ LEGF, LEGB, HINDF, HINDB, TORSO }) do
        J.foot = max(J.foot, J.boxes[part] and J.boxes[part].y1 or -1)
    end
    if type == "beast" then
        J.top = min(torso.y0, headTop)
        J.height = J.foot - J.top + 1
    else
        J.top = headTop
        J.height = max(8, J.foot - J.top + 1)
    end

    -- The neck is where the head meets the torso, and the hips are a little below the top of the legs.
    local seam, count = 0, 0
    for _, i in ipairs(J.pixels[HEAD]) do
        if labels[i + w] == TORSO then
            seam = seam + (i - 1) // w + 1
            count = count + 1
        end
    end
    J.neck = count > 0 and round(seam / count) or torso.y0
    local legTop = math.huge
    for _, part in ipairs({ LEGF, LEGB }) do
        legTop = min(legTop, J.boxes[part] and J.boxes[part].y0 or math.huge)
    end
    if legTop < math.huge then
        J.hip = max(J.neck + 2, min(torso.y1, round((legTop + min(torso.y1, legTop + 4)) / 2)))
    else
        J.hip = floor(J.neck + (J.foot - J.neck) * 0.42)
    end

    local columns = {}
    for _, i in ipairs(J.pixels[TORSO]) do
        if (i - 1) // w <= J.hip then
            columns[#columns + 1] = (i - 1) % w
        end
    end
    table.sort(columns)
    J.axis = columns[#columns // 2 + 1] or (torso.x0 + torso.x1) / 2
    J.halfShoulders = J.height * 0.12
    if #columns > 4 then
        J.halfShoulders = (columns[floor(#columns * 0.92)] - columns[max(1, floor(#columns * 0.08))]) / 2
    end
    J.halfShoulders = max(2, J.halfShoulders)

    J.weaponArm, J.otherArm = armJoints(J, labels, ARM, WEAPON), armJoints(J, labels, OFFARM, ITEM)
    J.weapon = weaponJoints(J, labels)

    moved = moved or {}
    if J.weaponArm then
        J.weaponArm.shoulder = moved.shoulder or J.weaponArm.shoulder
        J.weaponArm.elbow = moved.elbow or J.weaponArm.elbow
        J.weaponArm.hand = moved.hand or J.weaponArm.hand
    end
    if J.otherArm then
        J.otherArm.shoulder = moved.shoulder2 or J.otherArm.shoulder
        J.otherArm.hand = moved.hand2 or J.otherArm.hand
    end
    if J.weapon then
        J.weapon.grip = moved.hand or J.weapon.grip
        if moved.tip then
            J.weapon.tip = moved.tip
            J.weapon.angle = math.deg(math.atan(moved.tip[2] - J.weapon.grip[2], moved.tip[1] - J.weapon.grip[1]))
        end
    end
    if moved.neck then
        J.neck = round(moved.neck[2])
    end
    if moved.hip then
        J.hip = round(moved.hip[2])
    end
    return J
end

-- Building the rig

local function isDark(R, color)
    return color ~= 0 and px.lum(color) <= R.darkLimit
end

-- For each part, the parts that can lie in front of it in the still.
local function set(...)
    local members = {}
    for _, part in ipairs({ ... }) do
        members[part] = true
    end
    return members
end
local IN_FRONT = {
    [TORSO] = set(ARM, OFFARM, WEAPON, ITEM, HEAD),
    [LEGF] = set(ARM, OFFARM, WEAPON, ITEM),
    [LEGB] = set(ARM, OFFARM, WEAPON, ITEM, LEGF),
    [CAPE] = set(ARM, OFFARM, WEAPON, ITEM, TORSO, LEGF, LEGB),
    [HEAD] = set(ARM, OFFARM, WEAPON, ITEM),
}
local BODY = set(TORSO, HEAD, LEGF, LEGB)

-- Returns the pixels where `part` probably runs on behind the parts in front of it. A pixel counts when the part shows
-- on both sides of it, along its row or its column.
local function coveredPixels(R, part)
    local W, H, J, piece, covered = R.W, R.H, R.joints, R.pieces[part], {}
    local function cover(i)
        if piece[i] == 0 and IN_FRONT[part][R.labels[i]] then
            covered[i] = true
        end
    end
    for y = 0, H - 1 do
        local first, last
        for x = 0, W - 1 do
            if piece[y * W + x + 1] ~= 0 then
                first, last = first or x, x
            end
        end
        for x = first or 0, last or -1 do
            cover(y * W + x + 1)
        end
    end
    for x = 0, W - 1 do
        local first, last
        for y = 0, H - 1 do
            if piece[y * W + x + 1] ~= 0 then
                first, last = first or y, y
            end
        end
        for y = first or 0, last or -1 do
            if part ~= HEAD or y < J.neck then
                cover(y * W + x + 1)
            end
        end
    end
    if part == TORSO and R.type ~= "beast" then
        -- A torso is about as wide on one side of its axis as on the other.
        for y = J.neck, J.hip do
            for x = 0, W - 1 do
                local mirrored = round(2 * J.axis - x)
                if piece[y * W + x + 1] ~= 0 and mirrored > 0 and mirrored < W then
                    cover(y * W + mirrored + 1)
                end
            end
        end
    end
    return covered
end

-- Returns the part's nearest colour to a pixel that it doesn't show, and looks along the row first.
local function nearestColor(R, part, i)
    local piece, best, nearest = R.pieces[part], nil, math.huge
    for dy = -5, 5 do
        for dx = -9, 9 do
            local color = piece[i + dx + dy * R.W]
            if color and color ~= 0 and not isDark(R, color) then
                local d = abs(dx) + abs(dy) * 2.6
                if d < nearest or (d == nearest and color < best) then
                    best, nearest = color, d
                end
            end
        end
    end
    return best or R.outline
end

-- Works out what the still hides, such as the torso behind an arm, and joins it to each part in `R.whole`.
-- `drawn[part][i]` is a colour that the artist drew under another layer, and those win.
local function addHiddenPixels(R, drawn)
    local W, H, J, hidden = R.W, R.H, R.joints, {}
    for part = 1, #parts.info do
        hidden[part] = {}
    end
    for part in pairs(IN_FRONT) do
        local covered, piece = coveredPixels(R, part), R.pieces[part]
        for i in pairs(covered) do
            hidden[part][i] = nearestColor(R, part, i)
            if R.hasOutline and part ~= CAPE then
                for _, j in ipairs({ i - 1, i + 1, i - W, i + W }) do
                    if not covered[j] and piece[j] == 0 and not BODY[R.labels[j]] then
                        hidden[part][i] = R.outline
                    end
                end
            end
        end
    end
    -- Each leg goes on a few rows up behind the torso.
    local rows = max(2, floor(J.height * 0.09))
    for _, part in ipairs({ LEGF, LEGB, HINDF, HINDB }) do
        local piece = R.pieces[part]
        for x = 0, W - 1 do
            local y = 0
            while y < H and piece[y * W + x + 1] == 0 do
                y = y + 1
            end
            if y < H and (y < J.hip + J.height * 0.15 or R.type == "beast") then
                local top = y * W + x + 1
                for row = 1, rows do
                    local i = top - row * W
                    if R.labels[i] > 0 and R.labels[i] ~= part then
                        hidden[part][i] = hidden[part][i] or piece[top]
                    end
                end
            end
        end
    end
    for part, pixels in pairs(drawn) do
        for i, color in pairs(pixels) do
            hidden[part][i] = color
        end
    end
    R.whole = {}
    for part, pixels in ipairs(hidden) do
        R.whole[part] = px.copy(R.pieces[part])
        for i, color in pairs(pixels) do
            if R.whole[part][i] == 0 then
                R.whole[part][i] = color
            end
        end
    end
end

-- Joins a weapon that passes behind a hand or the body back into one piece. Each empty step along the shaft copies a
-- full step beside it.
local function joinShaft(R, image)
    local W, weapon = R.W, R.joints.weapon
    local angle, grip = math.rad(weapon.angle), weapon.grip
    local ux, uy = math.cos(angle), math.sin(angle)
    -- `slices[a][s]` is the colour `a` pixels along the shaft from the grip, and `s` pixels to its side.
    local slices, first, last = {}, math.huge, -math.huge
    for i = 1, W * R.H do
        if image[i] ~= 0 then
            local x, y = (i - 1) % W - grip[1], (i - 1) // W - grip[2]
            local along, aside = round(x * ux + y * uy), round(-x * uy + y * ux)
            if abs(aside) <= 3 then
                slices[along] = slices[along] or {}
                slices[along][aside] = image[i]
                first, last = min(first, along), max(last, along)
            end
        end
    end
    local before
    for along = first, last do
        if slices[along] then
            before = along
        else
            local after = along
            while not slices[after] do
                after = after + 1
            end
            -- The step next to the gap is often a shadow, so take the one beyond it.
            local source = along - before <= after - along and max(first, before - 1) or min(last, after + 1)
            for aside, color in pairs(slices[source] or slices[before]) do
                if abs(aside) <= 2 then
                    local x, y = round(grip[1] + along * ux - aside * uy), round(grip[2] + along * uy + aside * ux)
                    if image[y * W + x + 1] == 0 then
                        image[y * W + x + 1] = color
                    end
                end
            end
        end
    end
end

-- Takes the drawn string off a bow, because the posed frames draw their own. Remembers its colour in `R.bowString`.
local function removeBowString(R, image)
    local W = R.W
    local x0, y0, x1, y1 = px.bounds(image)
    local function firstX(y)
        for x = x0, x1 do
            if image[y * W + x + 1] ~= 0 then
                return x
            end
        end
    end
    local top, bottom = min(y1, y0 + 1), max(y0, y1 - 1)
    if not (firstX(top) and firstX(bottom)) then
        return -- A bow painted in loose pieces can have an empty row there.
    end
    local string = { { firstX(top), y0 + 1 }, { firstX(bottom), y1 - 1 } }
    -- `rows[color][y]` is the furthest forward x of that colour near the line between the bow's tips.
    local rows, counts = {}, {}
    for y = y0 + 2, y1 - 2 do
        for x = x0, x1 do
            local color = image[y * W + x + 1]
            if
                color ~= 0
                and not isDark(R, color)
                and x < R.joints.weapon.middle[1] + 1
                and px.segdist(x, y, string) <= 3
            then
                rows[color] = rows[color] or {}
                counts[color] = (counts[color] or 0) + (rows[color][y] and 0 or 1)
                rows[color][y] = x
            end
        end
    end
    local best
    for color, count in pairs(counts) do
        if not best or count > counts[best] then
            best = color
        end
    end
    if not best or counts[best] <= (y1 - y0) * 0.35 or px.lum(best) <= 130 then
        return
    end
    R.bowString = best
    for y, x in pairs(rows[best]) do
        for i = y * W + x, y * W + x + 2 do
            if image[i] == best or (isDark(R, image[i]) and (image[i - 1] == 0 or image[i + 1] == 0)) then
                image[i] = 0
            end
        end
    end
end

-- Returns the weapon without its outer dark line, and whether it has one.
local function withoutOutline(R, image)
    local W, inside, removed = R.W, px.new(R.W, R.H), 0
    for y = 1, R.H - 2 do
        for x = 1, W - 2 do
            local i = y * W + x + 1
            local atEdge, besideColor = false, false
            if isDark(R, image[i]) then
                for _, j in ipairs({ i - 1, i + 1, i - W, i + W }) do
                    atEdge = atEdge or image[j] == 0
                end
                for _, step in ipairs(px.N8) do
                    local color = image[i + step[1] + step[2] * W]
                    besideColor = besideColor or (color ~= 0 and not isDark(R, color))
                end
            end
            if atEdge and besideColor then
                removed = removed + 1
            else
                inside[i] = image[i]
            end
        end
    end
    return inside, removed > 2
end

-- Returns the image's three brightest colours, for the swing's streak.
local function brightest(R, image)
    local colors, seen = {}, {}
    for i = 1, R.W * R.H do
        local color = image[i]
        if color ~= 0 and not seen[color] and not isDark(R, color) then
            seen[color] = true
            colors[#colors + 1] = color
        end
    end
    table.sort(colors, function(a, b)
        local lumA, lumB = px.lum(a), px.lum(b)
        return lumA == lumB and a < b or lumA > lumB
    end)
    local first = colors[1] or R.outline
    return { first, colors[min(2, #colors)] or first, colors[min(3, #colors)] or first }
end

local function buildWeapon(R)
    local image = px.copy(R.pieces[WEAPON])
    if R.kind == "bow" then
        removeBowString(R, image)
    else
        joinShaft(R, image)
    end
    R.weaponWhole = image
    R.weaponInside, R.weaponHasOutline = withoutOutline(R, image)
    R.weaponColors = brightest(R, R.weaponInside)
end

-- Returns an arm's colours without its outer dark line. `near` has the colours next to its shape, so that a bent
-- arm never reads from a gap.
local function armTexture(R, part)
    local W, piece = R.W, R.pieces[part]
    local colors, count = {}, 0
    for i = 1, W * R.H do
        if piece[i] ~= 0 then
            local atEdge = false
            for _, j in ipairs({ i - 1, i + 1, i - W, i + W }) do
                atEdge = atEdge or piece[j] == 0
            end
            if not (atEdge and isDark(R, piece[i])) then
                colors[i] = piece[i]
                count = count + 1
            end
        end
    end
    if count < 4 then
        colors = {}
        for i = 1, W * R.H do
            if piece[i] ~= 0 then
                colors[i] = piece[i]
            end
        end
    end
    local near = {}
    for _ = 1, 3 do
        local added = {}
        for i = W + 2, W * (R.H - 1) - 1 do
            if not colors[i] and not near[i] then
                for _, j in ipairs({ i - 1, i + 1, i - W, i + W }) do
                    added[i] = added[i] or colors[j] or near[j]
                end
            end
        end
        for i, color in pairs(added) do
            near[i] = color
        end
    end
    return { colors = colors, near = near }
end

-- Notes whether a dark line runs round the sprite, and counts the other colours that touch its edge.
local function readOutline(R)
    local W, edge, dark = R.W, 0, 0
    R.edgeColors = {}
    for i = 1, W * R.H do
        local color = R.source[i]
        if
            color ~= 0
            and (R.source[i - 1] == 0 or R.source[i + 1] == 0 or R.source[i - W] == 0 or R.source[i + W] == 0)
        then
            edge = edge + 1
            if isDark(R, color) then
                dark = dark + 1
            else
                R.edgeColors[color] = (R.edgeColors[color] or 0) + 1
            end
        end
    end
    R.hasOutline = dark / max(1, edge) > 0.6
end

-- Builds the rig from a figure that `parts.read` made and its labels, one for each pixel.
-- `moved` holds the joints that the user placed. `drawn[part][i]` is a colour that the artist drew under other layers.
function M.build(figure, labels, type, kind, moved, drawn)
    -- The margin leaves room for a swing or a fall to any side.
    local margin = math.ceil(max(figure.w, figure.h) * 0.95)
    local W, H = figure.w + 2 * margin, figure.h + 2 * margin
    local J = M.joints(figure, labels, type, moved)
    local function onCanvas(i)
        return ((i - 1) // figure.w + margin) * W + (i - 1) % figure.w + margin + 1
    end
    local function toCanvas(point)
        return { point[1] + margin, point[2] + margin }
    end
    for _, name in ipairs({ "weaponArm", "otherArm" }) do
        local arm = J[name]
        if arm then
            arm.shoulder, arm.elbow, arm.hand = toCanvas(arm.shoulder), toCanvas(arm.elbow), toCanvas(arm.hand)
        end
    end
    if J.weapon then
        local weapon = J.weapon
        weapon.grip, weapon.tip, weapon.middle = toCanvas(weapon.grip), toCanvas(weapon.tip), toCanvas(weapon.middle)
    end
    for _, box in pairs(J.boxes) do
        box.x0, box.y0, box.x1, box.y1 = box.x0 + margin, box.y0 + margin, box.x1 + margin, box.y1 + margin
    end
    for _, key in ipairs({ "neck", "hip", "foot", "top", "axis" }) do
        J[key] = J[key] + margin
    end

    local R = {
        figure = figure,
        W = W,
        H = H,
        margin = margin,
        type = type,
        kind = kind,
        joints = J,
        outline = figure.outline,
        darkLimit = figure.darkLimit,
        source = px.new(W, H), -- the still
        labels = px.new(W, H),
        sticker = px.new(W, H), -- its white sticker outline
        pieces = {}, -- the pixels that the still shows of each part
        counts = {}, -- how many each part has
    }
    for part = 1, #parts.info do
        R.pieces[part], R.counts[part] = px.new(W, H), #J.pixels[part]
    end
    for i = 1, figure.w * figure.h do
        local j, part = onCanvas(i), labels[i]
        R.source[j], R.labels[j], R.sticker[j] = figure.body[i], part, figure.sticker[i]
        if part > 0 then
            R.pieces[part][j] = figure.body[i]
        end
    end
    R.sourcePieces = #px.comps(W, H, function(i)
        return R.source[i] ~= 0
    end)
    readOutline(R)
    local drawnOnCanvas = {}
    for part, pixels in pairs(drawn or {}) do
        drawnOnCanvas[part] = {}
        for i, color in pairs(pixels) do
            drawnOnCanvas[part][onCanvas(i)] = color
        end
    end
    addHiddenPixels(R, drawnOnCanvas)
    if J.weapon then
        buildWeapon(R)
    end
    R.weaponArmTexture = J.weaponArm and armTexture(R, ARM)
    R.otherArmTexture = J.otherArm and armTexture(R, OFFARM)
    return R
end

-- Posing one piece

local function clamp(value, low, high)
    return max(low, min(high, value))
end

-- Copies an image row by row. `rowFor(y)` gives the row to read for row y, and `shiftAt(y)` how far it moves sideways.
local function moveRows(R, image, rowFor, shiftAt, y0, y1)
    local W, moved = R.W, px.new(R.W, R.H)
    for y = max(0, floor(y0)), min(R.H - 1, math.ceil(y1)) do
        local row = rowFor(y)
        if row >= 0 and row < R.H then
            local dx = round(shiftAt(y))
            for x = 0, W - 1 do
                if image[row * W + x + 1] ~= 0 then
                    px.set(moved, x + dx, y, image[row * W + x + 1])
                end
            end
        end
    end
    return moved
end

-- The same for columns, where `dx` moves every column and `dropAt(x)` moves the column that was at x down.
local function moveColumns(R, image, dx, dropAt)
    local moved = px.new(R.W, R.H)
    for x = 0, R.W - 1 do
        local column = x - dx
        if column >= 0 and column < R.W then
            local dy = dropAt(column)
            for y = 0, R.H - 1 do
                px.set(moved, x, y, px.get(image, column, y - dy))
            end
        end
    end
    return moved
end

-- The lowest row with art, or -1 for an empty image.
local function lowestRow(image)
    local _, _, _, bottom = px.bounds(image)
    return bottom or -1
end

local function shift(R, image, dx, dy)
    local moved = px.new(R.W, R.H)
    px.over(moved, image, round(dx), round(dy))
    return moved
end

-- Draws the sprite's own dark line round a piece, except where `isOpen(i)` says that it joins another part.
local function addOutline(R, image, isOpen)
    local W, line = R.W, {}
    for i = W + 2, W * (R.H - 1) - 1 do
        if image[i] == 0 then
            for _, j in ipairs({ i - 1, i + 1, i - W, i + W }) do
                if image[j] ~= 0 and not isDark(R, image[j]) then
                    if not (isOpen and isOpen(i)) then
                        line[#line + 1] = i
                    end
                    break
                end
            end
        end
    end
    for _, i in ipairs(line) do
        image[i] = R.outline
    end
end

-- Removes single pixels that stick out of a piece, and fills single notches.
local function smoothEdge(R, image, x0, y0, x1, y1)
    local W, changes = R.W, {}
    for y = max(1, y0), min(R.H - 2, y1) do
        for x = max(1, x0), min(W - 2, x1) do
            local i = y * W + x + 1
            local count, color = 0, 0
            for _, j in ipairs({ i - 1, i + 1, i - W, i + W }) do
                if image[j] ~= 0 then
                    count, color = count + 1, image[j]
                end
            end
            if image[i] ~= 0 and count <= 1 then
                changes[i] = 0
            elseif image[i] == 0 and count >= 3 then
                changes[i] = color
            end
        end
    end
    for i, color in pairs(changes) do
        image[i] = color
    end
end

-- The direction and the length of a bone, or nil when its ends meet.
local function boneDirection(from, to)
    local x, y = to[1] - from[1], to[2] - from[2]
    local length = sqrt(x * x + y * y)
    if length >= 0.5 then
        return x / length, y / length, length
    end
end

-- Bends an arm to new joints. Each new pixel reads its colour from the same place on the still's arm. `body` is what
-- lies behind the arm, and the shoulder joins it without a line.
local function bendArm(R, texture, arm, shoulder, elbow, hand, body)
    local W, bent = R.W, px.new(R.W, R.H)
    local x0, x1 = min(shoulder[1], elbow[1], hand[1]), max(shoulder[1], elbow[1], hand[1])
    local y0, y1 = min(shoulder[2], elbow[2], hand[2]), max(shoulder[2], elbow[2], hand[2])
    x0, y0, x1, y1 = floor(x0) - 9, floor(y0) - 9, math.ceil(x1) + 9, math.ceil(y1) + 9
    local halfWidth, core = R.joints.height * 0.13 + 1, max(0.6, R.joints.height * 0.024)

    -- Each bone has its ends in the still, its new ends, and both directions. A bone without a direction of its own
    -- borrows the whole arm's.
    local armX, armY = boneDirection(arm.shoulder, arm.hand)
    local function bone(oldFrom, oldTo, from, to)
        local oldX, oldY, oldLength = boneDirection(oldFrom, oldTo)
        local x, y = to[1] - from[1], to[2] - from[2]
        local length = max(0.5, sqrt(x * x + y * y))
        return {
            oldFrom = oldFrom,
            oldTo = oldTo,
            oldX = oldX or armX or 0,
            oldY = oldY or armY or 1,
            oldLength = oldLength or 0.5,
            from = from,
            to = to,
            x = x / length,
            y = y / length,
            length = length,
        }
    end
    local upper = bone(arm.shoulder, arm.elbow, shoulder, elbow)
    local lower = bone(arm.elbow, arm.hand, elbow, hand)

    -- Returns the still's colour for a pixel near a bone, and the pixel's distance from it.
    local function colorNear(b, x, y)
        local dx, dy = x - b.from[1], y - b.from[2]
        local along, aside = dx * b.x + dy * b.y, -dx * b.y + dy * b.x
        local pastElbow = (b == upper and along > b.length + 1.2) or (b == lower and along < -1.2)
        if pastElbow or abs(aside) > halfWidth then
            return nil
        end
        local old = along * b.oldLength / b.length
        if along < 0 then
            old = along
        elseif along > b.length then
            old = b.oldLength + (along - b.length)
        end
        local oldX = round(b.oldFrom[1] + b.oldX * old - b.oldY * aside)
        local oldY = round(b.oldFrom[2] + b.oldY * old + b.oldX * aside)
        return texture.colors[oldY * W + oldX + 1], abs(aside) + max(0, -along, along - b.length)
    end
    -- Returns a colour for the middle of the arm, so a thin one never breaks.
    local function coreColor(x, y)
        local toUpper, _, upperPosition = px.segdist(x, y, { shoulder, elbow })
        local toLower, _, lowerPosition = px.segdist(x, y, { elbow, hand })
        if min(toUpper, toLower) > core then
            return nil
        end
        local function read(b, position)
            local oldX = round(b.oldFrom[1] + (b.oldTo[1] - b.oldFrom[1]) * position)
            local oldY = round(b.oldFrom[2] + (b.oldTo[2] - b.oldFrom[2]) * position)
            local i = oldY * W + oldX + 1
            return texture.colors[i] or texture.near[i]
        end
        return (toUpper <= toLower and read(upper, upperPosition)) or read(lower, lowerPosition)
    end

    for y = max(1, y0), min(R.H - 2, y1) do
        for x = max(1, x0), min(W - 2, x1) do
            local upperColor, toUpper = colorNear(upper, x, y)
            local lowerColor, toLower = colorNear(lower, x, y)
            local color = upperColor or lowerColor
            if upperColor and lowerColor and toLower < toUpper then
                color = lowerColor
            end
            bent[y * W + x + 1] = color or coreColor(x, y) or 0
        end
    end
    smoothEdge(R, bent, x0, y0, x1, y1)
    smoothEdge(R, bent, x0, y0, x1, y1)
    if R.hasOutline then
        local reach = max(2.2, R.joints.height * 0.07)
        addOutline(R, bent, function(i)
            return body[i] ~= 0 and distance(px.spot(i, W), shoulder) <= reach
        end)
    end
    return bent
end

-- Returns the lengths of an arm's two bones. The still can show an arm at less than its full length. Such an arm
-- stretches towards that length, up to 1.6 times.
local function boneLengths(arm, fullLength)
    local upper, lower = max(1, distance(arm.shoulder, arm.elbow)), max(1, distance(arm.elbow, arm.hand))
    local stretch = clamp(fullLength / (upper + lower), 1, 1.6)
    return upper * stretch, lower * stretch
end

-- Draws the curved streak that a swing leaves, from angle a0 to a1 round a centre. It's widest at a1.
local function drawStreak(R, centre, inner, outer, a0, a1, colors)
    local image, span = px.new(R.W, R.H), a1 - a0
    if outer < 4 or span < 8 then
        return image
    end
    for y = max(0, floor(centre[2] - outer - 1)), min(R.H - 1, math.ceil(centre[2] + outer + 1)) do
        for x = max(0, floor(centre[1] - outer - 1)), min(R.W - 1, math.ceil(centre[1] + outer + 1)) do
            local dx, dy = x - centre[1], y - centre[2]
            local radius = sqrt(dx * dx + dy * dy)
            local progress = ((math.deg(math.atan(dy, dx)) - a0) % 360) / span
            if progress <= 1 and radius <= outer + 0.35 and radius >= outer - (outer - inner) * progress ^ 0.8 then
                local depth = max(0, outer - radius) / max(1, outer - inner)
                px.set(image, x, y, colors[min(#colors, 1 + floor(depth * #colors))])
            end
        end
    end
    return image
end

-- Returns the weapon turned by some degrees, with its grip at a point.
local function turnWeapon(R, degrees, place)
    degrees = (degrees + 180) % 360 - 180
    local weapon = R.joints.weapon
    local grip = { round(weapon.grip[1]), round(weapon.grip[2]) }
    if abs(degrees) < 1 then
        return shift(R, R.weaponWhole, place[1] - grip[1], place[2] - grip[2])
    end
    local image = px.rotate(R.weaponInside, grip, degrees, place, R.W, R.H)

    -- Turning can round a thin tip away, so draw a few pixels at each far end again.
    if not R.weaponEnds then
        local angle = math.rad(weapon.angle)
        local tip, butt, most, least = nil, nil, -math.huge, math.huge
        for i = 1, R.W * R.H do
            if R.weaponInside[i] ~= 0 then
                local x, y = (i - 1) % R.W, (i - 1) // R.W
                local along = (x - weapon.grip[1]) * math.cos(angle) + (y - weapon.grip[2]) * math.sin(angle)
                if along > most then
                    tip, most = { x, y }, along
                end
                if along < least then
                    butt, least = { x, y }, along
                end
            end
        end
        R.weaponEnds = { { tip, butt }, { butt, tip } }
    end
    local turn = math.rad(degrees)
    local cos, sin = math.cos(turn), math.sin(turn)
    for _, ends in ipairs(R.weaponEnds) do
        local from, to = ends[1], ends[2]
        local length = max(1, distance(from, to))
        for step = 0, 5 do
            local x = from[1] + (to[1] - from[1]) * step / length
            local y = from[2] + (to[2] - from[2]) * step / length
            local color = px.get(R.weaponInside, round(x), round(y))
            local dx, dy = x - grip[1], y - grip[2]
            local newX, newY = round(place[1] + cos * dx - sin * dy), round(place[2] + sin * dx + cos * dy)
            if color ~= 0 and px.get(image, newX, newY) == 0 then
                px.set(image, newX, newY, color)
            end
        end
    end
    if R.weaponHasOutline then
        addOutline(R, image)
    end
    return image
end

-- Moves a leg. Its foot stays whole, and the rows between the hip and the ankle slide and stretch to reach it.
-- `hip` and `foot` are how far each end moves, and `knee` is how far the middle bends forward.
local function moveLeg(R, part, hip, foot, footRows, knee)
    local box = R.joints.boxes[part]
    local footX, footY = round(foot[1]), round(foot[2])
    local top, ankle = box.y0 + hip[2], box.y1 + footY - footRows
    local function progress(y)
        return (y - top) / max(1, ankle - top)
    end
    return moveRows(R, R.whole[part], function(y)
        if y > ankle then
            return y - footY
        elseif y < top then
            return y - hip[2]
        end
        return round(box.y0 + progress(y) * (box.y1 - footRows - box.y0))
    end, function(y)
        if y > ankle then
            return footX
        end
        local reached = clamp(progress(y), 0, 1)
        return hip[1] + (footX - hip[1]) * reached + knee * math.sin(math.pi * reached)
    end, top - 6, box.y1 + footY)
end

-- Clean-up that every frame shares

-- Stacks the layers into one image. `owner[i]` is the part that a pixel came from.
local function stack(R, L, withEffects)
    local image, owner = px.new(R.W, R.H), {}
    for _, part in ipairs(M.order) do
        local layer = L[part]
        if layer and (withEffects or part ~= M.EFFECTS) then
            for i = 1, R.W * R.H do
                if layer[i] ~= 0 then
                    image[i], owner[i] = layer[i], part
                end
            end
        end
    end
    return image, owner
end

-- Fills each clear pixel that has art on all four sides.
local function fillPinholes(R, L, image, owner, isLying)
    local W = R.W
    for i = W + 1, W * (R.H - 1) do
        if image[i] == 0 then
            local count, part, color = 0, nil, nil
            for _, j in ipairs({ i - W, i - 1, i + 1, i + W }) do
                if image[j] ~= 0 then
                    count = count + 1
                    if not color or not isDark(R, image[j]) then
                        part, color = owner[j], image[j]
                    end
                end
            end
            if count == 4 then
                L[part][i] = isLying and color or R.outline
                image[i], owner[i] = L[part][i], part
            end
        end
    end
end

-- Gives an edge that the pose uncovers a dark line, as the artist would. A colour that touches the still's own edge at
-- least three times can do without one.
local function outlineUncovered(R, L, image, owner)
    local W, line = R.W, {}
    for i = W + 1, W * (R.joints.foot + 1) do
        if image[i] == 0 then
            for _, j in ipairs({ i - W, i - 1, i + 1, i + W }) do
                local color = image[j]
                if color ~= 0 and not isDark(R, color) and (R.edgeColors[color] or 0) < 3 then
                    line[#line + 1] = { i, owner[j] }
                    break
                end
            end
        end
    end
    for _, pixel in ipairs(line) do
        local i, part = pixel[1], pixel[2]
        L[part][i], image[i], owner[i] = R.outline, R.outline, part
    end
end

-- Removes loose crumbs of fewer than six pixels. A still that has loose pieces of its own keeps those of three or more.
local function removeCrumbs(R, L, image)
    local pieces, largest = px.comps(R.W, R.H, function(i)
        return image[i] ~= 0
    end), 0
    for _, piece in ipairs(pieces) do
        largest = max(largest, #piece)
    end
    local crumb = min(largest, R.sourcePieces == 1 and 6 or 3)
    for _, piece in ipairs(pieces) do
        if #piece < crumb then
            for _, i in ipairs(piece) do
                for _, layer in pairs(L) do
                    layer[i] = 0
                end
            end
        end
    end
end

local function removeEffectCrumbs(R, effects)
    local pieces = px.comps(R.W, R.H, function(i)
        return effects[i] ~= 0
    end)
    for _, piece in ipairs(pieces) do
        for _, i in ipairs(#piece < 6 and piece or {}) do
            effects[i] = 0
        end
    end
end

-- Draws the white sticker outline again, round the whole posed figure.
local function drawSticker(R, L)
    local W, image, sticker = R.W, stack(R, L, true), px.new(R.W, R.H)
    for i = W + 2, W * (R.H - 1) - 1 do
        if image[i] == 0 and (image[i - 1] ~= 0 or image[i + 1] ~= 0 or image[i - W] ~= 0 or image[i + W] ~= 0) then
            sticker[i] = R.figure.stickerColor
        end
    end
    return sticker
end

local function finish(R, L, p)
    for part, layer in pairs(L) do
        if layer == R.pieces[part] then
            L[part] = px.copy(layer)
        end
    end
    local image, owner = stack(R, L, false)
    fillPinholes(R, L, image, owner, p.spin)
    if R.hasOutline then
        outlineUncovered(R, L, image, owner)
    end
    removeCrumbs(R, L, image)
    if L[M.EFFECTS] and not p.keepEffect then
        removeEffectCrumbs(R, L[M.EFFECTS])
    end
    if R.figure.stickerColor then
        L[M.STICKER] = drawSticker(R, L)
    end
    return L
end

-- Whole poses

-- Tips the whole body over backwards, and drops the weapon flat on the ground.
local function topple(R, L, p)
    local J = R.joints
    local pivot = { round(J.axis - J.halfShoulders * 0.5), J.foot }
    local lowest = -1
    for part, layer in pairs(L) do
        if part ~= WEAPON then
            L[part] = px.rotate(layer, pivot, -p.spin, pivot, R.W, R.H)
            if BODY[part] then
                lowest = max(lowest, lowestRow(L[part]))
            end
        end
    end
    local rise = J.foot - lowest - (p.hop or 0)
    for part, layer in pairs(L) do
        if part ~= WEAPON then
            local lying = px.new(R.W, R.H)
            for i = 1, R.W * R.H do
                local x, y = (i - 1) % R.W, (i - 1) // R.W + rise
                if layer[i] ~= 0 and y <= J.foot then
                    px.set(lying, x, y, layer[i])
                end
            end
            L[part] = lying
        end
    end
    if J.weapon then
        local progress = p.weaponDrop
        local flat = (180 - J.weapon.angle) % 360 - 180
        local image = turnWeapon(R, progress * flat, { round(J.weapon.grip[1]), round(J.weapon.grip[2]) })
        local toGround = J.foot - lowestRow(image)
        -- It falls faster and faster, and never sinks into the ground.
        L[WEAPON] = shift(R, image, p.weaponX, min(toGround, toGround * progress ^ 2))
    end
end

-- Works out how each row of the body above the feet moves in a pose. The lower half of a robe stretches, because it
-- has no legs to bend.
local function trunkMotion(R, p)
    local J = R.joints
    local hipX, hipY, lean, chestDrop = p.hipX or 0, p.hipY or 0, p.lean or 0, p.chestDrop or 0
    local isRobe = R.counts[LEGF] + R.counts[LEGB] == 0
    local waist = isRobe and floor(J.hip + (J.foot - J.hip) * 0.5) or J.hip - 1
    local upperDrop, allDrop = chestDrop, hipY
    if isRobe then
        upperDrop, allDrop = hipY + chestDrop, 0
    end

    local motion = { isRobe = isRobe, drop = allDrop }
    -- How far a row of the still moves sideways.
    function motion.sideways(y)
        if y <= J.hip then
            return hipX + lean * min(1.25, (J.hip - y) / max(4, J.hip - J.neck))
        elseif isRobe then
            return hipX * max(0, (J.foot - y) / max(1, J.foot - J.hip))
        end
        return hipX
    end
    -- The still's row to draw at row y.
    function motion.rowFor(y)
        local row = y - allDrop
        return row - upperDrop <= waist and row - upperDrop or max(row, waist)
    end
    -- How far a point at row y of the still moves.
    function motion.at(y)
        return round(motion.sideways(y)), round((y <= waist and upperDrop or 0) + allDrop)
    end
    return motion
end

local function moveCape(R, p, trunk)
    local J, box = R.joints, R.joints.boxes[CAPE]
    local flare, sway, phase = p.flare or 0, p.sway or 0, p.phase or 0
    return moveRows(R, R.whole[CAPE], trunk.rowFor, function(y)
        local down = clamp((y - box.y0) / max(1, box.y1 - box.y0), 0, 1)
        return trunk.sideways(min(y, J.hip)) * (1 - 0.35 * down)
            - flare * down ^ 1.4
            + sway * down * math.sin(phase + down * 2.2)
    end, box.y0 - 6, box.y1 + trunk.drop + 2)
end

local function moveTail(R, p, trunk)
    local J, box = R.joints, R.joints.boxes[TAIL]
    local flare, sway, phase = p.flare or 0, p.sway or 0, p.phase or 0
    local reach = max(1, abs(box.x0 - J.axis), abs(box.x1 - J.axis))
    local dx, dy = trunk.at(J.hip - 1)
    return moveColumns(R, R.pieces[TAIL], dx, function(x)
        local out = max(0, abs(x - J.axis) - J.halfShoulders) / max(1, reach - J.halfShoulders)
        return round(dy + (sway * math.sin(phase + out * 2) - flare * 0.5) * out)
    end)
end

-- Draws the weapon arm and the weapon. Returns the shoulder and the weapon's turn in degrees, for the streak.
local function moveWeaponArm(R, L, p, trunk, body)
    local J, arm, weapon = R.joints, R.joints.weaponArm, R.joints.weapon
    local dx, dy = trunk.at(arm and arm.shoulder[2] or J.neck + 3)
    if not p.arm or not (arm or weapon) then
        for _, part in ipairs({ ARM, WEAPON }) do
            if R.counts[part] > 0 then
                L[part] = shift(R, R.pieces[part], dx, dy)
            end
        end
        return nil
    end

    local angle, reach = math.rad(p.arm[1]), p.arm[2]
    local shoulder, hand
    if arm then
        shoulder = { arm.shoulder[1] + dx, arm.shoulder[2] + dy }
        local upper, lower = boneLengths(arm, J.height * 0.3)
        local length = min(0.98, reach) * (upper + lower)
        hand = { round(shoulder[1] + math.cos(angle) * length), round(shoulder[2] + math.sin(angle) * length) }
        local elbow = px.ik(shoulder, hand, upper, lower, p.elbow or 1)
        L[ARM] = bendArm(R, R.weaponArmTexture, arm, shoulder, elbow, hand, body)
    else
        hand = {
            weapon.grip[1] + dx + round(math.cos(angle) * J.height * 0.08),
            weapon.grip[2] + dy + round(math.sin(angle) * J.height * 0.08),
        }
        shoulder = hand
    end
    if not weapon then
        return nil
    end

    local turn = (p.weaponAngle or weapon.angle) - weapon.angle
    -- The grip keeps its place in the hand, at most three pixels from the hand's joint.
    local gripX, gripY = 0, 0
    if arm then
        gripX, gripY = weapon.grip[1] - arm.hand[1], weapon.grip[2] - arm.hand[2]
        local away = sqrt(gripX * gripX + gripY * gripY)
        if away > 3 then
            gripX, gripY = gripX * (3 / away), gripY * (3 / away)
        end
        local cos, sin = math.cos(math.rad(turn)), math.sin(math.rad(turn))
        gripX, gripY = gripX * cos - gripY * sin, gripX * sin + gripY * cos
    end
    p.gripAt = { round(hand[1] + gripX), round(hand[2] + gripY) }
    L[WEAPON] = turnWeapon(R, turn, p.gripAt)
    -- A weapon never goes lower than it does in the still, or than the feet.
    local floorY = max(J.foot, lowestRow(R.weaponWhole))
    for _ = 1, 14 do
        if lowestRow(L[WEAPON]) <= floorY then
            break
        end
        turn = turn + (math.cos(math.rad(weapon.angle + turn)) >= 0 and -5 or 5)
        L[WEAPON] = turnWeapon(R, turn, p.gripAt)
    end
    return shoulder, turn
end

-- Draws the other arm and what it carries.
local function moveOtherArm(R, L, p, trunk, body)
    local J, arm = R.joints, R.joints.otherArm
    local dx, dy = trunk.at(arm and arm.shoulder[2] or J.neck + 3)
    local itemX, itemY = 0, 0
    if p.otherHand and arm then
        local shoulder = { arm.shoulder[1] + dx, arm.shoulder[2] + dy }
        local upper, lower = boneLengths(arm, J.height * 0.28)
        local hand, longest = p.otherHand, (upper + lower) * 0.98
        local away = distance(shoulder, hand)
        if away > longest then
            hand = {
                shoulder[1] + (hand[1] - shoulder[1]) * (longest / away),
                shoulder[2] + (hand[2] - shoulder[2]) * (longest / away),
            }
        end
        hand = { round(hand[1]), round(hand[2]) }
        L[OFFARM] = bendArm(R, R.otherArmTexture, arm, shoulder, px.ik(shoulder, hand, upper, lower, 1), hand, body)
        p.otherHandAt = hand
    elseif R.counts[OFFARM] > 0 then
        local handX, handY = p.otherX or 0, p.otherY or 0
        local hangs = arm and abs(arm.hand[2] - arm.shoulder[2]) >= abs(arm.hand[1] - arm.shoulder[1]) * 0.8
        if hangs and handX ~= 0 then
            local top, bottom = arm.shoulder[2], max(arm.hand[2], arm.shoulder[2] + 3)
            L[OFFARM] = moveRows(R, R.pieces[OFFARM], function(y)
                return y - dy - (y - dy > (top + bottom) / 2 and handY or 0)
            end, function(y)
                return dx + handX * clamp((y - dy - top) / (bottom - top), 0, 1.2)
            end, 0, R.H - 1)
            itemX, itemY = handX, handY
        else
            L[OFFARM] = shift(R, R.pieces[OFFARM], dx, dy)
        end
    end
    if R.counts[ITEM] > 0 then
        L[ITEM] = shift(R, R.pieces[ITEM], dx + itemX, dy + itemY)
    end
end

local function drawPerson(R, p)
    local J, L, trunk = R.joints, {}, trunkMotion(R, p)
    local hem = trunk.isRobe and p.hemSway or 0
    L[TORSO] = moveRows(R, R.whole[TORSO], trunk.rowFor, function(y)
        local row = trunk.rowFor(y)
        local down = max(0, (row - J.hip) / max(1, J.foot - J.hip))
        return trunk.sideways(row) + hem * down ^ 1.2
    end, J.top - J.height, J.foot + trunk.drop + 2)
    if R.counts[HEAD] > 0 then
        local dx, dy = trunk.at(J.neck)
        L[HEAD] = shift(R, R.whole[HEAD], dx + (p.headX or 0), dy + (p.headY or 0))
    end
    if R.counts[CAPE] > 0 then
        L[CAPE] = moveCape(R, p, trunk)
    end
    local hip = { p.hipX or 0, p.hipY or 0 }
    for part, foot in pairs({ [LEGF] = p.frontFoot or { 0, 0 }, [LEGB] = p.backFoot or { 0, 0 } }) do
        local isStill = round(foot[1]) == 0 and round(foot[2]) == 0 and hip[1] == 0 and hip[2] == 0
        if R.counts[part] > 0 and isStill then
            L[part] = R.pieces[part]
        elseif R.counts[part] > 0 then
            local length, footRows = J.boxes[part].y1 - J.boxes[part].y0 + 1, max(2, round(J.height * 0.09))
            if length < footRows + 2 then
                footRows = max(1, floor(length / 2))
            end
            local knee = (p.knee or 0.5) * max(0, hip[2] - round(foot[2]))
            L[part] = moveLeg(R, part, hip, foot, footRows, knee)
        end
    end

    local body = stack(R, L, false)
    if R.counts[TAIL] > 0 then
        L[TAIL] = moveTail(R, p, trunk)
    end
    local shoulder, turn = moveWeaponArm(R, L, p, trunk, body)
    moveOtherArm(R, L, p, trunk, body)
    if p.streak and shoulder then
        local weapon, angle = J.weapon, math.rad(J.weapon.angle + turn)
        local tip = { p.gripAt[1] + math.cos(angle) * weapon.length, p.gripAt[2] + math.sin(angle) * weapon.length }
        local tipAngle = math.deg(math.atan(tip[2] - shoulder[2], tip[1] - shoulder[1]))
        local outer = distance(tip, shoulder)
        local inner = outer - max(2.5, weapon.length * (p.streakWidth or 0.32))
        L[M.EFFECTS] = drawStreak(R, shoulder, inner, outer, tipAngle - p.streak, tipAngle, R.weaponColors)
    end
    return L
end

local function drawBeast(R, p)
    local J, L, torso = R.joints, {}, R.joints.boxes[TORSO]
    local feet = { [LEGF] = p.frontFoot, [LEGB] = p.backFoot, [HINDF] = p.frontHindFoot, [HINDB] = p.backHindFoot }
    local legs = 0
    for _, part in ipairs({ LEGF, LEGB, HINDF, HINDB }) do
        legs = legs + (R.counts[part] > 0 and 1 or 0)
    end
    -- Legs drawn as one block stay planted, and only what is above them moves.
    local isOneBlock = legs < 3
    local hipX = isOneBlock and 0 or p.hipX or 0
    -- The body tilts. A column drops further the nearer it is to the front.
    local function dropAt(x)
        local forward = clamp((x - torso.x0) / max(1, torso.x1 - torso.x0), -0.2, 1.2)
        return (p.hipY or 0) + round((p.pitch or 0) * forward)
    end

    L[TORSO] = moveColumns(R, R.whole[TORSO], hipX, dropAt)
    if isOneBlock then
        for i = (J.foot - 1) * R.W + 1, R.W * R.H do
            L[TORSO][i] = i <= (J.foot + 1) * R.W and R.whole[TORSO][i] or 0
        end
    end
    if R.counts[HEAD] > 0 then
        L[HEAD] = shift(R, R.whole[HEAD], hipX + (p.headX or 0), dropAt(torso.x1) + (p.headY or 0))
    end
    if R.counts[TAIL] > 0 then
        local box = J.boxes[TAIL]
        L[TAIL] = moveColumns(R, R.whole[TAIL], hipX, function(x)
            local out = max(0, (box.x1 - x) / max(1, box.x1 - box.x0))
            return dropAt(x) + round((p.sway or 0) * out * math.sin((p.phase or 0) + out * 1.5))
        end)
    end
    for _, part in ipairs({ LEGF, LEGB, HINDF, HINDB }) do
        if R.counts[part] > 0 then
            local box, foot = J.boxes[part], not isOneBlock and feet[part] or { 0, 0 }
            local hip = { hipX, dropAt((box.x0 + box.x1) / 2) }
            L[part] = moveLeg(R, part, hip, foot, max(1, round(J.height * 0.07)), 0)
        end
    end
    for _, part in ipairs({ ITEM, CAPE, ARM, OFFARM, WEAPON }) do
        if R.counts[part] > 0 then
            L[part] = moveColumns(R, R.whole[part], hipX, dropAt)
        end
    end
    return L
end

-- Draws one pose. Returns an image for each part that shows, on the rig's canvas.
--
-- A pose can set these fields. Lengths are in pixels, and angles are in degrees.
--
--   rest                      Draws the still itself, and ignores every other field.
--   hipX, hipY, lean          Moves the hips, and leans the shoulders forward.
--   chestDrop, headX, headY   Lowers the chest, and moves the head.
--   arm = {angle, reach}      Points the weapon arm, where a reach of 1 is straight.
--   elbow, weaponAngle        The elbow's side, 1 or -1, and the weapon's angle.
--   otherHand = {x, y}        The other hand's target, or `otherX` and `otherY` to swing it instead.
--   frontFoot, backFoot       {x, y} steps, and `frontHindFoot` and `backHindFoot` on four legs.
--   knee, hemSway, pitch      The knee's bend, a robe's hem, and a four-legged body's tilt.
--   flare, sway, phase        The trail and the wave of a cape or a tail.
--   streak, streakWidth       The swing's streak in degrees, and its share of the weapon's length.
--   effect, keepEffect        A function that draws an effect, and whether its loose pixels stay.
--   spin, hop, weaponDrop, weaponX   A falling body's turn and bounce, and the weapon it drops.
--   ms, hit                   How long the frame lasts, and whether it must stay in a shorter action.
-- Drawing the pose adds `gripAt` and `otherHandAt`, where the hands ended up, for its effect.
function M.frame(R, p)
    if p.rest then
        local L = { [M.STICKER] = R.figure.stickerColor and R.sticker }
        for part, piece in ipairs(R.pieces) do
            L[part] = R.counts[part] > 0 and piece or nil
        end
        return L
    end
    local L = R.type == "beast" and drawBeast(R, p) or drawPerson(R, p)
    if p.effect then
        L[M.EFFECTS] = L[M.EFFECTS] or px.new(R.W, R.H)
        p.effect(R, L[M.EFFECTS], p, L)
    end
    if p.spin then
        topple(R, L, p)
    end
    return finish(R, L, p)
end

return M
