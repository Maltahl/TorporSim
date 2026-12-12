-- TorporSim: raid helpers that need no window of their own (4.20, clean-room from naowh-raid-debuffs.md and naowh-raid-cooldowns.md):
--   Debuffs (F194): a thin icon row under the target frame; the client's own aura container draws each debuff family live (in combat
--     too), our "missing" icon shows through when a family is not up. Addon code never reads target auras.
--   Lane: the group addon channel (PARTY/RAID), gated on C_ChatInfo.InChatMessagingLockdown, held and flushed at fight end.
--   Kick (F210) and Req (F211) live further down.
-- Spell ids: every id per spell name in the Forever client (wago.tools SpellName, build 1.60.1.71309), as game facts.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local RH = {}
ns.RaidHelp = RH

local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, 5) end end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function aurasSecret() local C = _G.C_Secrets; return C and pc(C.ShouldAurasBeSecret) and true or false end
local function now() return tonumber((pc(_G.GetTime))) or 0 end
local function char()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    return _G.TorporSimCharDB
end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
RH.say = say

---------------------------------------------------------------- Debuffs (F194)
local RD = {}
RH.Debuffs = RD
-- order = the row, left to right. pick: the Settings choice that turns the family on (armor = Sunder + Expose, demo = Shout + Roar)
RD.FAMILIES = {
    { key = "armorSunder", pick = "armor", name = "Sunder Armor", ids = { 7386, 7405, 8380, 11596, 11597, 11971, 13444, 15502, 15572, 16145, 21081, 24317, 25051, 27991, 365663, 1283390 } },
    { key = "armorExpose", pick = "armor", name = "Expose Armor", ids = { 8647, 8648, 8649, 8650, 8651, 8652, 11197, 11198 } },
    { key = "faerie", pick = "faerie", name = "Faerie Fire", ids = { 770, 778, 784, 1070, 6950, 9749, 9907, 13424, 13752, 16498, 20656, 21670, 1286041, 1288561, 1289452 } },
    { key = "curseElements", pick = "curseElements", name = "Curse of the Elements", ids = { 11723, 11724, 402792, 440892, 1311676, 1311677, 1311680 } },
    { key = "curseShadow", pick = "curseShadow", name = "Curse of Shadow", ids = { 402791 } },
    { key = "curseReck", pick = "curseReck", name = "Curse of Recklessness", ids = { 704, 7658, 7659, 11717, 16231, 1225841 } },
    { key = "demoShout", pick = "demo", name = "Demoralizing Shout", ids = { 1160, 6190, 11554, 11555, 11556, 13730, 16244, 19778, 23511, 27579 } },
    { key = "demoRoar", pick = "demo", name = "Demoralizing Roar", ids = { 99, 1735, 9490, 9747, 9898, 10968, 15727, 15971, 20753, 27551, 1310515, 1331092 } },
    { key = "thunder", pick = "thunder", name = "Thunder Clap", ids = { 6343, 8198, 8204, 8205, 11580, 11581, 11582, 13532, 413589, 461810, 461826, 461827, 461828, 461829, 461830 } },
    { key = "shadowVuln", pick = "shadowVuln", name = "Shadow Vulnerability", ids = { 17794 } },
    { key = "weaving", pick = "weaving", name = "Shadow Weaving", ids = { 15257, 15258 } },
    { key = "chill", pick = "chill", name = "Winter's Chill", ids = { 11180, 12579 } },
    { key = "fireVuln", pick = "fireVuln", name = "Fire Vulnerability", ids = { 22959 } },
    { key = "hunterMark", pick = "hunterMark", name = "Hunter's Mark", ids = { 1130, 14323, 14324, 14325, 1213268 } },
    { key = "judgeWisdom", pick = "judgeWisdom", name = "Judgement of Wisdom", ids = { 20186, 20268, 20352, 20353, 20354, 20355, 25757, 25758 } },
    { key = "judgeLight", pick = "judgeLight", name = "Judgement of Light", ids = { 20185, 20267, 20341, 20342, 20343, 20344, 20345, 20346, 25752, 25753, 28775 } },
    { key = "judgeCrusader", pick = "judgeCrusader", name = "Judgement of the Crusader", ids = { 20188, 20300, 20301, 20302, 20303, 21183, 25942, 25943, 456496 } },
}
RD.PICKS = { -- Settings order; default on = our design (armor, Faerie Fire, the three curses, demo, Thunder Clap)
    { "armor", "Armor (Sunder / Expose)", true }, { "faerie", "Faerie Fire", true }, { "curseElements", "Curse of the Elements", true },
    { "curseShadow", "Curse of Shadow", true }, { "curseReck", "Curse of Recklessness", true }, { "demo", "Demoralizing Shout / Roar", true },
    { "thunder", "Thunder Clap", true }, { "shadowVuln", "Shadow Vulnerability", false }, { "weaving", "Shadow Weaving", false },
    { "chill", "Winter's Chill", false }, { "fireVuln", "Fire Vulnerability", false }, { "hunterMark", "Hunter's Mark", false },
    { "judgeWisdom", "Judgement of Wisdom", false }, { "judgeLight", "Judgement of Light", false }, { "judgeCrusader", "Judgement of the Crusader", false },
}
RD.SHOWS = { raid = "in raids", group = "in groups", always = "always" }
local DEF = {}
for _, p in ipairs(RD.PICKS) do DEF[p[1]] = p[3] end

function RD.Cfg()
    local c = char()
    if type(c.raid_debuffs) ~= "table" then c.raid_debuffs = {} end
    local d = c.raid_debuffs
    if type(d.families) ~= "table" then d.families = {} end
    if not RD.SHOWS[d.show] then d.show = "raid" end
    d.size = tonumber(d.size) or 28
    return d
end
local function picked(cfg, fam) local v = cfg.families[fam.key] if v == nil then v = cfg.families[fam.pick] end if v == nil then v = DEF[fam.pick] end return v and true or false end
RD.Picked = function(fam) return picked(RD.Cfg(), fam) end

RD.icons, RD.containers = {}, {}
local built, unavailable, pending = false, false, false
function RD.Unavailable() return unavailable end
local EVENTS = { "PLAYER_TARGET_CHANGED", "UNIT_FACTION", "UNIT_FLAGS", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA",
    "PLAYER_REGEN_ENABLED", "ADDON_RESTRICTION_STATE_CHANGED", "ENCOUNTER_START", "ENCOUNTER_END" }

local function ensureFrame()
    if RD.frame then return RD.frame end
    local f = _G.CreateFrame("Frame", "TorporSimRaidDebuffs", _G.UIParent)
    local tf = _G.TargetFrame
    if tf then f:SetPoint("TOPLEFT", tf, "BOTTOMLEFT", 6, 4) else f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -160) end
    f:SetSize(1, 28)
    f:EnableMouse(false) -- click-through: a faded row never eats a click
    f:SetScript("OnEvent", function(_, e, a) pcall(RD.OnEvent, e, a) end)
    RD.frame = f
    return f
end

local function style(fam, cfg)
    local ic = RD.icons[fam.key]
    if not ic then return end
    local flip = cfg.flipMissing
    ic.tex:SetDesaturated(not flip); ic.tex:SetAlpha(flip and 1 or 0.35)
    ic.edge:SetShown(flip and true or false)
end
-- one container per family, sitting on our missing icon: the client fills it when one of the ids is on the target
local function build(cfg)
    local CA = _G.C_AddOns
    if CA and CA.LoadAddOn then pcall(CA.LoadAddOn, "Blizzard_AuraContainer") end
    for _, fam in ipairs(RD.FAMILIES) do
        local ic = { frame = _G.CreateFrame("Frame", nil, RD.frame) }
        ic.frame:EnableMouse(false)
        ic.tex = ic.frame:CreateTexture(nil, "ARTWORK"); ic.tex:SetAllPoints()
        local sp = _G.C_Spell
        ic.tex:SetTexture(sp and pc(sp.GetSpellTexture, fam.ids[1]) or 134400)
        ic.edge = ic.frame:CreateTexture(nil, "BACKGROUND"); ic.edge:SetPoint("TOPLEFT", -2, 2); ic.edge:SetPoint("BOTTOMRIGHT", 2, -2)
        ic.edge:SetColorTexture(1, 0.15, 0.1, 1) -- a 2 px red edge around the icon (the icon sits above it)
        RD.icons[fam.key] = ic
        local ok, c = pcall(_G.CreateFrame, "AuraContainer", nil, ic.frame, "CustomAuraContainerTemplate")
        if not ok or not c then return false, c end
        local ok2, e = pcall(function()
            c:SetAllPoints(ic.frame); c:EnableMouse(false)
            c:AddAuraSlot(fam.key, "HARMFUL", { candidateFilters = { includeSpellIDs = fam.ids }, init = function(btn) RD.InitSlot(btn) end })
            c:SetUnit("target")
            if c.SetEnabled then c:SetEnabled(true) end
        end)
        if not ok2 then return false, e end
        RD.containers[fam.key] = c
    end
    return true
end
-- slot buttons are styled only here (after init the client denies access while auras are secret)
function RD.InitSlot(btn)
    if not btn then return end
    pcall(function()
        if btn.EnableMouse then btn:EnableMouse(false) end
        local flip = RD.Cfg().flipMissing
        if flip then
            if not btn.ground then btn.ground = btn:CreateTexture(nil, "BACKGROUND"); btn.ground:SetAllPoints(); btn.ground:SetColorTexture(0, 0, 0, 1) end
            btn.ground:Show()
            if btn.Icon then btn.Icon:SetAlpha(0.4) end
        else
            if btn.ground then btn.ground:Hide() end
            if btn.Icon then btn.Icon:SetAlpha(1) end
        end
    end)
end
local function layout(cfg)
    local x, size = 0, cfg.size
    for _, fam in ipairs(RD.FAMILIES) do
        local ic, c, on = RD.icons[fam.key], RD.containers[fam.key], picked(cfg, fam)
        if ic then
            ic.frame:ClearAllPoints(); ic.frame:SetSize(size, size)
            if on then ic.frame:SetPoint("TOPLEFT", RD.frame, "TOPLEFT", x, 0); x = x + size + 2 end
            ic.frame:SetShown(on); style(fam, cfg)
        end
        if c then if c.SetEnabled then pcall(c.SetEnabled, c, on) end; if on then c:Show() else c:Hide() end end
    end
    RD.width = math.max(1, x)
    RD.frame:SetSize(RD.width, size)
end
function RD.Width() return RD.width or 0 end

-- show rule by instance type, never IsInRaid (battlegrounds put players into raid groups)
local function showRule(show)
    if show == "always" then return true end
    local _, kind = pc(_G.IsInInstance)
    if show == "raid" then return kind == "raid" end
    if kind == "raid" or kind == "party" then return true end
    return pc(_G.IsInGroup) and kind ~= "pvp" and kind ~= "arena" and true or false
end
function RD.Fade()
    local f = RD.frame
    if not f then return end
    local cfg = RD.Cfg()
    if not cfg.on or not pc(_G.UnitExists, "target") then f:SetAlpha(0); return end
    local hostile = pc(_G.UnitCanAttack, "player", "target")
    if secret(hostile) then return end -- a secret answer keeps the row as it is
    f:SetAlpha((hostile and showRule(cfg.show)) and 1 or 0) -- alpha is safe in combat
end

-- turn on/off and (re)build or restyle; build/layout wait for the end of combat and for readable auras
function RD.Apply()
    local cfg = RD.Cfg()
    if not cfg.on then
        if RD.frame then RD.frame:Hide(); for _, e in ipairs(EVENTS) do pcall(RD.frame.UnregisterEvent, RD.frame, e) end end
        return
    end
    local f = ensureFrame()
    for _, e in ipairs(EVENTS) do pcall(f.RegisterEvent, f, e) end
    f:Show()
    if unavailable then return end
    if inCombat() or aurasSecret() then pending = true; return end
    pending = false
    if not built then
        local ok, err = build(cfg)
        if not ok then
            unavailable = true
            if ns.Diagnostics and ns.Diagnostics.Record then pcall(ns.Diagnostics.Record, "TorporSim raid debuffs: aura container not available on this client: " .. tostring(err):sub(1, 120), nil, { module = "RaidDebuffs" }) end
            f:Hide()
            return
        end
        built = true
    end
    layout(cfg)
    RD.Fade()
    RD.Prime()
end

---------------------------------------------------------------- uptime through the presence sensor (F295 R3), once per second
RD.last = nil
local samples, ticker
-- sensors on boss1 are made out of combat, before the pull (Secrets.lua pools them)
function RD.Prime()
    local S = ns.Secrets
    local _, kind = pc(_G.IsInInstance)
    if not (S and S.HasAura) or kind ~= "raid" or inCombat() then return end
    for _, fam in ipairs(RD.FAMILIES) do if RD.Picked(fam) then pcall(S.HasAura, "boss1", fam.key, fam.ids, true) end end
end
function RD.Sample()
    if not samples then return end
    local S = ns.Secrets
    for _, fam in ipairs(RD.FAMILIES) do
        if RD.Picked(fam) then
            local s = samples[fam.key] or { n = 0, up = 0, known = 0 }
            samples[fam.key] = s
            local v = S and S.HasAura and S.HasAura("boss1", fam.key, fam.ids, true)
            s.n = s.n + 1
            if v ~= nil then s.known = s.known + 1; if v then s.up = s.up + 1 end end
        end
    end
end
-- "Debuff uptime: Sunder Armor 75%, Faerie Fire unknown" for the last boss fight, nil when none was sampled
function RD.UptimeLine()
    if not RD.last then return nil end
    local out = {}
    for _, fam in ipairs(RD.FAMILIES) do
        local s = RD.last[fam.key]
        if s then out[#out + 1] = fam.name .. " " .. (s.known > 0 and string.format("%.0f%%", 100 * s.up / s.known) or "unknown") end
    end
    return #out > 0 and ("Debuff uptime, last boss: " .. table.concat(out, ", ")) or nil
end

function RD.OnEvent(e)
    if e == "PLAYER_REGEN_ENABLED" or e == "ADDON_RESTRICTION_STATE_CHANGED" then
        if pending then RD.Apply() end
    elseif e == "ENCOUNTER_START" then
        samples = {}
        local T = _G.C_Timer
        if T and T.NewTicker then ticker = T.NewTicker(1, function() pcall(RD.Sample) end) end
    elseif e == "ENCOUNTER_END" then
        if ticker and ticker.Cancel then ticker:Cancel() end
        ticker = nil
        if samples and next(samples) then RD.last = samples end
        samples = nil
    elseif e == "PLAYER_ENTERING_WORLD" or e == "ZONE_CHANGED_NEW_AREA" then
        RD.Fade(); RD.Prime()
    end
    if e ~= "ENCOUNTER_START" and e ~= "ENCOUNTER_END" then RD.Fade() end
end

---------------------------------------------------------------- group lane (PARTY/RAID addon messages)
-- Gate: C_ChatInfo.InChatMessagingLockdown only (not InCombatLockdown: trash combat may still send). Held bodies keep the latest per
-- kind and go at ENCOUNTER_END / PLAYER_REGEN_ENABLED / ADDON_RESTRICTION_STATE_CHANGED. A refused send (non-zero result) stays pending.
-- Frame: kind (1 letter) .. part (1 digit) .. parts (1 digit) .. body piece; at most 9 x 240 bytes. Only group members are heard.
local Lane = { PREFIX = "TorporSimR", CHUNK = 240 }
RH.Lane = Lane
Lane.handlers, Lane.pending = {}, {}
local parts = {}
local function locked() local C = _G.C_ChatInfo; return C and pc(C.InChatMessagingLockdown) and true or false end
local function groupUnits()
    local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
    local out = {}
    if pc(_G.IsInRaid) then for i = 1, n do out[#out + 1] = "raid" .. i end
    else for i = 1, math.max(0, n - 1) do out[#out + 1] = "party" .. i end end
    return out
end
RH.GroupUnits = groupUnits
local function unitName(u) local n = pc(_G.UnitName, u); if secret(n) then return nil, true end; return ns.UnitFullName and ns.UnitFullName(u) or n end
-- the group unit of a name ("First", "First Surname", "First-Surname"), nil when not in my group
function RH.UnitOf(name)
    if type(name) ~= "string" or secret(name) then return nil end
    for _, u in ipairs(groupUnits()) do
        local n = unitName(u)
        if n and ns.SameName(n, name) then return u end
    end
end
local function isMe(n) return type(n) == "string" and ns.IsMe and ns.IsMe(n) or false end
RH.IsMe = isMe
local function lead(u) return u and (pc(_G.UnitIsGroupLeader, u) or pc(_G.UnitIsGroupAssistant, u)) and true or false end
RH.Lead = lead

local function registerPrefix()
    if Lane.registered then return end
    local C = _G.C_ChatInfo
    if C and C.RegisterAddonMessagePrefix then Lane.registered = pc(C.RegisterAddonMessagePrefix, Lane.PREFIX) and true end
end
function Lane.Flush()
    if locked() or not pc(_G.IsInGroup) then return end
    local C = _G.C_ChatInfo
    local send = C and C.SendAddonMessage
    if type(send) ~= "function" then return end
    registerPrefix()
    local dist = pc(_G.IsInRaid) and "RAID" or "PARTY"
    for kind, body in pairs(Lane.pending) do
        local n = math.max(1, math.ceil(#body / Lane.CHUNK))
        local ok = n <= 9
        for i = 1, math.min(n, 9) do
            local r = pc(send, Lane.PREFIX, kind .. i .. n .. body:sub((i - 1) * Lane.CHUNK + 1, i * Lane.CHUNK), dist)
            if r == false or (type(r) == "number" and r ~= 0) then ok = false; break end
        end
        if ok or n > 9 then Lane.pending[kind] = nil end
        if not ok and n <= 9 then return end -- refused: keep it, retry at the next release
    end
end
function Lane.Send(kind, body) Lane.pending[kind] = tostring(body or ""); Lane.Flush() end
function Lane.OnEvent(e) if e == "ENCOUNTER_END" or e == "PLAYER_REGEN_ENABLED" or e == "ADDON_RESTRICTION_STATE_CHANGED" then Lane.Flush() end end
function Lane.OnAddon(prefix, text, _, sender)
    if prefix ~= Lane.PREFIX or secret(text) or secret(sender) or type(text) ~= "string" or isMe(sender) then return end
    if not RH.UnitOf(sender) then return end
    local kind, i, n, piece = text:match("^(%a)(%d)(%d)(.*)$")
    if not kind then return end
    i, n = tonumber(i), tonumber(n)
    local key = sender .. ":" .. kind
    if i == 1 then parts[key] = {} end
    local p = parts[key]
    if not p or #p ~= i - 1 then parts[key] = nil; return end
    p[i] = piece
    if i < n then return end
    parts[key] = nil
    local h = Lane.handlers[kind]
    if h then pcall(h, sender, table.concat(p)) end
end

---------------------------------------------------------------- shared settings of the raid parts (account) and per character
function RH.Cfg()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.raidCds) ~= "table" then d.raidCds = {} end
    if type(d.raidCds.parts) ~= "table" then d.raidCds.parts = {} end
    if type(d.raidCds.pos) ~= "table" then d.raidCds.pos = {} end
    return d.raidCds
end
-- a part is on only once the player turned it on (Raid tools page); the master switch can turn all off
function RH.PartOn(part) local c = RH.Cfg(); return c.on ~= false and c.parts[part] == true end
function RH.Char()
    local c = char()
    if type(c.raidCds) ~= "table" then c.raidCds = {} end
    return c.raidCds
end

---------------------------------------------------------------- Kick rotation (F210)
-- Block (ours): one line per target, "boss2: Brannoc Glyn Maltahl" (or comma-separated "First Surname" names). Labels: boss1-5, focus,
-- "add N" (= boss N+1). Unlabelled lines take boss2, boss3, ... in order. Advance on UNIT_SPELLCAST_INTERRUPTED of my line's unit only.
local Kick = {}
RH.Kick = Kick
local kidx, kline, casting, watching = 1, nil, false, false
local function split(s)
    local out = {}
    local sep = s:find(",", 1, true) and "[^,]+" or "%S+"
    for w in s:gmatch(sep) do
        w = w:gsub("^%s+", ""):gsub("%s+$", "")
        if sep == "%S+" then w = w:gsub("%-.*$", "") else w = ns.FullName and ns.FullName(w) or w end
        if w ~= "" then out[#out + 1] = w end
    end
    return out
end
function Kick.Parse(text)
    local out, nextBoss = {}, 2
    for raw in tostring(text or ""):gmatch("[^\r\n]+") do
        local l = raw:gsub("^%s+", "")
        if l ~= "" and not l:match("^[#%-][#%-]") and not l:match("^#") then
            local label, rest = l:match("^([%a ]-%d*)%s*:(.*)$")
            local unit
            if label then
                local lb = label:lower():gsub("%s+", "")
                local bn, an = lb:match("^boss(%d)$"), lb:match("^add(%d)$")
                if bn then unit = "boss" .. bn elseif an then unit = "boss" .. (tonumber(an) + 1) elseif lb == "focus" then unit = "focus" else rest = l end
            else rest = l end
            if not unit then unit = "boss" .. nextBoss; nextBoss = nextBoss + 1 end
            local names = split(rest)
            if #names > 0 then out[#out + 1] = { unit = unit, names = names } end
        end
    end
    return out
end
function Kick.Block() local k = RH.Char().kick; return type(k) == "table" and k.text or nil end
function Kick.SetBlock(text, from)
    RH.Char().kick = { text = tostring(text or ""):sub(1, 2000), from = from, at = (_G.time or os.time)() }
    if watching then Kick.Start() end
    if Kick.Refresh then pcall(Kick.Refresh) end
end
-- my line: the first that names me; names not in my group are dropped (kept when the roster's names are secret)
function Kick.MyLine()
    local anySecret = false
    for _, u in ipairs(groupUnits()) do local _, s = unitName(u); if s then anySecret = true end end
    for _, l in ipairs(Kick.Parse(Kick.Block())) do
        local mine = false
        for _, n in ipairs(l.names) do if isMe(n) then mine = true end end
        if mine then
            local keep = {}
            for _, n in ipairs(l.names) do if anySecret or isMe(n) or RH.UnitOf(n) then keep[#keep + 1] = n end end
            return { unit = l.unit, names = keep }
        end
    end
end
local function kframe()
    if Kick.frame then return Kick.frame end
    local f = _G.CreateFrame("Frame")
    f:SetScript("OnEvent", function(_, e, u) pcall(Kick.OnCast, e, u) end)
    Kick.frame = f
    return f
end
local CASTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP" }
-- unit: watch that unit instead of my line's (the Practice button: "focus")
function Kick.Start(unit)
    local f = kframe()
    if f.UnregisterAllEvents then f:UnregisterAllEvents() end
    kline, kidx, casting = Kick.MyLine(), 1, false
    if kline and unit then kline.unit = unit end
    watching = kline ~= nil
    if watching then for _, e in ipairs(CASTS) do pcall(f.RegisterUnitEvent, f, e, kline.unit) end end
    if Kick.Refresh then pcall(Kick.Refresh) end
    return watching
end
function Kick.Stop()
    watching, casting, kline = false, false, nil
    if Kick.frame and Kick.frame.UnregisterAllEvents then Kick.frame:UnregisterAllEvents() end
    if Kick.Refresh then pcall(Kick.Refresh) end
end
function Kick.Watching() return watching end
function Kick.Line() return kline end
function Kick.Next() return kline and kline.names[kidx] or nil end
-- now (my kick, the cast is up) | ready (mine, waiting) | next (mine after this one) | idle
function Kick.State()
    if not watching or not kline then return "idle" end
    local n = #kline.names
    if isMe(kline.names[kidx]) then return casting and "now" or "ready" end
    if n > 1 and isMe(kline.names[kidx % n + 1]) then return "next" end
    return "idle"
end
function Kick.OnCast(e, unit)
    if not (watching and kline) or unit ~= kline.unit then return end
    if e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_CHANNEL_START" then
        casting = true
        if isMe(kline.names[kidx]) then pc(_G.PlaySound, (_G.SOUNDKIT and _G.SOUNDKIT.RAID_WARNING) or 8959, "Master") end
    elseif e == "UNIT_SPELLCAST_INTERRUPTED" then
        casting = false
        kidx = kidx % math.max(1, #kline.names) + 1
    elseif e == "UNIT_SPELLCAST_STOP" or e == "UNIT_SPELLCAST_CHANNEL_STOP" then
        casting = false
    end
    if Kick.Refresh then pcall(Kick.Refresh) end
end
function Kick.OnEvent(e)
    if e == "ENCOUNTER_START" then
        kframe()
        if RH.PartOn("kick") and Kick.Block() then Kick.Start() end
    elseif e == "ENCOUNTER_END" then Kick.Stop() end
end
-- leader or assist: send my block to the group (held while chat is locked down) -> true when queued
function Kick.Share()
    local b = Kick.Block()
    if not b or not lead("player") then return false end
    Lane.Send("K", b)
    return true
end
Lane.handlers.K = function(sender, body)
    if not lead(RH.UnitOf(sender)) then return end
    Kick.SetBlock(body, sender)
    say("kick order from " .. tostring(sender))
end

-- the HUD box: whose kick is next, with a cast bar fed straight from UnitCastingDuration (a secret-safe sink)
function Kick.Box()
    if Kick.box or not (_G.CreateFrame and _G.UIParent) then return Kick.box end
    local T = ns.Theme
    local b = _G.CreateFrame("Frame", "TorporSimKickBox", _G.UIParent)
    b:SetSize(180, 38); b:SetFrameStrata("MEDIUM")
    local p = RH.Cfg().pos.kick
    if type(p) == "table" and tonumber(p[1]) then b:SetPoint("CENTER", _G.UIParent, "BOTTOMLEFT", p[1], p[2]) else b:SetPoint("CENTER", _G.UIParent, "CENTER", 260, -60) end
    b:SetMovable(true); b:EnableMouse(true); b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", b.StartMoving)
    b:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); local x, y = self:GetCenter(); RH.Cfg().pos.kick = { x, y } end)
    b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints(); b.bg:SetColorTexture(0.05, 0.05, 0.07, 0.8)
    b.text = T and T.Text(b, "", T.C.text) or b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.text:SetPoint("TOPLEFT", 6, -4); b.text:SetPoint("RIGHT", -6, 0); b.text:SetJustifyH("LEFT")
    b.bar = _G.CreateFrame("StatusBar", nil, b)
    b.bar:SetPoint("BOTTOMLEFT", 6, 5); b.bar:SetPoint("BOTTOMRIGHT", -6, 5); b.bar:SetHeight(8)
    b.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar"); b.bar:Hide()
    b:Hide()
    Kick.box = b
    return b
end
local STATE_TEXT = { now = { "KICK NOW", { 1, 0.25, 0.2 } }, ready = { "Your kick is up", { 1, 0.82, 0 } }, next = { "Your kick is next", { 0.6, 0.85, 1 } } }
function Kick.Refresh()
    local b = Kick.box or (watching and Kick.Box())
    if not b then return end
    if not watching then b:Hide(); return end
    local st = Kick.State()
    local s = STATE_TEXT[st]
    b.text:SetText((s and s[1] or "Kick") .. ": " .. tostring(Kick.Next() or "?") .. " (" .. tostring(kline and kline.unit) .. ")")
    if s then b.text:SetTextColor(s[2][1], s[2][2], s[2][3]) else b.text:SetTextColor(0.85, 0.85, 0.85) end
    if casting and st == "now" then
        local d = pc(_G.UnitCastingDuration, kline.unit)
        if d and b.bar.SetTimerDuration and pcall(b.bar.SetTimerDuration, b.bar, d) then b.bar:Show() else b.bar:Hide() end
    else b.bar:Hide() end
    b:Show()
end

---------------------------------------------------------------- Power Infusion / Innervate requests (F211)
-- The asker presses a macro that whispers their priest/druid one word (a player action, not addon comms). The priest/druid gets a
-- popup only while the spell is ready. In chat lockdown the whisper's sender and text are secret: any whisper counts then, and the
-- sender is drawn with SetText, never read. Cast macros target the saved player (help, alive) else the current target.
local Req = {}
RH.Req = Req
Req.SPELLS = { pi = { id = 10060, name = "Power Infusion", words = { "pi", "power infusion", "infusion" } },
    inn = { id = 29166, name = "Innervate", words = { "inn", "innervate" } } }
Req.MAX_CHAR_MACROS = 30 -- Constants.MacroConsts.MAX_CHARACTER_MACROS is nil at runtime on Forever
Req.SECS = 6
local pendingMacros, fullSaid = false, false
local function known(id) local B = _G.C_SpellBook; return B and pc(B.IsSpellKnown, id) and true or pc(_G.IsSpellKnown, id) and true or false end
local function mySpell() if known(Req.SPELLS.pi.id) then return Req.SPELLS.pi end if known(Req.SPELLS.inn.id) then return Req.SPELLS.inn end end
Req.MySpell = mySpell
local function clientName(n) return (tostring(n or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub(" ", "-")) end -- "First Surname" -> "First-Surname"

-- ready: no cooldown, only the GCD, or a secret cooldown (unknown counts as ready)
function Req.Ready(sp)
    local C = _G.C_Spell
    local cd = C and pc(C.GetSpellCooldown, sp.id)
    if cd == nil or secret(cd) then return true end
    if type(cd) ~= "table" then return true end
    local st, du, gcd = cd.startTime, cd.duration, cd.isOnGCD
    if secret(st) or secret(du) or secret(gcd) then return true end
    if gcd or not tonumber(du) or du == 0 then return true end
    return (tonumber(st) or 0) + du <= now()
end
function Req.IsRequest(sp, text, sender)
    if secret(text) or secret(sender) then return true end
    if type(text) ~= "string" or not RH.UnitOf(sender) then return false end
    local t = " " .. text:lower() .. " "
    for _, w in ipairs(sp.words) do if t:find("%f[%w]" .. w .. "%f[%W]") then return true end end
    return false
end

local function popup()
    if Req.popup then return Req.popup end
    local T = ns.Theme
    local p = _G.CreateFrame("Frame", "TorporSimRequestPopup", _G.UIParent)
    p:SetSize(260, 52); p:SetPoint("TOP", _G.UIParent, "TOP", 0, -96); p:SetFrameStrata("DIALOG")
    p.bg = p:CreateTexture(nil, "BACKGROUND"); p.bg:SetAllPoints(); p.bg:SetColorTexture(0.05, 0.05, 0.07, 0.88)
    p.icon = p:CreateTexture(nil, "ARTWORK"); p.icon:SetSize(36, 36); p.icon:SetPoint("LEFT", 8, 0)
    p.title = T and T.Heading(p, "", 13) or p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    p.title:SetPoint("TOPLEFT", 52, -9); p.title:SetPoint("RIGHT", -8, 0); p.title:SetJustifyH("LEFT")
    p.who = T and T.Text(p, "", T.C.white) or p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    p.who:SetPoint("TOPLEFT", 52, -29); p.who:SetPoint("RIGHT", -8, 0); p.who:SetJustifyH("LEFT")
    p:Hide()
    Req.popup = p
    return p
end
function Req.OnWhisper(text, sender)
    local sp = mySpell()
    if not sp or not RH.PartOn("requests") or not Req.Ready(sp) or not Req.IsRequest(sp, text, sender) then return false end
    local p = popup()
    local C = _G.C_Spell
    p.icon:SetTexture(C and pc(C.GetSpellTexture, sp.id) or 134400)
    p.title:SetText(sp.name .. " asked")
    p.who:SetText(sender) -- may be secret: drawn, never read
    p:Show()
    pc(_G.PlaySound, (_G.SOUNDKIT and _G.SOUNDKIT.RAID_WARNING) or 8959, "Master")
    local T = _G.C_Timer
    Req.shownAt = now()
    local at = Req.shownAt
    if T and T.After then T.After(Req.SECS, function() if Req.shownAt == at then p:Hide() end end) end
    return true
end

local function writeMacro(name, icon, body)
    local idx = tonumber((pc(_G.GetMacroIndexByName, name))) or 0
    if idx > 0 then pc(_G.EditMacro, idx, name, icon, body); return true end
    local _, perChar = pc(_G.GetNumMacros)
    if (tonumber(perChar) or 0) >= Req.MAX_CHAR_MACROS then
        if not fullSaid then fullSaid = true; say("your 30 character macro slots are full: free one for the " .. name .. " macro") end
        return false
    end
    return pc(_G.CreateMacro, name, icon, body, true) and true or false
end
-- (re)writes my request and cast macros; out of combat only, else once at PLAYER_REGEN_ENABLED
function Req.WriteMacros()
    if inCombat() then
        pendingMacros = true
        local f = Req.frame or _G.CreateFrame("Frame")
        Req.frame = f
        f:SetScript("OnEvent", function(_, e, a, b) pcall(Req.OnEvent, e, a, b) end)
        f:RegisterEvent("PLAYER_REGEN_ENABLED")
        return false
    end
    pendingMacros = false
    local c = RH.Char()
    if c.askPriest then writeMacro("TS PI ask", "INV_Misc_QuestionMark", "/w " .. clientName(c.askPriest) .. " pi") end
    if c.askDruid then writeMacro("TS Inn ask", "INV_Misc_QuestionMark", "/w " .. clientName(c.askDruid) .. " inn") end
    for key, sp in pairs(Req.SPELLS) do
        local tgt = c[key .. "Target"]
        if tgt and known(sp.id) then
            writeMacro(key == "pi" and "TS PI cast" or "TS Inn cast", "INV_Misc_QuestionMark",
                "#showtooltip " .. sp.name .. "\n/cast [@" .. clientName(tgt) .. ",help,nodead][] " .. sp.name)
        end
    end
    return true
end
-- who I cast on ("pi" / "inn", full name)
function Req.SetTarget(key, name) RH.Char()[key .. "Target"] = name; return Req.WriteMacros() end
-- whom my request macro whispers ("priest" / "druid", full name)
function Req.SetAsk(role, name) RH.Char()[role == "druid" and "askDruid" or "askPriest"] = name; return Req.WriteMacros() end

-- listen for whispers only while the part is on and I know PI or Innervate
function Req.Apply()
    local on = RH.PartOn("requests") and mySpell() ~= nil
    if not on and not Req.frame then return end
    local f = Req.frame or _G.CreateFrame("Frame")
    Req.frame = f
    f:SetScript("OnEvent", function(_, e, a, b) pcall(Req.OnEvent, e, a, b) end)
    for _, e in ipairs({ "CHAT_MSG_WHISPER", "SPELL_UPDATE_COOLDOWN" }) do if on then f:RegisterEvent(e) else f:UnregisterEvent(e) end end
end
function Req.OnEvent(e, a, b)
    if e == "CHAT_MSG_WHISPER" then Req.OnWhisper(a, b)
    elseif e == "SPELL_UPDATE_COOLDOWN" then
        local sp = mySpell()
        if Req.popup and Req.popup:IsShown() and sp and not Req.Ready(sp) then Req.popup:Hide() end
    elseif e == "PLAYER_REGEN_ENABLED" and pendingMacros then Req.WriteMacros() end
end

---------------------------------------------------------------- Co-tank frame (F258, spec naowh-combat-hud.md s4)
-- The other tank's health bar and debuff row, shown only while I tank. Health goes to the status bar as is (secret in combat: never
-- compared, added or formatted). The debuff row is the client's aura container (draws secret auras). The click-to-target button is
-- secure: created, re-aimed and shown out of combat only; in combat the frame is only faded (alpha is safe). Needs a click to target.
local CT = {}
RH.CoTank = CT
CT.FORMS = { [5] = true, [8] = true, [18] = true } -- Bear, Dire Bear, Defensive Stance (GetShapeshiftFormID; probe on 1.60.1)
CT.FURY = 25780 -- Righteous Fury
CT.HARMLESS = { 6788, 11196, 15007, 25771 } -- Weakened Soul, Recently Bandaged, Resurrection Sickness, Forbearance
local ctUnit, ctId, ctPending, ctUnavailable, ctFury = nil, nil, false, false, false
-- who is behind a unit token: GUID, else name (nil when both are secret/unknown)
local function ctIdent(u)
    local g = pc(_G.UnitGUID, u)
    if g ~= nil and not secret(g) then return g end
    local n = pc(_G.UnitName, u)
    if n ~= nil and not secret(n) then return n end
end

function CT.Cfg()
    local c = char()
    if type(c.cotank) ~= "table" then c.cotank = {} end
    local d = c.cotank
    d.maxIcons = math.max(1, math.min(10, math.floor(tonumber(d.maxIcons) or 6)))
    d.icon_px = math.max(12, math.min(48, math.floor(tonumber(d.icon_px) or 24)))
    return d
end
function CT.maxIcons() return CT.Cfg().maxIcons end
function CT.Unavailable() return ctUnavailable end

-- am I tanking myself: tank role, Bear / Dire Bear / Defensive Stance, or Righteous Fury (aura read only while readable: last answer stands)
function CT.Tanking()
    local myRole = pc(_G.UnitGroupRolesAssigned, "player")
    if not secret(myRole) and myRole == "TANK" then return true end
    local form = pc(_G.GetShapeshiftFormID)
    if not secret(form) and CT.FORMS[form or 0] then return true end
    local U = _G.C_UnitAuras
    if U and U.GetPlayerAuraBySpellID and not aurasSecret() then
        local a = pc(U.GetPlayerAuraBySpellID, CT.FURY)
        if not secret(a) then ctFury = a ~= nil and a ~= false end
    end
    return ctFury
end
-- the group member with the tank role (or Main Tank assignment) who is not me, nil when none
function CT.OtherTank()
    for _, u in ipairs(groupUnits()) do
        if pc(_G.UnitExists, u) then
            local me = pc(_G.UnitIsUnit, u, "player")
            if not secret(me) and me == false then
                local role = pc(_G.UnitGroupRolesAssigned, u)
                local mt = pc(_G.GetPartyAssignment, "MAINTANK", u)
                if (not secret(role) and role == "TANK") or (not secret(mt) and mt) then return u end
            end
        end
    end
end

local function ctEvents(f)
    if f.UnregisterAllEvents then f:UnregisterAllEvents() end
    for _, e in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM", "PLAYER_ROLES_ASSIGNED",
        "ADDON_RESTRICTION_STATE_CHANGED", "UNIT_AURA" }) do
        if e == "UNIT_AURA" then pcall(f.RegisterUnitEvent, f, e, "player") else pcall(f.RegisterEvent, f, e) end
    end
    if ctUnit then
        pcall(f.RegisterUnitEvent, f, "UNIT_HEALTH", ctUnit); pcall(f.RegisterUnitEvent, f, "UNIT_MAXHEALTH", ctUnit)
    end
end
local function ctEventFrame()
    if CT.events then return CT.events end
    local f = _G.CreateFrame("Frame")
    f:SetScript("OnEvent", function(_, e, a) pcall(CT.OnEvent, e, a) end)
    CT.events = f
    return f
end

-- health: the secret values go straight to the bar (SetMinMaxValues/SetValue accept them)
function CT.Health()
    if not (CT.bar and ctUnit) then return end
    local hp, max = pc(_G.UnitHealth, ctUnit), pc(_G.UnitHealthMax, ctUnit)
    if hp == nil or max == nil then return end
    pcall(function() CT.bar:SetMinMaxValues(0, max); CT.bar:SetValue(hp) end)
end

local function ctAnchor(f, cfg)
    f:ClearAllPoints()
    local a = type(cfg.anchor) == "string" and cfg.anchor ~= "" and _G[cfg.anchor] or nil -- a named frame that does not exist: the screen
    local pos = type(cfg.pos) == "table" and cfg.pos or nil
    if a and a.GetObjectType then f:SetPoint("TOPLEFT", a, "BOTTOMLEFT", 0, -4)
    else f:SetPoint("CENTER", _G.UIParent, "CENTER", pos and pos.x or -300, pos and pos.y or -120) end
end
local function initSlot(btn) pcall(function() if btn and btn.EnableMouse then btn:EnableMouse(false) end end) end
local function ctBuildAuras(cfg)
    if CT.auras or ctUnavailable then return end
    local CA = _G.C_AddOns
    if CA and CA.LoadAddOn then pcall(CA.LoadAddOn, "Blizzard_AuraContainer") end
    local ok, c = pcall(_G.CreateFrame, "AuraContainer", nil, CT.frame, "CustomAuraContainerTemplate")
    if not ok or not c then
        ctUnavailable = true
        if ns.Diagnostics and ns.Diagnostics.Record then pcall(ns.Diagnostics.Record, "TorporSim co-tank: aura container not available on this client: " .. tostring(c):sub(1, 120), nil, { module = "CoTank" }) end
        return
    end
    local px = cfg.icon_px
    local ok2, e = pcall(function()
        c:SetPoint("TOPLEFT", CT.bar, "BOTTOMLEFT", 0, -2); c:SetSize(px * cfg.maxIcons, px); c:EnableMouse(false)
        local opts = { filter = "HARMFUL", maxCount = cfg.maxIcons, elementWidth = px, elementHeight = px,
            candidateFilters = { excludeSpellIDs = CT.HARMLESS }, init = initSlot, initialize = initSlot }
        local add = c.AddAuraGroup or c.AddAuraSlot
        if c.AddAuraGroup then c:AddAuraGroup("cotank", opts) else add(c, "cotank", "HARMFUL", opts) end
    end)
    if not ok2 then -- transient: drop the half-made container and retry at the next Apply (only a missing template is permanent)
        if c.Hide then pcall(c.Hide, c) end
        if ns.Diagnostics and ns.Diagnostics.Record then pcall(ns.Diagnostics.Record, "TorporSim co-tank: aura container setup failed: " .. tostring(e):sub(1, 120), nil, { module = "CoTank" }) end
        return
    end
    CT.auras = c
end
local function ctBuild(cfg)
    if CT.button then return end
    local f = _G.CreateFrame("Frame", "TorporSimCoTank", _G.UIParent)
    CT.frame = f
    local w = cfg.icon_px * cfg.maxIcons
    f:SetSize(w, 18 + 2 + cfg.icon_px)
    ctAnchor(f, cfg)
    local b = _G.CreateFrame("Button", "TorporSimCoTankButton", f, "SecureUnitButtonTemplate")
    b:SetAllPoints(f)
    if b.RegisterForClicks then b:RegisterForClicks("AnyUp") end
    CT.button = b
    local bar = _G.CreateFrame("StatusBar", nil, f)
    bar:SetPoint("TOPLEFT"); bar:SetSize(w, 14)
    if bar.SetStatusBarTexture then bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar") end
    if bar.SetStatusBarColor then bar:SetStatusBarColor(0.2, 0.8, 0.3) end
    CT.bar = bar
    local name = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    name:SetPoint("LEFT", 3, 0)
    CT.name = name
end
local function ctAim(unit)
    ctUnit, ctId = unit, ctIdent(unit)
    if CT.button then CT.button:SetAttribute("unit", unit); CT.button:SetAttribute("type1", "target") end
    if CT.name then pcall(CT.name.SetText, CT.name, (ns.UnitFullName and ns.UnitFullName(unit)) or pc(_G.UnitName, unit) or "") end
    if CT.events then ctEvents(CT.events) end
end

-- re-evaluate: who is the co-tank, am I tanking, and what may be touched now
function CT.Apply()
    local cfg = CT.Cfg()
    local function hide() -- hiding a secure frame is blocked in combat: fade now, Hide at the end of combat
        if not CT.frame then return end
        CT.frame:SetAlpha(0)
        if inCombat() then ctPending = true else CT.frame:Hide(); ctUnit, ctId = nil, nil end
    end
    if not cfg.on then
        hide()
        if CT.events and CT.events.UnregisterAllEvents then
            CT.events:UnregisterAllEvents()
            if ctPending then pcall(CT.events.RegisterEvent, CT.events, "PLAYER_REGEN_ENABLED") end
            CT.events.registered = false
        end
        return
    end
    local ev = ctEventFrame()
    if not ev.registered then ev.registered = true; ctEvents(ev) end
    local want = CT.Tanking() and CT.OtherTank() or nil
    if not want then hide(); return end
    local id = ctIdent(want)
    local same = CT.button and ctUnit == want and (id == nil or ctId == nil or id == ctId)
    if inCombat() then
        if same then CT.frame:SetAlpha(1); CT.Health()
        else ctPending = true; if CT.frame then CT.frame:SetAlpha(0) end end -- stale token: fade (alpha is safe), re-aim after combat
        return
    end
    ctPending = false
    ctBuild(cfg)
    if not same then ctAim(want) end
    CT.frame:Show(); CT.frame:SetAlpha(1)
    if aurasSecret() then ctPending = true
    else
        ctBuildAuras(cfg)
        if CT.auras then
            pcall(function() CT.auras:SetUnit(want); if CT.auras.SetEnabled then CT.auras:SetEnabled(true) end end)
        end
    end
    CT.Health()
end
function CT.OnEvent(e, unit)
    if e == "UNIT_HEALTH" or e == "UNIT_MAXHEALTH" then
        if unit == nil or unit == ctUnit then CT.Health() end
    elseif e == "UNIT_AURA" then
        local before = ctFury
        CT.Tanking()
        if ctFury ~= before then CT.Apply() end
    else CT.Apply() end
end

---------------------------------------------------------------- events of the lane and kick watch (registered once at load)
if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        for _, e in ipairs({ "CHAT_MSG_ADDON", "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_REGEN_ENABLED", "ADDON_RESTRICTION_STATE_CHANGED", "PLAYER_LOGIN" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a, b, c, d)
            if e == "CHAT_MSG_ADDON" then pcall(Lane.OnAddon, a, b, c, d); return end
            if e == "PLAYER_LOGIN" then registerPrefix(); pcall(RD.Apply); pcall(Req.Apply); pcall(CT.Apply); return end
            local Cd = ns.Raid and ns.Raid.Cds
            if Cd then pcall(Cd.OnEvent, e) end -- a held cooldown state is rebuilt before the lane flushes it
            pcall(Lane.OnEvent, e)
            pcall(Kick.OnEvent, e)
        end)
    end
end

-- the party inspect cards' version ask/answer (Raid.lua loads first)
-- the raid cooldown list's shared state (F212, Raid.lua Cds)
Lane.handlers.C = function(sender, body) local Cd = ns.Raid and ns.Raid.Cds; if Cd then Cd.OnShared(sender, body) end end
Lane.handlers.V = function(sender, body) if ns.Raid and ns.Raid.OnVersion then ns.Raid.OnVersion(sender, body) end end
Lane.handlers.P = function(sender, body) if ns.Raid and ns.Raid.OnPrep then ns.Raid.OnPrep(sender, body) end end

return RH
