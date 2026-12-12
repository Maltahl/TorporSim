-- TorporSim: raid prep (F196, spec naowh-raid-tools.md sections 4.1-4.5, 4.4 for the defensive cue).
--   Reminder timeline: per boss, reminders shown at set seconds counted from the pull (ENCOUNTER_START anchor), or from a boss cast,
--   an emote/yell, or a long boss cast. Everything cancels at ENCOUNTER_END or on the next ENCOUNTER_START. Filters: role, melee/ranged,
--   class, first name. Cast/emote events are listened for only while a loaded reminder needs them; a secret spell ID or emote text skips
--   the trigger (long casts need no ID).
--   Strip: eight marker buttons, clear, Ready check, Pull countdown. Marker buttons are secure (raidtarget/worldmarker attributes, never
--   SetRaidTarget from Lua); every layout change waits for PLAYER_REGEN_ENABLED. Ready/Pull are plain buttons acting from OnClick only.
-- Clean-room: behaviour from the spec only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local RP = {}
ns.RaidPrep = RP

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function inCombat() local f = _G.InCombatLockdown; local ok, v = pcall(f or function() end); return ok and v and true or false end
local function now() local f = _G.GetTime; return f and f() or 0 end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function say(t) print("TorporSim: " .. t) end

---------------------------------------------------------------- state
local KINDS = { text = true, bar = true, icon = true, defensive = true }
local TRIGGERS = { pull = true, cast = true, emote = true, long = true }
local function list(v)
    local o = {}
    if type(v) == "table" then for _, x in ipairs(v) do if type(x) == "string" and #o < 10 then o[#o + 1] = x:sub(1, 40):lower() end end end
    return o
end
local function str80(v, d) return type(v) == "string" and v:sub(1, 80) or d end
local function numOrNil(v) v = tonumber(v); if v and v == v and v > -1e9 and v < 1e9 then return v end end
local function clamp(v, lo, hi, d) v = tonumber(v); if not v or v ~= v then v = d end; return math.max(lo, math.min(hi, v)) end
-- one reminder from any table: plain values only, defaults filled, every field bounded (the table lives in SavedVariables)
local function normalise(r, id)
    local n = {
        id = id, enc = numOrNil(r.enc) or 0, boss = type(r.boss) == "string" and r.boss:sub(1, 60) or "", on = r.on ~= false,
        kind = KINDS[r.kind] and r.kind or "text", text = type(r.text) == "string" and r.text:sub(1, 80) or "",
        lead = (numOrNil(r.lead) or -1) >= 0 and numOrNil(r.lead) or nil, trigger = TRIGGERS[r.trigger] and r.trigger or "pull", times = {}, phase = numOrNil(r.phase),
        castID = numOrNil(r.castID), emote = type(r.emote) == "string" and r.emote:sub(1, 80) or nil, count = str80(r.count, ""),
        long_cast_secs = numOrNil(r.long_cast_secs) and clamp(r.long_cast_secs, 0, 120, 0) or nil,
        roles = list(r.roles), ranges = list(r.ranges), classes = list(r.classes), names = list(r.names),
        say = r.say == true, sound = numOrNil(r.sound), aura_cue = str80(r.aura_cue, "none"), spellID = numOrNil(r.spellID),
    }
    for _, t in ipairs(type(r.times) == "table" and r.times or { 0 }) do
        if type(t) == "number" and t >= 0 and t < 7200 and #n.times < 30 then n.times[#n.times + 1] = t end
    end
    if #n.times == 0 then n.times[1] = 0 end
    return n
end

local cleanHits
local checked -- the SavedVariables table already sanitised this session
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.raidPrep) ~= "table" then d.raidPrep = {} end
    local r = d.raidPrep
    if checked ~= r then
        checked = r
        if type(r.bar) ~= "table" then r.bar = {} end
        local b = r.bar
        b.on = b.on == true
        if b.show ~= "raid" and b.show ~= "group" and b.show ~= "always" then b.show = "raid" end
        b.size = clamp(b.size, 16, 48, 24); b.pullSeconds = clamp(b.pullSeconds, 3, 30, 10); b.utility = b.utility ~= false
        local src, out, used, top = type(r.reminders) == "table" and r.reminders or {}, {}, {}, 0
        for _, x in ipairs(src) do if type(x) == "table" and #out < 100 then
            local id = numOrNil(x.id)
            if id and (id < 1 or id ~= math.floor(id) or used[id]) then id = nil end
            out[#out + 1] = { x = x, id = id }
            if id then used[id] = true; top = math.max(top, id) end
        end end
        local nxt = math.max(numOrNil(r.nextId) or 1, top + 1)
        for i, o in ipairs(out) do
            if not o.id then o.id = nxt; nxt = nxt + 1 end
            out[i] = normalise(o.x, o.id)
        end
        r.reminders, r.nextId = out, nxt
        r.bigHits = cleanHits(r.bigHits)
    end
    return r
end
RP.db = db

---------------------------------------------------------------- F209 big hits: fitted on the site from our own probe/FightReplay logs, handed to us as data
local EXCLUDED_RAIDS = { "molten core", "blackwing", "zul'gurub", "zul gurub", "ahn'qiraj", "ahnqiraj", "naxxramas" } -- excluded-raid filter
local function raidOk(raid) -- a raid name must be present and not one of the five excluded raids (curly apostrophes folded)
    if type(raid) ~= "string" or raid == "" then return false end
    local r = raid:lower():gsub("\226\128[\152\153]", "'")
    for _, k in ipairs(EXCLUDED_RAIDS) do if r:find(k, 1, true) then return false end end
    return true
end
cleanHits = function(listIn)
    local out = {}
    for _, x in ipairs(type(listIn) == "table" and listIn or {}) do
        if type(x) == "table" and #out < 60 and raidOk(x.raid) then
            local times = {}
            for _, t in ipairs(type(x.times) == "table" and x.times or {}) do
                if type(t) == "number" and t == t and t >= 0 and t < 7200 and #times < 30 then times[#times + 1] = t end
            end
            table.sort(times)
            local enc, boss = numOrNil(x.enc) or 0, type(x.boss) == "string" and x.boss:sub(1, 60) or ""
            if #times > 0 and (enc ~= 0 or boss ~= "") then out[#out + 1] = { enc = enc, boss = boss, raid = x.raid:sub(1, 60), times = times } end
        end
    end
    return out
end
-- list of { enc, boss, raid, times = { seconds from the pull } }; returns how many bosses were stored (a non-table keeps the store)
function RP.SetBigHits(listIn)
    if type(listIn) ~= "table" then return #(db().bigHits or {}) end
    local out = cleanHits(listIn)
    db().bigHits = out
    return #out
end
function RP.BigHits(eid, name)
    local h = db().bigHits
    if type(h) ~= "table" then return nil end
    for _, x in ipairs(h) do
        if type(x) == "table" and type(x.times) == "table" and raidOk(x.raid) and ((x.enc or 0) ~= 0 and x.enc == eid or (x.enc or 0) == 0 and tostring(x.boss or ""):lower() == tostring(name or ""):lower()) then return x.times end
    end
end
function RP.DefCue() return db().defCue ~= false end
function RP.SetDefCue(on) db().defCue = on == true end

function RP.Add(r)
    local d = db()
    if #d.reminders >= 100 then return nil, "full" end
    local n = normalise(r, d.nextId)
    d.nextId = d.nextId + 1
    d.reminders[#d.reminders + 1] = n
    return n
end
function RP.Remove(id)
    local rs = db().reminders
    for i, r in ipairs(rs) do if r.id == id then table.remove(rs, i); return true end end
end
function RP.Reminder(id) for _, r in ipairs(db().reminders) do if r.id == id then return r end end end

---------------------------------------------------------------- load filter (4.1)
local RANGED_CLASS = { PRIEST = true, HUNTER = true, MAGE = true, WARLOCK = true }
-- the player: role (lowercase), "ranged"/"melee", class token, first name. Forever has one spec per class: healers are ranged; caster
-- druid/shaman specs would need the spec ID (RP.casterSpec, unset: melee) - an in-game probe
function RP.Me()
    local _, cls = pc(_G.UnitClass, "player")
    local role = pc(_G.UnitGroupRolesAssigned, "player")
    role = type(role) == "string" and role:lower() or "none"
    if role == "damager" then role = "dps" end
    local ranged = RANGED_CLASS[cls] or role == "healer" or (RP.casterSpec and RP.casterSpec(cls)) or false
    local name = pc(_G.UnitName, "player")
    return { role = role, range = ranged and "ranged" or "melee", class = cls or "", name = type(name) == "string" and name:lower() or "" }
end
local function anyOf(set, v) if #set == 0 then return true end for _, x in ipairs(set) do if x == v then return true end end return false end
function RP.Loads(r, eid, name)
    if not r.on then return false end
    if r.enc ~= 0 then if r.enc ~= eid then return false end
    elseif (r.boss or ""):lower() ~= tostring(name or ""):lower() then return false end
    local me = RP.Me()
    return anyOf(r.roles, me.role) and anyOf(r.ranges, me.range) and anyOf(r.classes, me.class:lower()) and anyOf(r.names, me.name)
end

---------------------------------------------------------------- timers and the shown list
local timers = {}
local function sched(dt, fn)
    local C = _G.C_Timer
    if not (C and C.NewTimer) then return nil end
    local t = C.NewTimer(math.max(0, dt), function() pcall(fn) end)
    timers[#timers + 1] = t
    return t
end
local function cancelAll() for _, t in ipairs(timers) do pcall(t.Cancel, t) end timers = {} end

RP.shown = {}
-- display: the Tracker timeline strip (and tests) hook OnShow(entry); entry = { rem =, dur =, at = }
function RP.Fire(rem, dur)
    local e = { rem = rem, dur = dur, at = now() }
    if rem.kind == "defensive" then e.cue = RP.Cue() end
    RP.shown[#RP.shown + 1] = e
    while #RP.shown > 20 do table.remove(RP.shown, 1) end
    if rem.sound ~= nil and _G.PlaySound then pcall(_G.PlaySound, tonumber(rem.sound) or (_G.SOUNDKIT and _G.SOUNDKIT.RAID_WARNING)) end
    if RP.OnShow then pcall(RP.OnShow, e) end
end
-- 4.2: moment T shows at T - min(lead, T) for min(lead, T) seconds; `base` seconds are already behind (a trigger offset)
local function scheduleShows(rem, base)
    for _, T in ipairs(rem.times) do
        local lead = math.min(rem.lead or (rem.kind == "defensive" and 3 or 8), T)
        sched(base + T - lead, function() RP.Fire(rem, lead) end)
    end
end

---------------------------------------------------------------- events needed (5): registered only while a loaded reminder uses them
local CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_STOP" }
local EMOTE_EVENTS = { "CHAT_MSG_RAID_BOSS_EMOTE", "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_EMOTE" }
local registered = {}
function RP.Registered() return registered end
local function listen(events, unit)
    for _, e in ipairs(events) do
        if not registered[e] then
            registered[e] = true
            local f = RP.frame
            if f then
                if unit and f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, e, "boss1", "boss2", "boss3", "boss4", "boss5", "target", "focus")
                else pcall(f.RegisterEvent, f, e) end
            end
        end
    end
end
local function unlistenAll()
    for e in pairs(registered) do if RP.frame then pcall(RP.frame.UnregisterEvent, RP.frame, e) end end
    registered = {}
end

---------------------------------------------------------------- encounter lifecycle
local loaded, castN, seenGuid, started, emoteN, longT
function RP.Loaded() return loaded or {} end
function RP.CastCount(spell) return castN and castN[spell] or 0 end

local function stop()
    cancelAll(); unlistenAll()
    loaded, castN, seenGuid, started, emoteN, longT = nil, nil, nil, nil, nil, nil
end

local function onStart(eid, name)
    stop()
    if secret(eid) or secret(name) then return end
    loaded, castN, seenGuid, started, emoteN = {}, {}, {}, {}, 0
    local needCast, needEmote = false, false
    for _, r in ipairs(db().reminders) do
        if RP.Loads(r, eid, name) then
            loaded[#loaded + 1] = r
            if r.trigger == "pull" then if not r.phase or tonumber(r.phase) == nil or tonumber(r.phase) <= 1 then scheduleShows(r, 0) end
            elseif r.trigger == "cast" or r.trigger == "long" then needCast = true
            elseif r.trigger == "emote" then needEmote = true end
        end
    end
    if RP.DefCue() then
        local own = false
        for _, r in ipairs(loaded) do if r.kind == "defensive" and r.trigger == "pull" then own = true end end
        local times = not own and RP.BigHits(eid, name)
        if times then
            local r = { id = 0, kind = "defensive", trigger = "pull", boss = tostring(name or ""), enc = tonumber(eid) or 0, times = times, synthetic = true, text = "" }
            loaded[#loaded + 1] = r; scheduleShows(r, 0)
        end
    end
    if needCast then listen(CAST_EVENTS, true) end
    if needEmote then listen(EMOTE_EVENTS) end
end

---------------------------------------------------------------- 4.3 count rules, casts, emotes
-- "" every; "odd"/"even"; list of N, A-B, N+ separated by commas/spaces
function RP.RuleHit(rule, n)
    rule = tostring(rule or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if rule == "" then return true end
    if rule == "odd" then return n % 2 == 1 end
    if rule == "even" then return n % 2 == 0 end
    for tok in rule:gmatch("[^,%s]+") do
        local a, b = tok:match("^(%d+)%-(%d+)$")
        if a then if n >= tonumber(a) and n <= tonumber(b) then return true end
        elseif tok:match("^%d+%+$") then if n >= tonumber(tok:match("%d+")) then return true end
        elseif tonumber(tok) == n then return true end
    end
    return false
end

local BOSS = { boss1 = true, boss2 = true, boss3 = true, boss4 = true, boss5 = true }
local CASTERS = { boss1 = true, boss2 = true, boss3 = true, boss4 = true, boss5 = true, target = true, focus = true }
local function countCast(spell)
    castN[spell] = (castN[spell] or 0) + 1
    local n = castN[spell]
    for _, r in ipairs(loaded) do
        if r.trigger == "cast" and r.castID == spell and RP.RuleHit(r.count, n) then scheduleShows(r, 0) end
    end
end

-- one group per running long cast: the tokens that carry the same mob, and its pending timers. A boss token owns its cast (its stop
-- ends it); target/focus tokens only ride along, and leaving one removes just that token.
local function isBoss(u) return BOSS[u] == true end
local function hasBoss(g) for u in pairs(g.units) do if isBoss(u) then return true end end return false end
local function cancelGroup(g) for _, t in ipairs(g.timers) do pcall(t.Cancel, t) end g.dead = true end
local function leave(unit) -- the token's cast ended or moved on
    local keep = {}
    for _, g in ipairs(longT or {}) do
        if g.units[unit] then
            if isBoss(unit) then g.units = {} else g.units[unit] = nil end
        end
        if next(g.units) then keep[#keep + 1] = g else cancelGroup(g) end
    end
    longT = keep
end
function RP.LongGroups() return #(longT or {}) end
local function sameMob(g, unit)
    for u in pairs(g.units) do
        if isBoss(u) and isBoss(unit) then return false end -- two boss tokens are two mobs
        if pc(_G.UnitIsUnit, unit, u) == true then return true end
    end
    return false
end
local function startLong(unit)
    local t = now()
    for _, g in ipairs(longT or {}) do
        if t - g.t < 0.3 and not g.units[unit] and sameMob(g, unit) then g.units[unit] = true; return end
    end
    leave(unit) -- a new cast on this token replaces its previous one
    local g = { t = t, units = { [unit] = true }, timers = {} }
    longT = longT or {}
    longT[#longT + 1] = g
    for _, r in ipairs(loaded) do
        if r.trigger == "long" and r.long_cast_secs then
            local timer = sched(r.long_cast_secs, function() scheduleShows(r, 0) end)
            if timer then g.timers[#g.timers + 1] = timer end
        end
    end
end

local function onCast(e, unit, guid, spell)
    if not loaded or type(unit) ~= "string" or not CASTERS[unit] then return end
    if e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_CHANNEL_START" then
        startLong(unit)
        if BOSS[unit] and not secret(spell) and spell then
            if not secret(guid) and guid then seenGuid[guid] = true else started[spell] = true end
            countCast(spell)
        end
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" then
        if BOSS[unit] and not secret(spell) and spell then
            if not secret(guid) and guid then
                if seenGuid[guid] then seenGuid[guid] = nil else countCast(spell) end
            elseif started[spell] then started[spell] = nil else countCast(spell) end
        end
    else -- STOP / INTERRUPTED / CHANNEL_STOP: the long cast ends when its token stops
        leave(unit)
    end
end
function RP.TargetMoved(token) leave(token or "target") end -- a boss-token cast does not care where you look

local function onEmote(text)
    if not loaded then return end
    emoteN = emoteN + 1
    local low = (not secret(text) and type(text) == "string") and text:lower() or nil
    for _, r in ipairs(loaded) do
        if r.trigger == "emote" then
            local want = (r.emote or ""):lower()
            if want ~= "" then
                if low and low:find(want, 1, true) then scheduleShows(r, 0) end
            elseif RP.RuleHit(r.count, emoteN) then scheduleShows(r, 0) end
        end
    end
end

---------------------------------------------------------------- 4.4 defensive cue
-- our class table by name, best first; `known(name)` says whether the player knows the spell (out of combat spellbook read)
local DEF = { WARRIOR = { "Shield Wall", "Last Stand" }, PALADIN = { "Divine Protection", "Divine Shield" }, MAGE = { "Ice Block", "Mana Shield" },
    ROGUE = { "Evasion" }, DRUID = { "Barkskin", "Frenzied Regeneration" }, PRIEST = { "Power Word: Shield" }, HUNTER = { "Feign Death" },
    WARLOCK = { "Healthstone" }, SHAMAN = { "Healing Stream Totem" } }
function RP.Defensive(class, known)
    for _, name in ipairs(DEF[class] or {}) do
        if known(name) then return { name = name } end
    end
    return { potion = true, name = "Healing potion" } -- the best carried potion or healthstone line (F193)
end

-- the cue to show now: the best known defensive (icon + id; the cooldown swipe is a display sink fed by RP.CueDuration), else the potion line
local function spellKnown(name)
    local S = _G.C_Spell
    local info = S and S.GetSpellInfo and pc(S.GetSpellInfo, name)
    if type(info) ~= "table" or secret(info.spellID) or type(info.spellID) ~= "number" then return nil end
    local isKnown = _G.IsPlayerSpell and pc(_G.IsPlayerSpell, info.spellID)
    if isKnown ~= true then return nil end
    if not inCombat() and S.GetSpellCooldown then -- out of combat the cooldown is plain data
        local cd = pc(S.GetSpellCooldown, info.spellID)
        if type(cd) == "table" and not secret(cd.duration) and type(cd.duration) == "number" and cd.duration > 1.5 and (tonumber(cd.startTime) or 0) > 0 then return nil end
    end
    return info
end
function RP.Cue()
    local class = RP.Me().class
    local found
    local r = RP.Defensive(class and class:upper(), function(name) local i = spellKnown(name); if i then found = i; return true end end)
    if r.potion then return r end
    r.spellID, r.icon = found and found.spellID, found and found.iconID
    return r
end
-- display sink: a duration object for Cooldown:SetCooldownFromDurationObject, never compared
function RP.CueDuration(cue)
    local S = _G.C_Spell
    if not (cue and cue.spellID and S and S.GetSpellCooldownDuration) then return nil end
    return pc(S.GetSpellCooldownDuration, cue.spellID, true)
end

---------------------------------------------------------------- strip (4.5)
local MARKS = 8
local pendingCfg, frames = false, nil
local function isLead() return pc(_G.UnitIsGroupLeader, "player") == true or pc(_G.UnitIsGroupAssistant, "player") == true end
local function inRaid() return pc(_G.IsInRaid) == true end

-- the strip's layout as data: { key, kind, attrs, x }; Apply writes it out of combat only
function RP.Layout()
    local b, out, step = db().bar, {}, db().bar.size + 2
    for i = 1, MARKS do
        out[#out + 1] = { key = "m" .. i, kind = "marker", x = (i - 1) * step, attrs = { type1 = "raidtarget", marker1 = i, action1 = "set",
            type2 = "worldmarker", marker2 = i, action2 = "set", ["shift-type1"] = "raidtarget", ["shift-marker1"] = i, ["shift-action1"] = "clear",
            ["shift-type2"] = "worldmarker", ["shift-marker2"] = i, ["shift-action2"] = "clear" } }
    end
    out[#out + 1] = { key = "clear", kind = "clear", x = MARKS * step, attrs = { type1 = "raidtarget", marker1 = 0, action1 = "clear",
        type2 = "worldmarker", marker2 = 0, action2 = "clear" } }
    if b.utility then
        out[#out + 1] = { key = "ready", kind = "ready", x = (MARKS + 1) * step + 6, attrs = {} }
        out[#out + 1] = { key = "pull", kind = "pull", x = (MARKS + 1) * step + 6 + 44, attrs = {} }
    end
    return out
end

function RP.SetAttribute(btn, k, v) if btn and btn.SetAttribute then btn:SetAttribute(k, v) end end
function RP.SetPoint(btn, x) if btn and btn.SetPoint then btn:ClearAllPoints(); btn:SetPoint("LEFT", RP.strip, "LEFT", x, 0) end end

local function makeButton(item)
    if not (_G.CreateFrame and RP.strip) then return nil end
    local plain = item.kind == "ready" or item.kind == "pull"
    local btn = _G.CreateFrame("Button", nil, RP.strip, plain and "UIPanelButtonTemplate" or "SecureActionButtonTemplate")
    local sz = db().bar.size
    if plain then
        btn:SetSize(42, sz); btn:SetText(item.kind == "ready" and L["Ready"] or L["Pull"])
        btn:SetScript("OnClick", function() if item.kind == "ready" then RP.Ready() else RP.Pull() end end)
    else
        btn:SetSize(sz, sz); btn:RegisterForClicks("AnyUp")
        local tex = btn:CreateTexture(nil, "ARTWORK"); tex:SetAllPoints()
        if item.kind == "marker" then tex:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. item.key:sub(2)) else tex:SetColorTexture(0.5, 0.1, 0.1, 0.8) end
        btn.tex = tex
    end
    return btn
end

-- apply the layout; in combat only mark it pending (PLAYER_REGEN_ENABLED applies it once)
function RP.Button(key) return frames and frames[key] end
-- one place that parents and anchors the strip above the Tracker window (out of combat only; Apply and Attach both come here)
function RP.anchorStrip()
    local f, p = RP.strip, RP.parent
    if not f then return end
    if inCombat() then pendingCfg = true; return end
    -- never relative to the Tracker (its combat-time SetHeight/StartMoving would taint a protected frame): copy its offset on UIParent
    local left, top
    if p and p.IsShown and p:IsShown() then left, top = pc(p.GetLeft, p), pc(p.GetTop, p) end
    f:ClearAllPoints()
    if type(left) == "number" and type(top) == "number" then f:SetPoint("BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", left, top + 2)
    else f:SetPoint("TOP", _G.UIParent, "TOP", 0, -60) end
end
function RP.Apply()
    if inCombat() then pendingCfg = true; return false end
    pendingCfg = false
    if _G.CreateFrame and not RP.strip then
        local ok, f = pcall(_G.CreateFrame, "Frame", nil, _G.UIParent)
        if ok then RP.strip = f end
    end
    if RP.strip then RP.strip:SetHeight(db().bar.size); RP.anchorStrip() end
    frames = frames or {}
    local shown
    for _, item in ipairs(RP.Layout()) do
        frames[item.key] = frames[item.key] or makeButton(item)
        local btn = frames[item.key]
        for k, v in pairs(item.attrs) do RP.SetAttribute(btn, k, v) end
        RP.SetPoint(btn, item.x)
        if btn and btn.SetSize and item.kind ~= "ready" and item.kind ~= "pull" then btn:SetSize(db().bar.size, db().bar.size) end
        if btn and (item.kind == "ready" or item.kind == "pull") then btn:Show() end
        shown = true
    end
    if not db().bar.utility then for _, k in ipairs({ "ready", "pull" }) do if frames[k] then frames[k]:Hide() end end end
    if RP.strip and _G.RegisterStateDriver then
        local cond = db().bar.on and (db().bar.show == "always" and "show" or db().bar.show == "group" and "[group] show; hide" or "[group:raid] show; hide") or "hide"
        pcall(_G.RegisterStateDriver, RP.strip, "visibility", cond)
        if RP.strip.SetWidth then RP.strip:SetWidth((MARKS + 1) * (db().bar.size + 2) + 100) end
    end
    return shown
end

function RP.Configure(opts)
    local b = db().bar
    if type(opts) == "table" then for _, k in ipairs({ "on", "show", "size", "utility", "pullSeconds" }) do if opts[k] ~= nil then b[k] = opts[k] end end end
    b.on, b.utility = b.on == true, b.utility == true
    b.size = clamp(b.size, 16, 48, 24)
    b.pullSeconds = clamp(b.pullSeconds, 3, 30, 10)
    if b.show ~= "raid" and b.show ~= "group" and b.show ~= "always" then b.show = "raid" end
    return RP.Apply()
end

-- Tracker.lua makes its window, then hands it over: the strip is a thin row just above it
function RP.Attach(parent)
    if RP.parent ~= parent and parent and parent.HookScript then
        pcall(parent.HookScript, parent, "OnShow", function() RP.anchorStrip() end)
        pcall(parent.HookScript, parent, "OnHide", function() RP.anchorStrip() end)
    end
    RP.parent = parent
    if inCombat() then pendingCfg = true; return end
    RP.Apply()
end

-- the game's own dim of a placed world marker: the (possibly secret) boolean goes to the sink, never into an `if`
function RP.PaintMarker(btn, i)
    local active = pc(_G.IsRaidMarkerActive, i)
    if btn and btn.SetAlphaFromBoolean then pcall(btn.SetAlphaFromBoolean, btn, active, 0.4, 1) end
end

-- plain-button actions: called from OnClick only, never from an event or a timer
function RP.Ready()
    if inRaid() and not isLead() then say(L["Ready check needs the raid leader or an assist"]); return false end
    local C = _G.C_PartyInfo
    if C and C.DoReadyCheck then pcall(C.DoReadyCheck); return true end
end
function RP.Pull(seconds)
    if inRaid() and not isLead() then say(L["Pull countdown needs the raid leader or an assist"]); return false end
    local C = _G.C_PartyInfo
    if C and C.DoCountdown then pcall(C.DoCountdown, clamp(seconds, 3, 30, db().bar.pullSeconds)); return true end
end

---------------------------------------------------------------- events
function RP.OnEvent(e, ...)
    if e == "ENCOUNTER_START" then return pcall(onStart, ...) end
    if e == "ENCOUNTER_END" then return stop() end
    if e == "PLAYER_LOGIN" then RP.Apply(); return end
    if e == "PLAYER_REGEN_ENABLED" then if pendingCfg then RP.Apply() else RP.anchorStrip() end return end
    if e == "PLAYER_TARGET_CHANGED" then return RP.TargetMoved("target") end
    if e == "PLAYER_FOCUS_CHANGED" then return RP.TargetMoved("focus") end
    if e == "GROUP_ROSTER_UPDATE" or e == "PARTY_LEADER_CHANGED" then
        if RP.strip and RP.strip.SetAlpha then RP.strip:SetAlpha((inRaid() and not isLead()) and 0.35 or 1) end -- no lead: dimmed, marks still work
        return
    end
    if e == "RAID_TARGET_UPDATE" then
        if frames then for i = 1, MARKS do RP.PaintMarker(frames["m" .. i], i) end end
        return
    end
    if e:find("^UNIT_SPELLCAST_") then return pcall(onCast, e, ...) end
    if e:find("^CHAT_MSG_") then return pcall(onEmote, (...)) end
end
local HANDLED = { "PLAYER_LOGIN", "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_REGEN_ENABLED", "GROUP_ROSTER_UPDATE", "PARTY_LEADER_CHANGED", "RAID_TARGET_UPDATE",
    "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED" }
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs(HANDLED) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) RP.OnEvent(e, ...) end)
        RP.frame = f
    end)
end

function RP.Command(arg)
    arg = (arg or ""):lower():match("^%s*(%a*)")
    if arg == "on" or arg == "off" then RP.Configure({ on = arg == "on" }) end
    say(string.format(L["raid prep strip is %s, %d boss reminders (/tsim prep on|off)"], db().bar.on and "on" or "off", #db().reminders))
end

---------------------------------------------------------------- John tools (F300): reads and safe actions; Ready/Pull only as prepared buttons
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("raidprep.list", { kind = "read", desc = "Boss reminders: id, boss, trigger, seconds, on/off",
        returns = "{ { id, boss, trigger, times, on } ... } (max 20)",
        run = function()
            local o = {}
            for i, r in ipairs(db().reminders) do
                if i > 20 then break end
                local times = {}
                for k, t in ipairs(type(r.times) == "table" and r.times or {}) do times[k] = t end
                o[#o + 1] = { id = r.id, boss = r.boss, trigger = r.trigger, times = times, on = r.on }
            end
            return o
        end })
    Tools.Register("raidprep.set_enabled", { kind = "action", desc = "Turn one boss reminder on or off",
        args = { id = { type = "id", req = true }, on = { type = "boolean", req = true } },
        run = function(a) local r = RP.Reminder(a.id); if not r then error("no such reminder") end r.on = a.on; return true end })
    Tools.Register("raidprep.set_strip", { kind = "action", desc = "Show or hide the raid prep strip (marker buttons, Ready, Pull)",
        args = { on = { type = "boolean", req = true } },
        run = function(a) return RP.Configure({ on = a.on }) and true or "queued until combat ends" end })
    Tools.Register("raidprep.bighits", { kind = "read", desc = "Per-boss big-hit times (seconds from the pull) the defensive cue counts down to",
        returns = "{ { enc, boss, times } ... } (max 20)",
        run = function()
            local o, h = {}, db().bigHits
            for _, x in ipairs(type(h) == "table" and h or {}) do
                if #o >= 20 then break end
                if type(x) == "table" and type(x.times) == "table" and raidOk(x.raid) then
                    local t = {}; for k, v in ipairs(x.times) do t[k] = v end
                    o[#o + 1] = { enc = x.enc, boss = x.boss, times = t }
                end
            end
            return o
        end })
    Tools.Register("raidprep.set_defcue", { kind = "action", desc = "Turn the per-boss defensive cue (your class defensive, 3 s before a big hit) on or off",
        args = { on = { type = "boolean", req = true } },
        run = function(a) RP.SetDefCue(a.on); return true end })
    Tools.Register("raidprep.pull", { kind = "prepare", desc = "A Pull countdown button (leader/assist in a raid); one click starts it",
        run = function() return { label = L["Pull countdown"], click = function() RP.Pull() end } end })
    Tools.Register("raidprep.ready_check", { kind = "prepare", desc = "A Ready check button (leader/assist); one click starts it",
        run = function() return { label = L["Ready check"], click = function() RP.Ready() end } end })
end
return RP
