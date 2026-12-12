-- TorporSim: F116 guild nicknames and the alt-main mapper (clean-room, owner #115). The player gives a guildmate a nickname and
-- says which guildmate is whose alt; the roster (Guild roster page, site roster.js via its own copy) shows "Nick (Name)" and an
-- "Alt of Main" / "Main (n alts)" badge.
-- Rules: opt-in (off by default; off = no nicknames, no badges, nothing stored changes). Guild members only: a name that is not
-- in the guild is refused and shows only as "Non-guild <Class>". Everything stays in TorporSimDB.nicks on this account: never over
-- addon comms, never in the Guild.Build roster string, never in John's strip (the John tools give counts, never names).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local N = {}
ns.Nicknames = N
N.PRIVATE = { "nicks" } -- the TorporSimDB key no upload, comm payload or John result may carry
N.MAX_NICK, N.MAX_ENTRIES = 20, 300

local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.nicks) ~= "table" then d.nicks = {} end
    local n = d.nicks
    if type(n.nick) ~= "table" then n.nick = {} end
    if type(n.main) ~= "table" then n.main = {} end -- alt -> main
    return n
end
local function key(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("%-.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return name ~= "" and #name <= 40 and name or nil
end
local function inGuild(name)
    local C = ns.Comm
    return C and C.InGuild and C.InGuild(name) and true or false
end
local function count(t) local c = 0 for _ in pairs(t) do c = c + 1 end return c end

function N.Enabled() return db().on == true end
function N.SetEnabled(on) db().on = on and true or false; return N.Enabled() end

-- a clean nickname: no colour/texture escapes or control characters, 1..MAX_NICK characters; nil when unusable
local function clean(s)
    if type(s) ~= "string" or s:find("|") then return nil end
    s = s:gsub("%c", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" or #s > N.MAX_NICK then return nil end
    return s
end

-- nick "" or nil clears. -> true | nil, why
function N.SetNick(name, nick)
    if not N.Enabled() then return nil, "off" end
    local k = key(name)
    if not k or not inGuild(k) then return nil, "not in guild" end
    local d = db()
    if nick == nil or nick == "" then d.nick[k] = nil; return true end
    local c = clean(nick)
    if not c then return nil, "bad nickname" end
    if d.nick[k] == nil and count(d.nick) >= N.MAX_ENTRIES then return nil, "full" end
    d.nick[k] = c
    return true
end

-- main nil clears the alt's mapping. -> true | nil, why
function N.SetMain(alt, main)
    if not N.Enabled() then return nil, "off" end
    local a = key(alt)
    if not a or not inGuild(a) then return nil, "not in guild" end
    local d = db()
    if main == nil then d.main[a] = nil; return true end
    local m = key(main)
    if not m or not inGuild(m) then return nil, "not in guild" end
    if m == a then return nil, "self" end
    if d.main[m] then return nil, "main is an alt" end
    for _, mm in pairs(d.main) do if mm == a then return nil, "alt has alts" end end
    if d.main[a] == nil and count(d.main) >= N.MAX_ENTRIES then return nil, "full" end
    d.main[a] = m
    return true
end

function N.MainOf(name) local k = key(name); return k and N.Enabled() and db().main[k] or nil end
function N.AltsOf(main)
    local out, m = {}, key(main)
    if not m or not N.Enabled() then return out end
    for a, mm in pairs(db().main) do if mm == m then out[#out + 1] = a end end
    table.sort(out)
    return out
end

-- the name to show: guildmates "Nick (Name)" (or the name), everyone else "Non-guild <Class>"
function N.Display(name, class)
    local k = key(name)
    if not k or not inGuild(k) then
        local c = type(class) == "string" and class ~= "" and class or "player"
        return "Non-guild " .. c
    end
    local nick = N.Enabled() and db().nick[k]
    return nick and (nick .. " (" .. k .. ")") or k
end

-- roster badge text or nil
function N.Badge(name)
    if not N.Enabled() then return nil end
    local k = key(name)
    if not k then return nil end
    local m = db().main[k]
    if m then return "Alt of " .. m end
    local n = #N.AltsOf(k)
    if n > 0 then return "Main (" .. n .. (n == 1 and " alt)" or " alts)") end
end

-- counts only (John may see this; names never)
function N.Status()
    local d = db()
    return { on = d.on == true, nicks = count(d.nick), alts = count(d.main) }
end
