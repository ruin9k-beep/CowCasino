-- CowCasino: core
-- Namespace, 1.12 compatibility helpers, game registry, chip wallet,
-- saved variables and slash commands.
--
-- The 1.12 client runs Lua 5.0 and has no "..." addon namespace, so every
-- file reaches the shared namespace through the CowCasino global.

CowCasino = CowCasino or {}
CowCasino.ns = CowCasino.ns or {}
local ns = CowCasino.ns

local ADDON_NAME = "CowCasino"

ns.games = {}      -- id -> game definition
ns.gameOrder = {}  -- list of ids, in the order they appear on the menu
ns.partyGames = {} -- party modes shown inside a game's window (Party Blackjack, Party Craps)

local PREFIX = "|cffffd100CowCasino|r"

-- Is an item (by id) in the bags (backpack and the four bag slots)?
function ns:HasItem(itemId)
    local key = "item:" .. itemId .. ":"
    for bag = 0, 4 do
        for slot = 1, ns.BagSlots(bag) do
            local link = ns.BagLink(bag, slot)
            if link and string.find(link, key, 1, true) then return true end
        end
    end
    return false
end

-- Is there a spell by this name in the spellbook (some clients teach
-- companions as spells)?
function ns:KnowsSpell(name)
    for i = 1, 1024 do
        local n = ns.SpellNameAt(i)
        if not n then return false end
        if n == name then return true end
    end
    return false
end

-- A companion pet: its item in the bags, its spell, or (where the client
-- has one) the pet journal. names: the pet's name, or a list of the names
-- clients give it (OctoWoW's spellbook has "Whiskers" for "Whiskers the Rat").
function ns:HasCompanion(names, itemId)
    if type(names) ~= "table" then names = { names } end
    if itemId and self:HasItem(itemId) then return true end
    for _, name in ipairs(names) do
        if self:KnowsSpell(name) then return true end
    end
    if C_PetJournal and C_PetJournal.GetNumPets and C_PetJournal.GetPetInfoByIndex then
        local ok, _, owned = pcall(C_PetJournal.GetNumPets)
        for i = 1, (ok and owned or 0) do
            local _, _, isOwned, customName, _, _, _, speciesName = C_PetJournal.GetPetInfoByIndex(i)
            for _, name in ipairs(names) do
                if isOwned ~= false and (speciesName == name or customName == name) then return true end
            end
        end
    end
    return false
end

function ns:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. ": " .. tostring(msg))
end

---------------------------------------------------------------------------
-- 1.12 compatibility helpers
---------------------------------------------------------------------------
-- Lua 5.0 has no % operator, and math.mod keeps the sign of `a`.
function ns.Mod(a, b)
    local r = ns.mod(a, b)
    if r < 0 then r = r + b end
    return r
end

function ns.SetEnabled(widget, enabled)
    if enabled then widget:Enable() else widget:Disable() end
end

function ns.SetShown(widget, shown)
    if shown then widget:Show() else widget:Hide() end
end

-- 1.12's UIPanelButtonTemplate looks up its textures by the button's global
-- name, so a nameless button errors when clicked. Every templated button
-- gets a unique name from here.
local nameCount = 0
function ns:NewName()
    nameCount = nameCount + 1
    return "CowCasinoButton" .. nameCount
end

function ns.Trim(s)
    return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end

-- Fonts bigger than the 1.12 templates offer.
function ns:BigFont(fs, size)
    fs:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size or 20)
    return fs
end

-- Sounds: games use the retail-style keys; these are the 1.12 names.
local SOUNDS = {
    IG_MAINMENU_OPTION              = "igMainMenuOption",
    IG_MAINMENU_OPTION_CHECKBOX_ON  = "igMainMenuOptionCheckBoxOn",
    IG_CHARACTER_INFO_OPEN          = "igCharacterInfoOpen",
    IG_CHARACTER_INFO_CLOSE         = "igCharacterInfoClose",
    LOOT_WINDOW_COIN_SOUND          = "LOOTWINDOWCOINSOUND",
    UI_EPICLOOT_TOAST               = "LEVELUPSOUND",
    RAID_WARNING                    = "RaidWarning",
    IG_QUEST_FAILED                 = "igQuestFailed",
    IG_PLAYER_INVITE                = "igPlayerInvite",
}

function ns:Sound(key)
    local name = SOUNDS[key]
    if name then ns.PlaySound(name) end
end

---------------------------------------------------------------------------
-- The clock: one frame runs every timer in the addon (1.12 has no C_Timer).
--   ns:After(seconds, func)          once, after a delay
--   local job = ns:Every(seconds, func)   func(dt, now) about every `seconds`
--                                    (0: every frame); dt is the time since
--                                    its last run. job.paused = true skips it.
-- A timer that errors is reported and the others still run.
---------------------------------------------------------------------------
local timers, jobs = {}, {}
local clock = ns.CreateFrame("Frame")
clock:Hide()

local function Report(err)
    if geterrorhandler then geterrorhandler()(err) else error(err, 0) end
end

local function RunJobs(dt, now)
    for _, j in ipairs(jobs) do
        if not j.paused then
            j.wait = j.wait + dt
            if j.wait >= j.interval then
                local ran = j.wait
                j.wait = 0
                local ok, err = pcall(j.func, ran, now)
                if not ok then Report(err) end
            end
        end
    end
end

local function RunTimers(now)
    local i = 1
    while i <= ns.getn(timers) do
        local t = timers[i]
        if now >= t.at then
            table.remove(timers, i)
            local ok, err = pcall(t.func)
            if not ok then Report(err) end
        else
            i = i + 1
        end
    end
end

clock:SetScript("OnUpdate", function()
    local now = GetTime()
    RunJobs(arg1 or 0, now)
    RunTimers(now)
    if ns.getn(timers) == 0 and ns.getn(jobs) == 0 then this:Hide() end
end)

function ns:Every(interval, func)
    local job = { interval = interval or 0, wait = 0, func = func }
    table.insert(jobs, job)
    clock:Show()
    return job
end

-- ns:After timers still waiting (for tests).
function ns:PendingTimers() return ns.getn(timers) end

function ns:After(delay, func)
    table.insert(timers, { at = GetTime() + delay, func = func })
    clock:Show()
end

---------------------------------------------------------------------------
-- Game registry
-- A game is a table with:
--   id          unique string key
--   name        shown on the menu
--   description one short line under the name
--   icon        texture path for the menu row
--   category    the menu tab it's under: "cards", "board", "luck" or "party"
--   multiplayer true if it can be played with your group (a blue border on
--               the menu, and it's under the Multiplayer tab)
--   Build(self, panel)   called once, the first time the game is opened
--   OnShow(self)         optional, every time the game is opened
--   OnHide(self)         optional, every time the player leaves the game
---------------------------------------------------------------------------
function ns:RegisterGame(game)
    assert(type(game) == "table" and game.id, "CowCasino: game needs an id")
    if self.games[game.id] then return end
    self.games[game.id] = game
    table.insert(self.gameOrder, game.id)
end

---------------------------------------------------------------------------
-- Chip wallet, shared by every game. Pretend chips only.
---------------------------------------------------------------------------
ns.START_CHIPS = 1000

-- 1234567 -> "1,234,567"; 12.5 -> "12.5"
function ns:FormatChips(n)
    n = n or 0
    if n == math.floor(n) then
        local s = tostring(math.floor(math.abs(n)))
        local out = ""
        while string.len(s) > 3 do
            out = "," .. string.sub(s, -3) .. out
            s = string.sub(s, 1, string.len(s) - 3)
        end
        return (n < 0 and "-" or "") .. s .. out
    end
    local s = string.format("%.2f", n)
    s = string.gsub(s, "0$", "")
    return s
end
-- The same, as a plain function (every game's local Fmt).
function ns.Fmt(n) return ns:FormatChips(n) end

function ns:SpendChips(amount)
    if amount <= 0 or self.db.chips < amount then return false end
    self.db.chips = self.db.chips - amount
    self:UpdateChipsDisplay()
    return true
end

-- Chips are always whole. Blackjack's odd amounts round in the player's
-- favor: a 3:2 blackjack and a surrender's half back round up, and so does
-- insurance (half the bet), so an insured hand still breaks even (or a chip
-- better) against a dealer blackjack.
function ns.BlackjackPay(bet) return bet + math.ceil(bet * 1.5) end   -- bet back plus 3:2
function ns.SurrenderBack(bet) return math.ceil(bet / 2) end
function ns.InsuranceCost(bet) return math.ceil(bet / 2) end

-- Bets: keep the last bet affordable. FitBet drops it to the most you can
-- stake in steps of `step`; FreshBet also restarts a bet that fell to zero
-- (after a fresh stack) at `start`; FitList steps down a list of allowed
-- bets to the biggest you can cover.
function ns:FitBet(bet, step)
    if bet > self.db.chips then return math.floor(self.db.chips / step) * step end
    return bet
end
function ns:FreshBet(bet, step, start)
    if bet < step or bet > self.db.chips then
        return math.min(start or 25, math.floor(self.db.chips / step) * step)
    end
    return bet
end
-- Where value is in list (default: 1).
function ns.IndexOf(list, value, default)
    for i, v in ipairs(list) do
        if v == value then return i end
    end
    return default or 1
end

-- One round's result into a game's stats: wagered, won (paid back), net,
-- biggestWin (the best net win) and bestMultiplier, each where the game keeps
-- it. payout: what came back (0 for a loss). staked: the bet was already
-- counted in wagered when it was placed. Returns the win (payout - bet).
function ns:RecordResult(s, bet, payout, mult, staked)
    bet, payout = bet or 0, payout or 0
    local win = payout - bet
    if s.wagered and not staked then s.wagered = s.wagered + bet end
    if s.won then s.won = s.won + payout end
    if s.net then s.net = s.net + win end
    if s.biggestWin and win > s.biggestWin then s.biggestWin = win end
    if mult and s.bestMultiplier and mult > s.bestMultiplier then s.bestMultiplier = mult end
    return win
end

-- A bet nudged by amount: from 0 up to maxBet and the chips you have.
function ns:NudgeBet(bet, amount, maxBet)
    return math.max(0, math.min(maxBet, bet + amount, math.max(0, self.db.chips)))
end

function ns:FitList(list, bet)
    if bet <= self.db.chips then return bet end
    local i = 1
    for k, v in ipairs(list) do if v == bet then i = k end end
    while i > 1 and list[i] > self.db.chips do i = i - 1 end
    return list[i]
end

local function Whole(n) return math.floor((n or 0) + 0.5) end

function ns:AddChips(amount)
    self.db.chips = self.db.chips + Whole(amount)
    if self.db.chips > self.db.bestChips then self.db.bestChips = self.db.chips end
    self:UpdateChipsDisplay()
end

-- Out of chips: under 1 chip (the smallest bet any game takes) with nothing
-- still in play anywhere - no bet out, no spin turning, no seat at a table.
-- Each game reports its own chips in play with game:ChipsInPlay().
-- MainMenu.lua then sends you to the menu to pick a fresh stack.
ns.REBUY_AMOUNTS = { 1000, 10000, 50000 }

function ns:ChipsInPlay()
    for _, game in pairs(self.games) do
        if game.ChipsInPlay and game:ChipsInPlay() then return true end
    end
    for _, party in ipairs(self.partyGames) do   -- part of a game's window, not menu games
        if party.ChipsInPlay and party:ChipsInPlay() then return true end
    end
    return false
end

-- Games holding chips right now, in menu order: { game, name, menuId, canGiveUp }.
-- Party tables can't be given up from Options; you leave them in the game.
function ns:InPlay()
    local out = {}
    for _, id in ipairs(self.gameOrder) do
        local game = self.games[id]
        if game.ChipsInPlay and game:ChipsInPlay() then
            local can = game.Abandon ~= nil and (game.CanAbandon == nil or game:CanAbandon())
            table.insert(out, { game = game, name = game.name or id, menuId = id, canGiveUp = can })
        end
    end
    for _, party in ipairs(self.partyGames) do
        if party.ChipsInPlay and party:ChipsInPlay() then
            table.insert(out, { game = party, name = party.name, menuId = party.parent, canGiveUp = false })
        end
    end
    return out
end

-- Give up everything that can be (for Start over). True if nothing is left in play.
function ns:GiveUpAll()
    for _, p in ipairs(self:InPlay()) do
        if p.canGiveUp then p.game:Abandon() end
    end
    return not self:ChipsInPlay()
end

function ns:IsBroke()
    return self.db.chips < 1 and not self:ChipsInPlay()
end

-- Status text for a game whose smallest bet you can't cover.
function ns:LowChipsText(minBet)
    if self.db.chips < 1 then
        if self:PlaysFree(self.games[self.currentGame or ""]) then
            return "Out of chips! Pick a fresh stack from the menu, or play your group for free."
        end
        return "Out of chips! Back to the menu for a fresh stack..."
    end
    return "Not enough chips for the smallest bet here (" .. self:FormatChips(minBet) .. "). Try another game."
end

-- A game's stats from scratch: ns.db[game.dbKey or game.id].stats back to
-- game.defaultStats, then game:OnStatsReset(d) for anything else the game
-- keeps (a history, a stats line on screen).
function ns:ResetStats(game)
    local d = self.db and self.db[game.dbKey or game.id]
    if not d then return end
    if game.defaultStats then
        d.stats = {}
        for k, v in pairs(game.defaultStats) do d.stats[k] = v end
    end
    if game.OnStatsReset then game:OnStatsReset(d) end
end

-- A game you can play without chips: the party games, and the board games and
-- Deathroll against your group. These open with an empty wallet.
function ns:PlaysFree(game)
    if not game then return false end
    return game.freePlay == true or game.category == "party" or game.category == "board"
end

-- A fresh stack is a fresh start for the chip games: their stats begin again,
-- and so does your best chip count. A game that also plays for free keeps its
-- record (wins against your friends aren't the stack's): only the chips it
-- counted start over.
local CHIP_STATS = { "wagered", "won", "biggestWin" }
function ns:RebuyChips(amount)
    self.db.chips = amount or self.START_CHIPS
    self.db.rebuys = self.db.rebuys + 1
    self.db.bestChips = self.db.chips
    self.freeOnly = nil
    for id, game in pairs(self.games) do
        if self:PlaysFree(game) then
            local d = self.db[game.dbKey or id]
            for _, key in ipairs(CHIP_STATS) do
                if d and d.stats and d.stats[key] then d.stats[key] = 0 end
            end
        else
            self:ResetStats(game)
        end
    end
    self:UpdateChipsDisplay()
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local defaults = {
    point = { "CENTER", "CENTER", 0, 0 },
    cardArt = "plain",   -- id of the selected card art pack (Cards.lua)
    minimap = { angle = 225, hide = false },
}

local loader = ns.CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function()
    if arg1 ~= ADDON_NAME then return end
    this:UnregisterEvent("ADDON_LOADED")

    CowCasinoDB = CowCasinoDB or {}
    for k, v in pairs(defaults) do
        if CowCasinoDB[k] == nil then CowCasinoDB[k] = v end
    end
    ns.db = CowCasinoDB

    local db = CowCasinoDB
    if db.chips == nil then db.chips = ns.START_CHIPS end
    db.bestChips = db.bestChips or db.chips
    db.rebuys = db.rebuys or 0

    -- Older versions could leave half chips (Blackjack 3:2 and insurance):
    -- round them, rounding a half up.
    db.chips = Whole(db.chips)
    db.bestChips = Whole(db.bestChips)
    if db.partybj and db.partybj.seat and db.partybj.seat.stack then
        db.partybj.seat.stack = Whole(db.partybj.seat.stack)
    end
    if db.holdem and db.holdem.seat and db.holdem.seat.stacks then
        for i, n in pairs(db.holdem.seat.stacks) do db.holdem.seat.stacks[i] = Whole(n) end
    end

    -- Pachinko was removed in 0.23: balls left in its tray (or in flight at
    -- logout) are cashed in at the 1 chip each they cost.
    local refund
    if db.pachinko then
        refund = (db.pachinko.tray or 0) + (db.pachinko.inFlight or 0)
        if refund > 0 then db.chips = db.chips + refund end
        db.pachinko = nil
    end

    -- The menu's own game order, "Multiplayer games first" and the Recent tab
    -- are gone (favorites and the filter tabs do that job): drop what they saved.
    db.order, db.mpFirst, db.recent = nil, nil, nil
    if db.menuFilter == "recent" then db.menuFilter = nil end

    ns:BuildMainFrame()
    ns:BuildMinimapButton()
    ns:Print("loaded. Type /casino to open.")
    if refund and refund > 0 then
        ns:Print("Pachinko has closed: your " .. refund .. " balls were cashed in for " .. ns:FormatChips(refund) .. " chips.")
    end
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_COWCASINO1 = "/casino"
SlashCmdList["COWCASINO"] = function(msg)
    msg = strlower(ns.Trim(msg))
    if msg == "reset" then
        ns:SetScale(1)
        ns.db.point = { "CENTER", "CENTER", 0, 0 }
        ns:RestorePosition()
        ns:Print("window position and size reset.")
    elseif msg == "minimap" then
        ns:SetMinimapButtonShown(ns.db.minimap.hide)
        ns:Print(ns.db.minimap.hide and "minimap button hidden. Type /casino minimap to bring it back."
            or "minimap button shown.")
    elseif msg == "net" then
        ns.Net:Report()
    elseif msg == "help" then
        ns:Print("/casino - open or close the casino")
        ns:Print("/casino reset - move the window back to the center, at normal size")
        ns:Print("/casino minimap - show or hide the minimap button")
        ns:Print("/casino net - check that party play can reach your group")
    else
        ns:Toggle()
    end
end
