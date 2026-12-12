-- Layer.lua (F051): layer hint from creature GUID field 5, pinning, invalidation, the "changed layer" note, the guild beacon (Comm
-- kind "L"), "same layer" in the call banner and map tooltip, and the ask-for-invite / summon / portal whisper (edit box only).
-- Spec: wow-forever-cleanroom/specs/world-buff-layer-timers.md §4.10-14 + §6. Units, GUIDs, timers and the roster are fakes.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local G1, G2, G3 = "Creature-0-1234-0-5678-448-93B8CB1C46", "Creature-0-1234-0-9999-449-00AA11BB22", "Creature-0-1234-0-5678-450-00CC33DD44"
local function setup(opts)
    opts = opts or {}
    local ns = F.setup()
    F.units, F.timers, F.opened, F.map = {}, {}, {}, opts.map or 1429
    _G.issecretvalue = function(v) return rawequal(v, F.Mock.SECRET) end
    _G.UnitExists = function(u) return F.units[u] ~= nil end
    _G.UnitIsPlayer = function(u) return (F.units[u] or {}).player == true end
    _G.UnitPlayerControlled = function(u) return (F.units[u] or {}).pet == true end
    _G.UnitGUID = function(u) return (F.units[u] or {}).guid end
    _G.C_Map = { GetBestMapForUnit = function(u) if u == "player" then return F.map end; return (F.units[u] or {}).map end,
        GetMapInfo = function(m) return { name = "Zone " .. m } end }
    _G.C_Timer = { After = function(s, fn) F.timers[#F.timers + 1] = { at = F.clock + s, fn = fn } end }
    _G.ChatFrame_OpenChat = function(text) F.opened[#F.opened + 1] = text end
    -- roster: name, rank, rankIndex, level, class, zone, note, officernote, online, status, classFile
    F.roster = opts.roster or {
        { "Me-Realm", "R", 2, 60, "Shaman", "Elwynn Forest", "", "", true, 0, "SHAMAN" },
        { "Lock-Realm", "R", 2, 30, "Warlock", "Ironforge", "", "", true, 0, "WARLOCK" },
        { "Lock2-Realm", "R", 2, 45, "Warlock", "Zone 1453", "", "", true, 0, "WARLOCK" },
        { "Mage-Realm", "R", 2, 50, "Mage", "Ironforge", "", "", true, 0, "MAGE" },
        { "Alice-Realm", "R", 1, 60, "Warrior", "Elwynn Forest", "", "", true, 0, "WARRIOR" },
    }
    F.members = {}
    for i, r in ipairs(F.roster) do F.members[i] = r[1] end
    _G.GetGuildRosterInfo = function(i) local r = F.roster[i]; if r then return unpack(r) end end
    _G.GetGuildInfo = function() return "Guild", "Rank", 0 end
    _G.PlaySound = function() end
    ns.Comm.RefreshRoster()
    ns.Consent.Set("position", true); ns.Consent.Set("net", true)
    assert(loadfile(F.Mock.addon_dir .. "/Positions.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/Calls.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/Layer.lua"))("TorporSim", ns)
    return ns, ns.Layer
end
local function mob(unit, guid, extra) local u = { guid = guid }; for k, v in pairs(extra or {}) do u[k] = v end; F.units[unit] = u end
local function advance(s) -- run due one-shot timers in order
    F.clock = F.clock + s
    local due = {}
    for i = #F.timers, 1, -1 do if F.timers[i].at <= F.clock then table.insert(due, 1, table.remove(F.timers, i)) end end
    for _, t in ipairs(due) do t.fn() end
end
local function notes() local n = 0; for _, p in ipairs(F.printed) do if p:find("changed layer", 1, true) then n = n + 1 end end; return n end

function T.test_guid_parse_hex_spawn_and_rejects()
    local _, L = setup()
    eq(L.ParseGUID(G1), "5678"); eq(type(L.ParseGUID(G1)), "string", "kept as a string")
    eq(L.ParseGUID("Vehicle-0-1234-0-4242-448-0A"), "4242")
    eq(L.ParseGUID("Creature-0-1234-0-0-448-93B8CB1C46"), nil, "zero field")
    eq(L.ParseGUID("Creature-0-1234-0-5678-448-ZZ"), nil, "spawn not hex")
    eq(L.ParseGUID("Player-1234-0ABCDEF0"), nil, "player")
    eq(L.ParseGUID("Pet-0-1234-0-5678-448-93B8CB1C46"), nil, "pet kind")
    eq(L.ParseGUID(F.Mock.SECRET), nil, "secret"); eq(L.ParseGUID(nil), nil)
end

function T.test_sample_rejects_players_pets_and_other_zones()
    local _, L = setup()
    mob("target", G1, { pet = true }); L.Sample("target"); eq(L.Fresh(), nil, "pet")
    mob("target", G1, { player = true }); L.Sample("target"); eq(L.Fresh(), nil, "player")
    mob("target", G1, { map = 1400 }); L.Sample("target"); eq(L.Fresh(), nil, "creature over a border")
    mob("target", F.Mock.SECRET); L.Sample("target"); eq(L.Fresh(), nil, "secret guid")
    F.map = nil; mob("target", G1); L.Sample("target"); eq(L.Fresh(), nil, "player zone unknown")
    F.map = 1429; mob("target", G1); L.Sample("target"); eq(L.Fresh(), "5678", "nil unit map is normal on Forever")
end

function T.test_first_sample_pins()
    local _, L = setup()
    mob("target", G1); L.Sample("target")
    mob("mouseover", G2); L.Sample("mouseover")
    eq(L.Fresh(), "5678", "a different value is not evidence of a move")
    mob("mouseover", G3); L.Sample("mouseover")
    eq(L.state.n, 2, "one vote per creature, the same value confirms")
end

function T.test_zone_change_clears_and_rereads()
    local _, L = setup()
    mob("target", G1); L.Sample("target"); eq(L.Fresh(), "5678")
    L.OnEvent("ZONE_CHANGED_NEW_AREA")
    eq(L.Fresh(), nil, "cleared")
    advance(2); L.Sample("target"); eq(L.Fresh(), nil, "stale for 5 s")
    advance(3.6); eq(L.Fresh(), "5678", "re-read at 5.5 s with the same target")
end

function T.test_shard_transfer_announces_once()
    local _, L = setup()
    mob("target", G1); L.Sample("target")
    L.OnEvent("SHARD_TRANSFER"); eq(L.Fresh(), nil); eq(notes(), 1)
    advance(4); L.OnEvent("SHARD_TRANSFER"); eq(notes(), 1, "twice within 10 s: one note")
    advance(20); L.OnEvent("SHARD_TRANSFER"); eq(notes(), 2)
    L.OnEvent("GROUP_JOINED"); eq(notes(), 2, "a group change clears but proves nothing")
end

function T.test_key_goes_stale_after_ten_minutes_or_in_another_zone()
    local _, L = setup()
    mob("target", G1); L.Sample("target")
    F.map = 1430; eq(L.Fresh(), nil, "another zone"); F.map = 1429
    local t = _G.time; _G.time = function() return F.NOW + 601 end
    eq(L.Fresh(), nil, "older than 10 min"); _G.time = t
end

function T.test_beacon_encode_parse_and_bad_input()
    local _, L = setup()
    eq(L.Encode("5678", 1429, F.NOW), "1;5678;1429;" .. F.NOW)
    local e = assert(L.Parse("1;5678;1429;" .. F.NOW, F.NOW)); eq(e.key, "5678"); eq(e.zone, 1429)
    for _, bad in ipairs({ "", "2;5678;1429;" .. F.NOW, "1;;1429;" .. F.NOW, "1;56;78;1429;" .. F.NOW, "1;5678;x;" .. F.NOW,
        "1;5678;1429;" .. (F.NOW - 601), "1;5678;1429;" .. (F.NOW + 400), "1;" .. string.rep("a", 20) .. ";1;" .. F.NOW }) do
        assert(not L.Parse(bad, F.NOW), "must drop: " .. bad)
    end
end

function T.test_same_layer_only_on_equal_fresh()
    local ns, L = setup()
    mob("target", G1); L.Sample("target")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("L", "abcd1111", "1;5678;1429;" .. (F.NOW - 120))[1], "GUILD", "Alice-Realm")
    eq(L.Same("Alice-Realm"), true, "equal, 2 min ago, same zone")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("L", "abcd2222", "1;9999;1429;" .. F.NOW)[1], "GUILD", "Bob-Realm")
    eq(L.Same("Bob-Realm"), nil, "unequal keys: no layer text at all")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("L", "abcd3333", "1;5678;1430;" .. F.NOW)[1], "GUILD", "Cy-Realm")
    eq(L.Same("Cy-Realm"), nil, "other zone")
    eq(L.Same("Nobody-Realm"), nil)
    eq(L.Label("Bob-Realm"), "", "never 'different layer'")
    assert(L.Label("Alice-Realm"):find("same layer", 1, true))
end

function T.test_beacon_sends_on_new_key_and_needs_consent()
    local ns, L = setup()
    ns.Consent.Set("position", false)
    mob("target", G1); L.Sample("target"); ns.Comm.Pump()
    local function lframes() local n = 0; for _, s in ipairs(F.sent) do if s:find("^1|L|") then n = n + 1 end end; return n end
    eq(lframes(), 0, "no consent, no frame")
    ns.Consent.Set("position", true)
    L.OnEvent("GROUP_JOINED"); advance(2.6); ns.Comm.Pump()
    eq(lframes(), 1, "re-pinned key goes out once")
    L.Beacon(); ns.Comm.Pump(); eq(lframes(), 1, "same key, no heartbeat yet")
    assert(F.sent[#F.sent]:find("1;5678;1429;", 1, true), F.sent[#F.sent])
end

function T.test_call_banner_line_shows_same_layer()
    local ns, L = setup()
    mob("target", G1); L.Sample("target")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("L", "abcd1111", "1;5678;1429;" .. F.NOW)[1], "GUILD", "Alice-Realm")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("C", "abcd4444", "1;abcd4444;" .. F.NOW .. ";1429;50.0;50.0;Defend Goldshire")[1], "GUILD", "Alice-Realm")
    local c = assert(ns.Calls.Pick(F.NOW))
    assert(ns.Calls.Line(c, F.NOW):find("same layer", 1, true), ns.Calls.Line(c, F.NOW))
    eq(c.from, "Alice-Realm")
end

function T.test_ask_opens_whisper_edit_box_only()
    local ns, L = setup()
    local sent = #F.sent
    eq(L.Ask("layer", "Alice-Realm"), "Alice-Realm")
    assert(F.opened[1]:find("^/w Alice%-Realm "), F.opened[1]); assert(F.opened[1]:find("layer", 1, true))
    eq(L.Ask("summon", nil, "Zone 1453"), "Lock2-Realm", "a warlock already in the destination zone first")
    eq(L.Ask("summon"), "Lock-Realm", "any online warlock of level 20+")
    eq(L.Ask("portal"), "Mage-Realm")
    eq(#F.sent, sent, "nothing is sent: the player presses Enter")
    F.roster[4][9] = false
    eq(L.Ask("portal"), nil, "no mage online"); eq(#F.opened, 4)
    eq(L.Ask("layer"), nil, "layer needs a name")
end

function T.test_john_tools_registered()
    local ns, L = setup()
    L.RegisterTools()
    local TL = ns.Tools
    assert(TL.reg["layer.status"] and TL.reg["layer.status"].kind == "read")
    assert(TL.reg["layer.ask"] and TL.reg["layer.ask"].kind == "action")
    mob("target", G1); L.Sample("target")
    local r = TL.Call("layer.status", {})
    assert(r.ok and r.r.known == true, "status")
    r = TL.Call("layer.ask", { what = "portal" })
    assert(r.ok and r.r == "Mage-Realm", tostring(r.err))
end

function T.test_no_forbidden_glyphs()
    local _, L = setup()
    for _, s in ipairs({ L.CHANGED, L.SAME, L.TEXT.layer, L.TEXT.summon, L.TEXT.portal }) do
        for _, g in ipairs({ "\226\156\147", "\226\137\136", "\226\134\146" }) do assert(not s:find(g, 1, true), s) end
    end
end

function T.test_world_buff_frame_carries_fresh_key()
    local ns, L = setup()
    assert(loadfile(F.Mock.addon_dir .. "/WorldBuffs.lua"))("TorporSim", ns)
    assert(ns.WorldBuffs.Encode("head", F.NOW, 1429):find(";1429;;", 1, true), "no key yet: empty field")
    mob("target", G1); L.Sample("target")
    assert(ns.WorldBuffs.Encode("head", F.NOW, 1429):find(";1429;5678;", 1, true), ns.WorldBuffs.Encode("head", F.NOW, 1429))
end

function T.test_map_dot_tooltip_line_and_position_tick_beacon()
    local ns, L = setup()
    mob("target", G1); L.Sample("target")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("L", "abcd1111", "1;5678;1429;" .. F.NOW)[1], "GUILD", "Alice-Realm")
    eq(ns.Positions.LayerLine({ who = "Alice-Realm" }), "same layer")
    eq(ns.Positions.LayerLine({ who = "Bob-Realm" }), nil)
    local called = 0; L.Beacon = function() called = called + 1 end
    ns.Positions.Tick(F.clock); eq(called, 1, "the position loop is the beacon heartbeat")
end

function T.test_banner_ask_buttons()
    local ns = setup()
    dofile(F.Mock.addon_dir .. "/../tests/wow_frames.lua").install()
    _G.ChatFrame_OpenChat = function(text) F.opened[#F.opened + 1] = text end
    _G.time = function() return F.NOW end -- the widget layer brings its own clock
    assert(loadfile(F.Mock.addon_dir .. "/Theme.lua"))("TorporSim", ns)
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("C", "abcd4444", "1;abcd4444;" .. F.NOW .. ";1429;50.0;50.0;Defend Goldshire")[1], "GUILD", "Alice-Realm")
    local f = assert(ns.Calls.banner, "banner built")
    assert(f.ask and f.ask.layer and f.ask.summon and f.ask.portal, "three ask buttons")
    f.ask.layer:Click(); assert(F.opened[#F.opened]:find("^/w Alice%-Realm "), tostring(F.opened[#F.opened]))
    f.ask.summon:Click(); assert(F.opened[#F.opened]:find("Zone 1429", 1, true), "summon names the call's zone")
end

-- wave-6 merge fix: with our world map (F308) open, guildmate dots and their "same layer" line draw on it, not on Blizzard's hidden map
function T.test_map_dots_draw_on_our_map_host()
    local ns, L = setup()
    dofile(F.Mock.addon_dir .. "/../tests/wow_frames.lua").install()
    _G.time = function() return F.NOW end -- the widget layer brings its own clock
    local host = _G.CreateFrame("Frame"); host:SetSize(700, 470)
    local cv = _G.CreateFrame("Frame", nil, host); cv:SetAllPoints(host)
    function host.GetCanvas() return cv end
    function host.GetMapID() return 1453 end
    host:Show()
    ns.MapHost = function() return host end
    mob("target", G1); L.Sample("target")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("L", "abcd1111", "1;5678;1429;" .. F.NOW)[1], "GUILD", "Alice-Realm")
    local P = ns.Positions
    P.drawn = true
    P.Store("Alice-Realm", { t = _G.time(), src = "addon", mode = "m", m = 1453, x = 4200, y = 6500, zone = "Elwynn Forest" })
    P.Draw()
    local dot
    for _, c in ipairs({ cv:GetChildren() }) do if tostring(c.name):find("Alice", 1, true) and c:IsShown() then dot = c end end
    assert(dot, "dot drawn on the host canvas")
    eq(P.LayerLine(dot), "same layer")
end

return F.wrap(T)
