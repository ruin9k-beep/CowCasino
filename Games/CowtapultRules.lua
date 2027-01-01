-- CowCasino: Cowtapult's rules: the ground, the wind, a cow's flight and the
-- damage it does. No screen and no messages here (that's Cowtapult.lua).
--
-- Both players' clients work every shot out for themselves from the same few
-- numbers, so a whole flight costs one short message. For that to come out
-- the same everywhere, the flight is whole-number arithmetic: positions are
-- in 1/1024 of a pixel, one step is 1/30 of a second, and every number stays
-- under 2^24 (exact even where a client does its sums in single precision).
-- Only the launch uses sin and cos, and it's rounded straight away. Each shot
-- also carries its result, so a client that ever disagreed would notice.
--
-- The field is W x H pixels, 4 pixels to the metre, y up from the bottom.
-- pos: seed, n (shots so far), turn, h (ground height per column), x and hp
-- (each by side "a" left, "b" right).
local ns = CowCasino.ns

local R = {}
ns.CowtapultRules = R

local W, H, COL = 360, 216, 4
local SUB, MAXP = 1024, 100
R.W, R.H, R.COL, R.COLS = W, H, COL, W / COL
R.STEPS = 30                 -- steps a second
R.METRE = 4
R.MOVE = 20                  -- how far you can roll before a shot
R.GUIDE = 24                 -- how much of the flight is shown while aiming (6 metres)
R.MIN_ANGLE, R.MAX_ANGLE, R.MIN_POWER, R.MAX_POWER = 5, 85, 10, 100
R.HP, R.DIRECT = 100, 40
local BODY, BLAST, BARREL = 8, 28, 11
local GRAVITY, LAUNCH = 68, 61.44        -- per step, in 1/1024 pixel
local MAX_STEPS = 900
local ZONE = { a = { 14, 110 }, b = { W - 110, W - 14 } }

R.sides = { "a", "b" }
R.names = { a = "Left", b = "Right" }
function R.Other(s) return s == "a" and "b" or "a" end

-- Whole-number pseudo-random numbers (never past 2^24).
local function Next(s) return ns.mod(s * 171 + 11213, 53125) end
local function Between(s, lo, hi) return lo + math.floor(s * (hi - lo + 1) / 53125) end

-- Wind, -12 to 12 (+ blows right). It changes every two shots, so both sides
-- shoot through the same wind.
function R.Wind(pos)
    local s = pos.seed
    for _ = 1, 20 + math.floor(pos.n / 2) do s = Next(s) end     -- (New uses the first 12)
    return Between(s, -12, 12)
end

function R.New(seed)
    seed = ns.mod(math.floor(tonumber(seed) or 0), 53125)
    local s, v = seed, {}
    for i = 1, 12 do s = Next(s); v[i] = s end
    local left, right = Between(v[5], 24, 46), Between(v[6], 24, 46)
    local mid, tall, wide = Between(v[7], 160, 200), Between(v[8], 35, 95), Between(v[9], 45, 70)
    local h = {}
    for c = 1, R.COLS do
        local x = (c - 0.5) * COL
        local y = left + (right - left) * x / W
        local d = (x - mid) / wide
        if d > -1 and d < 1 then y = y + tall * (1 - d * d) * (1 - d * d) end
        h[c] = math.floor(y + 0.5)
    end
    return { seed = seed, n = 0, turn = "a", h = h, hp = { a = R.HP, b = R.HP },
        x = { a = Between(v[10], 30, 80), b = W - Between(v[11], 30, 80) } }
end

function R.Ground(pos, x)
    local c = math.floor(x / COL) + 1
    return pos.h[math.max(1, math.min(R.COLS, c))]
end

-- How far left and right side may roll this turn.
function R.Reach(pos, side)
    local z, x = ZONE[side], pos.x[side]
    return math.max(z[1], x - R.MOVE), math.min(z[2], x + R.MOVE)
end

-- The middle of a catapult standing at x.
function R.Center(pos, x) return x, R.Ground(pos, x) + 5 end

-- The way a catapult points: right for "a", left for "b".
function R.Aim(side, angle)
    local rad = angle * math.pi / 180
    return (side == "a" and 1 or -1) * math.cos(rad), math.sin(rad)
end

local function Dist(x1, y1, x2, y2) return math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2)) end

-- One shot: { x, angle, power } from pos.turn. Returns { px, py (the flight, a
-- point a step), steps, x, y (where it ended), out (left the field), hit (the
-- side it struck), dmg = { a, b } }. With `upto`, only that many pixels of it.
function R.Fly(pos, shot, upto)
    local side = pos.turn
    local at = { a = pos.x.a, b = pos.x.b }
    at[side] = shot.x
    local ux, uy = R.Aim(side, shot.angle)
    local cx, cy = R.Center(pos, shot.x)
    local x, y = math.floor((cx + ux * BARREL) * SUB + 0.5), math.floor((cy + uy * BARREL) * SUB + 0.5)
    local vx = math.floor(shot.power * LAUNCH * ux + 0.5)
    local vy = math.floor(shot.power * LAUNCH * uy + 0.5)
    local wind = R.Wind(pos)
    local f = { px = { x / SUB }, py = { y / SUB }, steps = 1, dmg = { a = 0, b = 0 } }
    local gone = 0

    -- what's at this point: "ground", "out", a side, or nothing
    local function At(sx, sy)
        local fx, fy = sx / SUB, sy / SUB
        if fx < 0 or fx >= W then return "out" end
        for _, s in ipairs(R.sides) do
            local tx, ty = R.Center(pos, at[s])
            if (fx - tx) * (fx - tx) + (fy - ty) * (fy - ty) <= BODY * BODY then return s end
        end
        if fy <= R.Ground(pos, fx) then return "ground" end
    end

    local what
    while f.steps < MAX_STEPS do
        vx, vy = vx + wind, vy - GRAVITY
        local mx, my = x + math.floor(vx / 2), y + math.floor(vy / 2)
        what = At(mx, my)                -- (half way too: a fast cow can't skip past anything)
        if what then x, y = mx, my else x, y = x + vx, y + vy; what = At(x, y) end
        f.steps = f.steps + 1
        f.px[f.steps], f.py[f.steps] = x / SUB, y / SUB
        if upto then
            local k = f.steps
            gone = gone + Dist(f.px[k], f.py[k], f.px[k - 1], f.py[k - 1])
            if gone >= upto then return f end
        end
        if what then break end
    end
    f.x, f.y = f.px[f.steps], f.py[f.steps]
    f.out = what == "out" or what == nil
    if what == "a" or what == "b" then f.hit = what end
    if not f.out then
        for _, s in ipairs(R.sides) do
            local tx, ty = R.Center(pos, at[s])
            local d = Dist(f.x, f.y, tx, ty)
            if s == f.hit then f.dmg[s] = R.DIRECT
            elseif d < BLAST then f.dmg[s] = math.min(R.DIRECT - 5, math.floor(R.DIRECT * (BLAST - d) / (BLAST - BODY))) end
        end
    end
    return f
end

-- A shot as text: "x,angle,power" and its result ",landing,hp a,hp b".
function R.Encode(shot)
    return table.concat({ shot.x, shot.angle, shot.power, shot.land, shot.a, shot.b }, ",")
end

function R.Decode(text)
    local v = {}
    for i, part in ipairs(ns.Net.Split(text or "", ",")) do
        local n = tonumber(part)
        if not n or n ~= math.floor(n) then return nil end
        v[i] = n
    end
    if ns.getn(v) ~= 6 then return nil end
    return { x = v[1], angle = v[2], power = v[3], land = v[4], a = v[5], b = v[6] }
end

function R.Legal(pos, shot)
    local lo, hi = R.Reach(pos, pos.turn)
    return shot.x >= lo and shot.x <= hi and shot.angle >= R.MIN_ANGLE and shot.angle <= R.MAX_ANGLE
        and shot.power >= R.MIN_POWER and shot.power <= R.MAX_POWER
end

-- Fires a shot. Returns the new position, the flight, and whether the result
-- the shot carried (if it did) was the one worked out here. When they differ
-- the shooter's stands, so both sides go on from the same position. Returns
-- nothing for a shot that isn't allowed. Fills in the shot's result.
function R.Fire(pos, shot)
    if not R.Legal(pos, shot) then return nil end
    local f = R.Fly(pos, shot)
    local land = f.out and -1 or math.floor(f.x)
    local hp = { a = math.max(0, pos.hp.a - f.dmg.a), b = math.max(0, pos.hp.b - f.dmg.b) }
    local same = true
    if shot.land then
        same = shot.land == land and shot.a == hp.a and shot.b == hp.b
        for _, s in ipairs(R.sides) do      -- (nobody gains health or loses more than a shot can take)
            if shot[s] < 0 or shot[s] > pos.hp[s] or shot[s] < pos.hp[s] - R.DIRECT then return nil end
            hp[s] = shot[s]
        end
    else
        shot.land, shot.a, shot.b = land, hp.a, hp.b
    end
    local after = { seed = pos.seed, n = pos.n + 1, turn = R.Other(pos.turn), h = pos.h, hp = hp,
        x = { a = pos.x.a, b = pos.x.b } }
    after.x[pos.turn] = shot.x
    return after, f, same
end

-- The winner (a side or "draw") and why, or nil while it goes on.
function R.Result(pos)
    local a, b = pos.hp.a <= 0, pos.hp.b <= 0
    if a and b then return "draw", "both catapults are down" end
    if a then return "b", "the left catapult is down" end
    if b then return "a", "the right catapult is down" end
end
