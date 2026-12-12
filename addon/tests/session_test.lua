-- Session.lua: session tracker, records, parent timer, exported history.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realprint = print
local clock, xp, xpmax, money, said

local function setup()
    Mock.reset()
    clock, xp, xpmax, money, said = 1000000, 0, 1000, 5000, {}
    _G.time = function() return clock end
    _G.UnitXP = function() return xp end
    _G.UnitXPMax = function() return xpmax end
    _G.GetXPExhaustion = function() return 300 end
    _G.GetMoney = function() return money end
    _G.CreateFrame, _G.TorporSimCharDB = nil, nil
    _G.print = function(m) said[#said + 1] = m end
    local ns = Mock.load("Session", "Progress")
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    return ns, ns.Session
end
local function gainxp(S, n) xp = xp + n; S.OnEvent("PLAYER_XP_UPDATE") end
local function joined() return table.concat(said, "\n") end

function T.test_session_xp_rate_and_ttl()
    local _, S = setup()
    clock = clock + 1800; gainxp(S, 250)
    local r = S.Stats()
    assert(r.xp == 250 and r.xph == 500, tostring(r.xph))
    assert(r.ttl == math.floor((1000 - 250) / 500 * 3600), tostring(r.ttl))
    assert(r.rested == 30 and r.pct == 25)
    xp, xpmax = 100, 2000; S.OnEvent("PLAYER_LEVEL_UP"); S.OnEvent("PLAYER_XP_UPDATE") -- 250 -> level up -> 100: +750+100
    assert(S.Stats().xp == 1100 and S.Stats().levels == 1)
end

function T.test_money_delta()
    local _, S = setup()
    money = 8000; S.OnEvent("PLAYER_MONEY")
    money = 7000; S.OnEvent("PLAYER_MONEY")
    local r = S.Stats()
    assert(r.gain == 3000 and r.spent == 1000 and r.net == 2000)
end

function T.test_records_and_new_record_line()
    local _, S = setup()
    _G.TorporSimCharDB = { session = { records = { xph = 100, gold = 10, longest = 99999 } } }
    clock = clock + 600; gainxp(S, 500)
    money = 6000; S.OnEvent("PLAYER_MONEY")
    S.CheckRecords(); S.CheckRecords()
    local j = joined()
    local _, n = j:gsub("New record!", "")
    assert(n == 2, j) -- xph + gold; longest not beaten; once each
    assert(_G.TorporSimCharDB.session.records.xph == 3000)
end

function T.test_last_session_export_bounded()
    local ns, S = setup()
    for i = 1, 30 do S.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:" .. i .. ":0|h[X]|h|r.") end
    S.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:99:0|h[Grey]|h|r.")
    S.OnEvent("CHAT_MSG_LOOT", "Bob receives loot: |cff0070dd|Hitem:98:0|h[X]|h|r.")
    S.OnEvent("QUEST_TURNED_IN"); S.OnEvent("PLAYER_DEAD")
    clock = clock + 300; S.Tick()
    local l = ns.Progress.Export().lastSession
    assert(#l.loot == 20 and l.loot[1].q == 3 and l.loot[20].id == 30, #l.loot)
    assert(l.quests == 1 and l.deaths == 1 and l.durationS == 300 and l.start == 1000000)
end

function T.test_session_history_capped_60_and_short_skipped()
    local ns, S = setup()
    clock = clock + 60; S.Finish()
    assert(ns.Progress.Export().sessions == nil)
    for i = 1, 65 do
        S.Begin(); clock = clock + 200; gainxp(S, 1); S.Finish()
    end
    local h = ns.Progress.Export().sessions
    assert(#h == 60 and h[60].durationS == 200 and h[60].xp == 1 and h[1].start and not h[1].loot)
end

function T.test_parent_timer_warning_and_end()
    local _, S = setup()
    S.SetTimer(30)
    clock = clock + 1000; S.Tick()
    assert(not joined():find("5 minutes left"))
    clock = clock + 500; S.Tick(); S.Tick()
    local _, n = joined():gsub("5 minutes left", "")
    assert(n == 1, joined())
    assert(not joined():find("Time's up"))
    clock = clock + 400; S.Tick()
    assert(joined():find("Time's up, hero"), joined())
    S.Tick()
    local _, m = joined():gsub("Time's up", "")
    assert(m == 1)
end

-- F131: "wife aggro" AFK toggle + catch-up digest. Never rolls, leaves or posts on its own; the note goes out only on a click.
local function afksetup()
    local ns, S = setup()
    _G.SendChatMessage = function(m, ch) _G.__sent[#_G.__sent + 1] = { m, ch } end
    _G.__sent = {}
    _G.IsInGroup = function() return true end
    _G.IsInGuild = function() return true end
    _G.InCombatLockdown = function() return false end
    _G.LeaveParty, _G.RandomRoll, _G.RollOnLoot = function() error("auto leave") end, function() error("auto roll") end, function() error("auto roll") end
    return ns, S
end

function T.test_afk_toggle_and_digest_counts_only_away_time()
    local _, S = afksetup()
    clock = clock + 100; gainxp(S, 40); S.OnEvent("QUEST_TURNED_IN")
    assert(S.Afk() == false and S.Digest() == nil)
    assert(S.AfkToggle() == true and S.Afk() == true)
    clock = clock + 300; gainxp(S, 60); S.OnEvent("QUEST_TURNED_IN"); S.OnEvent("PLAYER_DEAD")
    S.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:5:0|h[X]|h|r.")
    money = money + 700; S.OnEvent("PLAYER_MONEY")
    local d = S.Digest()
    assert(d.dur == 300 and d.xp == 60 and d.quests == 1 and d.deaths == 1 and d.loot == 1 and d.gain == 700, d.xp .. "/" .. d.quests)
    assert(S.AfkToggle() == false and S.Afk() == false)
end

function T.test_afk_never_posts_rolls_or_leaves_on_its_own()
    local _, S = afksetup()
    S.AfkToggle()
    for _, e in ipairs({ "PLAYER_XP_UPDATE", "PLAYER_DEAD", "QUEST_TURNED_IN", "PLAYER_MONEY", "PLAYER_LEVEL_UP" }) do S.OnEvent(e) end
    clock = clock + 5000; S.Tick(); S.Tick()
    assert(#_G.__sent == 0, "posted without a click")
end

function T.test_afk_post_only_on_click_and_guards()
    local _, S = afksetup()
    local ok, why = S.AfkPost("PARTY")
    assert(not ok and why == "not afk" and #_G.__sent == 0)
    S.AfkToggle()
    ok = S.AfkPost("PARTY")
    assert(ok and #_G.__sent == 1 and _G.__sent[1][2] == "PARTY" and #_G.__sent[1][1] <= 120, tostring(_G.__sent[1] and _G.__sent[1][1]))
    ok, why = S.AfkPost("GUILD") -- the shared 2 s action lock
    assert(not ok and why == "wait" and #_G.__sent == 1)
    clock = clock + 3
    _G.InCombatLockdown = function() return true end
    ok, why = S.AfkPost("GUILD")
    assert(not ok and why == "in combat")
    _G.InCombatLockdown = function() return false end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return true end }
    ok, why = S.AfkPost("GUILD")
    assert(not ok and why == "chat locked")
    _G.C_ChatInfo = nil
    ok, why = S.AfkPost("SAY")
    assert(not ok and why == "bad channel")
    _G.IsInGroup = function() return false end
    ok, why = S.AfkPost("PARTY")
    assert(not ok and why == "not in group" and #_G.__sent == 1)
end

function T.test_afk_note_has_no_names_and_digest_text_is_forever_safe()
    local _, S = afksetup()
    S.AfkToggle(); clock = clock + 600; gainxp(S, 5)
    local n, d = S.AfkNote(), S.DigestText()
    assert(not n:find("%%"), n)
    for _, t in ipairs({ n, d }) do assert(not t:find("[\226\128-\191]"), "no glyphs outside ASCII: " .. t) end
    assert(d:find("Away 10m"), d)
    assert(S.Text():find("AFK"), "the session panel text shows the away state")
end

function T.test_session_lua_has_no_percent_d_formats()
    local f = assert(io.open(Mock.addon_dir .. "/Session.lua")); local src = f:read("*a"); f:close()
    assert(not src:gsub("date%b()", ""):find("[^(]%%d"), "Session.lua must use %.0f, not %d (Forever overflow)")
end

function T.test_afk_tools_registered_post_is_prepare_only()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Session", "Tools")
    local TL = ns.Tools
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    local names = {}
    for _, t in ipairs(TL.List()) do names[t.name] = t end
    assert(names["session.afk"] and names["session.afk"].kind == "action")
    assert(names["session.digest"] and names["session.digest"].kind == "read")
    assert(names["session.afk_post"] and names["session.afk_post"].kind == "prepare")
    _G.SendChatMessage = function(m, ch) _G.__sent[#_G.__sent + 1] = { m, ch } end
    _G.__sent, _G.IsInGroup = {}, function() return true end
    assert(TL.Call("session.afk", { on = true }).ok and ns.Session.Afk())
    local r = TL.Call("session.afk_post", { channel = "PARTY" })
    assert(r.ok and #_G.__sent == 0, "John only prepares the button")
    assert(TL.Click(1) and #_G.__sent == 1, "the click posts")
    assert(TL.Call("session.afk", { on = false }).ok and not ns.Session.Afk())
    assert(TL.Call("session.digest").ok)
end

function T.test_toc_order()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    assert(text:find("Calendar.lua\r?\nSession.lua\r?\nTips.lua\r?\nProgress.lua"), "Session, Tips after Calendar")
end

for k, f in pairs(T) do T[k] = function() local ok, e = pcall(f); _G.print = realprint
    for _, g in ipairs({ "SendChatMessage", "IsInGroup", "IsInGuild", "InCombatLockdown", "LeaveParty", "RandomRoll", "RollOnLoot", "C_ChatInfo", "__sent" }) do _G[g] = nil end -- F131 stubs
    if not ok then error(e, 0) end end end -- tests stub print
-- F057: with the ledger loaded, session gold comes from it: gold between your own characters is a transfer (not income), gold/hour
-- leaves mailbox money out, burn per hour, the next gold goal's countdown; lastSession carries net (may be negative) and spent
function T.test_gold_from_ledger_pace_burn_goal()
    Mock.reset()
    clock, xp, xpmax, money, said = 1000000, 0, 1000, 5000, {}
    _G.time = function() return clock end
    _G.UnitXP = function() return xp end
    _G.UnitXPMax = function() return xpmax end
    _G.GetMoney = function() return money end
    _G.CreateFrame, _G.TorporSimCharDB, _G.TorporSimDB = nil, nil, nil
    _G.print = function(m) said[#said + 1] = m end
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Session", "Progress")
    local S, G = ns.Session, ns.Ledger
    S.OnEvent("PLAYER_ENTERING_WORLD")
    local me = G.Me()
    clock = clock + 1800
    G.Record("loot", 3000, clock - 100, me); G.Record("auction", 5000, clock - 50, me); G.Record("repair", 600, clock - 10, me)
    G.Record("own", 99999, clock, me)
    money = money + 99999 + 7400; S.OnEvent("PLAYER_MONEY") -- the raw purse delta would count the alt's gold
    ns.Butler = { ReadGoals = function() return { { label = "Riding", cost = 1 } } end, Goals = function(_, g) g[1].toGo = 4800; return g end }
    local r = S.Stats()
    assert(r.gain == 8000 and r.spent == 600 and r.net == 7400, tostring(r.gain))
    assert(r.gph == (7400 - 5000) * 2 and r.burn == 1200, tostring(r.gph))
    local txt = S.Text()
    assert(txt:find("Gold/h ", 1, true) and txt:find("burn ", 1, true) and txt:find("Goal: Riding in ~1h00m", 1, true), txt)
    local l = S.Last()
    assert(l.goldCopper == 7400 and l.spentCopper == 600 and l.perHourCopper == 4800, tostring(l.goldCopper))
    G.Record("ahbuy", 20000, clock, me)
    assert(S.Last().goldCopper == 7400 - 20000, "a losing session keeps its sign")
end

return T
