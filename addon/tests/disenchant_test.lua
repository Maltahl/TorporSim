-- Disenchant.lua: what an item breaks into (OneForAll's table), its value, the AH deals and their filters, In My Bags, Source a Material,
-- the Disenchant button only for a character that knows it; the Crafts page's Disenchant tab builds.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load() Mock.reset(); return Mock.load("Crafts", "Disenchant").Disenchant end

function T.test_breaks_into_by_quality_level_and_slot()
    local D = load()
    local a = D.Breaks(12, 2, 4)
    eq(a[1][1], 10940, "green armor 5-15: Strange Dust"); eq(a[1][2], 0.8); eq(#a, 2, "no shard up to 15")
    local w = D.Breaks(12, 2, 2)
    eq(w[2][1], 10938); eq(w[2][2], 0.8, "weapons mostly essence")
    eq(#D.Breaks(18, 2, 4), 3, "a 5% shard from 16"); eq(D.Breaks(18, 2, 4)[1][2], 0.75); eq(D.Breaks(30, 3, 4)[1][1], 11084, "blue 26-30: Large Glimmering Shard")
    eq(D.Breaks(62, 4, 2)[1][1], 20725, "purple 61+: Nexus Crystal")
    eq(D.Breaks(4, 2, 4), nil, "under item level 5"); eq(D.Breaks(30, 1, 4), nil, "white"); eq(D.Breaks(30, 2, 0), nil, "not armor or weapon")
    assert(D.MATS[11083] and D.MATS[20725] and not D.MATS[2589])
end

function T.test_value_and_deal_filtering()
    local D = load()
    local price = function(id) return ({ [10940] = 100, [10938] = 1000 })[id] end
    local parts = D.Breaks(12, 2, 4) -- 80% 1-2 dust (1.5 x 100), 20% 1-2 essence (1.5 x 1000)
    eq(D.Value(parts, price), math.floor(0.8 * 1.5 * 100 + 0.2 * 1.5 * 1000 + 0.5))
    eq(D.Value(parts, function() end), nil, "no prices")
    local v, partly = D.Value(parts, function(id) return id == 10940 and 100 or nil end); eq(v, 120); eq(partly, true)
    assert(math.abs(D.Expect(parts, 10938) - 0.3) < 1e-9)
    local items = { { id = 1, buy = 100, info = { ilvl = 12, quality = 2, class = 4 }, age = 600 }, -- de 420: +320
        { id = 2, buy = 400, info = { ilvl = 12, quality = 2, class = 4 } },                     -- +20, 5%
        { id = 3, buy = 900, info = { ilvl = 12, quality = 2, class = 4 } },                     -- dearer than its dust
        { id = 4, buy = 10, info = { ilvl = 12, quality = 1, class = 4 } } }                     -- white
    local rows, tot = D.Deals(items, { price = price })
    eq(#rows, 2); eq(rows[1].id, 1, "most profit first"); eq(rows[1].profit, 320); eq(rows[1].age, 600)
    eq(tot.n, 2); eq(tot.profit, 340, "footer: about X if you buy them all")
    eq(#D.Deals(items, { price = price, mins = true, minProfit = 100, minMargin = 0.1 }), 1, "over my minimums")
    eq(#D.Deals(items, { price = price, can = true, knows = false }), 0, "only ones I can disenchant: none without the spell")
    eq(#D.Deals(items, { price = price, can = true, knows = true }), 2)
    -- In My Bags: difference against selling
    local bags = D.Bags({ { id = 1, n = 2, info = { ilvl = 12, quality = 2, class = 4 } }, { id = 2, n = 1, info = { ilvl = 12, quality = 2, class = 2 } } },
        { price = price, sellOf = function(id) return id == 1 and 1000 or 50 end })
    eq(#bags, 2); eq(bags[1].id, 2, "the weapon pays more disenchanted"); eq(bags[2].diff, 420 - 1000)
    eq(#D.Bags({ { id = 1, n = 2, info = { ilvl = 12, quality = 2, class = 4 } } }, { price = price, sellOf = function() return 1000 end, pays = true }), 0)
    -- Source a Material: cheapest per expected essence
    local f = D.Find(10938, { { id = 5, buy = 300, info = { ilvl = 12, quality = 2, class = 2 } }, { id = 6, buy = 300, info = { ilvl = 12, quality = 2, class = 4 } } })
    eq(f[1].id, 5, "a weapon gives 1.2 essence, armor 0.3"); eq(f[1].per, 250)
end

function T.test_item_value_from_the_client_and_crafts_column()
    local D = load()
    _G.GetItemInfo = function(id) if id == 7 then return "Green Belt", nil, 2, 12, 1, "Armor", "Leather", 1, "INVTYPE_WAIST", nil, 50, 4 end end
    eq(D.ItemValue(7, function(id) return id == 10940 and 100 or 1000 end), 420)
    eq(D.ItemValue(8, function() return 1 end), nil, "not cached")
    _G.GetItemInfo = nil
end

local function newFrame()
    local f = { text = "", shown = true, scripts = {}, attrs = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "SetAttribute" then return function(s, a, v) s.attrs[a] = v end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "IsVisible" or k == "IsShown" then return function(s) return s.shown end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" or k == "GetLeft" or k == "GetBottom" then return function() return 100 end end
        if k == "GetEffectiveScale" then return function() return 1 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end
function T.test_disenchant_button_only_when_known()
    Mock.reset()
    local made = {}
    _G.CreateFrame = function(_, name) local fr = newFrame(); if name then made[name] = fr end; return fr end
    _G.UIParent = newFrame()
    _G.GetItemInfo = function(id) return "Belt" .. id, nil, 2, 12, 1, "Armor", "Leather", 1, "", nil, 50, 4 end
    _G.GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end
    _G.GetContainerItemLink = function() return "|Hitem:7::|h[Belt]|h" end
    _G.GetContainerItemInfo = function() return nil, 1 end
    local known = false
    _G.IsPlayerSpell = function(id) return id == 13262 and known end
    local ns = Mock.load("Json", "UI", "Panels", "AH", "Market", "Crafts", "Disenchant")
    ns.Market.View, ns.Market.Detail = nil, nil -- Market's own views are tested in market_ui_test
    local D = ns.Disenchant
    local pg = assert(D.Build(newFrame()))
    pg.S.tab = "bags"; pg.S.pays = false; pg:Refresh()
    eq(#pg.S.rows, 1, "the belt in the bags"); eq(pg.S.sel.bag, 0)
    local btn = made.TorporSimDisenchantButton
    assert(btn and not btn.shown, "no Disenchant: no button")
    known = true; pg:Refresh()
    assert(btn.shown, "knows Disenchant: the button"); -- by spell ID with the bag slot as its target: no spell name, so any client language (and no GetSpellInfo) works
    eq(btn.attrs.type, "spell"); eq(btn.attrs.spell, 13262); eq(btn.attrs["target-bag"], 0); eq(btn.attrs["target-slot"], 1)
    eq(btn.attrs.macrotext, nil, "no /cast macro")
    pg.S.tab = "ah"; pg:Refresh(); pg.S.tab = "find"; pg:Refresh()
    -- the Crafts page shows it as its Disenchant tab
    _G.TorporSimGuildData = nil
    local cp = assert(ns.Crafts.BuildCrafts(newFrame()))
    cp.S.tab = "de"; cp:Refresh()
    _G.CreateFrame, _G.UIParent, _G.GetItemInfo, _G.IsPlayerSpell, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = nil, nil, nil, nil, nil, nil, nil
end

-- the secure Disenchant button lives on UIParent (a protected child would make the whole TorporSim window protected: no close, tab
-- switch or page hide in combat), is moved/shown/hidden only out of combat, hides on entering combat and when its page hides
local function secFrame(parent, log)
    local f = { text = "", shown = true, scripts = {}, attrs = {}, kids = {}, parent = parent or false }
    if parent and rawget(parent, "kids") then parent.kids[#parent.kids + 1] = f end
    local function vis(s) if not s.shown then return false end; return not s.parent or not rawget(s.parent, "kids") or vis(s.parent) end
    local function fire(s, n) if s.scripts[n] then s.scripts[n](s) end; for _, k in ipairs(s.kids) do if k.shown then fire(k, n) end end end
    local function logged(name, fn) return function(s, ...) if log and s == log.btn and _G.InCombatLockdown() then log[#log + 1] = name end; return fn(s, ...) end end
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "GetScript" then return function(s, n) return s.scripts[n] end end
        if k == "GetParent" then return function(s) return s.parent or nil end end
        if k == "SetAttribute" then return logged(k, function(s, a, v) s.attrs[a] = v end) end
        if k == "Show" then return logged(k, function(s) local was = vis(s); s.shown = true; if not was and vis(s) then fire(s, "OnShow") end end) end
        if k == "Hide" then return logged(k, function(s) local was = vis(s); s.shown = false; if was then fire(s, "OnHide") end end) end
        if k == "SetShown" then return logged(k, function(s, v) if v then s:Show() else s:Hide() end end) end
        if k == "SetPoint" or k == "ClearAllPoints" or k == "SetSize" or k == "SetWidth" or k == "SetHeight" or k == "SetFrameStrata" or k == "SetFrameLevel" then
            return logged(k, function(s) return s end) end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "IsVisible" then return function(s) return vis(s) end end
        if k == "GetLeft" or k == "GetBottom" then return function() return 100 end end
        if k == "GetEffectiveScale" then return function() return 1 end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" then return function() return 100 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function(s) return secFrame(s) end end
        return function(s) return s end
    end })
end
function T.test_disenchant_button_on_uiparent_and_never_touched_in_combat()
    Mock.reset()
    local log, made, events = {}, {}, {}
    _G.UIParent = secFrame(nil, log)
    _G.CreateFrame = function(_, name, parent) local fr = secFrame(parent, log); if name then made[name] = fr end
        fr.RegisterEvent = function(s, e) events[e] = s end; return fr end
    local combat = false
    _G.InCombatLockdown = function() return combat end
    _G.GetItemInfo = function(id) return "Belt" .. id, nil, 2, 12, 1, "Armor", "Leather", 1, "", nil, 50, 4 end
    _G.GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end
    _G.GetContainerItemLink = function() return "|Hitem:7::|h[Belt]|h" end
    _G.GetContainerItemInfo = function() return nil, 1 end
    _G.IsPlayerSpell = function(id) return id == 13262 end
    local ns = Mock.load("Json", "UI", "Panels", "AH", "Market", "Crafts", "Disenchant")
    ns.Market.View, ns.Market.Detail = nil, nil
    local window = secFrame(_G.UIParent, log) -- TorporSimFrame
    local pg = assert(ns.Disenchant.Build(window))
    pg.S.tab = "bags"; pg.S.pays = false; pg:Refresh()
    local btn = assert(made.TorporSimDisenchantButton); log.btn = btn
    eq(btn:GetParent(), _G.UIParent, "the secure button's parent is UIParent, not a TorporSim frame")
    assert(btn.shown, "out of combat: the button shows over the page")
    -- entering combat: hidden while it still may be (PLAYER_REGEN_DISABLED runs before the lockdown)
    local ev = assert(events.PLAYER_REGEN_DISABLED, "listens for combat"); local on = ev:GetScript("OnEvent")
    on(ev, "PLAYER_REGEN_DISABLED"); assert(not btn.shown, "hidden on entering combat")
    combat = true
    pg:Refresh(); pg.S.sel = nil; pg.Detail(); window:Hide(); window:Show(); pg:Hide(); pg:Show()
    if pg.scripts.OnUpdate then pg.scripts.OnUpdate(pg, 0.1) end
    eq(#log, 0, "in combat nothing touches the secure button: " .. table.concat(log, ","))
    combat = false; on(ev, "PLAYER_REGEN_ENABLED")
    pg:Refresh(); assert(btn.shown, "back after combat")
    -- its page hides (the window closes, another tab): the button hides; in combat that waits for the combat's end
    window:Hide(); assert(not btn.shown, "hides with the window")
    window:Show(); assert(btn.shown, "and comes back with it")
    combat = true; pg:Hide(); eq(#log, 0); combat = false; on(ev, "PLAYER_REGEN_ENABLED"); assert(not btn.shown, "hidden after combat: its page is gone")
    _G.CreateFrame, _G.UIParent, _G.GetItemInfo, _G.IsPlayerSpell, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo, _G.InCombatLockdown = nil, nil, nil, nil, nil, nil, nil, nil
end

-- F391: own outcomes per quality / item-level band / armor-weapon, Salvager apart, table -> observed at 10, profit on bought items
local function mats(n, e) return { [10940] = n or 2, [10938] = e or 0 } end
function T.test_outcome_bands_and_keying()
    local D = load()
    eq(D.OutBand(2, 18, 4), "q2:a:16-20"); eq(D.OutBand(2, 18, 2), "q2:w:16-20", "weapon apart from armor")
    eq(D.OutBand(3, 70, 4), "q3:a:56+"); eq(D.OutBand(2, 4, 4), nil, "no band under 5"); eq(D.OutBand(1, 20, 4), nil); eq(D.OutBand(2, 20, 0), nil)
    eq(D.OutBand(2, 16, 4), D.OutBand(2, 20, 4), "same band")
    local k = D.Record({ ilvl = 18, quality = 2, class = 4 }, mats(3, 0), false, 100)
    eq(k, "q2:a:16-20")
    D.Record({ ilvl = 20, quality = 2, class = 4 }, mats(1, 1), true, 101)
    local db = _G.TorporSimDB.de
    eq(db.plain[k].n, 1); eq(db.plain[k].out[10940], 3); eq(db.salv[k].n, 1, "Salvager results kept apart"); eq(db.salv[k].out[10938], 1)
    eq(D.Record({ ilvl = 18, quality = 1, class = 4 }, mats(), false), nil, "white is not recorded")
    D.Record({ ilvl = 18, quality = 2, class = 4 }, { [2589] = 5, [10940] = 1 }, false)
    eq(db.plain[k].out[2589], nil, "only disenchant materials count")
end
function T.test_table_switches_to_observed_at_ten()
    local D = load()
    local info = { ilvl = 18, quality = 2, class = 4 }
    for i = 1, 9 do D.Record(info, mats(2, 0), false) end
    local p, src = D.Parts(18, 2, 4)
    eq(src, "table", "9 results: still the table"); eq(p[1][2], 0.75)
    D.Record(info, mats(4, 0), false) -- 10 results, 22 dust
    p, src = D.Parts(18, 2, 4)
    eq(src, "plain"); eq(#p, 1); eq(p[1][1], 10940); assert(math.abs(D.Value(p, function() return 100 end) - 220) < 1e-9, "average 2.2 dust")
    eq(D.Breaks(18, 2, 4)[1][1], 10940, "Breaks (deals, bags, find) uses the observed")
    eq(#D.Breaks(18, 2, 2) > 0 and 1 or 0, 1); eq(select(2, D.Parts(18, 2, 2)), "table", "weapons have their own band")
end
function T.test_salvager_values_apart()
    local D = load()
    local info = { ilvl = 18, quality = 2, class = 4 }
    for i = 1, 10 do D.Record(info, mats(1, 0), false); D.Record(info, mats(5, 0), true) end
    eq(select(2, D.Parts(18, 2, 4)), "plain")
    D.SetPriceBy("salv"); local p, src = D.Parts(18, 2, 4)
    eq(src, "salv"); eq(p[1][3], 5)
    D.SetPriceBy("plain"); eq(D.Parts(18, 2, 4)[1][3], 1)
    D.SetPriceBy("salv"); local D2 = D
    _G.TorporSimDB.de.salv = {}; eq(select(2, D2.Parts(18, 2, 4)), "plain", "no Salvager data yet: plain, then table")
    eq(D.PriceBy(), "salv"); D.SetPriceBy("bogus"); eq(D.PriceBy(), "plain")
end
function T.test_salvager_detection_and_override()
    local D = load()
    _G.C_UnitAuras = { GetAuraDataByIndex = function(u, i) if i == 1 then return { name = "Arcane Salvager", spellId = 99001 } end end,
        GetPlayerAuraBySpellID = function(id) if id == 99001 and _G.__up then return { spellId = id } end end }
    _G.__up = true
    eq(D.IsSalvager(), true, "found by name"); eq(_G.TorporSimDB.de.salvSpell, 99001, "id cached")
    _G.__up = false; eq(D.IsSalvager(), false, "cached id, buff gone")
    D.SetSalvager("on"); eq(D.IsSalvager(), true, "manual on"); D.SetSalvager("off"); _G.__up = true; eq(D.IsSalvager(), false, "manual off")
    D.SetSalvager("auto"); eq(D.IsSalvager(), true)
    _G.C_UnitAuras, _G.__up = nil, nil
end
function T.test_cast_then_loot_records_within_three_seconds()
    local D = load()
    local item = { id = 7, ilvl = 18, quality = 2, class = 4 }
    D.NoteCast(item, 100)
    eq(D.OnLoot({ { link = "|cff1eff00|Hitem:10940::::::::|h[Strange Dust]|h|r", qty = 2 }, { link = "|Hitem:10938:0|h[x]|h", qty = 1 } }, 102), true)
    eq(_G.TorporSimDB.de.plain["q2:a:16-20"].out[10940], 2)
    eq(D.OnLoot({ { link = "|Hitem:10940:0|h[x]|h", qty = 2 } }, 103), false, "one cast, one result")
    D.NoteCast(item, 100); eq(D.OnLoot({ { link = "|Hitem:10940:0|h[x]|h", qty = 2 } }, 104), false, "loot over 3 s after the cast is not ours")
    eq(D.OnLoot({}, 100), false)
    D.NoteCast(item, 200); eq(D.OnLoot({ { link = "|Hitem:2589:0|h[Linen]|h", qty = 2 } }, 201), false, "no material in it: not recorded")
end
function T.test_bought_to_disenchant_profit()
    local D = load()
    local info = { ilvl = 18, quality = 2, class = 4 }
    eq(D.OnBought(7, 500, 1, 1000), false, "not marked: not tracked")
    D.MarkBuy(7); D.MarkBuy(7); eq(D.OnBought(7, 500, 1, 1000), true); eq(D.OnBought(7, 300, 1, 1001), true)
    D.NoteCast({ id = 7, ilvl = 18, quality = 2, class = 4 }, 2000)
    D.OnLoot({ { link = "|Hitem:10940:0|h[x]|h", qty = 4 } }, 2001)
    local b = _G.TorporSimDB.de.bought
    eq(b[1].res[10940], 4, "the oldest unbroken buy takes the result"); eq(b[2].res, nil)
    local price = function(id) return id == 10940 and 200 or nil end
    local P = D.Pnl(2500, price)
    eq(P.all.bought, 2); eq(P.all.broken, 1); eq(P.all.paid, 500); eq(P.all.value, 800); eq(P.all.profit, 300)
    eq(P.d7.broken, 1)
    local P2 = D.Pnl(2000 + 8 * 86400, price); eq(P2.d7.broken, 0, "older than 7 days"); eq(P2.d30.broken, 1); eq(P2.all.profit, 300)
    for i = 1, 600 do D.MarkBuy(7); D.OnBought(7, 1, 1, 3000 + i) end
    eq(#_G.TorporSimDB.de.bought, 500, "newest 500")
end
function T.test_bought_mark_from_buy_deal()
    local D = load()
    D.Never(1) -- db exists
    _G.TorporSim.Shop = { AddItem = function() return {} end, Lines = function() return {} end }
    D.BuyDeal({ id = 9, buy = 100 }); eq(D.OnBought(9, 100, 1, 1), true, "Buy one on a deal marks it to disenchant")
end
function T.test_john_tools_for_outcomes()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Disenchant", "Tools")
    local D, TL = ns.Disenchant, ns.Tools
    for i = 1, 10 do D.Record({ ilvl = 18, quality = 2, class = 4 }, mats(2, 0), false) end
    local r = TL.Call("disenchant.outcomes", {}); assert(r.ok, r.err)
    eq(r.r.bands[1].key, "q2:a:16-20"); eq(r.r.bands[1].n, 10); eq(r.r.bands[1].observed, true)
    assert(TL.Call("disenchant.profit", {}).ok)
    local s = TL.Call("disenchant.salvager", { mode = "on" }); assert(s.ok, s.err); eq(D.IsSalvager(), true)
    eq(TL.Call("disenchant.salvager", { mode = "maybe" }).ok, false)
    eq(TL.Call("disenchant.price_by", { by = "salv" }).ok, true); eq(D.PriceBy(), "salv")
    eq(TL.reg["disenchant.salvager"].kind, "action")
end
function T.test_ledger_buy_of_a_marked_item_is_tracked_and_star_on_observed()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Disenchant", "Ledger")
    local D = ns.Disenchant
    ns.Ledger.Bought({ id = 5, q = 1, paid = 100, at = 10 }); eq(#(_G.TorporSimDB.de.bought or {}), 0, "unmarked buy: not tracked")
    D.MarkBuy(5); ns.Ledger.Bought({ id = 5, q = 1, paid = 100, at = 11 }); eq(_G.TorporSimDB.de.bought[1].paid, 100)
    for i = 1, 10 do D.Record({ ilvl = 18, quality = 2, class = 4 }, mats(2, 0), false) end
    eq(D.Parts(18, 2, 4).observed, true, "observed parts are marked (the view stars them)")
end
function T.test_review_observed_averages_never_count_as_guaranteed_and_marks_are_capped()
    local D = load()
    for i = 1, 10 do D.Record({ ilvl = 18, quality = 2, class = 4 }, mats(6, 0), false) end
    local parts = D.Breaks(18, 2, 4)
    eq(parts.observed, true); eq(D.MinValue(parts, function() return 100 end), nil, "an average is no guarantee: no Sure-only deal from it")
    local _, tot = D.Deals({ { id = 1, buy = 100, info = { ilvl = 18, quality = 2, class = 4 } } }, { price = function() return 100 end, sure = true })
    eq(tot.n, 0, "Sure only keeps to the table's minimum counts")
    for i = 1, 400 do D.MarkBuy(1000 + i) end
    local n = 0; for _ in pairs(_G.TorporSimDB.de.mark) do n = n + 1 end
    assert(n <= 300, "marks are capped, saw " .. n)
    eq(D.OnBought(1400, 1, 1, 1), true, "the newest mark is kept")
end
function T.test_review2_a_mark_is_used_up_by_its_buy_and_expires()
    local D = load()
    D.MarkBuy(7); eq(D.OnBought(7, 100, 1, 1), true); eq(D.OnBought(7, 100, 1, 2), false, "one mark, one buy: a later buy of the item is not to disenchant")
    D.MarkBuy(8); _G.TorporSimDB.de.mark[8].t = os.time() - 7200
    eq(D.OnBought(8, 100, 1, 3), false, "a mark older than an hour has expired")
    -- the cast is dropped when it fails or is interrupted
    D.NoteCast({ id = 1, ilvl = 18, quality = 2, class = 4 }, 10); D.CastFailed(); eq(D.pending, nil)
    eq(string.format("%.1f", 2.2), "2.2")
end

-- F393: one disenchanter per account, the route facts, bought-to-disenchant marks, Disenchant next (prepare only), John tools
function T.test_f393_one_disenchanter_per_account()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Disenchant")
    local D = ns.Disenchant
    eq(D.Disenchanter(), nil)
    eq(D.SetDisenchanter("Cy"), true); eq(D.Disenchanter(), "Cy-Realm", "no realm typed: this realm")
    eq(D.SetDisenchanter("Ana-Other"), true); eq(D.Disenchanter(), "Ana-Other", "one only: replaced, not added")
    eq(D.SetDisenchanter(string.rep("x", 80)), false, "too long"); eq(D.Disenchanter(), "Ana-Other")
    eq(D.SetDisenchanter(""), true); eq(D.Disenchanter(), nil, "cleared")
    eq(D.SetDisenchanter(12), false)
    eq(D.SkillOn(), true, "skill points on by default"); D.SetSkill(false); eq(D.SkillOn(), false)
    assert(type(_G.TorporSimDB.john.disenchanter) ~= "table", "one string")
end
function T.test_f393_route_facts()
    Mock.reset({ name = "Torpor" }); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Disenchant")
    local D = ns.Disenchant
    _G.IsPlayerSpell = function(id) return id == 13262 end
    local r = D.Route(); eq(r.set, false); eq(r.me, false); eq(r.knows, true)
    D.SetDisenchanter("Cy-Realm"); r = D.Route(); eq(r.set, true); eq(r.me, false); eq(r.to, "Cy-Realm")
    D.SetDisenchanter("Torpor-Realm"); r = D.Route(); eq(r.me, true, "this character"); eq(r.to, nil, "never mail to myself")
    D.SetDisenchanter("Torpor Surname-Realm"); eq(D.Route().me, true, "either name form: I only know my first name")
    _G.UnitName = function() return "Torpor Alpha" end
    D.SetDisenchanter("Torpor Beta-Realm"); eq(D.Route().me, false, "two characters with the same first name")
    D.SetDisenchanter("Torpor Alpha-Realm"); eq(D.Route().me, true)
    D.SetDisenchanter("Torpor-Realm"); eq(D.Route().me, true, "a stored first name matches either form")
    _G.IsPlayerSpell = function() return false end; eq(D.Route().knows, false)
end
function T.test_f393_marks_count_for_routing()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Disenchant")
    local D = ns.Disenchant
    eq(D.Marked(5), false); D.MarkBuy(5); eq(D.Marked(5), true)
    D.OnBought(5, 100, 1); eq(D.Marked(5), false, "used up by its buy")
end
function T.test_f393_disenchant_next_is_prepare_only_one_per_click()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Disenchant")
    local D = ns.Disenchant
    local bucket = { { id = 5, bag = 0, slot = 3 }, { id = 6, bag = 1, slot = 1 } }
    eq(D.NextTarget(bucket).id, 5, "the first stack in the bucket")
    eq(D.NextTarget({}), nil)
    eq(D.NextTarget({ { id = 5, bag = 0, slot = 3, locked = true }, { id = 6, bag = 1, slot = 1 } }).id, 6, "a locked slot is skipped (a cast is under way)")
    eq(D.NextTarget(bucket, { [5] = true }).id, 6, "never list")
    local casts = 0
    _G.CastSpellByID = function() casts = casts + 1 end; _G.UseContainerItem = function() casts = casts + 1 end
    _G.C_Container = { UseContainerItem = function() casts = casts + 1 end }
    local pick = D.PrepareNext(bucket)
    eq(casts, 0, "preparing never casts"); eq(pick.id, 5); eq(D.picked.id, 5, "the page shows it with the one secure button")
    _G.InCombatLockdown = function() return true end
    eq(D.PrepareNext(bucket), nil, "not in combat"); _G.InCombatLockdown = nil
end
function T.test_f393_john_tools()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Disenchant", "Tools")
    local D, TL = ns.Disenchant, ns.Tools
    local r = TL.Call("disenchant.route", {}); assert(r.ok, r.err); eq(r.r.disenchanter, nil); eq(r.r.skill, true)
    r = TL.Call("disenchant.set_disenchanter", { name = "Cy-Realm" }); assert(r.ok, r.err); eq(D.Disenchanter(), "Cy-Realm")
    r = TL.Call("disenchant.set_disenchanter", { name = string.rep("x", 90) }); eq(r.ok, false)
    r = TL.Call("disenchant.set_skill", { on = false }); assert(r.ok, r.err); eq(D.SkillOn(), false)
    r = TL.Call("disenchant.prepare_next", {}); eq(r.ok, false, "nothing in the bucket")
    eq(TL.reg["disenchant.prepare_next"].kind, "prepare", "a protected cast: prepare only")
    eq(TL.reg["disenchant.route"].kind, "read")
    local out = TL.Call("disenchant.route", {}).r
    eq(out.disenchanter, nil, "the name never leaves the addon"); eq(out.set, true); eq(out.me, false)
    assert(not tostring(TL.Call("disenchant.set_disenchanter", { name = "Dee-Realm" }).r and next(TL.Call("disenchant.set_disenchanter", { name = "Dee-Realm" }).r)):find("Dee"))
    for _, v in pairs(TL.Call("disenchant.set_disenchanter", { name = "Dee-Realm" }).r or {}) do assert(not tostring(v):find("Dee"), "no echo") end
    for _, v in pairs(out) do assert(not tostring(v):find("Cy"), "no name") end
end

return T
