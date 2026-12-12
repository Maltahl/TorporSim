-- TorporSim: battleground timers and history (F203, merged F089; spec naowh-pvp.md). Behaviour only from the spec; nothing copied.
--   gate countdown (START_TIMER, PvP type), spirit-healer wave bar (AREA_SPIRIT_HEALER_IN_RANGE), "enter within" bar on a queue pop,
--   WSG flag respawn after a capture-count rise, base/tower capture bars with learned capture times (TorporSimDB.bgCapSecs),
--   and the finished-match log (TorporSimDB.bgLog[charKey], 200 per character, newest last) with win rate and honor per hour.
-- Outside a battleground only UPDATE_BATTLEFIELD_STATUS and PLAYER_ENTERING_WORLD are registered. Scores are secret during a match:
-- they are read after PVP_MATCH_COMPLETE and a record is never saved half-read. Every API that Forever may lack is pcall'd.
-- No combat log. Bars run on a throttled OnUpdate only while a bar exists. Window: the PvP page of GuildTabs.lua.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local BG = {}
ns.BGTimers = BG

BG.MAPS = { [30] = "Alterac Valley", [489] = "Warsong Gulch", [2996] = "Warsong Gulch", [529] = "Arathi Basin", [2997] = "Darkspear Islands" }
BG.LOG_CAP = 200
BG.SPIRIT_WAVE, BG.FLAG_RESPAWN = 30, 23 -- their hints; verify in game (probe 6)
BG.RANGE = { base = { 10, 180 }, tower = { 60, 600 }, graveyard = { 60, 600 } }
BG.OPTS = { "timers", "captures", "winEstimate", "history", "flags", "roster", "nearby", "nearbyAlert", "kosAlert", "auras" }
local DEF = { kosAlert = true }

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function plain(v) return v ~= nil and not secret(v) end
local function clock() return num(pc(_G.GetTime)) or 0 end
local function adb() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end

---------------------------------------------------------------- options (TorporSimCharDB.pvp, all off but kosAlert)
local function pvp() local c = cdb(); if type(c.pvp) ~= "table" then c.pvp = {} end return c.pvp end
function BG.Opt(k) local v = pvp()[k]; if v == nil then return DEF[k] or false end return v and true or false end
function BG.SetOpt(k, on)
    local ok = false
    for _, o in ipairs(BG.OPTS) do if o == k then ok = true end end
    if not ok then return false end
    pvp()[k] = on and true or false
    if BG.Refresh then BG.Refresh() end
    return true
end

---------------------------------------------------------------- bars (data first; the HUD paints from this)
local bars, hud = {}, nil
function BG.Bars() return bars end
local function paint()
    if not _G.CreateFrame then return end
    if not hud then
        local ok, f = pcall(_G.CreateFrame, "Frame", "TorporSimBGHud", _G.UIParent)
        if not ok or not f then return end
        pcall(function() f:SetSize(220, 90); f:SetPoint("TOP", _G.UIParent, "TOP", 0, -160) end)
        hud = { frame = f, lines = {} }
        for i = 1, 6 do
            local ok2, fs = pcall(f.CreateFontString, f, nil, "OVERLAY", "GameFontNormalSmall")
            if ok2 and fs then pcall(fs.SetPoint, fs, "TOP", f, "TOP", 0, -(i - 1) * 14); hud.lines[i] = fs end
        end
    end
    local keys = {}
    for k in pairs(bars) do keys[#keys + 1] = k end
    table.sort(keys)
    local t = clock()
    for i, fs in ipairs(hud.lines) do
        local b = bars[keys[i]]
        if b then
            local left = math.max(0, b.start + b.dur - t)
            pcall(fs.SetText, fs, string.format("%s %d:%02d", b.label, math.floor(left / 60), math.floor(left % 60)))
        else pcall(fs.SetText, fs, "") end
    end
    pcall(hud.frame[#keys > 0 and "Show" or "Hide"], hud.frame)
    local want = #keys > 0
    if want ~= hud.ticking then -- the script is set once per change, not per repaint
        hud.ticking = want
        local acc = 0
        pcall(hud.frame.SetScript, hud.frame, "OnUpdate", want and function(_, dt)
            acc = acc + (dt or 0); if acc < 0.2 then return end; acc = 0; paint()
        end or nil)
    end
end
function BG.StartBar(key, label, dur, start)
    start = start or clock()
    bars[key] = { label = label, dur = dur, start = start }
    pc(paint)
    if _G.C_Timer and _G.C_Timer.After then
        local mine = bars[key]
        pcall(_G.C_Timer.After, dur + 0.5, function() if bars[key] == mine then bars[key] = nil; pc(paint) end end) -- one timer hides it
    end
end
function BG.StopBar(key) if bars[key] then bars[key] = nil; pc(paint) end end
local function clearBars() for k in pairs(bars) do bars[k] = nil end pc(paint) end

---------------------------------------------------------------- where are we, who listens
local ALWAYS = { UPDATE_BATTLEFIELD_STATUS = true, PLAYER_ENTERING_WORLD = true }
local frame, reg = nil, {}
function BG.Registered() return reg end
local function setEvents(want)
    for e in pairs(reg) do if not want[e] then reg[e] = nil; if frame then pcall(frame.UnregisterEvent, frame, e) end end end
    for e in pairs(want) do if not reg[e] then reg[e] = true; if frame then pcall(frame.RegisterEvent, frame, e) end end end
end
local function curMap() return num(select(8, pc(_G.GetInstanceInfo))) end
local inBG, pending = nil, nil
function BG.InBG() return inBG end
local function bgEvents()
    local w = { UPDATE_BATTLEFIELD_STATUS = true, PLAYER_ENTERING_WORLD = true }
    if BG.Opt("timers") then
        w.START_TIMER, w.STOP_TIMER_OF_TYPE = true, true
        w.AREA_SPIRIT_HEALER_IN_RANGE, w.AREA_SPIRIT_HEALER_OUT_OF_RANGE, w.PLAYER_UNGHOST = true, true, true
        w.UPDATE_UI_WIDGET = true
    end
    if BG.Opt("captures") then w.AREA_POIS_UPDATED = true end
    if BG.Opt("history") then w.PVP_MATCH_COMPLETE = true end
    if pending then w.ADDON_RESTRICTION_STATE_CHANGED, w.UPDATE_BATTLEFIELD_SCORE = true, true end
    return w
end
function BG.Refresh()
    local m = curMap()
    inBG = m and BG.MAPS[m] and m or nil
    setEvents(inBG and bgEvents() or ALWAYS)
end

---------------------------------------------------------------- gate, enter-by, spirit wave
local PVP_TIMER = 1 -- Enum.StartTimerType.PvPBeginTimer on retail; probe on Forever
local function pvpTimerType() local E = _G.Enum; return E and E.StartTimerType and num(E.StartTimerType.PvPBeginTimer) or PVP_TIMER end
local function enterBy()
    if not BG.Opt("timers") then return end
    local n = num(pc(_G.GetMaxBattlefieldID)) or 3
    for i = 1, n do
        local status = pc(_G.GetBattlefieldStatus, i)
        if status == "confirm" then
            local secs = num(pc(_G.GetBattlefieldPortExpiration, i))
            if secs and secs > 0 then BG.StartBar("enter" .. i, "Enter within", secs) end
        else BG.StopBar("enter" .. i) end
    end
end

---------------------------------------------------------------- flag respawn (WSG)
BG.WIDGETS = {} -- map -> { A = widgetID, H = widgetID }: from the UPDATE_UI_WIDGET probe (probe 2)
function BG.SetWidgets(map, a, h) BG.WIDGETS[map] = { A = a, H = h } end
local counts = {}
local function widgetText(id)
    local C = _G.C_UIWidgetManager
    local info = C and pc(C.GetIconAndTextWidgetVisualizationInfo, id)
    local t = type(info) == "table" and info.text
    if type(t) ~= "string" or secret(t) then return nil end
    return t
end
local function onWidget(info)
    if not BG.Opt("timers") or not inBG then return end
    local id = type(info) == "table" and plain(info.widgetID) and info.widgetID
    local w = BG.WIDGETS[inBG] or BG.WIDGETS[({ [2996] = 489 })[inBG] or -1]
    if not id or not w then return end
    for side, wid in pairs(w) do
        if wid == id then
            local n = tonumber((widgetText(id) or ""):match("(%d+)%s*/%s*%d+"))
            if n then
                local old = counts[side]
                counts[side] = n
                if old and n > old then BG.StartBar("flag" .. side, side == "A" and "Alliance flag" or "Horde flag", BG.FLAG_RESPAWN) end -- first read = baseline
            end
        end
    end
end

---------------------------------------------------------------- capture bars + learned capture times
BG.POI = {} -- map -> { [textureIndex] = { kind = "neutral" | "assault" | "held" | "destroyed", side = "A" | "H" } } (probe 2)
function BG.SetPoiStates(map, t) BG.POI[map] = t end
local function capDB() local d = adb(); if type(d.bgCapSecs) ~= "table" then d.bgCapSecs = {} end return d.bgCapSecs end
function BG.CapSecs(map, kind) local m = capDB()[map]; return m and m[kind] or nil end
local function objKind(map, name)
    if map == 30 then
        local n = tostring(name):lower()
        if n:find("tower") or n:find("bunker") then return "tower" end
        if n:find("graveyard") then return "graveyard" end
    end
    return "base"
end
local objs = {}
local function same(a, b) return a and b and a.kind == b.kind and a.side == b.side end
local function learn(map, kind, secs)
    secs = math.floor(secs + 0.5)
    local r = BG.RANGE[kind]
    if not r or secs < r[1] or secs > r[2] then return end
    local c = capDB(); if type(c[map]) ~= "table" then c[map] = {} end
    c[map][kind] = secs
end
local function onPois()
    if not BG.Opt("captures") or not inBG then return end
    local states = BG.POI[inBG] or BG.POI[({ [2996] = 489 })[inBG] or -1]
    local C, M = _G.C_AreaPoiInfo, _G.C_Map
    local ui = M and num(pc(M.GetBestMapForUnit, "player"))
    local ids = C and ui and pc(C.GetAreaPOIForMap, ui)
    if not states or type(ids) ~= "table" then return end
    local t = clock()
    for _, id in ipairs(ids) do
        local info = pc(C.GetAreaPOIInfo, ui, id)
        local name, tex = type(info) == "table" and info.name, type(info) == "table" and plain(info.textureIndex) and num(info.textureIndex)
        local s = plain(name) and type(name) == "string" and tex and states[tex]
        if s then
            local kind = objKind(inBG, name)
            local o = objs[name]
            if not o then
                objs[name] = { st = s, at = t, stable = false, attack = nil }
                if s.kind == "assault" then
                    local secs = BG.CapSecs(inBG, kind)
                    if secs then BG.StartBar("cap_" .. name, name, secs, t) end -- seen on the first look: a bar, never a lesson
                end
            elseif same(o.st, s) then o.stable = true
            else
                if s.kind == "assault" then
                    o.attack = { from = o.st, at = t, learn = o.stable and o.st.kind ~= "assault" }
                    local secs = BG.CapSecs(inBG, kind)
                    if secs then BG.StartBar("cap_" .. name, name, secs, t) end
                elseif o.st.kind == "assault" and o.attack then
                    local a = o.attack
                    local taken = (s.kind == "held" and (a.from.kind ~= "held" or a.from.side ~= s.side)) or s.kind == "destroyed"
                    if a.learn and taken and not same(s, a.from) then learn(inBG, kind, t - a.at) end
                    o.attack = nil
                    BG.StopBar("cap_" .. name)
                end
                o.st, o.at, o.stable = s, t, false
            end
        end
    end
end

---------------------------------------------------------------- history
local function charKey()
    if ns.CharKey then local k = pc(ns.CharKey); if type(k) == "string" then return k end end
    return tostring(pc(_G.UnitName, "player") or "?") .. "-" .. tostring(pc(_G.GetRealmName) or "?")
end
local function logOf()
    local d = adb(); if type(d.bgLog) ~= "table" then d.bgLog = {} end
    local k = charKey()
    if type(d.bgLog[k]) ~= "table" then d.bgLog[k] = {} end
    return d.bgLog[k]
end
function BG.Log() return logOf() end
local FIELDS = { { "honor", "honorGained" }, { "hks", "honorableKills" }, { "deaths", "deaths" }, { "kbs", "killingBlows" }, { "dmg", "damageDone" }, { "heal", "healingDone" } }
-- own scores, or nil while any value is secret (never a half-read record)
local function readOwn()
    local C = _G.C_PvP
    local guid = pc(_G.UnitGUID, "player")
    if not C or not plain(guid) then return nil end
    local info = pc(C.GetScoreInfoByPlayerGuid, guid)
    if type(info) ~= "table" then return nil end
    local out = {}
    if secret(info.faction) then return nil end
    out.faction = num(info.faction)
    for _, f in ipairs(FIELDS) do
        local v = info[f[2]]
        if secret(v) then return nil end
        out[f[1]] = num(v) or 0
    end
    return out
end
local function trySave()
    if not pending then return false end
    local own = readOwn()
    if not own then return false end
    local p = pending
    local rec = p.rec
    if not rec then
        rec = { at = num(pc(_G.time)) or os.time(), map = p.map, secs = p.secs }
        local log = logOf()
        log[#log + 1] = rec
        while #log > BG.LOG_CAP do table.remove(log, 1) end
        p.rec = rec
    end
    rec.won, rec.lost, rec.draw = nil, nil, nil
    if p.winner == 0 or p.winner == 1 then
        local mine = own.faction
        if mine == p.winner then rec.won = true else rec.lost = true end
    else rec.draw = true end
    for _, f in ipairs(FIELDS) do rec[f[1]] = own[f[1]] end
    return true
end
local function onMatchComplete(winner, secs)
    if not BG.Opt("history") then return end
    pending = { winner = num(winner), secs = num(secs) or 0, map = inBG }
    BG.Refresh() -- retry events while pending
    trySave()
end

-- per battleground: n, won, lost, draw, winRate %, honor per hour (matches with a length); total row for 2+ battlegrounds; last 10
function BG.Summary()
    local log = logOf()
    local maps, nmaps, all = {}, 0, { n = 0, won = 0, lost = 0, draw = 0, honor = 0, secs = 0, hsecs = 0 }
    local function add(s, r)
        s.n = s.n + 1
        if r.won then s.won = s.won + 1 elseif r.lost then s.lost = s.lost + 1 else s.draw = s.draw + 1 end
        if (r.secs or 0) > 0 then s.honor = s.honor + (r.honor or 0); s.secs = s.secs + r.secs end
    end
    for _, r in ipairs(log) do
        local m = r.map or 0
        if not maps[m] then maps[m] = { n = 0, won = 0, lost = 0, draw = 0, honor = 0, secs = 0 }; nmaps = nmaps + 1 end
        add(maps[m], r); add(all, r)
    end
    local function fin(s)
        s.winRate = s.n > 0 and math.floor(s.won / s.n * 100 + 0.5) or 0
        s.honorPerHour = s.secs > 0 and math.floor(s.honor / s.secs * 3600 + 0.5) or nil
    end
    for _, s in pairs(maps) do fin(s) end
    fin(all)
    local last = {}
    for i = #log, math.max(1, #log - 9), -1 do last[#last + 1] = log[i] end
    return { maps = maps, total = nmaps >= 2 and all or nil, last = last }
end

---------------------------------------------------------------- the /pvp flag button (C_PvP.TogglePVP is restricted; a secure macro works)
function BG.FlagButton(parent)
    if not _G.CreateFrame then return nil end
    local ok, b = pcall(_G.CreateFrame, "Button", "TorporSimPvPFlag", parent or _G.UIParent, "SecureActionButtonTemplate")
    if not ok or not b then return nil end
    pcall(b.SetAttribute, b, "type", "macro")
    pcall(b.SetAttribute, b, "macrotext", "/pvp")
    pcall(b.RegisterForClicks, b, "AnyUp")
    return b
end

---------------------------------------------------------------- events
local H = {}
H.PLAYER_ENTERING_WORLD = function()
    clearBars(); counts, objs = {}, {}
    pending = nil -- a loading screen ends the match's late updates
    BG.Refresh()
end
H.UPDATE_BATTLEFIELD_STATUS = function() enterBy() end
H.START_TIMER = function(kind, remaining, total)
    if not BG.Opt("timers") or num(kind) ~= pvpTimerType() then return end
    local r = num(remaining)
    if r and r > 0 then BG.StartBar("gate", "Gates open", r) end
end
H.STOP_TIMER_OF_TYPE = function(kind) if num(kind) == pvpTimerType() then BG.StopBar("gate") end end
H.AREA_SPIRIT_HEALER_IN_RANGE = function()
    if not BG.Opt("timers") then return end
    local left = num(pc(_G.GetAreaSpiritHealerTime))
    if not left then return end
    left = math.max(0, math.min(BG.SPIRIT_WAVE, left))
    BG.StartBar("spirit", "Spirit wave", BG.SPIRIT_WAVE, clock() - (BG.SPIRIT_WAVE - left))
end
H.AREA_SPIRIT_HEALER_OUT_OF_RANGE = function() BG.StopBar("spirit") end
H.PLAYER_UNGHOST = function() BG.StopBar("spirit") end -- not PLAYER_ALIVE: releasing the spirit fires it too
H.UPDATE_UI_WIDGET = onWidget
H.AREA_POIS_UPDATED = onPois
H.PVP_MATCH_COMPLETE = onMatchComplete
H.ADDON_RESTRICTION_STATE_CHANGED = function() trySave() end
H.UPDATE_BATTLEFIELD_SCORE = function() trySave() end
function BG.OnEvent(e, ...) local f = H[e]; if f then return f(...) end end

---------------------------------------------------------------- John tools (F300)
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("pvp.history", { kind = "read", desc = "Your finished battlegrounds: per map matches, win rate, honor per hour; the last 10",
        returns = "{ maps = { [map] = { n, won, lost, draw, winRate, honorPerHour } }, last = { { map, won|lost|draw, secs, honor } } }",
        run = function()
            local s = BG.Summary()
            local last = {}
            for i, r in ipairs(s.last) do last[i] = { map = r.map, won = r.won, lost = r.lost, draw = r.draw, secs = r.secs, honor = r.honor } end
            return { maps = s.maps, total = s.total, last = last }
        end })
    TL.Register("pvp.state", { kind = "read", desc = "Whether you are in a battleground, and the running timer bars",
        returns = "{ inBG, map, bars = { key = seconds left } }",
        run = function()
            local out, t = {}, clock()
            for k, b in pairs(bars) do out[k] = math.max(0, math.floor(b.start + b.dur - t + 0.5)) end
            return { inBG = inBG and true or false, map = inBG and BG.MAPS[inBG] or nil, bars = out }
        end })
    TL.Register("pvp.capture_time", { kind = "read", desc = "Learned seconds to capture a base, tower or graveyard in a battleground map id",
        args = { map = { type = "id", req = true }, kind = { type = "enum", req = true, values = { "base", "tower", "graveyard" } } },
        returns = "{ secs | nil }", run = function(a) return { secs = BG.CapSecs(a.map, a.kind) } end })
    TL.Register("pvp.set_option", { kind = "action", desc = "Turn one PvP helper on or off (timers, captures, history, ...)",
        args = { key = { type = "enum", req = true, values = BG.OPTS }, on = { type = "boolean", req = true } },
        run = function(a) return BG.SetOpt(a.key, a.on) end })
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        frame = f
        BG.Refresh()
        pcall(f.SetScript, f, "OnEvent", function(_, e, ...)
            local G = ns.Governor
            if G and G.Run then G.Run("BGTimers", BG.OnEvent, e, ...) else pcall(BG.OnEvent, e, ...) end
        end)
    end
else BG.Refresh() end
return BG
