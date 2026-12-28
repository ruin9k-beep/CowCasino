-- Cowtapult: the flight and the damage, practice, the 30 frames a second cap,
-- and party games between isolated clients over a channel that's slow and
-- loses messages (how many go out, shots sent again, reloads, a result the
-- two sides disagree on).
local H = dofile("harness.lua")
local Check = H.Check
local env, ns = H.Start(nil)
local R = ns.CowtapultRules

local function Copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = Copy(v) end
  return out
end

-- The first shot that takes health off the other side, looking from `pos`.
local function Aim(R, pos, direct)
  local side = pos.turn
  local foe = R.Other(side)
  for angle = 40, 80, 5 do
    for power = 40, 100 do
      local f = R.Fly(pos, { x = pos.x[side], angle = angle, power = power })
      if (direct and f.hit == foe) or (not direct and f.dmg[foe] > 0) then return { x = pos.x[side], angle = angle, power = power } end
    end
  end
end

-- A shot that harms nobody, after rolling `roll`.
local function Miss(R, pos, roll)
  local x = pos.x[pos.turn] + (roll or 0)
  for power = 20, 100 do
    local f = R.Fly(pos, { x = x, angle = 70, power = power })
    if f.dmg.a + f.dmg.b == 0 then return { x = x, angle = 70, power = power } end
  end
end

---------------------------------------------------------------------------
-- Rules
---------------------------------------------------------------------------
do
  local whole, reachable, longest, winds = true, 0, 0, {}
  for seed = 1, 60 do
    local pos = R.New(seed * 7919)
    for n = 0, 1 do
      pos.n, pos.turn = n, n == 0 and "a" or "b"
      local shot = Aim(R, pos, true)
      if shot then
        reachable = reachable + 1
        longest = math.max(longest, R.Fly(pos, shot).steps)
      end
    end
    winds[R.Wind(pos)] = true
    for c = 1, R.COLS do if pos.h[c] ~= math.floor(pos.h[c]) or pos.h[c] < 10 or pos.h[c] > 150 then whole = false end end
  end
  local kinds = 0
  for _ in pairs(winds) do kinds = kinds + 1 end
  Check("60 fields: whole-number ground", whole)
  Check("...a direct hit can be made from either side on every one", reachable == 120, reachable)
  Check("...with flights under 7 seconds, and all sorts of wind", longest < 7 * R.STEPS and kinds > 8, longest .. " steps, " .. kinds .. " winds")
  local changes, was = 0, nil
  local field = R.New(4242)
  for n = 0, 39 do
    field.n = n
    local w = R.Wind(field)
    if was and math.abs(w - was) > 1 then changes = changes + 1 end
    if n == 1 then Check("both sides shoot through the same wind", w == was) end
    was = w
  end
  Check("the wind really changes from round to round", changes > 12 and changes < 20, changes .. " of 19")
  local pos = R.New("123456")
  local shot = Aim(R, pos, true)
  local after, f, same = R.Fire(pos, shot)
  Check("a direct hit takes 40 and passes the turn", after.hp.b == 60 and after.hp.a == 100 and after.turn == "b" and same)
  local back = R.Decode(R.Encode(shot))
  local again, _, agreed = R.Fire(R.New("123456"), back)
  Check("the other side works out the same from the message", agreed and again.hp.b == 60)
  back.b = 100
  local forced, _, agreed2 = R.Fire(R.New("123456"), back)
  Check("a different result is noticed, and the shooter's stands", agreed2 == false and forced.hp.b == 100)
  back.b = 10
  Check("...but not one no shot could do", R.Fire(R.New("123456"), back) == nil)
  Check("shots out of range are refused", R.Fire(pos, { x = pos.x.a + 21, angle = 45, power = 50 }) == nil
    and R.Fire(pos, { x = pos.x.a, angle = 90, power = 50 }) == nil and R.Fire(pos, { x = pos.x.a, angle = 45, power = 101 }) == nil)
  Check("garbage isn't a shot", R.Decode("1,2,x,4,5,6") == nil and R.Decode("1,2,3") == nil and R.Decode(nil) == nil
    and R.Decode("1.5,45,50,1,1,1") == nil)
  local part = R.Fly(pos, shot, R.GUIDE)
  local dx, dy = part.px[part.steps] - part.px[1], part.py[part.steps] - part.py[1]
  Check("the guide is only the first metres", math.sqrt(dx * dx + dy * dy) < R.GUIDE + 7 and part.steps < f.steps / 3)
end

---------------------------------------------------------------------------
-- Practice, and the frame cap
---------------------------------------------------------------------------
ns:OpenGame("cowtapult")
local G = ns.games.cowtapult
local chips = ns.db.chips
H.Press("Practice")
local g = G.S.game
Check("Practice starts, free", g and g.kind == "practice" and ns.db.chips == chips)
local guides = 0
for _, t in ipairs(G.ui.guide) do if t.shown then guides = guides + 1 end end
Check("aiming shows six dots of the flight", guides == 6, guides)
local angle = g.aim.a.angle
H.Press("+5"); Check("the angle buttons turn it", g.aim.a.angle == angle + 5)
H.Press(">>"); H.Press(">>"); Check("it rolls 20 at most", g.aim.a.x - g.pos.x.a == R.MOVE)
for _ = 1, 8 do
  if not G.S.game then break end
  local shot = Aim(R, g.pos, true)
  local a = g.aim[g.pos.turn]
  if g.pos.turn == "b" then shot = Miss(R, g.pos) end
  a.x, a.angle, a.power = shot.x, shot.angle, shot.power
  H.Press("Fire")
  Check("the cow flies (nobody's health has changed yet)", g.anim ~= nil and not H.Find("Fire").enabled and g.view.hp.b == g.pos.hp.b + (g.anim.dmg.b))
  H.Tick(8)
end
Check("three direct hits win it", G.S.game == nil and G.S.over.ct.pos.hp.b == 0 and G.ui.status.text == "Left wins.", G.ui.status.text)
Check("practice isn't in the stats", G.db.stats.games == 0)
H.Press("Practice again"); H.Press("End practice")
Check("practice can be ended", G.S.game == nil)

local clock
for _, o in ipairs(env.all) do if not o.parent and o.file == "Core.lua" and o.scripts.OnUpdate then clock = o end end
local real, frames = G.Frame, 0
G.Frame = function(self) frames = frames + 1 return real(self) end
for _, fps in ipairs({ 200, 144, 100, 60, 45, 30, 20 }) do
  frames = 0
  for _ = 1, fps * 10 do env.CLOCK = env.CLOCK + 1 / fps; env.Fire(clock, "OnUpdate", 1 / fps) end
  local rate = frames / 10
  Check("at " .. fps .. " fps the field is redrawn " .. (fps < 30 and "every frame" or "30 times a second"),
    rate <= 30.2 and rate >= math.min(fps, 30) - 0.5, rate)
end
G.Frame = nil

---------------------------------------------------------------------------
-- Party games
---------------------------------------------------------------------------
-- A channel with a delay (seconds) and losing some messages: lose(m) -> true.
local function Net(opts)
  local party = H.Party({ game = "cowtapult", object = function(ns) return ns.games.cowtapult end })
  local deliver, late, sent = party.Deliver, {}, {}
  party.sent = sent
  party.delay, party.lose = opts.delay or 0, opts.lose
  party.Deliver = function()
    while party.wire[1] do
      local m = table.remove(party.wire, 1)
      table.insert(sent, { at = party.clock, from = m.from, text = m.text })
      if not (party.lose and party.lose(m)) then m.due = party.clock + party.delay; table.insert(late, m) end
    end
    local wait = {}
    for _, m in ipairs(late) do table.insert(m.due <= party.clock and party.wire or wait, m) end
    late = wait
    deliver()
  end
  party.group = { "Ann", "Bob" }
  local c = { Ann = party.NewClient("Ann"), Bob = party.NewClient("Bob") }
  party.GroupChanged()
  function party.Press(name, text)
    local who = c[name]
    for _, o in ipairs(who.env.all) do
      local p, inside = o, false
      while p and p.shown do if p == who.P.panel then inside = true break end p = p.parent end
      if inside and o.kind == "Button" and o.text == text then
        assert(o.enabled, name .. ": disabled " .. text)
        who.env.Fire(o, "OnClick", "LeftButton")
        return
      end
    end
    error(name .. ": no button " .. text)
  end
  function party.Begin()
    party.Press("Ann", "Challenge the group"); party.Run(1 + 2 * party.delay)
    party.Press("Bob", "Accept"); party.Run(1.5 + 2 * party.delay)
    return c.Ann.P.S.game, c.Bob.P.S.game
  end
  function party.Shoot(name, shot)
    local P = c[name].P
    local a = P.S.game.aim[P.S.game.me]
    a.x, a.angle, a.power = shot.x, shot.angle, shot.power
    party.Press(name, "Fire")
  end
  function party.Reload(name)
    local saved = Copy(c[name].env.CowCasinoDB)
    for i, x in ipairs(party.clients) do if x == c[name] then table.remove(party.clients, i) break end end
    return function() c[name] = party.NewClient(name, saved); party.GroupChanged() end
  end
  -- the most one player sent in any one second, and altogether
  function party.Busiest(from)
    local top = 0
    for i = from or 1, table.getn(sent) do
      local n = 0
      for k = i, table.getn(sent) do
        if sent[k].from == sent[i].from and sent[k].at - sent[i].at < 1 then n = n + 1 end
      end
      top = math.max(top, n)
    end
    return top
  end
  return party, c
end

-- the same position on both sides?
local function Same(a, b)
  return a and b and a.pos.n == b.pos.n and a.pos.turn == b.pos.turn and a.pos.hp.a == b.pos.hp.a and a.pos.hp.b == b.pos.hp.b
    and a.pos.x.a == b.pos.x.a and a.pos.x.b == b.pos.x.b
end

-- a whole game on a good connection
do
  local party, c = Net({ delay = 0.1 })
  local a, b = party.Begin()
  local ground = a and b and true
  for i = 1, R.COLS do if ground and a.pos.h[i] ~= b.pos.h[i] then ground = false end end
  Check("a challenge taken: both on the same ground, opposite sides", ground and a.me == "a" and b.me == "b")
  local from, start = table.getn(party.sent) + 1, party.clock
  for _ = 1, 10 do party.Press("Ann", "+1"); party.Run(0.3) end
  Check("the other side sees the barrel turn", b.theirAim and math.abs(b.theirAim.angle - a.aim.a.angle) <= 5, b.theirAim and b.theirAim.angle)
  local powers = false
  for i = from, table.getn(party.sent) do
    for _, part in ipairs(ns.Net.Split(party.sent[i].text, "~")) do
      if string.find(part, "^CT;W") and table.getn(ns.Net.Split(part, ";")) ~= 6 then powers = true end
    end
  end
  Check("...but is never told the power", not powers)
  local turns = 0
  while c.Ann.P.S.game and turns < 20 do
    turns = turns + 1
    local who = a.pos.turn == "a" and "Ann" or "Bob"
    local shot = who == "Ann" and Aim(R, a.pos, true) or Miss(R, a.pos)
    party.Shoot(who, shot)
    party.Run(0.7)
    Check("shot " .. turns .. ": in the air on both sides", a.anim ~= nil and b.anim ~= nil and Same(a, b))
    party.Run(8)
  end
  local secs, sent = party.clock - start, table.getn(party.sent) - from + 1
  Check("Ann wins, on both sides", c.Ann.P.db.stats.wins == 1 and c.Bob.P.db.stats.losses == 1 and c.Bob.P.S.game == nil)
  Check("nothing was sent twice and nobody disagreed", a.resent + b.resent + a.mismatched + b.mismatched == 0)
  Check("a player never sends more than 3 messages in a second", party.Busiest() <= 3, party.Busiest())
  Check("...and under 1 a second over the game", sent / secs / 2 < 1, string.format("%.0f messages in %.0f s, both players", sent, secs))
  Check("the answer to a shot is timed", a.reply and a.reply > 0.2 and a.reply < 1.5, a.reply)
  party.Press("Ann", "Rematch"); party.Run(1); party.Press("Bob", "Accept rematch"); party.Run(1.5)
  a, b = c.Ann.P.S.game, c.Bob.P.S.game
  Check("a rematch: new ground, sides swapped", a and b and a.me == "b" and b.me == "a" and a.pos.n == 0)
  party.Press("Bob", "Resign"); party.Run(3.2); party.Press("Bob", "Confirm"); party.Run(1)
  Check("resigning reaches the other side", c.Ann.P.S.game == nil and c.Ann.P.db.stats.wins == 2)
end

-- a bad one: a second's delay, and a third of everything lost
for run = 1, 4 do
  local state = run * 977
  local party, c = Net({ delay = 1 })
  local a, b = party.Begin()
  local from = table.getn(party.sent) + 1
  party.lose = function() state = math.fmod and math.fmod(state * 171 + 11213, 53125) or math.mod(state * 171 + 11213, 53125) return state < 53125 / 3 end
  local good, guard = true, 0
  while c.Ann.P.S.game and guard < 60 do
    guard = guard + 1
    local g = c.Ann.P.S.game
    local who = g.pos.turn == "a" and "Ann" or "Bob"
    local mine = c[who].P.S.game
    if mine and c[who].P:CanAim(mine) and mine.pos.n == g.pos.n then
      party.Shoot(who, who == "Ann" and Aim(R, g.pos, true) or Miss(R, g.pos))
    end
    party.Run(8)
  end
  party.Run(60)
  Check("run " .. run .. ", 1 s delay and a third lost: the game still ends the same on both sides",
    c.Ann.P.S.game == nil and c.Bob.P.S.game == nil and c.Ann.P.db.stats.wins == 1 and c.Bob.P.db.stats.losses == 1
    and a.mismatched + b.mismatched == 0, "sent again " .. a.resent + b.resent)
  Check("...still 3 messages a second at most", party.Busiest(from) <= 3, party.Busiest(from))
end

-- a shot whose answer is lost goes again, and only counts once
do
  local party, c = Net({})
  local a, b = party.Begin()
  party.lose = function(m) return m.from == "Bob" end
  party.Shoot("Ann", Aim(R, a.pos, true)); party.Run(8)
  Check("no answer: the shot goes again", a.resent >= 1 and a.unacked ~= nil, a.resent)
  Check("...and only counts once", b.pos.n == 1 and b.pos.hp.b == 60)
  party.lose = nil; party.Run(12)
  Check("...until it's answered", a.unacked == nil and Same(a, b))

  -- the shot that's fired while the other side reloads
  local back = party.Reload("Ann")
  party.Shoot("Bob", Miss(R, b.pos, -8)); party.Run(2)
  back(); party.Run(3)
  a = c.Ann.P.S.game
  Check("a shot fired while you reload is there when you're back", Same(a, b) and a.pos.n == 2 and a.pos.x.b == b.pos.x.b)
  party.Run(6)
  -- reload with your own cow in the air
  party.Shoot("Ann", Aim(R, a.pos, true))
  back = party.Reload("Ann"); party.Run(1); back(); party.Run(3)
  a = c.Ann.P.S.game
  Check("a reload just after firing doesn't lose the shot", Same(a, b) and a.pos.n == 3 and b.pos.hp.b == 20)
  party.Run(6)
  party.Shoot("Bob", Miss(R, b.pos)); party.Run(9)
  -- the deciding shot, with the loser gone
  back = party.Reload("Bob")
  party.Shoot("Ann", Aim(R, a.pos, true)); party.Run(9)
  Check("(Ann has won)", c.Ann.P.S.game == nil and c.Ann.P.db.stats.wins == 1)
  back(); party.Run(12)
  Check("the deciding shot reaches a player who was reloading", c.Bob.P.S.game == nil and c.Bob.P.db.stats.losses == 1)
end

-- the deciding cow beats a resignation made while it's in the air
do
  local party, c = Net({})
  local a, b = party.Begin()
  a.pos.hp.b, b.pos.hp.b = 20, 20
  party.Shoot("Ann", Aim(R, a.pos, true)); party.Run(0.6)
  Check("(in the air)", a.anim ~= nil and b.anim ~= nil)
  c.Ann.P:Resign(); party.Run(8)
  Check("resigning with the deciding cow in the air: it still wins", c.Ann.P.db.stats.wins == 1 and c.Bob.P.db.stats.losses == 1
    and c.Bob.P.db.stats.wins == 0)
end

-- clients that disagree, and one that plays out of turn
do
  local party, c = Net({})
  local a, b = party.Begin()
  local fly = c.Bob.ns.CowtapultRules.Fly
  c.Bob.ns.CowtapultRules.Fly = function(pos, shot, upto)
    local f = fly(pos, shot, upto)
    if not upto then f.dmg.b = 0 end
    return f
  end
  party.Shoot("Ann", Aim(R, a.pos, true)); party.Run(1)
  Check("a client that works out another result notices, and follows the shooter", b.mismatched == 1 and b.pos.hp.b == 60 and Same(a, b))
  c.Bob.ns.CowtapultRules.Fly = fly
  party.Run(8)
  local before = b.pos.n
  c.Ann.ns.Net:Send("CT;M;" .. a.id .. ";2;" .. "60,45,60,100,100,20"); party.Run(1)
  Check("a shot out of turn is ignored", b.pos.n == before and b.pos.hp.b == 60)
end

-- the host's rule for hidden flights reaches the other side
do
  local party, c = Net({})
  c.Ann.P.db.blind = "1"
  party.Press("Ann", "Challenge the group"); party.Run(1)
  local row = c.Bob.P.ui.intro.rows[1].text.text
  Check("the challenge says the flight is hidden", string.find(row, "flight hidden", 1, true) ~= nil, row)
  party.Press("Bob", "Accept"); party.Run(1.5)
  local a, b = c.Ann.P.S.game, c.Bob.P.S.game
  Check("hidden flights on both sides, whatever Bob had picked", a.blind and b.blind and c.Bob.P.db.blind == "0")
  party.Shoot("Ann", Aim(R, a.pos, true)); party.Run(0.1)
  Check("the cow shows as it leaves...", c.Ann.P.ui.cow.shown)
  party.Run(1.2)
  Check("...then it's out of sight on both sides", a.anim and b.anim and not c.Ann.P.ui.cow.shown and not c.Bob.P.ui.cow.shown)
  party.Run(8)
  Check("...and where it landed is marked", c.Ann.P.ui.mark.shown and c.Bob.P.ui.mark.shown)
  local back = party.Reload("Bob"); back(); party.Run(1)
  Check("still hidden after a reload", c.Bob.P.S.game and c.Bob.P.S.game.blind)
end

-- in a raid, with others listening
do
  local party, c = Net({})
  party.group = { "Ann", "Bob", "Cid", "Dee", "Eve", "Fay" }
  local cid = party.NewClient("Cid"); party.GroupChanged()
  local a, b = party.Begin()
  party.Shoot("Ann", Aim(R, a.pos, true)); party.Run(9)
  Check("it plays over a raid too, and the rest aren't drawn in", Same(a, b) and a.pos.n == 1 and cid.P.S.game == nil)
end

H.Done("COWTAPULT")
