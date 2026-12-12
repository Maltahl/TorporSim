-- F267 (spec naowh-instance-tracker.md section 4, "Reset received from the group leader"): receive-only Nova Instance Tracker ("NIT")
-- reset notices. Accepted only from the current leader, our own realm and a group lane; a sender that fits no unit is still accepted
-- (Forever addons send full names no unit API returns). It ends the kept run like a reset seen locally, never refunds an hour entry,
-- never sends. The payload decoder is a seam (the NIT wire format is not in the specs): no decoder means no action.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local INST = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501 } } } } }
local GL = { "time", "CreateFrame", "C_Timer", "InCombatLockdown", "UnitIsDeadOrGhost", "GetNormalizedRealmName", "print", "IsInGroup", "GetInstanceInfo",
    "issecretvalue", "C_ChatInfo", "UnitName", "UnitFullName", "UnitIsGroupLeader", "GetNumGroupMembers", "IsInRaid", "TorporSimDB", "TorporSimCharDB" }
local saved
local function save() saved = {}; for _, k in ipairs(GL) do saved[k] = { _G[k] } end end
local function restore() for _, k in ipairs(GL) do _G[k] = saved[k][1] end end
local function setup(o)
    o = o or {}
    if not saved then save() end
    Mock.reset()
    _G.time = function() return 1000 end
    _G.CreateFrame, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil
    _G.UnitIsDeadOrGhost = function() return false end
    _G.GetNormalizedRealmName = function() return "Realm" end
    _G.print = function() end
    _G.IsInGroup = function() return o.solo ~= true end
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = { novaReset = not o.off } }, {}
    local ns = Mock.load("Settings", "Tracker")
    ns.Instances = INST
    ns.OwnedItems = function() return {} end
    -- a group of me + the leader "Lead Surname" (unit party1); unitless full names are only the fallback path
    local roster = { player = { "Me", "Moi" }, party1 = { "Lead", "Surname", lead = true }, party2 = { "Pat", "Other" } }
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return o.solo and 1 or 3 end
    _G.UnitName = function(u) local r = roster[u]; if r and not (o.hideLeader and r.lead) then return r[1], r[2] end end
    _G.UnitFullName = _G.UnitName
    _G.UnitIsGroupLeader = function(u) return roster[u] ~= nil and roster[u].lead == true end
    local known = o.known or { ["Lead-Realm"] = true, ["Pat-Realm"] = true }
    ns.Comm = { IsLeader = function(s) return s == "Lead-Realm" end, UnitOf = function(s) return known[s] and "party1" or nil end }
    local TR = ns.Tracker
    TR.NovaDecoder = function(p) if p == "RESET" then return { kind = "reset", instance = "The Deadmines" } end end
    TR.Enter()
    _G.GetInstanceInfo = function() return "Westfall", "none" end -- left: a reset now ends the kept run
    return ns, TR
end
local function hear(TR, sender, payload, chan, prefix) return TR.OnNova(prefix or "NIT", payload or "RESET", chan or "PARTY", sender or "Lead-Realm") end

function T.test_setting_declared_off_by_default()
    local ns = setup()
    eq(ns.Settings.Defaults().novaReset, false)
end

function T.test_leader_reset_ends_kept_run()
    local _, TR = setup()
    assert(TR.Run(), "a run is kept")
    eq(hear(TR, "Lead-Realm"), true)
    eq(TR.Run(), nil, "run ended")
end

function T.test_setting_off_ignores()
    local _, TR = setup({ off = true })
    eq(hear(TR, "Lead-Realm"), nil); assert(TR.Run())
end

function T.test_non_leader_ignored()
    local _, TR = setup()
    eq(hear(TR, "Pat-Realm"), nil); assert(TR.Run())
end

function T.test_unit_less_sender_who_is_the_leader_is_accepted()
    local _, TR = setup()
    eq(hear(TR, "Lead Surname-Realm"), true)
    eq(TR.Run(), nil)
end

function T.test_unit_less_non_leader_is_rejected()
    local _, TR = setup()
    eq(hear(TR, "Pat Other-Realm"), nil); eq(hear(TR, "Stranger Name-Realm"), nil); assert(TR.Run())
end

function T.test_unit_less_refused_when_leader_name_unreadable()
    local _, TR = setup({ hideLeader = true })
    eq(hear(TR, "Lead Surname-Realm"), nil); assert(TR.Run())
end

function T.test_secret_or_bad_channel_ignored()
    local _, TR = setup()
    _G.issecretvalue = function(v) return v == "PARTY" end
    eq(hear(TR, "Lead-Realm"), nil)
    eq(TR.OnNova("NIT", "RESET", nil, "Lead-Realm"), nil)
    assert(TR.Run())
end

function T.test_other_realm_ignored()
    local _, TR = setup({ known = {} })
    eq(hear(TR, "Lead Surname-Elsewhere"), nil); assert(TR.Run())
end

function T.test_wrong_prefix_or_lane_ignored()
    local _, TR = setup()
    eq(hear(TR, "Lead-Realm", "RESET", "PARTY", "XYZ"), nil)
    eq(hear(TR, "Lead-Realm", "RESET", "GUILD"), nil)
    eq(hear(TR, "Lead-Realm", "RESET", "WHISPER"), nil)
    assert(TR.Run())
end

function T.test_secret_args_ignored()
    local _, TR = setup()
    _G.issecretvalue = function(v) return v == "RESET" end
    eq(hear(TR, "Lead-Realm", "RESET"), nil); assert(TR.Run())
end

function T.test_no_decoder_or_unknown_payload_is_no_action()
    local _, TR = setup()
    eq(hear(TR, "Lead-Realm", "garbage"), nil)
    TR.NovaDecoder = nil
    eq(hear(TR, "Lead-Realm", "RESET"), nil)
    assert(TR.Run())
end

function T.test_decoder_error_is_contained()
    local _, TR = setup()
    TR.NovaDecoder = function() error("boom") end
    eq(hear(TR, "Lead-Realm"), nil); assert(TR.Run())
end

function T.test_receive_never_sends_and_never_refunds_hour()
    local ns, TR = setup()
    local sent = 0
    ns.Comm.SendGroup = function() sent = sent + 1 end
    _G.C_ChatInfo = { SendAddonMessage = function() sent = sent + 1 end }
    _G.TorporSimDB.lockouts = { entries = { { char = "A-Realm", name = "The Deadmines", kind = "party", inAt = 900, outAt = 950 } } }
    hear(TR, "Lead-Realm")
    eq(sent, 0, "nothing sent")
    eq(#_G.TorporSimDB.lockouts.entries, 1, "hour entry kept")
end

function T.test_john_tool_nova_status()
    local ns, TR = setup()
    hear(TR, "Lead-Realm")
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local res = ns.Tools.Call("runs.nova", {})
    assert(res.ok, res.err)
    eq(res.r.on, true); eq(res.r.count, 1); eq(res.r.instance, "The Deadmines")
end

function T.test_real_event_path_reaches_the_gate()
    local _, TR = setup()
    TR.OnEvent("CHAT_MSG_ADDON", "NIT", "RESET", "PARTY", "Lead-Realm")
    eq(TR.Run(), nil, "the event args reach OnNova")
end

function T.test_listen_registers_only_when_setting_on()
    for _, on in ipairs({ true, false }) do
        local _, TR = setup({ off = not on })
        local pre = {}
        _G.C_ChatInfo = { RegisterAddonMessagePrefix = function(p) pre[#pre + 1] = p end }
        eq(TR.NovaListen(), on and true or nil)
        eq(#pre, on and 1 or 0); if on then eq(pre[1], "NIT") end
        _G.C_ChatInfo = nil
    end
end

function T.test_unmatched_sender_needs_realm_and_group()
    local _, TR = setup()
    eq(hear(TR, "Lead"), nil, "no realm part")
    local _, TR2 = setup({ solo = true })
    eq(hear(TR2, "Lead Surname-Realm"), nil, "not grouped")
end

function T.test_own_message_skipped()
    local ns, TR = setup()
    ns.IsMe = function(n) return n == "Me-Realm" end
    ns.Comm.UnitOf = function() return nil end
    eq(hear(TR, "Me-Realm"), nil); assert(TR.Run())
end

function T.test_other_instance_name_ignored()
    local _, TR = setup()
    TR.NovaDecoder = function() return { kind = "reset", instance = "Wailing Caverns" } end
    eq(hear(TR, "Lead-Realm"), nil); assert(TR.Run(), "kept: the notice is for another instance")
end

-- put back every global the setup overwrote, for the next test file
for k, f in pairs(T) do
    T[k] = function() local ok, e = pcall(f); if saved then restore(); saved = nil end; if not ok then error(e, 0) end end
end

return T
