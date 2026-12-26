-- Works out which way a sprite faces, and finds its parts.

local parts = require("parts")
local px = require("pixels")

local M = {}

-- Returns -1 for left or 1 for right. The weapon's side decides, and then the face. A four-legged body looks away from
-- its thin end. Most sprites face left, so anything unclear counts as left.
local function facing(figure, options)
    if options.facing == "left" then
        return -1
    elseif options.facing == "right" then
        return 1
    end
    local proposal = parts.propose(figure, options)
    if not proposal then
        return 1
    end
    local w, body = figure.w, figure.body
    if proposal.type == "beast" then
        local x0, y0, x1, y1 = px.bounds(body)
        local quarter, left, right = (x1 - x0) * 0.24, 0, 0
        for i = 1, w * figure.h do
            local x, y = (i - 1) % w, (i - 1) // w
            if body[i] ~= 0 and y < y0 + (y1 - y0) * 0.6 then
                left = left + (x < x0 + quarter and 1 or 0)
                right = right + (x > x1 - quarter and 1 or 0)
            end
        end
        return right > left * 2.4 and 1 or -1
    end
    local tip, axis = proposal.tip, proposal.axis
    if tip and math.abs(tip[1] - axis) > proposal.height * 0.12 then
        return tip[1] > axis and 1 or -1
    elseif proposal.grip then
        return proposal.side
    end
    local headX, headCount, faceX, faceCount = 0, 0, 0, 0
    for i = 1, w * figure.h do
        if proposal.labels[i] == parts.HEAD then
            headX, headCount = headX + (i - 1) % w, headCount + 1
            if parts.skin(body[i]) then
                faceX, faceCount = faceX + (i - 1) % w, faceCount + 1
            end
        end
    end
    return faceCount > 2 and faceX / faceCount - headX / headCount > 0.3 and 1 or -1
end

-- Finds the parts of an image. `options` can set `weapon`, `facing`, and `body`, as `parts.propose` describes.
-- `labels` in the result lines up with the image. `figure` and `proposal` face right.
function M.find(im, options)
    local figure = parts.read(im)
    if not px.bounds(figure.body) then
        return nil, "There is nothing to animate here."
    end
    local dir = facing(figure, options)
    if dir < 0 then
        figure = parts.read(px.flip(im))
    end
    local proposal, problem = parts.propose(figure, options)
    if not proposal then
        return nil, problem
    end
    return {
        dir = dir,
        figure = figure,
        proposal = proposal,
        labels = px.mirrorTo(dir, proposal.labels),
        kind = proposal.kind,
        type = proposal.type,
    }
end

return M
