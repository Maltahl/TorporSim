-- 4.20: the static item tables (ns.ItemData, ns.ItemSets, ns.Instances) live in the Load-on-Demand addon TorporSim_Data.
-- TorporSim/Data.lua is the one accessor: the first read loads TorporSim_Data (never in combat), callers read ns.* as before.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DATA_DIR = Mock.addon_dir .. "/../TorporSim_Data"

local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local s = f:read("*a"); f:close(); return s end

-- a client: C_AddOns.LoadAddOn runs TorporSim_Data's TOC files; combat via InCombatLockdown
local function client(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimData = nil
    local st = { loads = 0, combat = o.combat or false }
    _G.InCombatLockdown = function() return st.combat end
    _G.C_AddOns = { LoadAddOn = function(name)
        st.loads = st.loads + 1
        if name ~= "TorporSim_Data" or o.missing then return false, "MISSING" end
        Mock.data(true)
        return true
    end }
    local ns = {}
    for _, f in ipairs({ "Compat", "Theme", "Data" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end -- not Mock.load: that preloads TorporSim_Data
    return ns, st
end

local function same(a, b, path)
    if type(a) ~= type(b) then error(path .. ": " .. type(a) .. " vs " .. type(b)) end
    if type(a) ~= "table" then if a ~= b then error(path .. ": " .. tostring(a) .. " vs " .. tostring(b)) end; return end
    for k, v in pairs(a) do same(v, b[k], path .. "." .. tostring(k)) end
    for k in pairs(b) do if a[k] == nil then error(path .. "." .. tostring(k) .. " missing") end end
end

function T.test_static_tables_live_in_the_lod_addon()
    local main = assert(read(Mock.addon_dir .. "/Data.lua"))
    assert(#main < 8192, "TorporSim/Data.lua is the accessor only, " .. #main .. " bytes")
    assert(not main:find("ns.ItemData = {", 1, true), "no item table in TorporSim/Data.lua")
    local toc = assert(read(DATA_DIR .. "/TorporSim_Data.toc"), "TorporSim_Data.toc")
    assert(toc:find("## Interface: 16001\n", 1, true) and toc:find("## LoadOnDemand: 1\n", 1, true) and toc:find("## Dependencies: TorporSim\n", 1, true), toc)
    assert(toc:find("\nData.lua\n", 1, true), toc)
    local mainToc = assert(read(Mock.addon_dir .. "/TorporSim.toc"))
    local icon = assert(mainToc:match("\n## IconTexture: ([^\n]+)\n"), "TorporSim.toc has an IconTexture")
    assert(toc:find("\n## IconTexture: " .. icon .. "\n", 1, true), "TorporSim_Data shows TorporSim's icon in the addon list, not a red ?")
    assert(mainToc:find("## OptionalDeps: [^\n]*TorporSim_Data") == nil, "TorporSim_Data depends on TorporSim, not the other way round")
    local data = assert(read(DATA_DIR .. "/Data.lua"))
    assert(data:find("Data derived from OneForAll by Smoergi (GPL-3.0-or-later), modified", 1, true), "the OneForAll credit stays with the data")
end

function T.test_first_read_loads_once_out_of_combat()
    local ns, st = client({ combat = true })
    assert(ns.ItemData == nil and ns.Instances == nil, "nothing in combat")
    assert(st.loads == 0, "never LoadAddOn in combat")
    st.combat = false
    assert(type(ns.ItemData) == "table" and #ns.ItemData > 1000)
    assert(ns.ItemSets[1]:find("^The Gladiator;") and ns.Instances[1581][1] == "The Deadmines")
    assert(st.loads == 1, "one load for all three tables: " .. st.loads)
    assert(rawget(ns, "ItemData") == ns.ItemData, "kept on ns after the first read")
end

function T.test_preloads_after_login_and_after_combat()
    local ns, st = client({ combat = true })
    _G.C_Timer = { After = function(_, fn) fn() end }
    local D = ns.DataAddon
    D.OnEvent("PLAYER_ENTERING_WORLD")
    assert(st.loads == 0 and rawget(ns, "ItemData") == nil)
    st.combat = false
    D.OnEvent("PLAYER_REGEN_ENABLED")
    assert(st.loads == 1 and rawget(ns, "ItemData") ~= nil, "loaded when combat ends")
    _G.C_Timer = nil
end

function T.test_missing_addon_tries_once_and_stays_nil()
    local ns, st = client({ missing = true })
    assert(ns.ItemData == nil and ns.ItemSets == nil and ns.Instances == nil)
    assert(st.loads == 1, "a missing TorporSim_Data is not retried on every read: " .. st.loads)
    assert(ns.Other == nil, "other keys stay plain nils")
end

-- updated during a session and /reload: the client only sees the new TorporSim_Data folder after a restart. Say so once in chat,
-- or the tracker, upgrades and dungeon cards vanish without a word.
function T.test_missing_addon_says_restart_once()
    local said, realprint = {}, print
    _G.print = function(s) said[#said + 1] = tostring(s) end
    local ns = client({ missing = true })
    local _ = ns.ItemData; _ = ns.Instances
    _G.print = realprint
    assert(#said == 1, "one chat line, got " .. #said)
    assert(said[1]:find("TorporSim_Data", 1, true) and said[1]:find("restart", 1, true), said[1])
end

-- a test or caller that sets a table keeps it (rawset wins over the accessor)
function T.test_assigned_tables_win()
    local ns = client()
    ns.ItemData = { "1;head;1;cloth;;;;" }
    assert(#ns.ItemData == 1)
end

-- the move changes no row: every table equals 4.19.0's Data.lua, less the GM-only items dropped from items.json since 4.20 (tools/extract.mjs GM_ITEMS)
local GM = { ["8708"] = true, ["12947"] = true, ["13262"] = true, ["17142"] = true }
function T.test_nothing_lost_since_4_19_but_the_excluded_raids()
    local p = io.popen('git -C "' .. Mock.addon_dir .. '" show v4.19.0:addon/TorporSim/Data.lua 2>/dev/null')
    local old = p and p:read("*a"); if p then p:close() end
    if not old or #old < 1000 then print("skip: no v4.19.0 tag here"); return end
    local ref = {}
    assert(loadstring(old))("TorporSim", ref)
    -- owner's ruling 2026-12-11 (site/excluded.js): the five unconfirmed raids' rows, items and instances are gone; GM-only items too
    local RAID = { "Molten Core", "Blackwing Lair", "Zul'?Gurub", "Ahn'?Qiraj" }
    local GONE, ex = {}, read(Mock.addon_dir .. "/../../site/excluded.js") or "" -- their items by id (EXCLUDED_ITEMS: raid-only drops and raid-token rewards)
    for id in (ex:match("EXCLUDED_ITEMS = new Set%(%[([%d,]*)%]%)") or ""):gmatch("%d+") do GONE[tonumber(id)] = true end
    assert(next(GONE), "read EXCLUDED_ITEMS from site/excluded.js")
    local function theirs(v) if type(v) ~= "string" then return false end for _, p in ipairs(RAID) do if v:find(p) then return true end end return false end
    local kept = {}
    for _, v in ipairs(ref.ItemData or {}) do if not (theirs(v) or GONE[tonumber(v:match("^(%d+);") or 0) or 0] or GM[v:match("^(%d+);")]) then kept[#kept + 1] = v end end
    ref.ItemData = kept
    for k, v in pairs(ref.Instances or {}) do if type(v) == "table" and theirs(v[1]) then ref.Instances[k] = nil end end
    local ns = client()
    -- 4.20 raid loot (tools/raid-loot.mjs) regenerates the tables on purpose: OneForAll 6.14 texts, the Forever raids added, the excluded
    -- raids (MC, BWL, ZG, AQ20, AQ40: owner's ruling 2026-12-11; Naxxramas: 2026-12-12) and the items only they give removed. So the LOD move is checked as
    -- "nothing else lost": every 4.19 instance but the excluded raids is there, and at least 95 % of the 4.19 item ids (2026-12-11: the
    -- 336 gone are 196 items only excluded raids drop + 140 zoneless raid-only gear such as AQ quest rewards, site/sim-pool.js rule;
    -- 2026-12-12: 113 more, every one Naxxramas-only, so at least 95 %).
    -- ponytail: a share, not a list of the removed ids; tighten to an exact list if a regeneration ever drops open-content items
    local EXCLUDED = { [2717] = true, [2677] = true, [1977] = true, [3429] = true, [3428] = true, [3456] = true } -- 3456 Naxxramas
    for z in pairs(ref.Instances) do assert(EXCLUDED[z] or ns.Instances[z], "instance " .. z .. " lost") end
    for z in pairs(EXCLUDED) do assert(not ns.Instances[z], "excluded raid " .. z .. " still in Data.lua") end
    local have, n, kept = {}, 0, 0
    for _, row in ipairs(ns.ItemData) do have[row:match("^(%d+);")] = true end
    for _, row in ipairs(ref.ItemData) do n = n + 1; if have[row:match("^(%d+);")] then kept = kept + 1 end end
    assert(kept / n >= 0.95, string.format("%d of %d 4.19 items kept", kept, n))
end

-- Level.DB built while the data is not loaded (in combat) is not cached empty
function T.test_level_db_waits_for_the_data()
    local ns, st = client({ combat = true })
    for _, f in ipairs({ "Json", "Export", "Track", "Import", "Wanted", "Panels", "Level" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    assert(next(ns.Level.DB("shaman")) == nil)
    assert(ns.Level.CanEverUse(2041) == nil)
    st.combat = false
    local rec = ns.Level.DB("shaman")[2041]
    assert(rec and rec.lvl == 14, "built once the data is there")
end

-- 4.21 P1.3: the public floor fallback ships in TorporSim_Data: GD.Floors() serves these when TorporSim_Guild is not
-- installed, so floor maps and boss pins render on public installs. Compact: floor names + uiMapIDs + boss pins, no tiles, no routes.
function T.test_public_floor_fallback_in_the_data()
    local ns, st = client()
    local f = ns.Floors -- the lazy accessor (KEYS) loads TorporSim_Data on first read
    assert(type(f) == "table", "the fallback table ships in Data.lua")
    assert(f.Deadmines and f.Deadmines.f and f.Deadmines.f[1].n and f.Deadmines.f[1].u, "Deadmines floor name + uiMapID")
    assert(f.Deadmines.f[1].t == nil, "no borrowed tiles in the public table")
    assert(f.Deadmines.p and #f.Deadmines.p > 0, "boss pins ride along")
    assert(f.Stratholme and f.Stratholme.f, "the Classic dungeons are in (one floor count used to hide them)")
    assert(#f.Deadmines.f == 2 and f.Deadmines.p[1][2] == 1, "two floors, pins name theirs")
    for _, bad in ipairs({ "Naxxramas", "Molten Core", "Blackwing Lair", "Zul'Gurub", "Ahn'Qiraj" }) do
        assert(f[bad] == nil, "excluded raid " .. bad .. " in the fallback")
    end
end

return T
