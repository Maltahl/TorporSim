-- TorporSim Sounds (F337): sound browser + mute builder. Preview a soundkit (C_Sound.PlaySound) or a file id (PlaySoundFile), and keep a
-- short, bounded mute list (MuteSoundFile/UnmuteSoundFile) that is re-applied at login. MuteSoundFile/PlaySoundFile are absent from the
-- 1.60.1 ledger: every call is probed and guarded, and a client without them keeps no fake list. Nothing plays or changes in combat.
-- Own words and code (clean-room); the list lives in TorporSimDB.soundMute (account-wide, ids only, never sent anywhere).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Sounds = S
S.MAX = 50

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function id(v) if type(v) == "number" and v == v and v >= 1 and v < 2 ^ 31 and v % 1 == 0 then return v end end
local function list()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.soundMute) ~= "table" then d.soundMute = {} end
    return d.soundMute
end

function S.Available()
    local C = _G.C_Sound
    return { kit = type(C) == "table" and type(C.PlaySound) == "function", file = type(_G.PlaySoundFile) == "function",
        mute = type(_G.MuteSoundFile) == "function" and type(_G.UnmuteSoundFile) == "function" }
end

function S.PreviewKit(n)
    n = id(n)
    if not n or inCombat() or not S.Available().kit then return false end
    return pcall(_G.C_Sound.PlaySound, n) and true or false
end
function S.PreviewFile(n)
    n = id(n)
    if not n or inCombat() or not S.Available().file then return false end
    return pcall(_G.PlaySoundFile, n) and true or false
end

function S.List() return list() end
function S.IsMuted(n) for _, v in ipairs(list()) do if v == n then return true end end return false end

function S.MuteAdd(n)
    n = id(n)
    if not n or inCombat() or not S.Available().mute or S.IsMuted(n) then return false end
    local l = list()
    if #l >= S.MAX then return false end
    if not pcall(_G.MuteSoundFile, n) then return false end
    l[#l + 1] = n
    return true
end
function S.MuteRemove(n)
    n = id(n)
    if not n or inCombat() then return false end
    local l = list()
    for i, v in ipairs(l) do
        if v == n then
            table.remove(l, i)
            if S.Available().mute then pcall(_G.UnmuteSoundFile, n) end
            return true
        end
    end
    return false
end
function S.ApplyAll()
    if not S.Available().mute then return 0 end
    local l, clean, c = list(), {}, 0
    for i = 1, #l do
        local n = id(l[i])
        if n and #clean < S.MAX then clean[#clean + 1] = n; if pcall(_G.MuteSoundFile, n) then c = c + 1 end end
    end
    _G.TorporSimDB.soundMute = clean -- a hand-edited list is cut back to valid ids, bounded
    return c
end

---------------------------------------------------------------- John tools (F300)
function S.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["sounds.state"] then return end
    local idArg = { type = "id", req = true }
    TL.Register("sounds.state", { kind = "read", desc = "Sound tools the client has, and the muted sound file ids",
        returns = "{ kit, file, mute, muted = { id } }",
        run = function() local a = S.Available(); return { kit = a.kit, file = a.file, mute = a.mute, muted = { unpack(list()) } } end })
    TL.Register("sounds.preview", { kind = "action", desc = "Play a soundkit id or a sound file id once so the player can hear it",
        args = { id = idArg, kind = { type = "enum", values = { "kit", "file" }, req = true } },
        run = function(a) if a.kind == "file" then return S.PreviewFile(a.id) end return S.PreviewKit(a.id) end })
    TL.Register("sounds.mute_add", { kind = "action", desc = "Add a sound file id to the mute list (max " .. S.MAX .. ")",
        args = { id = idArg }, run = function(a) return S.MuteAdd(a.id) end })
    TL.Register("sounds.mute_remove", { kind = "action", desc = "Take a sound file id off the mute list",
        args = { id = idArg }, run = function(a) return S.MuteRemove(a.id) end })
end

if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and type(f) == "table" and f.RegisterEvent and f.SetScript then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        pcall(f.SetScript, f, "OnEvent", function() S.RegisterTools(); S.ApplyAll() end)
    end
end
if ns.Tools then S.RegisterTools() end
