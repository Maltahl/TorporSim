-- HealerMana.lua (F257, spec naowh-combat-hud.md "Healer mana"): healer detection, frozen sort, secret-safe share, drinking, coalescing.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local SEC = {}
local function boom() error("attempt to compare/arith a secret (mock)", 2) end
for _, k in ipairs({ "__lt", "__le", "__add", "__sub", "__mul", "__div", "__unm", "__concat", "__len" }) do SEC[k] = boom end
local function secret(v) return setmetatable({ v = v }, SEC) end
local function real(v) if getmetatable(v) == SEC then return rawget(v, "v") end return v end
local fake

local function fs()
    local f = {}
    function f:SetText(s) self.text = real(s); self.secretArg = getmetatable(s) == SEC end
    function f:SetFormattedText(fmt, ...)
        local a = { ... }
        self.secretArg = false
        for i = 1, select("#", ...) do if getmetatable(a[i]) == SEC then self.secretArg = true end; a[i] = real(a[i]) end
        self.text = string.format(fmt, unpack(a, 1, select("#", ...)))
    end
    function f:SetTextColor(r, g, b) self.color = { r, g, b } end
    local noop = function(s) return s end
    f.SetPoint, f.ClearAllPoints, f.Show, f.Hide = noop, noop, noop, noop
    return f
end
local function frame()
    local f = { scripts = {}, events = {} }
    function f:Hide() self.hidden = true end
    function f:Show() self.hidden = false end
    local noop = function(s) return s end
    for _, m in ipairs({ "SetSize", "SetPoint", "SetMovable", "EnableMouse", "RegisterForDrag", "StartMoving", "StopMovingOrSizing" }) do f[m] = noop end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:RegisterEvent(e) self.events[e] = true end
    function f:RegisterUnitEvent(e, u) self.events[e] = u end
    function f:UnregisterAllEvents() self.events = {}; self.dead = true end
    function f:CreateFontString() local s = fs(); fake.fontstrings[#fake.fontstrings + 1] = s; return s end
    return f
end

local function setup(units, over)
    Mock.reset()
    fake = { units = units or {}, combat = false, aurasSecret = false, fontstrings = {}, frames = {}, group = true }
    local function U(u) return fake.units[u] or {} end
    _G.GetTime = function() return 0 end
    _G.InCombatLockdown = function() return fake.combat end
    _G.issecretvalue = function(v) return getmetatable(v) == SEC end
    _G.IsInGroup = function() return fake.group end
    _G.IsInRaid = function() return fake.raid or false end
    _G.GetNumGroupMembers = function() return fake.n or 5 end
    _G.UnitExists = function(u) return fake.units[u] ~= nil end
    _G.UnitName = function(u) return U(u).name end
    _G.UnitClass = function(u) return U(u).class, U(u).class end
    _G.UnitGroupRolesAssigned = function(u) return U(u).role or "NONE" end
    _G.UnitPowerType = function(u) return U(u).ptype or 0, "MANA" end
    _G.UnitPowerPercent = function(u) fake.pct = (fake.pct or 0) + 1; local v = U(u).pct; if U(u).secret then return secret(v) end return v end
    _G.CurveConstants = { ScaleTo100 = {} }
    _G.C_Secrets = { ShouldAurasBeSecret = function() return fake.aurasSecret end }
    _G.C_Spell = { GetSpellName = function() return "Drink" end }
    _G.C_UnitAuras = { GetAuraDataBySpellName = function(u, name) if U(u).drinking and name == "Drink" then return { name = name } end return nil end }
    _G.CreateFrame = function() local f = frame(); fake.frames[#fake.frames + 1] = f; return f end
    _G.UIParent = frame()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Tools", "HealerMana")
    ns.Secrets = ns.Secrets or {}
    ns.Secrets.AtLeast = function(v, t) fake.reads = (fake.reads or 0) + 1; if fake.noReaders then return nil end return real(v) >= t end
    ns.Secrets.IsOn = function() return true end
    return ns.HealerMana, ns
end
local function party()
    return {
        party1 = { name = "Brannoc", class = "WARRIOR", role = "TANK", pct = 100 },
        party2 = { name = "Morrabelle", class = "PRIEST", role = "HEALER", pct = 80 },
        party3 = { name = "Ilvara", class = "MAGE", role = "DAMAGER", pct = 50 },
        party4 = { name = "Tessa", class = "DRUID", role = "NONE", pct = 20 },
    }
end

function T.test_healer_detection_role_or_class()
    local H = setup(party())
    assert(H.IsHealer("party2"), "role HEALER")
    assert(H.IsHealer("party4"), "no role + druid")
    assert(not H.IsHealer("party1") and not H.IsHealer("party3"))
    fake.units.party4.role = "DAMAGER"
    assert(not H.IsHealer("party4"), "an explicit other role beats the class")
    local h = H.Healers()
    assert(#h == 1 and h[1] == "party2", #h)
end

function T.test_sorted_by_share_while_plain()
    local u = party(); u.party4.role = "HEALER"
    local H = setup(u)
    local list = H.Healers()
    local shares = { party2 = 80, party4 = 20 }
    local o = H.Order(list, shares)
    assert(o[1] == "party2" and o[2] == "party4")
    shares = { party2 = 10, party4 = 20 }
    o = H.Order(list, shares)
    assert(o[1] == "party4", "re-sorted: " .. o[1])
end

function T.test_healer_sort_frozen_while_secret_newcomer_last()
    local u = party(); u.party4.role = "HEALER"
    local H = setup(u)
    H.Order({ "party2", "party4" }, { party2 = 10, party4 = 20 }) -- plain: party4 first
    local o = H.Order({ "party2", "party4", "party5" }, { party2 = secret(90), party4 = secret(5), party5 = secret(40) })
    assert(o[1] == "party4" and o[2] == "party2" and o[3] == "party5", table.concat(o, ","))
end

function T.test_secret_share_goes_to_formatted_text_untouched()
    local u = party(); u.party2.secret = true
    local H = setup(u)
    H.Cfg() -- defaults
    H.Redraw()
    local found
    for _, f in ipairs(fake.fontstrings) do if f.secretArg then found = f end end
    assert(found and found.text == "80%", "text from the secret share: " .. tostring(found and found.text))
end

function T.test_share_uses_percent_api_and_keeps_last_for_druid_form()
    local H = setup(party())
    assert(H.Share("party2") == 80)
    fake.units.party4.ptype = 3 -- cat form: energy
    fake.units.party4.pct = 0
    H.state.last.party4 = 33
    assert(H.Share("party4") == 33, "form keeps the last share")
end

function T.test_colours_plain_and_secret()
    local H = setup(party())
    assert(H.Level(90) == "ok" and H.Level(59) == "low" and H.Level(29) == "out" and H.Level(nil) == "unknown")
    assert(H.Level(secret(10)) == "out" and H.Level(secret(45)) == "low" and H.Level(secret(75)) == "ok")
    fake.noReaders = true
    assert(H.Level(secret(10)) == "unknown", "no reader: unknown, never a guess")
end

function T.test_drinking_last_answer_stands_when_auras_secret()
    local u = party(); u.party2.drinking = true
    local H = setup(u)
    assert(H.IsDrinking("party2") == true)
    fake.aurasSecret = true
    fake.units.party2.drinking = false
    assert(H.IsDrinking("party2") == true, "restricted: last answer stands")
    fake.aurasSecret = false
    assert(H.IsDrinking("party2") == false)
    assert(H.IsDrinking("party9") == false)
end

function T.test_events_coalesce_into_one_redraw()
    local u = party(); u.party4.role = "DAMAGER"
    local H = setup(u)
    H.Redraw(); fake.pct = 0
    H.Dirty(); H.Dirty(); H.Dirty()
    local fr
    for _, x in ipairs(fake.frames) do if x.scripts.OnUpdate then fr = x end end
    assert(fr, "an OnUpdate is armed while dirty")
    fr.scripts.OnUpdate(fr, 0.1); assert((fake.pct or 0) == 0, "not yet")
    fr.scripts.OnUpdate(fr, 0.2); assert(fake.pct == 1, "one redraw: " .. tostring(fake.pct))
    assert(fr.scripts.OnUpdate == nil, "no OnUpdate when idle")
end

function T.test_list_returns_after_hide_the_driver_is_never_hidden()
    local u = party(); u.party4.role = "DAMAGER"
    local H = setup(u)
    H.Redraw() -- in a group: the list frame exists and shows
    fake.group = false
    H.Redraw() -- solo: the list hides itself
    fake.group = true
    H.Dirty()
    local runner
    for _, x in ipairs(fake.frames) do if x.scripts.OnUpdate and not x.hidden then runner = x end end
    assert(runner, "an OnUpdate sits on a frame that is not hidden")
    runner.scripts.OnUpdate(runner, 1)
    local shown
    for _, f in ipairs(fake.fontstrings) do if f.text == "80%" then shown = true end end
    assert(shown, "the list came back")
end

function T.test_dirty_does_not_restart_the_wait_and_incl_me_in_raid()
    local u = party(); u.party4.role = "DAMAGER"
    u.player = { name = "Me", class = "PRIEST", role = "HEALER", pct = 90 }
    local H = setup(u)
    H.Dirty()
    local drv
    for _, x in ipairs(fake.frames) do if x.scripts.OnUpdate then drv = x end end
    drv.scripts.OnUpdate(drv, 0.2)
    H.Dirty() -- a burst event must not push the redraw out
    drv.scripts.OnUpdate(drv, 0.1)
    assert(drv.scripts.OnUpdate == nil, "redrawn on the first deadline")
    fake.raid, fake.n = true, 2
    u.raid1 = u.player
    _G.UnitIsUnit = function(a, b) return a == b or (a == "raid1" and b == "player") end
    H.SetOption("incl_me", true)
    local n = 0
    for _, x in ipairs(H.Units()) do if x == "player" or x == "raid1" then n = n + 1 end end
    assert(n == 1, "me once in a raid: " .. n)
    _G.UnitIsUnit = nil
end

function T.test_watchers_only_for_healers_unit_events()
    local u = party(); u.party4.role = "DAMAGER"
    local H = setup(u)
    H.Watch()
    local n = 0
    for u, w in pairs(H.state.watchers) do n = n + 1; assert(u == "party2"); assert(w.events.UNIT_POWER_UPDATE == "party2") end
    assert(n == 1)
    fake.units.party2.role = "DAMAGER"
    H.Watch()
    assert(next(H.state.watchers) == nil, "dropped when no longer a healer")
end

function T.test_off_and_group_gate()
    local H = setup(party())
    assert(H.Wanted())
    fake.group = false; assert(not H.Wanted(), "only in group")
    fake.group = true; assert(H.SetOption("on", false) and not H.Wanted())
    assert(H.SetOption("nope", true) == nil)
end

function T.test_john_tools_names_stay_home()
    local H, ns = setup(party())
    H.Redraw()
    assert(ns.Tools.reg["healermana.status"] and ns.Tools.reg["healermana.set_option"])
    local r = ns.Tools.reg["healermana.status"].run({})
    assert(r.healers[1].class == "PRIEST" and r.healers[1].pct == 80 and r.healers[1].name == nil)
    assert(ns.Tools.reg["healermana.set_option"].kind == "action")
end

-- the runner shares one global table: put back what setup() replaced so later test files see a clean client
local KEYS = { "GetTime", "InCombatLockdown", "issecretvalue", "IsInGroup", "IsInRaid", "GetNumGroupMembers", "UnitExists", "UnitName", "UnitClass",
    "UnitGroupRolesAssigned", "UnitPowerType", "UnitPowerPercent", "UnitIsUnit", "CurveConstants", "C_Secrets", "C_Spell", "C_UnitAuras", "CreateFrame", "UIParent",
    "TorporSimDB", "TorporSimCharDB", "TorporSim" }
for name, fn in pairs(T) do
    T[name] = function()
        local saved = {}
        for _, k in ipairs(KEYS) do saved[k] = _G[k] end
        local ok, err = pcall(fn)
        for _, k in ipairs(KEYS) do _G[k] = saved[k] end
        if not ok then error(err, 0) end
    end
end
return T
