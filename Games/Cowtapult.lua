-- CowCasino: Cowtapult (a prototype). Two catapults either side of a hill
-- take turns flinging cows at each other. While you aim you only see the
-- first few metres of the flight; the rest is judgement. Built on the board
-- kit (BoardKit.lua) for its lobby, challenges, Resign and rematches; the
-- ground, the flight and the damage are in CowtapultRules.lua.
--
-- It's made to need very little of the addon channel. The ground comes from
-- the challenge's own number, and both clients fly every cow themselves, so
-- a shot is one short message. Party messages (after the kit's lobby ones):
--   M;id;n;x,angle,power,landing,hp,hp   shot n (sent again until it's answered)
--   K;id;n                               got shot n
--   W;id;n;x;angle                       aiming shot n: at most one every 1.5 s,
--                                        only when it changed (never the power)
--   Y;id;n                               still here, with n shots (every 10 s)
-- The line at the foot of the field shows what the channel is doing.
--
-- Drawing is capped at 30 frames a second, one frame per step of the flight.
-- (An addon can't slow the client's own drawing, only how often it changes
-- what's on screen.)
local ns = CowCasino.ns
local Net = ns.Net
local Kit = ns.BoardKit
local R = ns.CowtapultRules

local C = setmetatable({}, { __index = Kit })
C.__index = C

local FPS         = 30
local FRAME       = 1 / FPS
local AIM_EVERY   = 1.5      -- seconds between aim messages (WoW Forever gives back about one send a second)
local RESEND      = 3        -- a shot not answered goes again after this, then twice as long each time
local RESEND_MAX  = 24
local STILL_HERE  = 10       -- "still here", so a lost message is noticed soon
local ASK_GAP     = 2        -- asking for missed shots, at most this often
local CATCH_UP    = 10       -- missed shots sent at a time
local BLAST_TIME  = 0.5
local FIELD_X, FIELD_Y = 10, -6
local GUIDE_DOTS  = 6
local COLORS = { a = { 0.35, 0.6, 1 }, b = { 1, 0.4, 0.3 } }
local SKY, GROUND, GRASS = { 0.10, 0.14, 0.24 }, { 0.30, 0.20, 0.11 }, { 0.25, 0.50, 0.18 }

---------------------------------------------------------------------------
-- A game
---------------------------------------------------------------------------
function C:Mode() return "party" end

-- Whose shot it is. In practice you fire both catapults.
function C:Turn(g)
    if g.kind == "practice" or g.pos.turn == g.me then return "me" end
    return "them"
end

-- Can we aim and fire right now?
function C:CanAim(g) return g ~= nil and not g.anim and not R.Result(g.pos) and self:Turn(g) == "me" end

function C:SideOwner(g, side)
    if g.kind == "practice" then return R.names[side] end
    return side == g.me and "You" or g.opp
end

local function NewGame(kind, me, opp, id, blind)
    local g = { kind = kind, me = me, opp = opp, id = id, blind = blind, moves = {}, mismatched = 0, resent = 0,
        heard = GetTime(), pinged = GetTime(), aim = { a = { angle = 45, power = 60 }, b = { angle = 45, power = 60 } },
        sent0 = Net.sentCount, sends = {}, peak = 0 }
    g.pos = R.New(id)
    g.view = g.pos
    g.aim.a.x, g.aim.b.x = g.pos.x.a, g.pos.x.b
    return g
end

function C:TurnText(g)
    if g.kind == "practice" then return R.names[g.pos.turn] .. " catapult: aim and fire." end
    if self:Turn(g) == "me" then return "Your shot." end
    return "Waiting for " .. g.opp .. "'s shot."
end

function C:Start(kind, me, opp, id, _, _, option)
    local g = NewGame(kind, me, opp, id, tostring(option) == "1")
    self.S.game, self.S.over, self.S.resignArmed = g, nil, nil
    if kind == "party" then
        self.db.party = { id = id, opp = opp, me = me, moves = g.moves, blind = g.blind }
        local s = self.db.stats
        s.games, s.partyGames = s.games + 1, s.partyGames + 1
        if ns.Dealer then ns.Dealer:SetPlayer(self, opp) end
    end
    ns:PlayGameSound(self.db, "newHand")
    self:SetStatus((kind == "party" and ("You're on the " .. string.lower(R.names[me]) .. ". ") or "") .. self:TurnText(g))
    self:Refresh()
end

function C:PlaySolo()
    if self.S.game or self.S.posted then return end
    self:Start("practice", "a", nil, tostring(math.random(100000, 999999)), nil, nil, self.db.blind)
end

-- A shot joins the game (its cow flies when `show`). False if it isn't allowed.
function C:Advance(g, shot, show)
    local by, from = g.pos.turn, g.pos
    local after, f, same = R.Fire(from, shot)
    if not after then return false end
    if not same then g.mismatched = g.mismatched + 1 end
    table.insert(g.moves, R.Encode(shot))
    g.pos = after
    g.aim[by].x, g.aim[by].angle = after.x[by], shot.angle
    g.theirAim = nil
    if show then
        g.view = { h = from.h, hp = from.hp, x = after.x, turn = by, n = from.n, seed = from.seed }
        g.anim = { f = f, by = by, at = GetTime(), dmg = { a = from.hp.a - after.hp.a, b = from.hp.b - after.hp.b } }
    else
        g.view = after
    end
    return true
end

function C:Fire()
    local g = self.S.game
    if not self:CanAim(g) then return end
    local aim = g.aim[g.pos.turn]
    local shot = { x = aim.x, angle = aim.angle, power = aim.power }
    if not self:Advance(g, shot, true) then return end
    if g.kind == "party" then
        g.unacked = { n = g.pos.n, at = GetTime(), first = GetTime(), wait = RESEND }
        self:SendShot(g, g.pos.n)
    end
    ns:Sound("IG_MAINMENU_OPTION")
    self:SetStatus("Cow away!")
    self:Refresh()
end

-- The cow has landed: what it did, and whether that's the game.
function C:Landed(g)
    local a = g.anim
    g.anim, g.view = nil, g.pos
    g.blast = not a.f.out and { x = a.f.x, y = a.f.y, at = GetTime() } or nil
    g.last = g.blast
    local foe = R.Other(a.by)
    local who = self:SideOwner(g, a.by)
    local text
    if a.dmg[foe] > 0 then text = (a.f.hit == foe and "Direct hit" or "Splash hit") .. " for " .. a.dmg[foe] .. "!"
    elseif a.dmg[a.by] > 0 then text = who .. " hit " .. (who == "You" and "yourself" or "their own catapult") .. " for " .. a.dmg[a.by] .. "!"
    elseif a.f.out then text = "Out of the field."
    else text = "Missed by " .. math.max(1, math.floor(math.abs(a.f.x - g.pos.x[foe]) / R.METRE + 0.5)) .. " m." end
    if a.dmg.a + a.dmg.b > 0 then ns:Sound("IG_QUEST_FAILED") else ns:Sound("IG_MAINMENU_OPTION_CHECKBOX_ON") end
    if self:Settle(g) then return end
    self:SetStatus(text .. " " .. self:TurnText(g))
    self:Refresh()
end

-- Ends the game if a catapult is down. True if it did.
function C:Settle(g)
    local winner, why = R.Result(g.pos)
    if not winner then return false end
    g.anim, g.view = nil, g.pos
    self:Finish(winner, why)
    return true
end

function C:Finish(winner, why, how)
    local g = self.S.game
    if not g then return end
    g.anim, g.view = nil, g.pos
    if g.kind == "practice" then
        self.S.game, self.S.resignArmed = nil, nil
        self.S.over = { kind = "practice", ct = g }
        self:SetStatus(winner == "draw" and "Both catapults are down." or winner and (R.names[winner] .. " wins.") or "Practice over.")
        self:Refresh()
        return
    end
    Kit.Finish(self, winner, why, how)
    if self.S.over then self.S.over.ct = g end
    self:Refresh()
end

function C:Resign()
    local g = self.S.game
    if not g or self:Settle(g) then return end      -- (a deciding cow is still in the air: that's the result)
    Kit.Resign(self)
end

function C:ResignClick()
    local g = self.S.game
    if g and g.kind == "practice" then self:Finish() return end
    Kit.ResignClick(self)
end

function C:ResignButton()
    local g, b = self.S.game, self.ui.resign
    if g and b and g.kind == "practice" then
        b:SetText("End practice")
        ns.SetEnabled(b, true)
        return
    end
    Kit.ResignButton(self)
end

---------------------------------------------------------------------------
-- Aiming
---------------------------------------------------------------------------
function C:Adjust(what, by)
    local g = self.S.game
    if not self:CanAim(g) then return end
    local aim = g.aim[g.pos.turn]
    local lo, hi
    if what == "x" then lo, hi = R.Reach(g.pos, g.pos.turn)
    elseif what == "angle" then lo, hi = R.MIN_ANGLE, R.MAX_ANGLE
    else lo, hi = R.MIN_POWER, R.MAX_POWER end
    aim[what] = math.max(lo, math.min(hi, aim[what] + by))
    self:Refresh()
end

---------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------
function C:SendShot(g, n) Net:Send(self:Msg({ "M", g.id, n, g.moves[n] }), self.def.tag .. "-M" .. n) end
function C:Ack(g) Net:Send(self:Msg({ "K", g.id, g.pos.n }), self.def.tag .. "-K") end

-- They have our shots up to n.
function C:Acked(g, n)
    local u = g.unacked
    if not u or n < u.n then return end
    if u.wait == RESEND then g.reply = GetTime() - u.first end     -- (one that went again can't be timed)
    g.unacked = nil
end

-- They have more shots than we do: ask for them.
function C:AskMissed(g)
    if g.asked and GetTime() - g.asked < ASK_GAP then return end
    g.asked = GetTime()
    self:Ping(g)
end

function C:OnGameMessage(sender, kind, f, g)
    local n = tonumber(f[4] or "")
    if kind == "M" then
        if not n then return end
        if n > g.pos.n + 1 then self:AskMissed(g) return end
        if n == g.pos.n + 1 and self:Turn(g) == "them" and not R.Result(g.pos) then
            local shot = R.Decode(f[5])
            if not shot or not self:Advance(g, shot, true) then return end
            ns:PlayGameSound(self.db, "move")
            self:SetStatus(sender .. " fires!")
            self:Refresh()
        end
        self:Ack(g)
    elseif kind == "K" then
        if n then self:Acked(g, n) end
    elseif kind == "W" then
        local x, angle = tonumber(f[5] or ""), tonumber(f[6] or "")
        if n == g.pos.n + 1 and self:Turn(g) == "them" and x and angle then
            local lo, hi = R.Reach(g.pos, g.pos.turn)
            g.theirAim = { x = math.max(lo, math.min(hi, x)), angle = math.max(R.MIN_ANGLE, math.min(R.MAX_ANGLE, angle)) }
            g.dirty = true
        end
    elseif kind == "Y" then
        if not n then return end
        self:Acked(g, n)
        if n < g.pos.n then
            local last = math.min(g.pos.n, n + CATCH_UP)
            for i = n + 1, last do self:SendShot(g, i) end
            if g.unacked then g.unacked.at = GetTime() end
            if last < g.pos.n then self:Ping(g) end      -- (there's more: they'll ask)
        elseif n > g.pos.n then
            self:AskMissed(g)
        end
    elseif kind == "F" or kind == "C" then
        -- (a deciding cow still in the air here comes first)
        if not self:Settle(g) then Kit.OnGameMessage(self, sender, kind, f, g) end
    end
end

-- Ten times a second: shots not answered, the aim, "still here", the counts.
function C:Tick()
    if not self.db then return end
    Kit.Tick(self)
    local g, now = self.S.game, GetTime()
    if not g or g.kind ~= "party" then return end
    if now - g.pinged >= STILL_HERE then self:Ping(g) end
    local u = g.unacked
    if u and now - u.at >= u.wait then
        u.at, u.wait = now, math.min(RESEND_MAX, u.wait * 2)
        g.resent = g.resent + 1
        self:SendShot(g, u.n)
    end
    if self:CanAim(g) and now - (g.aimAt or 0) >= AIM_EVERY then
        local aim = g.aim[g.me]
        local text = table.concat({ g.pos.n + 1, aim.x, aim.angle }, ";")
        if text ~= g.aimSent then
            g.aimAt, g.aimSent = now, text
            Net:Send(self:Msg({ "W", g.id, text }), self.def.tag .. "-W")
        end
    end
    -- sends in the last second, for the line at the foot
    local new = Net.sentCount - g.sent0
    while (g.counted or 0) < new do
        g.counted = (g.counted or 0) + 1
        table.insert(g.sends, now)
    end
    while g.sends[1] and now - g.sends[1] >= 1 do table.remove(g.sends, 1) end
    g.peak = math.max(g.peak, ns.getn(g.sends))
    if self:Shown() then self:NetLine(g) end
end

function C:NetLine(g)
    local text = ""
    if g and g.kind == "party" then
        text = string.format("Sent %d (most in a second: %d)   Reply %s   Sent again %d   Disagreed %d",
            g.counted or 0, g.peak, g.reply and string.format("%.1fs", g.reply) or "-", g.resent, g.mismatched)
    end
    self.ui.net:SetText(text)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
-- Puts texture t at x, y on the field (y up), or hides it when it's off it.
function C:Put(t, x, y)
    if x < 0 or x > R.W or y < 0 then t:Hide() return end
    t:ClearAllPoints()
    t:SetPoint("CENTER", self.ui.board, "BOTTOMLEFT", x, math.min(y, R.H - 4))     -- (too high to see: it waits at the top edge)
    t:Show()
end

function C:DrawGround(pos)
    if self.drawnGround == pos.h then return end
    self.drawnGround = pos.h
    for c = 1, R.COLS do
        self.ui.ground[c]:SetHeight(pos.h[c])
        self.ui.grass[c]:SetPoint("BOTTOMLEFT", self.ui.board, "BOTTOMLEFT", (c - 1) * R.COL, pos.h[c] - 3)
    end
end

function C:DrawField()
    local ui, S = self.ui, self.S
    local g = S.game or (S.over and S.over.ct)
    local pos = g and g.view or self.idlePos
    self:DrawGround(pos)
    local aiming = S.game and self:CanAim(g)
    for _, side in ipairs(R.sides) do
        local cat = ui.cats[side]
        local x, angle = pos.x[side], g and g.aim[side].angle or 45
        if aiming and pos.turn == side then x = g.aim[side].x
        elseif S.game and g.theirAim and not g.anim and pos.turn == side then x, angle = g.theirAim.x, g.theirAim.angle end
        local cx, cy = R.Center(pos, x)
        self:Put(cat.body, cx, cy - 1)
        local ux, uy = R.Aim(side, angle)
        for i, t in ipairs(cat.barrel) do self:Put(t, cx + ux * (2 + i * 2.5), cy + uy * (2 + i * 2.5)) end
        cat.name:SetText(g and self:SideOwner(g, side) or R.names[side])
        cat.bar:SetWidth(math.max(1, pos.hp[side]))
    end
    -- the first few metres of the flight, evenly spaced
    local used = 0
    if aiming then
        local aim = g.aim[pos.turn]
        local f = R.Fly(pos, { x = aim.x, angle = aim.angle, power = aim.power }, R.GUIDE)
        local gap, gone = R.GUIDE / GUIDE_DOTS, 0
        for i = 2, f.steps do
            local dx, dy = f.px[i] - f.px[i - 1], f.py[i] - f.py[i - 1]
            local len = math.sqrt(dx * dx + dy * dy)
            while used < GUIDE_DOTS and len > 0 and (used + 1) * gap <= gone + len do
                used = used + 1
                local k = (used * gap - gone) / len
                self:Put(ui.guide[used], f.px[i - 1] + dx * k, f.py[i - 1] + dy * k)
            end
            gone = gone + len
        end
    end
    for i = used + 1, GUIDE_DOTS do ui.guide[i]:Hide() end
    -- where the last cow landed
    if g and g.last then self:Put(ui.mark, g.last.x, g.last.y) else ui.mark:Hide() end
    local wind = g and R.Wind(pos) or 0
    ui.wind:SetText(not g and "" or wind == 0 and "No wind" or
        (wind < 0 and "<< " or "") .. "Wind " .. math.abs(wind) .. (wind > 0 and " >>" or ""))
end

-- One frame, at most 30 a second.
function C:Frame()
    local g, ui = self.S.game, self.ui
    local shown = self:Shown()
    local a = g and g.anim
    if a then
        local step = math.floor((GetTime() - a.at) * R.STEPS) + 1
        if step >= a.f.steps then
            self:Landed(g)                -- (also when the window's closed: the game goes on)
        elseif shown then
            -- hidden flights: gone from sight after the same few metres
            local dx, dy = a.f.px[step] - a.f.px[1], a.f.py[step] - a.f.py[1]
            if g.blind and dx * dx + dy * dy > R.GUIDE * R.GUIDE then a.hidden = true end
            if a.hidden then ui.cow:Hide(); ui.patch:Hide()
            else
                self:Put(ui.cow, a.f.px[step], a.f.py[step])
                self:Put(ui.patch, a.f.px[step] + 1, a.f.py[step])
            end
        end
    end
    if not shown then return end
    g = self.S.game or (self.S.over and self.S.over.ct)
    if not (g and g.anim) then ui.cow:Hide(); ui.patch:Hide() end
    local b = g and g.blast
    if b then
        local t = (GetTime() - b.at) / BLAST_TIME
        if t >= 1 then g.blast = nil; ui.blast:Hide()
        else
            local size = 8 + 40 * t
            ui.blast:SetWidth(size); ui.blast:SetHeight(size)
            ui.blast:SetAlpha(1 - t)
            self:Put(ui.blast, b.x, b.y)
        end
    else
        ui.blast:Hide()
    end
    if g and g.dirty then g.dirty = nil; self:DrawField() end
end

function C:Refresh()
    local ui, S = self.ui, self.S
    if not ui.board then return end
    ns:UpdateChipsDisplay()
    self:RefreshIntro()
    self:DrawField()
    local g = S.game
    local can = self:CanAim(g)
    local pos = g and g.pos or self.idlePos
    local side = pos.turn
    if g and g.kind == "party" then side = g.me elseif g and g.anim then side = g.anim.by end
    local aim = g and g.aim[side]
    ui.angle.text:SetText("Angle |cffffffff" .. (aim and aim.angle or 45) .. "|r")
    ui.power.text:SetText("Power |cffffffff" .. (aim and aim.power or 60) .. "|r")
    local moved = aim and aim.x - pos.x[side] or 0
    ui.move.text:SetText("Roll |cffffffff" .. math.abs(moved) .. "/" .. R.MOVE .. "|r")
    for _, row in ipairs({ ui.angle, ui.power, ui.move }) do
        for _, b in ipairs(row.buttons) do ns.SetEnabled(b, can) end
    end
    ns.SetEnabled(ui.fire, can)
    self:NetLine(g or (S.over and S.over.ct))
    ui.go:Hide()
    ui.draw:Hide()
    ns.SetShown(ui.resign, g ~= nil)
    if g then self:ResignButton() end
    self:RefreshAfter()
end

function C:RefreshIntro()
    Kit.RefreshIntro(self)
    local intro = self.ui.intro
    intro.soloGo:SetText("Practice")
    ns.SetEnabled(intro.soloGo, not self.S.posted and not self.S.accepting)
end

function C:RefreshAfter()
    Kit.RefreshAfter(self)
    local over = self.S.game == nil and self.S.over
    if over and over.kind == "practice" then
        self.ui.again:SetText("Practice again")
        ns.SetEnabled(self.ui.again, not self.S.posted)
    end
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
function C:BuildField(panel)
    local ui = self.ui
    local field = ns.CreateFrame("Frame", nil, panel)
    field:SetPoint("TOPLEFT", panel, "TOPLEFT", FIELD_X, FIELD_Y)
    field:SetWidth(R.W); field:SetHeight(R.H)
    ui.board = field
    local function Box(layer, w, h, c, alpha)
        local t = field:CreateTexture(nil, layer)
        t:SetWidth(w); t:SetHeight(h)
        t:SetTexture(c[1], c[2], c[3], alpha or 1)
        return t
    end
    Box("BACKGROUND", 1, 1, SKY):SetAllPoints(field)
    ui.ground, ui.grass = {}, {}
    for c = 1, R.COLS do
        local t = Box("BORDER", R.COL, 1, GROUND)
        t:SetPoint("BOTTOMLEFT", field, "BOTTOMLEFT", (c - 1) * R.COL, 0)
        ui.ground[c] = t
        ui.grass[c] = Box("ARTWORK", R.COL, 3, GRASS)
    end
    ui.cats = {}
    for _, side in ipairs(R.sides) do
        local cat, color = { barrel = {} }, COLORS[side]
        cat.body = Box("OVERLAY", 16, 8, color)
        for i = 1, 4 do cat.barrel[i] = Box("OVERLAY", 3, 3, { 0.9, 0.9, 0.9 }) end
        local corner = side == "a" and "TOPLEFT" or "TOPRIGHT"
        local dx = side == "a" and 6 or -6
        cat.name = field:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cat.name:SetPoint(corner, field, corner, dx, -4)
        local back = Box("ARTWORK", R.HP, 6, { 0, 0, 0 }, 0.6)
        back:SetPoint(corner, field, corner, dx, -18)
        cat.bar = Box("OVERLAY", R.HP, 6, color)
        cat.bar:SetPoint(corner, field, corner, dx, -18)
        ui.cats[side] = cat
    end
    ui.wind = field:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    ui.wind:SetPoint("TOP", field, "TOP", 0, -4)
    ui.guide = {}
    for i = 1, GUIDE_DOTS do ui.guide[i] = Box("OVERLAY", 2, 2, { 1, 0.9, 0.4 }) end
    ui.mark = Box("OVERLAY", 4, 4, { 1, 0.55, 0.1 })
    -- (their own frame, so they're over everything else)
    local top = ns.CreateFrame("Frame", nil, field)
    top:SetAllPoints(field)
    ui.cow = top:CreateTexture(nil, "ARTWORK")
    ui.cow:SetWidth(8); ui.cow:SetHeight(6); ui.cow:SetTexture(1, 1, 1, 1)
    ui.patch = top:CreateTexture(nil, "OVERLAY")
    ui.patch:SetWidth(3); ui.patch:SetHeight(3); ui.patch:SetTexture(0, 0, 0, 1)
    ui.blast = top:CreateTexture(nil, "BORDER")
    ui.blast:SetTexture(1, 0.6, 0.15, 1)
    ui.cow:Hide(); ui.patch:Hide(); ui.blast:Hide(); ui.mark:Hide()
end

-- A row of controls: its label, then a button per step.
function C:AimRow(panel, y, what, steps)
    local game = self
    local row = { buttons = {} }
    row.text = ns.UI.Text(panel, "GameFontNormal", 14, y - 5, 80)
    for i, step in ipairs(steps) do
        local by = step[2]
        local b = ns.UI.Button(panel, step[1], 34, function() game:Adjust(what, by) end)
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", 98 + (i - 1) * 37, y)
        row.buttons[i] = b
    end
    return row
end

function C:Build(panel)
    local game, ui, def = self, self.ui, self.def
    self.db = ns:SetupGame(panel, self.id, {
        defaults = { mode = "party", stake = 50, side = "a", blind = "0" },
        stats = Kit.defaultStats,
        sounds = def.sounds,
        felt = def.felt,
    })
    self.panel = panel
    self.idlePos = R.New(4)
    self:BuildField(panel)
    ui.status = ns.UI.Text(panel, "GameFontNormalSmall", 14, -226, 352, "CENTER")
    ui.angle = self:AimRow(panel, -252, "angle", { { "-5", -5 }, { "-1", -1 }, { "+1", 1 }, { "+5", 5 } })
    ui.power = self:AimRow(panel, -276, "power", { { "-5", -5 }, { "-1", -1 }, { "+1", 1 }, { "+5", 5 } })
    ui.move = self:AimRow(panel, -300, "x", { { "<<", -R.MOVE }, { "<", -4 }, { ">", 4 }, { ">>", R.MOVE } })
    ui.fire = ns.UI.Button(panel, "Fire", 106, function() game:Fire() end, 46)
    ui.fire:SetPoint("TOPLEFT", panel, "TOPLEFT", 260, -264)
    ui.net = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ui.net:SetPoint("BOTTOM", panel, "BOTTOM", 0, 3)

    self:BuildBottom(panel)
    ui.resign:ClearAllPoints()
    ui.resign:SetPoint("BOTTOM", panel, "BOTTOM", 0, 19)     -- (no draw offers to share the row with)
    ui.intro.onSolo = function() game:PlaySolo() end
    -- beside the side to play: whether a flying cow stays in sight
    ui.partySide:ClearAllPoints()
    ui.partySide:SetPoint("LEFT", ui.intro.partyRow, "LEFT", 0, 0)
    ui.blind = ns.UI.Stepper(ui.intro.partyRow, {
        list = { "0", "1" }, width = 120,
        label = function(v) return "Flight |cffffffff" .. (v == "1" and "hidden" or "in sight") .. "|r" end,
        get = function() return game.db.blind end,
        set = function(v) game.db.blind = v end,
        locked = function() return game.S.game ~= nil or game.S.posted ~= nil end,
        onChange = function() game:Refresh() end,
    })
    ui.blind:SetPoint("RIGHT", ui.intro.partyRow, "RIGHT", 0, 0)
    table.insert(ui.pickers, ui.blind)

    ui.options = ns:GameOptions(self, panel, {
        rules = def.rulesText,
        onReset = function() ns:ResetStats(game) end,
        db = function() return game.db end,
        sounds = def.sounds,
        settings = true,
        build = function(o) game:BuildResignOption(o) end,
        refresh = function(o) o.resignStep:Refresh() end,
    })

    -- a game from before a reload
    local p = self.db.party
    if p then
        local g = NewGame("party", p.me, p.opp, p.id, p.blind)
        for _, text in ipairs(p.moves or {}) do
            local shot = R.Decode(text)
            if not shot or not self:Advance(g, shot, false) then break end
        end
        p.moves = g.moves
        self.S.game = g
        self:Ping(g)
        if self:Settle(g) then return end
        self:SetStatus("Your game with " .. tostring(p.opp) .. " is still on. " .. self:TurnText(g))
    else
        self:Welcome()
    end
    self:Refresh()
end

---------------------------------------------------------------------------
local Cowtapult = Kit.New({
    id = "cowtapult",
    name = "Cowtapult",
    description = "Fling cows over the hill at your friend's catapult.",
    category = "party",
    multiplayer = true,
    icon = "Interface\\AddOns\\CowCasino\\Art\\CowtapultIcon",   -- painted (dev/art-src/make_game_icons.py)
    dealer = { idle = "Mind the wind. And the cow." },
    tag = "CT",
    rules = R,
    felt = { 0.07, 0.10, 0.07, 0.94 },
    option = "blind",
    offerNote = function(o) return o.option == "1" and ", flight hidden" or "" end,
    practice = "On your own (you fire both catapults)",
    sounds = { { key = "move", label = "The other side fires", default = "tick" } },
    rulesText = "Two catapults, one hill. Take turns flinging a cow at the other side: set the angle and the power, "
        .. "roll a little if you like, and Fire.\n\n"
        .. "While you aim, dots show the first 6 metres of the flight and no more. The wind pushes the cow all the way; "
        .. "it changes after each side has had a shot. A cow that flies above the field waits at its top edge.\n\n"
        .. "Each catapult has 100 health. A direct hit takes 40, a near miss less, and your own cow can hurt you too. "
        .. "First to knock out the other wins.\n\n"
        .. "The challenger picks who's on the left (the left fires first) and whether the cow stays in sight. With "
        .. "the flight hidden it vanishes after those first 6 metres, and you only see where it lands.\n\n"
        .. "The small line at the bottom shows the party messages this game is using.",
}, C)

local since = 0
ns:Every(0, function(dt)
    since = since + dt
    if since < FRAME - 0.001 then return end      -- (a hair early is fine: two frames at 60 fps are 1/30)
    since = math.min(since - FRAME, FRAME / 2)    -- (what's over counts to the next; a long stall doesn't)
    if Cowtapult.ui.board then Cowtapult:Frame() end
end)

ns:RegisterGame(Cowtapult)
