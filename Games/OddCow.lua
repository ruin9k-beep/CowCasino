-- CowCasino: Odd Cow Out, a party word game of finding the impostor (on the
-- room kit, Games\RoomKit.lua, with the drawing games' word packs,
-- Games\SketchWords.lua).
--
-- Each round everyone gets the same secret word but one player, the Odd Cow,
-- who only gets its category. Going round the table, each player gives a short
-- clue to show they know the word (without giving it away to the Odd Cow),
-- once or twice round. Then everyone votes for who they think the Odd Cow is.
--   * The most votes on the Odd Cow (no tie): caught. The Odd Cow gets one
--     guess at the word: right, and they score 2; wrong, and everyone else
--     scores 1, and 1 more for voting for them.
--   * Anyone else voted out, or a tie at the top: the Odd Cow escapes, 3.
-- Highest score after the last round wins. Free to play: no chips move.
--
-- A host using their own words knows them, so they're never the Odd Cow.
-- Nothing is secret on the wire (the 1.12 client has no private addon
-- messages): the word and who's odd go to everyone lightly disguised
-- (Words.Hide), and each client shows only what its player may see.
--
-- Messages (tag OC; the room kit's, and):
--   S;tid;phase;round;rounds;turn;left;pass;passes;clues;voted;result;word;odd;clueTime;packs;custom;out;game
--     phase w waiting, c clues, v voting, g the Odd Cow's guess, r reveal, o over;
--     result c caught, g caught but guessed it, e escaped (at r); word and
--     odd only at r and o; out: players sitting this round out (joined late);
--     game: counts the room's games, so round 1 of the next is a new round
--   K;tid;round;odd;word;hint   the round (odd and word disguised)
--   C;tid;round;n;name;clue     clue n (from the host, to everyone)
--   N;tid;round                 please send the round and its clues again
--   G;tid;round;clue            a clue, to the host
--   B;tid;round;name            name's clue won't do (it held the word): another, please
--   V;tid;round;name            a vote, to the host
--   A;tid;round;guess           the Odd Cow's guess, to the host
--   W;tid;round;text            a line for everyone's log

local ns = CowCasino.ns
local Words = ns.SketchWords

local TAG = "OC"
local MAX_PLAYERS = 10
local CLUE_TIMES = { 15, 20, 30, 45, 60 }
local ROUND_COUNTS = { 3, 5, 8, 10 }
local PASS_COUNTS = { 1, 2 }
local VOTE_TIME, GUESS_TIME, REVEAL_TIME = 45, 30, 7
local CLUE_LEN = 24
local LOG_LINES = 3
local TRY_AGAIN = "|cffffd100That clue won't do.|r Try a different one."
local ESCAPE_POINTS, GUESS_POINTS = 3, 2
local ART = "Interface\\AddOns\\CowCasino\\Art\\"

local DEFAULT_STATS = { games = 0, wins = 0, odd = 0, escaped = 0, caught = 0 }

local Game = {
    id = "oddcow",
    name = "Odd Cow Out",
    description = "Everyone knows the secret word but one. Give clues, then vote out the Odd Cow.",
    category = "party",
    multiplayer = true,
    icon = ART .. "OddCowIcon",   -- painted (dev/art-src/make_game_icons.py)
    wide = true,
}

local db
local ui = {}
-- The round as this client knows it.
local G = { phase = "w", round = 0, rounds = 5, pass = 1, clues = {}, log = {}, out = {} }
local HS = {}   -- the host's own: word, hint, odd, order, votes, pool, used, lastOdd, until
local room
local Refresh

local function Me() return ns.Net:Me() end
local function Key() return (room.tid or "") .. "." .. G.round end

---------------------------------------------------------------------------
-- Rules (pure: tested on their own)
---------------------------------------------------------------------------
-- A clue may not hold the word (letters and digits only, any case).
function Game.GivesAway(clue, word)
    local c, w = Words.Norm(clue), Words.Norm(word)
    if c == "" or w == "" then return false end
    return string.find(c, w, 1, true) ~= nil or (string.len(c) >= 4 and string.find(w, c, 1, true) ~= nil)
end

-- The votes counted: votes[voter] = name. Returns the name voted out (nil
-- on a tie at the top or no votes) and the count each got.
function Game.Tally(votes)
    local count = {}
    for _, name in pairs(votes) do count[name] = (count[name] or 0) + 1 end
    local top, best, tie = nil, 0, false
    for name, n in pairs(count) do
        if n > best then top, best, tie = name, n, false
        elseif n == best then tie = true end
    end
    if tie then return nil, count end
    return top, count
end

-- The points for a round: result c / g / e. Returns { [name] = points }.
function Game.Points(result, odd, order, votes)
    local out = {}
    if result == "e" then
        out[odd] = ESCAPE_POINTS
    elseif result == "g" then
        out[odd] = GUESS_POINTS
    else
        for _, name in ipairs(order) do
            if name ~= odd then out[name] = 1 + (votes[name] == odd and 1 or 0) end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Party: the host
---------------------------------------------------------------------------
local function Log(text) ns.UI.AddLog(G.log, text, 30) end

local function SayAll(text)
    Log(text)
    room:Send({ "W", room.tid, G.round, text })
end

local function InRound(name)
    for _, n in ipairs(HS.order or {}) do if n == name then return true end end
    return false
end

local function OutList()
    local out = {}
    for _, p in ipairs(room.players) do if not InRound(p.name) then table.insert(out, p.name) end end
    return out
end

local function NVoted()
    local n = 0
    for voter in pairs(HS.votes or {}) do if InRound(voter) then n = n + 1 end end
    return n
end

local function State()
    local left = G.deadline and math.max(0, math.floor(G.deadline - GetTime() + 0.5)) or 0
    local reveal = G.phase == "r" or G.phase == "o"
    local out = (G.phase == "c" or G.phase == "v" or G.phase == "g") and table.concat(OutList(), ",") or ""
    return { G.phase, G.round, G.set.rounds, G.turn or "", left, G.pass, G.set.passes, ns.getn(G.clues),
        (G.phase == "v") and NVoted() or 0, reveal and (G.result or "") or "", reveal and (HS.word or "") or "",
        reveal and (HS.odd or "") or "", G.set.clue, G.set.packs or "", G.set.custom and "1" or "", out, HS.game or 0 }
end

local function SendRound()
    if not HS.word or G.phase == "w" then return end
    room:Send({ "K", room.tid, G.round, Words.Hide(HS.odd, Key()), Words.Hide(HS.word, Key()), HS.hint or "" }, TAG .. "-K")
end

local function SendClues()
    for i, c in ipairs(G.clues) do room:Send({ "C", room.tid, G.round, i, c.name, c.clue }) end
end

local function GameOver()
    G.phase, G.turn, G.deadline = "o", nil, nil
    Game.CountGame()
    room:Broadcast()
    room:Offer()
    Refresh()
end

local function SetTurn(i)
    G.turnAt = i
    G.turn = HS.order[i]
    G.deadline = GetTime() + (G.set.clue or 30)
end

local function NeedPlayers() return 3 end

local function Pick(list, used)
    if ns.getn(list) == 0 then return nil end
    local fresh = {}
    for _, e in ipairs(list) do if not used[Words.Norm(e.word)] then table.insert(fresh, e) end end
    if ns.getn(fresh) == 0 then
        for k in pairs(used) do used[k] = nil end
        fresh = list
    end
    local e = fresh[math.random(1, ns.getn(fresh))]
    used[Words.Norm(e.word)] = true
    return e
end

-- Who can be the Odd Cow: anyone but a host who typed the words, and not
-- the same player twice running when there's a choice.
local function PickOdd(order)
    local can = {}
    for _, name in ipairs(order) do
        if not (G.set.custom and name == room:HostName()) and name ~= HS.lastOdd then table.insert(can, name) end
    end
    if ns.getn(can) == 0 then
        for _, name in ipairs(order) do
            if not (G.set.custom and name == room:HostName()) then table.insert(can, name) end
        end
    end
    return can[math.random(1, ns.getn(can))]
end

local function NewRound()
    if ns.getn(room.players) < NeedPlayers() or G.round >= (G.set.rounds or 5) then
        GameOver()
        return
    end
    local e = Pick(HS.pool, HS.used)
    if not e then GameOver() return end
    G.round = G.round + 1
    -- the order: the roster, starting one further round each round
    local n = ns.getn(room.players)
    HS.order = {}
    for i = 1, n do table.insert(HS.order, room.players[ns.Mod(G.round - 2 + i, n) + 1].name) end
    HS.word, HS.hint, HS.votes = e.word, e.hint, {}
    HS.odd = PickOdd(HS.order)
    HS.lastOdd = HS.odd
    G.clues, G.log, G.pass, G.result = {}, {}, 1, nil
    G.phase = "c"
    G.mine = Game.Decode(Words.Hide(HS.odd, Key()), Words.Hide(HS.word, Key()), HS.hint)
    G.out = {}
    SetTurn(1)
    room:Broadcast()
    SendRound()
    room:Offer()
    Refresh()
end

local function Reveal(result)
    G.phase, G.result, G.turn, G.deadline = "r", result, nil, nil
    local points = Game.Points(result, HS.odd, HS.order, HS.votes)
    for name, n in pairs(points) do
        local p = room:Player(name)
        if p then p.score = p.score + n end
    end
    if result == "e" then SayAll("|cffffd100" .. HS.odd .. " was the Odd Cow, and got away! +" .. ESCAPE_POINTS .. "|r")
    elseif result == "g" then SayAll("|cffffd100" .. HS.odd .. " was caught, but named the word! +" .. GUESS_POINTS .. "|r")
    else SayAll("|cff40ff40" .. HS.odd .. " was caught! The herd scores.|r") end
    Game.CountRound(HS.odd, result)
    HS["until"] = GetTime() + REVEAL_TIME
    room:Broadcast()
    Refresh()
end

local function StartVote()
    G.phase, G.turn = "v", nil
    G.deadline = GetTime() + VOTE_TIME
    HS.votes = {}
    room:Broadcast()
    Refresh()
end

local function CountVotes()
    local out, count = Game.Tally(HS.votes)
    local parts = {}
    for _, name in ipairs(HS.order) do
        if count[name] then table.insert(parts, name .. " " .. count[name]) end
    end
    SayAll("Votes: " .. (parts[1] and table.concat(parts, ", ") or "none"))
    if out == HS.odd then
        G.phase, G.turn = "g", HS.odd
        G.deadline = GetTime() + GUESS_TIME
        SayAll(HS.odd .. " is the Odd Cow! One guess at the word...")
        room:Broadcast()
        Refresh()
    else
        if out then SayAll(out .. " was voted out, but wasn't the Odd Cow.") else SayAll("A tie: nobody's voted out.") end
        Reveal("e")
    end
end

-- The next clue: the next player still here, or the next pass, or the vote.
local function NextClue()
    local n = ns.getn(HS.order)
    local i = G.turnAt or 0
    while true do
        i = i + 1
        if i > n then
            if G.pass >= (G.set.passes or 1) then
                StartVote()
                return
            end
            G.pass, i = G.pass + 1, 1
        end
        if room:Player(HS.order[i]) then break end
    end
    SetTurn(i)
    room:Broadcast()
    Refresh()
end

local function AddClue(name, clue)
    table.insert(G.clues, { name = name, clue = clue, pass = G.pass })
    room:Send({ "C", room.tid, G.round, ns.getn(G.clues), name, clue })
end

local function HostClue(name, clue)
    if G.phase ~= "c" or name ~= G.turn then return end
    clue = string.sub(Words.Clean(clue), 1, CLUE_LEN)
    if clue == "" then return end
    if Game.GivesAway(clue, HS.word) then
        -- (only the Odd Cow gets here, everyone else is stopped before it's sent: don't say why)
        if name == Me() then
            ui.warn = TRY_AGAIN
            Refresh()
        else
            room:Send({ "B", room.tid, G.round, name })
        end
        return
    end
    AddClue(name, clue)
    NextClue()
end

local function HostVote(name, target)
    if G.phase ~= "v" or not InRound(name) or not InRound(target or "") or target == name or not room:Player(target) then return end
    HS.votes[name] = target
    local left = 0
    for _, n in ipairs(HS.order) do if room:Player(n) and not HS.votes[n] then left = left + 1 end end
    if left == 0 then CountVotes() return end
    room:SendState()
    Refresh()
end

local function HostGuess(name, text)
    if G.phase ~= "g" or name ~= HS.odd then return end
    text = Words.Clean(text)
    local g, w = Words.Norm(text), Words.Norm(HS.word)
    if g == "" then return end
    SayAll(name .. " guesses \"" .. text .. "\"")
    Reveal((g == w or Words.Close(g, w)) and "g" or "c")
end

local function HostStart()
    if not room:IsHost() or (G.phase ~= "w" and G.phase ~= "o") then return end
    HS.pool = Words.PoolHints(G.set.packs, G.set.custom and db.custom or nil)
    HS.used = HS.used or {}
    if ns.getn(HS.pool) == 0 or ns.getn(room.players) < NeedPlayers() then return end
    for _, p in ipairs(room.players) do p.score = 0 end
    G.round = 0
    HS.game = (HS.game or 0) + 1
    ns:Sound("IG_MAINMENU_OPTION")
    NewRound()
end

local function HostTick(now)
    if not G.deadline and G.phase ~= "r" then return end
    if G.phase == "c" and now >= G.deadline then
        AddClue(G.turn or "?", "...")
        NextClue()
    elseif G.phase == "v" and now >= G.deadline then
        CountVotes()
    elseif G.phase == "g" and now >= G.deadline then
        SayAll(HS.odd .. " ran out of time to guess.")
        Reveal("c")
    elseif G.phase == "r" and now >= (HS["until"] or now) then
        NewRound()
    end
end

---------------------------------------------------------------------------
-- Party: everyone
---------------------------------------------------------------------------
-- What this player sees of the round: { odd = true, hint } or { word, hint }.
function Game.Decode(oddCode, wordCode, hint)
    local odd = Words.Reveal(oddCode, Key())
    if odd == Me() then return { odd = true, hint = hint } end
    return { word = Words.Reveal(wordCode, Key()), hint = hint }
end

local function SplitNames(text)
    local out = {}
    for _, n in ipairs(ns.Net.Split(text or "", ",")) do if n ~= "" then out[n] = true end end
    return out
end

local function ClientState(f)
    local was, wasRound, wasGame = G.phase, G.round, G.game
    G.phase = f[4] or "w"
    G.round = tonumber(f[5] or "") or 0
    G.game = f[20]
    -- (the next game can start on the round the last one ended on)
    if G.round ~= wasRound or G.game ~= wasGame then G.clues, G.log, G.mine = {}, {}, nil end
    G.set = { rounds = tonumber(f[6] or "") or 5, passes = tonumber(f[10] or "") or 1, clue = tonumber(f[16] or "") or 30,
        packs = f[17] or "", custom = f[18] == "1" }
    G.turn = (f[7] ~= "") and f[7] or nil
    local left = tonumber(f[8] or "") or 0
    G.deadline = (G.phase == "c" or G.phase == "v" or G.phase == "g") and (GetTime() + left) or nil
    G.pass = tonumber(f[9] or "") or 1
    G.nclues = tonumber(f[11] or "") or 0
    G.nvoted = tonumber(f[12] or "") or 0
    G.result = (f[13] ~= "") and f[13] or nil
    G.word = (f[14] ~= "") and f[14] or nil
    G.odd = (f[15] ~= "") and f[15] or nil
    G.out = SplitNames(f[19])
    if G.phase ~= "v" then G.myVote = nil end
    -- missing the round or a clue: ask for them again
    local playing = G.phase == "c" or G.phase == "v" or G.phase == "g"
    if playing and (not G.mine or ns.getn(G.clues) < G.nclues) and (not ui.asked or GetTime() - ui.asked > 3) then
        ui.asked = GetTime()
        room:Send({ "N", room.tid, G.round })
    end
    if G.phase == "o" and was ~= "o" and not room.fresh then Game.CountGame() end
    if G.phase == "r" and was ~= "r" and G.odd and not room.fresh then Game.CountRound(G.odd, G.result) end
    if G.phase == "c" and G.turn == Me() and ui.lastTurn ~= G.round .. "." .. G.nclues then ns:Sound("RAID_WARNING") end
    ui.lastTurn = G.round .. "." .. G.nclues
    Refresh()
end

function Game.CountRound(odd, result)
    if odd ~= Me() then return end
    local s = db.stats
    s.odd = s.odd + 1
    if result == "e" or result == "g" then s.escaped = s.escaped + 1 else s.caught = s.caught + 1 end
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

local function IPlay() return room:InRoom() and not room.watching and not G.out[Me()] end

local function PartyClue(text)
    if G.phase ~= "c" or G.turn ~= Me() then return false end
    text = string.sub(Words.Clean(text), 1, CLUE_LEN)
    if text == "" then return false end
    if G.mine and G.mine.word and Game.GivesAway(text, G.mine.word) then
        ui.warn = "That gives the word away. Try another clue."
        Refresh()
        return false
    end
    ui.warn = nil
    if room:IsHost() then HostClue(Me(), text) else room:Send({ "G", room.tid, G.round, text }) end
    return true
end

local function PartyVote(name)
    if G.phase ~= "v" or not IPlay() or name == Me() then return end
    G.myVote = name
    ns:Sound("IG_MAINMENU_OPTION_CHECKBOX_ON")
    if room:IsHost() then HostVote(Me(), name) else room:Send({ "V", room.tid, G.round, name }) Refresh() end
end

local function PartyGuess(text)
    if G.phase ~= "g" or G.turn ~= Me() then return end
    text = Words.Clean(text)
    if text == "" then return end
    if room:IsHost() then HostGuess(Me(), text) else room:Send({ "A", room.tid, G.round, text }) end
end

local function OnClientMessage(f)
    local kind, round = f[2], tonumber(f[4] or "")
    if round ~= G.round then return end
    if kind == "W" then
        Log(f[5] or "")
    elseif kind == "K" then
        G.mine = Game.Decode(f[5], f[6], f[7] ~= "" and f[7] or nil)
    elseif kind == "C" then
        local n = tonumber(f[5] or "") or 0
        if n >= 1 and n <= ns.getn(G.clues) + 1 then G.clues[n] = { name = f[6] or "?", clue = f[7] or "" } end
    elseif kind == "B" and f[5] == Me() then
        ui.warn = TRY_AGAIN
    end
    Refresh()
end

room = ns.RoomKit.New({
    onAllReady = function() HostStart() end,
    tag = TAG, id = "oddcow", max = MAX_PLAYERS, watch = true,
    phase = function() return G.phase end,
    state = State,
    onState = ClientState,
    onHost = function()
        G.set = db.party
        G.phase, G.round, G.turn, G.deadline, G.result, G.mine = "w", 0, nil, nil, nil, nil
        G.clues, G.log, G.out = {}, {}, {}
        HS.order, HS.word, HS.odd = {}, nil, nil
    end,
    onJoin = function(name)
        Log(name .. " joined.")
        if G.phase == "c" or G.phase == "v" or G.phase == "g" then G.out[name] = true end
    end,
    onDrop = function(name)
        if G.phase == "c" or G.phase == "v" or G.phase == "g" then
            local left = 0
            for _, n in ipairs(HS.order) do if room:Player(n) then left = left + 1 end end
            if name == HS.odd then
                SayAll(name .. " (the Odd Cow) left.")
                Reveal("c")
            elseif left < NeedPlayers() then
                SayAll("Too few players left to go on.")
                GameOver()
            elseif G.phase == "c" and G.turn == name then
                NextClue()
            elseif G.phase == "v" then
                HS.votes[name] = nil
                for voter, target in pairs(HS.votes) do if target == name then HS.votes[voter] = nil end end
                local waiting = 0
                for _, n in ipairs(HS.order) do if n ~= name and room:Player(n) and not HS.votes[n] then waiting = waiting + 1 end end
                if waiting == 0 then CountVotes() end
            end
        end
    end,
    onHostMessage = function(sender, f)
        if tonumber(f[4] or "") ~= G.round then return end
        local kind = f[2]
        if kind == "G" then HostClue(sender, f[5])
        elseif kind == "V" then HostVote(sender, f[5])
        elseif kind == "A" then HostGuess(sender, f[5])
        elseif kind == "N" then
            SendRound()
            SendClues()
        end
    end,
    onClientMessage = OnClientMessage,
    onLobby = function()
        G.phase, G.log, G.clues, G.mine, G.out = "w", {}, {}, nil, {}
        G.round, G.game = 0, nil
    end,
    refresh = function() Refresh() end,
})

---------------------------------------------------------------------------
-- Display
---------------------------------------------------------------------------
local function Clock() return ns.UI.Countdown(G.deadline, "s") end

local function CluesOf(name)
    local t = {}
    for _, c in ipairs(G.clues) do if c.name == name then table.insert(t, c.clue) end end
    return table.concat(t, ", ")
end

local function RefreshCard()
    local m = G.mine
    local text
    if G.phase == "r" or G.phase == "o" then
        if G.word then
            text = "The word was |cffffffff" .. string.upper(G.word) .. "|r\n|cffffd100" .. (G.odd == Me() and "You were" or ((G.odd or "?") .. " was")) .. " the Odd Cow.|r"
        else
            text = ""
        end
    elseif not IPlay() then
        text = "|cffaaaaaaYou're watching this round.|r"
    elseif not m then
        text = "..."
    elseif m.odd then
        text = "|cffff7040You're the Odd Cow!|r\nCategory: |cffffffff" .. (m.hint or "?") .. "|r. Blend in."
    else
        text = "The word: |cffffffff" .. string.upper(m.word or "?") .. "|r\n|cffaaaaaa(" .. (m.hint or "") .. ")|r"
    end
    ui.card:SetText(text)
end

local function RefreshRows()
    local voting = G.phase == "v" and IPlay()
    for i = 1, MAX_PLAYERS do
        local row, p = ui.rows[i], room.players[i]
        if p then
            local name = p.name == Me() and (p.name .. " (you)") or p.name
            if p.name == G.turn and (G.phase == "c" or G.phase == "g") then name = "|cffffd100> " .. name .. "|r"
            elseif G.out[p.name] then name = "|cff808080" .. name .. "|r"
            elseif (G.phase == "r" or G.phase == "o") and p.name == G.odd then name = "|cffff7040" .. name .. "|r" end
            row.name:SetText(name)
            row.clues:SetText(CluesOf(p.name))
            row.score:SetText(tostring(p.score))
            local canVote = voting and p.name ~= Me() and not G.out[p.name]
            ns.SetShown(row.vote, canVote)
            if canVote then row.vote:SetText(G.myVote == p.name and "|cff40ff40Voted|r" or "Vote") end
        else
            row.name:SetText(""); row.clues:SetText(""); row.score:SetText("")
            ns.SetShown(row.vote, false)
        end
    end
    local n = ns.getn(G.log)
    for i = 1, LOG_LINES do ui.log[i]:SetText(G.log[n - LOG_LINES + i] or "") end
end

local function RefreshWait()
    local host = room:IsHost()
    ui.picker:Refresh(host)
    for _, k in ipairs({ "clueStep", "roundsStep", "passStep", "clueLabel", "roundsLabel", "passLabel" }) do ns.SetShown(ui[k], host) end
    if host then ui.clueStep:Refresh(); ui.roundsStep:Refresh(); ui.passStep:Refresh() end
    ns.SetShown(ui.start, host)
    local n = ns.getn(room.players)
    local pool = host and ns.getn(Words.PoolHints(G.set.packs, G.set.custom and db.custom or nil)) or 1
    ns.SetEnabled(ui.start, host and n >= NeedPlayers() and pool > 0)
    local note
    if host then
        if pool == 0 then note = "Pick a word pack, or add your own words."
        elseif n < NeedPlayers() then note = "Waiting for players: " .. NeedPlayers() .. " needed."
        else note = n .. " players. Start when everyone's in." .. (G.set.custom and "\nYou know your own words, so you're never the Odd Cow." or "") end
    else
        note = (G.set.rounds or 5) .. " rounds, " .. (G.set.passes or 1) .. " clue" .. ((G.set.passes or 1) == 1 and "" or "s")
            .. " each a round.\n\n|cffffffffWaiting for " .. (room.host or "the host") .. " to start.|r"
    end
    ui.startNote:SetText(note)
end

local function StatusText()
    if G.phase == "c" then
        if G.turn == Me() then return "|cffffd100Your clue!|r A word or two that shows you know it." end
        return (G.turn or "?") .. " is giving a clue." .. (G.set.passes == 2 and ("  (Round " .. G.pass .. " of 2)") or "")
    elseif G.phase == "v" then
        local voted = room:IsHost() and NVoted() or (G.nvoted or 0)
        if not IPlay() then return "Voting... " .. voted .. " voted." end
        return (G.myVote and ("You voted for " .. G.myVote .. ".") or "|cffffd100Vote:|r who's the Odd Cow?") .. "  " .. voted .. " voted."
    elseif G.phase == "g" then
        if G.turn == Me() then return "|cffffd100Caught!|r Guess the word to steal the round." end
        return (G.turn or "?") .. " is guessing the word..."
    elseif G.phase == "r" then
        if G.result == "e" then return "The Odd Cow got away." end
        if G.result == "g" then return "Caught, but they named the word." end
        return "The herd found the Odd Cow."
    elseif G.phase == "o" then
        local list = {}
        for _, p in ipairs(room.players) do table.insert(list, p) end
        table.sort(list, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.name < b.name end)
        local top = list[1]
        return top and ("|cffffd100Game over.|r " .. (top.name == Me() and "You win" or (top.name .. " wins"))
            .. " with " .. top.score .. ".") or "Game over."
    end
    return ""
end

local function RefreshTable()
    local waiting = G.phase == "w" or G.phase == "?"
    ns.SetShown(ui.wait, waiting)
    ns.SetShown(ui.play, not waiting)
    if waiting then RefreshWait() end
    RefreshCard()
    RefreshRows()
    local clueGo = G.phase == "c" and G.turn == Me()
    local guessGo = G.phase == "g" and G.turn == Me()
    local typing = clueGo or guessGo
    ns.SetShown(ui.box, typing)
    ns.SetShown(ui.send, typing)
    if typing then ui.send:SetText(guessGo and "Guess" or "Give clue") end
    if not typing and ui.focus then ui.box:ClearFocus() end
    if not clueGo then ui.warn = nil end
    ui.status:SetText(ui.warn or StatusText())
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

local function SendNow()
    local text = ui.box:GetText() or ""
    local ok
    if G.phase == "g" then
        PartyGuess(text)
        ok = true
    else
        ok = PartyClue(text)
    end
    if ok then
        ui.box:SetText("")
        ui.box:ClearFocus()
    end
end

local function Step(w, key, label, list, y, field, unit)
    ui[key .. "Label"] = Text(w, "GameFontHighlightSmall", 268, y)
    ui[key .. "Label"]:SetText(label)
    ui[key .. "Step"] = ns.UI.Stepper(w, {
        list = list, width = 50,
        label = function(v) return "|cffffffff" .. v .. (unit or "") .. "|r" end,
        get = function() return G.set[field] end,
        set = function(v) G.set[field] = v end,
        onChange = function() room:SendState() Refresh() end,
    })
    ui[key .. "Step"]:SetPoint("TOPLEFT", w, "TOPLEFT", 268, y - 14)
end

local function BuildWait(t)
    local w = ns.CreateFrame("Frame", nil, t)
    w:SetPoint("TOPLEFT", t, "TOPLEFT", 0, -28)
    w:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 0, 34)
    ui.wait = w
    local label = Text(w, "GameFontNormal", 8, -4)
    label:SetText("Words")
    ui.picker = Words.NewPicker(w, {
        get = function() return G.set end,
        text = function() return db.custom end,
        setText = function(text) db.custom = text Refresh() end,
        onChange = function() if room:IsHost() then room:SendState() end Refresh() end,
    })
    ui.picker:SetPoint("TOPLEFT", w, "TOPLEFT", 8, -22)
    Step(w, "clue", "Time for a clue", CLUE_TIMES, -4, "clue", " sec")
    Step(w, "rounds", "Rounds", ROUND_COUNTS, -48, "rounds")
    Step(w, "pass", "Clues each a round", PASS_COUNTS, -92, "passes")
    local y = -22 - ui.picker.height - 8
    ui.start = ns.UI.Button(w, "Start", 140, function() HostStart() end, 26)
    ui.start:SetPoint("TOP", w, "TOP", 0, y)
    ui.startNote = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.startNote:SetPoint("TOP", ui.start, "BOTTOM", 0, -6)
    ui.startNote:SetWidth(360)
end

local function BuildPlay(t)
    local p = ns.CreateFrame("Frame", nil, t)
    p:SetPoint("TOPLEFT", t, "TOPLEFT", 0, -26)
    p:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 0, 34)
    ui.play = p
    ui.card = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    ui.card:SetPoint("TOP", p, "TOP", 0, -2)
    ui.card:SetWidth(370)
    ui.rows = {}
    for i = 1, MAX_PLAYERS do
        local y = -44 - (i - 1) * 17
        local row = {
            name = Text(p, "GameFontHighlightSmall", 8, y - 3, 104),
            clues = Text(p, "GameFontNormalSmall", 114, y - 3, 158),
            score = Text(p, "GameFontHighlightSmall", 274, y - 3, 24, "RIGHT"),
        }
        local name = i
        row.vote = ns.UI.Button(p, "Vote", 66, function()
            local pl = room.players[name]
            if pl then PartyVote(pl.name) end
        end, 16)
        row.vote:SetPoint("TOPLEFT", p, "TOPLEFT", 306, y)
        ui.rows[i] = row
    end
    local box = ns.UI.EditBox(p, { width = 260, maxLetters = CLUE_LEN,
        onFocus = function(_, on) ui.focus = on or nil end,
        onEnter = function() SendNow() end })
    box:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -218)
    ui.box = box
    ui.send = ns.UI.Button(p, "Give clue", 100, function() SendNow() end, 22)
    ui.send:SetPoint("LEFT", box, "RIGHT", 6, 0)
    ui.status = Text(p, "GameFontHighlight", 8, -244, 366)
    ui.log = {}
    for i = 1, LOG_LINES do ui.log[i] = Text(p, "GameFontDisableSmall", 8, -262 - (i - 1) * 12, 366) end
end

local function BuildTable(panel)
    local t = ns.CreateFrame("Frame", nil, panel)
    t:SetAllPoints(panel)
    ui.table = t
    ui.info = Text(t, "GameFontNormal", 6, -6, 260)
    ui.clock = t:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    ui.clock:SetPoint("TOPRIGHT", t, "TOPRIGHT", -6, -4)
    BuildPlay(t)
    BuildWait(t)
    ui.main = ns.UI.Button(t, "Leave game", 140, function() room:Exit() end, 24)
    ui.main:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -4, 6)
    ui.again = ns.UI.Button(t, "Play again", 130, function() if room:IsHost() then HostStart() else room:ToggleReady() end end, 24)
    ui.again:SetPoint("RIGHT", ui.main, "LEFT", -8, 0)
end

local RULES = "Everyone gets the same secret word but one player, the Odd Cow, who only gets its category.\n\n"
    .. "Going round the table, each player gives a short clue: enough to show you know the word, not enough to give it "
    .. "to the Odd Cow (a clue can't contain the word). Then everyone votes.\n\n"
    .. "Vote out the Odd Cow and they get one guess at the word: wrong, and everyone else scores 1 (2 if they voted for "
    .. "the Odd Cow); right, and the Odd Cow scores 2. Vote out anyone else, or tie, and the Odd Cow escapes for 3.\n\n"
    .. "The host picks the words, the time for a clue, the rounds and one or two clues each a round. A host using their "
    .. "own words is never the Odd Cow. Free to play."

function Game:Build(panel)
    db = ns:SetupGame(panel, "oddcow", { stats = DEFAULT_STATS, felt = { 0.06, 0.08, 0.05, 1 } })
    db.party = db.party or {}
    ns.UI.Fill(db.party, { packs = "ecl", custom = false, clue = 30, rounds = 5, passes = 1 })
    db.custom = db.custom or ""
    G.set = db.party
    self.panel = panel
    room:Restore(db)
    room:BuildLobby(panel, {
        game = Game, felt = { 0.06, 0.08, 0.05, 1 },
        info = "Everyone knows the secret word except the Odd Cow. Give clues, then vote out the impostor. "
            .. "3 to 10 players, free.",
        alone = "Join a party or raid to play. Everyone needs CowCasino.",
        stats = function()
            local s = db.stats
            return string.format("Games %d, wins %d   Odd Cow %d times, got away %d", s.games, s.wins, s.odd, s.escaped)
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
    if ui.box and ui.focus then ui.box:ClearFocus() end
end

function Game:IsSeated() return room:InRoom() end
function Game:ChatTable() return room:ChatTable() end

Game.defaultStats = DEFAULT_STATS     -- (ns:ResetStats)
function Game:OnStatsReset(d)
    if ui.table then Refresh() end
end

ns:Every(0.25, function(dt, now)
    if room:IsHost() then HostTick(now) end
    if ui.clock and ui.table:IsShown() then ui.clock:SetText(Clock()) end
end)

Game.G, Game.HS, Game.ui, Game.room = G, HS, ui, room
ns.OddCow = Game
ns:RegisterGame(Game)
room:RegisterLobby("oddcow")
