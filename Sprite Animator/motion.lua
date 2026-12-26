-- Lists the poses of each action, and draws them all onto one canvas.
--
-- Every pose is for a figure that faces right. An angle of 0 points forward, -90 up, and 90 down. `rig.frame` lists the
-- fields of a pose. Each table of poses is the action at its natural length, and `sample` fits it to another one.

local parts = require("parts")
local px = require("pixels")
local rig = require("rig")

local M = {}

local floor, max, min, sin, pi = math.floor, math.max, math.min, math.sin, math.pi
local round = px.round

M.actions = { "idle", "walk", "attack", "hit", "fall" }
M.defaults = { idle = 4, walk = 6, attack = 8, hit = 3, fall = 6 }

-- A figure below this height, as in a 32-pixel sprite, takes smaller steps.
local SMALL = 27

local function lerp(a, b, t)
    return a + (b - a) * t
end

-- The shortest turn from one angle to another, in degrees.
local function turn(from, to)
    return (to - from + 180) % 360 - 180
end

-- Returns a function that scales a length drawn for a figure of `height` pixels to this one.
local function scaler(R, height, least)
    return function(length)
        return max(least or -math.huge, round(length * R.joints.height / height))
    end
end

local function with(pose, ...)
    for _, fields in ipairs({ ... }) do
        for key, value in pairs(fields) do
            pose[key] = value
        end
    end
    return pose
end

local function feet(front, back)
    return { frontFoot = { front, 0 }, backFoot = { back or 0, 0 } }
end

local function fourFeet(front, hind)
    return with(feet(front, front), { frontHindFoot = { hind, 0 }, backHindFoot = { hind, 0 } })
end

-- Fitting an action to a number of frames

-- Returns the pose between two others. A field that doesn't blend comes from the nearer one.
local function blend(a, b, t)
    if t <= 0 then
        return a
    elseif t >= 1 then
        return b
    end
    local near = t < 0.5 and a or b
    local pose = with({}, near)
    for key, to in pairs(b) do
        local from = a[key]
        if type(to) == "number" then
            pose[key] = lerp(from or 0, to, t)
        elseif type(to) == "table" and type(from) == "table" then
            pose[key] = { lerp(from[1], to[1], t), lerp(from[2], to[2], t) }
        end
    end
    -- A streak never comes before the swing that leaves it.
    pose.streak, pose.rest = a.streak and near.streak, nil
    return pose
end

-- Picks `count` poses, spread evenly over the action. The pose marked `hit` always stays,
-- because the action is about it.
local function sample(poses, count)
    if count == #poses then
        return poses
    end
    local picked = {}
    for n = 0, count - 1 do
        local at = 1 + n * (#poses - 1) / max(1, count - 1)
        local before = floor(at)
        picked[n + 1] = blend(poses[before], poses[min(#poses, before + 1)], at - before)
    end
    for n, pose in ipairs(poses) do
        if pose.hit then
            local at = round(1 + (n - 1) * (count - 1) / (#poses - 1))
            picked[min(count, max(2, at))] = pose
        end
    end
    -- Whole pixels keep the art crisp.
    for n, pose in ipairs(picked) do
        picked[n] = with({}, pose)
        for _, key in ipairs({ "hipX", "hipY", "chestDrop", "lean", "headX", "headY", "hop" }) do
            picked[n][key] = pose[key] and round(pose[key])
        end
    end
    return picked
end

-- Effects, in the weapon's own colours

-- Draws a line on each side of a spear as it thrusts.
local function drawThrust(R, image, p)
    local length = R.joints.weapon.length
    local x = p.gripAt[1] + round(length) - round(length * 0.35)
    for side, dy in ipairs({ -2, 2 }) do
        for back = 0, round(length * 0.55) do
            px.set(image, x - back, p.gripAt[2] + dy, R.weaponColors[side])
        end
    end
end

-- A ring of light at the tip of a staff. A big one has rays.
local function glow(size)
    return function(R, image, p)
        local angle, length = math.rad(p.weaponAngle), R.joints.weapon.length * 0.96
        local x, y = round(p.gripAt[1] + math.cos(angle) * length), round(p.gripAt[2] + sin(angle) * length)
        local radius = size + max(2, round(R.joints.height * 0.09))
        for dy = -radius, radius do
            for dx = -radius, radius do
                local away = math.sqrt(dx * dx + dy * dy)
                if away <= radius - 0.7 and away > radius - 2.1 then
                    px.set(image, x + dx, y + dy, R.weaponColors[away > radius - 1.3 and 2 or 1])
                end
            end
        end
        for degrees = 0, size >= 4 and 315 or -1, 45 do
            local rayX, rayY = math.cos(math.rad(degrees)), sin(math.rad(degrees))
            for out = radius, radius + 2 do
                px.set(image, x + round(rayX * out), y + round(rayY * out), R.weaponColors[1])
            end
        end
    end
end

-- Returns where the string ties to each end of the bow, and the bow's furthest column.
local function bowEnds(L)
    local bow = L[parts.WEAPON]
    local x0, y0, x1, y1 = px.bounds(bow)
    if not x0 then
        return nil -- A joint far outside the drawing has thrown the bow off the canvas.
    end
    local function tie(y)
        for x = x0, x1 do
            if px.get(bow, x, y) ~= 0 then
                return { x, y }
            end
        end
    end
    return tie(min(y1, y0 + 1)), tie(max(y0, y1 - 1)), x1
end

local function drawString(R, image, from, to)
    px.line(from, to, function(x, y)
        px.set(image, x, y, R.bowString or R.weaponColors[1])
    end)
end

local function drawArrow(R, image, x0, x1, y)
    for x = x0, x1 do
        px.set(image, x, y, x > x1 - 3 and R.weaponColors[1] or R.outline)
    end
    px.set(image, x1 - 2, y - 1, R.weaponColors[1])
    px.set(image, x1 - 2, y + 1, R.weaponColors[1])
end

local function drawBow(R, image, p, L)
    local top, bottom, front = bowEnds(L)
    local hand = p.otherHandAt
    if top and bottom and hand then
        drawString(R, image, top, hand)
        drawString(R, image, bottom, hand)
        drawArrow(R, image, hand[1], max(hand[1] + 6, front + 2), hand[2])
    end
end

local function looseArrow(R, image, p, L)
    local top, bottom, front = bowEnds(L)
    if top and bottom then
        drawString(R, image, top, bottom)
        local y = p.otherHandAt and p.otherHandAt[2] or round((top[2] + bottom[2]) / 2)
        drawArrow(R, image, front + 4, front + 4 + max(7, round(R.joints.height * 0.3)), y)
    end
end

-- The actions. Each function returns `count` poses.

function M.idle(R, count)
    local poses = { { rest = true, ms = 260 } }
    for n = 1, count - 1 do
        local t = n / count
        local down = (1 - math.cos(2 * pi * t)) / 2 > 0.4 and 1 or 0
        local pose = { sway = 1.1, phase = 2 * pi * t, ms = t == 0.5 and 260 or 200 }
        if R.type == "beast" then
            pose.headY, pose.sway = down, 1.4
        else
            pose.chestDrop = down
        end
        poses[n + 1] = pose
    end
    return poses
end

function M.walk(R, count)
    local height, poses = R.joints.height, {}
    local stride = max(1, round(height * (height < SMALL and 0.085 or 0.115)))
    local lift, swing = height < SMALL and 1 or 2, max(1, stride * 0.6)
    -- A foot slides back along the ground for half the cycle, then swings forward through the air.
    local function foot(t)
        t = t % 1
        if t < 0.5 then
            return { round(lerp(stride, -stride, t * 2)), 0 }
        end
        local air = (t - 0.5) * 2
        return { round(lerp(-stride, stride, air)), -round(lift * sin(pi * air)) }
    end
    for n = 0, count - 1 do
        local t = (n + 0.5) / count
        local pose = { frontFoot = foot(t), backFoot = foot(t + 0.5), phase = 2 * pi * t, flare = 1.5, ms = 100 }
        if R.type == "beast" then
            local pitch = round(sin(4 * pi * t) * 0.6)
            with(pose, { frontHindFoot = foot(t + 0.55), backHindFoot = foot(t + 0.05) })
            with(pose, { pitch = pitch, headY = pitch, sway = 1.6 })
        else
            local arms = sin(2 * pi * t) * swing
            with(pose, { chestDrop = floor(t * 4 + 0.5) % 2 == 0 and 1 or 0, sway = 1, knee = 0 })
            with(pose, { otherX = round(arms), hemSway = arms })
        end
        poses[n + 1] = pose
    end
    return poses
end

-- The attacks share the scaler S, the length of a step, and the still's angles for the weapon and the arm. They also
-- share `recover`, which returns the last pose, about halfway back to the still.

local function swingPoses(a, isHeavy)
    local S, top, bottom = a.S, isHeavy and -140 or -128, isHeavy and 48 or 34
    local hipY, chestDrop = a.isSmall and 0 or 1, isHeavy and 1 or 0
    local function slow(heavy, light)
        return isHeavy and heavy or light
    end
    return {
        { rest = true, ms = 90 },
        { hipX = -1, lean = -1, elbow = 1, arm = { -50, 0.85 }, weaponAngle = -80, ms = slow(110, 80) },
        { hipX = -1, lean = -S(2), arm = { -80, 0.9 }, weaponAngle = top, ms = slow(130, 90), flare = -1 },
        with(
            { hipX = -1, lean = -S(2), chestDrop = 1, arm = { -84, 0.88 }, weaponAngle = top - 6 },
            { ms = slow(170, 120), flare = -1 }
        ),
        with(
            { hipX = S(2), lean = S(2), arm = { -34, 0.98 }, weaponAngle = -26 },
            { streak = 100, ms = 40, flare = S(3), hit = true },
            feet(a.step)
        ),
        with(
            { hipX = S(2), hipY = hipY, lean = S(3), chestDrop = chestDrop, arm = { 26, 0.98 }, weaponAngle = bottom },
            { streak = 62, streakWidth = 0.2, ms = 60, flare = S(4), phase = 1, sway = 1 },
            feet(a.step)
        ),
        with(
            { hipX = S(2), hipY = hipY, lean = S(3), chestDrop = chestDrop, arm = { 30, 0.96 } },
            { weaponAngle = bottom + 4, ms = slow(170, 120), flare = S(2), phase = 2, sway = 1 },
            feet(a.step)
        ),
        with(a.recover(bottom + 4, 30), feet(round(a.step / 2))),
    }
end

local function thrustPoses(a)
    local S, step = a.S, a.step
    local level = a.weaponAngle + turn(a.weaponAngle, 4) * 0.6
    return {
        { rest = true, ms = 90 },
        { hipX = -1, lean = -1, elbow = -1, arm = { 110, 0.45 }, weaponAngle = level, ms = 80 },
        { hipX = -S(2), lean = -S(1), elbow = -1, arm = { 130, 0.55 }, weaponAngle = 2, ms = 110, flare = -1 },
        with(
            { hipX = -S(2), lean = -S(2), chestDrop = 1, elbow = -1, arm = { 136, 0.62 }, weaponAngle = 1 },
            { ms = 120, flare = -1 }
        ),
        with(
            { hipX = S(3), lean = S(2), arm = { 8, 0.97 }, weaponAngle = 2, ms = 50, flare = S(3), hit = true },
            { effect = drawThrust, keepEffect = true },
            feet(step + 1)
        ),
        with(
            { hipX = S(3), lean = S(3), arm = { 10, 0.98 }, weaponAngle = 3, ms = 110 },
            { flare = S(4), phase = 1, sway = 1 },
            feet(step + 1)
        ),
        with({ hipX = S(2), lean = S(1), arm = { 40, 0.6 }, weaponAngle = 5, ms = 90, flare = 1 }, feet(step)),
        a.recover(5, 40),
    }
end

local function castPoses(a)
    local S, up = a.S, -90
    local step = a.isSmall and 1 or S(2)
    local function glowing(size)
        return { effect = glow(size), keepEffect = true }
    end
    return {
        { rest = true, ms = 100 },
        { lean = 0, chestDrop = 1, arm = { 10, 0.7 }, weaponAngle = up, ms = 90 },
        with({ lean = -1, arm = { -30, 0.85 }, weaponAngle = up - 6, ms = 110 }, glowing(2)),
        with({ lean = -1, arm = { -36, 0.9 }, weaponAngle = up - 8, ms = 120, sway = 1, phase = 1 }, glowing(3)),
        with(
            { hipX = S(1), lean = S(2), arm = { -6, 0.98 }, weaponAngle = up + 34, ms = 70, flare = S(2), hit = true },
            glowing(5),
            feet(step)
        ),
        with(
            { hipX = S(1), lean = S(2), arm = { -4, 0.98 }, weaponAngle = up + 36, ms = 120 },
            { flare = S(3), phase = 1, sway = 1 },
            glowing(4),
            feet(step)
        ),
        { hipX = 1, lean = 1, arm = { 6, 0.85 }, weaponAngle = up + 16, ms = 90, flare = 1 },
        a.recover(up + 6, 10),
    }
end

-- Holds the bow out, pulls the other hand back to the cheek, and lets go.
local function shootPoses(a, J)
    local tilt = (a.weaponAngle + 180) % 180 - 90
    local upright = a.weaponAngle - (math.abs(tilt) > 14 and tilt or 0)
    local shoulderX = J.otherArm and J.otherArm.shoulder[1] or J.axis - J.halfShoulders
    local function pull(t, lean)
        return { lerp(J.axis + J.height * 0.22, shoulderX - 1, t) + (lean or 0), J.neck + J.height * 0.05 }
    end
    local out = { -4, 0.97 }
    local function drawn(pose)
        return with(pose, { arm = out, weaponAngle = upright, effect = drawBow, keepEffect = true })
    end
    return {
        { rest = true, ms = 90 },
        { arm = { a.armAngle * 0.4, 0.9 }, weaponAngle = upright, otherHand = pull(0), ms = 90, chestDrop = 1 },
        drawn({ otherHand = pull(0.4), ms = 100 }),
        drawn({ lean = -1, otherHand = pull(0.8, -1), ms = 110 }),
        drawn({ lean = -1, otherHand = pull(1, -1), ms = 190, hit = true }),
        with(
            { lean = 0, arm = out, weaponAngle = upright, otherHand = pull(1.1), ms = 60, flare = 1 },
            { effect = looseArrow, keepEffect = true }
        ),
        { arm = { a.armAngle * 0.3, 0.95 }, weaponAngle = upright, otherHand = pull(0.9), ms = 110, flare = 1 },
        { arm = { a.armAngle * 0.7, 0.9 }, weaponAngle = lerp(upright, a.weaponAngle, 0.5), ms = 100 },
    }
end

local function punchPoses(a)
    local S = a.S
    return {
        { rest = true, ms = 90 },
        { hipX = -1, lean = -1, elbow = -1, arm = { 100, 0.5 }, ms = 90 },
        { hipX = -1, lean = -S(2), elbow = -1, arm = { 125, 0.5 }, ms = 90, flare = -1 },
        { hipX = -1, lean = -S(2), chestDrop = 1, elbow = -1, arm = { 130, 0.55 }, ms = 110 },
        with({ hipX = S(3), lean = S(2), arm = { -4, 0.98 }, ms = 60, flare = S(3), hit = true }, feet(a.step)),
        with(
            { hipX = S(3), lean = S(3), arm = { 0, 0.98 }, ms = 130, flare = S(3), phase = 1, sway = 1 },
            feet(a.step)
        ),
        with({ hipX = S(1), lean = S(1), arm = { 30, 0.75 }, ms = 90, flare = 1 }, feet(round(a.step / 2))),
        { hipX = 0, lean = 0, arm = { lerp(30, a.armAngle, 0.6), 0.85 }, ms = 90 },
    }
end

local function bitePoses(R)
    local S = scaler(R, 40)
    return {
        { rest = true, ms = 90 },
        with({ hipX = -S(1), hipY = 1, pitch = 1, ms = 90 }, fourFeet(0, 0)),
        with({ hipX = -S(3), hipY = 1, pitch = S(2), headY = 1, ms = 130 }, fourFeet(0, 0)),
        with({ hipX = -S(3), hipY = 2, pitch = S(2), headY = 1, ms = 130, sway = 2 }, fourFeet(0, 0)),
        with(
            { hipX = S(5), hipY = -S(2), pitch = -S(2), headX = S(2), ms = 60, sway = 2, phase = 1, hit = true },
            fourFeet(0, 0),
            { frontFoot = { S(7), -S(3) }, backFoot = { S(6), -S(2) } }
        ),
        with(
            { hipX = S(6), hipY = 1, pitch = S(1), headX = S(2), headY = S(2), ms = 140, sway = 2, phase = 2 },
            fourFeet(S(5), 0)
        ),
        with({ hipX = S(3), hipY = 1, ms = 90 }, fourFeet(S(3), 0)),
        with({ hipX = S(1), ms = 90 }, fourFeet(S(1), 0)),
    }
end

function M.attack(R, count)
    if R.type == "beast" then
        return sample(bitePoses(R), count)
    end
    local J, S = R.joints, scaler(R, 34)
    local weapon, arm, isSmall = J.weapon, J.weaponArm, J.height < SMALL
    local a = { S = S, isSmall = isSmall, step = isSmall and 2 or S(4), armAngle = 40 }
    a.weaponAngle = weapon and weapon.angle or 0
    if arm then
        a.armAngle = math.deg(math.atan(arm.hand[2] - arm.shoulder[2], arm.hand[1] - arm.shoulder[1]))
    end
    function a.recover(weaponAngle, armAngle)
        return {
            hipX = 1,
            lean = 1,
            arm = { armAngle + turn(armAngle, a.armAngle) * 0.55, 0.85 },
            weaponAngle = weaponAngle + turn(weaponAngle, a.weaponAngle) * 0.55,
            ms = 100,
            flare = 1,
        }
    end

    local kind = R.kind
    if not weapon or (kind ~= "bow" and weapon.length < 3) then
        kind = "unarmed"
    end
    local poses
    if kind == "blade" or kind == "axe" then
        poses = swingPoses(a, kind == "axe")
    elseif kind == "spear" then
        poses = thrustPoses(a)
    elseif kind == "staff" then
        poses = castPoses(a)
    elseif kind == "bow" then
        poses = shootPoses(a, J)
    else
        poses = punchPoses(a)
    end
    return sample(poses, count)
end

function M.hit(R, count)
    local S, isBeast = scaler(R, 34, 1), R.type == "beast"
    local step = { backFoot = { -S(1), 0 }, backHindFoot = { -S(1), 0 } }
    return sample({
        with(
            { hipX = -S(2), hipY = isBeast and 1 or 0, lean = -S(4), headX = -1, pitch = isBeast and -2 or nil },
            { chestDrop = 0, otherX = 2, flare = -S(3), ms = 110 },
            step
        ),
        with(
            { hipX = -S(1), lean = -S(3), chestDrop = 1, pitch = isBeast and -1 or nil },
            { otherX = 1, flare = -1, sway = 1, ms = 120 },
            step
        ),
        with({ hipX = 0, lean = -S(1), chestDrop = 1, sway = 1, phase = 1, ms = 110 }, step),
    }, count)
end

function M.fall(R, count)
    local S = scaler(R, 34, 1)
    if R.type == "beast" then
        return sample({
            { hipX = -S(2), pitch = -2, ms = 110 },
            { hipX = -S(2), hipY = S(3), pitch = 1, ms = 110 },
            { hipY = S(6), pitch = 3, headY = S(2), ms = 110 },
            { hipY = S(9), pitch = 1, headY = S(3), ms = 100 },
            { hipY = S(8), headY = S(2), ms = 80 },
            { hipY = S(9), headY = S(3), ms = 600 },
        }, count)
    end
    return sample({
        { hipX = -S(2), lean = -S(4), headX = -1, otherX = 2, flare = -S(2), ms = 110 },
        { hipX = -S(3), hipY = S(3), lean = -S(4), chestDrop = 1, flare = -S(2), ms = 110 },
        { spin = 38, hipY = S(1), lean = -S(1), weaponDrop = 0.4, weaponX = 0, ms = 90 },
        { spin = 72, weaponDrop = 0.8, weaponX = 1, ms = 80 },
        { spin = 90, hop = S(1), weaponDrop = 1, weaponX = 1, ms = 90 },
        { spin = 90, weaponDrop = 1, weaponX = 1, ms = 600 },
    }, count)
end

-- Crops each layer to its art, and notes its place as `x` and `y`. Whole canvases for every frame would fill the memory.
local function trimLayers(layers)
    local trimmed = {}
    for part, image in pairs(layers) do
        local x0, y0, x1, y1 = px.bounds(image)
        if x0 then
            trimmed[part] = px.crop(image, x0, y0, x1 - x0 + 1, y1 - y0 + 1)
            trimmed[part].x, trimmed[part].y = x0, y0
        end
    end
    return trimmed
end

-- Draws every action. `options.actions` gives the number of frames for each one, where 0 or nil skips it, and
-- `options.speed` is 1 for the normal speed. `options.dir` is -1 for a sprite that faces left.
-- Returns {tags =, w =, h =, originX =, originY =}. The canvas fits every frame, and the still's own canvas starts at
-- the origin. Each tag has a name and its frames. Each frame has `ms` and `layers`, an image for each part that shows,
-- cropped to its art, with its place as `x` and `y`.
function M.make(R, options)
    local counts, speed = options.actions or M.defaults, options.speed or 1
    local tags, frames = {}, {}
    for _, action in ipairs(M.actions) do
        local count = counts[action] or 0
        if count > 0 then
            local tag = { name = action, frames = {} }
            for n, pose in ipairs(M[action](R, count)) do
                tag.frames[n] = { layers = trimLayers(rig.frame(R, pose)), ms = max(20, round(pose.ms / speed)) }
                frames[#frames + 1] = tag.frames[n]
            end
            tags[#tags + 1] = tag
        end
    end

    local stillX, stillY = R.margin, R.margin
    local lastX, lastY = stillX + R.figure.w - 1, stillY + R.figure.h - 1
    local x0, y0, x1, y1 = stillX, stillY, lastX, lastY
    for _, frame in ipairs(frames) do
        for _, image in pairs(frame.layers) do
            x0, y0 = min(x0, image.x), min(y0, image.y)
            x1, y1 = max(x1, image.x + image.w - 1), max(y1, image.y + image.h - 1)
        end
    end
    local w, h = x1 - x0 + 1, y1 - y0 + 1
    for _, frame in ipairs(frames) do
        for part, image in pairs(frame.layers) do
            local mirrored = px.mirrorTo(options.dir, image)
            mirrored.x = options.dir < 0 and x1 - image.x - image.w + 1 or image.x - x0
            mirrored.y = image.y - y0
            frame.layers[part] = mirrored
        end
    end
    local originX = options.dir < 0 and x1 - lastX or stillX - x0
    return { tags = tags, w = w, h = h, originX = originX, originY = stillY - y0 }
end

return M
