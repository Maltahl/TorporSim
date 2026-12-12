-- FrameRules.lua (F372): frame rules as data + TSF1 share strings. Spec: plater-rules-profiles.md (clean-room; Plater's code was never read).
-- A rule is a trigger (npc / aura / cast / event) plus a fixed list of effects, undone when the trigger ends. Never Lua: nothing in a
-- rule, or in a string a stranger pastes, is ever run; every field is checked against an allow-list and clamped.
-- Forever: a cast rule needs a plain spell ID (a secret one cannot match, the rule just does not fire); health_below with only tint
-- effects uses the F370 curve (MobHealth.Indicator, no branch), anything else branches through MobHealth.Below (nil = unknown = no fire).
-- Strings: "TSF1:" + base64(JSON) + "." + CRC32 (Import.lua PackString; the client has no deflate), 256 KB cap.
-- Data: TorporSimDB.frameRules = { profiles = { name = { rules = { {id, seq, rule} }, nextId, nextSeq } }, of = { [guid] = name } }.
-- Private data (alt names, gold, mail) is never part of a rule or a string.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local FR = {}
ns.FrameRules = FR

FR.PREFIX, FR.MAX_STRING, FR.MAX_RULES, FR.MAX_EFFECTS, FR.MAX_IDS, FR.VERSION = "TSF1", 256 * 1024, 100, 8, 32, 1
FR.MAX_PROFILES, FR.MAX_CAST_COLOURS = 20, 500
FR.dropped = 0 -- effects dropped by the last Sanitize/cleanBody pass (not drawn yet)
FR.EVENTS = { "added", "removed", "target", "cast_start", "health_below" }
FR.KINDS = { "npc", "aura", "cast", "event" }
FR.SHARE = { "profile", "rules", "npc_colours", "cast_colours", "aura_lists" }
local TINT = { bar = true, border = true, name = true }
local DEF_PRIORITY, NPC_PRIORITY = 60, 50

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function plain(v) return type(v) ~= "nil" and not secret(v) end
local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i = pcall(f, ...); if ok then return a, b, c, d, e, g, h, i end end
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function clamp(v, lo, hi, def) if not finite(v) then return def end return math.max(lo, math.min(hi, v)) end
local function inList(list, v) for _, x in ipairs(list) do if x == v then return true end end return false end
local function clean(s, max)
    if type(s) ~= "string" then return nil end
    local P = ns.Profiles
    if P and P.Clean then return P.Clean(s, max) end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[%c|]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""):sub(1, max or 48)
    return s ~= "" and s or nil
end

---------------------------------------------------------------- the allow-list: rule -> clean rule | nil, why
local function colour(c)
    if type(c) ~= "table" then return nil end
    return { clamp(tonumber(c[1]), 0, 1, 0), clamp(tonumber(c[2]), 0, 1, 0), clamp(tonumber(c[3]), 0, 1, 0) }
end
local function ids(t, max)
    local out, seen = {}, {}
    if type(t) ~= "table" then return out end
    for i = 1, math.min(#t, 256) do
        local v = t[i]
        if finite(v) and v >= 1 and v == math.floor(v) and v < 2 ^ 31 and not seen[v] and #out < (max or FR.MAX_IDS) then out[#out + 1] = v; seen[v] = true end
    end
    return out
end

-- accepted by the spec but nothing draws them yet: dropped on import and counted, never silently "imported"
local UNDRAWN = { glow = true, icon = true, flash = true, timer = true, important = true }
local EFFECT = {
    bar = function(e) local c = colour(e.c); return c and { fx = "bar", c = c } end,
    border = function(e) local c = colour(e.c); return c and { fx = "border", c = c } end,
    name = function(e) local c = colour(e.c); return c and { fx = "name", c = c } end,
    scale = function(e) return { fx = "scale", n = clamp(tonumber(e.n), 0.5, 2, 1) } end,
    alpha = function(e) return { fx = "alpha", n = clamp(tonumber(e.n), 0, 1, 1) } end,
    rename = function(e) local s = clean(e.s, 32); return s and { fx = "rename", s = s } end,
    sound = function(e)
        local id = tonumber(e.id)
        if not (finite(id) and id >= 1 and id <= 2000000 and id == math.floor(id)) then return nil end
        return { fx = "sound", id = id, cd = clamp(tonumber(e.cd), 0, 60000, 1000) }
    end,
}
FR.EFFECTS = {}
for k in pairs(EFFECT) do FR.EFFECTS[#FR.EFFECTS + 1] = k end
table.sort(FR.EFFECTS)

function FR.Sanitize(r)
    if type(r) ~= "table" then return nil, "not a rule" end
    local w = type(r.when) == "table" and r.when or {}
    local when
    if w.kind == "npc" then
        local names = {}
        if type(w.names) == "table" then for i = 1, math.min(#w.names, 16) do local n = clean(w.names[i], 48); if n then names[#names + 1] = n end end end
        when = { kind = "npc", ids = ids(w.ids), names = names }
        if #when.ids == 0 and #names == 0 then return nil, "no NPC" end
    elseif w.kind == "aura" or w.kind == "cast" then
        when = { kind = w.kind, ids = ids(w.ids) }
        if #when.ids == 0 then return nil, "no spell" end
    elseif w.kind == "event" and inList(FR.EVENTS, w.event) then
        when = { kind = "event", event = w.event }
        if w.event == "health_below" then when.threshold = math.floor(clamp(tonumber(w.threshold), 1, 99, 30)) end
    else return nil, "bad trigger" end
    local fx = {}
    if type(r["do"]) == "table" then
        for i = 1, math.min(#r["do"], 32) do
            local e = r["do"][i]
            local f = type(e) == "table" and EFFECT[e.fx]
            local out = f and f(e)
            if type(e) == "table" and not f and UNDRAWN[e.fx] then FR.dropped = FR.dropped + 1 end
            if out and #fx < FR.MAX_EFFECTS then fx[#fx + 1] = out end
        end
    end
    if #fx == 0 then return nil, "no effects" end
    local scope = r.scope
    if scope ~= "plates" and scope ~= "frames" then scope = "both" end
    local untl = "trigger_end"
    if finite(tonumber(r["until"])) then untl = clamp(tonumber(r["until"]), 1, 3600, 5) end
    return { name = clean(r.name, 48) or "Rule", enabled = r.enabled ~= false, scope = scope, when = when, ["do"] = fx,
        ["until"] = untl, priority = math.floor(clamp(tonumber(r.priority), 1, 100, DEF_PRIORITY)) }
end

---------------------------------------------------------------- store: profiles, per character
local function root()
    local a = acct()
    if type(a.frameRules) ~= "table" then a.frameRules = {} end
    local d = a.frameRules
    if type(d.profiles) ~= "table" then d.profiles = {} end
    if type(d.of) ~= "table" then d.of = {} end
    if type(d.profiles.Default) ~= "table" then d.profiles.Default = { rules = {}, nextId = 1, nextSeq = 1 } end
    return d
end
local function me() local g = call(_G.UnitGUID, "player"); return plain(g) and type(g) == "string" and g or nil end
function FR.Current() local d = root(); local n = d.of[me() or ""]; return (type(n) == "string" and d.profiles[n]) and n or "Default" end
local function prof(name)
    local p = root().profiles[name or FR.Current()]
    if p then p.rules = type(p.rules) == "table" and p.rules or {}; p.nextId = tonumber(p.nextId) or 1; p.nextSeq = tonumber(p.nextSeq) or 1 end
    return p
end
function FR.Profiles() local out = {}; for n in pairs(root().profiles) do out[#out + 1] = n end; table.sort(out); return out end
function FR.Pick(name)
    if combat() then return nil, "not in combat" end
    local d = root()
    if not d.profiles[name] then return nil, "no such profile" end
    local g = me(); if g then d.of[g] = name end
    FR.ResetState()
    if ns.Nameplates and ns.Nameplates.Apply then pcall(ns.Nameplates.Apply) end
    return true
end
function FR.CreateProfile(name, copyFrom)
    name = clean(name, 40)
    if not name then return nil end
    local d = root()
    if d.profiles[name] then return nil, "exists" end
    if #FR.Profiles() >= FR.MAX_PROFILES then return nil, "too many profiles" end
    local p = { rules = {}, nextId = 1, nextSeq = 1 }
    local src = copyFrom and d.profiles[copyFrom]
    if src then for _, e in ipairs(src.rules) do local r = FR.Sanitize(e.rule); if r then p.rules[#p.rules + 1] = { id = p.nextId, seq = p.nextSeq, rule = r }; p.nextId, p.nextSeq = p.nextId + 1, p.nextSeq + 1 end end end
    d.profiles[name] = p
    return name
end
function FR.DeleteProfile(name)
    local d = root()
    if name == "Default" or not d.profiles[name] then return nil end
    d.profiles[name] = nil
    for g, n in pairs(d.of) do if n == name then d.of[g] = nil end end
    return true
end
function FR.ResetProfile(name) local p = root().profiles[name or FR.Current()]; if p then p.rules, p.nextId, p.nextSeq = {}, 1, 1; FR.ResetState(); return true end end

local function entry(id) local p = prof(); for _, e in ipairs(p.rules) do if e.id == id then return e end end end
function FR.Add(r)
    local c = FR.Sanitize(r)
    local p = prof()
    if not c or #p.rules >= FR.MAX_RULES then return nil end
    local e = { id = p.nextId, seq = p.nextSeq, rule = c }
    p.nextId, p.nextSeq = p.nextId + 1, p.nextSeq + 1
    p.rules[#p.rules + 1] = e
    return e.id
end
function FR.Get(id) local e = entry(id); return e and e.rule end
function FR.Remove(id) local p = prof(); for i, e in ipairs(p.rules) do if e.id == id then table.remove(p.rules, i); FR.ResetState(); return true end end end
function FR.SetEnabled(id, on) local e = entry(id); if e then e.rule.enabled = on and true or false; return true end end
function FR.SetPriority(id, n) local e = entry(id); if e then e.rule.priority = math.floor(clamp(tonumber(n), 1, 100, e.rule.priority)); return true end end
function FR.List()
    local out = {}
    for _, e in ipairs(prof().rules) do out[#out + 1] = { id = e.id, seq = e.seq, rule = e.rule, maySkip = e.rule.when.kind == "cast" } end
    return out
end
function FR.HasKind(kind) for _, e in ipairs(prof().rules) do if e.rule.enabled and e.rule.when.kind == kind then return true end end return false end
function FR.HasRules() local p = prof(); if #p.rules > 0 then return true end; local NP = ns.Nameplates; return NP and next(NP.Cfg().npcColours) ~= nil or false end

---------------------------------------------------------------- the engine
local state, lastPlay = {}, {}
FR.state = state
function FR.ResetState() for k in pairs(state) do state[k] = nil end end
function FR.Clear(key) state[key] = nil end
local sound = function(id) local f = _G.PlaySound; if type(f) == "function" then pcall(f, id) end end
function FR.SetSound(fn) sound = type(fn) == "function" and fn or sound end

-- spell IDs of the plain auras on a unit: what AuraFilter.Scan (F369) shows, plus a direct HELPFUL/HARMFUL read, because a rule must
-- still fire for an aura the player hid from the plate. Secret spell IDs are skipped (Lua cannot judge them).
function FR.UnitAuras(unit, hostile)
    local AF, out = ns.AuraFilter, {}
    if AF and AF.Scan then
        local ok, rows = pcall(AF.Scan, unit, hostile and "enemyNpc" or "friendly", hostile and true or false)
        if ok and type(rows) == "table" then for _, row in pairs(rows) do for _, a in ipairs(row) do if plain(a.spellId) then out[a.spellId] = true end end end end
    end
    local U = _G.C_UnitAuras
    local get = U and U.GetAuraDataByIndex
    if type(get) == "function" then
        for _, filter in ipairs({ "HELPFUL", "HARMFUL" }) do
            for i = 1, 64 do
                local ok, a = pcall(get, unit, i, filter)
                if not ok or type(a) ~= "table" then break end
                if plain(a.spellId) then out[a.spellId] = true end
            end
        end
    end
    return out
end

local function hasId(list, v) for _, x in ipairs(list or {}) do if x == v then return true end end return false end
local function allTint(r) for _, e in ipairs(r["do"]) do if not TINT[e.fx] then return false end end return true end

-- true | false | "curve" (matches by a display curve, nothing read)
local function matches(r, ctx)
    local w = r.when
    if w.kind == "npc" then
        if plain(ctx.npc) and hasId(w.ids, ctx.npc) then return true end
        if plain(ctx.name) and type(ctx.name) == "string" then for _, n in ipairs(w.names or {}) do if n == ctx.name then return true end end end
        return false
    elseif w.kind == "aura" then
        local a = ctx.auras
        if type(a) ~= "table" then return false end
        for _, id in ipairs(w.ids) do if a[id] then return true end end
        return false
    elseif w.kind == "cast" then
        local c = ctx.cast
        if c == nil or secret(c) then return false end -- a secret spell ID cannot be matched: the rule does not fire
        return hasId(w.ids, c)
    end
    local ev = w.event
    if ev == "health_below" then
        if allTint(r) then return "curve" end
        local MH = ns.MobHealth
        return MH and MH.Below and ctx.unit and MH.Below(ctx.unit, w.threshold) == true or false
    elseif ev == "cast_start" then return ctx.casting == true or (ctx.cast ~= nil and ctx.events == nil)
    end
    return type(ctx.events) == "table" and ctx.events[ev] == true or false
end

local function virtualRules(ctx)
    local NP, out = ns.Nameplates, {}
    local e = NP and NP.Cfg and plain(ctx.npc) and NP.Cfg().npcColours[ctx.npc]
    if e and not e.scripts and type(e.c) == "table" then
        local fx = { { fx = "bar", c = { e.c[1], e.c[2], e.c[3] } } }
        if e.name then fx[2] = { fx = "rename", s = e.name } end
        out[1] = { key = "npc:" .. tostring(ctx.npc), seq = 0, rule = { enabled = true, scope = "plates", priority = NPC_PRIORITY, when = { kind = "npc", ids = { ctx.npc } }, ["do"] = fx, ["until"] = "trigger_end" } }
    end
    return out
end

-- -> res (slot -> { fx, rule }, curves = { { fx, pct, rule } }), reverted (slots the plate had and no longer has)
function FR.Update(key, ctx)
    ctx = ctx or {}
    local now = tonumber(ctx.now) or (_G.GetTime and _G.GetTime()) or 0
    local scope = ctx.scope or "plates"
    local st = state[key] or { active = {}, since = {}, slots = {} }
    state[key] = st
    local list = {}
    for _, e in ipairs(prof().rules) do list[#list + 1] = { key = e.id, seq = e.seq, rule = e.rule } end
    for _, v in ipairs(virtualRules(ctx)) do list[#list + 1] = v end
    local res, active = { curves = {} }, {}
    local fired = {}
    for _, e in ipairs(list) do
        local r = e.rule
        if r.enabled and (r.scope == "both" or r.scope == scope) then
            local m = matches(r, ctx)
            if m then
                local expired = false
                if type(r["until"]) == "number" then
                    st.since[e.key] = st.since[e.key] or now
                    expired = now - st.since[e.key] > r["until"]
                end
                if not expired then
                    active[e.key] = true
                    if not st.active[e.key] then fired[#fired + 1] = e end
                    for _, fx in ipairs(r["do"]) do
                        if m == "curve" then res.curves[#res.curves + 1] = { fx = fx, pct = r.when.threshold, rule = e.key }
                        else
                            local cur = res[fx.fx]
                            local better = not cur or r.priority > cur.priority or (r.priority == cur.priority and e.seq > cur.seq)
                            if better then res[fx.fx] = { fx = fx, rule = e.key, priority = r.priority, seq = e.seq } end
                        end
                    end
                end
            else st.since[e.key] = nil end
        end
    end
    -- sounds fire when a rule starts, behind a per-rule cooldown (a sound in an encounter is allowed: chat lines are what the Governor holds)
    for _, e in ipairs(fired) do
        for _, fx in ipairs(e.rule["do"]) do
            if fx.fx == "sound" then
                local last = lastPlay[e.key]
                if not last or now - last >= (fx.cd or 0) / 1000 then lastPlay[e.key] = now; sound(fx.id) end
            end
        end
    end
    st.active = active
    local reverted, slots = {}, {}
    for s in pairs(res) do if s ~= "curves" then slots[s] = true end end
    for s in pairs(st.slots) do if not slots[s] then reverted[#reverted + 1] = s end end
    table.sort(reverted)
    st.slots = slots
    return res, reverted
end

---------------------------------------------------------------- plates (called from Nameplates.Refresh / unbind)
local function tintTex(st, i)
    st.ruleTints = st.ruleTints or {}
    local t = st.ruleTints[i]
    if not t and st.health and st.health.CreateTexture then
        t = st.health:CreateTexture(nil, "OVERLAY")
        if t.SetAllPoints then t:SetAllPoints() end
        st.ruleTints[i] = t
    end
    return t
end
-- the curve tints: alpha from the F370 curve, never a branch on health
function FR.PaintTints(st, res)
    local MH = ns.MobHealth
    local n = 0
    for i, c in ipairs(res.curves or {}) do
        local t = c.fx.c and tintTex(st, i)
        if t and MH and MH.Indicator then
            if t.SetColorTexture then t:SetColorTexture(c.fx.c[1], c.fx.c[2], c.fx.c[3], 1) end
            MH.Indicator({ t }, st.unit, c.pct, 0.6, false)
            n = n + 1
        end
    end
    for i = n + 1, #(st.ruleTints or {}) do if st.ruleTints[i].SetAlpha then st.ruleTints[i]:SetAlpha(0) end end
end

local function castSpell(unit)
    local a, b, c, d, e, f, g, h, i = call(_G.UnitCastingInfo, unit)
    if a ~= nil then return i, true end
    local a2, b2, c2, d2, e2, f2, g2, h2 = call(_G.UnitChannelInfo, unit)
    if a2 ~= nil then return h2, true end
    return nil, false
end

function FR.PaintPlate(st)
    if type(st) ~= "table" or not st.unit then return end
    local key = st
    local ctx = { npc = st.npc, unit = st.unit, scope = "plates", events = { added = true } }
    if FR.HasKind("aura") then ctx.auras = FR.UnitAuras(st.unit, st.enemy ~= false) end
    ctx.cast, ctx.casting = castSpell(st.unit)
    if FR.HasKind("event") then
        local NP = ns.Nameplates
        ctx.events.target = NP and NP.SameUnit and NP.SameUnit(st.unit, "target") or false
        ctx.events.cast_start = ctx.casting
    end
    local res, reverted = FR.Update(key, ctx)
    local fx = function(slot) return res[slot] and res[slot].fx end
    local c
    c = fx("bar"); if c and st.health and st.health.SetStatusBarColor then st.health:SetStatusBarColor(c.c[1], c.c[2], c.c[3], 1) end
    c = fx("border"); if c and st.border and st.border.SetVertexColor then st.border:SetVertexColor(c.c[1], c.c[2], c.c[3], 1) end
    c = fx("name"); if c and st.name and st.name.SetTextColor then st.name:SetTextColor(c.c[1], c.c[2], c.c[3]) end
    c = fx("rename"); if c and st.name and st.name.SetText then st.name:SetText(c.s) end
    c = fx("scale"); if c and st.root and st.root.SetScale then st.root:SetScale(c.n) end
    c = fx("alpha"); if c and st.root and st.root.SetAlpha then st.root:SetAlpha(c.n) end
    for _, s in ipairs(reverted) do -- colours and the name come back with the plate's own repaint; scale and alpha are ours to undo
        if s == "scale" and st.root and st.root.SetScale then st.root:SetScale(1) end
        if s == "alpha" and st.root and st.root.SetAlpha then st.root:SetAlpha(1) end
    end
    local NP = ns.Nameplates
    local plate = NP and NP.byUnit and NP.byUnit[st.unit]
    if plate and not st.ruleRepaint then -- a colour or name the rules stopped setting: the plate's own refresh paints it back
        for _, sl in ipairs(reverted) do
            if sl == "bar" or sl == "border" or sl == "name" or sl == "rename" then st.ruleRepaint = true; pcall(NP.Refresh, plate); st.ruleRepaint = nil; break end
        end
    end
    st.ruleFx = res
    FR.PaintTints(st, res)
end
function FR.HasHealthRule() for _, e in ipairs(prof().rules) do local w = e.rule.when; if e.rule.enabled and w.event == "health_below" then return true end end return false end
-- Nameplates.unitEvent: health changes re-evaluate health_below rules (at most every 0.25 s per plate)
function FR.OnUnitEvent(e, st)
    if (e ~= "UNIT_HEALTH" and e ~= "UNIT_MAXHEALTH") or type(st) ~= "table" or not FR.HasHealthRule() then return end
    local now = _G.GetTime and _G.GetTime() or 0
    if st.ruleHealthAt and now - st.ruleHealthAt < 0.25 then return end
    st.ruleHealthAt = now
    FR.PaintPlate(st)
end
function FR.Release(st)
    if type(st) ~= "table" then return end
    for _, t in ipairs(st.ruleTints or {}) do if t.SetAlpha then t:SetAlpha(0) end end
    st.ruleFx = nil
    if st.root and st.root.SetScale and state[st] and state[st].slots.scale then st.root:SetScale(1) end
    if st.root and st.root.SetAlpha and state[st] and state[st].slots.alpha then st.root:SetAlpha(1) end
    FR.Clear(st)
end

---------------------------------------------------------------- share strings
local function jdecode(json) local ok, v = pcall(ns.JsonDecode or function() error("no decoder") end, json); return ok and type(v) == "table" and v or nil end
local function npcColours(t)
    local out, n = {}, 0
    if type(t) ~= "table" then return out end
    for k, v in pairs(t) do
        local id = tonumber(k)
        if id and id >= 1 and id == math.floor(id) and type(v) == "table" and n < 500 then
            local c = colour(v.c)
            if c then out[tostring(id)] = { c = c, name = clean(v.name, 40) }; n = n + 1 end
        end
    end
    return out
end
local function castColours(t)
    local out, n = {}, 0
    if type(t) ~= "table" then return out end
    for k, v in pairs(t) do
        local id, c = tonumber(k), colour(v)
        if id and id >= 1 and id == math.floor(id) and c and n < 500 then out[tostring(id)] = c; n = n + 1 end
    end
    return out
end
local LISTS = { "black", "track", "special", "specialMine" }
local function auraLists(t)
    local out = {}
    if type(t) ~= "table" then return out end
    for _, name in ipairs(LISTS) do if type(t[name]) == "table" then out[name] = ids(t[name], 200) end end
    return out
end

-- data -> clean data of its kind (the allow-list); rules are sanitised one by one (here all at once; Preview slices them)
local function cleanBody(kind, d)
    FR.dropped = 0
    if kind == "rules" or kind == "profile" then
        local rules = {}
        for i = 1, math.min(type(d.rules) == "table" and #d.rules or 0, FR.MAX_RULES) do local r = FR.Sanitize(d.rules[i]); if r then rules[#rules + 1] = r end end
        local out = { rules = rules }
        if kind == "profile" then
            out.name = clean(d.name, 40) or "Imported"
            out.npc_colours, out.cast_colours, out.aura_lists = npcColours(d.npc_colours), castColours(d.cast_colours), auraLists(d.aura_lists)
        end
        return out
    elseif kind == "npc_colours" then return { npc_colours = npcColours(d.npc_colours) }
    elseif kind == "cast_colours" then return { cast_colours = castColours(d.cast_colours) }
    elseif kind == "aura_lists" then return { aura_lists = auraLists(d.aura_lists) }
    end
end

local function personalFree(t) return t end -- the exported tables hold only rules, colours and spell lists: nothing personal exists to strip
function FR.Export(kind, name)
    if not inList(FR.SHARE, kind) then return nil, "unknown kind" end
    local NP = ns.Nameplates
    local rules = {}
    for _, e in ipairs(prof().rules) do rules[#rules + 1] = e.rule end
    local d = { v = FR.VERSION, kind = kind }
    if kind == "rules" or kind == "profile" then d.rules = rules end
    if kind == "profile" then d.name = clean(name, 40) or FR.Current() end
    if (kind == "profile" or kind == "npc_colours") and NP then d.npc_colours = {}; for k, v in pairs(NP.Cfg().npcColours) do d.npc_colours[tostring(k)] = { c = v.c, name = v.name } end end
    if (kind == "profile" or kind == "cast_colours") and NP then d.cast_colours = {}; for k, v in pairs(NP.Cfg().castSpellColours) do d.cast_colours[tostring(k)] = v end end
    if (kind == "profile" or kind == "aura_lists") and ns.AuraFilter then
        d.aura_lists = {}
        for _, l in ipairs(LISTS) do local src = ns.AuraFilter.List(l); local o = {}; for _, id in ipairs(type(src) == "table" and src or {}) do o[#o + 1] = id end; d.aura_lists[l] = o end
    end
    d = cleanBody(kind, d) and (function() local c = cleanBody(kind, d); c.v, c.kind = FR.VERSION, kind; return c end)()
    return ns.PackString(FR.PREFIX, ns.Json.encode(personalFree(d)))
end

-- -> preview { kind, data, added, changed, clash } | nil, why. Nothing is stored. Strings over 256 KB are refused before any decoding.
function FR.Preview(s)
    if type(s) ~= "string" then return nil, "Not a TorporSim string" end
    if #s > FR.MAX_STRING then return nil, "The string is too long (over 256 KB)" end
    if not ns.UnpackString then return nil, "no decoder" end
    local json, err = ns.UnpackString(s, { FR.PREFIX }, FR.MAX_STRING)
    if not json then return nil, err end
    local d = jdecode(json)
    if not d then return nil, "The string is damaged" end
    if d.v ~= FR.VERSION then return nil, "This string is from another version (" .. tostring(d.v) .. "); update TorporSim" end
    if not inList(FR.SHARE, d.kind) then return nil, "Unknown string type" end
    local body = cleanBody(d.kind, d)
    local pv = { kind = d.kind, data = body, added = {}, changed = {}, dropped = FR.dropped }
    local NP = ns.Nameplates
    if d.kind == "profile" then pv.clash = root().profiles[body.name] ~= nil end
    if d.kind == "rules" or d.kind == "profile" then
        local have = {}
        for _, e in ipairs(prof().rules) do have[e.rule.name] = e.rule end
        for _, r in ipairs(body.rules) do if have[r.name] then pv.changed[#pv.changed + 1] = r.name else pv.added[#pv.added + 1] = r.name end end
    end
    if NP and body.npc_colours then for k in pairs(body.npc_colours) do local l = NP.Cfg().npcColours[tonumber(k)]; if l then pv.changed[#pv.changed + 1] = k else pv.added[#pv.added + 1] = k end end end
    if NP and body.cast_colours then for k in pairs(body.cast_colours) do if NP.Cfg().castSpellColours[tonumber(k)] then pv.changed[#pv.changed + 1] = k else pv.added[#pv.added + 1] = k end end end
    if body.aura_lists then for l, t in pairs(body.aura_lists) do for _, id in ipairs(t) do pv.added[#pv.added + 1] = l .. ":" .. id end end end
    return pv
end

-- callback form of Preview (decoding is one bounded step: the 256 KB cap is the freeze guard): done(pv | nil, why)
function FR.PreviewAsync(s, done)
    local pv, why = FR.Preview(s)
    done(pv, why)
end

local function applyColours(body)
    local NP = ns.Nameplates
    if not NP then return end
    for k, v in pairs(body.npc_colours or {}) do NP.SetNpcColour(tonumber(k), v.c, v.name) end
    local cs, n = NP.Cfg().castSpellColours, 0
    for _ in pairs(cs) do n = n + 1 end
    for k, v in pairs(body.cast_colours or {}) do
        local id = tonumber(k)
        if cs[id] == nil then if n >= FR.MAX_CAST_COLOURS then break end; n = n + 1 end
        cs[id] = v
    end
    local AF = ns.AuraFilter
    if AF and AF.ListAdd then for l, t in pairs(body.aura_lists or {}) do for _, id in ipairs(t) do AF.ListAdd(l, id) end end end
end
function FR.Commit(pv, opts)
    if combat() then return nil, "not in combat: try again after the fight" end
    if type(pv) ~= "table" or not pv.data then return nil, "nothing to import" end
    opts = opts or {}
    local d = root()
    if pv.kind == "profile" then
        local name = pv.data.name
        if d.profiles[name] and not opts.overwrite then return nil, "a profile with this name exists" end
        if not d.profiles[name] and #FR.Profiles() >= FR.MAX_PROFILES then return nil, "too many profiles" end
        d.profiles[name] = { rules = {}, nextId = 1, nextSeq = 1 }
        local p = d.profiles[name]
        for _, r in ipairs(pv.data.rules) do p.rules[#p.rules + 1] = { id = p.nextId, seq = p.nextSeq, rule = r }; p.nextId, p.nextSeq = p.nextId + 1, p.nextSeq + 1 end
        applyColours(pv.data)
        return name
    end
    if pv.data.rules then
        local p = prof()
        for _, r in ipairs(pv.data.rules) do
            local hit
            for _, e in ipairs(p.rules) do if e.rule.name == r.name then hit = e end end
            if hit then hit.rule = r
            elseif #p.rules < FR.MAX_RULES then p.rules[#p.rules + 1] = { id = p.nextId, seq = p.nextSeq, rule = r }; p.nextId, p.nextSeq = p.nextId + 1, p.nextSeq + 1 end
        end
        FR.ResetState()
    end
    applyColours(pv.data)
    if ns.Nameplates and ns.Nameplates.Apply then pcall(ns.Nameplates.Apply) end
    return true
end
function FR.Import(s, opts) local pv, why = FR.Preview(s); if not pv then return nil, why end; return FR.Commit(pv, opts) end

---------------------------------------------------------------- Settings: Frames > Rules / Profiles (rows under Frames > Nameplates)
function FR.SettingsRows(parent, y)
    local CF, Tm = _G.CreateFrame, ns.Theme
    if not (CF and Tm and Tm.Button) then return 0 end
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Rules and Profiles")
    local note = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", 32, y - 34)
    local box = CF("EditBox", "TorporSimFRBox", parent, "InputBoxTemplate")
    box:SetSize(300, 22); box:SetPoint("TOPLEFT", 36, y - 70); box:SetAutoFocus(false); box:SetMaxLetters(FR.MAX_STRING)
    local function paint()
        local n = #prof().rules
        note:SetText("Profile: " .. FR.Current() .. "  -  " .. n .. " rule" .. (n == 1 and "" or "s") .. ". Rules are data, never code.")
    end
    paint()
    local b1 = Tm.Button(parent, "Next profile", 110, function()
        local list = FR.Profiles(); local cur = FR.Current()
        for i, nm in ipairs(list) do if nm == cur then local ok, why = FR.Pick(list[i % #list + 1]); if not ok then note:SetText(why) else paint() end return end end
    end)
    b1:SetPoint("TOPLEFT", 32, y - 98)
    local b2 = Tm.Button(parent, "Share rules", 100, function() box:SetText(FR.Export("rules") or ""); box:HighlightText() end)
    b2:SetPoint("LEFT", b1, "RIGHT", 8, 0)
    local b3 = Tm.Button(parent, "Share profile", 110, function() box:SetText(FR.Export("profile") or ""); box:HighlightText() end)
    b3:SetPoint("LEFT", b2, "RIGHT", 8, 0)
    local b4 = Tm.Button(parent, "Import", 80, function()
        local pv, why = FR.Preview(box:GetText())
        if not pv then note:SetText(why or "Not a TorporSim string"); return end
        local ok, err = FR.Commit(pv)
        note:SetText(ok and ("Imported: " .. #pv.added .. " new, " .. #pv.changed .. " changed.") or tostring(err)); if ok then paint() end
    end)
    b4:SetPoint("LEFT", b3, "RIGHT", 8, 0)
    return 140
end

---------------------------------------------------------------- John tools (F300): data only, never a click or a cast
local Tools = ns.Tools
if Tools and Tools.Register then
    local function summary(e)
        local w, fx = e.rule.when, {}
        for i, f in ipairs(e.rule["do"]) do fx[i] = f.fx end
        return { id = e.id, name = e.rule.name, on = e.rule.enabled, scope = e.rule.scope, trigger = w.kind .. (w.event and (":" .. w.event) or ""), effects = table.concat(fx, ","), priority = e.rule.priority, may_skip = e.maySkip or nil }
    end
    Tools.Register("framerules.list", { kind = "read", desc = "The frame rules of the active profile (trigger, effects, priority) and the profile names",
        returns = "{ profile, profiles, rules = { { id, name, on, scope, trigger, effects, priority } } }",
        run = function()
            local rules = {}
            for i, e in ipairs(FR.List()) do if i <= 30 then rules[i] = summary(e) end end
            return { profile = FR.Current(), profiles = FR.Profiles(), rules = rules }
        end })
    Tools.Register("framerules.set_enabled", { kind = "action", desc = "Turn one frame rule on or off", args = { rule = { type = "id", req = true }, on = { type = "boolean", req = true } },
        run = function(a) return FR.SetEnabled(a.rule, a.on) == true end })
    Tools.Register("framerules.set_priority", { kind = "action", desc = "Set a frame rule's priority (1-100, higher wins; default 60, NPC colours are 50)",
        args = { rule = { type = "id", req = true }, priority = { type = "number", req = true, min = 1, max = 100 } }, run = function(a) return FR.SetPriority(a.rule, a.priority) == true end })
    Tools.Register("framerules.remove_rule", { kind = "action", desc = "Remove one frame rule from the active profile", args = { rule = { type = "id", req = true } },
        run = function(a) return FR.Remove(a.rule) == true end })
    Tools.Register("framerules.export", { kind = "read", desc = "A TSF1 share string for rules, NPC colours, cast colours or aura lists (never personal data)",
        args = { kind = { type = "enum", req = true, values = { "rules", "npc_colours", "cast_colours", "aura_lists" } } }, returns = "TSF1 string",
        run = function(a) return FR.Export(a.kind) end })
    Tools.Register("framerules.pick_profile", { kind = "action", desc = "Pick the frame-rules profile this character uses (out of combat)",
        args = { name = { type = "string", req = true } }, run = function(a) local ok, why = FR.Pick(a.name); if not ok then error(why, 0) end; return true end })
end

return FR
