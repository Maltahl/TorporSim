-- TorporSim: nameplates replacement (F322, clean-room spec wow-forever-cleanroom/specs/plater-nameplates.md).
-- Our plates replace Blizzard's: one addon-owned frame tree per plate (built once on NAME_PLATE_CREATED, kept in a weak-keyed table,
-- none of our fields on Blizzard's frame; our child frame is parented to the plate and plate.UnitFrame carries only hooksecurefunc post-hooks),
-- Blizzard's plate.UnitFrame hidden by alpha 0 + Show/SetAlpha post-hooks (events kept, so the switch
-- back is live and needs no reload). Forbidden plates (friendly plates in instances) are never touched. The switch happens out of
-- combat (in combat it is queued), every handler runs under the F002 breaker ("Nameplates"): three errors in 60 s give Blizzard's plates
-- back for the session. Secrets: health through MobHealth (F370: calculator -> StatusBar sinks, execute alpha curve), threat through
-- the F295 number reader (UnitThreatSituation only), cast colours through the F295 select (EvaluateColorValueFromBoolean), range
-- through SetAlphaFromBoolean, target/focus/mouseover through a GUID compare. No Lua branch on a secret anywhere below.
-- Auras: AuraFilter (F369) containers. Quest-mob source and the Farmer kill tag are seams (QuestSource, SetTagProvider).
-- Per profile: TorporSimDB.nameplates[profile]; on/off per account: TorporSimDB.nameplates_on (new installs on, upgrades off).
-- Settings > Frames > Nameplates; John tools (F300) at the bottom.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local NP = { states = setmetatable({}, { __mode = "k" }), byUnit = {}, queue = {}, active = false, hooked = setmetatable({}, { __mode = "k" }),
    suppressed = setmetatable({}, { __mode = "k" }), cache = {}, rr = 0, releasePending = setmetatable({}, { __mode = "k" }), filled = setmetatable({}, { __mode = "k" }) }
ns.Nameplates = NP

NP.KINDS = { "enemyNpc", "enemyPlayer", "friendNpc", "friendPlayer" }
NP.LABEL = { enemyNpc = "Enemy NPCs", enemyPlayer = "Enemy players", friendNpc = "Friendly NPCs", friendPlayer = "Friendly players" }
NP.ALPHA_MODES = { "none", "target", "range", "both" }
NP.HEALTH_MODES = { "off", "percent", "current", "both", "curmax", "missing" }
NP.TICK, NP.TICK_MAX = 0.1, 20
-- nameplate CVars we save in the profile (written out of combat only); the exact Forever set is an in-game probe
NP.CVARS = { nameplateShowEnemies = true, nameplateShowFriends = true, nameplateShowAll = true, nameplateMotion = true,
    nameplateMaxDistance = true, nameplateOtherTopInset = true, nameplateOtherBottomInset = true, nameplateOverlapV = true, nameplateOverlapH = true }
NP.NPC_MAX = 500
local ADDONS = { "Plater", "Kui_Nameplates", "TidyPlates_ThreatPlates", "ThreatPlates", "ElvUI" }

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function plain(v) return type(v) ~= "nil" and not secret(v) end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i, j, k, l = pcall(f, ...); if ok then return a, b, c, d, e, g, h, i, j, k, l end end -- 11 returns: UnitCastingInfo's spellID is the 9th
local function is(v) return plain(v) and v == true end -- a plain true; a secret is unknown (false)
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function Th() return ns.Theme end

---------------------------------------------------------------- settings (per profile) + on/off (per account)
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function profile() local P = ns.Profiles; local n = P and P.Current and call(P.Current); return type(n) == "string" and n or "Default" end
local function frameCol(k, fb) local t = Th(); local c = t and t.FRAME and t.FRAME[k]; if type(c) == "table" then return { c[1], c[2], c[3] } end return fb end
local DEFS
local function defaults()
    return {
        width = 110, height = 10, clickHeight = 24, targetScale = 1.1, role = "auto",
        threatBar = true, threatBorder = false, threatName = false, threatWins = false, questColour = false,
        execute = 20, executeHigh = 0, executeAlpha = 0.6,
        alphaMode = "none", nonTargetAlpha = 0.7, rangeAlpha = 0.4, rangeSpell = false,
        healthText = "off", auras = true, castShow = true, tagSide = "right",
        kinds = { enemyNpc = true, enemyPlayer = true, friendNpc = true, friendPlayer = true },
        classColour = { enemyPlayer = true, friendPlayer = false },
        surname = { enemyPlayer = false, friendPlayer = false },
        icons = { quest = true, rare = true, raid = true, class = true },
        colours = { hostile = frameCol("hostile", { 0.78, 0.22, 0.18 }), neutral = frameCol("neutral", { 0.9, 0.76, 0.29 }),
            friendly = frameCol("friendly", { 0.3, 0.76, 0.42 }), tapped = frameCol("tapped", { 0.5, 0.5, 0.5 }), quest = { 0.95, 0.8, 0.2 } },
        threatColours = {
            tank = { aggro = { 0.2, 0.75, 0.3 }, low = { 0.95, 0.7, 0.2 }, othertank = { 0.3, 0.6, 1 }, none = { 0.85, 0.2, 0.2 }, solo = { 0.78, 0.22, 0.18 } },
            dps = { aggro = { 0.85, 0.2, 0.2 }, high = { 0.95, 0.6, 0.2 }, group = { 0.3, 0.6, 1 } },
        },
        castColours = { base = { 0.95, 0.75, 0.2 }, channel = { 0.35, 0.7, 0.95 }, important = { 0.9, 0.3, 0.9 }, range = { 0.5, 0.5, 0.5 },
            shield = { 0.6, 0.6, 0.65 }, interrupted = { 0.85, 0.15, 0.15 } },
        npcColours = {}, castSpellColours = {}, forceBlizzard = {}, cvars = {},
    }
end
local function fill(dst, def)
    for k, v in pairs(def) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            if next(v) ~= nil and (k ~= "npcColours" and k ~= "castSpellColours" and k ~= "forceBlizzard" and k ~= "cvars") then fill(dst[k], v) end
        elseif type(dst[k]) ~= type(v) then dst[k] = v end
    end
end
function NP.Cfg()
    local a = acct()
    if type(a.nameplates) ~= "table" then a.nameplates = {} end
    local c = a.nameplates[profile()]
    if type(c) ~= "table" then c = {}; a.nameplates[profile()] = c end
    if not NP.filled[c] then DEFS = DEFS or defaults(); fill(c, DEFS); NP.filled[c] = true end
    return c
end
function NP.Conflict()
    local f = _G.C_AddOns and _G.C_AddOns.IsAddOnLoaded or _G.IsAddOnLoaded
    if type(f) ~= "function" then return nil end
    for _, n in ipairs(ADDONS) do if call(f, n) == true then return n end end
    return nil
end
function NP.On() return acct().nameplates_on == true and not NP.Conflict() and not NP.broken end
function NP.State(plate) return NP.states[plate] end
function NP.UnitPlate(unit) return NP.byUnit[unit] end

---------------------------------------------------------------- pure logic
-- NPC id from a GUID (field 6); nil for players, and for a secret or missing GUID (identity-secret units: no NPC-ID features)
function NP.NpcID(guid)
    if not plain(guid) or type(guid) ~= "string" then return nil end
    local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)") or guid:match("^Vehicle%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    return tonumber(id)
end

-- first match wins: NPC colour, threat, tapped, quest, class, reaction -> colour, source. (threatWins: threat before the NPC colour)
function NP.Colour(c)
    local threat = c.threat and c.threatBar
    if threat and c.threatWins then return c.threat, "threat" end
    if c.npc then return c.npc, "npc" end
    if threat then return c.threat, "threat" end
    if c.tapped then return c.tapped_colour or c.tappedColour or { 0.5, 0.5, 0.5 }, "tapped" end
    if c.quest then return c.quest, "quest" end
    if c.player and c.class then return c.class, "class" end
    return c.reaction or { 1, 1, 1 }, "reaction"
end

-- the player's role: tank by assigned role, tank form or stance, or the override. -> "tank" | "dps"
function NP.Role()
    local r = NP.Cfg().role
    if r == "tank" or r == "dps" then return r end
    if call(_G.UnitGroupRolesAssigned, "player") == "TANK" then return "tank" end
    local _, class = call(_G.UnitClass, "player")
    if class == "DRUID" and call(_G.GetShapeshiftFormID) == 5 then return "tank" end
    if class == "WARRIOR" and call(_G.GetShapeshiftForm) == 2 then return "tank" end
    return "dps"
end

-- status: UnitThreatSituation 0-3 (nil = unknown); o: tapped, solo, otherTank, attackingGroup, inCombat -> state key | nil
function NP.ThreatState(role, status, o)
    o = o or {}
    if o.tapped then return "tapped" end
    if status == nil then return o.inCombat == false and "idle" or nil end
    if status >= 2 then return "aggro" end
    if role == "tank" then
        if status == 1 then return "low" end
        if o.otherTank then return "othertank" end
    elseif status == 1 then return "high" end
    if role ~= "tank" and o.attackingGroup then return "group" end
    if o.solo then return "solo" end
    return "none"
end

-- 0-3 or nil. A secret status goes through the F295 number reader; without it the bar keeps its base colour.
function NP.ReadThreat(unit)
    local v = call(_G.UnitThreatSituation, "player", unit)
    if type(v) == "nil" then return nil end
    if not secret(v) then return type(v) == "number" and v or nil end
    local S = ns.Secrets
    if not (S and S.Number and S.IsOn and S.IsOn("number")) then return nil end
    local n = S.Number(v, 0, 3, 0.5)
    if type(n) ~= "number" then return nil end
    return math.max(0, math.min(3, math.floor(n + 0.5)))
end

function NP.ExecuteLine(width, pct) return width * pct / 100 end

-- plain-Lua alphas (in range, out of range) for a mode and whether the plate is the target
function NP.RangeAlphas(mode, isTarget)
    local c = NP.Cfg()
    local nt, ra = c.nonTargetAlpha, c.rangeAlpha
    if mode == "target" then local a = isTarget and 1 or nt; return a, a end
    if mode == "range" then return 1, ra end
    if mode == "both" then if isTarget then return 1, ra end return nt, nt * ra end
    return 1, 1
end

-- a secret in-range flag is never compared: SetAlphaFromBoolean on every region; a plain one uses SetAlpha; nil = unknown = in range
function NP.ApplyRange(regions, flag, inA, outA)
    if secret(flag) then
        for _, r in ipairs(regions) do if r and r.SetAlphaFromBoolean then pcall(r.SetAlphaFromBoolean, r, flag, inA, outA) end end
        return
    end
    local a = type(flag) == "nil" and inA or (flag and inA or outA)
    for _, r in ipairs(regions) do if r then r:SetAlpha(a) end end
end
function NP.UnitRange(unit)
    local sp = NP.Cfg().rangeSpell
    local CS = _G.C_Spell
    if sp and CS and CS.IsSpellInRange then return call(CS.IsSpellInRange, sp, unit) end
    local inR, checked = call(_G.UnitInRange, unit)
    if secret(inR) then return inR end
    if is(checked) then return inR end
    return nil
end

-- same unit by GUID when both are plain; else UnitIsUnit when the client says the tokens are comparable; else false (no highlight)
function NP.SameUnit(a, b)
    local ga, gb = call(_G.UnitGUID, a), call(_G.UnitGUID, b)
    if plain(ga) and plain(gb) then return type(ga) == "string" and ga == gb end
    if type(ga) == "nil" or type(gb) == "nil" then return false end
    local CS = _G.C_Secrets
    if CS and CS.CanCompareUnitTokens and is(call(CS.CanCompareUnitTokens, a, b)) then
        local v = call(_G.UnitIsUnit, a, b)
        return plain(v) and v == true
    end
    return false
end

-- cast fill colour: base, then important, then out of range (flags.range = out of range, flags.inRange = in range), then not
-- interruptible; one select pass of three channels each. Flags may be secret: the select (F295 R4) picks without a Lua branch.
function NP.CastColour(cols, flags)
    local cur = { cols.base[1], cols.base[2], cols.base[3] }
    local S = ns.Secrets
    local function pass(flag, col, swap)
        if type(flag) == "nil" or not (S and S.Select) then return end
        for i = 1, 3 do
            local v
            if swap then v = S.Select(flag, cur[i], col[i]) else v = S.Select(flag, col[i], cur[i]) end
            if type(v) ~= "nil" then cur[i] = v end
        end
    end
    pass(flags.important, cols.important)
    if type(flags.range) ~= "nil" then pass(flags.range, cols.range) else pass(flags.inRange, cols.range, true) end
    pass(flags.notInt, cols.shield)
    return cur[1], cur[2], cur[3]
end

-- Forever names are first + surname; "show surname" joins them with the client's separator (full name for friend matching elsewhere)
function NP.DisplayName(first, surname, show, sep)
    if not plain(first) or not show or not plain(surname) or type(surname) ~= "string" or surname == "" then return first end
    return tostring(first) .. (sep or _G.SURNAME_SEPARATOR or " ") .. surname
end

-- quest-mob mark: UnitIsQuestBoss, or the NPC id is an objective of an active quest (NP.QuestSource seam); cached per NPC id until QUEST_LOG_UPDATE
function NP.QuestMob(unit, npc)
    if is(call(_G.UnitIsQuestBoss, unit)) then return true end
    if type(npc) ~= "number" then return false end
    local c = NP.cache[npc]
    if c ~= nil then return c end
    local src = NP.QuestSource
    c = type(src) == "function" and call(src, npc) == true or false
    NP.cache[npc] = c
    return c
end
NP.QuestSource = nil -- seam: function(npcId) -> boolean (the quest graph / tooltip-data check, out of combat)
function NP.SetTagProvider(fn) NP.tagFn = type(fn) == "function" and fn or nil end -- Farmer tag seam: function(npcId) -> text | nil

---------------------------------------------------------------- NPC colours (by NPC id)
function NP.SetNpcColour(npc, c, name, scriptsOnly)
    npc = tonumber(npc)
    local t = NP.Cfg().npcColours
    if not npc or npc < 1 or type(c) ~= "table" then return false end
    if not t[npc] then local n = 0; for _ in pairs(t) do n = n + 1 end; if n >= NP.NPC_MAX then return false end end
    t[npc] = { c = { tonumber(c[1]) or 1, tonumber(c[2]) or 1, tonumber(c[3]) or 1 }, name = type(name) == "string" and name ~= "" and name:sub(1, 40) or nil, scripts = scriptsOnly and true or nil }
    if NP.active then NP.RefreshAll() end
    return true
end
function NP.ClearNpcColour(npc) NP.Cfg().npcColours[tonumber(npc) or -1] = nil; if NP.active then NP.RefreshAll() end; return true end

---------------------------------------------------------------- frame parts
local function tex(f, layer, c, sub)
    local t = f:CreateTexture(nil, layer or "ARTWORK", nil, sub)
    t:SetTexture((Th() and Th().WHITE8) or "Interface\\Buttons\\WHITE8X8")
    if c then t:SetVertexColor(c[1], c[2], c[3], c[4] or 1) end
    return t
end
local function bar(f)
    local b = _G.CreateFrame("StatusBar", nil, f)
    b:SetStatusBarTexture(Th() and Th().FRAME and Th().FRAME.bar or "Interface\\Buttons\\WHITE8X8")
    b:SetMinMaxValues(0, 1); b:SetValue(0)
    return b
end
local function text(f, tmpl, point, rel, relPoint, x, y)
    local fs = f:CreateFontString(nil, "OVERLAY", tmpl or "GameFontHighlightSmall")
    fs:SetPoint(point, rel, relPoint or point, x or 0, y or 0)
    fs:SetWordWrap(false)
    return fs
end

-- the visual tree of one plate, made once
local function build(plate)
    local c = NP.Cfg()
    local st = { plate = plate }
    local root = _G.CreateFrame("Frame", nil, plate)
    root:SetPoint("TOPLEFT", plate, "TOPLEFT"); root:SetPoint("BOTTOMRIGHT", plate, "BOTTOMRIGHT")
    st.root = root
    st.hit = _G.CreateFrame("Frame", nil, root); st.hit:SetPoint("CENTER", plate, "CENTER"); st.hit:SetSize(c.width, c.clickHeight)
    st.stack = _G.CreateFrame("Frame", nil, root); st.stack:SetPoint("CENTER", plate, "CENTER"); st.stack:SetSize(c.width, c.height + 14)
    local body = _G.CreateFrame("Frame", nil, root)
    body:SetPoint("CENTER", plate, "CENTER", 0, 0); body:SetSize(c.width, c.height)
    st.body = body
    st.targetGlow = tex(body, "BACKGROUND", { 1, 1, 1, 0.9 }, -2)
    st.targetGlow:SetPoint("TOPLEFT", -3, 3); st.targetGlow:SetPoint("BOTTOMRIGHT", 3, -3); st.targetGlow:Hide()
    st.focusGlow = tex(body, "BACKGROUND", { 0.4, 0.7, 1, 0.9 }, -2)
    st.focusGlow:SetPoint("TOPLEFT", -3, 3); st.focusGlow:SetPoint("BOTTOMRIGHT", 3, -3); st.focusGlow:Hide()
    st.mouseGlow = tex(body, "BACKGROUND", { 1, 1, 1, 0.35 }, -1)
    st.mouseGlow:SetPoint("TOPLEFT", -2, 2); st.mouseGlow:SetPoint("BOTTOMRIGHT", 2, -2); st.mouseGlow:Hide()
    local border = tex(body, "BACKGROUND", { 0, 0, 0, 1 }, 0)
    border:SetPoint("TOPLEFT", -1, 1); border:SetPoint("BOTTOMRIGHT", 1, -1)
    st.border = border
    local bg = tex(body, "BACKGROUND", Th() and Th().FRAME and Th().FRAME.track or { 0.08, 0.08, 0.1 }, 1); bg:SetAllPoints()
    st.health = bar(body); st.health:SetAllPoints()
    st.exec = tex(st.health, "OVERLAY", frameCol("execute", { 0.85, 0.17, 0.17 })); st.exec:SetAllPoints(); st.exec:SetAlpha(0)
    st.execHigh = tex(st.health, "OVERLAY", { 0.95, 0.85, 0.3 }); st.execHigh:SetAllPoints(); st.execHigh:SetAlpha(0)
    st.execLine = tex(st.health, "OVERLAY", frameCol("execute", { 0.85, 0.17, 0.17 })); st.execLine:SetWidth(1)
    st.execLineHigh = tex(st.health, "OVERLAY", { 0.95, 0.85, 0.3 }); st.execLineHigh:SetWidth(1)
    st.name = text(body, "GameFontHighlightSmall", "BOTTOM", body, "TOP", 0, 2)
    st.hpText = text(st.health, "GameFontHighlightSmall", "RIGHT", st.health, "RIGHT", -2, 0)
    st.tag = text(body, "GameFontNormalSmall", "LEFT", body, "RIGHT", 4, 0); st.tag:Hide()
    st.quest = text(body, "GameFontNormalLarge", "RIGHT", body, "LEFT", -2, 0); st.quest:SetText("!"); st.quest:Hide()
    st.classif = tex(body, "OVERLAY"); st.classif:SetSize(8, 8); st.classif:SetPoint("RIGHT", body, "LEFT", -2, 0); st.classif:Hide()
    st.raid = body:CreateTexture(nil, "OVERLAY"); st.raid:SetSize(16, 16); st.raid:SetPoint("BOTTOM", st.name, "TOP", 0, 2)
    st.raid:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons"); st.raid:Hide()
    -- cast bar: a sibling of the body so range alpha dims each separately
    local cb = bar(root)
    cb:SetPoint("TOP", body, "BOTTOM", 0, -3); cb:SetSize(c.width, 10); cb:Hide()
    st.castBar = cb
    local cbg = tex(cb, "BACKGROUND", Th() and Th().FRAME and Th().FRAME.track or { 0.08, 0.08, 0.1 }); cbg:SetAllPoints()
    st.castText = text(cb, "GameFontHighlightSmall", "LEFT", cb, "LEFT", 3, 0)
    st.shield = tex(cb, "OVERLAY", { 1, 1, 1, 0.9 }); st.shield:SetSize(3, 10); st.shield:SetPoint("LEFT", cb, "LEFT", 0, 0); st.shield:Hide()
    st.spark = tex(cb, "OVERLAY", { 1, 1, 1, 0.8 }); st.spark:SetSize(2, 10); st.spark:SetPoint("RIGHT", cb, "RIGHT", 0, 0); st.spark:Hide()
    NP.states[plate] = st
    return st
end

---------------------------------------------------------------- suppressing and restoring Blizzard's plate
-- alpha 0 + mouse off + a Show post-hook; never Hide, never unregistered, never a field written into it
local function suppress(plate)
    local uf = plate.UnitFrame
    if type(uf) ~= "table" then return end
    if not NP.suppressed[uf] then
        NP.suppressed[uf] = { mouse = call(uf.IsMouseEnabled, uf) ~= false }
    end
    uf:SetAlpha(0)
    call(uf.EnableMouse, uf, false)
    if not NP.hooked[uf] and type(_G.hooksecurefunc) == "function" and type(uf.Show) == "function" then
        NP.hooked[uf] = true
        local function keep(_, a)
            if plain(a) and a == 0 then return end
            pcall(function()
                local s = NP.suppressed[uf]
                if NP.active and s and s.on ~= false and not s.busy then s.busy = true; pcall(uf.SetAlpha, uf, 0); s.busy = false end -- reentrancy guard
            end)
        end
        pcall(_G.hooksecurefunc, uf, "Show", keep)
        if type(uf.SetAlpha) == "function" then pcall(_G.hooksecurefunc, uf, "SetAlpha", keep) end
    end
    NP.suppressed[uf].on = true
end
-- hand the plate's hit test and stacking back to the client (they pointed at our frames)
local function releasePlate(plate)
    local st = NP.states[plate]
    if not st then return end
    -- not changeable in combat: keep the flags and retry after combat (and on the next bind)
    if st.hitSet and call(plate.CanChangeHitTestPoints, plate) == true then call(plate.ClearAllHitTestPoints, plate); st.hitSet = nil end
    if st.stackSet and not combat() then call(plate.SetStackingBoundsFrame, plate, nil); st.stackSet = nil end
    if st.hitSet or st.stackSet then NP.releasePending[plate] = true else NP.releasePending[plate] = nil end
end
NP.releaseNow = releasePlate
local function unsuppress(plate)
    releasePlate(plate)
    local uf = plate.UnitFrame
    local s = type(uf) == "table" and NP.suppressed[uf]
    if not s then return end
    s.on = false
    uf:SetAlpha(1)
    call(uf.EnableMouse, uf, s.mouse)
end

---------------------------------------------------------------- per-plate refresh (no Lua decision on a secret)
local function kindOf(unit)
    local player = is(call(_G.UnitIsPlayer, unit))
    local atk = call(_G.UnitCanAttack, "player", unit)
    local enemy = plain(atk) and atk == true
    return (enemy and "enemy" or "friend") .. (player and "Player" or "Npc"), enemy, player
end
local function exists(u) local v = call(_G.UnitExists, u); return plain(v) and v == true end

local function reactionColour(cfg, unit)
    local r = call(_G.UnitReaction, unit)
    if not plain(r) or type(r) ~= "number" then return cfg.colours.neutral end
    if r <= 3 then return cfg.colours.hostile elseif r == 4 then return cfg.colours.neutral end
    return cfg.colours.friendly
end
local function classColour(unit)
    local _, class = call(_G.UnitClass, unit)
    local t = _G.RAID_CLASS_COLORS
    local c = plain(class) and t and t[class]
    return c and { c.r, c.g, c.b } or nil
end

local function paintColour(st)
    local cfg, unit = NP.Cfg(), st.unit
    local npcEntry = st.npc and cfg.npcColours[st.npc]
    local role = NP.Role()
    local status = NP.ReadThreat(unit)
    local tapped = is(call(_G.UnitIsTapDenied, unit))
    local tstate = NP.ThreatState(role, status, { tapped = tapped, solo = not is(call(_G.IsInGroup)),
        inCombat = not (function(v) return plain(v) and v == false end)(call(_G.UnitAffectingCombat, unit)) })
    local tcol = tstate and cfg.threatColours[role] and cfg.threatColours[role][tstate]
    local ctx = { npc = npcEntry and not npcEntry.scripts and npcEntry.c or nil, threat = tcol, threatBar = cfg.threatBar, threatWins = cfg.threatWins,
        tapped = tapped, tappedColour = cfg.colours.tapped,
        quest = cfg.questColour and st.isQuest and cfg.colours.quest or nil,
        player = st.player, class = st.player and cfg.classColour[st.kind] and classColour(unit) or nil, reaction = reactionColour(cfg, unit) }
    local c, src = NP.Colour(ctx)
    st.colourSource, st.threatState = src, tstate
    st.health:SetStatusBarColor(c[1], c[2], c[3], 1)
    if cfg.threatBorder and tcol then st.border:SetVertexColor(tcol[1], tcol[2], tcol[3], 1) else st.border:SetVertexColor(0, 0, 0, 1) end
    if cfg.threatName and tcol then st.name:SetTextColor(tcol[1], tcol[2], tcol[3]) else st.name:SetTextColor(1, 1, 1) end
end

local function paintHealth(st)
    local cfg, MH, unit = NP.Cfg(), ns.MobHealth, st.unit
    if MH then MH.Fill(st.health, unit)
    else st.health:SetMinMaxValues(0, call(_G.UnitHealthMax, unit) or 1); st.health:SetValue(call(_G.UnitHealth, unit) or 0) end
    if MH and cfg.healthText ~= "off" then pcall(MH.Text, st.hpText, unit, cfg.healthText, { plate = true }); st.hpText:Show() else st.hpText:SetText(""); st.hpText:Hide() end
    -- execute marks: alpha from the F370 step curve, no branch on health
    if MH and MH.Indicator then
        MH.Indicator({ st.exec }, unit, cfg.execute, cfg.executeAlpha, false)
        if cfg.executeHigh > 0 then MH.Indicator({ st.execHigh }, unit, cfg.executeHigh, cfg.executeAlpha * 0.6, true) else st.execHigh:SetAlpha(0) end
    end
end

local function paintGeometry(st)
    local cfg = NP.Cfg()
    st.body:SetSize(cfg.width, cfg.height); st.hit:SetSize(cfg.width, cfg.clickHeight); st.stack:SetSize(cfg.width, cfg.height + 14)
    st.castBar:SetWidth(cfg.width)
    -- the threshold lines are always drawn: they need no health
    local function line(l, pct)
        l:ClearAllPoints()
        if pct > 0 then
            local x = NP.ExecuteLine(cfg.width, pct)
            l:SetPoint("TOP", st.health, "TOPLEFT", x, 0); l:SetPoint("BOTTOM", st.health, "BOTTOMLEFT", x, 0); l:SetAlpha(0.7); l:Show()
        else l:Hide() end
    end
    line(st.execLine, cfg.execute); line(st.execLineHigh, cfg.executeHigh)
end

local function paintInfo(st)
    local cfg, unit = NP.Cfg(), st.unit
    local first, second = call(_G.UnitName, unit)
    local label = NP.DisplayName(first, plain(second) and second or nil, st.player and cfg.surname[st.kind], nil)
    local entry = st.npc and cfg.npcColours[st.npc]
    if entry and entry.name then label = entry.name end
    if type(label) == "nil" then label = "" end
    st.name:SetText(label)
    -- icons
    local cls = call(_G.UnitClassification, unit)
    local ic = cfg.icons
    local C = { elite = "elite", rare = "rare", rareelite = "elite", worldboss = "boss" }
    local key = plain(cls) and C[cls]
    if ic.rare and key then local c = frameCol(key, { 1, 1, 1 }); st.classif:SetVertexColor(c[1], c[2], c[3], 1); st.classif:Show() else st.classif:Hide() end
    st.isQuest = NP.QuestMob(unit, st.npc)
    if ic.quest and st.isQuest then st.quest:Show() else st.quest:Hide() end
    local ri = ic.raid and call(_G.GetRaidTargetIndex, unit)
    if type(ri) == "number" and plain(ri) and ri >= 1 and ri <= 8 then
        local l, t = ((ri - 1) % 4) * 0.25, math.floor((ri - 1) / 4) * 0.5
        st.raid:SetTexCoord(l, l + 0.25, t, t + 0.5); st.raid:Show()
    else st.raid:Hide() end
    -- the Farmer tag seam: never on an identity-secret unit
    local tag = st.npc and NP.tagFn and call(NP.tagFn, st.npc)
    if type(tag) == "string" and tag ~= "" then
        st.tag:ClearAllPoints()
        local side = cfg.tagSide
        if side == "left" then st.tag:SetPoint("RIGHT", st.body, "LEFT", -4, 0) elseif side == "top" then st.tag:SetPoint("BOTTOM", st.name, "TOP", 0, 2)
        elseif side == "bottom" then st.tag:SetPoint("TOP", st.body, "BOTTOM", 0, -2) else st.tag:SetPoint("LEFT", st.body, "RIGHT", 4, 0) end
        st.tag:SetText(tag); st.tag:Show()
    else st.tag:Hide() end
end

local function paintHighlights(st)
    local u = st.unit
    st.isTarget = NP.SameUnit(u, "target")
    st.targetGlow:SetShown(st.isTarget)
    st.focusGlow:SetShown(NP.SameUnit(u, "focus"))
    st.body:SetScale(st.isTarget and NP.Cfg().targetScale or 1)
end

local function paintRange(st)
    local cfg = NP.Cfg()
    local inA, outA = NP.RangeAlphas(cfg.alphaMode, st.isTarget)
    local flag = (cfg.alphaMode == "range" or cfg.alphaMode == "both") and NP.UnitRange(st.unit) or nil
    local regions = { st.body, st.castBar }
    local s = st.auraSet
    if s then regions[#regions + 1] = s.A; regions[#regions + 1] = s.B; regions[#regions + 1] = s.S end
    NP.ApplyRange(regions, flag, inA, outA)
end

---------------------------------------------------------------- cast bar
local function castEnd(st) st.interrupted = nil; st.castBar:Hide(); st.castBar:SetScript("OnUpdate", nil); st.casting = nil end
local function paintCast(st)
    local cfg, unit, cb = NP.Cfg(), st.unit, st.castBar
    if not cfg.castShow then castEnd(st); return end
    local name, _, _, startMs, endMs, _, _, notInt, spellID = call(_G.UnitCastingInfo, unit)
    local channel = false
    if type(name) == "nil" then
        local n2, _, _, s2, e2, _, ni2, sid2 = call(_G.UnitChannelInfo, unit)
        if type(n2) == "nil" then castEnd(st); return end
        name, startMs, endMs, notInt, spellID, channel = n2, s2, e2, ni2, sid2, true
    end
    st.interrupted = nil
    st.casting, st.castToken = true, (st.castToken or 0) + 1
    st.castText:SetText(name)
    local cols = cfg.castColours
    local own = plain(spellID) and cfg.castSpellColours[spellID]
    if own and own.c then cols = { base = own.c, channel = own.c, important = cols.important, range = cols.range, shield = cols.shield } end
    local flags = { notInt = notInt }
    local CS = _G.C_Spell
    if plain(spellID) and type(spellID) == "number" and CS and CS.IsSpellImportant then flags.important = call(CS.IsSpellImportant, spellID) end
    local isp = cfg.interruptSpell
    if isp and CS and CS.IsSpellInRange then flags.inRange = call(CS.IsSpellInRange, isp, unit) end
    local base = { base = channel and cols.channel or cols.base, important = cols.important, range = cols.range, shield = cols.shield }
    local r, g, b = NP.CastColour(base, flags)
    cb:SetStatusBarColor(r, g, b, 1)
    -- the shield marker: SetAlphaFromBoolean when the flag is secret
    if secret(notInt) then if st.shield.SetAlphaFromBoolean then pcall(st.shield.SetAlphaFromBoolean, st.shield, notInt, 1, 0) end; st.shield:Show()
    else st.shield:SetShown(notInt == true) end
    -- timing: a duration object into SetTimerDuration; else plain times; else nothing to draw
    local dur
    if channel then dur = call(_G.UnitChannelDuration, unit) else dur = call(_G.UnitCastingDuration, unit) end
    local E = _G.Enum and _G.Enum.StatusBarTimerDirection
    if dur and cb.SetTimerDuration and pcall(cb.SetTimerDuration, cb, dur, nil, channel and (E and E.RemainingTime) or (E and E.ElapsedTime)) then
        cb:SetScript("OnUpdate", nil)
    elseif plain(startMs) and plain(endMs) and type(startMs) == "number" and type(endMs) == "number" then
        cb:SetMinMaxValues(startMs, endMs)
        local GT = _G.GetTime
        local function tick() local now = GT and GT() * 1000 or startMs; cb:SetValue(channel and (endMs - (now - startMs)) or now) end
        tick(); cb:SetScript("OnUpdate", tick)
    else castEnd(st); return end
    cb:Show()
end
local function castInterrupted(st)
    local cb = st.castBar
    local c = NP.Cfg().castColours.interrupted
    cb:SetStatusBarColor(c[1], c[2], c[3], 1); st.castText:SetText("Interrupted")
    cb:SetScript("OnUpdate", nil); st.shield:Hide(); st.interrupted = true
    local token = (st.castToken or 0) + 1
    st.castToken = token
    local CT = _G.C_Timer
    if CT and CT.After then CT.After(0.5, function() if st.castToken == token then castEnd(st) end end) else castEnd(st) end
end

---------------------------------------------------------------- bind / unbind
local function usesOurs(cfg, kind, npc, unit)
    if not cfg.kinds[kind] then return false end
    if npc and cfg.forceBlizzard[npc] then return false end
    if is(call(_G.UnitNameplateShowsWidgetsOnly, unit)) then return false end
    local me = call(_G.UnitIsUnit, unit, "player")
    if plain(me) and me == true then return false end -- the personal resource display stays Blizzard's
    return true
end

local function release(st)
    local AF = ns.AuraFilter
    if st.auraSet and AF and AF.Release then pcall(AF.Release, st.auraSet) end
    st.auraSet = nil
end
local function acquire(st)
    local AF, cfg = ns.AuraFilter, NP.Cfg()
    if not (cfg.auras and AF and AF.HasContainers and AF.Acquire and AF.HasContainers()) then return end
    local kind = (st.kind == "friendNpc" or st.kind == "friendPlayer") and "friendly" or st.kind
    local ok, s = pcall(AF.Acquire, st.root, st.unit, kind, st.enemy)
    if ok and s then
        st.auraSet = s
        pcall(function()
            s.A:ClearAllPoints(); s.A:SetPoint("BOTTOM", st.name, "TOP", 0, 16)
            s.B:ClearAllPoints(); s.B:SetPoint("BOTTOMLEFT", st.body, "TOPLEFT", 0, 2)
            s.S:ClearAllPoints(); s.S:SetPoint("LEFT", st.body, "RIGHT", 40, 0)
        end)
    end
end

function NP.Refresh(plate)
    local st = NP.states[plate]
    if not (st and st.unit and st.ours) then return end
    if not exists(st.unit) then return end -- despawned before the refresh ran
    local guid = call(_G.UnitGUID, st.unit)
    st.guid, st.npc = plain(guid) and guid or nil, NP.NpcID(guid)
    paintInfo(st); paintHealth(st); paintColour(st); paintHighlights(st); paintRange(st); paintCast(st)
    if ns.FrameRules and ns.FrameRules.PaintPlate then pcall(ns.FrameRules.PaintPlate, st) end -- F372: frame rules on top
end
local function refreshAll() for _, p in pairs(NP.byUnit) do NP.Refresh(p) end end
function NP.RefreshAll() NP.Run(refreshAll) end

local function bind(plate, unit)
    if call(plate.IsForbidden, plate) == true then return end -- Blizzard's plate shows; we never touch it
    local cfg = NP.Cfg()
    local st = NP.states[plate] or build(plate)
    if st.unit then release(st) end
    st.unit, NP.byUnit[unit] = unit, plate
    local guid = call(_G.UnitGUID, unit)
    st.guid, st.npc = plain(guid) and guid or nil, NP.NpcID(guid)
    local kind, enemy, player = kindOf(unit)
    st.kind, st.enemy, st.player = kind, enemy, player
    st.ours = usesOurs(cfg, kind, st.npc, unit)
    if not st.ours then st.root:Hide(); unsuppress(plate); return end
    suppress(plate)
    st.root:Show()
    paintGeometry(st)
    call(_G.C_NamePlateManager and _G.C_NamePlateManager.SetNamePlateSimplified, unit, false)
    if call(plate.CanChangeHitTestPoints, plate) == true then call(plate.ClearAllHitTestPoints, plate); call(plate.SetAllHitTestPoints, plate, st.hit); st.hitSet = true end
    if not combat() then call(plate.SetStackingBoundsFrame, plate, st.stack); st.stackSet = true end -- in combat: set at regen
    acquire(st)
    NP.Refresh(plate)
end
local function unbind(unit)
    local plate = NP.byUnit[unit]
    if not plate then return end
    NP.byUnit[unit] = nil
    local st = NP.states[plate]
    if not st then return end
    release(st); castEnd(st)
    if ns.FrameRules and ns.FrameRules.Release then pcall(ns.FrameRules.Release, st) end
    st.unit, st.guid, st.npc, st.ours = nil, nil, nil, false
    st.root:Hide()
    unsuppress(plate)
end

---------------------------------------------------------------- shared ticker: range alpha + mouseover (at most TICK_MAX plates per tick)
function NP.Tick()
    local cfg = NP.Cfg()
    local ranged = cfg.alphaMode == "range" or cfg.alphaMode == "both"
    if not combat() and not ranged and not NP.mousePlate then return end
    if NP.mousePlate then
        local st = NP.states[NP.mousePlate]
        if st and not exists("mouseover") then st.mouseGlow:Hide(); NP.mousePlate = nil end
    end
    if not ranged then return end
    local list = {}
    for _, p in pairs(NP.byUnit) do list[#list + 1] = p end
    table.sort(list, function(a, b) return (NP.states[a].unit or "") < (NP.states[b].unit or "") end)
    local n = #list
    for i = 1, math.min(n, NP.TICK_MAX) do
        local p = list[(NP.rr + i - 1) % n + 1]
        local st = NP.states[p]
        if st and st.ours then paintRange(st) end
    end
    NP.rr = (NP.rr + NP.TICK_MAX) % math.max(n, 1)
end

---------------------------------------------------------------- CVars (out of combat only)
local function writeCVar(k, v)
    local f = _G.C_CVar and _G.C_CVar.SetCVar or _G.SetCVar
    pcall(f, k, v)
end
-- -> "set" | "queued"
function NP.SetCVar(name, value)
    if not NP.CVARS[name] then return false end
    value = tostring(value)
    NP.Cfg().cvars[name] = value
    if combat() then
        if not next(NP.queue) then say("Nameplate setting applies after combat.") end
        NP.queue[name] = value
        return "queued"
    end
    writeCVar(name, value)
    return "set"
end
local function flushCVars()
    for k, v in pairs(NP.queue) do writeCVar(k, v); NP.queue[k] = nil end
end
local function hookCVars()
    if NP.cvarHooked or type(_G.hooksecurefunc) ~= "function" then return end
    NP.cvarHooked = true
    local function saved(k, v) if type(k) == "string" and NP.CVARS[k] and NP.Cfg().cvars[k] ~= nil then NP.Cfg().cvars[k] = tostring(v) end end -- the player's own change
    pcall(_G.hooksecurefunc, "SetCVar", saved)
    if type(_G.C_CVar) == "table" and type(_G.C_CVar.SetCVar) == "function" then pcall(_G.hooksecurefunc, _G.C_CVar, "SetCVar", saved) end
end

---------------------------------------------------------------- on/off
local UNIT_EVENTS = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE", "UNIT_NAME_UPDATE", "UNIT_LEVEL",
    "UNIT_CLASSIFICATION_CHANGED", "UNIT_FACTION", "UNIT_QUEST_LOG_CHANGED", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" }
local PLATE_EVENTS = { "NAME_PLATE_CREATED", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "FORBIDDEN_NAME_PLATE_UNIT_ADDED", "PLAYER_TARGET_CHANGED",
    "PLAYER_FOCUS_CHANGED", "UPDATE_MOUSEOVER_UNIT", "RAID_TARGET_UPDATE", "QUEST_LOG_UPDATE", "PLAYER_REGEN_DISABLED" }
local function listen(on)
    local f = NP.eventFrame
    if not f then return end
    for _, list in ipairs({ UNIT_EVENTS, PLATE_EVENTS }) do
        for _, e in ipairs(list) do pcall(on and f.RegisterEvent or f.UnregisterEvent, f, e) end
    end
    local CT = _G.C_Timer
    if on and CT and CT.NewTicker and not NP.ticker then NP.ticker = CT.NewTicker(NP.TICK, function() NP.Run(NP.Tick) end)
    elseif not on and NP.ticker then pcall(NP.ticker.Cancel, NP.ticker); NP.ticker = nil end
end
function NP.Run(fn, ...)
    local G = ns.Governor
    if G and G.Run then return G.Run("Nameplates", fn, ...) end
    return fn(...)
end

function NP.Enable()
    if NP.active or NP.broken or NP.Conflict() or combat() then return false end
    NP.active = true
    listen(true)
    -- plates already up when we switch on: GetNamePlateForUnit for nameplate1..40
    local one = _G.C_NamePlate and _G.C_NamePlate.GetNamePlateForUnit
    for i = 1, 40 do
        local u = "nameplate" .. i
        local p = type(one) == "function" and call(one, u)
        if p and exists(u) then bind(p, u) end
    end
    return true
end
function NP.Disable(keepListening)
    for unit, p in pairs(NP.byUnit) do
        local st = NP.states[p]
        if st then release(st); castEnd(st); st.root:Hide() end
        unsuppress(p)
        NP.byUnit[unit] = nil
        if st then st.unit, st.ours = nil, false end
    end
    NP.active = false
    if not keepListening then listen(false) end
end
-- the breaker (or anything fatal): Blizzard's plates for the rest of the session
function NP.Restore() NP.broken = true; NP.Disable(); say("TorporSim nameplates paused after repeated errors: Blizzard's plates are back until you /reload.") end

-- -> false (another addon / broken) | "queued" | "applied"
function NP.SetOn(v)
    v = v and true or false
    if v and (NP.Conflict() or NP.broken) then return false end
    if combat() then NP.pendingOn = v; say("Nameplates switch applies after combat."); return "queued" end
    NP.pendingOn = nil
    acct().nameplates_on = v
    if v then NP.Enable() else NP.Disable() end
    if NP.Paint then pcall(NP.Paint) end
    return "applied"
end

---------------------------------------------------------------- events
local function unitEvent(e, unit)
    local plate = NP.byUnit[unit]
    local st = plate and NP.states[plate]
    if not (st and st.ours) then return end
    if e == "UNIT_HEALTH" or e == "UNIT_MAXHEALTH" then paintHealth(st)
    elseif e == "UNIT_THREAT_LIST_UPDATE" or e == "UNIT_THREAT_SITUATION_UPDATE" then paintColour(st)
    elseif e == "UNIT_NAME_UPDATE" or e == "UNIT_LEVEL" or e == "UNIT_CLASSIFICATION_CHANGED" or e == "UNIT_QUEST_LOG_CHANGED" then paintInfo(st); paintColour(st)
    elseif e == "UNIT_FACTION" then NP.Refresh(plate) -- mind control: a full refresh
    elseif e == "UNIT_SPELLCAST_INTERRUPTED" then if st.casting then castInterrupted(st) end
    elseif e == "UNIT_SPELLCAST_STOP" or e == "UNIT_SPELLCAST_CHANNEL_STOP" or e == "UNIT_SPELLCAST_FAILED" then if not st.interrupted then castEnd(st) end
    else paintCast(st) end
    if ns.FrameRules and ns.FrameRules.OnUnitEvent then pcall(ns.FrameRules.OnUnitEvent, e, st) end -- health_below rules
    if (e:find("^UNIT_SPELLCAST") or e == "UNIT_AURA") and ns.FrameRules and ns.FrameRules.HasRules() then pcall(ns.FrameRules.PaintPlate, st) end -- cast and aura triggers
end
local function plateEvent(e, a1)
    if e == "NAME_PLATE_CREATED" then
        if type(a1) == "table" and call(a1.IsForbidden, a1) ~= true and not NP.states[a1] then build(a1) end
    elseif e == "NAME_PLATE_UNIT_ADDED" then
        local p = _G.C_NamePlate and call(_G.C_NamePlate.GetNamePlateForUnit, a1)
        if p then bind(p, a1) end
    elseif e == "NAME_PLATE_UNIT_REMOVED" or e == "FORBIDDEN_NAME_PLATE_UNIT_ADDED" then unbind(a1)
    elseif e == "PLAYER_TARGET_CHANGED" or e == "PLAYER_FOCUS_CHANGED" then
        for _, p in pairs(NP.byUnit) do local st = NP.states[p]; if st and st.ours then paintHighlights(st); paintRange(st) end end
    elseif e == "UPDATE_MOUSEOVER_UNIT" then
        if NP.mousePlate and NP.states[NP.mousePlate] then NP.states[NP.mousePlate].mouseGlow:Hide() end
        NP.mousePlate = nil
        for _, p in pairs(NP.byUnit) do
            local st = NP.states[p]
            if st and st.ours and NP.SameUnit(st.unit, "mouseover") then st.mouseGlow:Show(); NP.mousePlate = p end
        end
    elseif e == "RAID_TARGET_UPDATE" then for _, p in pairs(NP.byUnit) do local st = NP.states[p]; if st and st.ours then paintInfo(st) end end
    elseif e == "QUEST_LOG_UPDATE" then NP.cache = {}; for _, p in pairs(NP.byUnit) do local st = NP.states[p]; if st and st.ours then paintInfo(st); paintColour(st) end end
    elseif e == "PLAYER_REGEN_DISABLED" then for _, p in pairs(NP.byUnit) do local st = NP.states[p]; if st and st.ours then paintColour(st) end end
    else unitEvent(e, a1) end
end
local function coreEvent(e, a1)
    if e == "ADDON_LOADED" and a1 == "TorporSim" then
        local a = acct()
        if a.nameplates_on == nil then a.nameplates_on = a.lastSeenVersion == nil; NP.fresh = not a.nameplates_on end -- new install: on
    elseif e == "PLAYER_LOGIN" then
        hookCVars()
        if not combat() then for k, v in pairs(NP.Cfg().cvars) do if NP.CVARS[k] then writeCVar(k, v) end end end
        if NP.On() then NP.Enable()
        elseif NP.fresh and not acct().nameplates_told then
            acct().nameplates_told = true
            say("4.20: TorporSim nameplates (they replace Blizzard's) - turn them on in Settings > Frames > Nameplates.")
        end
    elseif e == "PLAYER_REGEN_ENABLED" then
        flushCVars()
        if type(NP.pendingOn) == "boolean" then NP.SetOn(NP.pendingOn)
        elseif NP.On() and not NP.active then NP.Enable() end
        if NP.Paint then pcall(NP.Paint) end
    end
end
-- after combat: hand back what could not be released, and give plates bound in combat their stacking frame. Outside the breaker on
-- purpose: with the breaker open (Blizzard's plates restored) the release must still happen.
function NP.RegenSweep()
    for p in pairs(NP.releasePending) do local st = NP.states[p]; if st and not st.ours then pcall(NP.releaseNow, p) end end
    for _, p in pairs(NP.byUnit) do
        local st = NP.states[p]
        if st and st.ours and not st.stackSet then pcall(function() call(p.SetStackingBoundsFrame, p, st.stack); st.stackSet = true end) end
    end
end
function NP.OnEvent(e, a1, a2)
    if e == "PLAYER_REGEN_ENABLED" then pcall(NP.RegenSweep) end
    if e:sub(1, 5) == "UNIT_" and not NP.byUnit[a1] then return end -- every other unit's events: no work
    if e == "ADDON_LOADED" or e == "PLAYER_LOGIN" or e == "PLAYER_REGEN_ENABLED" then return NP.Run(coreEvent, e, a1, a2) end
    return NP.Run(plateEvent, e, a1, a2)
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1, a2) NP.OnEvent(e, a1, a2) end)
        NP.eventFrame = f
    end)
end
if ns.Governor and ns.Governor.OnStop then ns.Governor.OnStop("Nameplates", function() NP.Restore() end) end
function NP.Apply() if NP.active then NP.RefreshAll() end end -- a profile switch

---------------------------------------------------------------- Settings > Frames > Nameplates
local function check(parent, key, x, y, label, get, set, tip)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptNP_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    local t = cb.Text or _G["TorporSimOptNP_" .. key .. "Text"]
    if t then t:SetText(label) end
    cb.tooltipText = tip
    cb:SetChecked(get())
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    return cb
end
local function cycle(list, cur) for i, m in ipairs(list) do if m == cur then return list[i % #list + 1] end end return list[1] end
-- every bound plate again, in place (works in combat: no frame is made, protected hit-test calls are guarded)
function NP.Rebind()
    local list = {}
    for u, p in pairs(NP.byUnit) do list[#list + 1] = { p, u } end
    for _, e in ipairs(list) do bind(e[1], e[2]) end
end
function NP.SetKind(kind, on)
    if not NP.LABEL[kind] then return false end
    NP.Cfg().kinds[kind] = on and true or false
    if NP.active then NP.Run(NP.Rebind) end
    return true
end
function NP.SetAuras(on) NP.Cfg().auras = on and true or false; if NP.active then NP.Run(NP.Rebind) end; return true end
function NP.SetThreatColours(on) NP.Cfg().threatBar = on and true or false; NP.RefreshAll(); return true end
function NP.SetExecute(low, high)
    local c = NP.Cfg()
    if low ~= nil then c.execute = math.max(0, math.min(50, tonumber(low) or c.execute)) end
    if high ~= nil then c.executeHigh = math.max(0, math.min(100, tonumber(high) or c.executeHigh)) end
    if NP.active then for _, p in pairs(NP.byUnit) do local st = NP.states[p]; if st and st.ours then paintGeometry(st) end end; NP.RefreshAll() end
    return true
end
function NP.SetAlphaMode(m)
    for _, v in ipairs(NP.ALPHA_MODES) do if v == m then NP.Cfg().alphaMode = m; NP.RefreshAll(); return true end end
    return false
end
function NP.SetHealthText(m)
    for _, v in ipairs(NP.HEALTH_MODES) do if v == m then NP.Cfg().healthText = m; NP.RefreshAll(); return true end end
    return false
end

function NP.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Nameplates")
    local dy = y - 34
    local master = check(parent, "on", 16, dy, "TorporSim nameplates (replace Blizzard's)", function() return NP.On() end, function(v) NP.SetOn(v) end,
        "Blizzard's plates come back when off. Switches out of combat (queued in combat), no reload.")
    local note = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", 48, dy - 26)
    function NP.Paint()
        local other = NP.Conflict()
        master:SetChecked(NP.On())
        if master.SetEnabled then master:SetEnabled(not other and not NP.broken) end
        note:SetText(other and ("Another nameplate addon is active: " .. other) or NP.broken and "Paused after repeated errors: Blizzard's plates until a reload."
            or NP.pendingOn ~= nil and "The switch applies after combat." or "Blizzard's plates come back when this is off.")
    end
    NP.Paint()
    dy = dy - 48
    for i, k in ipairs(NP.KINDS) do
        local x, row = (i % 2 == 1) and 32 or 260, math.floor((i - 1) / 2)
        check(parent, k, x, dy - row * 26, NP.LABEL[k], function() return NP.Cfg().kinds[k] end, function(v) NP.SetKind(k, v) end,
            "Off: Blizzard's plate shows for these units.")
    end
    dy = dy - math.ceil(#NP.KINDS / 2) * 26 - 4
    check(parent, "threat", 32, dy, "Threat colours on the bar", function() return NP.Cfg().threatBar end, function(v) NP.SetThreatColours(v) end,
        "Tank: colours by who holds the mob. Others: colours when a mob is about to pull or has you.")
    check(parent, "auras", 260, dy, "Auras on plates", function() return NP.Cfg().auras end, function(v) NP.SetAuras(v) end,
        "Rows come from Settings > Auras.")
    dy = dy - 32
    local Tm = Th()
    if Tm and Tm.Button then
        local function label(a, b) return a .. ": " .. tostring(b) end
        local hb, eb, ab
        hb = Tm.Button(parent, label("Health text", NP.Cfg().healthText), 170, function() local n = cycle(NP.HEALTH_MODES, NP.Cfg().healthText); NP.SetHealthText(n); hb:SetText(label("Health text", n)) end)
        hb:SetPoint("TOPLEFT", 32, dy)
        eb = Tm.Button(parent, label("Execute at", NP.Cfg().execute == 0 and "off" or NP.Cfg().execute .. "%"), 150, function()
            local n = cycle({ 0, 10, 20, 25, 30 }, NP.Cfg().execute); NP.SetExecute(n); eb:SetText(label("Execute at", n == 0 and "off" or n .. "%")) end)
        eb:SetPoint("LEFT", hb, "RIGHT", 10, 0)
        ab = Tm.Button(parent, label("Dim", NP.Cfg().alphaMode), 130, function() local n = cycle(NP.ALPHA_MODES, NP.Cfg().alphaMode); NP.SetAlphaMode(n); ab:SetText(label("Dim", n)) end)
        ab:SetPoint("LEFT", eb, "RIGHT", 10, 0)
        ab.tip = "none, not my target, out of range, or both"
        dy = dy - 32
    end
    return y - dy
end

---------------------------------------------------------------- John tools (F300): settings only, never a click or a cast
local Tools = ns.Tools
if Tools and Tools.Register then
    local function hex(s)
        local r, g, b = tostring(s):gsub("^#", ""):match("^(%x%x)(%x%x)(%x%x)$")
        if not r then return nil end
        return { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }
    end
    Tools.Register("nameplates.status", { kind = "read", desc = "TorporSim nameplates: on, other addon, kinds, threat colours, execute, dim mode, NPC colour count",
        returns = "{ on, active, conflict, broken, kinds = { kind = on }, threat_colours, execute, execute_high, alpha_mode, health_text, npc_colours }",
        run = function()
            local c = NP.Cfg()
            local k, n = {}, 0
            for _, key in ipairs(NP.KINDS) do k[key] = c.kinds[key] end
            for _ in pairs(c.npcColours) do n = n + 1 end
            return { on = acct().nameplates_on == true, active = NP.active, conflict = NP.Conflict(), broken = NP.broken or false, kinds = k, threat_colours = c.threatBar,
                execute = c.execute, execute_high = c.executeHigh, alpha_mode = c.alphaMode, health_text = c.healthText, npc_colours = n }
        end })
    Tools.Register("nameplates.set_on", { kind = "action", desc = "Switch TorporSim nameplates on or off (Blizzard's come back when off; out of combat)",
        args = { on = { type = "boolean", req = true } }, run = function(a) local r = NP.SetOn(a.on); if r == false then error("not possible now (another nameplate addon, or paused)", 0) end; return r end })
    Tools.Register("nameplates.set_kind", { kind = "action", desc = "Use our plates for one kind of unit",
        args = { kind = { type = "enum", req = true, values = NP.KINDS }, on = { type = "boolean", req = true } }, run = function(a) return NP.SetKind(a.kind, a.on) end })
    Tools.Register("nameplates.set_threat_colours", { kind = "action", desc = "Threat colours on the plate bar",
        args = { on = { type = "boolean", req = true } }, run = function(a) return NP.SetThreatColours(a.on) end })
    Tools.Register("nameplates.set_execute", { kind = "action", desc = "Execute range marks: low threshold percent (0 off), optional high threshold",
        args = { low = { type = "number", min = 0, max = 50 }, high = { type = "number", min = 0, max = 100 } }, run = function(a) return NP.SetExecute(a.low, a.high) end })
    Tools.Register("nameplates.set_alpha_mode", { kind = "action", desc = "Dim plates: none, not my target, out of range, or both",
        args = { mode = { type = "enum", req = true, values = NP.ALPHA_MODES } }, run = function(a) return NP.SetAlphaMode(a.mode) end })
    Tools.Register("nameplates.set_npc_colour", { kind = "action", desc = "Bar colour (and optional new name) for one NPC id",
        args = { npc = { type = "id", req = true }, hex = { type = "string", req = true }, name = { type = "string" } },
        run = function(a) local c = hex(a.hex); if not c then error("hex must be RRGGBB", 0) end; return NP.SetNpcColour(a.npc, c, a.name) end })
    Tools.Register("nameplates.clear_npc_colour", { kind = "action", desc = "Remove the colour of one NPC id",
        args = { npc = { type = "id", req = true } }, run = function(a) return NP.ClearNpcColour(a.npc) end })
end

return NP
