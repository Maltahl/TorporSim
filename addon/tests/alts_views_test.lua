-- F359 tooltip "you own N on alts" by location (clean-room spec wow-forever-cleanroom/specs/alts-views.md 4.1 and section 7).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local DAY, NOW = 86400, 2000000000
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function texts(lines) local o = {}; for i, l in ipairs(lines) do o[i] = plain(l[1]) end; return o end

-- logged in as "Torpor-Realm" (Alliance); alts with items in every location, all seen 1 h ago
local function setup(chars)
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GameTooltip, _G.ItemRefTooltip, _G.TooltipDataProcessor = nil, nil, nil
    _G.TorporSimDB = { settings = {} }
    local ns = Mock.load("Json", "Settings", "Export", "Chars", "Tooltip", "Tools", "Alts")
    local t = NOW - 3600
    _G.TorporSimDB.chars = chars or {
        ["Torpor-Realm"] = { name = "Torpor", realm = "Realm", faction = "Alliance", seen = t, bags = { { 7717, 9 } } },
        ["Ann Smith-Realm"] = { name = "Ann", surname = "Smith", realm = "Realm", faction = "Alliance", seen = t, bags = { { 7717, 3 } }, bank = { { 7717, 10 } }, bankAt = t,
            loc = { mail = { { 7717, 5 } }, ah = { { 7717, 2 } } }, locAt = { mail = t, ah = t }, gear = { [16] = 7717 } },
        ["Bob-Realm"] = { name = "Bob", realm = "Realm", faction = "Alliance", seen = t, bank = { { 7717, 10 }, { 2589, 4 } }, bankAt = t },
        ["Cid-Other"] = { name = "Cid", realm = "Other", faction = "Horde", seen = t, bags = { { 7717, 6 } } },
    }
    return ns
end
local function line(ns, id) local l = ns.Tooltip.providers.alts(id or 7717, false); return l[1] and plain(l[1][1]) or nil end
local function full(ns, id) return texts(ns.Tooltip.providers.alts(id or 7717, true)) end

function T.test_tooltip_one_line_total_by_location()
    local ns = setup()
    -- current character excluded by default; bags 3+6, bank 10+10, mail 5, AH 2, worn 1
    eq(line(ns), "Alts: 37 (bags 9, bank 20, mail 5, AH 2, worn 1)")
    eq(#ns.Tooltip.providers.alts(7717, false), 1, "compact: one line")
    eq(line(ns, 2589), "Alts: 4 (bank 4)")
    eq(line(ns, 1), nil, "no alt has it: no line")
    -- the line lives in the compact budget now (weight 4: shown when there is room)
    local c = table.concat(texts(ns.Tooltip.Lines(7717, false, 3)), "\n")
    assert(c:find("Alts: 37", 1, true), c)
end

function T.test_tooltip_expanded_caps_at_four_plus_more()
    local t = NOW - 3600
    local chars = {}
    for i, n in ipairs({ "Ann", "Bob", "Cid", "Dan", "Eve", "Fay" }) do
        chars[n .. "-Realm"] = { name = n, realm = "Realm", seen = t, bags = { { 7717, 10 - i } } }
    end
    local ns = setup(chars)
    local l = full(ns)
    eq(#l, 6, table.concat(l, " | "))
    eq(l[1], "Alts: 39 (bags 39)")
    eq(l[2], "  Ann: bags 9")
    eq(l[5], "  Dan: bags 6")
    eq(l[6], "  +2 more")
end

function T.test_expanded_rows_by_location()
    local ns = setup()
    local l = full(ns)
    eq(l[2], "  Ann Smith: bags 3, bank 10, mail 5, AH 2, worn 1")
    eq(l[3], "  Bob: bank 10")
    eq(l[4], "  Cid: bags 6")
    eq(#l, 4)
end

function T.test_hidden_alt_never_counted()
    local ns = setup()
    _G.TorporSimDB.settings.hiddenAlts = { ["Ann Smith-Realm"] = true }
    eq(line(ns), "Alts: 16 (bags 6, bank 10)")
    -- the store's own flag (alts-datastore spec: chars[k].hidden) hides too
    _G.TorporSimDB.settings.hiddenAlts = nil
    _G.TorporSimDB.chars["Bob-Realm"].hidden = true
    eq(line(ns), "Alts: 27 (bags 9, bank 10, mail 5, AH 2, worn 1)", "entry.hidden")
end

function T.test_toggles_location_self_faction_realm()
    local ns = setup()
    local S = ns.Settings
    S.Set("tipAltsMail", false); S.Set("tipAltsAH", false); S.Set("tipAltsWorn", false)
    eq(line(ns), "Alts: 29 (bags 9, bank 20)")
    S.Set("tipAltsSelf", true)
    eq(line(ns), "Alts: 38 (bags 18, bank 20)", "current character counted when on")
    S.Set("tipAltsFaction", true)
    eq(line(ns), "Alts: 32 (bags 12, bank 20)", "same faction only")
    S.Set("tipAltsFaction", false); S.Set("tipAltsRealm", true)
    eq(line(ns), "Alts: 32 (bags 12, bank 20)", "same realm only")
end

function T.test_stale_age_shows_oldest_over_7_days()
    local ns = setup()
    _G.TorporSimDB.chars["Bob-Realm"].bankAt = NOW - 12 * DAY
    eq(line(ns), "Alts: 37 (bags 9, bank 20, mail 5, AH 2, worn 1), oldest 12 d")
    _G.TorporSimDB.chars["Bob-Realm"].bankAt = NOW - 6 * DAY
    eq(line(ns), "Alts: 37 (bags 9, bank 20, mail 5, AH 2, worn 1)", "6 days: no age")
end

function T.test_same_name_two_realms_shows_realm()
    local t = NOW - 3600
    local ns = setup({ ["Ann-Realm"] = { name = "Ann", realm = "Realm", seen = t, bags = { { 7717, 2 } } },
        ["Ann-Other"] = { name = "Ann", realm = "Other", seen = t, bags = { { 7717, 1 } } } })
    local l = full(ns)
    eq(l[2], "  Ann-Realm: bags 2")
    eq(l[3], "  Ann-Other: bags 1")
end

function T.test_john_tool_reads_options_never_counts()
    local ns = setup()
    local r = ns.Tools.Call("tooltip.alt_options", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.self, false); eq(r.r.mail, true); eq(r.r.worn, true); eq(r.r.ah, true); eq(r.r.faction, false); eq(r.r.realm, false)
    local s = ns.Json and ns.Json.encode and ns.Json.encode(r.r) or ""
    assert(not s:find("7717") and not s:find("Ann"), "no alt data in John's result: " .. s)
    -- the toggles are plain settings: John's settings.toggle can prepare a confirm button for each
    for _, k in ipairs({ "tipAltsSelf", "tipAltsWorn", "tipAltsMail", "tipAltsAH", "tipAltsFaction", "tipAltsRealm" }) do
        local found = false
        for _, c in ipairs(ns.Settings.CHECKS) do if c[1] == k then found = true end end
        assert(found, k .. " in the options panel")
    end
end

function T.test_role_gaps_empty_spec_is_unknown_not_dps()
    local t = NOW - 3600
    local ns = setup({ ["Torpor-Realm"] = { name = "Torpor", realm = "Realm", seen = t }, ["Ann Smith-Realm"] = { name = "Ann", surname = "Smith", realm = "Realm", seen = t, spec = "" } })
    local r = ns.Tools.Call("chars.role_gaps", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.unknown, 2); eq(r.r.dps, 0); eq(r.r.tank, 0)
    eq(#r.r.lowRole, 0, "unknown specs could be tanks or healers: no role is called missing")
end

-- F119: role / profession gaps of the player's own characters: counts and gap names only
function T.test_john_role_gaps_counts_only()
    local t = NOW - 3600
    local ns = setup({
        ["Torpor-Realm"] = { name = "Torpor", realm = "Realm", seen = t, spec = "Protection", profs = { { "Mining", 300, 300 } } },
        ["Ann Smith-Realm"] = { name = "Ann", surname = "Smith", realm = "Realm", seen = t, spec = "Fury", profs = { { "Mining", 300, 300 }, { "Alchemy", 5, 300 } } },
    })
    local r = ns.Tools.Call("chars.role_gaps", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.tank, 1); eq(r.r.healer, 0); eq(r.r.dps, 1); eq(r.r.profs.mining, 2); eq(r.r.profs.alchemy, nil, "skill 5 does not count")
    eq(r.r.unknown, 0)
    eq(r.r.lowRole[1], "healer"); eq(#r.r.missing, 9)
    local s = ns.Json.encode(r.r)
    assert(not s:find("Ann") and not s:find("Torpor"), "no character names: " .. s)
end

return T
