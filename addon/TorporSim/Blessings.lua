-- TorporSim: paladin blessing planner and bless buttons (F195, clean-room from naowh-blessings.md; behaviour only, nothing copied).
-- Forever has three blessings: Might, Wisdom, Kings (Light, Salvation and Sanctuary were removed). A plan says which family each class
-- gets from me (per-player exceptions on top); a bar of class buttons (secure, under the tracking row) casts it on the member who needs
-- it most. Aura reads only while C_Secrets.ShouldAurasBeSecret() is false; in combat and in battlegrounds the state comes from our own
-- memory of casts, claimed by the click because UNIT_SPELLCAST_* payloads are secret there. The plan is shared with the group's
-- paladins on the RaidHelp lane (kind B), never in combat. The plan grid is a card on the Raid page (RaidView.lua).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local B = {}
ns.Blessings = B

local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, 5) end end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function aurasSecret() local C = _G.C_Secrets; return C and pc(C.ShouldAurasBeSecret) and true or false end
local function now() return tonumber((pc(_G.GetTime))) or 0 end
local function RH() return ns.RaidHelp end

B.FAMILIES = { "might", "wisdom", "kings" }
B.NAMES = { might = "Might", wisdom = "Wisdom", kings = "Kings" }
-- every aura id per family (wago SpellName 1.60.1.71309); cast ranks low -> high (single, Greater)
B.IDS = { might = { 19740, 19834, 19835, 19836, 19837, 19838, 25291, 25782, 25916 }, wisdom = { 19742, 19850, 19852, 19853, 19854, 25290, 25894, 25918 },
    kings = { 20217, 25898, 1213408 } }
B.SINGLE = { might = { 19740, 19834, 19835, 19836, 19837, 19838, 25291 }, wisdom = { 19742, 19850, 19852, 19853, 19854, 25290 }, kings = { 20217 } }
B.GREATER = { might = { 25782, 25916 }, wisdom = { 25894, 25918 }, kings = { 25898 } }
B.SYMBOL = 21177 -- Symbol of Kings (Classic id: verify on Forever)
B.AURAS = { "devotion", "retribution", "concentration", "shadow", "frost", "fire" }
B.CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
B.DUE_SECS, B.CLAIM_WINDOW, B.MEMORY_SECS = 300, 0.4, 3600
local FAM_OF = {}
for fam, l in pairs(B.IDS) do for _, id in ipairs(l) do FAM_OF[id] = fam end end
local VALID = { might = true, wisdom = true, kings = true }

function B.Cfg()
    local c = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}
    _G.TorporSimCharDB = c
    if type(c.bless) ~= "table" then c.bless = {} end
    local d = c.bless
    for _, k in ipairs({ "plan", "players", "rules", "bar" }) do if type(d[k]) ~= "table" then d[k] = {} end end
    for k, v in pairs(d.plan) do if not VALID[v] then d.plan[k] = nil end end -- old Light/Salvation/Sanctuary plans: cleaned once
    for k, v in pairs(d.players) do if not VALID[v] then d.players[k] = nil end end
    return d
end
function B.IsPaladin() local _, c = pc(_G.UnitClass, "player"); return c == "PALADIN" end

---------------------------------------------------------------- roster
-- members: { unit, guid, name, class, dead, offline, far, dupe }; secret identities are skipped
function B.Members()
    local units = RH() and RH().GroupUnits() or {}
    if not pc(_G.IsInRaid) then table.insert(units, 1, "player") end
    local out, seen = {}, {}
    for _, u in ipairs(units) do
        local guid, name = pc(_G.UnitGUID, u), pc(_G.UnitName, u)
        local _, cls = pc(_G.UnitClass, u)
        if guid and name and cls and not secret(guid) and not secret(name) and not secret(cls) then
            local m = { unit = u, guid = guid, name = name, class = cls, dead = pc(_G.UnitIsDeadOrGhost, u) and true or false,
                offline = not pc(_G.UnitIsConnected, u) }
            local C = _G.C_Spell
            local r = C and pc(C.IsSpellInRange, B.SINGLE.kings[1], u)
            m.far = (r == false) -- nil or secret: no answer, left to the cast
            local k = name:lower()
            if seen[k] then seen[k].dupe = true; m.dupe = true else seen[k] = m end
            out[#out + 1] = m
        end
    end
    return out
end

function B.Assigned(m)
    local c = B.Cfg()
    local p = c.players[m.guid]
    if p then return p, true end
    local tf = c.rules.tankFamily
    if VALID[tf] and pc(_G.UnitGroupRolesAssigned, m.unit) == "TANK" and (m.class == "WARRIOR" or m.class == "DRUID" or m.class == "PALADIN") then return tf, false end
    return c.plan[m.class], false
end

---------------------------------------------------------------- state: scan (readable), memory (ours)
local scan, memory = {}, {} -- guid -> { family -> expiresAt }
local lastScan, lastScanFrame, lastCast = -math.huge, nil, -math.huge
local function pvp() local _, k = pc(_G.IsInInstance); return k == "pvp" or k == "arena" end
function B.Scan()
    lastScan = now()
    if aurasSecret() or pvp() then return false end
    local UA = _G.C_UnitAuras
    if not (UA and UA.GetAuraDataByIndex) then return false end
    local fresh = {}
    for _, m in ipairs(B.Members()) do
        local got = {}
        for i = 1, 40 do
            local ok, a = pcall(UA.GetAuraDataByIndex, m.unit, i, "HELPFUL")
            if not ok or type(a) ~= "table" then break end
            local id, exp = a.spellId, a.expirationTime
            if not secret(id) and FAM_OF[id] and not secret(exp) then
                local fam = FAM_OF[id]
                got[fam] = (tonumber(exp) and exp > 0) and exp or now() + B.MEMORY_SECS
                memory[m.guid] = memory[m.guid] or {}
                memory[m.guid][fam] = got[fam]
            end
        end
        fresh[m.guid] = got
    end
    scan = fresh
    return true
end
-- -> { state = present | missing | unknown, left, family }
function B.State(m)
    local fam = B.Assigned(m)
    if not fam then return { state = "none" } end
    local t = now()
    local readable = not aurasSecret() and not pvp()
    if readable and scan[m.guid] then
        local e = scan[m.guid][fam]
        if e and e > t then return { state = "present", left = e - t, family = fam } end
        return { state = "missing", family = fam }
    end
    local e = memory[m.guid] and memory[m.guid][fam]
    if pvp() then
        if e and e > t then return { state = "present", left = e - t, family = fam } end
        return { state = "missing", family = fam }
    end
    if e then
        if e > t then return { state = "present", left = e - t, family = fam } end
        return { state = "missing", family = fam } -- the remembered expiry passed
    end
    return { state = "unknown", family = fam }
end
local function due(s) return s.state == "missing" or (s.state == "present" and s.left < B.DUE_SECS) end

---------------------------------------------------------------- queue, colour, cast
local function eligible(m) return not (m.dead or m.offline or m.far or m.dupe) end
function B.Queue(class)
    local c = B.Cfg()
    local out = {}
    for _, m in ipairs(B.Members()) do
        if m.class == class and eligible(m) and B.Assigned(m) then
            local s = B.State(m)
            if not (c.rules.respectTime and not due(s)) then
                m.s = s
                m.rank = s.state == "missing" and 0 or (s.state == "present" and s.left < B.DUE_SECS) and 1 or s.state == "present" and 2 or 3
                out[#out + 1] = m
            end
        end
    end
    table.sort(out, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return (a.s.left or math.huge) < (b.s.left or math.huge)
    end)
    return out
end
function B.Due(class)
    local n = 0
    for _, m in ipairs(B.Queue(class)) do if due(m.s) then n = n + 1 end end
    return n
end
-- red: someone in range is missing it; yellow: only running out; blue: only personal choices due; plain: nobody due
function B.Colour(class)
    local red, yellow, blue = false, false, false
    for _, m in ipairs(B.Queue(class)) do
        local _, personal = B.Assigned(m)
        if due(m.s) then
            if personal then blue = true elseif m.s.state == "missing" then red = true else yellow = true end
        end
    end
    return red and "red" or yellow and "yellow" or blue and "blue" or "plain"
end
local function known(id) local Bk = _G.C_SpellBook; return Bk and pc(Bk.IsSpellKnown, id) and true or false end
local function highest(list) for i = #list, 1, -1 do if known(list[i]) then return list[i] end end end
function B.Symbols() local C = _G.C_Item; return tonumber((C and pc(C.GetItemCount, B.SYMBOL))) or 0 end
-- what the class button casts now -> { unit, guid, family, greater, spell, single } | nil
function B.CastFor(class)
    local q = B.Queue(class)
    local first = q[1]
    if not first then return nil end
    local c = B.Cfg()
    local fam, personal = B.Assigned(first)
    local greater = not personal and fam == c.plan[class] and (B.Symbols() > 0 or c.rules.reagentTalent) and highest(B.GREATER[fam]) ~= nil
    if greater then
        for _, m in ipairs(B.Members()) do
            if m.class == class and not m.dead and not m.offline then
                local f, p = B.Assigned(m)
                if p or f ~= fam then greater = false end
                if c.rules.waitForAll and m.far then greater = false end
            end
        end
    end
    local single = highest(B.SINGLE[fam])
    return { unit = first.unit, guid = first.guid, family = fam, greater = greater and true or false, spell = greater and highest(B.GREATER[fam]) or single, single = single }
end

---------------------------------------------------------------- clicks and the cast claim (payloads are secret in combat)
local claim, lastClick
function B.OnClick(class, shift)
    local t = now()
    if lastClick and lastClick.class == class and t - lastClick.t < B.CLAIM_WINDOW then return false end -- press + release: one claim
    lastClick = { class = class, t = t }
    local c = B.CastFor(class)
    if not c then return false end
    local guids = { c.guid }
    if c.greater and not shift then
        guids = {}
        for _, m in ipairs(B.Members()) do if m.class == class then guids[#guids + 1] = m.guid end end
    end
    claim = { family = c.family, guids = guids, t = t, sent = false }
    return true
end
function B.OnSpellcast(e)
    local t = now()
    if not claim then return end
    if e == "UNIT_SPELLCAST_SENT" then
        if claim.sent or t - claim.t > B.CLAIM_WINDOW then claim = nil; return end -- another cast came first, or too late
        claim.sent = true
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" and claim.sent then
        for _, g in ipairs(claim.guids) do memory[g] = memory[g] or {}; memory[g][claim.family] = t + B.MEMORY_SECS end
        claim, lastCast = nil, t
        B.Paint()
    end
end

---------------------------------------------------------------- the bar (secure class buttons; attributes out of combat only)
B.buttons = {}
local COLOURS = { red = { 1, 0.2, 0.15 }, yellow = { 1, 0.82, 0 }, blue = { 0.3, 0.6, 1 }, plain = { 0.35, 0.35, 0.4 } }
local function bar()
    if B.bar then return B.bar end
    local f = _G.CreateFrame("Frame", "TorporSimBlessBar", _G.UIParent)
    local tr = ns.ClassHelp and ns.ClassHelp.Track and ns.ClassHelp.Track.row
    if tr then f:SetPoint("TOPRIGHT", tr, "BOTTOMRIGHT", 0, -4) elseif _G.Minimap then f:SetPoint("TOPRIGHT", _G.Minimap, "BOTTOMRIGHT", 0, -48)
    else f:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -20, -240) end
    f:SetSize(1, 30)
    B.bar = f
    return f
end
local function button(class)
    local b = B.buttons[class]
    if b then return b end
    b = _G.CreateFrame("Button", "TorporSimBless" .. class, bar(), "SecureActionButtonTemplate")
    b:SetSize(28, 28)
    b:RegisterForClicks("AnyDown", "AnyUp")
    b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.edge = b:CreateTexture(nil, "BACKGROUND"); b.edge:SetAllPoints()
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); b.count:SetPoint("BOTTOMRIGHT", -1, 1)
    b:HookScript("OnClick", function(_, btn, down)
        local mods = _G.IsShiftKeyDown and pc(_G.IsShiftKeyDown)
        if not down then return end
        pcall(B.OnClick, class, mods and true or false)
    end)
    B.buttons[class] = b
    return b
end
-- repaint: colour, count and (out of combat, auras readable) the secure attributes of each class button
function B.Paint()
    local c = B.Cfg()
    local lock = inCombat() -- the bar parents secure buttons, so it is protected too: no Show/Hide/new buttons in combat
    if not c.on or not B.IsPaladin() then if B.bar and not lock then B.bar:Hide() end; return end
    local attrs = not lock and not aurasSecret()
    local present = {}
    for _, m in ipairs(B.Members()) do if c.plan[m.class] or c.players[m.guid] then present[m.class] = true end end
    local x = 0
    for _, class in ipairs(B.CLASSES) do
        if present[class] and (B.buttons[class] or not lock) then
            local b = button(class)
            local col = COLOURS[B.Colour(class)]
            b.edge:SetColorTexture(col[1], col[2], col[3], 1)
            local n = B.Due(class)
            b.count:SetText(n > 0 and tostring(n) or "")
            local fam = c.plan[class]
            local sp = _G.C_Spell
            b.icon:SetTexture(fam and sp and pc(sp.GetSpellTexture, B.SINGLE[fam][1]) or 134400)
            if attrs then
                local cast = B.CastFor(class)
                b:SetAttribute("type1", cast and "spell" or nil)
                b:SetAttribute("unit1", cast and cast.unit or nil); b:SetAttribute("spell1", cast and cast.spell or nil)
                b:SetAttribute("shift-type1", cast and "spell" or nil)
                b:SetAttribute("shift-unit1", cast and cast.unit or nil); b:SetAttribute("shift-spell1", cast and cast.single or nil)
                b:ClearAllPoints(); b:SetPoint("TOPRIGHT", bar(), "TOPRIGHT", -x, 0); b:Show()
            end
            x = x + 30
        elseif attrs and B.buttons[class] then B.buttons[class]:Hide() end
    end
    if attrs then bar():SetSize(math.max(1, x), 30) end
    if not lock then bar():Show() end
end
-- in combat: every 3 s, repaint from memory only (no aura reads, no attributes)
function B.Tick() B.Paint() end

---------------------------------------------------------------- plan sharing (RaidHelp lane, kind B)
-- body: targetGUID ";" 9 class codes (M W K -) aura digit (0 none) free flag (F or -)
local CODE = { might = "M", wisdom = "W", kings = "K" }
local DECODE = { M = "might", W = "wisdom", K = "kings" }
function B.Encode(plan, aura, target, free)
    local s = {}
    for i, cl in ipairs(B.CLASSES) do s[i] = CODE[plan[cl]] or "-" end
    local ai = 0
    for i, a in ipairs(B.AURAS) do if a == aura then ai = i end end
    return tostring(target) .. ";" .. table.concat(s) .. ai .. (free and "F" or "-")
end
function B.Decode(body)
    local target, codes, ai, free = tostring(body):match("^([^;]+);([MWK%-]+)(%d)([F%-])$")
    if not target or #codes ~= #B.CLASSES then return nil end
    local plan = {}
    for i, cl in ipairs(B.CLASSES) do plan[cl] = DECODE[codes:sub(i, i)] end
    return { target = target, plan = plan, aura = B.AURAS[tonumber(ai)], free = free == "F" }
end
local plans = {} -- guid -> { plan, aura, free, name } of the group's other paladins
function B.Plans() return plans end
function B.OnPlan(sender, body)
    local R = RH()
    local u = R and R.UnitOf(sender)
    if not u then return end
    local _, cls = pc(_G.UnitClass, u)
    if cls ~= "PALADIN" then return end -- data from group paladins only
    local p = B.Decode(body)
    if not p then return end
    local sg, me = pc(_G.UnitGUID, u), pc(_G.UnitGUID, "player")
    if p.target == sg then plans[sg] = { plan = p.plan, aura = p.aura, free = p.free, name = sender }; return end
    if p.target == me then
        local c = B.Cfg()
        if R.Lead(u) or c.free then c.plan, c.aura = p.plan, p.aura; B.Paint() end
    end
end
local pendingShare = false
function B.Share()
    if inCombat() then pendingShare = true; return false end
    pendingShare = false
    local c = B.Cfg()
    local R = RH()
    if R then R.Lane.Send("B", B.Encode(c.plan, c.aura, pc(_G.UnitGUID, "player"), c.free)) end
    return true
end
function B.SetPlan(class, fam)
    local c = B.Cfg()
    c.plan[class] = VALID[fam] and fam or nil
    B.Share(); B.Paint()
end

-- auto-assign: paladins knowing the fewest blessings pick first; each class's wish list goes in order to the first free paladin
B.WISH = { MAGE = { "wisdom", "kings", "might" }, WARLOCK = { "wisdom", "kings", "might" }, PRIEST = { "wisdom", "kings", "might" },
    WARRIOR = { "might", "kings", "wisdom" }, ROGUE = { "might", "kings", "wisdom" }, HUNTER = { "might", "kings", "wisdom" },
    DRUID = { "kings", "wisdom", "might" }, PALADIN = { "kings", "wisdom", "might" }, SHAMAN = { "kings", "wisdom", "might" } }
-- knows: guid -> { family = true } -> guid -> { class = family, aura = key }
function B.AutoAssign(knows)
    local pals = {}
    for g, k in pairs(knows) do local n = 0; for _ in pairs(k) do n = n + 1 end; pals[#pals + 1] = { g = g, n = n } end
    table.sort(pals, function(a, b) if a.n ~= b.n then return a.n < b.n end return a.g < b.g end)
    local out = {}
    for i, p in ipairs(pals) do out[p.g] = { aura = B.AURAS[i] } end
    for _, cl in ipairs(B.CLASSES) do
        local used = {}
        for _, fam in ipairs(B.WISH[cl]) do
            for _, p in ipairs(pals) do
                if not used[p.g] and knows[p.g][fam] then out[p.g][cl] = fam; used[p.g] = true; break end
            end
        end
    end
    return out
end

---------------------------------------------------------------- events
function B.OnEvent(e, unit)
    if e == "UNIT_AURA" then
        local t = now()
        if t - lastScan >= 1 or (t - lastCast < 1 and t ~= lastScanFrame) then lastScanFrame = t; B.Scan(); B.Paint() end
    elseif e == "UNIT_HEALTH" then
        -- the group only (UNIT_HEALTH fires for every nameplate): the cheap token check before IsInInstance
        local grp = type(unit) == "string" and (unit == "player" or unit:find("^party%d") or unit:find("^raid%d"))
        if grp and pvp() and pc(_G.UnitIsDeadOrGhost, unit) then local g = pc(_G.UnitGUID, unit); if g then memory[g] = nil end end
    elseif e == "PLAYER_REGEN_ENABLED" or e == "ADDON_RESTRICTION_STATE_CHANGED" then
        if pendingShare then B.Share() end
        B.Scan(); B.Paint()
    elseif e == "GROUP_ROSTER_UPDATE" or e == "PLAYER_ENTERING_WORLD" then
        B.Scan(); B.Paint()
    elseif e == "UNIT_SPELLCAST_SENT" or e == "UNIT_SPELLCAST_SUCCEEDED" then B.OnSpellcast(e)
    end
end
local ticker
function B.Apply()
    local on = B.Cfg().on and B.IsPaladin()
    if not on and not B.events then return end
    local f = B.events or _G.CreateFrame("Frame")
    B.events = f
    f:SetScript("OnEvent", function(_, e, u) pcall(B.OnEvent, e, u) end)
    for _, e in ipairs({ "UNIT_AURA", "PLAYER_REGEN_ENABLED", "ADDON_RESTRICTION_STATE_CHANGED", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "UNIT_HEALTH" }) do
        if on then f:RegisterEvent(e) else f:UnregisterEvent(e) end
    end
    if on and f.RegisterUnitEvent then
        pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_SENT", "player"); pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_SUCCEEDED", "player")
    elseif not on then f:UnregisterEvent("UNIT_SPELLCAST_SENT"); f:UnregisterEvent("UNIT_SPELLCAST_SUCCEEDED") end
    local T = _G.C_Timer
    if on and not ticker and T and T.NewTicker then ticker = T.NewTicker(3, function() pcall(B.Tick) end) end
    if not on and ticker then ticker:Cancel(); ticker = nil end
    if on then B.Scan(); B.Paint() elseif B.bar and not inCombat() then B.bar:Hide() end
end

if RH() then RH().Lane.handlers.B = function(sender, body) B.OnPlan(sender, body) end end
if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        f:SetScript("OnEvent", function() pcall(B.Apply) end)
    end
end

return B
