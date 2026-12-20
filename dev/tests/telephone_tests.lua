-- Sketch Telephone: the chains (who works on which chain at each step), and
-- the party game between isolated clients: writing the first words, drawing
-- what the previous player wrote (strokes travelling straight from each
-- artist), writing what a drawing shows, the clock handing in what's there,
-- showing the chains at the end, a latecomer watching, someone leaving, and
-- the screens' layout.
local H = dofile("harness.lua")
local L = dofile("layout.lua")
local Check = H.Check

local env, ns = H.Start(nil)
local T = ns.games.telephone
Check("Sketch Telephone is on the menu, under Party", T ~= nil and ns:GameCategory(T) == "party" and T.multiplayer)

-- the chains
Check("steps: write, draw, write, draw...", T.Kind(1) == "w" and T.Kind(2) == "d" and T.Kind(3) == "t" and T.Kind(4) == "d")
do
  local ok = true
  for n = 3, 8 do
    for s = 1, n do
      local seen = {}
      for p = 1, n do
        local c = T.ChainOf(p, s, n)
        if seen[c] or T.PlaceFor(c, s, n) ~= p then ok = false end
        seen[c] = true
      end
    end
    -- every chain visits every place once, starting with its own
    for c = 1, n do
      local seen = {}
      for s = 1, n do seen[T.PlaceFor(c, s, n)] = true end
      for p = 1, n do if not seen[p] then ok = false end end
      if T.PlaceFor(c, 1, n) ~= c then ok = false end
    end
  end
  Check("each step, everyone has a different chain; each chain goes round everyone once", ok)
end
Check("the next step of a chain is the next player's", T.PlaceFor(1, 2, 4) == 2 and T.ChainOf(2, 2, 4) == 1)
local store = T.NewStore()
T.StoreAdd(store, "a:1", "B", 1, { 1, 2, 3, 4 })
T.StoreAdd(store, "a:1", "B", 2, { 3, 4, 5, 6 })
T.StoreAdd(store, "a:2", "C", 1, { 7, 8 })
T.StoreRemove(store, "a:2")
Check("a stored drawing: points add up (repeats skipped), strokes come and go", store.strokes["a:1"].n == 3
  and table.getn(store.order) == 1 and store.strokes["a:2"] == nil)

---------------------------------------------------------------------------
-- The party game
---------------------------------------------------------------------------
local party = H.Party({ game = "telephone", object = function(ns) return ns.Telephone end })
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
local function Layout(label, cl)
  local problems = L.Check(cl.env, cl.P.panel, { skip = { cl.ns.frame.optionsButton } })
  Check(label .. ": nothing off the screen or overlapping", table.getn(problems) == 0, table.concat(problems, "; "))
end
local function Write(cl, text)
  cl.env.TypeInto(cl.P.ui.box, text)
  PressIn(cl, "Done")
end
-- a stroke of n points on the player's own canvas (the mouse is the drawing kit's, tested there)
local function Draw(cl, k, n)
  local pts = {}
  for i = 1, n do table.insert(pts, 10 + i); table.insert(pts, 20 + i * 2) end
  local style = ns.SketchKit.StyleChar(4, 2)
  cl.P.ui.canvas:AddPoints(cl.name .. ":" .. k, style, 1, pts)
end

party.group = { "Ann", "Bob", "Cid" }
local ann, bob, cid = NewClient("Ann"), NewClient("Bob"), NewClient("Cid")
local all = { ann, bob, cid }
GroupChanged()
PressIn(ann, "Host a game")
Run(0.5)
PressIn(bob, "Refresh")
Run(0.5)
PressIn(bob, "Join")
Run(1)
Check("two players can't start", not FindIn(ann, "Start").enabled)
PressIn(cid, "Refresh")
Run(0.5)
PressIn(cid, "Join")
Run(1)
local AG, room = ann.P.G, ann.P.room
Layout("the host's settings", ann)
ann.env.Fire(ann.P.ui.drawStep.down, "OnClick", "LeftButton")      -- 60 seconds to draw
Run(0.5)
Check("the host's settings reach everyone", bob.P.G.set.draw == 60)
PressIn(ann, "Start")
Run(1)
Check("Start: step 1 of 3, everyone writing", AG.phase == "p" and AG.step == 1 and AG.steps == 3
  and bob.P.G.step == 1 and table.getn(cid.P.G.order) == 3 and InPanel(bob, bob.P.ui.box) and FindIn(cid, "Random") ~= nil)
Layout("writing", bob)

local first = { Ann = "a flying cow", Bob = "goblin banker", Cid = "dancing murloc" }
Write(ann, first.Ann)
Write(bob, first.Bob)
Run(0.5)
Check("handing in: the writer waits, the host sees who's done", ann.P.ui.sent and not InPanel(ann, ann.P.ui.box)
  and ann.P.HS.done.Bob and not ann.P.HS.done.Cid and cid.P.G.done[2])
PressIn(cid, "Random")
Check("Random picks a word", (cid.P.ui.box.text or "") ~= "")
first.Cid = cid.P.ui.box.text
PressIn(cid, "Done")
Run(0.5)
Check("everyone handed in: step 2, drawing", AG.step == 2 and bob.P.G.step == 2 and InPanel(bob, bob.P.ui.canvas.frame)
  and InPanel(bob, bob.P.ui.tools))
local function PlaceOf(cl) for i, n in ipairs(AG.order) do if n == cl.name then return i end end end
local function ChainStarter(cl, step) return AG.order[T.ChainOf(PlaceOf(cl), step, 3)] end
local prompts = 0
for _, cl in ipairs(all) do
  local starter = ChainStarter(cl, 2)
  if starter ~= cl.name and string.find(cl.P.ui.prompt.text, first[starter], 1, true) then prompts = prompts + 1 end
end
Check("each artist is shown the words from the chain before theirs", prompts == 3)
Layout("drawing", bob)

Draw(ann, 1, 30)
Draw(ann, 2, 80)
Draw(bob, 1, 200)
Draw(cid, 1, 12)
Run(1)
local annCtx = ann.P.G.game .. ".2." .. T.ChainOf(PlaceOf(ann), 2, 3)
local bobCtx = ann.P.G.game .. ".2." .. T.ChainOf(PlaceOf(bob), 2, 3)
Check("strokes travel while drawing, straight from the artist", bob.P.G.draws[annCtx] ~= nil
  and table.getn(bob.P.G.draws[annCtx].order) == 2 and cid.P.G.draws[bobCtx].strokes["Bob:1"].n == 200)
PressIn(ann, "Done")
PressIn(bob, "Done")
Run(0.5)
Check("handing in a drawing", ann.P.ui.sent and cid.P.G.got[annCtx] and not InPanel(ann, ann.P.ui.canvas.frame))
Run(65)
Check("the clock hands in Cid's drawing as it is: step 3, writing what a drawing shows", AG.step == 3
  and cid.P.G.got[ann.P.G.game .. ".2." .. T.ChainOf(PlaceOf(cid), 2, 3)])
local shown = 0
for _, cl in ipairs(all) do
  local ctx = cl.P.ui.shown
  if ctx and cl.P.G.draws[ctx] and table.getn(cl.P.ui.view.order) == table.getn(cl.P.G.draws[ctx].order)
    and table.getn(cl.P.ui.view.order) > 0 and InPanel(cl, cl.P.ui.box) then shown = shown + 1 end
end
Check("each player sees the drawing before theirs, and a box to say what it is", shown == 3)
Layout("guessing", cid)
Write(bob, "cow with wings")
Write(cid, "a bank")
Run(31)
Check("the clock hands in a blank guess as ???; then the chains", AG.phase == "v" and bob.P.G.phase == "v"
  and AG.chain == 1 and AG.entry == 1)
local guessCtx = AG.game .. ".3." .. T.ChainOf(PlaceOf(ann), 3, 3)
Check("...a blank guess reaches everyone as ???", bob.P.G.texts[guessCtx] == "???")
Check("showing: the first words of chain 1, for everyone", string.find(cid.P.ui.overlay.text, first[AG.order[1]], 1, true) ~= nil
  and string.find(cid.P.ui.prompt.text, AG.order[1] .. "'s chain", 1, true) ~= nil and FindIn(ann, "Next") ~= nil
  and FindIn(bob, "Next") == nil)
Layout("showing", ann)
PressIn(ann, "Next")
Run(0.5)
local ctx = AG.game .. ".2.1"
Check("Next: the drawing, on every screen", bob.P.G.entry == 2 and table.getn(bob.P.ui.view.order) > 0
  and table.getn(bob.P.ui.view.order) == table.getn(bob.P.G.draws[ctx].order))
Run(13)
Check("...steps move on by themselves too", AG.entry == 3 and string.find(bob.P.ui.prompt.text, "thought it was", 1, true) ~= nil)
PressIn(ann, "Next chain")
Run(0.5)
Check("Next chain", AG.chain == 2 and AG.entry == 1)
for _ = 1, 6 do
  if AG.phase == "v" then ann.env.Fire(ann.P.ui.next, "OnClick", "LeftButton") end
  Run(0.5)
end
Check("after the last chain: game over", AG.phase == "o" and cid.P.G.phase == "o" and bob.ns.db.telephone.stats.games == 1
  and bob.ns.db.telephone.stats.drawings == 1 and bob.ns.db.telephone.stats.written == 2)

-- a latecomer watches; someone leaving mid-step
table.insert(party.group, "Dee")
local dee = NewClient("Dee")
GroupChanged()
PressIn(dee, "Refresh")
Run(0.5)
PressIn(dee, "Join")
Run(1)
PressIn(bob, "Ready")
PressIn(cid, "Ready")
Run(0.5)
PressIn(dee, "Ready")
Run(1)
Check("the next game: four players, four steps", AG.phase == "p" and AG.steps == 4 and table.getn(dee.P.G.order) == 4)
Write(ann, "one")
Write(bob, "two")
Write(dee, "four")
Run(0.5)
PressIn(cid, "Leave game")
Run(0.5)
Check("the last one leaves instead of handing in: on to step 2", AG.step == 2 and table.getn(room.players) == 3)
local deeChain = T.ChainOf(PlaceOf(dee), 2, 4)
Check("...whoever has Cid's chain draws anything", AG.order[deeChain] ~= "Cid"
  or string.find(dee.P.ui.prompt.text, "nothing came through", 1, true) ~= nil)
table.insert(party.group, "Eve")
local eve = NewClient("Eve")
GroupChanged()
PressIn(eve, "Refresh")
Run(0.5)
PressIn(eve, "Join")
Run(2)
Check("joining mid-game: Eve watches", room:Player("Eve") ~= nil and string.find(eve.P.ui.prompt.text, "watching", 1, true) ~= nil
  and not InPanel(eve, eve.P.ui.done))
PressIn(ann, "Close game")
Run(0.5)
Check("closing sends everyone to the lobby", room.mode == "lobby" and bob.P.room.mode == "lobby" and eve.P.room.mode == "lobby")
Check("no addon message ran long", party.stats.longest <= 254, party.stats.longest)
H.Done("TELEPHONE")
