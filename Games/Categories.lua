-- CowCasino: Categories, a party word game (on the room kit,
-- Games\RoomKit.lua).
--
-- Each round has a letter and six categories ("A zone", "Something in your
-- bags"). Everyone types an answer for each, starting with the letter, before
-- the clock runs out. Then the group looks at the answers one category at a
-- time and throws out the bad ones: an answer is out when more than half of
-- the other players reject it. A good answer nobody else gave scores 2; one
-- someone else gave too scores 1. Answers not starting with the letter don't
-- count ("the", "a" and "an" in front are skipped). Highest score after the
-- last round wins. Free to play: no chips move.
--
-- Messages (tag CG; the room kit's, and):
--   S;tid;phase;round;rounds;letter;cats;left;cat;flags;rejects;ready;gained;time;game
--     phase w waiting, a answering, j judging (category cat), r round over,
--     o game over; cats: the round's categories (numbers joined by "."); one
--     character a roster player: flags 0 out this round, 1 answering, 2 done;
--     rejects: votes against their answer to category cat (0-9); ready: 1
--     ready to move on; gained: the round's points, joined by ".";
--     game: counts the room's games, so round 1 of the next is a new round
--   A;tid;round;i;text      an answer, to the host
--   D;tid;round             done answering, to the host
--   B;tid;round;i;name;text everyone's answers, from the host (for judging)
--   X;tid;round;cat;name;on reject (on 1) or keep an answer, to the host
--   K;tid;round;cat         ready for the next category, to the host
--   N;tid;round             please send the answers again

local ns = CowCasino.ns
local Words = ns.SketchWords

local TAG = "CG"
local MAX_PLAYERS = 10
local CATS = 6
local TIMES = { 60, 90, 120, 150, 180 }
local ROUND_COUNTS = { 3, 5, 8 }
local JUDGE_TIME, REVEAL_TIME, GRACE = 25, 8, 4
local LETTERS = "ABCDEFGHIJKLMNOPRSTW"
local ANSWER_LEN = 30
local ART = "Interface\\AddOns\\CowCasino\\Art\\"

local CATEGORIES = {
    "A zone or city", "A creature", "Something in your bags", "A class or race", "A spell or ability",
    "A food or drink", "An animal", "A boss or villain", "Something you'd find in a tavern", "A weapon",
    "A color", "A country", "A job", "A board or card game", "A song or band", "A movie", "A TV show",
    "A famous person", "A sport", "A fruit or vegetable", "Something cold", "Something hot", "Something loud",
    "Something sticky", "Something that flies", "Something in the sea", "Something with wheels", "A body part",
    "A piece of clothing", "A tool", "A musical instrument", "Something in a kitchen", "A reason to be late",
    "An excuse for wiping", "A guild name", "A pet name", "A mount", "A dungeon or raid", "A profession",
    "A word for gold", "Something a goblin would sell", "Something an ogre would say", "A cocktail",
    "A dessert", "A breakfast food", "A city in the real world", "A river, lake or sea", "A plant or tree",
    "A bird", "A bug", "A villain's lair", "A superpower", "A gift", "A hobby", "Something in a bathroom",
    "Something you shout", "A school subject", "A video game", "A fairy tale character", "A brand",
    "A car", "A holiday", "A drink at a bar", "A pizza topping", "Something round", "Something you can't touch",
}

local DEFAULT_STATS = { games = 0, wins = 0, answers = 0, points = 0 }

local Game = {
    id = "categories",
    name = "Categories",
    description = "One letter, six categories, a clock. Unique answers score double.",
    category = "party",
    multiplayer = true,
    icon = ART .. "CategoriesIcon",   -- painted (dev/art-src/make_game_icons.py)
    wide = true,
}

local db
local ui = {}
-- The round as this client knows it.
local G = { phase = "w", round = 0, letter = "", cats = {}, cat = 0, answers = {}, flags = {}, rejects = {},
    ready = {}, gained = {}, mine = {}, myRejects = {} }
local HS = {}   -- the host's own: order, done, rejected (cat -> name -> true), votes, ready, until, used
local room
local Refresh

local function Me() return ns.Net:Me() end

local function Chars(text)
    local out = {}
    for i = 1, string.len(text or "") do table.insert(out, string.sub(text, i, i)) end
    return out
end

---------------------------------------------------------------------------
-- Rules (pure: tested on their own)
---------------------------------------------------------------------------
-- An answer as it's compared: no "the", "a" or "an" in front, letters and
-- digits only, lower case.
function Game.Key(text)
    local t = string.lower(Words.Clean(text or ""))
    t = string.gsub(t, "^the ", "")
    t = string.gsub(t, "^an? ", "")
    return Words.Norm(t)
end

function Game.Fits(text, letter)
    local k = Game.Key(text)
    return k ~= "" and string.sub(k, 1, 1) == string.lower(letter or "")
end

-- One category judged: answers[name] = text, out[name] = true when the
-- group threw it out. Returns how each did: "" blank, x wrong letter, r
-- thrown out, s shared (1 point), u unique (2 points), and the points.
function Game.Judge(letter, answers, out)
    local how, points, seen, keys = {}, {}, {}, {}
    for name, text in pairs(answers) do
        points[name] = 0
        if Game.Key(text) == "" then how[name] = ""
        elseif not Game.Fits(text, letter) then how[name] = "x"
        elseif out and out[name] then how[name] = "r"
        else
            local k = Game.Key(text)
            seen[k] = (seen[k] or 0) + 1
            keys[name] = k
        end
    end
    for name, k in pairs(keys) do
        if seen[k] > 1 then how[name], points[name] = "s", 1 else how[name], points[name] = "u", 2 end
    end
    return how, points
end

-- Thrown out: more than half of the other judges said so.
function Game.Out(votes, judges)
    return votes * 2 > judges
end

---------------------------------------------------------------------------
-- Party: the host
---------------------------------------------------------------------------
local function InRound(name)
    for _, n in ipairs(HS.order or {}) do if n == name then return true end end
    return false
end

-- A character a roster player.
local function PerPlayer(fn)
    local t = {}
    for _, p in ipairs(room.players) do table.insert(t, fn(p.name)) end
    return table.concat(t)
end

local function Flags()
    return PerPlayer(function(name)
        if not InRound(name) then return "0" end
        return (HS.done and HS.done[name]) and "2" or "1"
    end)
end

local function Rejects()
    local votes = HS.votes or {}
    return PerPlayer(function(name)
        local n = 0
        for _, target in pairs(votes) do if target[name] then n = n + 1 end end
        return tostring(math.min(9, n))
    end)
end

local function Ready()
    return PerPlayer(function(name) return (HS.ready and HS.ready[name]) and "1" or "0" end)
end

local function Gained()
    local t = {}
    for _, p in ipairs(room.players) do table.insert(t, (HS.gained and HS.gained[p.name]) or 0) end
    return table.concat(t, ".")
end

local function State()
    local left = G.deadline and math.max(0, math.floor(G.deadline - GetTime() + 0.5)) or 0
    return { G.phase, G.round, G.set.rounds, G.letter or "", table.concat(G.cats, "."), left, G.cat, Flags(), Rejects(),
        Ready(), (G.phase == "r" or G.phase == "o") and Gained() or "", G.set.time, HS.game or 0 }
end

local function GameOver()
    G.phase, G.deadline = "o", nil
    Game.CountGame()
    room:Broadcast()
    room:Offer()
    Refresh()
end

local function NeedPlayers() return 2 end

local function PickCats()
    local idx = {}
    for i = 1, ns.getn(CATEGORIES) do if not HS.used[i] then table.insert(idx, i) end end
    if ns.getn(idx) < CATS then
        HS.used = {}
        idx = {}
        for i = 1, ns.getn(CATEGORIES) do table.insert(idx, i) end
    end
    local out = {}
    for _ = 1, CATS do
        local k = math.random(1, ns.getn(idx))
        table.insert(out, idx[k])
        HS.used[idx[k]] = true
        table.remove(idx, k)
    end
    return out
end

local function NewRound()
    if ns.getn(room.players) < NeedPlayers() or G.round >= (G.set.rounds or 5) then
        GameOver()
        return
    end
    G.round = G.round + 1
    local n = math.random(1, string.len(LETTERS))
    G.letter = string.sub(LETTERS, n, n)
    G.cats = PickCats()
    G.cat = 0
    G.answers, G.mine, G.myRejects, G.gained = {}, {}, {}, {}
    HS.order, HS.done, HS.votes, HS.ready, HS.gained, HS.out = {}, {}, {}, {}, {}, {}
    for _, p in ipairs(room.players) do
        table.insert(HS.order, p.name)
        G.answers[p.name] = {}
    end
    G.phase = "a"
    G.deadline = GetTime() + (G.set.time or 90)
    ui.sent = nil
    ns:Sound("RAID_WARNING")
    room:Broadcast()
    room:Offer()
    Refresh()
end

-- Everyone's answers to everyone, a category at a time (from cat on).
local function SendAnswers(from)
    for i = from or 1, CATS do
        for _, name in ipairs(HS.order) do
            local a = G.answers[name] and G.answers[name][i]
            if a and a ~= "" then room:Send({ "B", room.tid, G.round, i, name, a }) end
        end
    end
end

local function StartCat(i)
    G.cat = i
    G.phase = "j"
    G.deadline = GetTime() + JUDGE_TIME
    HS.votes, HS.ready = {}, {}
    G.myRejects, ui.myReady = {}, nil
    room:Broadcast()
    Refresh()
end

local function StartJudging()
    G.deadline = nil
    SendAnswers(1)
    StartCat(1)
end

local function CatAnswers(i)
    local t = {}
    for _, name in ipairs(HS.order) do
        if room:Player(name) then t[name] = (G.answers[name] or {})[i] or "" end
    end
    return t
end

local function RoundOver()
    G.phase = "r"
    G.deadline = nil
    HS["until"] = GetTime() + REVEAL_TIME
    for name, n in pairs(HS.gained) do
        local p = room:Player(name)
        if p then p.score = p.score + n end
    end
    Game.CountRound(G.answers[Me()] or {}, HS.gained[Me()] or 0)
    room:Broadcast()
    Refresh()
end

-- Category i judged: who's thrown out, and the points.
local function EndCat()
    local i = G.cat
    local judges = 0
    for _, name in ipairs(HS.order) do if room:Player(name) then judges = judges + 1 end end
    local out = {}
    for _, name in ipairs(HS.order) do
        local n = 0
        for _, target in pairs(HS.votes) do if target[name] then n = n + 1 end end
        if Game.Out(n, judges - 1) then out[name] = true end
    end
    HS.out[i] = out
    local _, points = Game.Judge(G.letter, CatAnswers(i), out)
    for name, n in pairs(points) do HS.gained[name] = (HS.gained[name] or 0) + n end
    if i >= CATS then RoundOver() else StartCat(i + 1) end
end

local function AllIn(set)
    for _, name in ipairs(HS.order) do
        if room:Player(name) and not set[name] then return false end
    end
    return true
end

local function HostAnswer(name, i, text)
    if G.phase ~= "a" or not InRound(name) or HS.done[name] then return end
    i = tonumber(i or "")
    if not i or i < 1 or i > CATS then return end
    G.answers[name][i] = string.sub(Words.Clean(text), 1, ANSWER_LEN)
end

local function HostDone(name)
    if G.phase ~= "a" or not InRound(name) then return end
    HS.done[name] = true
    if AllIn(HS.done) then StartJudging() return end
    room:SendState()
    Refresh()
end

local function HostReject(name, cat, target, on)
    if G.phase ~= "j" or tonumber(cat or "") ~= G.cat or not InRound(name) or not InRound(target or "") or target == name then return end
    HS.votes[name] = HS.votes[name] or {}
    HS.votes[name][target] = on or nil
    room:SendState()
    Refresh()
end

local function HostReady(name, cat)
    if G.phase ~= "j" or tonumber(cat or "") ~= G.cat or not InRound(name) then return end
    HS.ready[name] = true
    if AllIn(HS.ready) then EndCat() return end
    room:SendState()
    Refresh()
end

local function HostStart()
    if not room:IsHost() or (G.phase ~= "w" and G.phase ~= "o") then return end
    if ns.getn(room.players) < NeedPlayers() then return end
    HS.used = HS.used or {}
    for _, p in ipairs(room.players) do p.score = 0 end
    G.round = 0
    HS.game = (HS.game or 0) + 1
    NewRound()
end

local function HostTick(now)
    if G.phase == "a" and G.deadline and now >= G.deadline + GRACE then
        StartJudging()
    elseif G.phase == "j" and G.deadline and now >= G.deadline then
        EndCat()
    elseif G.phase == "r" and now >= (HS["until"] or now) then
        NewRound()
    end
end

---------------------------------------------------------------------------
-- Party: everyone
---------------------------------------------------------------------------
local function IPlay()
    if not room:InRoom() or room.watching then return false end
    local _, i = room:Player(Me())
    return i ~= nil and (G.flags[i] or "0") ~= "0"
end

-- Send what's typed (the clock ran out, or Done).
local function SendMine()
    if ui.sent or G.phase ~= "a" or not IPlay() then return end
    ui.sent = true
    for i = 1, CATS do
        local text = string.sub(Words.Clean(ui.boxes and ui.boxes[i]:GetText() or ""), 1, ANSWER_LEN)
        G.mine[i] = text
        if room:IsHost() then
            HostAnswer(Me(), i, text)
        elseif text ~= "" then
            room:Send({ "A", room.tid, G.round, i, text })
        end
    end
    for i = 1, CATS do if ui.boxes then ui.boxes[i]:ClearFocus() end end
    if room:IsHost() then HostDone(Me()) else room:Send({ "D", room.tid, G.round }) end
    ns:Sound("IG_MAINMENU_OPTION")
    Refresh()
end

local function ClearBoxes()
    if not ui.boxes then return end
    for i = 1, CATS do
        ui.boxes[i]:SetText("")
        ui.boxes[i]:ClearFocus()
    end
end

local function ClientState(f)
    local was, wasRound, wasCat, wasGame = G.phase, G.round, G.cat, G.game
    G.phase = f[4] or "w"
    G.round = tonumber(f[5] or "") or 0
    G.set = { rounds = tonumber(f[6] or "") or 5, time = tonumber(f[15] or "") or 90 }
    G.letter = f[7] or ""
    G.cats = {}
    for _, c in ipairs(ns.Net.Split(f[8] or "", ".")) do if tonumber(c) then table.insert(G.cats, tonumber(c)) end end
    local left = tonumber(f[9] or "") or 0
    G.deadline = (G.phase == "a" or G.phase == "j") and (GetTime() + left) or nil
    G.cat = tonumber(f[10] or "") or 0
    G.flags, G.rejects, G.ready = Chars(f[11]), Chars(f[12]), Chars(f[13])
    G.gained = {}
    for i, v in ipairs(ns.Net.Split(f[14] or "", ".")) do G.gained[i] = tonumber(v) or 0 end
    G.game = f[16]
    -- (the next game can start on the round the last one ended on)
    if G.round ~= wasRound or G.game ~= wasGame then
        G.answers, G.mine, G.myRejects = {}, {}, {}
        ui.sent, ui.myReady = nil, nil
        if G.phase == "a" then
            -- back from a reload with our answers already in: they stand
            local _, i = room:Player(Me())
            if i and G.flags[i] == "2" then ui.sent = true end
            ClearBoxes()
            ns:Sound("RAID_WARNING")
        end
    end
    if G.cat ~= wasCat then G.myRejects, ui.myReady = {}, nil end
    if G.phase ~= "a" and was == "a" then SendMine() end
    if G.phase == "o" and was ~= "o" and not room.fresh then Game.CountGame() end
    if G.phase == "r" and was ~= "r" and not room.fresh then
        local _, i = room:Player(Me())
        Game.CountRound(G.mine, i and G.gained[i] or 0)
    end
    -- judging without the answers: ask again
    if G.phase == "j" and not next(G.answers) and (not ui.asked or GetTime() - ui.asked > 5) then
        ui.asked = GetTime()
        room:Send({ "N", room.tid, G.round })
    end
    Refresh()
end

function Game.CountRound(mine, points)
    local s = db.stats
    for i = 1, CATS do
        if mine[i] and mine[i] ~= "" then s.answers = s.answers + 1 end
    end
    s.points = s.points + points
end

function Game.CountGame()
    local s = db.stats
    s.games = s.games + 1
    local me, top = room:Player(Me()), 0
    for _, p in ipairs(room.players) do if p.score > top then top = p.score end end
    if me and top > 0 and me.score == top then
        s.wins = s.wins + 1
        ns:Sound("UI_EPICLOOT_TOAST")
    end
end

local function PartyReject(name)
    if G.phase ~= "j" or not IPlay() or name == Me() then return end
    local on = not G.myRejects[name]
    G.myRejects[name] = on or nil
    if room:IsHost() then HostReject(Me(), G.cat, name, on) else room:Send({ "X", room.tid, G.round, G.cat, name, on and "1" or "0" }) Refresh() end
end

local function PartyReady()
    if G.phase ~= "j" or not IPlay() or ui.myReady then return end
    ui.myReady = true
    if room:IsHost() then HostReady(Me(), G.cat) else room:Send({ "K", room.tid, G.round, G.cat }) Refresh() end
end

local function OnClientMessage(f)
    if f[2] == "B" and tonumber(f[4] or "") == G.round then
        local i, name = tonumber(f[5] or ""), f[6]
        if i and name then
            G.answers[name] = G.answers[name] or {}
            G.answers[name][i] = f[7] or ""
            Refresh()
        end
    end
end

room = ns.RoomKit.New({
    onAllReady = function() HostStart() end,
    tag = TAG, id = "categories", max = MAX_PLAYERS, watch = true,
    phase = function() return G.phase end,
    state = State,
    onState = ClientState,
    onHost = function()
        G.set = db.party
        G.phase, G.round, G.deadline, G.letter, G.cats, G.cat = "w", 0, nil, "", {}, 0
        G.answers, G.mine, G.gained = {}, {}, {}
        HS.order, HS.done, HS.votes, HS.ready, HS.gained = {}, {}, {}, {}, {}
    end,
    onDrop = function(name)
        -- what they'd sent this round goes with them; back before it's over, they start again
        if G.phase == "a" and HS.done[name] then HS.done[name], G.answers[name] = nil, {} end
        if G.phase == "a" and AllIn(HS.done) then StartJudging()
        elseif G.phase == "j" and AllIn(HS.ready) then EndCat() end
    end,
    onHostMessage = function(sender, f)
        if tonumber(f[4] or "") ~= G.round then return end
        local kind = f[2]
        if kind == "A" then HostAnswer(sender, f[5], f[6])
        elseif kind == "D" then HostDone(sender)
        elseif kind == "X" then HostReject(sender, f[5], f[6], f[7] == "1")
        elseif kind == "K" then HostReady(sender, f[5])
        elseif kind == "N" and (G.phase == "j" or G.phase == "r") and (not HS.resent or GetTime() - HS.resent > 5) then
            HS.resent = GetTime()
            SendAnswers(G.phase == "j" and G.cat or 1)
        end
    end,
    onClientMessage = OnClientMessage,
    onLobby = function()
        G.phase, G.answers, G.mine = "w", {}, {}
        G.round, G.game = 0, nil
        ui.sent, ui.myReady = nil, nil
        ClearBoxes()
    end,
    refresh = function() Refresh() end,
})

---------------------------------------------------------------------------
-- Display
---------------------------------------------------------------------------
local function Clock() return ns.UI.Countdown(G.deadline, "s") end

local function CatName(i) return CATEGORIES[G.cats[i] or 0] or "?" end

local function FlagOf(name, list)
    local _, i = room:Player(name)
    return i and list[i] or nil
end

local function RefreshAnswering()
    local mine = IPlay() and not ui.sent
    for i = 1, CATS do
        ui.catLabels[i]:SetText(CatName(i))
        ns.SetShown(ui.boxes[i], mine)
        ui.sentText[i]:SetText((not mine and G.mine[i]) and ("|cffffffff" .. G.mine[i] .. "|r") or "")
    end
    ns.SetShown(ui.done, mine)
end

local HOW_COLOR = { u = "|cff40ff40", s = "|cffffd100", x = "|cff808080", r = "|cffff5050" }

local function RefreshJudging()
    local answers = {}
    for _, p in ipairs(room.players) do
        if (FlagOf(p.name, G.flags) or "0") ~= "0" then answers[p.name] = (G.answers[p.name] or {})[G.cat] or "" end
    end
    local how = Game.Judge(G.letter, answers, nil)
    local me = IPlay()
    local judges = 0
    for _ in pairs(answers) do judges = judges + 1 end
    for i = 1, MAX_PLAYERS do
        local row, p = ui.rows[i], room.players[i]
        local a = p and answers[p.name]
        if a then
            local votes = tonumber(G.rejects[i] or "0") or 0
            local h = how[p.name]
            if h ~= "" and h ~= "x" and Game.Out(votes, judges - 1) then h = "r" end
            local text = a == "" and "|cff808080-|r" or ((HOW_COLOR[h] or "|cffffffff") .. a .. "|r")
            if h == "x" then text = text .. " |cff808080(not " .. G.letter .. ")|r" end
            row.name:SetText(p.name == Me() and (p.name .. " (you)") or p.name)
            row.answer:SetText(text)
            row.votes:SetText(votes > 0 and ("|cffff5050x" .. votes .. "|r") or "")
            local can = me and p.name ~= Me() and a ~= "" and h ~= "x"
            ns.SetShown(row.reject, can)
            if can then row.reject:SetText(G.myRejects[p.name] and "Keep" or "Reject") end
        else
            row.name:SetText(""); row.answer:SetText(""); row.votes:SetText("")
            ns.SetShown(row.reject, false)
        end
    end
    ns.SetShown(ui.next, me)
    if me then
        ui.next:SetText(ui.myReady and "Waiting..." or (G.cat >= CATS and "Done" or "Next"))
        ns.SetEnabled(ui.next, not ui.myReady)
    end
end

local function RefreshScores()
    local list = {}
    for i, p in ipairs(room.players) do table.insert(list, { name = p.name, score = p.score, gained = G.gained[i] or 0 }) end
    table.sort(list, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.name < b.name end)
    for i = 1, MAX_PLAYERS do
        local row, e = ui.rows[i], list[i]
        ns.SetShown(row.reject, false)
        row.votes:SetText("")
        if e then
            row.name:SetText(e.name == Me() and (e.name .. " (you)") or e.name)
            row.answer:SetText("|cffffffff" .. e.score .. "|r" .. (G.phase == "r" and ("  |cff40ff40+" .. e.gained .. "|r") or ""))
        else
            row.name:SetText(""); row.answer:SetText("")
        end
    end
    ns.SetShown(ui.next, false)
end

local function RefreshWait()
    local host = room:IsHost()
    for _, k in ipairs({ "timeStep", "roundsStep", "timeLabel", "roundsLabel" }) do ns.SetShown(ui[k], host) end
    if host then ui.timeStep:Refresh(); ui.roundsStep:Refresh() end
    ns.SetShown(ui.start, host)
    local n = ns.getn(room.players)
    ns.SetEnabled(ui.start, host and n >= NeedPlayers())
    if host then
        ui.startNote:SetText(n < NeedPlayers() and "Waiting for players: 2 needed." or (n .. " players. Start when everyone's in."))
    else
        ui.startNote:SetText((G.set.rounds or 5) .. " rounds, " .. (G.set.time or 90) .. " seconds to answer.\n\n|cffffffffWaiting for "
            .. (room.host or "the host") .. " to start.|r")
    end
end

local function StatusText()
    if G.phase == "a" then
        if not IPlay() then return "Everyone's answering. You'll play next round." end
        if ui.sent then return "Sent. Waiting for the others..." end
        return "Answers starting with |cffffd100" .. G.letter .. "|r. Press Done when you're finished."
    elseif G.phase == "j" then
        return "Throw out answers that don't fit. Unique |cff40ff402|r, shared |cffffd1001|r."
    elseif G.phase == "r" then
        return "Round " .. G.round .. " scores."
    elseif G.phase == "o" then
        local top
        for _, p in ipairs(room.players) do if not top or p.score > top.score then top = p end end
        return top and ("|cffffd100Game over.|r " .. (top.name == Me() and "You win" or (top.name .. " wins")) .. " with " .. top.score .. ".") or "Game over."
    end
    return ""
end

-- The host keeps its own copies of what the state tells everyone else.
local function HostSync()
    G.flags, G.rejects, G.gained = Chars(Flags()), Chars(Rejects()), {}
    for i, p in ipairs(room.players) do G.gained[i] = (HS.gained and HS.gained[p.name]) or 0 end
end

local function RefreshTable()
    if room:IsHost() then HostSync() end
    local waiting = G.phase == "w" or G.phase == "?"
    local answering = G.phase == "a"
    ns.SetShown(ui.wait, waiting)
    ns.SetShown(ui.answer, answering)
    ns.SetShown(ui.judge, not waiting and not answering)
    if waiting then RefreshWait()
    elseif answering then RefreshAnswering()
    elseif G.phase == "j" then RefreshJudging()
    else RefreshScores() end
    local head = ""
    if G.phase == "a" then head = "Letter |cffffd100" .. G.letter .. "|r"
    elseif G.phase == "j" then head = "|cffffd100" .. G.letter .. "|r  " .. G.cat .. "/" .. CATS .. ": " .. CatName(G.cat)
    elseif G.phase == "r" or G.phase == "o" then head = "Scores" end
    ui.head:SetText(head)
    ui.status:SetText(StatusText())
    ui.info:SetText((G.round > 0 and G.phase ~= "o") and ("Round " .. G.round .. " of " .. (G.set.rounds or 5)) or "")
    ui.clock:SetText(Clock())
    ui.main:SetText(room:LeaveLabel())
    room:RefreshAgain(ui.again, "Play again", function() return ns.getn(room.players) >= NeedPlayers() end)
end

Refresh = function()
    if not ui.table then return end
    local lobby = not room:InRoom()
    ns:UpdateIntro(Game)
    ns.SetShown(ui.table, not lobby)
    room:RefreshLobby()
    if not lobby then RefreshTable() end
end

function Game:IntroState() return room:InRoom() and "busy" or "intro" end
Game.Refresh = function() Refresh() end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------
local Text = ns.UI.Text

local function Step(w, key, label, list, y, field, unit)
    ui[key .. "Label"] = Text(w, "GameFontHighlightSmall", 60, y - 6)
    ui[key .. "Label"]:SetText(label)
    ui[key .. "Step"] = ns.UI.Stepper(w, {
        list = list, width = 70,
        label = function(v) return "|cffffffff" .. v .. (unit or "") .. "|r" end,
        get = function() return G.set[field] end,
        set = function(v) G.set[field] = v end,
        onChange = function() room:SendState() Refresh() end,
    })
    ui[key .. "Step"]:SetPoint("TOPLEFT", w, "TOPLEFT", 190, y)
end

local function BuildWait(t)
    local w = ns.CreateFrame("Frame", nil, t)
    w:SetPoint("TOPLEFT", t, "TOPLEFT", 0, -28)
    w:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 0, 34)
    ui.wait = w
    Step(w, "time", "Time to answer", TIMES, -20, "time", " sec")
    Step(w, "rounds", "Rounds", ROUND_COUNTS, -52, "rounds")
    ui.start = ns.UI.Button(w, "Start", 140, function() HostStart() end, 26)
    ui.start:SetPoint("TOP", w, "TOP", 0, -100)
    ui.startNote = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.startNote:SetPoint("TOP", ui.start, "BOTTOM", 0, -6)
    ui.startNote:SetWidth(360)
end

local function BuildAnswer(t)
    local a = ns.CreateFrame("Frame", nil, t)
    a:SetPoint("TOPLEFT", t, "TOPLEFT", 0, -50)
    a:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 0, 34)
    ui.answer = a
    ui.catLabels, ui.boxes, ui.sentText = {}, {}, {}
    for i = 1, CATS do
        local y = -(i - 1) * 30
        ui.catLabels[i] = Text(a, "GameFontNormalSmall", 8, y - 6, 166)
        local n = i
        local box = ns.UI.EditBox(a, { width = 192, maxLetters = ANSWER_LEN,
            onEnter = function()
                if ui.boxes[n + 1] then ui.boxes[n + 1]:SetFocus() else ui.boxes[n]:ClearFocus() end
            end })
        box:SetPoint("TOPLEFT", a, "TOPLEFT", 178, y)
        ui.boxes[i] = box
        ui.sentText[i] = Text(a, "GameFontHighlightSmall", 184, y - 6, 186)
    end
    ui.done = ns.UI.Button(a, "Done", 100, function() SendMine() end, 22)
    ui.done:SetPoint("TOPRIGHT", a, "TOPRIGHT", -10, -CATS * 30)
end

local function BuildJudge(t)
    local j = ns.CreateFrame("Frame", nil, t)
    j:SetPoint("TOPLEFT", t, "TOPLEFT", 0, -50)
    j:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 0, 34)
    ui.judge = j
    ui.rows = {}
    for i = 1, MAX_PLAYERS do
        local y = -(i - 1) * 19
        local row = {
            name = Text(j, "GameFontHighlightSmall", 8, y - 3, 100),
            answer = Text(j, "GameFontHighlightSmall", 110, y - 3, 170),
            votes = Text(j, "GameFontNormalSmall", 280, y - 3, 22, "RIGHT"),
        }
        local n = i
        row.reject = ns.UI.Button(j, "Reject", 66, function()
            local p = room.players[n]
            if p then PartyReject(p.name) end
        end, 18)
        row.reject:SetPoint("TOPLEFT", j, "TOPLEFT", 306, y)
        ui.rows[i] = row
    end
    ui.next = ns.UI.Button(j, "Next", 100, function() PartyReady() end, 22)
    ui.next:SetPoint("TOPRIGHT", j, "TOPRIGHT", -10, -MAX_PLAYERS * 19 - 2)
end

local function BuildTable(panel)
    local t = ns.CreateFrame("Frame", nil, panel)
    t:SetAllPoints(panel)
    ui.table = t
    ui.info = Text(t, "GameFontNormal", 6, -6, 260)
    ui.clock = t:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    ui.clock:SetPoint("TOPRIGHT", t, "TOPRIGHT", -6, -4)
    ui.head = Text(t, "GameFontHighlightLarge", 8, -26, 364)
    ui.status = Text(t, "GameFontHighlightSmall", 8, -276, 364)
    BuildWait(t)
    BuildAnswer(t)
    BuildJudge(t)
    ui.main = ns.UI.Button(t, "Leave game", 140, function() room:Exit() end, 24)
    ui.main:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -4, 6)
    ui.again = ns.UI.Button(t, "Play again", 130, function() if room:IsHost() then HostStart() else room:ToggleReady() end end, 24)
    ui.again:SetPoint("RIGHT", ui.main, "LEFT", -8, 0)
end

local RULES = "Each round has a letter and six categories. Type an answer for each, starting with the letter, before "
    .. "the clock runs out (\"the\", \"a\" and \"an\" in front don't count).\n\n"
    .. "Then the group looks at the answers one category at a time. Reject the ones that don't fit: an answer is "
    .. "thrown out when more than half of the other players reject it. A good answer nobody else gave scores 2; one "
    .. "someone else gave too scores 1.\n\n"
    .. "The host picks the time to answer and the rounds. Highest score at the end wins. Free to play."

function Game:Build(panel)
    db = ns:SetupGame(panel, "categories", { stats = DEFAULT_STATS, felt = { 0.05, 0.07, 0.09, 1 } })
    db.party = db.party or {}
    ns.UI.Fill(db.party, { time = 90, rounds = 5 })
    G.set = db.party
    self.panel = panel
    room:Restore(db)
    room:BuildLobby(panel, {
        game = Game, felt = { 0.05, 0.07, 0.09, 1 },
        info = "One letter, six categories and a clock. Answers nobody else thought of score double. "
            .. "2 to 10 players, free.",
        alone = "Join a party or raid to play. Everyone needs CowCasino.",
        stats = function()
            local s = db.stats
            return string.format("Games %d, wins %d   Answers %d, points %d", s.games, s.wins, s.answers, s.points)
        end,
    })
    BuildTable(panel)
    ns:GameOptions(self, panel, { rules = RULES })
    Refresh()
end

function Game:OnShow()
    room:Ask()
    Refresh()
end

function Game:OnHide()
    if ui.boxes then for i = 1, CATS do ui.boxes[i]:ClearFocus() end end
end

function Game:IsSeated() return room:InRoom() end
function Game:ChatTable() return room:ChatTable() end

Game.defaultStats = DEFAULT_STATS     -- (ns:ResetStats)
function Game:OnStatsReset(d)
    if ui.table then Refresh() end
end

ns:Every(0.25, function(dt, now)
    if room:IsHost() then HostTick(now) end
    -- the clock ran out: send what's typed
    if G.phase == "a" and G.deadline and now >= G.deadline and not ui.sent and room:InRoom() then SendMine() end
    if ui.clock and ui.table:IsShown() then ui.clock:SetText(Clock()) end
end)

Game.G, Game.HS, Game.ui, Game.room, Game.CATEGORIES = G, HS, ui, room, CATEGORIES
ns.Categories = Game
ns:RegisterGame(Game)
room:RegisterLobby("categories")
