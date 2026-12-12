-- TorporSim: the guild LFG board, addon side (4.20 F413). The site's "Looking for group" panel (site/guild/lfg-board.js, aggro server/lfg.js) shows posts
-- from guildies; they come down to the game as guild cards in the TorporSim_Guild pack (TorporSync writes TorporSimGuildLfg = { at, posts = { { n, d, r,
-- need, t, at, src, c, l } } }, like Wants.lua). Cards show their time, are greyed after 30 minutes (Forever has no real-time feed: a card is only as
-- fresh as TorporSync's last download) and gone after 24 hours. The player's own live post is kept and exported (for TorporSync's upload) ONLY while
-- consent "lfg" is on (Consent.lua, off by default); turning it off clears it here and TorporSync deletes the uploaded one. Own character only: no alt
-- names, no gold, no mail. Never part of the John packs: John's tools below are reads that return counts, never a name or a note. Lua 5.1.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = {}
ns.Lfg = L

L.STALE, L.TTL, L.MAX, L.NOTE_MAX, L.AHEAD = 1800, 86400, 50, 120, 300
local ROLES = { tank = true, healer = true, dps = true, any = true }
local NEEDS = { tank = true, healer = true, dps = true }
-- the game rules: these raids are never offered anywhere; the names are built from pieces so they are not spelled out in the source
local BLOCK = { "mol" .. "tencore", "black" .. "wing", "zul" .. "gurub", "ahn" .. "qiraj", "nax" .. "xramas" } -- excluded-raid filter; compact forms: lowercase letters only

local function now() return (_G.time or os.time)() end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.lfg) ~= "table" then _G.TorporSimDB.lfg = {} end
    return _G.TorporSimDB.lfg
end
local function consent() local C = ns.Consent; return C and C.Get and C.Get("lfg") == true end

local function okDungeon(d)
    if type(d) ~= "string" or #d < 2 or #d > 48 or d:find("[%c<>&\"]") then return false end
    local compact = d:lower():gsub("[^%a]", "") -- "Zul-x", "Zul.x", "x Wing y": spacing and punctuation never hide a name
    for _, b in ipairs(BLOCK) do if compact:find(b, 1, true) then return false end end
    return true
end
L.OkDungeon = okDungeon -- LFGPost.lua (F414): the same dungeon-name gate for composed posts
local function okNote(t) return t == nil or (type(t) == "string" and #t <= L.NOTE_MAX and not t:find("[%c]")) end
local function okNeed(need)
    if need == nil then return true, {} end
    if type(need) ~= "table" or #need > 3 then return false end
    local seen, out = {}, {}
    for _, v in ipairs(need) do
        if not NEEDS[v] or seen[v] then return false end
        seen[v] = true; out[#out + 1] = v
    end
    return true, out
end
local function int(v, lo, hi) return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi end

-- one raw post -> a clean card or nil (malformed, over a cap, an excluded raid, expired, from the future)
local function clean(p, t)
    if type(p) ~= "table" then return nil end
    if type(p.n) ~= "string" or #p.n < 2 or #p.n > 48 or p.n:find("[%c<>]") then return nil end
    if not okDungeon(p.d) or not ROLES[p.r] or (p.src ~= "site" and p.src ~= "game") or not okNote(p.t) then return nil end
    local ok, need = okNeed(p.need)
    if not ok or not int(p.at, 1, 4e9) then return nil end
    if p.at > t + L.AHEAD or t - p.at >= L.TTL then return nil end
    local age = math.max(0, t - p.at)
    return { n = p.n, d = p.d, r = p.r, need = need, t = (p.t ~= "" and p.t) or nil, at = p.at, src = p.src, age = age, stale = age > L.STALE,
        c = type(p.c) == "string" and #p.c <= 16 and not p.c:find("[%c<>]") and p.c or nil, l = int(p.l, 1, 80) and p.l or nil }
end

-- the guild cards of the pack, newest first, at most MAX; t = now (unix s)
function L.Cards(t)
    t = t or now()
    local g, out = _G.TorporSimGuildLfg, {}
    if type(g) ~= "table" or type(g.posts) ~= "table" then return out end
    for i = 1, math.min(#g.posts, 200) do
        local c = clean(g.posts[i], t)
        if c then out[#out + 1] = c end
    end
    table.sort(out, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.n < b.n end)
    while #out > L.MAX do out[#out] = nil end
    return out
end

function L.AgeText(at, t)
    local m = math.floor(math.max(0, (t or now()) - at) / 60)
    if m < 1 then return "just now" end
    if m < 60 then return m .. " min ago" end
    local h = math.floor(m / 60)
    if h < 3 and m % 60 > 0 then return h .. " h " .. (m % 60) .. " min ago" end
    return h .. " h ago"
end

---------------------------------------------------------------- the player's own live post (consent "lfg")
local function playerName()
    local f = _G.UnitName
    if type(f) ~= "function" then return nil end
    local ok, first, surname = pcall(f, "player")
    if not ok or type(first) ~= "string" or first == "" then return nil end
    if type(surname) == "string" and surname ~= "" then return first .. " " .. surname end
    return first
end

-- f = { d = dungeon name | "any", r = role, need = { roles }, t = note } -> true | false, "consent" | "bad"
function L.SetLive(f)
    if not consent() then return false, "consent" end
    if type(f) ~= "table" or not okDungeon(f.d) or not ROLES[f.r] or not okNote(f.t) then return false, "bad" end
    local ok, need = okNeed(f.need)
    local n = playerName()
    if not ok or not n or #n < 2 or #n > 48 then return false, "bad" end
    db().live = { n = n, d = f.d, r = f.r, need = need, t = (f.t ~= "" and f.t) or nil, at = now() }
    return true
end
function L.Live()
    local l = db().live
    if type(l) == "table" and consent() then return l end
end
function L.ClearLive() local d = _G.TorporSimDB; if type(d) == "table" and type(d.lfg) == "table" then d.lfg.live = nil end end
-- consent withdrawn (Consent.Set fires CONSENT): the local post goes; TorporSync sees the key off and deletes what it uploaded
function L.OnConsent() if not consent() then L.ClearLive() end end

-- what TorporSync uploads (aggro POST /api/sync/lfg { posts }): nothing without the Yes, nothing older than 24 h
function L.Export(t)
    local l = L.Live()
    if not l or (t or now()) - l.at >= L.TTL then return nil end
    return { posts = { { n = l.n, dungeon = l.d, role = l.r, need = l.need, note = l.t, at = l.at } } }
end

if ns.On then ns.On("CONSENT", L.OnConsent) end

---------------------------------------------------------------- John tools (F300): reads only, counts and no names
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("lfg.board", { kind = "read", desc = "How many guildmates look for a group per dungeon right now (counts only: no names, no notes)",
        args = { dungeon = { type = "string", max = 48 } }, returns = "{ total, fresh, by = [{ d, n, fresh }] }",
        run = function(a)
            local by, order, total, fresh = {}, {}, 0, 0
            for _, c in ipairs(L.Cards()) do
                if not a.dungeon or a.dungeon == "" or c.d:lower() == a.dungeon:lower() then
                    local e = by[c.d]
                    if not e then e = { d = c.d, n = 0, fresh = 0 }; by[c.d] = e; order[#order + 1] = e end
                    e.n = e.n + 1; total = total + 1
                    if not c.stale then e.fresh = e.fresh + 1; fresh = fresh + 1 end
                end
            end
            table.sort(order, function(x, y) if x.n ~= y.n then return x.n > y.n end return x.d < y.d end)
            while #order > 10 do order[#order] = nil end
            return { total = total, fresh = fresh, by = order }
        end })
    Tools.Register("lfg.status", { kind = "read", desc = "Whether sharing your looking-for-group post is on, and whether you have a live post",
        returns = "{ consent, live }", run = function() return { consent = consent(), live = L.Live() ~= nil } end })
end
