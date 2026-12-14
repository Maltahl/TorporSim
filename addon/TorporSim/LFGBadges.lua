-- TorporSim: LFGBadges.lua (F412). Providers for the Group Finder cards (LFGCards.lua): chips "needs quest X" (a quest you hold for that
-- dungeon, Journal.lua / guild data), "drops your BiS" (BiS.lua run-next scoring), "Route N steps" (dungeon routes), the Raid-Helper events
-- as cards ("Sign up" shows the site event link) and the signed-up players of the next raid as applicants for the raid leader.
-- Reads only our own data and the signed TorporSync pack (Updates.lua / Raid.lua); no client call except item icons. Every dependency
-- is optional: a missing module or data gives no chip, never an error. Non-guild players are only ever "Non-guild <Class>" (LFGCards.Label).
local _, ns = ...
local LB = {}
ns.LFGBadges = LB

LB.SITE = "https://aggro.torpor.dk/events"
LB.ICON_QUEST = "Interface\\GossipFrame\\AvailableQuestIcon"
LB.ICON_ROUTE = "Interface\\Icons\\INV_Misc_Map_01"
LB.MAX_EVENTS = 5

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function C() return ns.LFGCards end
local function now() return tonumber((pc(_G.time))) or 0 end
-- text from the signed pack is data: no escapes (|), no control characters, a length cap
local function clean(v, max)
    if type(v) ~= "string" then return nil end
    v = v:gsub("[%c|]", ""):sub(1, max or 64)
    return v ~= "" and v or nil
end
local function safeUrl(u)
    if type(u) == "string" and #u <= 200 and u:find("^https://aggro%.torpor%.dk/[%w%-%._~/%?=&#]*$") then return u end
end

---------------------------------------------------------------- instances
local function data() local GD = ns.GD; local d = GD and pc(GD.Data); return type(d) == "table" and d or nil end
local function keysOf(n) local J = ns.Journal; local k = J and pc(J.NameKeys, n); return type(k) == "table" and k or { tostring(n or ""):lower() } end
local function sameName(a, b)
    for _, x in ipairs(keysOf(a)) do for _, y in ipairs(keysOf(b)) do if x == y then return true end end end
    return false
end
-- name ("The Deadmines", "Deadmines") -> the guild data's instance record, or nil
function LB.Inst(name)
    local d = data()
    if not d or type(name) ~= "string" or name == "" then return nil end
    for _, i in ipairs(type(d.inst) == "table" and d.inst or {}) do if type(i) == "table" and i.n and sameName(i.n, name) then return i end end
end
-- the instance of a board row's activity id (C_LFGList activity name)
function LB.InstOfActivity(id)
    local L = _G.C_LFGList
    local info = L and id and pc(L.GetActivityInfoTable, id)
    local n = type(info) == "table" and info.fullName
    if type(n) ~= "string" then return nil end
    return LB.Inst(n) or LB.Inst((n:gsub("%s*%(.-%)%s*$", "")))
end

---------------------------------------------------------------- quests
-- { held = { qid }, need = { qid } } of the dungeon's quests for your class: in your log / still to take
function LB.Quests(inst)
    local out = { held = {}, need = {} }
    local J = ns.Journal
    if not (inst and J and J.QuestStatus) then return out end
    for _, q in ipairs(type(inst.q) == "table" and inst.q or {}) do
        if type(q) == "table" and q.id and (not J.ForPlayer or pc(J.ForPlayer, q) ~= false) then
            local st = pc(J.QuestStatus, q.id)
            if st == "log" then out.held[#out.held + 1] = q.id
            elseif st == "todo" and (not J.QuestVisible or pc(J.QuestVisible, q) ~= false) then out.need[#out.need + 1] = q.id end
        end
    end
    return out
end
local function qname(inst, id)
    for _, q in ipairs(inst and inst.q or {}) do if q.id == id and q.n then return q.n end end
    local J = ns.Journal
    return J and pc(J.QuestLabel, id) or ("quest " .. tostring(id))
end

---------------------------------------------------------------- BiS
-- ids of your missing BiS picks that drop in this instance
local function missingHere(inst)
    local B, LV = ns.BiS, ns.Level
    local miss = B and B.Missing and pc(B.Missing)
    local db = LV and LV.DB and pc(LV.DB)
    local out = {}
    if type(miss) ~= "table" or type(db) ~= "table" or not (B and B.PlaceOf) then return out end
    for id in pairs(miss) do
        local rec = db[id]
        local kind, place = pc(B.PlaceOf, rec and rec.src)
        if kind == "dungeon" and sameName(place, inst.n) then out[#out + 1] = id end
    end
    table.sort(out)
    return out
end
-- have, total of the list in use for picks that drop here
function LB.BisAt(inst)
    local B, LV = ns.BiS, ns.Level
    local miss = missingHere(inst)
    local list = B and ((B.InUse and pc(B.InUse)) or (B.Lists and (pc(B.Lists) or {})[1]))
    local db = LV and LV.DB and pc(LV.DB)
    local total = #miss
    if type(list) == "table" and type(db) == "table" and B.PlaceOf then
        local seen, n = {}, 0
        local function add(id)
            id = tonumber(id)
            local rec = id and db[id]
            if not rec or seen[id] then return end
            seen[id] = true
            local kind, place = pc(B.PlaceOf, rec.src)
            if kind == "dungeon" and sameName(place, inst.n) then n = n + 1 end
        end
        for _, id in pairs(list.set or {}) do add(id) end
        for _, picks in pairs(list.slots or {}) do for _, id in ipairs(picks) do add(id) end end
        if n >= #miss then total = n end
    end
    if total <= 0 then return nil end
    return total - #miss, total
end

---------------------------------------------------------------- chips
-- chips of one dungeon: { { kind, text, icon, tip } } (quest, bis, route); empty when nothing is known
function LB.Chips(name)
    local out = {}
    local inst = LB.Inst(name)
    if not inst then return out end
    local q = LB.Quests(inst).held
    if #q > 0 then
        local t = "needs quest " .. qname(inst, q[1]) .. (#q > 1 and (" +" .. (#q - 1)) or "")
        out[#out + 1] = { kind = "quest", text = t, icon = LB.ICON_QUEST, tip = "You hold " .. #q .. " quest(s) for " .. inst.n }
    end
    local B = ns.BiS
    local g, n
    if B and B.GainAt then g, n = pc(B.GainAt, inst.n) end
    if g and n and n > 0 then
        local ids, ic = missingHere(inst), nil
        if ids[1] and _G.GetItemIcon then ic = pc(_G.GetItemIcon, ids[1]) end
        out[#out + 1] = { kind = "bis", text = "drops your BiS (" .. n .. ")", icon = ic, tip = "Summed gain of your missing BiS picks here: " .. string.format("%.0f", g) }
    end
    local J, GD = ns.Journal, ns.GD
    local fl = GD and GD.Floors and GD.Floors()
    local dm = J and J.DungeonMap and fl and pc(J.DungeonMap, inst.n, fl)
    local r = type(dm) == "table" and dm.routes and dm.routes[1]
    if r and type(r.steps) == "table" and #r.steps > 0 then
        out[#out + 1] = { kind = "route", text = "Route " .. #r.steps .. " steps", icon = LB.ICON_ROUTE, tip = tostring(r.name or "route") }
    end
    return out
end
local function join(chips, icons)
    local p = {}
    for i, c in ipairs(chips) do
        local ic = icons and (type(c.icon) == "string" or type(c.icon) == "number") and not tostring(c.icon):find("[|%c]")
        p[i] = (ic and ("|T" .. c.icon .. ":12|t ") or "") .. c.text
    end
    return table.concat(p, "  ")
end
function LB.Line(name) return join(LB.Chips(name)) end
-- the row text with chip icons; cached per activity for a few seconds (the board repaints often, the lookups are not free)
LB.CACHE_SECS = 5
local rowCache = {}
function LB.RowLine(activity)
    local t, hit = now(), rowCache[activity]
    if hit and t - hit.t < LB.CACHE_SECS then return hit.line end
    local i = LB.InstOfActivity(activity)
    local line = i and join(LB.Chips(i.n), true) or ""
    if activity ~= nil then rowCache[activity] = { t = t, line = line } end
    return line
end

-- chips of an applicant's F197 card: only what they shared
function LB.ApplicantChips(rec)
    local out = {}
    if type(rec) ~= "table" then return out end
    local need = rec.quests and rec.quests.need
    if type(need) == "table" and #need > 0 then
        local J = ns.Journal
        local nm = J and pc(J.QuestLabel, need[1]) or ("quest " .. tostring(need[1]))
        out[#out + 1] = { kind = "quest", icon = LB.ICON_QUEST, text = "needs quest " .. nm .. (#need > 1 and (" +" .. (#need - 1)) or "") }
    end
    if type(rec.bis) == "table" and tonumber(rec.bis[1]) and (tonumber(rec.bis[2]) or 0) > 0 then
        out[#out + 1] = { kind = "bis", text = string.format("BiS %.0f/%.0f", rec.bis[1], rec.bis[2]) }
    end
    return out
end
function LB.ApplicantLine(rec) return join(LB.ApplicantChips(rec), true) end

-- providers for LFGCards' own card (what we send): the key is the dungeon name
function LB.Install()
    local c = C()
    if not (c and c.provider) then return end
    c.provider.quests = function(dkey)
        local i = LB.Inst(dkey)
        if not i then return nil end
        local q = LB.Quests(i)
        return q.held, q.need
    end
    c.provider.bis = function(dkey)
        local i = LB.Inst(dkey)
        if not i then return nil end
        return LB.BisAt(i)
    end
end

---------------------------------------------------------------- Raid-Helper events
function LB.EventCards()
    local U, out = ns.Updates, {}
    local list = U and U.SiteEvents and pc(U.SiteEvents)
    if type(list) ~= "table" then return out end
    local t = now()
    local R = ns.Raid
    local nr = R and R.NextRaid and pc(R.NextRaid)
    for _, e in ipairs(list) do
        local s = type(e) == "table" and tonumber(e.start)
        local title = s and clean(e.title)
        if title and s >= t - 3600 then
            local signed = 0
            if type(nr) == "table" and nr.event == e.title and tonumber(nr.start) == s then
                for _, s in ipairs(nr.list or {}) do if s.status == "yes" or s.status == "maybe" then signed = signed + 1 end end
            end
            local url = LB.SITE
            local eid = e.id ~= nil and tostring(e.id) or ""
            if safeUrl(e.url) then url = e.url
            elseif #eid <= 64 and eid:match("^[%w_%-]+$") then url = LB.SITE .. "/" .. eid end
            out[#out + 1] = { title = title, start = s, kind = clean(e.kind, 16), signed = signed, url = url,
                text = string.format("%s  %s  %.0f signed up", title, (_G.date and _G.date("%a %H:%M", s)) or "", signed) }
        end
    end
    table.sort(out, function(a, b) return a.start < b.start end)
    while #out > LB.MAX_EVENTS do table.remove(out) end
    return out
end
-- the addon cannot open a browser: it shows the site event link to open (replaced in tests)
LB.show = function(url) pc(_G.print, "TorporSim: sign up for this event at " .. url) end
function LB.SignUp(card)
    if type(card) ~= "table" or type(card.url) ~= "string" then return nil end
    LB.show(card.url)
    return true
end

-- signed-up players of the next raid as applicants, for the raid leader (someone listing a group): yes and maybe, not me, not answered
local answered = {}
function LB.Reset() answered = {} end
local ROLE = { tank = "T", healer = "H" }
function LB.EventApplicants()
    local c, R = C(), ns.Raid
    local out = {}
    local l = c and c.Listing and pc(c.Listing)
    if not (c and c.Enabled and c.Enabled()) then return out end -- the consent gate: no sign-up applicants while group finder cards are off
    if not (type(l) == "table" and l.leader == true and R and R.NextRaid) then return out end
    local nr = pc(R.NextRaid)
    for _, e in ipairs(type(nr) == "table" and nr.list or {}) do
        local w = type(e) == "table" and clean(e.who)
        if w and (e.status == "yes" or e.status == "maybe") and not (ns.IsMe and pc(ns.IsMe, w))
            and not answered[w:lower()] then
            out[#out + 1] = { id = "ev:" .. w, from = w, t = now(), state = "new", signup = true, status = e.status,
                guild = c.guildMember and pc(c.guildMember, w) or false, cls = type(e.cls) == "string" and e.cls:upper() or nil,
                roles = ROLE[e.role] or "D", event = nr.event }
        end
    end
    return out
end
local function who(id) return tostring(id):match("^ev:(.+)$") end
function LB.InviteSignup(id)
    local c, name = C(), who(id)
    if not (c and name) then return nil, "gone" end
    if not (c.Enabled and c.Enabled()) then return nil, "off" end
    if answered[name:lower()] then return nil, "already answered" end
    local l = pc(c.Listing)
    if not (type(l) == "table" and l.leader == true) then return nil, "you are not the leader of a listing" end
    if _G.InCombatLockdown and pc(_G.InCombatLockdown) then return nil, "in combat" end
    local ok = c.invite((name:gsub(" ", "-")))
    if ok then answered[name:lower()] = true end
    return ok and true or nil, ok and nil or "invite failed"
end
function LB.DeclineSignup(id)
    local name = who(id)
    if not name then return nil, "gone" end
    answered[name:lower()] = true -- no whisper: a signed-up player never applied through the game's finder
    return true
end

LB.Install()
return LB
