-- Raid cooldown list + AOE-taunt hold line (F212; spec naowh-raid-cooldowns.md s4.1/4.2/4.5/4.6/s9). ns.Raid.Cds in Raid.lua, its lane kind "C"
-- in RaidHelp.lua, the Tracker run-window column, the run record's `cds` field and the John tools. Fakes: roster, unit casts, cooldowns, comms.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local SW, CS = 871, 1161 -- Shield Wall, Challenging Shout

local sent, chat, over, roster
local function obj()
    local f = { shown = true, ev = {}, uev = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() return t end end end })
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:RegisterUnitEvent(e, ...) self.uev[e] = { ... } end
    function f:UnregisterAllEvents() self.ev, self.uev = {}, {} end
    function f:SetScript(n, fn) self[n] = fn end
    function f:CreateFontString() local t = obj(); function t:SetText(s) self.text = s end; return t end
    function f:CreateTexture() return obj() end
    function f:SetText(s) self.text = s end
    return f
end
local function setup(o, ...)
    Mock.reset({ name = "Maltahl" })
    over = o or {}
    sent, chat = {}, {}
    roster = over.roster or { player = { "Maltahl", "WARRIOR", guild = true }, raid1 = { "Maltahl", "WARRIOR", guild = true }, raid2 = { "Brannoc", "DRUID", guild = true },
        raid3 = { "Morrabelle", "WARRIOR", guild = true }, raid4 = { "Glyn", "PRIEST" } }
    _G.UnitName = function(u) local r = roster[u]; if r then return r[1] end end
    _G.UnitClass = function(u) local r = roster[u]; if r then return r[2], r[2] end end
    _G.UnitGUID = function(u) if over.secretGuid then return Mock.SECRET end local r = roster[u]; return r and ("Player-1-" .. r[1]) or nil end
    _G.UnitIsInMyGuild = function(u) return roster[u] and roster[u].guild or false end
    _G.UnitIsUnit = function(a, b) return a == b or (roster[a] and roster[b] and roster[a][1] == roster[b][1]) end
    _G.UnitGroupRolesAssigned = function() return "NONE" end
    _G.IsInRaid = function() return true end
    _G.IsInGroup = function() return true end
    _G.GetNumGroupMembers = function() local n = 0; for u in pairs(roster) do if u:match("^raid") then n = n + 1 end end; return n end
    _G.InCombatLockdown = function() return over.combat or false end
    _G.GetTime = function() return over.clock or 100 end
    _G.C_ChatInfo = {
        InChatMessagingLockdown = function() return over.lockdown or false end,
        RegisterAddonMessagePrefix = function() return true end,
        SendAddonMessage = function(p, text, dist) sent[#sent + 1] = { p = p, text = text, dist = dist }; return over.sendCode or 0 end,
    }
    _G.CreateFrame = function() return obj() end
    _G.UIParent = obj()
    _G.C_Timer = { After = function() end, NewTicker = function() return { Cancel = function() end } end }
    _G.C_SpellBook = { IsSpellKnown = function(id) return over.known and over.known[id] or false end }
    _G.C_Spell = { GetSpellCooldown = function(id) return over.cd and over.cd[id] end, GetSpellTexture = function() return 135939 end }
    _G.print = function(m) chat[#chat + 1] = tostring(m) end
    local ns = Mock.load("Export", "Secrets", "Raid", "RaidHelp", ...)
    _G.TorporSimDB = { raidCds = { on = true, parts = { list = true, taunt = true } } }
    _G.TorporSimCharDB = {}
    ns.Raid.Cds.Reset()
    return ns, ns.Raid.Cds, ns.RaidHelp
end
local function cast(C, unit, id, guid) C.OnEvent("UNIT_SPELLCAST_SUCCEEDED", unit, guid or ("Cast-3-0-0-0-" .. id .. "-0000A"), id) end

function T.test_member_cast_starts_timer()
    local _, C = setup()
    cast(C, "raid3", SW)
    local left, src = C.Left("raid3", "shieldwall")
    assert(left == 1800 and src == "cast", tostring(left) .. tostring(src))
    over.clock = 100 + 1800
    assert(C.Left("raid3", "shieldwall") == 0, "ready after the cooldown")
end

function T.test_secret_spell_id_uses_cast_guid()
    local _, C = setup()
    C.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "raid3", "Cast-3-0-0-0-871-0000A", Mock.SECRET)
    assert(C.Left("raid3", "shieldwall") == 1800, "id read from the 6th dash field of the cast GUID")
    assert(C.Hidden() == 0)
end

function T.test_secret_spell_and_guid_counts_hidden()
    local _, C = setup()
    C.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "raid3", Mock.SECRET, Mock.SECRET)
    assert(C.Hidden() == 1 and C.Left("raid3", "shieldwall") == nil, "no timer, hidden +1")
end

function T.test_secret_unit_guid_is_not_a_key()
    local _, C = setup({ secretGuid = true })
    cast(C, "raid3", SW)
    assert(C.Hidden() == 1 and C.Left("raid3", "shieldwall") == nil)
end

function T.test_unknown_row_never_claims_ready()
    local _, C = setup()
    local l, src = C.Left("raid3", "shieldwall")
    assert(l == nil and src == nil)
    local found
    for _, line in ipairs(C.Lines(20)) do if line.text:find("ready?", 1, true) then found = true end end
    assert(found, "a member with no data shows a dim ready? row")
    for _, line in ipairs(C.Lines(20)) do assert(not line.text:find("ready%f[%W]") or line.text:find("ready?", 1, true), line.text) end
end

function T.test_shared_state_replaces_guess()
    local _, C, RH = setup()
    cast(C, "raid3", SW)
    over.clock = 100 + 1680 -- 120 s left by our guess
    assert(C.Left("raid3", "shieldwall") == 120)
    RH.Lane.handlers.C("Morrabelle", "871:30,1161:0")
    local left, src = C.Left("raid3", "shieldwall")
    assert(left == 30 and src == "shared", tostring(left) .. tostring(src))
    assert(C.Left("raid3", "challengingshout") == 0 and C.Shares("raid3"))
end

function T.test_shared_state_from_a_stranger_is_ignored()
    local _, C = setup()
    C.OnShared("Nobody", "871:30")
    assert(not C.Shares("raid3") and C.Left("raid3", "shieldwall") == nil)
end

function T.test_send_held_in_lockdown()
    local _, C, RH = setup({ lockdown = true, known = { [SW] = true } })
    cast(C, "player", SW)
    C.Send()
    assert(#sent == 0, "no SendAddonMessage in lockdown")
    over.lockdown = false
    over.clock = 160
    C.OnEvent("ENCOUNTER_END"); RH.Lane.OnEvent("ENCOUNTER_END")
    assert(#sent == 1 and sent[1].text:sub(1, 1) == "C", "exactly one send at fight end")
    assert(sent[1].text:find("871:1740", 1, true), "ready_in recomputed at the flush: " .. sent[1].text)
end

function T.test_send_not_held_by_combat_alone()
    local _, C = setup({ combat = true, lockdown = false, known = { [SW] = true } })
    cast(C, "player", SW)
    C.Send()
    assert(#sent == 1)
end

function T.test_send_refused_stays_pending()
    local _, C, RH = setup({ sendCode = 3, known = { [SW] = true } })
    cast(C, "player", SW)
    C.Send()
    assert(#sent == 1)
    over.sendCode = 0
    C.OnEvent("PLAYER_REGEN_ENABLED"); RH.Lane.OnEvent("PLAYER_REGEN_ENABLED")
    assert(#sent == 2, "retried at REGEN")
    C.OnEvent("PLAYER_REGEN_ENABLED"); RH.Lane.OnEvent("PLAYER_REGEN_ENABLED")
    assert(#sent == 2)
end

function T.test_unchanged_state_not_resent()
    local _, C = setup({ known = { [SW] = true } })
    cast(C, "player", SW)
    C.Send()
    over.clock = 103 -- the ready time is the same absolute second
    C.Send()
    assert(#sent == 1, "same absolute ready times: one message")
end

function T.test_own_cd_in_combat_from_last_cast()
    local _, C = setup({ known = { [SW] = true }, cd = { [SW] = { startTime = 50, duration = 300, isEnabled = true } } })
    C.LearnOwn()
    over.combat, over.clock = true, 200
    over.cd = { [SW] = { startTime = Mock.SECRET, duration = Mock.SECRET, isEnabled = true } }
    cast(C, "player", SW)
    local left = C.Left("player", "shieldwall")
    assert(left == 300, "learned 300 s duration + last cast, no numeric read of the secret cooldown: " .. tostring(left))
end

function T.test_own_cd_gcd_is_not_a_cooldown()
    local _, C = setup({ known = { [SW] = true }, cd = { [SW] = { startTime = 50, duration = 1.5, isEnabled = true } } })
    C.LearnOwn()
    cast(C, "player", SW)
    assert(C.Left("player", "shieldwall") == 1800, "a GCD-long duration is not learned; the table's value stands")
end

function T.test_talent_cd_clamp()
    local _, C = setup()
    assert(C.Effective(10, -50, 0) == 5, "base 10, -50 s clamps to 5")
    assert(C.Effective(1800, 0, 0.5) == 1800, "clamps at 1800")
    assert(C.Effective(600, -60, -0.5) == 270)
end

function T.test_taunt_line_six_seconds()
    local _, C = setup()
    cast(C, "raid3", CS)
    local t = C.Taunts()
    assert(#t == 1 and t[1].left == 6 and t[1].who == "Morrabelle", #t)
    over.clock = 103
    assert(C.Taunts()[1].left == 3)
    over.clock = 106
    assert(#C.Taunts() == 0, "gone at 0")
    local found
    over.clock = 100
    for _, l in ipairs(C.Lines(20)) do if l.text:find("holds", 1, true) then found = true end end
    assert(found == nil, "line gone with the hold")
end

function T.test_two_taunts_two_lines_newest_first()
    local _, C = setup()
    cast(C, "raid3", CS)
    over.clock = 102
    cast(C, "raid2", 5209) -- Challenging Roar
    local t = C.Taunts()
    assert(#t == 2 and t[1].who == "Brannoc" and t[1].left == 6 and t[2].left == 4)
end

function T.test_taunt_from_shared_state_counts_from_cooldown_left()
    local _, C, RH = setup()
    RH.Lane.handlers.C("Morrabelle", "1161:598") -- cooldown started 2 s ago (600 s)
    local t = C.Taunts()
    assert(#t == 1 and t[1].left == 4, t[1] and t[1].left)
    RH.Lane.handlers.C("Morrabelle", "1161:500")
    assert(#C.Taunts() == 1 and C.Taunts()[1].left == 4, "a later, older cooldown does not restart the line")
end

function T.test_presence_unknown_when_reader_off()
    local ns, C = setup()
    ns.Secrets.HasAura = function() return nil end
    assert(C.Up("raid3", "def") == nil)
    ns.Secrets.HasAura = function(_, key) return key == "cdDef" end
    assert(C.Up("raid3", "def") == true and C.Up("raid3", "ext") == false)
end

function T.test_watch_registers_unit_events_for_the_group_only_when_on()
    local ns, C = setup()
    local f = C.Watch()
    assert(f and f.uev.UNIT_SPELLCAST_SUCCEEDED, "registered")
    local u = f.uev.UNIT_SPELLCAST_SUCCEEDED
    local seen = {}
    for _, x in ipairs(u) do seen[x] = true end
    assert(seen.raid1 and seen.raid4 and seen.player)
    _G.TorporSimDB.raidCds.parts.list = false; _G.TorporSimDB.raidCds.parts.taunt = false
    assert(C.Watch() == nil or not C.Watch().uev.UNIT_SPELLCAST_SUCCEEDED, "nothing registered with the parts off")
end

function T.test_run_summary_names_guild_only()
    local _, C = setup()
    cast(C, "raid3", SW) -- guild
    cast(C, "raid4", 6346) -- Fear Ward, Glyn is not guild
    cast(C, "raid3", SW, "Cast-3-0-0-0-871-0000B")
    local s = C.RunSummary(0, 1e12)
    local by = {}
    for _, e in ipairs(s) do by[e.spell] = e end
    assert(by[SW].name == "Morrabelle" and by[SW].guild == true and by[SW].n == 2, "guild name, counted")
    assert(by[6346].name == "Non-guild Priest" and by[6346].guild == false, by[6346] and by[6346].name)
    assert(#C.RunSummary(1000, 2000) == 0, "outside the run window")
end

function T.test_tracker_lines_column()
    local ns, C = setup(nil, "Tracker")
    cast(C, "raid3", SW)
    cast(C, "raid3", CS)
    local lines = ns.Tracker.CdLines()
    assert(#lines >= 2 and lines[1].text:find("Morrabelle", 1, true) and lines[1].text:find("holds", 1, true), lines[1] and lines[1].text)
    _G.TorporSimDB.raidCds.parts.list, _G.TorporSimDB.raidCds.parts.taunt = false, false
    assert(#ns.Tracker.CdLines() == 0, "parts off: no column")
end

function T.test_own_swipe_icons_hidden_when_column_off()
    local ns, C = setup(nil, "Tracker")
    local made = {}
    _G.CreateFrame = function() local f = obj(); made[#made + 1] = f; return f end
    C.OwnSpells = function() return { { key = SW, tex = 1 } } end
    C.OwnDuration = function() return nil end
    cast(C, "raid3", SW)
    ns.Tracker.Show(true)
    local function shownOwn() local n = 0; for _, f in ipairs(made) do if f.cd and f.shown then n = n + 1 end end; return n end
    assert(shownOwn() == 1, "column on: own icon shown, got " .. shownOwn())
    _G.TorporSimDB.raidCds.parts.list, _G.TorporSimDB.raidCds.parts.taunt = false, false
    ns.Tracker.Show(true) -- Refresh is debounced by a timer the fake never fires
    assert(shownOwn() == 0, "column off: own icons hidden, got " .. shownOwn())
end

function T.test_secret_guid_and_name_give_no_row()
    local ns, C = setup({ secretGuid = true })
    cast(C, "raid3", SW)
    assert(#C.RunSummary(0, 1e12) == 0, "secret guid: no row")
end

function T.test_tools_registered_and_private()
    local ns, C = setup(nil, "Json", "Tools")
    local TL = ns.Tools
    for _, n in ipairs({ "raid.cooldowns", "raid.taunt_line", "raid.set_cooldown_list" }) do assert(TL.reg[n], n .. " registered") end
    cast(C, "raid4", 6346)
    local rows = TL.reg["raid.cooldowns"].run({})
    local js = ns.Json.encode(rows)
    assert(js:find("Non-guild Priest", 1, true) and not js:find("Glyn", 1, true), js)
    TL.reg["raid.set_cooldown_list"].run({ on = false })
    assert(not ns.RaidHelp.PartOn("list"))
end

function T.test_run_card_entry_carries_cds()
    local ns, C = setup(nil, "Awards", "RunCard")
    local e = ns.RunCard.Entry({ inst = 409, name = "X", when = 5, cds = { { spell = SW, name = "A", class = "WARRIOR", guild = true, n = 1 } } })
    assert(e.cds and e.cds[1].spell == SW)
end

-- F347 cauldron and feast tracker (Raid.lua R.Feast): who placed it, time left, a say line on a click
local FEAST_ID, CAULDRON_ID = 990001, 990002 -- probe ids injected by the test; the shipped list has none yet
local function feastSetup(o, ...)
    local ns, C = setup(o, ...)
    local F = ns.Raid.Feast
    _G.TorporSimDB.raidCds.parts.feast = true
    _G.C_Spell.GetSpellInfo = function(id) if id == 990003 then return { name = "Grand Feast of Testing" } end if id == 990004 then return { name = "Cauldron of Testing" } end end
    return ns, C, F
end
local function fcast(C, unit, id, guid) C.OnEvent("UNIT_SPELLCAST_SUCCEEDED", unit, guid or ("Cast-3-0-0-0-" .. id .. "-0000F"), id) end

function T.test_feast_cast_by_probe_id_shows_who_and_time_left()
    local ns, C, F = feastSetup()
    assert(F and F.AddProbe, "Raid.Feast exists")
    F.AddProbe("feast", FEAST_ID)
    fcast(C, "raid2", FEAST_ID)
    local a = F.Active()
    assert(#a == 1 and a[1].key == "feast", "one active feast")
    over.clock = 160 -- 60 s later
    local l = F.Lines(5)
    assert(#l == 1 and l[1].text:find("Brannoc", 1, true) and l[1].text:find("%d:%d%d"), l[1] and l[1].text)
    over.clock = 100 + 100000
    assert(#F.Active() == 0, "expired entries drop")
end

function T.test_feast_found_by_spell_name_when_id_not_in_list()
    local ns, C, F = feastSetup()
    fcast(C, "raid4", 990003)
    fcast(C, "raid3", 990004)
    local a = F.Active()
    assert(#a == 2, "two found by name, got " .. #a)
    fcast(C, "raid3", 12345) -- unrelated spell: ignored
    assert(#F.Active() == 2)
end

function T.test_feast_secret_spell_skipped_and_same_cast_once()
    local ns, C, F = feastSetup()
    F.AddProbe("feast", FEAST_ID)
    C.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "raid2", Mock.SECRET, Mock.SECRET)
    assert(#F.Active() == 0)
    fcast(C, "raid2", FEAST_ID, "Cast-3-0-0-0-990001-AAAA")
    fcast(C, "raid2", FEAST_ID, "Cast-3-0-0-0-990001-AAAA")
    assert(#F.Active() == 1, "same cast once")
end

function T.test_feast_off_does_nothing_and_active_is_bounded()
    local ns, C, F = feastSetup()
    F.AddProbe("feast", FEAST_ID)
    _G.TorporSimDB.raidCds.parts.feast = false
    fcast(C, "raid2", FEAST_ID)
    assert(#F.Active() == 0, "part off: ignored")
    _G.TorporSimDB.raidCds.parts.feast = true
    for i = 1, 25 do fcast(C, "raid2", FEAST_ID, "Cast-3-0-0-0-990001-" .. i) end
    assert(#F.Active() <= 10, "bounded, got " .. #F.Active())
end

function T.test_feast_line_is_in_the_cooldown_column_and_names_guild_only_on_wire()
    local ns, C, F = feastSetup(nil, "Json")
    F.AddProbe("cauldron", CAULDRON_ID)
    fcast(C, "raid4", CAULDRON_ID)
    local found
    for _, l in ipairs(C.Lines(14)) do if l.text:find("Glyn", 1, true) then found = true end end
    assert(found, "local column shows the real name")
    local st = F.Status()
    local js = ns.Json.encode(st)
    assert(not js:find("Glyn", 1, true), "status has no names: " .. js)
    assert(st.active == 1)
    assert(F.SayText():find("Non-guild Priest", 1, true) and not F.SayText():find("Glyn", 1, true), F.SayText())
end

function T.test_feast_say_needs_a_click_and_respects_lockdown()
    local ns, C, F = feastSetup()
    F.AddProbe("feast", FEAST_ID)
    local said = {}
    _G.SendChatMessage = function(t, ch) said[#said + 1] = { t, ch } end
    fcast(C, "raid2", FEAST_ID)
    assert(#said == 0, "never auto-sent")
    over.lockdown = true
    local ok, why = F.Say()
    assert(not ok and why == "locked" and #said == 0)
    over.lockdown = false
    over.combat = true
    assert(not F.Say() and #said == 0, "combat: refused")
    over.combat = false
    assert(F.Say() and #said == 1 and said[1][2] == "RAID" and said[1][1]:find("Brannoc", 1, true), said[1] and said[1][1])
    _G.TorporSimDB.raidCds.parts.feast = true
    F.Reset()
    assert(not F.Say(), "nothing to say")
end

function T.test_feast_tools_counts_only_and_say_is_prepare()
    local ns, C, F = feastSetup(nil, "Json", "Tools")
    local Tl = ns.Tools
    F.AddProbe("feast", FEAST_ID)
    fcast(C, "raid4", FEAST_ID)
    assert(Tl.reg["raid.feast"].kind == "read" and Tl.reg["raid.feast_say"].kind == "prepare")
    local js = ns.Json.encode(Tl.reg["raid.feast"].run({}))
    assert(not js:find("Glyn", 1, true) and js:find("active", 1, true), js)
    local p = Tl.reg["raid.feast_say"].run({})
    assert(type(p.click) == "function" and p.label)
end

return Mock.sandbox(T)
