-- TorporSim: first-run setup + new-character question (F217; clean-room spec naowh-onboarding.md). Pure logic: the Home page
-- (SetupView.lua, a state of the Home page in UI.lua) only draws what this module decides.
-- First run: once per account, ~3 s after login, out of combat: preset -> look -> parts -> summary -> Apply (snapshot first, the preset
-- lands as a new profile, Profiles.lua). Restore puts the snapshot back. A character new to a set-up account gets one question: same
-- setup as my main, or set this one up on its own. Persistence: TorporSimDB.account { setupSeen, setupBackup, seen_at[guid],
-- pending_ask[guid], charName[guid], charRegion[guid] }. Parts are on/off settings (switched live: no reload needed, the addon never reloads the UI itself);
-- none of them acts for the player. Nothing leaves the machine.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Setup = S

S.STALE_DAYS, S.MAX_CHARS, S.OPEN_DELAY, S.RELAYOUT_FRAMES = 60, 100, 3, 30
S.Presets = ns.SetupPresets or { List = function() return {} end, Lightest = function() end, Get = function() end,
    Looks = function() return {} end, Look = function() end }

-- the parts, in tab order: { key = setting key, label, order, needs = { keys that must be on } }
S.PARTS = {
    { key = "tips", label = "Tips for new players", order = 1 },
    { key = "toasts", label = "Notices as toasts", order = 2 },
    { key = "levelBurst", label = "Golden burst on level up", order = 3 },
    { key = "mapTown", label = "Map town pins", order = 10 },
    { key = "mapLevels", label = "Map zone levels", order = 11 },
    { key = "flightTimer", label = "Flight timer", order = 12 },
    { key = "flightArrow", label = "Arrow after a flight", order = 13, needs = { "flightTimer" } },
    { key = "bisAlert", label = "BiS drop alert", order = 20 },
    { key = "bisAlertSound", label = "BiS alert sound", order = 21, needs = { "bisAlert" } },
    { key = "timer", label = "Dungeon timer", order = 30 },
    { key = "runCard", label = "End-of-run card", order = 31, needs = { "timer" } },
    { key = "runFollowLeader", label = "Timer follows the leader", order = 32, needs = { "timer" } },
    { key = "rollAdvice", label = "Loot roll advice", order = 40 },
    { key = "rollBars", label = "Loot roll tallies", order = 41, needs = { "rollAdvice" } },
    { key = "shopMarks", label = "Upgrade marks in shops", order = 50 },
    { key = "farmPopup", label = "Top farms after a scan", order = 51 },
    { key = "farmTips", label = "Farm info on mob tooltips", order = 52 },
    { key = "wbuffAlerts", label = "World buff warnings", order = 60 },
    { key = "rareAlert", label = "Rare alert", order = 70 },
    { key = "rareAlertSound", label = "Rare alert sound", order = 71, needs = { "rareAlert" } },
    { key = "trail", label = "Record my movement trail", order = 80 },
}
local PART = {}
for _, p in ipairs(S.PARTS) do PART[p.key] = p end
function S.PartOf(key) return PART[key] end

local function combat() local f = _G.InCombatLockdown; local ok, v = pcall(f or function() end); return ok and v and true or false end
local function now() return (_G.time or os.time)() end
local function A()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.account) ~= "table" then d.account = {} end
    return d.account
end
local function sub(name) local a = A(); if type(a[name]) ~= "table" then a[name] = {} end; return a[name] end
local function St() return ns.Settings end
local function Pr() return ns.Profiles end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
function S.Get(key) return St() and St().Get and St().Get(key) end
local function me()
    local f = _G.UnitGUID
    local ok, g = pcall(f or function() end, "player")
    return ok and type(g) == "string" and g:find("^Player%-") and g or nil
end
local function myName()
    local f = _G.UnitName
    local ok, n = pcall(f or function() end, "player")
    if ok and type(n) == "string" and n ~= "" and n:lower() ~= "unknown" and not (_G.issecretvalue and _G.issecretvalue(n)) then return n end
end
local function region() local f = _G.GetCurrentRegion; local ok, r = pcall(f or function() end); return ok and type(r) == "number" and r or nil end

---------------------------------------------------------------- first-run state
function S.IsSeen() return A().setupSeen == true end
function S.MarkSeen() A().setupSeen = true end
-- older TorporSim without setup: it has saved data (settings, a plan, profiles, character pointers)
local function legacy()
    local d = _G.TorporSimDB
    if type(d) ~= "table" then return false end
    for _, k in ipairs({ "settings", "profileOf", "profiles" }) do if type(d[k]) == "table" and next(d[k]) ~= nil then return true end end
    return type(d.plan) == "table" and next(d.plan) ~= nil
end
-- the preset to start on: the lightest only for an account never set up; anyone else starts on "keep" (nothing changes unless picked)
function S.DefaultPick()
    local a = A()
    if a.setupSeen or a.setupBackup or legacy() then return "keep" end
    local l = S.Presets.Lightest()
    return l and l.id or "keep"
end

---------------------------------------------------------------- parts, cascade, draft
-- preset -> { key = bool } for every part; a part whose prerequisite is off starts off
function S.PartsFor(preset)
    local on, m = {}, {}
    for _, k in ipairs(preset and preset.parts or {}) do on[k] = true end
    for _, p in ipairs(S.PARTS) do m[p.key] = on[p.key] and true or false end
    for _ = 1, #S.PARTS do -- a chain settles within its length
        for _, p in ipairs(S.PARTS) do
            if m[p.key] then for _, n in ipairs(p.needs or {}) do if not m[n] then m[p.key] = false end end end
        end
    end
    return m
end
local function currentParts()
    local m = {}
    for _, p in ipairs(S.PARTS) do m[p.key] = S.Get(p.key) == true end
    local pre = { parts = {} }
    for k, v in pairs(m) do if v then pre.parts[#pre.parts + 1] = k end end
    return S.PartsFor(pre)
end
local function partsOf(presetId)
    if presetId == "keep" then return currentParts() end
    return S.PartsFor(S.Presets.Get(presetId))
end

-- a draft = what the player has picked so far (kept in memory; nothing is written before Apply)
-- id: a preset id or "keep"; none -> the open draft, else a new one on the default pick
function S.Draft(id)
    if id == nil and S.draft then return S.draft end
    local pick = id or S.DefaultPick()
    if pick ~= "keep" and not S.Presets.Get(pick) then pick = "keep" end
    S.draft = { step = 1, preset = pick, look = "keep", parts = partsOf(pick) }
    return S.draft
end
function S.SetPreset(d, id)
    if id ~= "keep" and not S.Presets.Get(id) then return end
    d.preset, d.parts = id, partsOf(id)
end
function S.SetLook(d, id) if id == "keep" or S.Presets.Look(id) then d.look = id end end
function S.SetPart(d, key, on)
    if not PART[key] then return end
    on = on and true or false
    d.parts[key] = on
    if on then
        for _, n in ipairs(PART[key].needs or {}) do if not d.parts[n] then S.SetPart(d, n, true) end end
    else
        for _, p in ipairs(S.PARTS) do
            for _, n in ipairs(p.needs or {}) do if n == key and d.parts[p.key] then S.SetPart(d, p.key, false) end end
        end
    end
end
function S.Next(d) d.step = math.min(4, (d.step or 1) + 1) end
function S.Back(d) d.step = math.max(1, (d.step or 1) - 1) end
-- on first, off below, each in tab order -> { on = { part }, off = { part } }
function S.Groups(d)
    local g = { on = {}, off = {} }
    for _, p in ipairs(S.PARTS) do local t = d.parts[p.key] and g.on or g.off; t[#t + 1] = p end
    return g
end

-- what Apply would change -> { { kind, key, text } }; empty = nothing changes
function S.Summary(d)
    local out = {}
    for _, p in ipairs(S.PARTS) do
        local want, have = d.parts[p.key] == true, S.Get(p.key) == true
        if want ~= have then out[#out + 1] = { kind = "part", key = p.key, text = (want and "Turn on: " or "Turn off: ") .. p.label } end
    end
    local lk = d.look ~= "keep" and S.Presets.Look(d.look)
    if lk and tonumber(S.Get("fontScale")) ~= lk.fontScale then
        out[#out + 1] = { kind = "look", text = string.format("Text size: %s (%.0f%%)", lk.name, lk.fontScale) }
    end
    local pr = d.preset ~= "keep" and S.Presets.Get(d.preset)
    if pr and #out > 0 then table.insert(out, 1, { kind = "profile", text = "New profile: " .. pr.name }) end
    return out
end

---------------------------------------------------------------- apply / restore
local function setAll(parts, fontScale)
    for k, v in pairs(parts or {}) do if PART[k] then St().Set(k, v) end end
    if fontScale then St().Set("fontScale", fontScale) end
    if St().Refresh then pcall(St().Refresh) end
end
-- -> true, "closed" | "applied" | nil, why
function S.Apply(d)
    d = d or S.Draft()
    if combat() then return nil, "Not in combat" end
    local sum = S.Summary(d)
    if #sum == 0 then S.Close("apply"); return true, "closed" end
    local a = A()
    local P = Pr()
    local backup = { at = now(), profile = P and P.Current and P.Current() or nil, parts = currentParts(), look = { fontScale = S.Get("fontScale") }, forGUID = me() }
    a.setupBackup = backup -- snapshot first
    local pr = d.preset ~= "keep" and S.Presets.Get(d.preset)
    if pr and P and P.New then
        local ok, err = P.New(pr.name)
        if not ok then a.setupBackup = nil; return nil, err or "Could not make the profile" end
        backup.created = P.Current()
    end
    local lk = d.look ~= "keep" and S.Presets.Look(d.look)
    setAll(d.parts, lk and lk.fontScale)
    S.Close("apply")
    say(string.format("Setup done: %.0f change%s. Settings > Profiles can restore the old setup.", #sum, #sum == 1 and "" or "s"))
    return true, "applied"
end
function S.Restore()
    local b = A().setupBackup
    if type(b) ~= "table" then return nil, "No setup backup" end
    if combat() then return nil, "Not in combat" end
    local P = Pr()
    if P and b.profile and P.Switch then
        for _, n in ipairs(P.List()) do if n == b.profile then P.Switch(b.profile) end end
    end
    local usedByOther = false
    local g = me()
    for who, name in pairs(type(_G.TorporSimDB.profileOf) == "table" and _G.TorporSimDB.profileOf or {}) do
        if name == b.created and who ~= g then usedByOther = true end
    end
    if P and b.created and b.created ~= b.profile and P.Delete and not usedByOther then
        for _, n in ipairs(P.List()) do if n == b.created then P.Delete(b.created) end end
    end
    setAll(b.parts, b.look and b.look.fontScale)
    return true
end

---------------------------------------------------------------- open / close
function S.State() return S.state end
function S.Opener() local U = ns.UI; if U and U.Open then U.Open("home") end end
function S.Notify()
    local U = ns.UI
    if U and U.layoutTabs then pcall(U.layoutTabs) end -- the Home tab shows only while a state is open
    if S.Listener then pcall(S.Listener) end
end
-- -> "opened" | "waiting" (combat) | nil
function S.TryOpen()
    if S.state then return nil end
    local a, g = A(), me()
    local kind
    if not a.setupSeen then kind = "setup"
    elseif g and type(a.pending_ask) == "table" and a.pending_ask[g] then kind = "ask" end
    if not kind then return nil end
    if combat() then S.waiting = true; return "waiting" end
    S.waiting = false
    S.state = kind
    if kind == "setup" then S.Draft() end
    S.Opener(); S.Notify()
    return "opened"
end
-- the player asks for it again (Settings, John): out of combat
function S.Start()
    if combat() then return nil, "Not in combat" end
    S.state = "setup"; S.Draft(S.DefaultPick())
    S.Opener(); S.Notify()
    return true
end
-- any close (X, Escape, Apply, Skip) counts as seen
function S.Close(how)
    if S.state == "ask" then return S.CloseAsk() end
    S.MarkSeen()
    S.state, S.draft = nil, nil
    S.Notify()
    return how
end
function S.Skip() return S.Close("skip") end
function S.OnEscape() if S.state then S.Close("escape"); return true end end
-- hiding the whole window is not a close: the state and picks stay, the page shows them again
function S.UIHidden() end
-- the guild's officer string installed the setup (F072/F070): skip the first run
function S.OfficerInstalled() S.MarkSeen(); S.state, S.draft = nil, nil end
function S.OnCombatStart()
    if not S.state then return end
    local U = ns.UI
    if U and U.frame and U.frame.Hide then pcall(U.frame.Hide, U.frame) end -- picks stay in memory (S.draft); not a close
end
function S.OnCombatEnd()
    if S.waiting and not combat() then S.TryOpen() end
end
-- title text can measure 0 the first frame after login: lay out when it has height, else try again next frame (<= ~30)
function S.Relayout(measure, layout, after, max)
    local n = 0
    after = after or function(fn) local C = _G.C_Timer; if C and C.After then C.After(0, fn) end end
    local function try()
        local h = tonumber(measure())
        if h and h > 0 then layout(h); return true end
        n = n + 1
        if n < (max or S.RELAYOUT_FRAMES) then after(try) end
    end
    return try()
end

---------------------------------------------------------------- new character
function S.PendingAsk()
    local g, p = me(), A().pending_ask
    return (g and type(p) == "table" and p[g]) and true or false
end
function S.CloseAsk()
    local g, p = me(), A().pending_ask
    if g and type(p) == "table" then p[g] = nil end
    if S.state == "ask" then S.state = nil end
    S.Notify()
end
-- main = last login among the other known characters (named, same region, seen within 60 days); else the profile most characters use; then name
function S.MainGuid(self)
    local a = A()
    local seen, names, regs = type(a.seen_at) == "table" and a.seen_at or {}, type(a.charName) == "table" and a.charName or {}, type(a.charRegion) == "table" and a.charRegion or {}
    local of = type(_G.TorporSimDB.profileOf) == "table" and _G.TorporSimDB.profileOf or {}
    local here, cut, ids, list = region(), now() - S.STALE_DAYS * 86400, {}, {}
    for g in pairs(seen) do ids[g] = true end
    for g in pairs(of) do ids[g] = true end
    for g in pairs(names) do ids[g] = true end
    for g in pairs(ids) do
        local t = tonumber(seen[g])
        local ok = g ~= self and type(names[g]) == "string" and names[g] ~= ""
        if ok and here and regs[g] and regs[g] ~= here then ok = false end -- never a character of another region
        if ok and t and t < cut then ok = false end
        if ok then list[#list + 1] = g end
    end
    if #list == 0 then return nil end
    local pop = {}
    for _, g in ipairs(list) do local p = of[g]; if p then pop[p] = (pop[p] or 0) + 1 end end
    table.sort(list, function(x, y)
        local tx, ty = tonumber(seen[x]) or 0, tonumber(seen[y]) or 0
        if tx ~= ty then return tx > ty end
        local px, py = pop[of[x] or ""] or 0, pop[of[y] or ""] or 0
        if px ~= py then return px > py end
        return names[x] < names[y]
    end)
    return list[1]
end
function S.OnLogin()
    local a, g, name = A(), me(), myName()
    if g and name then -- never a key before the character's name is known
        local seen = sub("seen_at")
        if a.setupSeen and not seen[g] and S.MainGuid(g) then sub("pending_ask")[g] = true end
        seen[g] = now()
        sub("charName")[g] = name
        local r = region(); if r then sub("charRegion")[g] = r end
        local n = 0
        for _ in pairs(seen) do n = n + 1 end
        while n > S.MAX_CHARS do -- bounded: the oldest character goes
            local oldest
            for k, t in pairs(seen) do if k ~= g and (not oldest or t < seen[oldest]) then oldest = k end end
            if not oldest then break end
            seen[oldest] = nil; n = n - 1
            for _, k in ipairs({ "charName", "charRegion", "pending_ask" }) do if type(a[k]) == "table" then a[k][oldest] = nil end end
        end
    end
    local C = _G.C_Timer
    if C and C.After then C.After(S.OPEN_DELAY, function() S.TryOpen() end) else S.TryOpen() end
end
-- same setup as my main: switch profile only when it differs -> true, "same" | "switched" | nil, why
function S.CopyMain()
    local g, P = me(), Pr()
    local main = g and S.MainGuid(g)
    if not (main and P) then S.CloseAsk(); return nil, "No main character found" end
    local d = _G.TorporSimDB
    local target = type(d.profileOf) == "table" and d.profileOf[main] or d.profileDefault or "Default"
    if target == P.Current() then S.CloseAsk(); return true, "same" end
    local ok, err = P.Switch(target)
    if not ok then return nil, err end
    S.CloseAsk()
    return true, "switched"
end
-- set this one up on its own: a copy of the current profile named after the character, only this character switches, then step 1
function S.StartFresh()
    local P, name = Pr(), myName()
    if not (P and name) then return nil, "Not ready" end
    local ok, err = P.New(name)
    if not ok then return nil, err end
    S.state = "setup"; S.Draft(S.DefaultPick()) -- before CloseAsk: the Home tab must not flicker off and move the player away
    S.CloseAsk()
    S.Notify()
    return true
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    local ev = _G.CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_LOGIN")
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    local guard = ns.Guard or function(_, fn) return fn end
    ev:SetScript("OnEvent", guard("Setup.OnEvent", function(_, e)
        if e == "PLAYER_LOGIN" then S.OnLogin()
        elseif e == "PLAYER_REGEN_DISABLED" then S.OnCombatStart()
        elseif e == "PLAYER_REGEN_ENABLED" then S.OnCombatEnd() end
    end))
end
