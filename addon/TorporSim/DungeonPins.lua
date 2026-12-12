-- TorporSim: F159 dungeon Map tab extras (spec naowh-journal-deltas.md A; behaviour only). JournalView.lua draws; this file decides:
--   quest marks on boss pins: the guild data's route quest steps sit on the boss they name (tools/build-dungeon-floors.mjs); a boss
--     gets a mark when one of those quests is not turned in: gold while one is in your log, grey when you could still take it
--   boss pin states: killed this lockout (Log.lua kills via Journal.Killed) and the next boss in the data's order
--   shift-click pings: one spot to the group's TorporSim over Comm's group lane (consent "pings"; Comm.SendGroup holds it in combat
--     and chat lockdown and sends once after); a received ping shows for DP.TTL seconds, outsiders only as "Non-guild <Class>"
--   no automatic redraw in combat (live dots, zone changes, pings): DP.Redraw marks it and draws once after combat
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local DP = {}
ns.DungeonPins = DP

DP.KIND, DP.TTL, DP.MAX = "D", 60, 40
DP.pings = {} -- dungeon key -> { floor, x, y, label, who, t } (newest only; never saved)

local function now() return (_G.time or os.time)() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function clean(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("[|;%z\1-\31\127]", ""):gsub("%s+", " "):sub(1, DP.MAX)) end
local function dkey(name) local J = ns.Journal; return J and J.NameKeys and J.NameKeys(name)[1] or tostring(name or ""):lower() end
function DP.Key(floor, x, y) return string.format("%d:%.3f:%.3f", tonumber(floor) or 0, tonumber(x) or 0, tonumber(y) or 0) end

-- dm = Journal.DungeonMap -> { [DP.Key(floor, x, y)] = { state = "active"|"open", quests = { { id, text, state } } } }
function DP.QuestMarks(dm, api)
    local J, out, seen = ns.Journal, {}, {}
    for _, r in ipairs(dm and dm.routes or {}) do
        for _, s in ipairs(r.steps or {}) do
            if s.kind == "quest" and s.quest and s.x and s.y then
                local k = DP.Key(s.floor, s.x, s.y)
                local qs = J.StepState(s, api)
                if qs ~= "done" and not seen[k .. "#" .. s.quest] then
                    seen[k .. "#" .. s.quest] = true
                    local m = out[k] or { state = "open", quests = {} }
                    out[k] = m
                    local st = qs == "active" and "active" or "open"
                    m.quests[#m.quests + 1] = { id = s.quest, text = tostring(s.text or ""):gsub("^Quest: ", ""), state = st }
                    if st == "active" then m.state = "active" end
                end
            end
        end
    end
    for _, m in pairs(out) do table.sort(m.quests, function(a, b) if a.state ~= b.state then return a.state == "active" end return a.id < b.id end) end
    return out
end

-- pins in the data's order -> { [i] = "killed" | "next" | nil } for this lockout
function DP.BossStates(pins, inst)
    local J, out, nextSet = ns.Journal, {}, false
    local since = J.Since(inst, now())
    for i, p in ipairs(pins or {}) do
        if J.Killed(inst.n, p.boss, since) then out[i] = "killed"
        elseif not nextSet then out[i], nextSet = "next", true end
    end
    return out
end

---------------------------------------------------------------- pings
-- "1;<floor>;<x 0-1000>;<y 0-1000>;<dungeon>;<label>"
function DP.Body(dungeon, floor, x, y, label)
    return string.format("1;%d;%.0f;%.0f;%s;%s", tonumber(floor) or 1, (tonumber(x) or 0) * 1000, (tonumber(y) or 0) * 1000, clean(dungeon), clean(label))
end
function DP.Parse(body)
    local fl, x, y, d, l = tostring(body or ""):match("^1;(%d+);(%d+);(%d+);([^;]+);([^;]*)$")
    fl, x, y = tonumber(fl), tonumber(x), tonumber(y)
    if not fl or fl < 1 or fl > 20 or x > 1000 or y > 1000 or #d > DP.MAX or #l > DP.MAX then return nil end
    if (d .. l):find("[|%z\1-\31\127]") then return nil end -- a groupmate's text goes to chat and the map: no escape codes
    return { floor = fl, x = x / 1000, y = y / 1000, dungeon = d, label = l }
end
-- -> true | nil, why ("consent", "no group", "later" = held until combat ends)
function DP.Ping(dungeon, floor, x, y, label)
    if not (ns.Consent and ns.Consent.Get("pings")) then return nil, "consent" end
    if not (ns.Comm and ns.Comm.SendGroup) then return nil, "no comms" end
    local mid, why = ns.Comm.SendGroup(DP.KIND, DP.Body(dungeon, floor, x, y, label))
    if not mid then return nil, why end
    return true
end
-- a shift-click on a pin: the ping, or one line saying why not
function DP.Click(dungeon, floor, x, y, label)
    local ok, why = DP.Ping(dungeon, floor, x, y, label)
    local msg = ok and ("pinged " .. clean(label) .. " to your group")
        or why == "consent" and "map pings are off: turn on \"Ping map spots to my group\" in Settings > Privacy (or /tsim comms pings on)"
        or why == "later" and "ping held: it goes to your group when combat ends"
        or why == "no group" and "not in a group: nobody to ping" or ("ping not sent (" .. tostring(why) .. ")")
    pcall(print, "|cffF0B938TorporSim:|r " .. msg)
    return ok, why
end
function DP.OnPing(sender, body, _, guid)
    local p = DP.Parse(body)
    if not p then return end
    local who = tostring(sender or ""):match("^[^-]+") or "?"
    if not (ns.Comm and ns.Comm.InGuild and ns.Comm.InGuild(sender)) then
        local cls = type(_G.GetPlayerInfoByGUID) == "function" and guid and select(2, pcall(_G.GetPlayerInfoByGUID, guid))
        who = "Non-guild " .. (type(cls) == "string" and cls or "player")
    end
    p.who, p.t = who, now()
    DP.pings[dkey(p.dungeon)] = p
    pcall(print, string.format("|cffF0B938TorporSim:|r %s pinged %s (%s) on the dungeon map", who, p.label ~= "" and p.label or "a spot", p.dungeon))
    DP.Redraw()
end
-- the live pings of a dungeon (at most one: the newest)
function DP.Recent(dungeon)
    local p = DP.pings[dkey(dungeon)]
    if p and now() - p.t <= DP.TTL then return { p } end
    return {}
end

---------------------------------------------------------------- redraw out of combat only
function DP.Redraw()
    if inCombat() then DP.dirty = true; return end
    DP.dirty = nil
    local JV = ns.JournalView
    if JV and JV.Refresh then pcall(JV.Refresh) end
end
function DP.OnEvent(ev) if ev == "PLAYER_REGEN_ENABLED" and DP.dirty then DP.Redraw() end end
do
    local ok, f = pcall(_G.CreateFrame or error, "Frame")
    if ok and f and f.RegisterEvent then pcall(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED"); f:SetScript("OnEvent", function(_, ev) DP.OnEvent(ev) end) end
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS[DP.KIND] = 1 end
if ns.Comm and ns.Comm.Register then ns.Comm.Register(DP.KIND, DP.OnPing, "pings", nil, { group = true }) end

---------------------------------------------------------------- John tools (F300)
local function mapOf(name)
    local GD, J = ns.GD, ns.Journal
    local dm = J.DungeonMap(name, GD and GD.Data and GD.Data() and GD.Data().floors)
    if not dm then error("no dungeon map for that name", 0) end
    return dm
end
local TL = ns.Tools
if TL then
    TL.Register("dungeonmap.quest_pins", { kind = "read", desc = "Bosses of a dungeon that your open quests need: per boss its floor, gold (one is in your log) or open (you could take it), and the quests",
        args = { dungeon = { type = "string", req = true, max = 60 } }, returns = "{ { boss, floor, state, quests = { text } } }", run = function(a)
            local dm, out = mapOf(a.dungeon), {}
            local marks = DP.QuestMarks(dm)
            for _, p in ipairs(dm.pins) do
                local m = marks[DP.Key(p.floor, p.x, p.y)]
                if m then
                    local q = {}
                    for _, x in ipairs(m.quests) do q[#q + 1] = x.text end
                    out[#out + 1] = { boss = p.boss, floor = dm.floors[p.floor] and dm.floors[p.floor].name or p.floor, state = m.state, quests = q }
                end
            end
            return out
        end })
    TL.Register("dungeonmap.route", { kind = "read", desc = "A dungeon's route as steps (route number, default the first), turned-in quests left out",
        args = { dungeon = { type = "string", req = true, max = 60 }, route = { type = "number", min = 1, max = 9 } }, returns = "{ name, steps = { { text, floor, state } } }", run = function(a)
            local dm = mapOf(a.dungeon)
            local r = dm.routes[a.route or 1]
            if not r then error("no such route", 0) end
            local steps = {}
            for _, s in ipairs(r.steps) do
                local qs = ns.Journal.StepState(s)
                if qs ~= "done" then steps[#steps + 1] = { text = s.text, floor = s.floor, state = qs } end
            end
            return { name = r.name, steps = steps }
        end })
    TL.Register("dungeonmap.ping", { kind = "prepare", desc = "Prepare a button that pings a boss's spot on the dungeon map to your group (needs the pings consent)",
        args = { dungeon = { type = "string", req = true, max = 60 }, boss = { type = "string", req = true, max = 60 } }, returns = "{ prepared = label }", run = function(a)
            local dm, want = mapOf(a.dungeon), a.boss:lower()
            for _, p in ipairs(dm.pins) do
                if p.boss:lower():find(want, 1, true) then
                    return { label = "Ping " .. p.boss, click = function() DP.Click(a.dungeon, p.floor, p.x, p.y, p.boss) end }
                end
            end
            error("no such boss on the map", 0)
        end })
end

return DP
