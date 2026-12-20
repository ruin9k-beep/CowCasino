-- Odd Cow Out: the rules (a clue giving the word away, counting votes, the
-- points), and the party game between isolated clients on the room kit: each
-- player's card (the word, or the Odd Cow's category), clues in turn, the
-- clock, voting, a caught Odd Cow guessing, an escape, game over, a player
-- joining mid-round, watching, leaving, and the screens' layout.
local H = dofile("harness.lua")
local L = dofile("layout.lua")
local Check = H.Check

local env, ns = H.Start(nil)
local O = ns.games.oddcow
Check("Odd Cow Out is on the menu, under Party", O ~= nil and ns:GameCategory(O) == "party" and O.multiplayer)

-- rules
Check("a clue holding the word gives it away (any case, spaces or dashes)", O.GivesAway("big Murloc", "murloc")
  and O.GivesAway("Night-Elf ears", "night elf") and O.GivesAway("murl", "murloc") and not O.GivesAway("fishy", "murloc")
  and not O.GivesAway("mu", "murloc"))
local out, count = O.Tally({ a = "c", b = "c", c = "a", d = "c" })
Check("votes: the most goes out", out == "c" and count.c == 3 and count.a == 1)
Check("...a tie at the top sends nobody", O.Tally({ a = "c", b = "d", c = "a", d = "c", e = "d" }) == nil)
Check("...and so do no votes", O.Tally({}) == nil)
local order = { "a", "b", "c", "d" }
local p = O.Points("c", "c", order, { a = "c", b = "a", d = "c" })
Check("caught: everyone else 1, 2 for voting for the Odd Cow", p.a == 2 and p.b == 1 and p.d == 2 and p.c == nil)
p = O.Points("e", "c", order, {})
Check("escaped: the Odd Cow 3, nobody else", p.c == 3 and p.a == nil)
p = O.Points("g", "c", order, { a = "c" })
Check("caught but named the word: the Odd Cow 2", p.c == 2 and p.a == nil)

---------------------------------------------------------------------------
-- The party game
---------------------------------------------------------------------------
local party = H.Party({ game = "oddcow", object = function(ns) return ns.OddCow end })
local NewClient, GroupChanged, Run, byName = party.NewClient, party.GroupChanged, party.Run, party.byName
local function InPanel(cl, o)
  local root = cl.P.panel
  while o do
    if not o.shown then return false end
    if o == root then return true end
    o = o.parent
  end
  return false
end
local function FindIn(cl, text)
  for _, o in ipairs(cl.env.all) do
    if o.kind == "Button" and InPanel(cl, o) and (o.text == text or (string.sub(text, -1) == "*"
      and string.find(o.text or "", string.sub(text, 1, -2), 1, true) == 1)) then return o end
  end
end
local function PressIn(cl, text)
  local b = FindIn(cl, text)
  if not b then error(cl.name .. ": no button " .. text) end
  assert(b.enabled, cl.name .. ": button disabled: " .. text)
  cl.env.Fire(b, "OnClick", "LeftButton")
end
local function Say(cl, text)
  cl.env.TypeInto(cl.P.ui.box, text)
  cl.env.Fire(cl.P.ui.box, "OnEnterPressed")
  Run(0.5)
end
local function VoteFor(cl, name)
  for i, pl in ipairs(cl.P.room.players) do
    if pl.name == name then
      local b = cl.P.ui.rows[i].vote
      assert(InPanel(cl, b) and b.enabled, cl.name .. ": can't vote for " .. name)
      cl.env.Fire(b, "OnClick", "LeftButton")
      Run(0.5)
      return
    end
  end
  error("no player " .. name)
end
local function Layout(label, cl)
  local problems = L.Check(cl.env, cl.P.panel, { skip = { cl.ns.frame.optionsButton } })
  Check(label .. ": nothing off the screen or overlapping", table.getn(problems) == 0, table.concat(problems, "; "))
end

party.group = { "Ann", "Bob", "Cid", "Dee" }
local ann, bob, cid, dee = NewClient("Ann"), NewClient("Bob"), NewClient("Cid"), NewClient("Dee")
local all = { ann, bob, cid, dee }
GroupChanged()
PressIn(ann, "Host a game")
Run(0.5)
for _, cl in ipairs({ bob, cid, dee }) do
  PressIn(cl, "Refresh")
  Run(0.5)
  PressIn(cl, "Join")
  Run(1)
end
local AG, room, HS = ann.P.G, ann.P.room, ann.P.HS
Check("three join: four players, waiting for the host", table.getn(room.players) == 4 and table.getn(dee.P.room.players) == 4
  and FindIn(ann, "Start") ~= nil and FindIn(bob, "Start") == nil)
Layout("the host's settings", ann)
ann.env.Fire(ann.P.ui.roundsStep.down, "OnClick", "LeftButton")      -- 3 rounds
ann.env.Fire(ann.P.ui.clueStep.down, "OnClick", "LeftButton")        -- 20 seconds a clue
Run(0.5)
Check("the host's settings reach everyone", AG.set.rounds == 3 and bob.P.G.set.rounds == 3 and cid.P.G.set.clue == 20)
PressIn(ann, "Start")
Run(1)

local function Odd() return byName[HS.odd] end
local word = HS.word
local cards = 0
for _, cl in ipairs(all) do
  local m = cl.P.G.mine
  if cl.name == HS.odd then
    if m and m.odd and m.hint == HS.hint and not string.find(cl.P.ui.card.text, string.upper(word), 1, true) then cards = cards + 1 end
  elseif m and m.word == word and string.find(cl.P.ui.card.text, string.upper(word), 1, true) then
    cards = cards + 1
  end
end
Check("Start: round 1, the herd sees the word, the Odd Cow only the category", AG.phase == "c" and AG.round == 1
  and bob.P.G.phase == "c" and cards == 4)
Layout("a round", ann)

local function Turn() return byName[AG.turn] end
local t1 = Turn()
Check("only the player whose turn it is can give a clue", InPanel(t1, t1.P.ui.box)
  and not InPanel(byName[t1.name == "Ann" and "Bob" or "Ann"], ann.P.ui.box))
if t1.name ~= HS.odd then
  Say(t1, "my " .. string.upper(word) .. " clue")
  Check("a clue that gives the word away is refused", AG.turn == t1.name and table.getn(AG.clues) == 0
    and string.find(t1.P.ui.status.text, "gives the word away", 1, true) ~= nil)
end
Say(t1, "first clue")
Check("a clue: everyone sees it, the turn moves on", table.getn(AG.clues) == 1 and AG.turn ~= t1.name
  and bob.P.G.clues[1] and bob.P.G.clues[1].clue == "first clue")
local t2 = AG.turn
Run(21)
Check("the clock runs out: a blank clue and the next turn", table.getn(AG.clues) == 2 and AG.clues[2].clue == "..."
  and AG.turn ~= t2)
Say(Turn(), "third")
Say(Turn(), "fourth")
Check("round the table once: the vote", AG.phase == "v" and dee.P.G.phase == "v" and table.getn(cid.P.G.clues) == 4)
Layout("the vote", ann)

-- everyone votes for the Odd Cow (who votes for someone else)
local odd = HS.odd
local other
for _, cl in ipairs(all) do if cl.name ~= odd then other = other or cl.name end end
for _, cl in ipairs(all) do
  if cl.name == odd then VoteFor(cl, other) else VoteFor(cl, odd) end
end
Check("the Odd Cow voted out: their guess", AG.phase == "g" and AG.turn == odd and InPanel(Odd(), Odd().P.ui.box))
Say(Odd(), "definitely wrong")
Check("a wrong guess: caught, the herd scores (2 each, for voting right)", AG.phase == "r" and AG.result == "c"
  and room:Player(other).score == 2 and room:Player(odd).score == 0 and bob.P.G.word == word and bob.P.G.odd == odd)
Check("...every client shows the reveal", string.find(cid.P.ui.card.text, string.upper(word), 1, true) ~= nil)
Check("...and the Odd Cow counts it", Odd().ns.db.oddcow.stats.odd == 1 and Odd().ns.db.oddcow.stats.caught == 1)

-- round 2: a tie, and the Odd Cow escapes
Run(8)
Check("round 2, a new Odd Cow", AG.round == 2 and AG.phase == "c" and HS.odd ~= odd)
odd = HS.odd
for _ = 1, 4 do Say(Turn(), "hmm") end
local names = {}
for _, cl in ipairs(all) do table.insert(names, cl.name) end
-- two votes each on two players: a tie
local tie = { [names[1]] = names[2], [names[2]] = names[1], [names[3]] = names[2], [names[4]] = names[1] }
for _, cl in ipairs(all) do VoteFor(cl, tie[cl.name]) end
Check("a tie at the top: the Odd Cow escapes for 3", AG.phase == "r" and AG.result == "e" and room:Player(odd).score >= 3)

-- round 3: caught, but names the word
Run(8)
odd = HS.odd
word = HS.word
local before = room:Player(odd).score
for _ = 1, 4 do Say(Turn(), "clue") end
for _, cl in ipairs(all) do
  if cl.name == odd then VoteFor(cl, other ~= odd and other or names[1] ~= odd and names[1] or names[2]) else VoteFor(cl, odd) end
end
Say(Odd(), string.upper(word))
Check("a caught Odd Cow naming the word scores 2", AG.result == "g" and room:Player(odd).score == before + 2)
Run(8)
Check("after the last round: game over for all", AG.phase == "o" and bob.P.G.phase == "o"
  and string.find(bob.P.ui.status.text, "Game over", 1, true) ~= nil and FindIn(ann, "Play again*") ~= nil)
Check("every client counted the game", ann.ns.db.oddcow.stats.games == 1 and dee.ns.db.oddcow.stats.games == 1)

-- a new game; Eve joins partway through the round and sits it out
for _, cl in ipairs({ bob, cid, dee }) do PressIn(cl, "Ready") end
Run(1)
Check("everyone ready: a new game", AG.round == 1 and AG.phase == "c" and room:Player("Bob").score == 0)
table.insert(party.group, "Eve")
local eve = NewClient("Eve")
GroupChanged()
PressIn(eve, "Refresh")
Run(0.5)
PressIn(eve, "Join")
Run(2)
Check("joining mid-round: Eve watches it out (no clue turn, no vote)", table.getn(room.players) == 5
  and eve.P.G.out.Eve and string.find(eve.P.ui.card.text, "watching", 1, true) ~= nil)
local turns = {}
for _ = 1, 4 do
  turns[AG.turn] = true
  Say(Turn(), "go")
end
Check("...the round goes round the four only", AG.phase == "v" and not turns.Eve)
Check("...she can't vote, and nobody can vote for her", not InPanel(eve, eve.P.ui.rows[1].vote)
  and not InPanel(bob, bob.P.ui.rows[5].vote))
for _, cl in ipairs(all) do VoteFor(cl, cl.name == HS.odd and (cl.name == "Ann" and "Bob" or "Ann") or HS.odd) end
Say(Odd(), "nope")
Run(8)
Check("...and plays the next round", AG.round == 2 and not eve.P.G.out.Eve and eve.P.G.mine ~= nil)

-- the turn player leaves: the next one goes
local gone = Turn()
if gone == ann then Say(ann, "skip") gone = Turn() end
PressIn(gone, "Leave game")
Run(0.5)
Check("the player whose turn it was leaves: the next one goes", AG.turn ~= gone.name and AG.phase ~= "w"
  and table.getn(room.players) == 4)

-- watching
table.insert(party.group, "Fay")
local fay = NewClient("Fay")
GroupChanged()
PressIn(fay, "Refresh")
Run(0.5)
PressIn(fay, "Watch")
Run(2)
Check("watching: Fay follows along without a place", fay.P.room.watching and fay.P.G.round == AG.round
  and room:Player("Fay") == nil and FindIn(fay, "Stop watching") ~= nil)

PressIn(ann, "Close game")
Run(0.5)
Check("closing sends everyone to the lobby", room.mode == "lobby" and bob.P.room.mode == "lobby" and fay.P.room.mode == "lobby")
Check("no addon message ran long", party.stats.longest <= 254, party.stats.longest)
H.Done("ODDCOW")
