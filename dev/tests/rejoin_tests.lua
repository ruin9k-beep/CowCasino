-- Party play when things go wrong: reloads, leaving, joining late, a host
-- that vanishes, and players who wander off, across the multiplayer games
-- (each game's own tests cover it played straight).
local H = dofile("harness.lua")
local Check = H.Check
math.randomseed(11)

local function Copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = Copy(v) end
  return out
end

---------------------------------------------------------------------------
-- A party playing one game: c.Ann, c.Bob, ... by name.
---------------------------------------------------------------------------
local function InPanel(cl, o)
  local root = cl.P.panel
  while o do
    if not o.shown then return false end
    if o == root then return true end
    o = o.parent
  end
  return false
end
local function Find(cl, text, prefix)
  for _, o in ipairs(cl.env.all) do
    if o.kind == "Button" and InPanel(cl, o) and type(o.text) == "string"
      and (o.text == text or (prefix and string.sub(o.text, 1, string.len(text)) == text)) then return o end
  end
end
local function Press(cl, text, prefix)
  local b = Find(cl, text, prefix)
  assert(b, cl.name .. ": no button " .. text)
  assert(b.enabled, cl.name .. ": disabled " .. text)
  cl.env.Fire(b, "OnClick", "LeftButton")
end

local function Party(opts, names)
  local party = H.Party(opts)
  party.group = names
  local c = {}
  for _, n in ipairs(names) do c[n] = party.NewClient(n) end
  party.GroupChanged()
  party.Run(0.5)
  -- the client's gone (a loading screen, a crash); returns its saved variables
  function party.Gone(name)
    for i, x in ipairs(party.clients) do if x == c[name] then table.remove(party.clients, i) break end end
    return Copy(c[name].env.CowCasinoDB)
  end
  function party.Back(name, saved) c[name] = party.NewClient(name, saved) return c[name] end
  function party.Reload(name) return party.Back(name, party.Gone(name)) end
  return party, c
end

local function Room(id, names)
  local party, c = Party({ game = id, object = function(ns) return ns.games[id] end }, names)
  function party.Join(name)
    Press(c[name], "Refresh"); party.Run(0.5)
    Press(c[name], "Join"); party.Run(1)
  end
  Press(c[names[1]], "Host a game"); party.Run(0.5)
  for i = 2, table.getn(names) do party.Join(names[i]) end
  return party, c, c[names[1]].P
end
local function Players(P) return table.getn(P.room.players) end

---------------------------------------------------------------------------
-- The party tables (Blackjack stands for the kit; poker has its own copy)
---------------------------------------------------------------------------
do
  local party, c = Party({ game = "blackjack", object = function(ns) return ns.PartyBlackjack end, button = "Play with your party" },
    { "Ann", "Bob", "Cid" })
  local function Join(name) c[name].P:OnShow(); party.Run(1); Press(c[name], "Join"); party.Run(2) end
  Press(c.Ann, "Host a table"); party.Run(1)
  Join("Bob")
  c.Ann.T.seats[2].stack = 120
  c.Ann.T.dirtySeats[2], c.Ann.T.dirty = true, true
  party.Reload("Bob")
  party.Run(5)
  local t = c.Bob.T
  Check("a table after a reload: short, and topping up still means the table's stack", t.mode == "client" and t.seats[2].stack == 120
    and t.tableBuyIn == 500, t.tableBuyIn)
  Press(c.Bob, "Top up to 500"); party.Run(2)
  Check("...which works", c.Ann.T.seats[2].stack == 500 and t.seats[2].stack == 500)

  -- waiting for a seat while a round's on
  c.Ann.ns.TableKit.StopClock(c.Ann.T)
  c.Ann.T.round = c.Ann.T.round + 1        -- (no timers: a round that goes on and on)
  c.Ann.T.phase, c.Ann.T.actor = "playing", 0
  Join("Cid")
  Check("a round on: Cid waits for a seat", c.Cid.T.joining and c.Cid.T.joining.waiting and table.getn(c.Ann.T.pending) == 1)
  party.Run(90)
  Check("...for as long as it takes, while the host's there", c.Cid.T.joining ~= nil and c.Ann.T.phase == "playing")
  Press(c.Cid, "Host a table"); party.Run(1)
  Check("hosting instead: Cid's no longer in the queue", c.Cid.T.mode == "host" and c.Cid.T.joining == nil and table.getn(c.Ann.T.pending) == 0)
  Press(c.Cid, "Close table", true); party.Run(1)
  Join("Cid")
  Check("(waiting again)", c.Cid.T.joining and c.Cid.T.joining.waiting)
  party.Reload("Ann")
  party.Run(60)
  Check("the host reloads: Cid stops waiting", c.Cid.T.joining == nil and c.Cid.T.mode == "lobby")
  c.Ann.P:OnShow(); Press(c.Ann, "Host a table"); party.Run(1)
  Join("Cid")
  Check("...and can sit at the next table", c.Cid.T.mode == "client" and c.Cid.T.host == "Ann")
end

do
  local party, c = Party({ game = "holdem", object = function(ns) return ns.games.holdem end }, { "Ann", "Bob" })
  local function Say(from, to, text)
    for _, o in ipairs(c[to].env.all) do
      if rawget(o, "events") and o.events.CHAT_MSG_ADDON then
        c[to].env.Fire(o, "OnEvent", "CowCasino", "CHAT_MSG_ADDON", text, "PARTY", from .. c[to].env.REALM_SUFFIX)
      end
    end
  end
  local T = c.Bob.T
  local function Wait() T.joining = { host = "Ann", tid = "77", buyin = 500, sb = 5, bb = 10, at = party.clock, waiting = true } end
  Wait()
  for k in pairs(c.Bob.ns.Net.handlers) do Say("Ann", "Bob", k .. ";X;77") end
  Check("poker: the table closes while you wait for a seat", T.joining == nil)
  Wait(); party.Run(30)
  Check("poker: a quiet host is given a while", T.joining ~= nil)
  party.Run(15)
  Check("...and then you stop waiting", T.joining == nil)
end

---------------------------------------------------------------------------
-- The party games' room
---------------------------------------------------------------------------
do
  local party, c, ann = Room("hangman", { "Ann", "Bob", "Cid", "Dee" })
  Press(c.Ann, "Start"); party.Run(1)
  -- Bob reloads and never opens the game again
  party.Gone("Bob")
  party.Run(60)
  Check("a player goes quiet: kept for a minute, in case they're back", Players(ann) == 4)
  party.Run(25)
  Check("...then dropped, for everyone", Players(ann) == 3 and Players(c.Cid.P) == 3 and ann.room:Player("Bob") == nil)
  party.Run(200)
  Check("the ones still here stay", Players(ann) == 3 and c.Cid.P.room.mode == "client" and c.Dee.P.room.mode == "client")
  -- nobody plays: the game still ends
  party.Run(900)
  Check("everyone's wandered off: the game gets to its end", ann.G.phase == "o" and c.Cid.P.G.phase == "o", ann.G.phase)
  Press(c.Cid, "Leave game"); party.Run(1)
  Press(c.Cid, "Host a game"); party.Run(1)
  Check("a client that hosted before doesn't know the next word", c.Cid.P.HS.word == nil)
  Press(c.Cid, "Close game"); party.Run(1)

  -- joining one game and then hosting another
  Press(c.Cid, "Refresh"); party.Run(0.5)
  Press(c.Cid, "Join")
  Press(c.Cid, "Host a game")
  party.Run(3)
  Check("Join, then Host: you're only in your own", c.Cid.P.room.mode == "host" and c.Cid.P.room.joining == nil
    and ann.room:Player("Cid") == nil)
end

do
  -- an older copy never says it's still here, so it isn't dropped for that
  local party, c, ann = Room("hangman", { "Ann", "Bob" })
  party.Gone("Bob")
  ann.room:Player("Bob").heard = nil
  party.Run(120)
  Check("a player on an older version isn't dropped for being quiet", Players(ann) == 2)
end

do
  local party, c, ann = Room("mafia", { "Ann", "Bob", "Cid", "Dee", "Eve", "Fay" })
  Press(c.Ann, "Deal the roles"); party.Run(1)
  party.Run(0.5)
  party.Reload("Bob")
  party.Run(1.5)
  Check("Mafia: your role's back as soon as you are", c.Bob.P.G.roles == ann.HS.roles and ann.HS.roles ~= nil)
  -- the day: everyone's voted but the one who leaves
  local G, HS = ann.G, ann.HS
  local t = 0
  while G.phase ~= "d" and t < 120 do party.Run(1); t = t + 1 end
  local leaver
  for s = 2, G.n do if G.alive[s] and HS.roles and string.sub(HS.roles, s, s) == "T" then leaver = s end end
  if G.phase == "d" and leaver then
    local again
    for s = 1, G.n do if G.alive[s] and s ~= leaver then again = s end end
    HS.votes = { [again] = leaver }
    local day = G.day
    Press(c[G.names[leaver]], "Leave game"); party.Run(1)
    Check("Mafia: a vote for someone who leaves can be cast again", G.phase == "o" or (HS.votes[again] == nil and G.phase == "d" and G.day == day))
  end
end

do
  -- the last one who hasn't voted leaves: the day ends there
  local party, c, ann = Room("mafia", { "Ann", "Bob", "Cid", "Dee", "Eve", "Fay", "Gus" })
  local R = ann.HS and c.Ann.ns.MafiaRules
  R.Deal = function() return "MTTTTTT" end
  Press(c.Ann, "Deal the roles"); party.Run(1)
  local G, HS = ann.G, ann.HS
  local t = 0
  while G.phase ~= "d" and t < 120 do party.Run(1); t = t + 1 end
  local last
  for s = 2, G.n do if G.alive[s] then last = s end end
  HS.votes = {}
  local alive = {}
  for s = 1, G.n do if G.alive[s] and s ~= last then table.insert(alive, s) end end
  -- a spread of votes, so nobody has a majority
  for i, s in ipairs(alive) do HS.votes[s] = alive[math.mod(i, table.getn(alive)) + 1] end
  Press(c[G.names[last]], "Leave game"); party.Run(1)
  Check("Mafia: the last one to vote leaves, and the day ends", G.phase ~= "d", G.phase)
end

---------------------------------------------------------------------------
-- Odd Cow Out
---------------------------------------------------------------------------
do
  local party, c, ann = Room("oddcow", { "Ann", "Bob", "Cid", "Dee" })
  local G, HS = ann.G, ann.HS
  local function Say(cl, text)
    cl.env.TypeInto(cl.P.ui.box, text)
    cl.env.Fire(cl.P.ui.box, "OnEnterPressed")
    party.Run(1)
  end
  HS.lastOdd = nil
  repeat
    if G.phase ~= "w" then G.phase = "o" end
    c.Ann.env.Fire(c.Ann.P.ui.start, "OnClick", "LeftButton"); party.Run(1)
  until HS.odd ~= "Ann"
  local word = HS.word
  local n = 0
  while G.turn ~= HS.odd do n = n + 1; Say(c[G.turn], "zzz" .. n) end
  local odd = c[HS.odd]
  Say(odd, word)
  Check("Odd Cow Out: the Odd Cow's clue is the word: they're asked for another", table.getn(G.clues) == n and G.turn == HS.odd
    and string.find(odd.P.ui.status.text, "won't do", 1, true) ~= nil)
  Check("...without being told why", string.find(string.lower(odd.P.ui.status.text), string.lower(word), 1, true) == nil
    and string.find(odd.P.ui.status.text, "word", 1, true) == nil)
  Say(odd, "yyy")
  Check("...and another one counts", table.getn(G.clues) == n + 1 and G.turn ~= HS.odd)

  -- watching from partway
  table.insert(party.group, "Eve")
  c.Eve = party.NewClient("Eve")
  party.GroupChanged()
  Press(c.Eve, "Refresh"); party.Run(0.5)
  Press(c.Eve, "Watch"); party.Run(3)
  Check("watching from partway: the clues so far", c.Eve.P.room.watching and table.getn(c.Eve.P.G.clues) == table.getn(G.clues))

  -- a game that ends in round 1, and another
  local stays
  for _, name in ipairs({ "Bob", "Cid", "Dee" }) do
    if name ~= HS.odd and not stays then stays = name end
  end
  for _, name in ipairs({ "Bob", "Cid", "Dee" }) do
    if name ~= stays and G.phase ~= "o" then Press(c[name], "Leave game"); party.Run(1) end
  end
  party.Run(8)
  Check("(too few left: over in round 1)", G.phase == "o" and G.round == 1)
  for _, name in ipairs({ "Bob", "Cid", "Dee" }) do
    if c[name].P.room.mode == "lobby" then party.Join(name) end
  end
  for _, name in ipairs({ "Bob", "Cid", "Dee" }) do
    local b = Find(c[name], "Ready")
    if b then Press(c[name], "Ready"); party.Run(0.5) end
  end
  party.Run(1)
  Check("the next game: no clues left over from the last", G.phase == "c" and G.round == 1 and table.getn(c[stays].P.G.clues) == 0
    and c[stays].P.G.mine ~= nil and (c[stays].P.G.mine.odd or c[stays].P.G.mine.word == HS.word))
end

---------------------------------------------------------------------------
-- Categories
---------------------------------------------------------------------------
do
  local party, c, ann = Room("categories", { "Ann", "Bob", "Cid" })
  local G, HS = ann.G, ann.HS
  Press(c.Ann, "Start"); party.Run(1)
  Press(c.Bob, "Done"); party.Run(1)
  Check("(Bob's answers are in)", HS.done.Bob and c.Bob.P.ui.sent)
  party.Reload("Bob"); party.Run(2)
  Check("Categories: a reload after sending: they're still in", HS.done.Bob and c.Bob.P.ui.sent and Find(c.Bob, "Done") == nil)
  Press(c.Bob, "Leave game"); party.Run(1)
  party.Join("Bob")
  Check("leave and come back in the same round: you can answer again", G.phase == "a" and G.round == 1 and not HS.done.Bob
    and Find(c.Bob, "Done") ~= nil)
  c.Bob.env.TypeInto(c.Bob.P.ui.boxes[1], G.letter .. "xyz")
  Press(c.Bob, "Done"); party.Run(1)
  Check("...and it counts", HS.done.Bob and G.answers.Bob[1] == G.letter .. "xyz")
end

---------------------------------------------------------------------------
-- Sketch Telephone
---------------------------------------------------------------------------
do
  local party, c, ann = Room("telephone", { "Ann", "Bob", "Cid", "Dee" })
  local G = ann.G
  local names = { "Ann", "Bob", "Cid", "Dee" }
  local function Prompt(cl) return cl.P.ui.prompt.text or "" end
  local function Write(cl, text) cl.env.TypeInto(cl.P.ui.box, text); Press(cl, "Done") end
  local function Draw(cl, x)
    local pts = {}
    for i = 1, 130 do table.insert(pts, x + math.mod(i, 40)); table.insert(pts, 20 + i) end
    cl.P.ui.canvas:AddPoints(cl.name .. ":1", "A", 1, pts)
    party.Run(1)
    Press(cl, "Done")
  end
  local function Place(name) for i, n in ipairs(G.order) do if n == name then return i end end end
  local function Before(name) return G.game .. "." .. (G.step - 1) .. "." .. ann.ChainOf(Place(name), G.step, 4) end
  Press(c.Ann, "Start"); party.Run(1)
  for _, n in ipairs(names) do Write(c[n], "words of " .. n) end
  party.Run(1)
  local want = Prompt(c.Bob)
  Check("(step 2: Bob has words to draw)", G.step == 2 and string.find(want, "words of", 1, true) ~= nil)
  party.Reload("Bob"); party.Run(2)
  Check("Sketch Telephone: back from a reload with your words", Prompt(c.Bob) == want, Prompt(c.Bob))
  for i, n in ipairs(names) do Draw(c[n], 10 * i) end
  party.Run(1)
  local ctx = Before("Bob")
  Check("(...and he can draw: step 3)", G.step == 3 and G.got[ctx] == true)
  party.Reload("Bob"); party.Run(2)
  local store = c.Bob.P.G.draws[ctx]
  Check("back from a reload with your drawing, every point of it", c.Bob.P.G.got[ctx] and store
    and ann.StorePoints(store) == 130 and c.Bob.P.ui.shown == ctx, store and ann.StorePoints(store))
  Write(c.Bob, "bob's guess"); party.Run(1)
  party.Reload("Bob"); party.Run(2)
  Check("a reload after handing in: it stands", ann.HS.done.Bob and c.Bob.P.ui.sent and Find(c.Bob, "Done") == nil)

  -- Dee leaves without a word: whoever has that chain next draws the last words there were
  table.insert(party.group, "Eve")
  c.Eve = party.NewClient("Eve")
  party.GroupChanged()
  Press(c.Eve, "Refresh"); party.Run(0.5)
  Press(c.Eve, "Watch"); party.Run(1)
  local gap = ann.ChainOf(Place("Dee"), 3, 4)
  Write(c.Ann, "ann's guess"); Write(c.Cid, "cid's guess"); party.Run(0.5)
  Press(c.Dee, "Leave game"); party.Run(1.5)
  local heir = G.order[ann.PlaceFor(gap, 4, 4)]
  Check("someone leaves mid-chain: the next artist gets the last words, never a blank", G.step == 4 and heir ~= "Dee"
    and string.find(Prompt(c[heir]), G.texts[G.game .. ".1." .. gap], 1, true) ~= nil, Prompt(c[heir]))
  for i, n in ipairs({ "Ann", "Bob", "Cid" }) do Draw(c[n], 10 * i) end
  party.Run(1.5)
  Check("(the chains are shown)", G.phase == "v")
  local fine, seen = true, 0
  while G.phase == "v" do
    local at = G.game .. "." .. G.entry .. "." .. G.chain
    party.Run(1.5)
    if G.phase == "v" and at == G.game .. "." .. G.entry .. "." .. G.chain then
      seen = seen + 1
      for _, n in ipairs({ "Bob", "Eve" }) do
        local g = c[n].P.G
        if (G.got[at] or false) ~= (g.got[at] or false) or G.texts[at] ~= g.texts[at]
          or (G.draws[at] and G.got[at] and ann.StorePoints(G.draws[at]) ~= ann.StorePoints(g.draws[at])) then
          fine = false
          print("missing for " .. n .. ": " .. at)
        end
      end
      c.Ann.env.Fire(ann.ui.next, "OnClick", "LeftButton")
    end
    party.Run(0.3)
  end
  Check("the chains at the end: all there, after a reload and for a latecomer", fine and seen == 16, seen)
  local total = 0
  for step = 1, 8 do total = total + 8 * ann.ShowTime(step, 8) end
  Check("8 players: the chains take under 7 minutes", total < 420 and ann.ShowTime(2, 8) > ann.ShowTime(1, 8), total)
end

---------------------------------------------------------------------------
-- Sketch & Guess: a second game that starts on the turn the first ended on
---------------------------------------------------------------------------
do
  local party, c, ann = Room("sketch", { "Ann", "Bob", "Cid" })
  Press(c.Ann, "Start"); party.Run(1)
  local S = ann.S or ann.State
  if S then
    local bob = c.Bob.P.S or c.Bob.P.State
    table.insert(bob.log, "an old guess")
    S.phase = "o"
    ann.room:Broadcast(); party.Run(1)
    Press(c.Bob, "Ready"); Press(c.Cid, "Ready"); party.Run(1)
    local old = false
    for _, line in ipairs(bob.log) do if line == "an old guess" then old = true end end
    Check("Sketch & Guess: the next game starts clean", S.phase == "d" and S.turn == 1 and bob.turn == 1 and not old)
  else
    Check("Sketch & Guess: state exposed", false)
  end
end

---------------------------------------------------------------------------
-- Board games: the end you missed
---------------------------------------------------------------------------
local function Board(id)
  local party, c = Party({ game = id, object = function(ns) return ns.games[id] end }, { "Ann", "Bob" })
  Press(c.Ann, "Challenge the group"); party.Run(1)
  Press(c.Bob, "Accept"); party.Run(1)
  return party, c, c.Ann.P, c.Bob.P
end
do
  local party, c, ann = Board("chess")
  local saved = party.Gone("Bob")
  Press(c.Ann, "Resign"); party.Run(3.2); Press(c.Ann, "Confirm"); party.Run(1)
  party.Back("Bob", saved); party.Run(2)
  local s = c.Bob.P.db.stats
  Check("Chess: they resign while you reload: you're told, and it's your win", c.Bob.P.S.game == nil and s.wins == 1 and s.losses == 0)
  Check("...once", (party.Run(40) or true) and s.wins == 1 and ann.db.stats.losses == 1)
end
do
  local party, c, ann, bob = Board("chess")
  -- fool's mate, the last move made while the other side reloads
  local white = ann.S.game.me == "w" and "Ann" or "Bob"
  local black = white == "Ann" and "Bob" or "Ann"
  local function Move(name, from, to)
    local P = c[name].P
    for _, m in ipairs(P.def.rules.Moves(P.S.game.pos)) do
      if m.path[1] == from and m.path[table.getn(m.path)] == to then P:Play(m, "me") party.Run(1) return end
    end
    error("no move " .. from .. "-" .. to)
  end
  local function Sq(text) return (tonumber(string.sub(text, 2, 2)) - 1) * 8 + string.byte(text, 1) - 96 end
  Move(white, Sq("f2"), Sq("f3")); Move(black, Sq("e7"), Sq("e5")); Move(white, Sq("g2"), Sq("g4"))
  local saved = party.Gone(white)
  Move(black, Sq("d8"), Sq("h4"))
  Check("(checkmate)", c[black].P.S.game == nil and c[black].P.db.stats.wins == 1)
  party.Back(white, saved); party.Run(2)
  Check("Chess: mated while you reload: you get the move, and the result", c[white].P.S.game == nil and c[white].P.db.stats.losses == 1)
end
do
  local party, c, ann, bob = Board("chess")
  Press(c.Bob, "Offer draw"); party.Run(1)
  local saved = party.Gone("Bob")
  Press(c.Ann, "Accept draw"); party.Run(1)
  party.Back("Bob", saved); party.Run(2)
  Check("Chess: your draw offer's taken while you reload", ann.db.stats.draws == 1 and c.Bob.P.S.game == nil and c.Bob.P.db.stats.draws == 1)
end
do
  local party, c, ann, bob = Board("chess")
  c.Ann.ns:ResetStats(ann)
  ann:Finish(nil, "Called off.")
  local s = ann.db.stats
  Check("stats reset mid-game, then called off: nothing below 0", s.games == 0 and s.partyGames == 0)
end

do
  local party, c, ann, bob = Board("battleship")
  local g = bob.S.game
  local was = c.Bob.ns.BattleshipRules.EncodeFleet(g.fleet)
  c.Bob.env.Fire(bob.ui.squares[g.fleet[1].start], "OnClick", "LeftButton")
  Check("(Bob's holding a ship)", bob.S.pick ~= nil and g.fleet[bob.S.pick].start == nil)
  Press(c.Ann, "Ready"); party.Run(1)
  Check("Battleship: they're ready while you hold a ship", g.theirCommit ~= nil and bob.db.party.fleet == was)
  party.Reload("Bob"); party.Run(1)
  bob = c.Bob.P
  Check("...and a reload puts it back where it was", c.Bob.ns.BattleshipRules.EncodeFleet(bob.S.game.fleet) == was)
  Press(c.Bob, "Ready"); party.Run(1)

  -- Ann sinks everything but the last square; Bob's gone for the last shot's answer
  local R = c.Bob.ns.BattleshipRules
  local targets = {}
  for k = 1, table.getn(R.FLEET) do for _, s in ipairs(R.ShipCells(bob.S.game.fleet, k)) do table.insert(targets, s) end end
  local water, i, guard = 1, 1, 0
  local annFleet = {}
  for k = 1, table.getn(R.FLEET) do for _, s in ipairs(R.ShipCells(ann.S.game.fleet, k)) do annFleet[s] = true end end
  while i <= table.getn(targets) and guard < 200 do
    guard = guard + 1
    if ann:Turn(ann.S.game) == "me" then
      if i == table.getn(targets) then break end
      ann:Fire(targets[i]); i = i + 1
    else
      while annFleet[water] do water = water + 1 end
      bob:Fire(water); water = water + 1
    end
    party.Run(0.8)
  end
  ann:Fire(targets[i])
  for _ = 1, 30 do if bob.S.game then party.Tick() end end
  local saved = party.Gone("Ann")        -- (Bob's answer is still on its way)
  party.Run(1)
  Check("(the last ship's sunk, the shooter gone)", c.Bob.P.S.game == nil and c.Bob.P.db.stats.losses == 1)
  party.Back("Ann", saved); party.Run(3)
  local A = c.Ann.P
  Check("Battleship: you sank the last one and reloaded: it's your win", A.S.game == nil and A.db.stats.wins == 1)
  Check("...and their fleet checks out", A.S.over and A.S.over.checked and string.find(A.ui.status.text, "match every answer", 1, true) ~= nil,
    A.ui.status.text)
end

---------------------------------------------------------------------------
-- Solo Blackjack: a hand cut off by a reload
---------------------------------------------------------------------------
do
  local saved, bets
  for try = 1, 60 do
    local env, ns = H.Start({ chips = 1000 })
    H.Use(env)
    ns:OpenGame("blackjack")
    ns.games.blackjack.introUp = false
    ns:UpdateIntro(ns.games.blackjack)
    ns.games.blackjack:OnShow()
    H.Press("Deal ", true)
    local d = H.Find("Double")
    if d and d.enabled then
      env.Fire(d, "OnClick", "LeftButton")       -- both bets are in; the dealer's drawing
      if ns.games.blackjack:ChipsInPlay() then
        saved = Copy(env.CowCasinoDB)
        H.Tick(20)
        bets = env.CowCasinoDB.blackjack.live
        break
      end
    end
  end
  Check("Blackjack: a doubled hand, both bets in", saved and saved.chips == 950 and saved.blackjack.live == 50, saved and saved.chips)
  Check("...nothing's owed once it's settled", bets == nil)
  saved.chips = 0
  local env, ns = H.Start(Copy(saved))
  H.Use(env)
  Check("a reload with your last chips on the table: not out of chips", not ns:IsBroke())
  ns:OpenGame("blackjack")
  Check("...they're back when you open the game", ns.db.chips == 50 and ns.db.blackjack.live == nil, ns.db.chips)
end

---------------------------------------------------------------------------
-- No chips: what's free still opens
---------------------------------------------------------------------------
do
  local env, ns = H.Start({ chips = 0 })
  H.Use(env)
  H.Tick(1)
  Check("no chips: the fresh stack screen, with a way past it", ns.rebuyPage:IsShown() and H.Find("Just the free games") ~= nil)
  H.Press("Just the free games")
  H.Tick(4)
  Check("...which stays out of the way on the menu", not ns.rebuyPage:IsShown() and ns.currentGame == nil)
  ns:OpenGame("hangman"); H.Tick(5)
  Check("Hangman opens, and keeps you", ns.currentGame == "hangman")
  ns:ShowMenu(); ns:OpenGame("chess"); H.Tick(5)
  Check("so does Chess", ns.currentGame == "chess")
  ns:ShowMenu(); ns:OpenGame("slots")
  Check("Slots brings the fresh stack screen back", ns.currentGame == nil and ns.rebuyPage:IsShown())
  H.Press("1,000 chips")
  ns.db.chips = 0
  H.Tick(1)
  Check("...and running out again asks again", ns.rebuyPage:IsShown())
end

---------------------------------------------------------------------------
-- /casino net: the answers are for whoever asked
---------------------------------------------------------------------------
do
  local party, c = Party({ game = "chess", object = function(ns) return ns.games.chess end }, { "Ann", "Bob", "Cid" })
  local said = { Ann = 0, Bob = 0, Cid = 0 }
  for name, cl in pairs(c) do
    local name = name
    cl.ns.Print = function(self, text) if string.find(text, "answered", 1, true) then said[name] = said[name] + 1 end end
  end
  c.Ann.env.SlashCmdList.COWCASINO("net"); party.Run(3)
  Check("/casino net: both answer, and only Ann hears about it", said.Ann == 2 and said.Bob == 0 and said.Cid == 0,
    said.Ann .. " " .. said.Bob .. " " .. said.Cid)
end

H.Done("REJOIN")
