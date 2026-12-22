-- CowCasino: Sketch Telephone, a party drawing game (on the room kit,
-- Games\RoomKit.lua, and the drawing kit, Games\SketchKit.lua).
--
-- Everyone starts a chain by writing something to draw. The chains then pass
-- round the table: the next player draws what was written, the next writes
-- what they think the drawing shows, the next draws that, and so on, until
-- every chain has been round everyone once. Each player sees only the step
-- just before theirs. At the end the chains are shown, step by step, from
-- the first words to wherever they ended up. No points: it's for the laughs.
--
-- With n players there are n chains and n steps. At step s, the player in
-- place p works on chain ((p - 1) - (s - 1)) mod n + 1. Step 1 is writing,
-- even steps are drawing, odd steps after the first are writing.
--
-- Everyone works at once, so drawings travel straight from each artist to
-- the whole group (the drawing kit's sync, one drawing context a chain and
-- step), not through the host. Every client keeps every step, to show them
-- at the end.
--
-- Messages (tag TP; the room kit's, and):
--   S;tid;phase;game;step;steps;left;done;chain;entry;drawTime;writeTime
--     phase w waiting, p playing, v showing the chains, o over; done one
--     character a place: 1 when that player has handed in this step; chain
--     and entry: what's being shown (at v)
--   P;tid;game;place;name   the places (from the host, one message each)
--   N;tid;game;ctx          please send the places again, or (with a ctx)
--     what that step works from; at v, that step itself
--   T;tid;ctx;text          a step written (from its writer, to everyone)
--   Z;tid;ctx;points        a drawing handed in (after its last points)
--   U;tid;ctx;text          a written step again, from the host; with no text:
--     the answer to N about ctx is complete
--   V;tid;ctx;key;style;first;points   a drawing again, from the host; with
--     no key: that was all of it
--   and the drawing kit's D/E/C (ctx = game.step.chain)

local ns = CowCasino.ns
local Net = ns.Net
local Kit = ns.SketchKit
local Words = ns.SketchWords

local TAG = "TP"
local MIN_PLAYERS, MAX_PLAYERS = 3, 8
local DRAW_TIMES = { 45, 60, 90, 120, 150 }
local WRITE_TIMES = { 20, 30, 45, 60 }
local GRACE = 5          -- seconds the host waits after the clock for the last points to arrive
-- Seconds each step shows at the end, unless the host moves on: words are
-- quicker to take in than drawings, and a big group (more chains, and longer
-- ones) goes faster. 8 players: about 6 minutes for the lot.
local SHOW_WORDS, SHOW_DRAWING = 6, 11
local SHOW_WORDS_BIG, SHOW_DRAWING_BIG, BIG_GROUP = 4, 8, 6
local ASK_EVERY, ASK_TIMES = 3, 4        -- a step we missed: asked for this often, this many times
local TEXT_LEN = 40
local ART = "Interface\\AddOns\\CowCasino\\Art\\"

local DEFAULT_STATS = { games = 0, drawings = 0, written = 0 }

local Game = {
    id = "telephone",
    name = "Sketch Telephone",
    description = "Write, draw, guess, draw again: see how far your words drift round the group.",
    category = "party",
    multiplayer = true,
    icon = ART .. "TelephoneIcon",   -- painted (dev/art-src/make_game_icons.py)
    wide = true,
}

local db
local ui = {}
-- The game as this client knows it: order (place -> name), texts (ctx ->
-- text), draws (ctx -> strokes), got (ctx -> handed in).
local G = { phase = "w", game = "", step = 0, steps = 0, order = {}, texts = {}, draws = {}, got = {}, done = {},
    chain = 0, entry = 0 }
local HS = {}   -- the host's own: done (name -> true), showAt
local room
local Refresh

local function Me() return Net:Me() end

---------------------------------------------------------------------------
-- The chains (pure: tested on their own)
---------------------------------------------------------------------------
-- What a step is: w write the first words, d draw, t write what a drawing shows.
function Game.Kind(step)
    if step == 1 then return "w" end
    return ns.Mod(step, 2) == 0 and "d" or "t"
end

function Game.ShowTime(step, n)
    local drawing = Game.Kind(step) == "d"
    if n >= BIG_GROUP then return drawing and SHOW_DRAWING_BIG or SHOW_WORDS_BIG end
    return drawing and SHOW_DRAWING or SHOW_WORDS
end

function Game.ChainOf(place, step, n) return ns.Mod((place - 1) - (step - 1), n) + 1 end
function Game.PlaceFor(chain, step, n) return ns.Mod((chain - 1) + (step - 1), n) + 1 end
function Game.Ctx(game, step, chain) return game .. "." .. step .. "." .. chain end
function Game.ParseCtx(ctx)
    local _, _, game, step, chain = string.find(ctx or "", "^(%d+)%.(%d+)%.(%d+)$")
    return game, tonumber(step or ""), tonumber(chain or "")
end

-- A drawing as it travels: strokes by key, in order.
function Game.NewStore() return { strokes = {}, order = {} } end

function Game.StoreAdd(store, key, style, seq, flat)
    local st = store.strokes[key]
    if not st then
        st = { key = key, style = style, pts = {}, n = 0 }
        store.strokes[key] = st
        table.insert(store.order, key)
    end
    for i = 1, math.floor(ns.getn(flat) / 2) do
        if seq + i - 1 > st.n then
            st.n = st.n + 1
            st.pts[st.n * 2 - 1], st.pts[st.n * 2] = flat[i * 2 - 1], flat[i * 2]
        end
    end
end

function Game.StorePoints(store)
    local n = 0
    for _, key in ipairs(store.order) do n = n + store.strokes[key].n end
    return n
end

function Game.StoreRemove(store, key)
    if not store.strokes[key] then return end
    store.strokes[key] = nil
    for i, k in ipairs(store.order) do if k == key then table.remove(store.order, i) break end end
end

---------------------------------------------------------------------------
-- Where I am
---------------------------------------------------------------------------
local function N() return ns.getn(G.order) end
local function MyPlace()
    for i, name in ipairs(G.order) do if name == Me() then return i end end
end
local function IPlay() return room:InRoom() and not room.watching and MyPlace() ~= nil end
local function MyCtx()
    local p = MyPlace()
    if not p or G.step < 1 then return nil end
    return Game.Ctx(G.game, G.step, Game.ChainOf(p, G.step, N()))
end
local function Author(step, chain)
    if N() == 0 then return nil end       -- (the places haven't come yet)
    return G.order[Game.PlaceFor(chain, step, N())]
end

-- What a step of a chain works from: the latest step handed in before it (the
-- latest words, for a drawing).
local function Before(chain, step)
    local drawing = Game.Kind(step) == "d"
    for s = step - 1, 1, -1 do
        local ctx = Game.Ctx(G.game, s, chain)
        if G.got[ctx] and not (drawing and Game.Kind(s) == "d") then return ctx, s end
    end
end

---------------------------------------------------------------------------
-- The host
---------------------------------------------------------------------------
local function DoneFlags()
    local t = {}
    for _, name in ipairs(G.order) do table.insert(t, HS.done[name] and "1" or "0") end
    return table.concat(t)
end

local function State()
    local left = G.deadline and math.max(0, math.floor(G.deadline - GetTime() + 0.5)) or 0
    return { G.phase, G.game, G.step, G.steps, left, G.phase == "p" and DoneFlags() or "", G.chain, G.entry,
        G.set.draw, G.set.write }
end

local function SendOrder()
    for i, name in ipairs(G.order) do room:Send({ "P", room.tid, G.game, i, name }) end
end

-- A step again, for someone who missed it (a reload, or watching from partway).
-- False when it went out a moment ago (they can ask again).
local function SendAgain(ctx)
    if not ctx or not G.got[ctx] then return true end
    if HS.sent[ctx] and GetTime() - HS.sent[ctx] < ASK_EVERY - 0.5 then return false end
    HS.sent[ctx] = GetTime()
    if G.texts[ctx] then
        room:Send({ "U", room.tid, ctx, G.texts[ctx] })
        return true
    end
    local store = G.draws[ctx]
    if not store then return true end
    for _, key in ipairs(store.order) do
        local st = store.strokes[key]
        for first = 1, st.n, Kit.CHUNK do
            room:Send({ "V", room.tid, ctx, key, st.style, first,
                Kit.EncodePoints(st.pts, first, math.min(st.n, first + Kit.CHUNK - 1)) })
        end
    end
    room:Send({ "V", room.tid, ctx })
    return true
end

-- Someone's missing something: the places, and what they asked about.
local function HostAsked(ctx)
    if not ctx then
        if not HS.resent or GetTime() - HS.resent > ASK_EVERY - 0.5 then
            HS.resent = GetTime()
            SendOrder()
        end
        return
    end
    local game, step, chain = Game.ParseCtx(ctx)
    if game ~= G.game or not step or not chain or chain > N() then return end
    local want = ctx
    if G.phase == "p" then want = Before(chain, math.min(step, G.step)) end
    -- (and that's all there is: no need to ask again)
    if SendAgain(want) then room:Send({ "U", room.tid, ctx }) end
end

local function StepTime(step) return Game.Kind(step) == "d" and (G.set.draw or 90) or (G.set.write or 30) end

local function Show(chain, entry)
    G.chain, G.entry = chain, entry
    HS.showAt = GetTime() + Game.ShowTime(entry, N())
    room:Broadcast()
    Refresh()
end

local function GameOver()
    G.phase, G.deadline = "o", nil
    Game.CountGame()
    room:Broadcast()
    room:Offer()
    Refresh()
end

local function NextShow()
    if G.phase ~= "v" then return end
    if G.entry < G.steps then Show(G.chain, G.entry + 1)
    elseif G.chain < N() then Show(G.chain + 1, 1)
    else GameOver() end
end

local BeginStep   -- (below: everyone)

local function NextStep()
    G.step = G.step + 1
    HS.done = {}
    if G.step > G.steps then
        G.phase, G.deadline = "v", nil
        Show(1, 1)
        return
    end
    G.deadline = GetTime() + StepTime(G.step)
    BeginStep()
    room:Broadcast()
    Refresh()
end

local function AllDone()
    for _, name in ipairs(G.order) do
        if room:Player(name) and not HS.done[name] then return false end
    end
    return true
end

local function HostDone(name, step)
    if G.phase ~= "p" or step ~= G.step then return end
    HS.done[name] = true
    if AllDone() then NextStep() return end
    room:SendState()
    Refresh()
end

local function HostStart()
    if not room:IsHost() or (G.phase ~= "w" and G.phase ~= "o") then return end
    local n = ns.getn(room.players)
    if n < MIN_PLAYERS then return end
    G.game = tostring(math.random(10000, 99999))
    G.order = {}
    for i = 1, math.min(n, MAX_PLAYERS) do table.insert(G.order, room.players[i].name) end
    G.steps, G.step, G.texts, G.draws, G.got, G.chain, G.entry = N(), 0, {}, {}, {}, 0, 0
    HS.sent = {}
    G.phase = "p"
    ns:Sound("IG_MAINMENU_OPTION")
    NextStep()
    SendOrder()
    room:Offer()
end

local function HostTick(now)
    if G.phase == "p" and G.deadline and now >= G.deadline + GRACE then
        NextStep()
    elseif G.phase == "v" and now >= (HS.showAt or now) then
        NextShow()
    end
end

---------------------------------------------------------------------------
-- Everyone: a step begins, handing it in, hearing the others'
---------------------------------------------------------------------------
BeginStep = function()
    local ctx = MyCtx()
    ui.begun = ctx
    -- back from a reload with this step already handed in: it stands
    ui.sent = (not room:IsHost() and IPlay() and G.done[MyPlace()]) and true or nil
    local drawing = IPlay() and Game.Kind(G.step) == "d" and not ui.sent
    if ui.sync then ui.sync:Begin(drawing and ctx or nil, { [Me()] = drawing or nil }) end
    if ui.canvas then ui.canvas:SetDrawing(drawing) end
    if ui.box then
        ui.box:SetText("")
        ui.box:ClearFocus()
    end
    if IPlay() then ns:Sound("RAID_WARNING") end
end

-- A random word to start with (a blank first step gets one too).
local function RandomWord()
    local pool = Words.Pool("ecsla", nil)
    if ns.getn(pool) == 0 then pool = Words.Pool("ecl", nil) end
    return pool[math.random(1, ns.getn(pool))]
end

local function Submit()
    if ui.sent or G.phase ~= "p" or not IPlay() then return end
    local ctx = MyCtx()
    if not ctx then return end
    ui.sent = true
    if Game.Kind(G.step) == "d" then
        ui.sync:Flush()
        local store = Game.NewStore()
        for _, st in ipairs(ui.canvas.order) do Game.StoreAdd(store, st.key, st.style, 1, st.pts) end
        G.draws[ctx] = store
        room:Send({ "Z", room.tid, ctx, Game.StorePoints(store) })
        ui.canvas:SetDrawing(false)
        ui.sync:Begin(nil, {})
        db.stats.drawings = db.stats.drawings + 1
    else
        local text = string.sub(Words.Clean(ui.box:GetText() or ""), 1, TEXT_LEN)
        if text == "" then text = (G.step == 1) and RandomWord() or "???" end
        G.texts[ctx] = text
        room:Send({ "T", room.tid, ctx, text })
        ui.box:ClearFocus()
        db.stats.written = db.stats.written + 1
    end
    G.got[ctx] = true
    ns:Sound("IG_MAINMENU_OPTION")
    if room:IsHost() then HostDone(Me(), G.step) end
    Refresh()
end

-- A step from another player (straight from them, not through the host).
local function Heard(sender, f)
    local kind = f[2]
    local ctx = (kind == "T" or kind == "Z") and f[4] or f[3]
    if (kind == "T" or kind == "Z") and f[3] ~= room.tid then return end
    local game, step, chain = Game.ParseCtx(ctx)
    if game ~= G.game or not step or not chain or Author(step, chain) ~= sender then return end
    if kind == "T" then
        G.texts[ctx] = string.sub(Words.Clean(f[5] or ""), 1, TEXT_LEN)
        G.got[ctx] = true
    elseif kind == "Z" then
        G.draws[ctx] = G.draws[ctx] or Game.NewStore()
        -- with points missing (we came back partway through it) it isn't ours
        -- yet: the host has it, if we need it
        local points = tonumber(f[5] or "")
        if room:IsHost() or not points or points == Game.StorePoints(G.draws[ctx]) then G.got[ctx] = true end
    else
        local store = G.draws[ctx] or Game.NewStore()
        G.draws[ctx] = store
        if kind == "C" then
            G.draws[ctx] = Game.NewStore()
        elseif kind == "E" then
            Game.StoreRemove(store, (f[4] or "") .. ":" .. (f[5] or ""))
        elseif kind == "D" and f[4] == sender then
            Game.StoreAdd(store, sender .. ":" .. (f[5] or "0"), f[6], tonumber(f[7] or "") or 1, Kit.DecodePoints(f[8]))
        end
        return
    end
    if room:IsHost() then HostDone(sender, step) end
    Refresh()
end

-- A client missing something it needs to show asks the host for it: the
-- places, what this step works from, or the step being shown.
local function AskFor(ctx)
    if ui.askCtx ~= ctx then ui.askCtx, ui.askCount, ui.asked = ctx, 0, nil end
    if ui.askCount >= ASK_TIMES or (ui.asked and GetTime() - ui.asked < ASK_EVERY) then return end
    ui.askCount, ui.asked = ui.askCount + 1, GetTime()
    room:Send({ "N", room.tid, G.game, ctx })
end

local function HavePlaces()
    for i = 1, G.steps do if not G.order[i] then return false end end
    return true
end

local function AskForMissing()
    if room.mode ~= "client" or (G.phase ~= "p" and G.phase ~= "v") then return end
    if not HavePlaces() then
        if not ui.askedPlaces or GetTime() - ui.askedPlaces >= ASK_EVERY then
            ui.askedPlaces = GetTime()
            room:Send({ "N", room.tid, G.game })
        end
        return
    end
    if G.phase == "v" then
        local ctx = Game.Ctx(G.game, G.entry, G.chain)
        if not G.got[ctx] then AskFor(ctx) end
    elseif IPlay() and G.step > 1 then
        local chain = Game.ChainOf(MyPlace(), G.step, N())
        if not G.got[Game.Ctx(G.game, G.step - 1, chain)] then AskFor(MyCtx()) end
    end
end

-- Asked, and the answer may still be on its way.
local function Asking(ctx) return ctx ~= nil and ui.askCtx == ctx and ui.askCount < ASK_TIMES end

local function ClientState(f)
    local was, wasStep, wasGame = G.phase, G.step, G.game
    G.phase = f[4] or "w"
    G.game = f[5] or ""
    G.step = tonumber(f[6] or "") or 0
    G.steps = tonumber(f[7] or "") or 0
    local left = tonumber(f[8] or "") or 0
    G.deadline = (G.phase == "p") and (GetTime() + left) or nil
    G.done = {}
    for i = 1, string.len(f[9] or "") do G.done[i] = string.sub(f[9], i, i) == "1" end
    G.chain, G.entry = tonumber(f[10] or "") or 0, tonumber(f[11] or "") or 0
    G.set = { draw = tonumber(f[12] or "") or 90, write = tonumber(f[13] or "") or 30 }
    if G.game ~= wasGame then
        G.order, G.texts, G.draws, G.got = {}, {}, {}, {}
    end
    if G.phase == "p" and (G.step ~= wasStep or G.game ~= wasGame) then BeginStep() end
    if G.phase ~= "p" and was == "p" and ui.canvas then
        ui.canvas:SetDrawing(false)
        if ui.sync then ui.sync:Begin(nil, {}) end
    end
    if G.phase == "o" and was ~= "o" and not room.fresh then Game.CountGame() end
    AskForMissing()
    Refresh()
end

function Game.CountGame()
    if not MyPlace() then return end
    db.stats.games = db.stats.games + 1
end

local function OnClientMessage(f)
    if f[2] == "P" and f[4] == G.game then
        local i = tonumber(f[5] or "")
        if i and i >= 1 and i <= MAX_PLAYERS then G.order[i] = f[6] end
        -- knowing our place at last (a new game, or back from a reload): our step begins
        if HavePlaces() then
            if G.phase == "p" and MyCtx() ~= ui.begun then BeginStep() end
            AskForMissing()
        end
        Refresh()
        return
    end
    -- a step again, from the host
    if f[2] ~= "U" and f[2] ~= "V" then return end
    local ctx = f[4]
    if f[2] == "U" and not f[5] then
        if ctx == ui.askCtx then ui.askCount = ASK_TIMES end
        Refresh()
        return
    end
    if Game.ParseCtx(ctx) ~= G.game or G.got[ctx] then return end
    if f[2] == "U" then
        G.texts[ctx] = string.sub(Words.Clean(f[5] or ""), 1, TEXT_LEN)
        G.got[ctx] = true
    else
        G.draws[ctx] = G.draws[ctx] or Game.NewStore()
        if f[5] then
            Game.StoreAdd(G.draws[ctx], f[5], f[6], tonumber(f[7] or "") or 1, Kit.DecodePoints(f[8]))
            return
        end
        G.got[ctx] = true
    end
    Refresh()
end

room = ns.RoomKit.New({
    onAllReady = function() HostStart() end,
    tag = TAG, id = "telephone", max = MAX_PLAYERS, watch = true,
    phase = function() return G.phase end,
    state = State,
    onState = ClientState,
    onHost = function()
        G.set = db.party
        G.phase, G.game, G.step, G.steps, G.deadline, G.chain, G.entry = "w", "", 0, 0, nil, 0, 0
        G.order, G.texts, G.draws, G.got, G.done = {}, {}, {}, {}, {}
        HS.done, HS.sent = {}, {}
    end,
    -- back from a reload: the places, and what their step works from
    onSeated = function(name)
        if G.phase ~= "p" and G.phase ~= "v" then return end
        SendOrder()
        for i, n in ipairs(G.order) do
            if n == name and G.phase == "p" then SendAgain((Before(Game.ChainOf(i, G.step, N()), G.step))) end
        end
    end,
    onDrop = function()
        if G.phase == "p" and AllDone() then NextStep() end
    end,
    onHostMessage = function(sender, f)
        if f[2] == "N" and f[4] == G.game then HostAsked(f[5]) end
    end,
    onClientMessage = OnClientMessage,
    onLobby = function()
        G.phase, G.step, G.order, G.texts, G.draws, G.got = "w", 0, {}, {}, {}, {}
        G.game, G.done = "", {}
        ui.begun, ui.askCtx = nil, nil
        if ui.sync then ui.sync:Begin(nil, {}) end
        if ui.canvas then ui.canvas:SetDrawing(false) end
    end,
    refresh = function() Refresh() end,
})

-- Steps and drawings come straight from the players; the rest is the room's.
do
    local roomHandler = Net.handlers[TAG]
    Net.handlers[TAG] = function(sender, f)
        local kind = f[2]
        if (kind == "T" or kind == "Z" or kind == "D" or kind == "E" or kind == "C") and room:InRoom() then
            Heard(sender, f)
            return
        end
        roomHandler(sender, f)
    end
end

---------------------------------------------------------------------------
-- Display
---------------------------------------------------------------------------
local function Clock() return ns.UI.Countdown(G.deadline, "s") end

local function ShowDrawing(ctx)
    local v = ui.view
    if ui.shown == ctx and ui.shownN == (G.draws[ctx] and ns.getn(G.draws[ctx].order)) then return end
    v:Clear()
    local store = G.draws[ctx or ""]
    if store then
        for _, key in ipairs(store.order) do
            local st = store.strokes[key]
            v:AddPoints(key, st.style, 1, st.pts)
        end
    end
    ui.shown, ui.shownN = ctx, store and ns.getn(store.order)
end

local function Quote(text) return "|cffffffff\"" .. (text or "") .. "\"|r" end

-- The left side: my canvas (drawing), a drawing to write about, or words.
local function RefreshPaper(kind, prompt)
    local drawing = kind == "d" and IPlay() and not ui.sent
    ns.SetShown(ui.canvas.frame, drawing)
    ns.SetShown(ui.tools, drawing)
    ns.SetShown(ui.view.frame, not drawing)
    if drawing then ui.tools:Refresh() end
    local writing = (kind == "w" or kind == "t") and IPlay() and not ui.sent and G.phase == "p"
    ns.SetShown(ui.box, writing)
    ns.SetShown(ui.random, writing and kind == "w")
    local overlay = ""
    if not drawing then
        local _, pstep = Game.ParseCtx(prompt or "")
        if prompt and pstep and Game.Kind(pstep) == "d" then
            ShowDrawing(prompt)
        else
            ShowDrawing(nil)
            if prompt then overlay = Quote(G.texts[prompt]) end
        end
    end
    return overlay
end

local function PlayText()
    local kind = Game.Kind(G.step)
    local p = MyPlace()
    if not IPlay() then
        return "|cffaaaaaaYou're watching. You'll play next game.|r", nil, kind
    end
    local chain = Game.ChainOf(p, G.step, N())
    local prompt = Before(chain, G.step)
    if ui.sent then return "|cff40ff40Handed in.|r Waiting for the others...", prompt, kind end
    if kind == "w" then return "Write something for someone to draw.", nil, kind end
    if not prompt and Asking(MyCtx()) then return "|cffaaaaaaFinding your place...|r", nil, kind end
    if kind == "d" then return "Draw this:\n" .. (prompt and Quote(G.texts[prompt]) or "|cff808080(nothing came through: draw anything)|r"), prompt, kind end
    if not prompt then return "|cff808080Nothing came through:|r write anything.", nil, kind end
    if G.texts[prompt] then return "No drawing came through. Pass these words on, or change them.", prompt, kind end
    return "What does this show?", prompt, kind
end

local function RefreshPlayers()
    for i = 1, MAX_PLAYERS do
        local name = G.order[i]
        local line = ""
        if name then
            local done
            if room:IsHost() then done = HS.done[name] else done = G.done[i] end
            local here = room:Player(name) ~= nil
            line = (done and "|cff40ff40+|r " or "  ") .. (here and name or ("|cff808080" .. name .. "|r"))
            if G.phase ~= "p" then line = name end
        end
        ui.players[i]:SetText(G.phase == "v" and "" or line)
    end
end

local function RefreshShow()
    local ctx = Game.Ctx(G.game, G.entry, G.chain)
    local kind = Game.Kind(G.entry)
    local who = Author(G.entry, G.chain) or "?"
    local overlay = ""
    ns.SetShown(ui.canvas.frame, false)
    ns.SetShown(ui.tools, false)
    ns.SetShown(ui.view.frame, true)
    ns.SetShown(ui.box, false)
    ns.SetShown(ui.random, false)
    if kind == "d" then
        ShowDrawing(G.got[ctx] and ctx or nil)
        if not G.got[ctx] then overlay = Asking(ctx) and "..." or "|cff808080(no drawing)|r" end
    else
        ShowDrawing(nil)
        overlay = G.got[ctx] and Quote(G.texts[ctx]) or (Asking(ctx) and "..." or "|cff808080(nothing written)|r")
    end
    local verb = (kind == "w" and "started with") or (kind == "d" and "drew") or "thought it was"
    ui.prompt:SetText((G.order[G.chain] or "?") .. "'s chain\n\n|cffffd100" .. G.entry .. " of " .. G.steps .. "|r\n"
        .. (who == Me() and "You" or who) .. " " .. verb .. (kind == "d" and ":" or "..."))
    ns.SetShown(ui.next, room:IsHost())
    if room:IsHost() then
        local last = G.entry >= G.steps and G.chain >= N()
        ui.next:SetText(last and "Finish" or (G.entry >= G.steps and "Next chain" or "Next"))
    end
    return overlay
end

local function RefreshWait()
    local host = room:IsHost()
    for _, k in ipairs({ "drawStep", "writeStep", "drawLabel", "writeLabel" }) do ns.SetShown(ui[k], host) end
    if host then ui.drawStep:Refresh(); ui.writeStep:Refresh() end
    ns.SetShown(ui.start, host)
    local n = ns.getn(room.players)
    ns.SetEnabled(ui.start, host and n >= MIN_PLAYERS)
    if host then
        ui.startNote:SetText(n < MIN_PLAYERS and ("Waiting for players: " .. MIN_PLAYERS .. " needed.")
            or (n .. " players" .. (n > MAX_PLAYERS and (" (the first " .. MAX_PLAYERS .. " play)") or "") .. ". Start when everyone's in."))
    else
        ui.startNote:SetText((G.set.draw or 90) .. " seconds to draw, " .. (G.set.write or 30) .. " to write.\n\n|cffffffffWaiting for "
            .. (room.host or "the host") .. " to start.|r")
    end
end

local function RefreshTable()
    local waiting = G.phase == "w" or G.phase == "?"
    ns.SetShown(ui.wait, waiting)
    ns.SetShown(ui.play, not waiting)
    if waiting then RefreshWait() return end
    local overlay = ""
    if G.phase == "p" then
        local text, prompt, kind = PlayText()
        ui.prompt:SetText(text)
        overlay = RefreshPaper(kind, prompt)
        if kind == "w" and IPlay() and not ui.sent then overlay = "|cffaaaaaaA word, a phrase, anything.|r" end
        ns.SetShown(ui.done, IPlay() and not ui.sent)
        ns.SetShown(ui.next, false)
        local labels = { w = "Write", d = "Draw", t = "Guess" }
        ui.info:SetText("Step " .. G.step .. " of " .. G.steps .. ": " .. labels[kind])
    elseif G.phase == "v" then
        overlay = RefreshShow()
        ns.SetShown(ui.done, false)
        ui.info:SetText("The chains")
    else
        ns.SetShown(ui.done, false)
        ns.SetShown(ui.next, false)
        ns.SetShown(ui.canvas.frame, false)
        ns.SetShown(ui.tools, false)
        ns.SetShown(ui.box, false)
        ns.SetShown(ui.random, false)
        ShowDrawing(nil)
        ui.prompt:SetText("|cffffd100That's every chain!|r\n\nPlay again to start new ones.")
        ui.info:SetText("")
    end
    ui.overlay:SetText(overlay)
    RefreshPlayers()
    ui.clock:SetText(Clock())
    ui.main:SetText(room:LeaveLabel())
    room:RefreshAgain(ui.again, "Play again", function() return ns.getn(room.players) >= MIN_PLAYERS end)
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

local function Step(w, key, label, list, y, field)
    ui[key .. "Label"] = Text(w, "GameFontHighlightSmall", 60, y - 6)
    ui[key .. "Label"]:SetText(label)
    ui[key .. "Step"] = ns.UI.Stepper(w, {
        list = list, width = 70,
        label = function(v) return "|cffffffff" .. v .. " sec|r" end,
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
    Step(w, "draw", "Time to draw", DRAW_TIMES, -20, "draw")
    Step(w, "write", "Time to write", WRITE_TIMES, -52, "write")
    ui.start = ns.UI.Button(w, "Start", 140, function() HostStart() end, 26)
    ui.start:SetPoint("TOP", w, "TOP", 0, -100)
    ui.startNote = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.startNote:SetPoint("TOP", ui.start, "BOTTOM", 0, -6)
    ui.startNote:SetWidth(360)
end

local function BuildPlay(t)
    local p = ns.CreateFrame("Frame", nil, t)
    p:SetAllPoints(t)
    ui.play = p
    local canvas = Kit.NewCanvas(p, { size = 256 })
    canvas.frame:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -26)
    ui.canvas = canvas
    ui.sync = Kit.NewSync({ tag = TAG, canvas = canvas })
    ui.tools = Kit.NewTools(p, canvas)
    ui.tools:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -288)
    local view = Kit.NewCanvas(p, { size = 256, owner = "view" })
    view.frame:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -26)
    ui.view = view
    ui.overlay = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    ui.overlay:SetPoint("CENTER", view.frame, "CENTER", 0, 0)
    ui.overlay:SetWidth(230)
    local box = ns.UI.EditBox(p, { width = 256, maxLetters = TEXT_LEN, hint = "Type here",
        onEnter = function() Submit() end })
    box:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -290)
    ui.box = box
    -- the right side: what to do, Done, who's done
    ui.prompt = Text(p, "GameFontHighlightSmall", 266, -28, 112)
    ui.done = ns.UI.Button(p, "Done", 100, function() Submit() end, 22)
    ui.done:SetPoint("TOPLEFT", p, "TOPLEFT", 270, -120)
    ui.random = ns.UI.Button(p, "Random", 100, function()
        ui.box:SetText(RandomWord())
        ns:Sound("IG_MAINMENU_OPTION")
    end, 22)
    ui.random:SetPoint("TOPLEFT", p, "TOPLEFT", 270, -146)
    ui.next = ns.UI.Button(p, "Next", 100, function() if room:IsHost() then NextShow() end end, 22)
    ui.next:SetPoint("TOPLEFT", p, "TOPLEFT", 270, -120)
    ui.players = {}
    for i = 1, MAX_PLAYERS do ui.players[i] = Text(p, "GameFontNormalSmall", 268, -176 - (i - 1) * 13, 110) end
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
    ui.main = ns.UI.Button(t, "Leave game", 110, function() room:Exit() end, 24)
    ui.main:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -4, 6)
    ui.again = ns.UI.Button(t, "Play again", 110, function() if room:IsHost() then HostStart() else room:ToggleReady() end end, 24)
    ui.again:SetPoint("BOTTOM", ui.main, "TOP", 0, 4)
end

local RULES = "Everyone writes something to draw: a word, a phrase, anything (Random picks one for you).\n\n"
    .. "Then the chains pass round the table. The next player draws what was written; the next writes what they "
    .. "think the drawing shows; the next draws that, and so on, until every chain has been round everyone once. You "
    .. "only ever see the step just before yours.\n\n"
    .. "At the end the chains are shown step by step, from the first words to wherever they ended up. No points: "
    .. "it's for the laughs. 3 to 8 players, free. The host picks the time to draw and to write."

function Game:Build(panel)
    db = ns:SetupGame(panel, "telephone", { stats = DEFAULT_STATS, felt = { 0.07, 0.09, 0.12, 1 } })
    db.party = db.party or {}
    ns.UI.Fill(db.party, { draw = 90, write = 30 })
    G.set = db.party
    self.panel = panel
    room:Restore(db)
    room:BuildLobby(panel, {
        game = Game, felt = { 0.07, 0.09, 0.12, 1 },
        info = "Write something, draw what you're given, guess what you see. Then watch how far each chain drifted. "
            .. "3 to 8 players, free.",
        alone = "Join a party or raid to play. Everyone needs CowCasino.",
        stats = function()
            local s = db.stats
            return string.format("Games %d   Drawings %d   Written %d", s.games, s.drawings, s.written)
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
    if ui.box then ui.box:ClearFocus() end
end

function Game:IsSeated() return room:InRoom() end
function Game:ChatTable() return room:ChatTable() end

Game.defaultStats = DEFAULT_STATS     -- (ns:ResetStats)
function Game:OnStatsReset(d)
    if ui.table then Refresh() end
end

ns:Every(0.1, function(dt, now)
    if room:IsHost() then HostTick(now) end
    if ui.sync then ui.sync:Tick() end
    -- the clock ran out: hand in what's there
    if G.phase == "p" and G.deadline and now >= G.deadline and not ui.sent and IPlay() then Submit() end
    if ui.clock and ui.table:IsShown() then ui.clock:SetText(Clock()) end
end)

ns:Every(0.5, AskForMissing)

Game.G, Game.HS, Game.ui, Game.room = G, HS, ui, room
ns.Telephone = Game
ns:RegisterGame(Game)
room:RegisterLobby("telephone")
