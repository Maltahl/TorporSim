-- Sounds.lua (F337): sound browser + mute builder. Preview soundkits (C_Sound.PlaySound) and file ids, keep a bounded mute list.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimDB = o.db
    _G.InCombatLockdown = function() return o.combat or false end
    _G.C_Sound = not o.noKit and { PlaySound = function(id) o.played = o.played or {}; o.played[#o.played + 1] = "kit" .. id; return true end } or nil
    _G.PlaySoundFile = not o.noFile and function(id) o.played = o.played or {}; o.played[#o.played + 1] = "file" .. id; return true end or nil
    _G.MuteSoundFile = not o.noMute and function(id) o.muted = o.muted or {}; o.muted[id] = true end or nil
    _G.UnmuteSoundFile = not o.noMute and function(id) if o.muted then o.muted[id] = nil end end or nil
    local ns = Mock.load("Json", "Settings", "Tools", "Sounds")
    return ns, ns.Sounds, ns.Tools
end

function T.test_preview_kit_and_file()
    local o = {}
    local _, S = setup(o)
    assert(S.PreviewKit(567) == true and o.played[1] == "kit567")
    assert(S.PreviewFile(1234) == true and o.played[2] == "file1234")
    assert(S.PreviewKit("x") == false and S.PreviewKit(-3) == false and S.PreviewKit(1.5) == false, "ids must be whole positive numbers")
    assert(#o.played == 2)
end

function T.test_preview_never_in_combat_and_missing_api()
    local o = { combat = true }
    local _, S = setup(o)
    assert(S.PreviewKit(5) == false and S.PreviewFile(5) == false and o.played == nil)
    local o2 = { noFile = true, noKit = true }
    local _, S2 = setup(o2)
    assert(S2.PreviewFile(5) == false and S2.PreviewKit(5) == false)
    assert(S2.Available().file == false and S2.Available().kit == false)
end

function T.test_mute_add_remove_and_bounded()
    local o = {}
    local _, S = setup(o)
    assert(S.MuteAdd(111) == true and o.muted[111] and S.IsMuted(111))
    assert(S.MuteAdd(111) == false, "no duplicates")
    assert(S.MuteAdd(0) == false and S.MuteAdd("a") == false)
    assert(S.MuteRemove(111) == true and not o.muted[111] and not S.IsMuted(111))
    assert(S.MuteRemove(111) == false)
    for i = 1, S.MAX do assert(S.MuteAdd(1000 + i)) end
    assert(S.MuteAdd(99999) == false, "list is bounded")
    assert(#S.List() == S.MAX)
end

function T.test_mute_without_api_does_not_store()
    local o = { noMute = true }
    local _, S = setup(o)
    assert(S.MuteAdd(5) == false and #S.List() == 0, "an unmuteable client keeps no fake list")
end

function T.test_apply_all_restores_at_login()
    local o = {}
    o.db = { soundMute = { 7, "bad", 8, -1 } }
    local _, S = setup(o)
    assert(S.ApplyAll() == 2 and o.muted[7] and o.muted[8])
    assert(#S.List() == 2, "corrupt entries are dropped")
end

function T.test_john_tools()
    local o = {}
    local ns, S, TL = setup(o)
    S.RegisterTools()
    for _, n in ipairs({ "sounds.state", "sounds.preview", "sounds.mute_add", "sounds.mute_remove" }) do assert(TL.reg[n], n) end
    assert(TL.reg["sounds.state"].kind == "read" and TL.reg["sounds.preview"].kind == "action")
    local ok = TL.Call("sounds.mute_add", { id = 321 })
    assert(ok.ok == true and S.IsMuted(321))
    TL.Call("sounds.preview", { id = 9, kind = "kit" })
    assert(o.played[1] == "kit9")
    TL.Call("sounds.mute_remove", { id = 321 })
    assert(not S.IsMuted(321))
end
return T
