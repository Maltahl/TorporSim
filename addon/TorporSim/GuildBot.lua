-- TorporSim: the "!john" guild chat responder (F142). OPT-IN (Settings "guildBot", off by default). When a guildmate types
-- "!john help" or "!john time" in GUILD chat, this client may answer one short line in guild chat.
-- Rules: guild channel only (never officer); never in combat; rate limited (global gap, per-sender gap, hourly cap); unknown
-- commands get no reply (no spam); replies are fixed local text, nothing about the player (no gold, alts, mail, gear) and nothing
-- from John's server; the bot never answers its own player's lines or its own "[John]" lines; secret / non-string input is ignored.
-- Every client call under pcall. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local B = {}
ns.GuildBot = B

B.GAP, B.PERSENDER, B.HOURLY, B.MAXLEN = 30, 120, 6, 255 -- seconds between any two replies, between replies to one sender, replies per hour
local NS = ns.NoSecret or function(v) return v end
local function now() return (_G.time or os.time)() end
local function inCombat() local f = _G.InCombatLockdown; if type(f) ~= "function" then return false end local ok, v = pcall(f); return ok and v and true or false end
local function short(n) return (n:gsub("%-.*$", "")) end

local state = { last = 0, per = {}, hour = {} }
function B.Reset() state = { last = 0, per = {}, hour = {} } end

function B.Enabled() local S = ns.Settings; return S and S.Get and S.Get("guildBot") == true or false end

-- "!john <cmd> <rest>" -> cmd (lower case, "help" when bare), rest; nil when the line is not a command (the word must start the line)
function B.Parse(msg)
    if type(NS(msg)) ~= "string" then return nil end
    local s = msg:match("^%s*(.-)%s*$")
    local head, tail = s:match("^(%S+)%s*(.*)$")
    if not head or head:lower() ~= "!john" then return nil end
    local cmd, rest = tail:match("^(%S+)%s*(.*)$")
    if not cmd then return "help", "" end
    return cmd:lower(), rest
end

local REPLY = {
    help = function() return "[John] Ask me: !john time (server time), !john help. I answer rarely, never in combat." end,
    time = function()
        local ok, s = pcall(function() return (_G.date or os.date)("%H:%M", now()) end)
        return "[John] Server time is about " .. (ok and s or "?") .. "."
    end,
}
B.Commands = REPLY

-- returns the text sent, or nil
function B.OnEvent(e, msg, author)
    if e ~= "CHAT_MSG_GUILD" or not B.Enabled() then return nil end
    if type(NS(author)) ~= "string" or author == "" then return nil end
    local who = short(author)
    local me = pcall(function() return _G.UnitName("player") end) and _G.UnitName("player")
    if type(me) == "string" and who == short(me) then return nil end
    local cmd = B.Parse(msg)
    local make = cmd and REPLY[cmd]
    if not make or inCombat() then return nil end
    local t = now()
    if t - state.last < B.GAP then return nil end
    if state.per[who] and t - state.per[who] < B.PERSENDER then return nil end
    local keep = {}
    for _, x in ipairs(state.hour) do if t - x < 3600 then keep[#keep + 1] = x end end
    state.hour = keep
    for k, x in pairs(state.per) do if t - x >= B.PERSENDER then state.per[k] = nil end end -- the sender table stays small
    if #keep >= B.HOURLY then return nil end
    local text = make():sub(1, B.MAXLEN)
    local ok = pcall(_G.SendChatMessage, text, "GUILD")
    if not ok then return nil end
    state.last, state.per[who] = t, t
    keep[#keep + 1] = t
    return text
end

local ef = _G.CreateFrame and _G.CreateFrame("Frame")
if ef then
    pcall(ef.RegisterEvent, ef, "CHAT_MSG_GUILD")
    ef:SetScript("OnEvent", (ns.Guard or function(_, f) return f end)("guildbot", function(_, e, ...) B.OnEvent(e, ...) end))
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("guildbot.status", { kind = "read", desc = "Is the !john guild chat responder on, and how many replies went out this hour",
        returns = "{ on, hour }", run = function()
            local t, n = now(), 0
            for _, x in ipairs(state.hour) do if t - x < 3600 then n = n + 1 end end
            return { on = B.Enabled(), hour = n }
        end })
    Tools.Register("guildbot.set_enabled", { kind = "action", desc = "Turn the !john guild chat responder on or off (off by default)",
        args = { on = { type = "boolean", req = true } },
        run = function(a) if ns.Settings and ns.Settings.Set then ns.Settings.Set("guildBot", a.on and true or false) end return true end })
end
return B
