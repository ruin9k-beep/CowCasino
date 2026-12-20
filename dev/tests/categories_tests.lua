-- Categories: the rules (what fits the letter, unique and shared answers,
-- thrown-out answers), and the party game between isolated clients: a round's
-- letter and categories, answering (Done, and the clock sending what's
-- typed), judging a category at a time with rejects, the scores, game over,
-- a late joiner, leaving, and the screens' layout.
local H = dofile("harness.lua")
local L = dofile("layout.lua")
local Check = H.Check

local env, ns = H.Start(nil)
local C = ns.games.categories
Check("Categories is on the menu, under Party", C ~= nil and ns:GameCategory(C) == "party" and C.multiplayer)

-- rules
Check("an answer fits its letter (any case; the, a, an skipped)", C.Fits("Murloc", "M") and C.Fits("the Molten Core", "m")
  and C.Fits("an Ogre", "O") and C.Fits("A Murloc", "M") and not C.Fits("Kobold", "M") and not C.Fits("", "M")
  and C.Fits("Tauren", "t"))
local how, pts = C.Judge("M", { a = "Murloc", b = "murloc!", c = "Mage", d = "Kodo", e = "", f = "Moonkin" }, { f = true })
Check("judging: shared 1, unique 2, wrong letter, blank and thrown out 0", how.a == "s" and pts.a == 1 and how.b == "s"
  and how.c == "u" and pts.c == 2 and how.d == "x" and pts.d == 0 and how.e == "" and pts.e == 0 and how.f == "r" and pts.f == 0)
how = C.Judge("R", { a = "R", b = "Rat" }, {})
Check("...a one-letter answer is judged like any other", how.a == "u" and how.b == "u")
Check("thrown out: more than half of the other players", C.Out(2, 3) and not C.Out(1, 3) and not C.Out(1, 2) and C.Out(2, 2))
Check("enough categories for many rounds", table.getn(C.CATEGORIES) >= 60)

---------------------------------------------------------------------------
-- The party game
---------------------------------------------------------------------------
local party = H.Party({ game = "categories", object = function(ns) return ns.Categories end })
local NewClient, GroupChanged, Run = party.NewClient, party.GroupChanged, party.Run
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
local function Layout(label, cl)
  local problems = L.Check(cl.env, cl.P.panel, { skip = { cl.ns.frame.optionsButton } })
  Check(label .. ": nothing off the screen or overlapping", table.getn(problems) == 0, table.concat(problems, "; "))
end
local function Type(cl, answers)
  for i, a in ipairs(answers) do cl.env.TypeInto(cl.P.ui.boxes[i], a) end
end
local function NextIn(cl)
  assert(InPanel(cl, cl.P.ui.next) and cl.P.ui.next.enabled, cl.name .. ": no Next")
  cl.env.Fire(cl.P.ui.next, "OnClick", "LeftButton")
end
local function RowOf(cl, name)
  for i, p in ipairs(cl.P.room.players) do if p.name == name then return cl.P.ui.rows[i] end end
end

party.group = { "Ann", "Bob", "Cid" }
local ann, bob, cid = NewClient("Ann"), NewClient("Bob"), NewClient("Cid")
GroupChanged()
PressIn(ann, "Host a game")
Run(0.5)
for _, cl in ipairs({ bob, cid }) do
  PressIn(cl, "Refresh")
  Run(0.5)
  PressIn(cl, "Join")
  Run(1)
end
local AG, room = ann.P.G, ann.P.room
Check("two join: three players", table.getn(room.players) == 3 and FindIn(ann, "Start") ~= nil and FindIn(bob, "Start") == nil)
Layout("the host's settings", ann)
ann.env.Fire(ann.P.ui.roundsStep.down, "OnClick", "LeftButton")    -- 3 rounds
ann.env.Fire(ann.P.ui.timeStep.down, "OnClick", "LeftButton")      -- 60 seconds
Run(0.5)
Check("the host's settings reach everyone", bob.P.G.set.rounds == 3 and cid.P.G.set.time == 60)
PressIn(ann, "Start")
Run(0.5)
local L1 = AG.letter
Check("Start: a letter and six categories for all", AG.phase == "a" and bob.P.G.phase == "a" and bob.P.G.letter == L1
  and table.getn(cid.P.G.cats) == 6 and cid.P.G.cats[3] == AG.cats[3] and InPanel(bob, bob.P.ui.boxes[6]))
Layout("answering", bob)

local l = string.lower(L1)
Type(ann, { l .. "apple", "the " .. l .. "oon", l .. "ix", "", "zzz", l .. "one" })
Type(bob, { l .. "apple", l .. "oon", l .. "ox", l .. "ee", "", l .. "two" })
Type(cid, { l .. "cherry", "", l .. "ix", l .. "ee", "", l .. "three" })
PressIn(bob, "Done")
Run(0.5)
Check("Done sends Bob's answers; the boxes go", bob.P.ui.sent and not InPanel(bob, bob.P.ui.boxes[1])
  and ann.P.G.answers.Bob[2] == l .. "oon" and string.find(bob.P.ui.status.text, "Waiting", 1, true) ~= nil)
Check("...and the host sees who's done", ann.P.HS.done.Bob and not ann.P.HS.done.Cid)
Run(66)
Check("the clock sends what the others typed: judging category 1", AG.phase == "j" and AG.cat == 1
  and bob.P.G.phase == "j" and ann.P.G.answers.Cid[1] == l .. "cherry")
Check("...everyone has every answer", cid.P.G.answers.Ann[1] == l .. "apple" and bob.P.G.answers.Cid[1] == l .. "cherry")
Layout("judging", bob)

-- category 1: Ann and Bob share; Bob and Cid throw out Ann's (it's thrown out, Bob's is now unique)
local b1 = RowOf(cid, "Ann").reject
cid.env.Fire(b1, "OnClick", "LeftButton")
bob.env.Fire(RowOf(bob, "Ann").reject, "OnClick", "LeftButton")
Run(0.5)
Check("rejects show for everyone", string.find(RowOf(ann, "Ann").votes.text, "x2", 1, true) ~= nil
  and RowOf(bob, "Ann").reject.text == "Keep" and not InPanel(ann, RowOf(ann, "Ann").reject))
for _, cl in ipairs({ ann, bob, cid }) do NextIn(cl) end
Run(0.5)
Check("everyone presses Next: category 2", AG.cat == 2 and bob.P.G.cat == 2)
-- 2: Ann "the Xoon" and Bob "Xoon" are the same answer; Cid blank
for _, cl in ipairs({ ann, bob, cid }) do NextIn(cl) end
Run(0.5)
-- 3: Ann and Cid share
Run(26)
Check("the clock moves judging on too", AG.cat == 4)
for _ = 4, 6 do
  for _, cl in ipairs({ ann, bob, cid }) do NextIn(cl) end
  Run(0.5)
end
local function Score(n) return room:Player(n).score end
-- Ann: 0 (thrown out) + 1 (shared) + 1 (shared) + 0 + 0 (wrong letter) + 2 = 4
-- Bob: 2 (unique once Ann's went) + 1 + 2 + 1 + 0 + 2 = 8
-- Cid: 2 + 0 + 1 + 1 + 0 + 2 = 6
Check("round over: the scores", AG.phase == "r" and Score("Ann") == 4 and Score("Bob") == 8 and Score("Cid") == 6,
  Score("Ann") .. " " .. Score("Bob") .. " " .. Score("Cid"))
Check("...every client shows them, with the round's points", bob.P.G.phase == "r"
  and string.find(bob.P.ui.rows[1].name.text, "Bob", 1, true) ~= nil and string.find(bob.P.ui.rows[1].answer.text, "+8", 1, true) ~= nil)
Check("...and counts them", bob.ns.db.categories.stats.points == 8 and cid.ns.db.categories.stats.answers == 4)
Layout("the scores", bob)

-- a late joiner sits the round out
Run(9)
Check("round 2: a new letter and boxes cleared", AG.round == 2 and AG.phase == "a" and (bob.P.ui.boxes[1].text or "") == "")
table.insert(party.group, "Dee")
local dee = NewClient("Dee")
GroupChanged()
PressIn(dee, "Refresh")
Run(0.5)
PressIn(dee, "Join")
Run(1)
Check("joining mid-round: Dee waits for the next", table.getn(room.players) == 4 and not InPanel(dee, dee.P.ui.boxes[1])
  and string.find(dee.P.ui.status.text, "next round", 1, true) ~= nil)
for _, cl in ipairs({ ann, bob, cid }) do PressIn(cl, "Done") end
Run(0.5)
Check("everyone done early: judging starts", AG.phase == "j")
Check("...Dee can't judge, and has no row", not InPanel(dee, dee.P.ui.next) and (RowOf(ann, "Dee").name.text or "") == "")
PressIn(cid, "Leave game")
Run(0.5)
Check("someone leaving mid-judging doesn't stop it", table.getn(room.players) == 3 and AG.phase == "j")
for _ = 1, 6 do
  for _, cl in ipairs({ ann, bob }) do NextIn(cl) end
  Run(0.5)
end
Run(9)
Check("round 3, with Dee in", AG.round == 3 and InPanel(dee, dee.P.ui.boxes[1]))
for _, cl in ipairs({ ann, bob, dee }) do PressIn(cl, "Done") end
Run(0.5)
for _ = 1, 6 do
  for _, cl in ipairs({ ann, bob, dee }) do NextIn(cl) end
  Run(0.5)
end
Run(9)
Check("after the last round: game over", AG.phase == "o" and dee.P.G.phase == "o"
  and string.find(bob.P.ui.status.text, "Game over", 1, true) ~= nil and ann.ns.db.categories.stats.games == 1)
PressIn(ann, "Close game")
Run(0.5)
Check("closing sends everyone to the lobby", room.mode == "lobby" and bob.P.room.mode == "lobby")
Check("no addon message ran long", party.stats.longest <= 254, party.stats.longest)
H.Done("CATEGORIES")
