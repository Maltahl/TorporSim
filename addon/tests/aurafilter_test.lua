-- AuraFilter.lua (F369): Plater-style aura groups on the client's aura containers (plater-auras.md s4, 4b, PATTERNS 10.9).
-- Group strings per row and direction, '!' disjointness, the pooled container sets (built in 100 ms slices, enabled last,
-- surplus disabled), dispel-glow and bar-colour aura slots, the Lua path without containers, the secret split and John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local fake

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function has(list, s) for _, v in ipairs(list or {}) do if v == s then return true end end return false end

-- a frame that records every method call; containers also keep their groups and slots
local function frame(kind)
    local f = { kind = kind, log = {}, groups = {}, slots = {}, points = {} }
    return setmetatable(f, { __index = function(t, k)
        return function(self, ...)
            t.log[#t.log + 1] = { k, ... }
            if k == "SetPoint" or k == "SetAllPoints" then t.points[#t.points + 1] = { k, ... } end
            if k == "CreateTexture" or k == "CreateMaskTexture" or k == "CreateAnimationGroup" or k == "CreateAnimation" then return frame(k) end
            if k == "GetHeight" or k == "GetWidth" then return 10 end
        end
    end })
end
local function container()
    local c = frame("AuraContainer")
    function c:AddAuraGroup(key, opts) self.groups[key] = { opts = opts, n = #self.log }; self.log[#self.log + 1] = { "AddAuraGroup", key } end
    function c:AddAuraSlot(key, opts)
        self.slots[#self.slots + 1] = { key = key, opts = opts }
        self.log[#self.log + 1] = { "AddAuraSlot", key }
        local sf = frame("slot")
        if opts.initialize then opts.initialize(sf) end
        self.slots[#self.slots].frame = sf
    end
    fake.containers[#fake.containers + 1] = c
    return c
end

local function setup(over)
    over = over or {}
    Mock.reset()
    _G.print = function() end
    fake = { containers = {}, ms = 0, combat = false, auras = {}, important = {}, secrecy = {} }
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return fake.combat end
    _G.debugprofilestop = function() return fake.ms end
    _G.UIParent = frame("UIParent")
    _G.C_AddOns = { LoadAddOn = function() return true end }
    _G.C_XMLUtil = { GetTemplateInfo = function(t) if t == "CustomAuraContainerTemplate" and not over.noContainers then return { type = "Frame" } end end }
    _G.CreateFrame = function(kind, _, _, template)
        if kind == "AuraContainer" then assert(template == "CustomAuraContainerTemplate"); fake.ms = fake.ms + (over.buildMs or 0); return container() end
        local f = frame(kind); f.template = template; return f
    end
    _G.C_UnitAuras = { GetAuraDataByIndex = function(unit, i, filter)
        local n = 0
        for _, a in ipairs(fake.auras) do
            local helpful = a.helpful and true or false
            if (filter:find("HELPFUL") and helpful) or (filter:find("HARMFUL") and not helpful) then
                if (not filter:find("PLAYER") or a.isFromPlayerOrPlayerPet) and (not filter:find("RAID") or a.raid) then n = n + 1; if n == i then return a end end
            end
        end
    end, AuraIsBigDefensive = function(id) return id == 642 end }
    _G.C_Spell = { IsSpellImportant = function(id) return fake.important[id] or false end }
    _G.C_Secrets = { GetSpellAuraSecrecy = function(id) return fake.secrecy[id] or 0 end }
    _G.UnitClass = function() return "Mage", over.class or "MAGE" end
    local data = { meta = { build = "x" }, auras = { cats = { "stun", "incapacitate", "root", "enrage" }, f = { [853] = 1, [118] = 2 }, n = { [853] = "Hammer of Justice" } } }
    _G.TorporSimGuildData = data
    _G.C_AddOns.DoesAddOnExist = function() return true end
    local ns = Mock.load("Json", "Settings", "Tools", "GuildData", "AuraFilter")
    return ns.AuraFilter, ns
end

local function byRow(groups, row) local out = {}; for _, g in ipairs(groups) do if g.row == row then out[#out + 1] = g end end; return out end
local function filters(groups) local out = {}; for _, g in ipairs(groups) do out[#out + 1] = g.filter end; return out end

---------------------------------------------------------------- group strings
function T.test_groups_disjoint_cc_in_row_s()
    local AF = setup()
    local gs = AF.Groups("enemyNpc", true)
    local s, a = byRow(gs, "S"), byRow(gs, "A")
    eq(s[1].filter, "HARMFUL|CROWD_CONTROL", "CC is row S by default")
    assert(#a >= 1)
    for _, g in ipairs(a) do assert(g.filter:find("!CROWD_CONTROL", 1, true), "row A group carries !CROWD_CONTROL: " .. g.filter) end
end

function T.test_as_blizzard_two_groups()
    local AF = setup()
    local a = byRow(AF.Groups("enemyNpc", true), "A")
    eq(#a, 2, "as Blizzard is two groups")
    eq(a[1].filter, "HARMFUL|PLAYER|IMPORTANT|!CROWD_CONTROL")
    eq(a[2].filter, "HARMFUL|PLAYER|!IMPORTANT|!CROWD_CONTROL")
    assert(a[1].cand.nameplateShowPersonal == true and a[2].cand.nameplateShowPersonal == true)
end

function T.test_mine_mode_and_raid_debuffs()
    local AF = setup()
    AF.SetKind("enemyNpc", { a = "mine", raid = true })
    local a = filters(byRow(AF.Groups("enemyNpc", true), "A"))
    eq(a[1], "HARMFUL|PLAYER|!CROWD_CONTROL")
    eq(a[2], "HARMFUL|RAID_IN_COMBAT|!PLAYER|!CROWD_CONTROL", "raid debuffs never repeat mine")
end

function T.test_row_s_categories_negate_earlier_ones_and_row_b_negates_s()
    local AF = setup()
    AF.SetKind("enemyNpc", { b = "blizzard", s = { cc = true, bigdef = true, extdef = true, enrage = true } })
    local gs = AF.Groups("enemyNpc", true)
    local s, b = byRow(gs, "S"), byRow(gs, "B")
    eq(s[2].filter, "HELPFUL|BIG_DEFENSIVE")
    eq(s[3].filter, "HELPFUL|EXTERNAL_DEFENSIVE|!BIG_DEFENSIVE")
    eq(s[4].filter, "HELPFUL|!BIG_DEFENSIVE|!EXTERNAL_DEFENSIVE")
    assert(has(s[4].cand.includeDispelTypes, "Enrage"))
    eq(b[1].filter, "HELPFUL|INCLUDE_NAME_PLATE_ONLY|!BIG_DEFENSIVE|!EXTERNAL_DEFENSIVE")
    eq(b[1].cand.isStealable, true); eq(b[2].cand.isStealable, false)
    eq(b[2].filter, "HELPFUL|IMPORTANT|!BIG_DEFENSIVE|!EXTERNAL_DEFENSIVE")
    assert(has(b[1].cand.excludeDispelTypes, "Enrage"), "enrage has its own group")
end

function T.test_lists_blacklist_tracklist_special()
    local AF = setup()
    AF.ListAdd("black", 100); AF.ListAdd("track", 200); AF.ListAdd("special", 300); AF.ListAdd("specialMine", 400)
    local gs = AF.Groups("enemyNpc", true)
    local s, a = byRow(gs, "S"), byRow(gs, "A")
    eq(a[1].filter, "HARMFUL"); assert(has(a[1].cand.includeSpellIDs, 200), "tracklist group first in row A")
    local special, mine
    for _, g in ipairs(s) do
        if g.cand.includeSpellIDs and has(g.cand.includeSpellIDs, 300) then special = g end
        if g.cand.includeSpellIDs and has(g.cand.includeSpellIDs, 400) then mine = g end
    end
    eq(special and special.filter, "HARMFUL"); eq(mine and mine.filter, "HARMFUL|PLAYER")
    for _, g in ipairs(a) do if g ~= a[1] then for _, id in ipairs({ 100, 200, 300, 400 }) do assert(has(g.cand.excludeSpellIDs, id), g.filter .. " excludes " .. id) end end end
    assert(has(a[1].cand.excludeSpellIDs, 100), "the blacklist wins over the tracklist")
    assert(AF.ListAdd("black", 0) == nil and AF.ListAdd("nope", 5) == nil, "bad id / list refused")
    AF.LIST_MAX = 2
    assert(AF.ListAdd("track", 201) and AF.ListAdd("track", 202) == nil, "lists are capped")
    AF.ListRemove("track", 201)
    AF.ListRemove("black", 100)
    assert(not has(byRow(AF.Groups("enemyNpc", true), "A")[2].cand.excludeSpellIDs, 100))
end

function T.test_manual_mode_lists_only()
    local AF = setup()
    AF.SetKind("enemyNpc", { mode = "manual", b = "all" })
    eq(#AF.Groups("enemyNpc", true), 0, "manual with empty lists: nothing")
    AF.ListAdd("track", 200); AF.ListAdd("special", 300)
    local gs = AF.Groups("enemyNpc", true)
    eq(#gs, 2)
    for _, g in ipairs(gs) do assert(g.cand.includeSpellIDs, "only include groups") end
end

function T.test_friendly_swaps_direction()
    local AF = setup()
    local gs = AF.Groups("party", false)
    local a, b = filters(byRow(gs, "A")), filters(byRow(gs, "B"))
    eq(a[1], "HARMFUL|RAID_PLAYER_DISPELLABLE|!CROWD_CONTROL", "dispellable debuffs on friends first")
    eq(a[2], "HARMFUL|RAID_IN_COMBAT|!RAID_PLAYER_DISPELLABLE|!CROWD_CONTROL")
    eq(b[1], "HELPFUL|PLAYER")
    AF.ListAdd("track", 200)
    eq(byRow(AF.Groups("party", false), "B")[1].filter, "HELPFUL", "tracklist targets buffs on friends")
end

function T.test_filter_tokens_validated()
    local AF = setup()
    eq(AF.Filter({ "HARMFUL", "PLAYER", "!IMPORTANT" }), "HARMFUL|PLAYER|!IMPORTANT")
    assert(AF.Filter({ "HARMFUL", "BOGUS" }) == nil, "unknown token refused")
    for _, g in ipairs(AF.Groups("enemyPlayer", true)) do assert(AF.Filter(AF.Split(g.filter)) == g.filter, g.filter) end
end

---------------------------------------------------------------- containers
function T.test_pool_prebuilt_in_100ms_slices()
    local AF = setup({ buildMs = 40 })
    AF.Prebuild(6)
    local first = AF.Built()
    assert(first >= 1 and first < 6, "one slice stops at 100 ms, built " .. first)
    AF.Step(); assert(AF.Built() > first, "resumes next frame")
    for _ = 1, 10 do AF.Step() end
    eq(AF.Built(), 6)
    fake.combat = true
    AF.Prebuild(8); AF.Step(); eq(AF.Built(), 6, "no building in combat")
end

function T.test_acquire_enables_last_and_disables_surplus()
    local AF = setup()
    AF.Prebuild(1); for _ = 1, 5 do AF.Step() end
    local set = AF.Acquire(frame("plate"), "nameplate1", "enemyNpc", true)
    assert(set and set.A and set.B and set.S)
    local c = set.A
    local want = byRow(AF.Groups("enemyNpc", true), "A")
    local seenEnable, start = {}, nil
    for i, l in ipairs(c.log) do if l[1] == "SetParent" and not start then start = i end end
    assert(start, "re-parented on acquire")
    for i = start, #c.log do
        local l = c.log[i]
        local m, key = l[1], l[2]
        if m == "SetAuraGroupEnabled" then seenEnable[key] = l[3] end
        if (m == "SetAuraGroupFilterString" or m == "SetAuraGroupCandidateFilters" or m == "SetAuraGroupMaxCount") and seenEnable[key] ~= nil then
            error(m .. " after enabling " .. key)
        end
        if m == "SetAuraGroupFilterString" and key == "g1" then eq(l[3], want[1].filter) end
    end
    eq(seenEnable.g1, true); eq(seenEnable.g2, true)
    local n = 0; for _ in pairs(c.groups) do n = n + 1 end
    assert(n > #want, "pre-sized past this kind's need")
    eq(seenEnable["g" .. (#want + 1)], false, "surplus disabled, never removed")
    local last = c.log[#c.log]
    eq(last[1], "SetEnabled", "container enabled after its groups");
    local unitAt
    for i, l in ipairs(c.log) do if l[1] == "SetUnit" then unitAt = i; eq(l[2], "nameplate1") end end
    assert(unitAt, "SetUnit")
    AF.Release(set)
    eq(AF.Free(), 1, "back to the pool")
    assert(AF.Acquire(frame("plate"), "nameplate2", "enemyNpc", true) == set, "reused, not rebuilt")
end

function T.test_no_containers_means_lua_path()
    local AF = setup({ noContainers = true })
    eq(AF.HasContainers(), false)
    AF.Prebuild(3); AF.Step(); eq(AF.Built(), 0)
    assert(AF.Acquire(frame("plate"), "target", "target", true) == nil)
    eq(#fake.containers, 0, "no container ever created")
end

---------------------------------------------------------------- aura slots
function T.test_dispel_glow_two_slots_built_in_initialize()
    local AF = setup()
    local bar = frame("bar")
    local c = AF.DispelGlow(bar, true)
    eq(#c.slots, 2)
    eq(c.slots[1].opts.filter, "HELPFUL|RAID_PLAYER_DISPELLABLE")
    assert(has(c.slots[1].opts.candidateFilters.excludeDispelTypes, "Enrage"))
    assert(has(c.slots[2].opts.candidateFilters.includeDispelTypes, "Enrage"))
    local sf = c.slots[1].frame
    local calls = {}
    for _, l in ipairs(sf.log) do calls[l[1]] = l end
    assert(calls.EnableMouse and calls.EnableMouse[2] == false, "mouse off")
    assert(calls.SetCollapsesLayout and calls.SetCollapsesLayout[2] == true, "collapses when hidden")
    assert(calls.CreateTexture and calls.CreateAnimationGroup, "art built inside initialize")
    eq(AF.DispelGlow(frame("bar"), false).slots[1].opts.filter, "HARMFUL|RAID_PLAYER_DISPELLABLE", "friends: debuffs")
    fake.combat = true
    local c2 = AF.DispelGlow(frame("bar"), true)
    for _, l in ipairs(c2.slots[1].frame.log) do assert(l[1] ~= "SetCollapsesLayout", "protected: never in combat") end
end

function T.test_bar_colours_layout_as_logic()
    local AF = setup()
    local bar = frame("bar")
    local c = AF.BarColours(bar, { { spell = 980, r = 1, g = 0, b = 1 }, { spell = 172, r = 0, g = 1, b = 0 } }, true)
    eq(#c.slots, 2)
    eq(c.slots[1].opts.filter, "HARMFUL|PLAYER")
    assert(has(c.slots[1].opts.candidateFilters.includeSpellIDs, 980))
    local s1, s2 = c.slots[1].frame, c.slots[2].frame
    -- slot 2 stands on a foot that stands on slot 1's top: a shown slot 1 lifts slot 2 off the bar
    local foot2 = s2.points[1][3]
    assert(foot2 and foot2.template == "DisableUntrustedLayoutScriptsTemplate", "slot stands on a foot frame")
    local footOnS1
    for _, p in ipairs(foot2.points) do if p[3] == s1 then footOnS1 = true end end
    assert(footOnS1, "foot 2 on top of slot 1")
    -- each colour texture is masked by a mask laid over its own slot frame
    local masks = 0
    for _, l in ipairs(bar.log) do if l[1] == "CreateMaskTexture" then masks = masks + 1 end end
    eq(masks, 2)
    assert(c.colours[1].mask.points[1][2] == s1, "mask 1 covers slot 1's frame")
    -- a changed list re-targets slots, never removes them
    AF.BarColours(bar, { { spell = 172, r = 0, g = 1, b = 0 } }, true)
    eq(#c.slots, 2, "slots only added")
end

function T.test_kind_copy_never_touches_defaults()
    local AF = setup()
    -- a Settings toggle reads, edits and writes back: other kinds must keep the default (CC only)
    local s = AF.Kind("enemyNpc").s
    s.bigdef = true
    AF.SetKind("enemyNpc", { s = s })
    assert(not AF.Kind("friendly").s.bigdef, "default row S categories leaked into another kind")
    assert(AF.Kind("enemyNpc").s.bigdef, "own kind keeps the edit")
end

---------------------------------------------------------------- Lua path (no containers)
function T.test_scan_without_containers()
    local AF = setup({ noContainers = true })
    fake.auras = {
        { auraInstanceID = 1, spellId = 853, expirationTime = 20 },                                  -- CC (data pack: stun) -> S
        { auraInstanceID = 2, spellId = 5, mine = true, expirationTime = 30 },                       -- mine, not important -> A (2nd group)
        { auraInstanceID = 3, spellId = 6, mine = true, expirationTime = 50 },                       -- mine, important -> A (1st)
        { auraInstanceID = 4, spellId = 100, mine = true, expirationTime = 10 },                     -- blacklisted
        { auraInstanceID = 6, spellId = 8, mine = true, expirationTime = 10, personal = false },    -- not on Blizzard's plate set
        { auraInstanceID = 5, spellId = Mock.SECRET, mine = true, expirationTime = 1 },              -- secret: cannot be judged in Lua
    }
    for _, a in ipairs(fake.auras) do a.isFromPlayerOrPlayerPet = a.mine; a.nameplateShowPersonal = a.mine and a.personal ~= false end
    fake.important[6] = true
    AF.ListAdd("black", 100)
    local out = AF.Scan("target", "enemyNpc", true)
    eq(#out.S, 1); eq(out.S[1].auraInstanceID, 1)
    eq(#out.A, 2); eq(out.A[1].auraInstanceID, 3, "important group first"); eq(out.A[2].auraInstanceID, 2)
    eq(out.B and #out.B or 0, 0)
    assert(AF.Scan("target", "enemyNpc", true) == out, "row tables reused")
end

function T.test_scan_dispellable_by_class()
    local AF = setup({ noContainers = true, class = "MAGE" })
    fake.auras = { { auraInstanceID = 1, spellId = 7, dispelName = "Curse", expirationTime = 9 } }
    eq(#AF.Scan("party1", "party", false).A, 1, "a mage removes curses")
    AF = setup({ noContainers = true, class = "WARRIOR" })
    fake.auras = { { auraInstanceID = 1, spellId = 7, dispelName = "Curse", expirationTime = 9 } }
    eq(#AF.Scan("party1", "party", false).A, 0, "a warrior does not (and it is not RAID_IN_COMBAT-listed in Lua)")
end

function T.test_secret_split()
    local AF = setup()
    fake.secrecy = { [118] = 0, [500] = 2 }
    local never, maybe = AF.SecretSplit({ 118, 500 })
    eq(#never, 0); eq(#maybe, 2, "secrecy 0 is not NeverSecret")
    fake.secrecy = { [118] = 2 }
    AF.NEVER_SECRET = 2
    never, maybe = AF.SecretSplit({ 118, 500 })
    eq(never[1], 118); eq(maybe[1], 500)
end

function T.test_dump_lines_probe_tokens()
    local AF = setup()
    local lines = AF.DumpLines()
    assert(lines[1]:find("template: true", 1, true), lines[1])
    assert(lines[2]:find("CROWD_CONTROL", 1, true) and lines[2]:find("^tokens ok"), lines[2])
end

---------------------------------------------------------------- John tools (F300)
function T.test_john_tools()
    local AF, ns = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "auras.groups", "auras.state", "auras.list_add", "auras.list_remove", "auras.set_mode" }) do
        assert(TL.reg[n], n .. " registered"); assert(not TL.ProtectedName(n), n .. " is not protected")
    end
    local res = TL.Call("auras.groups", { kind = "enemyNpc" })
    assert(res.ok and res.r[1].f == "HARMFUL|CROWD_CONTROL" and res.r[1].r == "S", tostring(res.err))
    assert(TL.Call("auras.list_add", { list = "black", spell = 100 }).ok and has(AF.List("black"), 100))
    assert(TL.Call("auras.list_remove", { list = "black", spell = 100 }).ok and not has(AF.List("black"), 100))
    assert(TL.Call("auras.set_mode", { kind = "enemyNpc", mode = "manual" }).ok and AF.Kind("enemyNpc").mode == "manual")
    local st = TL.Call("auras.state", {}).r
    eq(st.containers, true)
end

return T
