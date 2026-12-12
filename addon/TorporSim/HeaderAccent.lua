-- TorporSim: seasonal and raid-night header accents (F128), John tools. The drawing lives in Theme.lua (T.HeaderAccent,
-- T.ApplyHeaderAccent); the window banner calls UI.RefreshAccent. Setting "headerAccent" (default on) turns the tint off.
-- Colour only; "reduceMotion" stops the raid-night pulse. Nothing here is sent anywhere.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local H = {}
ns.HeaderAccent = H

local function setting(k, d)
    local S = ns.Settings
    if S and S.Get then local v = S.Get(k); if v ~= nil then return v end end
    local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.settings
    if type(db) == "table" and type(db[k]) == "boolean" then return db[k] end
    return d
end
local function setSetting(k, v)
    local S = ns.Settings
    if S and S.Set then S.Set(k, v); return end
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.settings) ~= "table" then _G.TorporSimDB.settings = {} end
    _G.TorporSimDB.settings[k] = v
end
local function nights()
    local G = ns.GuildData
    local ok, d = pcall(function() return G and G.Data and G.Data() end)
    return ok and type(d) == "table" and type(d.meta) == "table" and d.meta.nights or nil
end

function H.On() return setting("headerAccent", true) and true or false end
-- the accent for a day (default now), whatever the setting says
function H.Today(t)
    local TH = ns.Theme
    return TH and TH.HeaderAccent((t or (_G.time or os.time)()), nights(), setting("reduceMotion", false) and true or false) or nil
end
-- paints the banner rule (gold when off or a plain day)
function H.Refresh(rule)
    local TH = ns.Theme
    if not (TH and rule) then return nil end
    local t = H.On() and (_G.time or os.time)() or nil
    return TH.ApplyHeaderAccent(rule, t, nights(), setting("reduceMotion", false) and true or false)
end

local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("header.accent", { kind = "read", desc = "Today's window header accent: raid night, a seasonal tint or none, and whether accents are on",
        returns = "{ on, key | nil, label | nil, pulse }",
        run = function()
            local a = H.Today()
            return { on = H.On(), key = a and a.key or nil, label = a and a.label or nil, pulse = a and a.pulse or false }
        end })
    Tools.Register("header.set_seasonal", { kind = "action", desc = "Turn the seasonal and raid-night header tint on or off",
        args = { on = { type = "boolean", req = true } },
        run = function(a) setSetting("headerAccent", a.on and true or false); if ns.UI and ns.UI.RefreshAccent then ns.UI.RefreshAccent() end; return true end })
end
return H
