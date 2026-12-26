-- The image format and the pixel helpers.
--
-- An image is a flat list of colours with its size: {w = width, h = height, colour, colour, ...}. A colour is one
-- number, packed as Aseprite packs it, and 0 is clear. The pixel at x, y has the index i = y * w + x + 1, so
-- x = (i - 1) % w and y = (i - 1) // w. The other files use these two sums wherever they walk through pixels.

local M = {}

local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt

-- The steps to a pixel's four and eight neighbours.
M.N4 = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
M.N8 = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }

function M.round(v)
    return floor(v + 0.5)
end

-- Returns a clear image.
function M.new(w, h)
    local t = { w = w, h = h }
    for i = 1, w * h do
        t[i] = 0
    end
    return t
end

-- Returns the colour at x, y, which is clear outside the image.
function M.get(im, x, y)
    if x < 0 or y < 0 or x >= im.w or y >= im.h then
        return 0
    end
    return im[y * im.w + x + 1]
end

-- Sets the colour at x, y, unless that is outside the image.
function M.set(im, x, y, c)
    if x >= 0 and y >= 0 and x < im.w and y < im.h then
        im[y * im.w + x + 1] = c
    end
end

function M.copy(im)
    local t = { w = im.w, h = im.h }
    for i = 1, im.w * im.h do
        t[i] = im[i]
    end
    return t
end

function M.rgba(c)
    return c & 255, (c >> 8) & 255, (c >> 16) & 255, (c >> 24) & 255
end

function M.pack(r, g, b, a)
    return r | (g << 8) | (b << 16) | ((a or 255) << 24)
end

-- Returns how light a colour looks, from 0 to 255.
function M.lum(c)
    local r, g, b = M.rgba(c)
    return 0.3 * r + 0.59 * g + 0.11 * b
end

-- Returns a colour's hue in degrees, its saturation from 0 to 1, and its value from 0 to 255.
function M.hsv(c)
    local r, g, b = M.rgba(c)
    local mx, mn = max(r, g, b), min(r, g, b)
    local d = mx - mn
    local h = 0
    if d > 0 then
        if mx == r then
            h = 60 * (((g - b) / d) % 6)
        elseif mx == g then
            h = 60 * ((b - r) / d + 2)
        else
            h = 60 * ((r - g) / d + 4)
        end
    end
    return h, mx > 0 and d / mx or 0, mx
end

-- Returns how different two colours look.
function M.dist(a, b)
    local r1, g1, b1 = M.rgba(a)
    local r2, g2, b2 = M.rgba(b)
    return sqrt(0.3 * (r1 - r2) ^ 2 + 0.59 * (g1 - g2) ^ 2 + 0.11 * (b1 - b2) ^ 2)
end

-- Returns a mirror image.
function M.flip(im)
    local o = M.new(im.w, im.h)
    for y = 0, im.h - 1 do
        for x = 0, im.w - 1 do
            o[y * im.w + x + 1] = im[y * im.w + im.w - x]
        end
    end
    return o
end

-- Mirrors an image when dir is -1, and returns it as it is when dir is 1.
function M.mirrorTo(dir, im)
    return dir < 0 and M.flip(im) or im
end

-- Returns the first and last columns and rows that aren't clear, as x0, y0, x1, y1, or nil for a clear image.
function M.bounds(im)
    local x0, y0, x1, y1 = 1e9, 1e9, -1, -1
    for y = 0, im.h - 1 do
        for x = 0, im.w - 1 do
            local v = im[y * im.w + x + 1]
            if v and v ~= 0 then
                x0 = min(x0, x)
                x1 = max(x1, x)
                y0 = min(y0, y)
                y1 = max(y1, y)
            end
        end
    end
    if x1 < 0 then
        return nil
    end
    return x0, y0, x1, y1
end

-- The place of pixel i in an image w wide.
function M.spot(i, w)
    return { (i - 1) % w, (i - 1) // w }
end

-- The box round a list of pixels in an image w wide, or nil for an empty list.
function M.box(list, w)
    if #list == 0 then
        return nil
    end
    local box = { x0 = math.huge, y0 = math.huge, x1 = -1, y1 = -1 }
    for _, i in ipairs(list) do
        local x, y = (i - 1) % w, (i - 1) // w
        box.x0, box.y0, box.x1, box.y1 = min(box.x0, x), min(box.y0, y), max(box.x1, x), max(box.y1, y)
    end
    return box
end

-- Returns a w by h image, cut out from x0, y0.
function M.crop(im, x0, y0, w, h)
    local o = M.new(w, h)
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            o[y * w + x + 1] = M.get(im, x + x0, y + y0)
        end
    end
    return o
end

-- Draws `src` over `dst`, moved by dx, dy.
function M.over(dst, src, dx, dy)
    dx, dy = dx or 0, dy or 0
    for y = 0, src.h - 1 do
        for x = 0, src.w - 1 do
            local c = src[y * src.w + x + 1]
            if c ~= 0 then
                M.set(dst, x + dx, y + dy, c)
            end
        end
    end
end

-- Returns the connected groups of pixels where test(i) is true, each as a list of indexes. `nb` is N4, or N8 when left
-- out.
function M.comps(w, h, test, nb)
    nb = nb or M.N8
    local seen, out = {}, {}
    for i = 1, w * h do
        if not seen[i] and test(i) then
            local q, k = { i }, 1
            seen[i] = true
            while q[k] do
                local x, y = (q[k] - 1) % w, (q[k] - 1) // w
                for _, d in ipairs(nb) do
                    local u, v = x + d[1], y + d[2]
                    if u >= 0 and v >= 0 and u < w and v < h then
                        local j = v * w + u + 1
                        if not seen[j] and test(j) then
                            seen[j] = true
                            q[#q + 1] = j
                        end
                    end
                end
                k = k + 1
            end
            out[#out + 1] = q
        end
    end
    return out
end

-- Returns the distance from a point to a path of points, the nearest segment, and how far along it from 0 to 1.
function M.segdist(px, py, P)
    local best, bi, bt = 1e9, 1, 0
    for i = 1, max(1, #P - 1) do
        local a, b = P[i], P[i + 1] or P[i]
        local vx, vy = b[1] - a[1], b[2] - a[2]
        local L = vx * vx + vy * vy
        local t = L > 0 and max(0, min(1, ((px - a[1]) * vx + (py - a[2]) * vy) / L)) or 0
        local d = sqrt((px - a[1] - t * vx) ^ 2 + (py - a[2] - t * vy) ^ 2)
        if d < best then
            best, bi, bt = d, i, t
        end
    end
    return best, bi, bt
end

-- Calls fn(x, y, t, i) for each pixel of a line, where t runs from 0 to 1.
function M.line(a, b, fn)
    local n = max(1, math.ceil(max(abs(b[1] - a[1]), abs(b[2] - a[2]))))
    for i = 0, n do
        local t = i / n
        fn(M.round(a[1] + (b[1] - a[1]) * t), M.round(a[2] + (b[2] - a[2]) * t), t, i)
    end
end

-- Returns where the elbow goes, for an arm from a to b with bones l1 and l2 long. `bend` is 1 or -1, for the side.
function M.ik(a, b, l1, l2, bend)
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local d = sqrt(dx * dx + dy * dy)
    d = max(min(d, l1 + l2 - 0.01), abs(l1 - l2) + 0.01)
    local k = math.acos(max(-1, min(1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d))))
    local t = math.atan(dy, dx) + (bend or 1) * k
    return { a[1] + l1 * math.cos(t), a[2] + l1 * math.sin(t) }
end

-- Doubles an image and keeps its slanted edges sharp, with the EPX method.
local function epx(im)
    local w, h = im.w, im.h
    local o = { w = w * 2, h = h * 2 }
    local g = M.get
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            local p = im[y * w + x + 1]
            local a, b, c, d = g(im, x, y - 1), g(im, x + 1, y), g(im, x - 1, y), g(im, x, y + 1)
            local i = (2 * y) * (2 * w) + 2 * x + 1
            local j = i + 2 * w
            o[i] = (c == a and c ~= d and a ~= b) and a or p
            o[i + 1] = (a == b and a ~= c and b ~= d) and b or p
            o[j] = (d == c and d ~= b and c ~= a) and c or p
            o[j + 1] = (b == d and b ~= a and d ~= c) and d or p
        end
    end
    return o
end

-- Turns an image clockwise by `deg` degrees about `piv`, which lands on `to`, on a W by H canvas. A quarter turn keeps
-- every pixel. Reading from a copy at 8 times the size avoids ragged edges, and `im.big` keeps that copy for later.
function M.rotate(im, piv, deg, to, W, H)
    local o = M.new(W, H)
    local x0, y0, x1, y1 = M.bounds(im)
    if not x0 then
        return o
    end
    if not im.big then
        local c = M.crop(im, x0 - 1, y0 - 1, x1 - x0 + 3, y1 - y0 + 3)
        im.bx, im.by = x0 - 1, y0 - 1
        im.big = epx(epx(epx(c)))
    end
    local big = im.big
    local t = math.rad(deg)
    local cs, sn = math.cos(t), math.sin(t)
    local R = 0
    for _, p in ipairs({ { x0, y0 }, { x1, y0 }, { x0, y1 }, { x1, y1 } }) do
        R = max(R, sqrt((p[1] - piv[1]) ^ 2 + (p[2] - piv[2]) ^ 2))
    end
    R = math.ceil(R) + 2
    for y = max(0, floor(to[2] - R)), min(H - 1, floor(to[2] + R)) do
        for x = max(0, floor(to[1] - R)), min(W - 1, floor(to[1] + R)) do
            local X, Y = x - to[1], y - to[2]
            local sx, sy = cs * X + sn * Y + piv[1] - im.bx, -sn * X + cs * Y + piv[2] - im.by
            local ix, iy = floor((sx + 0.5) * 8 + 1e-6), floor((sy + 0.5) * 8 + 1e-6)
            if ix >= 0 and iy >= 0 and ix < big.w and iy < big.h then
                o[y * W + x + 1] = big[iy * big.w + ix + 1]
            end
        end
    end
    return o
end

return M
