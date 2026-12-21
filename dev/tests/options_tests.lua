-- CowCasino options: window size, the Party tab, and the game list's grid.
local ADDON = arg[1]
local H = dofile("harness.lua")
local Check, Start, Visible, Find = H.Check, H.Start, H.Visible, H.Find
local env, ns = Start(nil)
local function All(text) local t = {} for _, o in ipairs(env.all) do if o.kind == "Button" and o.text == text and Visible(o) then table.insert(t, o) end end return t end
local function Press(b) assert(b, "missing button"); assert(b.enabled, "disabled " .. tostring(b.text)); env.Fire(b, "OnClick", "LeftButton") end
-- menu position of each game, top to bottom
local function MenuOrder(e, n)
  local rows = {}
  -- page by page, top to bottom
  -- page by page, then row by row, then left to right
  for id, row in pairs(n.menuRows) do table.insert(rows, { id = id, key = row.menuPage * 100000 - row.anchor[5] * 100 + row.anchor[4] }) end
  table.sort(rows, function(a, b) return a.key < b.key end)
  local out = {}
  for _, r in ipairs(rows) do table.insert(out, r.id) end
  return table.concat(out, ",")
end
local default = table.concat(ns.gameOrder, ",")
Check("the menu shows the games in the order they're registered", MenuOrder(env, ns) == default, MenuOrder(env, ns))
Press(Find("Options"))
Check("Options opens the CowCasino options, with no game order list", ns.optionsPage:IsShown() and Find("Default order") == nil
  and Find("Up") == nil and ns.optionsPage.mpFirst == nil)
Press(Find("Party"))
Check("Party: the table chat settings and the group-table pop-ups", Visible(ns.optionsPage.lobbyPopups)
  and ns.optionsPage.lobbyPopups.checked)
ns.optionsPage.lobbyPopups.checked = nil   -- (a real click unticks the box before OnClick)
env.Fire(ns.optionsPage.lobbyPopups, "OnClick", "LeftButton")
Check("...unticking the pop-ups quiets them", ns.db.lobbyQuiet == true)
ns.optionsPage.lobbyPopups.checked = true
env.Fire(ns.optionsPage.lobbyPopups, "OnClick", "LeftButton")
Check("...and ticking brings them back", ns.db.lobbyQuiet == nil)

-- Window size
Press(Find("Display"))
local slider
for _, f in ipairs(env.all) do if f.kind == "Slider" then slider = f end end
Check("the size slider starts at 100%", slider and slider.value == 1)
local frame = env.CowCasinoFrame

-- A real drag: every frame the game turns the mouse position into a value
-- using the slider's size and place on screen right now, which depend on the
-- window's current size. (Slider: 114 from the window's left edge, 130 wide;
-- 75% to 250%.)
local WINDOW_LEFT = 300
local MINS, MAXS = 0.75, 2.5
Check("the size goes from 75% to 250%", ns.MIN_SCALE == MINS and ns.MAX_SCALE == MAXS)
local function SliderAt(s) return WINDOW_LEFT + 114 * s, 130 * s end
local function Drag(toX, frames)
  local scales = {}
  for _ = 1, frames do
    local left, width = SliderAt(frame:GetScale())
    local f = math.max(0, math.min(1, (toX - left) / width))
    slider:SetValue(MINS + f * (MAXS - MINS))
    table.insert(scales, frame:GetScale())
  end
  return scales
end
local function Release() env.Fire(slider, "OnMouseUp", "LeftButton") end
local during = Drag(WINDOW_LEFT, 20)               -- all the way left
local steady = true
for _, sc in ipairs(during) do if sc ~= 1 then steady = false end end
Check("dragging doesn't resize the window under the mouse", steady)
Release()
Check("letting go applies it: 75%", frame:GetScale() == 0.75, frame:GetScale())
-- the slider is now shorter; drag it all the way right
local l, w = SliderAt(0.75)
Drag(l + w + 5, 20)
Release()
Check("...and it can be dragged back up: 250%", frame:GetScale() == 2.5, frame:GetScale())
l, w = SliderAt(2.5)
Drag(l + w * (1 - MINS) / (MAXS - MINS), 20)        -- where 100% is, at 250%
Release()
Check("...and down to 100%", frame:GetScale() == 1, frame:GetScale())
-- not applied until release; closing the screen applies a pending size too
slider:SetValue(0.75)
Check("a size isn't applied until the mouse is let go", frame:GetScale() == 1)
ns.optionsPage:Hide()
Check("closing the options applies a size not yet applied", frame:GetScale() == 0.75)
ns.optionsPage:Show()
slider:SetValue(1)
Release()
slider:SetValue(0.75)
Release()
Check("slider shrinks the whole window", frame:GetScale() == 0.75 and ns.db.scale == 0.75)
local a = frame.anchor
Check("...keeping its top-left corner in place", a[1] == "TOPLEFT" and math.abs(a[4] - 412.5 / 0.75) < 0.01 and math.abs(a[5] - 655 / 0.75) < 0.01,
  a[4] .. "," .. a[5])
local pct = false
for _, f in ipairs(env.all) do if f.kind == "FontString" and Visible(f) and f.text == "75%" then pct = true end end
Check("shows the size as a percentage", pct)
slider:SetValue(1.4); Release()
Check("slider grows it too", frame:GetScale() == 1.4)
slider:SetValue(5); Release()
Check("size stays within 75%-250%", frame:GetScale() == 2.5)
slider:SetValue(0.1); Release()
Check("...at both ends", frame:GetScale() == 0.75)
slider:SetValue(0.8); Release()
local env5, ns5 = Start(ns.db)
Check("size is kept after a restart", env5.CowCasinoFrame:GetScale() == 0.8)
Press(Find("100%"))
Check("100% button resets the size", frame:GetScale() == 1 and slider.value == 1)
slider:SetValue(0.6); Release()
env.SlashCmdList.COWCASINO("reset")
Check("/casino reset: normal size, centered", frame:GetScale() == 1 and frame.anchor[1] == "CENTER")
Press(Find("Done"))
Check("Done closes the options", not ns.optionsPage:IsShown())
Press(Find("Options"))
ns:OpenGame("blackjack")
Check("opening a game closes the options", not ns.optionsPage:IsShown())

-- the game list: a grid of tiles, 5 x 4 a page, blue borders for multiplayer
do
  local menu = env.CowCasinoFrame.menu
  ns:ShowMenu()
  ns:LayoutMenu()
  local shown, xs, ys, fits = 0, {}, {}, true
  for _, tile in pairs(ns.menuRows) do
    if tile:IsShown() then
      shown = shown + 1
      xs[tile.anchor[4]] = true
      ys[tile.anchor[5]] = true
      if tile.anchor[4] + 66 > 352 or -tile.anchor[5] + 62 > 318 - 28 - 24 then fits = false end
    end
  end
  local cols, rows = 0, 0
  for _ in pairs(xs) do cols = cols + 1 end
  for _ in pairs(ys) do rows = rows + 1 end
  local n = table.getn(ns.gameOrder)
  Check("the games are a grid: 5 across, up to 4 down", cols == math.min(5, n) and rows == math.min(4, math.ceil(n / 5))
    and shown == math.min(20, n), cols .. "x" .. rows)
  Check("...that fits the window, with room for the description and page buttons", fits)
  Check("one page for 20 games, page buttons beyond", (n <= 20) == (not menu.pager:IsShown()))
  local bj, mines = ns.menuRows.blackjack, ns.menuRows.mines
  Check("multiplayer games have a blue border, single player gold", bj.multiplayer and not mines.multiplayer
    and bj.border[3] == 1 and mines.border[3] < 0.5)
  Check("Sketch & Guess, Hangman and Mafia count as multiplayer", ns.menuRows.sketch.multiplayer
    and ns.menuRows.hangman.multiplayer and ns.menuRows.mafia.multiplayer)
  Check("under the grid, a hover hint and no border color key", string.find(menu.desc.text, "Hover", 1, true) ~= nil
    and not string.find(menu.desc.text, "multiplayer", 1, true))
  local tipLines = {}
  local tip = env.GameTooltip
  tip.AddLine = function(_, text) table.insert(tipLines, tostring(text)) end
  env.Fire(mines, "OnEnter")
  Check("hovering a game: its description under the grid", string.find(menu.desc.text, "dodge the mines", 1, true) ~= nil)
  Check("...and a tooltip with its state, not the description again", env.GameTooltip:IsShown()
    and tipLines[1] ~= nil and not string.find(table.concat(tipLines, "\n"), "dodge the mines", 1, true), table.concat(tipLines, " / "))
  env.Fire(mines, "OnLeave")
  Check("leaving it puts the hint back", string.find(menu.desc.text, "Hover", 1, true) ~= nil and not env.GameTooltip:IsShown())
  env.Fire(bj, "OnEnter")
  Check("a multiplayer game's line is just its description (no Supports note)",
    string.find(menu.desc.text, "Beat the dealer", 1, true) ~= nil and not string.find(menu.desc.text, "Supports", 1, true))
  env.Fire(bj, "OnLeave")

  ns:OpenGame("blackjack")
end
-- the window style: Modern by default, Tauren in Options > Display
do
  local f = env.CowCasinoFrame
  Check("the window is Modern by default (the Tauren art hidden)", f.modern:IsShown() and not f.skin:IsShown()
    and not f.totemL:IsShown() and not f.hornR:IsShown())
  ns:ShowMenu()
  Press(Find("Options"))
  Press(Find("Display"))
  local st = ns.optionsPage.styleStep
  Check("Options > Display: Window style, Modern", st ~= nil and Visible(st) and string.find(st.text.text, "Modern", 1, true) ~= nil)
  env.Fire(st.up, "OnClick", "LeftButton")
  Check("...Horde: its own art, nothing else", ns.db.frameStyle == "horde" and f.styleArt.horde:IsShown()
    and not f.modern:IsShown() and not f.styleArt.alliance:IsShown() and not f.skin:IsShown())
  Check("...with the Horde emblem at both ends of the title band", f.emblems.horde[1]:IsShown() and f.emblems.horde[2]:IsShown()
    and not f.emblems.alliance[1]:IsShown() and string.find(f.emblems.horde[1].tex, "UI-PVP-Horde", 1, true) ~= nil)
  env.Fire(st.up, "OnClick", "LeftButton")
  Check("...Alliance, with its emblem", ns.db.frameStyle == "alliance" and f.styleArt.alliance:IsShown() and not f.styleArt.horde:IsShown()
    and f.emblems.alliance[2]:IsShown() and not f.emblems.horde[2]:IsShown())
  env.Fire(st.up, "OnClick", "LeftButton")
  Check("...switching to Tauren brings back the totems and horns", ns.db.frameStyle == "tauren" and f.skin:IsShown()
    and f.totemL:IsShown() and f.hornL:IsShown() and not f.modern:IsShown() and not f.styleArt.alliance:IsShown())
  for _ = 1, 3 do env.Fire(st.down, "OnClick", "LeftButton") end
  Check("...and back to Modern", ns.db.frameStyle == "modern" and f.modern:IsShown() and not f.skin:IsShown()
    and not f.emblems.horde[1]:IsShown() and not f.emblems.alliance[1]:IsShown())
  Check("every style's art is in the addon (512 x 512, 32-bit)", (function()
    for _, file in pairs(ns.FRAME_STYLE_ART) do
      local h = io.open(ADDON .. "/Art/" .. file .. ".tga", "rb")
      local hdr = h and h:read(18)
      if h then h:close() end
      if not hdr or string.byte(hdr, 13) + string.byte(hdr, 14) * 256 ~= 512 or string.byte(hdr, 17) ~= 32 then return false end
    end
    return true
  end)())
  Press(Find("Options"))
end
-- every game on the menu has its own painted icon, a 64x64 32-bit TGA in the addon
do
  local bad, seen = {}, {}
  for _, id in ipairs(ns.gameOrder) do
    local icon = ns.games[id].icon or ""
    local rel = string.gsub(string.gsub(icon, "^Interface\\AddOns\\CowCasino\\", ""), "\\", "/")
    local f = (rel ~= icon) and io.open(ADDON .. "/" .. rel .. ".tga", "rb")
    local hdr = f and f:read(18)
    if f then f:close() end
    if not hdr or string.byte(hdr, 3) ~= 2 or string.byte(hdr, 13) ~= 64 or string.byte(hdr, 15) ~= 64 or string.byte(hdr, 17) ~= 32 then
      table.insert(bad, id .. " " .. icon)
    end
    if seen[icon] then table.insert(bad, id .. " shares " .. seen[icon] .. "'s icon") end
    seen[icon] = id
  end
  Check("every game has its own painted icon (64x64, 32-bit TGA)", table.getn(bad) == 0, table.concat(bad, "; "))
end
-- multiplayer games say so with game.multiplayer (the menu turns it into a
-- blue border), not in their description; every description fits the line
-- under the grid
do
  local bad = {}
  for _, id in ipairs(ns.gameOrder) do
    local d = ns.games[id].description or ""
    if string.find(d, "\n", 1, true) or string.find(d, "|c", 1, true) then table.insert(bad, id .. " description has a second line or color") end
    if string.len(d) > 90 then table.insert(bad, id .. " description too long") end
  end
  local g = ns.games
  Check("Blackjack, Hold'em, Craps and Hangman are multiplayer; Slots and Hi-Lo aren't", g.blackjack.multiplayer and g.holdem.multiplayer
    and g.craps.multiplayer and g.hangman.multiplayer and not g.slots.multiplayer and not g.hilo.multiplayer and table.getn(bad) == 0,
    table.concat(bad, "; "))
end
-- Tabs: each page splits into Settings / Rules / Sounds, only the ones it has
do
  local function Tabs(id)
    ns:OpenGame(id)
    local o = ns.games[id].options
    o:Show()
    local names = {}
    if o.tabs and o.tabs.bar.shown then for _, b in ipairs(o.tabs.buttons) do table.insert(names, b.text) end end
    return o, table.concat(names, ",")
  end
  local o, names = Tabs("keno")
  Check("Keno's options: Settings, Rules and Sounds tabs", names == "Settings,Rules,Sounds", names)
  Check("...Settings first, the rules out of sight", Visible(o.settings) and not Visible(o.rules) and Find("Defaults") == nil)
  Press(Find("Rules"))
  Check("Rules shows the rules and hides the settings", Visible(o.rules) and not Visible(o.settings))
  Press(Find("Sounds"))
  Check("Sounds shows the sound choices", Find("Defaults") ~= nil and not Visible(o.rules))
  Check("Reset stats and Done are on every tab", Find("Reset stats") ~= nil and Find("Done") ~= nil)
  Press(Find("Done"))
  o:Show()
  Check("the page reopens on the tab you left it on", Find("Defaults") ~= nil)
  o:Hide()
  local _, mines = Tabs("mines")
  Check("Mines (no rules, no sounds) draws no tabs", mines == "", mines)
  local _, hilo = Tabs("hilo")
  Check("Hi-Lo: Rules and Sounds", hilo == "Rules,Sounds", hilo)
  local _, roulette = Tabs("roulette")
  Check("Roulette's plain page has no tabs", roulette == "", roulette)
  ns:ShowMenu()
  ns.optionsPage:Show()
  local t = {}
  for _, b in ipairs(ns.optionsPage.tabs.buttons) do table.insert(t, b.text) end
  Check("CowCasino options: Display, Party and Chips tabs", table.concat(t, ",") == "Display,Party,Chips", table.concat(t, ","))
  Press(Find("Chips"))
  Check("Chips has Start over, and the pop-ups box is out of sight", Find("Start over") ~= nil and not Visible(ns.optionsPage.lobbyPopups))
  ns.optionsPage:Hide()
end
H.Done("OPTIONS")
