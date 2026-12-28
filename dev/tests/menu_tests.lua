-- The game menu: the filter tabs (All, Favorites, Multiplayer, Party,
-- Cards, Board, Luck) and favorites (right-click a tile).
local H = dofile("harness.lua")
local Check = H.Check
local env, ns = H.Start(nil)
env.CowCasinoFrame:Show()
ns:ShowMenu()
local menu = ns.frame.menu

local function ShownTiles()
  local out = {}
  for id, tile in pairs(ns.menuRows) do if tile.shown then table.insert(out, id) end end
  table.sort(out)
  return out
end
local function Count() return table.getn(ShownTiles()) end
local function Filter(key) env.Fire(menu.filters[key], "OnClick", "LeftButton") end
Check("the filter tabs are there, All picked", menu.filters.all and menu.filters.fav and menu.filters.party
  and not menu.filters.recent and menu.filters.mp and menu.filters.cards and menu.filters.board and menu.filters.luck and menu.filters.all.mark.shown
  and not menu.filters.cards.mark.shown)
do
  local n, per = table.getn(ns.gameOrder), menu.perPage
  Check("All shows every game, a page at a time", Count() == math.min(n, per), Count())
  if n > per then
    ns:MenuPage(1)
    Check("...the rest on page 2", Count() == n - per, Count())
    ns:MenuPage(-1)
  end
end
Filter("cards")
Check("Cards: the card games only", Count() == 6 and ns.menuRows.blackjack.shown and ns.menuRows.holdem.shown
  and not ns.menuRows.chess.shown and ns.db.menuFilter == "cards" and menu.filters.cards.mark.shown, Count())
Filter("board")
Check("Board: Checkers, Chess, Battleship", Count() == 3 and ns.menuRows.chess.shown and ns.menuRows.battleship.shown)
Filter("luck")
Check("Luck: the games of chance", ns.menuRows.slots.shown and ns.menuRows.roulette.shown and ns.menuRows.deathroll.shown
  and not ns.menuRows.blackjack.shown)
Filter("party")
Check("Party: Hangman, Mafia, Sketch & Guess, Odd Cow Out, Categories, Sketch Telephone, Cowtapult", Count() == 7
  and ns.menuRows.hangman.shown and ns.menuRows.mafia.shown and ns.menuRows.sketch.shown and ns.menuRows.oddcow.shown
  and ns.menuRows.categories.shown and ns.menuRows.telephone.shown and ns.menuRows.cowtapult.shown, Count())
-- every game is under one of the kinds (none only under All)
do
  local kinds, missing = { cards = true, board = true, luck = true, party = true }, {}
  for _, id in ipairs(ns.gameOrder) do
    if not kinds[ns:GameCategory(ns.games[id]) or ""] then table.insert(missing, id) end
  end
  Check("every game is under Cards, Board, Luck or Party", table.getn(missing) == 0, table.concat(missing, ","))
end
Filter("mp")
Check("Multiplayer: every game you can play with your group", Count() == 15 and ns.menuRows.sketch.shown
  and ns.menuRows.blackjack.shown and not ns.menuRows.keno.shown, Count())
Filter("fav")
Check("Favorites starts empty, with a word on how to add one", Count() == 0
  and string.find(menu.empty.text or "", "Right-click", 1, true) ~= nil)

-- right-click a tile to add it to (or take it out of) Favorites
Filter("all")
env.Fire(ns.menuRows.keno, "OnClick", "RightButton")
Check("right-click adds a game to Favorites (and doesn't open it)", ns:IsFavorite("keno") and ns.currentGame == nil
  and ns.menuRows.keno.fav.shown and not ns.menuRows.chess.fav.shown)
Check("...under All, favorites come first", ns:MenuList()[1] == "keno")
Filter("fav")
Check("...and Favorites shows it", Count() == 1 and ns.menuRows.keno.shown and (menu.empty.text or "") == "")
env.Fire(ns.menuRows.keno, "OnClick", "RightButton")
Check("right-click again takes it out", not ns:IsFavorite("keno") and Count() == 0)

-- the filter is remembered
local saved = env.CowCasinoDB
local env2, ns2 = H.Start(saved)
env2.CowCasinoFrame:Show()
ns2:ShowMenu()
Check("the filter you picked is kept after a reload", ns2.db.menuFilter == "fav" and ns2.frame.menu.filters.fav.mark.shown)

-- what the old menu saved: its game order, Multiplayer first, Recent
local old = { order = { "keno", "chess" }, mpFirst = true, recent = { "chess" }, menuFilter = "recent" }
local envO, nsO = H.Start(old)
envO.CowCasinoFrame:Show()
nsO:ShowMenu()
Check("an old save's game order, Multiplayer first and Recent are dropped", nsO.db.order == nil and nsO.db.mpFirst == nil
  and nsO.db.recent == nil and nsO.db.menuFilter == nil and nsO:MenuFilter() == "all"
  and nsO.frame.menu.filters.all.mark.shown and nsO:MenuList()[1] == nsO.gameOrder[1])
nsO.db.menuFilter = "nosuchtab"
Check("...and a filter that isn't a tab means All", nsO:MenuFilter() == "all"
  and table.getn(nsO:MenuList()) == table.getn(nsO.gameOrder))

-- more than a page of games: the page buttons
local env3, ns3 = H.Start(nil, nil, function(e)
  for i = 1, 6 do
    e.CowCasino.ns:RegisterGame({ id = "extra" .. i, name = "Extra " .. i, description = "A test game.",
      icon = "Interface\\Icons\\INV_Misc_QuestionMark", Build = function() end })
  end
end)
ns3:ShowMenu()
local m3 = ns3.frame.menu
local function Shown3() local n = 0 for _, t in pairs(ns3.menuRows) do if t.shown then n = n + 1 end end return n end
local total = table.getn(ns3.gameOrder)
Check("with more than 20 games, the page buttons show", total > 20 and m3.pager.shown
  and m3.pageText.text == "Page 1 of 2" and not m3.prevPage.enabled and m3.nextPage.enabled, m3.pageText.text)
Check("...page 1 holds 20", Shown3() == 20, Shown3())
env3.Fire(m3.nextPage, "OnClick", "LeftButton")
Check("...Next shows the rest", m3.pageText.text == "Page 2 of 2" and Shown3() == total - 20
  and m3.prevPage.enabled and not m3.nextPage.enabled and ns3.menuRows.extra6.shown, Shown3())
env3.Fire(m3.prevPage, "OnClick", "LeftButton")
Check("...Previous goes back", m3.pageText.text == "Page 1 of 2" and Shown3() == 20)
env3.Fire(m3.filters.cards, "OnClick", "LeftButton")
Check("a filter that fits on one page hides the page buttons", not m3.pager.shown and Shown3() == 6)
env3.Fire(m3.filters.all, "OnClick", "LeftButton")
Check("...and All brings them back, from page 1", m3.pager.shown and m3.pageText.text == "Page 1 of 2")

H.Done("MENU")
