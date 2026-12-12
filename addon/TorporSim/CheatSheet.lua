-- TorporSim: /john target cheat-sheet and /john item verdict (F074, 4.20). The sheet comes from the encounters data
-- (ns.EncountersForever, a list of { name, instance, verified, mechanics = {..}, roles = { tank, healer, dps } }); no entry, or an entry
-- that is not verified, answers "no mechanics yet" with verified = false: mechanics are never guessed. The item verdict reads the BiS
-- lists (BiS.RankOf). Reads only: John tools john.cheat_sheet and john.item_verdict. Raids that are not on Forever are never served.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local CS = {}
ns.CheatSheet = CS
local L = setmetatable({}, { __index = function(_, k) return k end })

-- not on Forever (EXCLUDED_UNCONFIRMED in tools/build-dungeon-floors.mjs): matched on a normalized substring so case, typographic
-- apostrophes and aliases (short forms, other spellings) cannot slip through
local EXCLUDED_SUB = { "molten core", "blackwing", "zul'gurub", "ahn'qiraj", "naxxramas" } -- excluded-raid filter
local EXCLUDED_EXACT = { aq20 = true, aq40 = true }
local function norm(s)
    s = tostring(s or ""):gsub("\226\128[\152\153]", "'"):gsub("\202\188", "'"):lower():gsub("^%s+", ""):gsub("%s+$", "")
    return s
end
local function excluded(inst)
    local k = norm(inst)
    if k == "" or EXCLUDED_EXACT[k] then return true end
    for _, sub in ipairs(EXCLUDED_SUB) do if k:find(sub, 1, true) then return true end end
    return false
end
local data
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function call(name, ...) local f = _G[name]; if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3] end end
local function plain(v) if type(v) ~= "string" then return nil end; if ns.NoSecret then v = ns.NoSecret(v) end; return type(v) == "string" and v or nil end
-- a boolean from the client may be a secret value: unknown (nil) then, never branched on
local function flag(name, ...) local v = call(name, ...); if ns.NoSecret then v = ns.NoSecret(v) end; return v == true end
local function key(s) return tostring(s or ""):lower():gsub("^%s+", ""):gsub("%s+$", "") end

function CS.SetData(t) data = nil; CS.raw = type(t) == "table" and t or nil end
function CS.Entries()
    local out = {}
    for _, e in ipairs(CS.raw or ns.EncountersForever or {}) do
        if type(e) == "table" and type(e.name) == "string" and type(e.instance) == "string" and not excluded(e.instance) then out[#out + 1] = e end
    end
    return out
end
function CS.Find(name)
    local k = key(name)
    for _, e in ipairs(CS.Entries()) do if key(e.name) == k then return e end end
end

local function sheet(e)
    local lines = {}
    for _, m in ipairs(e.mechanics or {}) do lines[#lines + 1] = "- " .. tostring(m) end
    local r = e.roles or {}
    for _, role in ipairs({ "tank", "healer", "dps" }) do
        if type(r[role]) == "string" and r[role] ~= "" then lines[#lines + 1] = role:sub(1, 1):upper() .. role:sub(2) .. ": " .. r[role] end
    end
    return lines
end

-- -> { name, verified, text }
function CS.Target()
    if not flag("UnitExists", "target") then return { verified = false, text = L["No target: select a boss, then ask again."] } end
    if flag("UnitIsPlayer", "target") then
        local _, token = call("UnitClass", "target")
        local cls = plain(token) and (token:sub(1, 1) .. token:sub(2):lower()) or "player"
        local nm = flag("UnitIsInMyGuild", "target") and plain(call("UnitName", "target")) or ("Non-guild " .. cls)
        return { name = nm, verified = false, text = nm .. ": " .. L["a player, no cheat-sheet."] }
    end
    local name = plain(call("UnitName", "target"))
    if not name then return { verified = false, text = L["No target: select a boss, then ask again."] } end
    local e = CS.Find(name)
    local lines = e and e.verified == true and sheet(e) or {}
    if #lines == 0 then return { name = name, verified = false, text = name .. ": " .. L["no mechanics yet (not verified)."] } end
    return { name = name, verified = true, text = name .. " (" .. tostring(e.instance or "?") .. ")\n" .. table.concat(lines, "\n") }
end

-- link, "item:123" or a bare id -> { rank, list, text }
function CS.Item(arg)
    arg = tostring(arg or "")
    local id = tonumber(arg:match("item:(%d+)") or arg:match("^%s*(%d+)%s*$"))
    if not id then return { text = L["Give an item link or id: /john item [link]"] } end
    local rank, list = nil, nil
    if ns.BiS and ns.BiS.RankOf then rank, list = ns.BiS.RankOf(id) end
    rank = tonumber(rank)
    if rank then return { id = id, rank = rank, list = list, text = string.format(L["On your BiS list: rank %.0f on %s."], rank, tostring(list or "?")) } end
    return { id = id, text = L["Not on your BiS list."] }
end

-- link, "item:123" or a bare id (an empty argument is not one)
function CS.LooksLikeItem(arg)
    arg = tostring(arg or "")
    return arg:find("item:%d+") ~= nil or arg:match("^%s*%d+%s*$") ~= nil
end

function CS.Slash(msg)
    msg = tostring(msg or "")
    local arg = msg:match("^item%s*(.*)$")
    local r = arg and CS.Item(arg) or CS.Target()
    say(r.text)
    return r
end

local TL = ns.Tools
if TL and TL.Register then
    TL.Register("john.cheat_sheet", { kind = "read", desc = "Boss cheat-sheet for the current target from the encounters data; verified false and 'no mechanics yet' when there is none",
        returns = "{ name, verified, text }", run = function() local r = CS.Target(); return { name = r.name, verified = r.verified, text = r.text:sub(1, 400) } end })
    TL.Register("john.item_verdict", { kind = "read", desc = "Whether an item is on the player's BiS list (rank only: list names are the player's own words and stay local)",
        returns = "{ rank, text }", args = { id = { type = "id", req = true } },
        run = function(a) local r = CS.Item(a.id); return { rank = r.rank, text = r.rank and string.format(L["On your BiS list: rank %.0f."], r.rank) or r.text } end })
end

return CS
