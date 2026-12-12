-- 4.20 F280: opt-in "thank you" emote when another player buffs me (QoL.lua). Off by default; out of combat only; rate limited.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local W
local function setup(o)
    o = o or {}
    Mock.reset()
    W = { emotes = {}, now = 1000, combat = false, restricted = false, players = { src1 = "Alice", src2 = "Bob" }, friend = true }
    _G.time = function() return W.now end
    _G.GetTime = function() return W.now end
    _G.InCombatLockdown = function() return W.combat end
    _G.UnitIsPlayer = function(u) return W.players[u] ~= nil end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.UnitName = function(u) return W.players[u] end
    _G.C_ChatInfo = { PerformEmote = function(tok, tgt) W.emotes[#W.emotes + 1] = tok .. ":" .. tostring(tgt) end }
    _G.C_ChatInfo.HasRestrictions = function() return W.restricted end
    _G.SendChatMessage = function() error("the addon must never send chat") end
    _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Settings", "Tools", "QoL")
    _G.CreateFrame = cf
    return ns.QoL, ns
end
local function buff(src, id) return { addedAuras = { { sourceUnit = src, spellId = id or 1459, isHelpful = true } } } end

function T.test_off_by_default()
    local Q = setup()
    eq(Q.Get("thanks"), false)
    Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 0)
end
function T.test_thanks_a_player_buff()
    local Q = setup(); Q.Set("thanks", true)
    Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(W.emotes[1], "THANK:Alice")
end
function T.test_ignores_self_npc_harmful_other_units_and_updates()
    local Q = setup(); Q.Set("thanks", true)
    Q.OnEvent("UNIT_AURA", "player", buff("player"))
    Q.OnEvent("UNIT_AURA", "player", buff("npc1"))
    Q.OnEvent("UNIT_AURA", "player", { addedAuras = { { sourceUnit = "src1", spellId = 5, isHarmful = true } } })
    Q.OnEvent("UNIT_AURA", "target", buff("src1"))
    Q.OnEvent("UNIT_AURA", "player", { isFullUpdate = true, addedAuras = { { sourceUnit = "src1", spellId = 5, isHelpful = true } } })
    Q.OnEvent("UNIT_AURA", "player", {})
    eq(#W.emotes, 0)
end
function T.test_never_in_combat_or_restricted()
    local Q = setup(); Q.Set("thanks", true)
    W.combat = true; Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 0, "combat")
    W.combat = false; W.restricted = true; Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 0, "restricted")
end
function T.test_secret_values_skipped()
    local Q = setup(); Q.Set("thanks", true)
    _G.issecretvalue = function(v) return v == "src1" end
    Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 0)
    _G.issecretvalue = nil
end
function T.test_rate_limit_global_and_per_player()
    local Q = setup(); Q.Set("thanks", true)
    Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 1)
    W.now = W.now + 5; Q.OnEvent("UNIT_AURA", "player", buff("src2")); eq(#W.emotes, 1, "global gap")
    W.now = W.now + Q.THANK_GAP; Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 1, "same player again")
    Q.OnEvent("UNIT_AURA", "player", buff("src2")); eq(#W.emotes, 2, "another player after the gap")
    W.now = W.now + Q.THANK_SAME; Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 3)
end
function T.test_missing_api_is_nil_safe()
    local Q = setup(); Q.Set("thanks", true)
    _G.C_ChatInfo = nil; Q.OnEvent("UNIT_AURA", "player", buff("src1"))
    _G.C_ChatInfo = { PerformEmote = function() error("boom") end }; Q.OnEvent("UNIT_AURA", "player", buff("src1"))
end
function T.test_unit_aura_registered_for_player_only()
    local Q = setup()
    local ev, uev = {}, {}
    local fr = { RegisterEvent = function(_, e) ev[e] = true end, RegisterUnitEvent = function(_, e, u) uev[e] = u end }
    Q.RegisterEvents(fr)
    eq(uev.UNIT_AURA, "player", "unit event"); eq(ev.UNIT_AURA, nil, "no plain UNIT_AURA"); eq(ev.PLAYER_ENTERING_WORLD, true)
    ev = {}
    local fb = { RegisterEvent = function(_, e) ev[e] = true end }
    Q.RegisterEvents(fb); eq(ev.UNIT_AURA, true, "fallback without RegisterUnitEvent")
    ev = {}
    local fe = { RegisterEvent = function(_, e) ev[e] = true end, RegisterUnitEvent = function() error("no") end }
    Q.RegisterEvents(fe); eq(ev.UNIT_AURA, true, "fallback when it raises")
end
function T.test_other_units_do_not_touch_the_option()
    local Q = setup()
    local n = 0; local get = Q.Get; Q.Get = function(...) n = n + 1; return get(...) end
    Q.OnEvent("UNIT_AURA", "nameplate3", buff("src1")); eq(n, 0, "Q.Get not called for other units")
    Q.Get = get
end
function T.test_secret_flags_and_unit_checks_skipped()
    local Q = setup(); Q.Set("thanks", true)
    for _, bad in ipairs({ "isHelpful", "isHarmful", "isFullUpdate", "UnitIsPlayer", "UnitIsUnit" }) do
        W.emotes = {}; W.now = W.now + 10000; Q.ThankReset()
        local info = buff("src1")
        local pl, un = _G.UnitIsPlayer, _G.UnitIsUnit
        _G.issecretvalue = function(v) return v == "SECRET" end
        if bad == "isHelpful" then info.addedAuras[1].isHelpful = "SECRET"
        elseif bad == "isHarmful" then info.addedAuras[1].isHarmful = "SECRET"
        elseif bad == "isFullUpdate" then info.isFullUpdate = "SECRET"
        elseif bad == "UnitIsPlayer" then _G.UnitIsPlayer = function() return "SECRET" end
        else _G.UnitIsUnit = function() return "SECRET" end end
        Q.OnEvent("UNIT_AURA", "player", info)
        eq(#W.emotes, 0, bad)
        _G.issecretvalue = nil; _G.UnitIsPlayer, _G.UnitIsUnit = pl, un
    end
end
function T.test_failed_emote_does_not_start_cooldowns()
    local Q = setup(); Q.Set("thanks", true)
    _G.C_ChatInfo.PerformEmote = function() error("boom") end
    Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 0)
    _G.C_ChatInfo.PerformEmote = function(tok, tgt) W.emotes[#W.emotes + 1] = tok .. ":" .. tgt end
    Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(#W.emotes, 1, "retried at once")
end
function T.test_thankwho_pruned_and_cleared()
    local Q = setup(); Q.Set("thanks", true)
    Q.OnEvent("UNIT_AURA", "player", buff("src1")); eq(Q.ThankCount(), 1)
    W.now = W.now + Q.THANK_SAME + 1
    Q.OnEvent("UNIT_AURA", "player", buff("src2")); eq(Q.ThankCount(), 1, "stale Alice pruned")
    Q.OnEvent("PLAYER_ENTERING_WORLD"); eq(Q.ThankCount(), 0, "cleared on zoning")
end
function T.test_john_tool()
    local Q, ns = setup()
    local r = ns.Tools.Call("chat.set_thanks", { on = true }); eq(r.ok, true); eq(Q.Get("thanks"), true)
    W.combat = true; eq(ns.Tools.Call("chat.set_thanks", { on = false }).ok, false, "actions never run in combat")
    eq(ns.Tools.Call("chat.thanks_state", {}).r.on, true)
end
return T
