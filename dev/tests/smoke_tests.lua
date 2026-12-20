-- Smoke test: open every game on a fresh client and press its buttons at
-- random for a while (ticking the clock between presses). Fails on any Lua
-- error, a wallet that goes negative or stops being a number, or a game that
-- can't be opened. Seeded, so a failure repeats: SMOKE_SEED and SMOKE_STEPS
-- change the run.
local H = dofile("harness.lua")
local Check = H.Check
local SEED = tonumber(os.getenv("SMOKE_SEED") or "") or 12345
local STEPS = tonumber(os.getenv("SMOKE_STEPS") or "") or 150

-- our own picker, so the addon's math.random stays untouched
local state = SEED
local function Pick(n)
  state = state * 16807
  state = state - math.floor(state / 2147483647) * 2147483647
  return math.floor(state / 2147483647 * n) + 1
end

local _, first = H.Start(nil)
local ids = {}
for _, id in ipairs(first.gameOrder) do table.insert(ids, id) end
Check("there are games to test", table.getn(ids) >= 20, table.getn(ids))

for _, id in ipairs(ids) do
  H.env = nil
  local env, ns = H.Start(nil)
  ns.db.chips = 5000
  local errors, presses = {}, 0
  local function Try(what, fn)
    local ok, err = pcall(fn)
    if not ok and table.getn(errors) < 3 then table.insert(errors, what .. ": " .. tostring(err)) end
    return ok
  end
  Try("open", function() ns:OpenGame(id) end)
  local opened = ns.currentGame == id
  for _ = 1, STEPS do
    if table.getn(errors) > 0 then break end
    if ns.currentGame ~= id then
      if ns:IsBroke() then ns.db.chips = 5000 end
      Try("reopen", function() ns:OpenGame(id) end)
    end
    local buttons = {}
    for _, o in ipairs(env.all) do
      if (o.kind == "Button" or o.kind == "CheckButton") and o.enabled and H.Visible(o)
        and rawget(o, "scripts") and o.scripts.OnClick then
        table.insert(buttons, o)
      end
    end
    if table.getn(buttons) == 0 then break end
    local b = buttons[Pick(table.getn(buttons))]
    local label = tostring(rawget(b, "text") or "?")
    Try("press [" .. label .. "]", function() env.Fire(b, "OnClick", "LeftButton") end)
    presses = presses + 1
    Try("tick after [" .. label .. "]", function() H.Tick(0.5) end)
  end
  Try("tick", function() H.Tick(5) end)
  local chips = ns.db.chips
  Check(id .. ": opens", opened)
  Check(id .. ": " .. presses .. " presses, no Lua error", table.getn(errors) == 0, errors[1])
  Check(id .. ": wallet still sane", type(chips) == "number" and chips == chips and chips >= 0, tostring(chips))
end

H.Done("SMOKE")
