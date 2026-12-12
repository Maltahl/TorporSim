-- TorporSim: first file in the TOC, so it hears ADDON_ACTION_FORBIDDEN / ADDON_ACTION_BLOCKED from the other files' main chunks on.
-- "<addon> has been blocked from an action only available to the Blizzard UI" names no function; the event does. Each one goes to
-- TorporSimDB.blocked (newest 20: addon, function, event, time, the load step it came in), shown by /tsim bug. Events before the
-- SavedVariables load wait in B.pending (the SV load replaces TorporSimDB).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local B = { MAX = 20, step = "main chunks", pending = {}, said = {} }
ns.Blocked = B

local function store(e)
    local db = _G.TorporSimDB
    if type(db.blocked) ~= "table" then db.blocked = {} end
    local l = db.blocked
    l[#l + 1] = e
    while #l > B.MAX do table.remove(l, 1) end
end

function B.OnBlocked(event, addon, func)
    local e = { addon = tostring(addon), func = tostring(func), event = tostring(event), step = B.step,
        t = (_G.time or os.time)(), up = type(_G.GetTime) == "function" and _G.GetTime() or nil }
    if B.ready and type(_G.TorporSimDB) == "table" then store(e) else B.pending[#B.pending + 1] = e end
    local key = e.addon .. ":" .. e.func
    if not B.said[key] then
        B.said[key] = true
        print(string.format("|cffff6060TorporSim: %s was blocked calling %s|r (/tsim bug for details)", e.addon, e.func))
    end
end

function B.OnLoadStep(event, name)
    B.step = name and (event .. " " .. tostring(name)) or event
    if event == "ADDON_LOADED" and name == "TorporSim" then
        if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
        B.ready = true
        for _, e in ipairs(B.pending) do store(e) end
        B.pending = {}
    end
end

-- the /tsim bug lines, newest first
function B.Lines()
    local l = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.blocked) == "table" and _G.TorporSimDB.blocked or B.pending
    if #l == 0 then return { "No blocked actions recorded." } end
    local out = { #l .. " blocked action(s), newest first:" }
    for i = #l, 1, -1 do
        local e = l[i]
        out[#out + 1] = string.format("  %s %s: %s called %s (during %s)", tostring(e.t), tostring(e.event), tostring(e.addon),
            tostring(e.func), tostring(e.step))
    end
    return out
end

if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        for _, e in ipairs({ "ADDON_ACTION_FORBIDDEN", "ADDON_ACTION_BLOCKED", "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD" }) do
            pcall(f.RegisterEvent, f, e)
        end
        f:SetScript("OnEvent", function(_, e, a, b)
            if e == "ADDON_ACTION_FORBIDDEN" or e == "ADDON_ACTION_BLOCKED" then pcall(B.OnBlocked, e, a, b)
            else pcall(B.OnLoadStep, e, e == "ADDON_LOADED" and a or nil) end
        end)
        B.frame = f
    end
end
