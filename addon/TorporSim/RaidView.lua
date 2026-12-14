-- TorporSim: the "Raid tools" page (Dungeons & Raids top tab). One page, four views picked by the buttons on top, no new window:
--   Group      party inspect cards (F198, Raid.lua)
--   Debuffs    the boss debuff row's switches and families (F194, RaidHelp.lua) + last fight's uptime
--   Kicks & PI kick order editor and share (F210), PI / Innervate request and cast macros (F211)
--   Blessings  the paladin plan grid (F195, Blessings.lua): classes down, paladins across, the aura row last
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local V = {}
ns.RaidView = V
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

local PAD, CARD_W, CARD_H = 12, 196, 136
local VIEWS = { { "group", "Group" }, { "debuffs", "Boss debuffs" }, { "kicks", "Kicks & PI" }, { "bless", "Blessings" } }
local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, 5) end end
local function ui()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.raidView) ~= "table" then c.raidView = { view = "group" } end
    return c.raidView
end
local function spellIcon(id) local C = _G.C_Spell; return (C and pc(C.GetSpellTexture, id)) or "Interface\\Icons\\INV_Misc_QuestionMark" end
local function classIcon(icon, cls)
    icon.tex:SetTexture("Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes")
    local c = _G.CLASS_ICON_TCOORDS and _G.CLASS_ICON_TCOORDS[cls or ""]
    if c then icon.tex:SetTexCoord(c[1], c[2], c[3], c[4]) end
end
local function onOff(v) return v and "on" or "off" end

local function editBox(parent, w, h, multi)
    local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, parent, (not multi) and "InputBoxTemplate" or nil)
    if not ok or not eb then eb = _G.CreateFrame("EditBox", nil, parent) end
    eb:SetSize(w, h or 20); eb:SetAutoFocus(false)
    if multi then eb:SetMultiLine(true); eb:SetFontObject("GameFontHighlightSmall") end
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return eb
end

---------------------------------------------------------------- Group: party cards
local function buildGroup(f, Th)
    local v = _G.CreateFrame("Frame", nil, f); v:SetPoint("TOPLEFT", 0, -40); v:SetPoint("BOTTOMRIGHT")
    v.note = Th.Text(v, "", Th.C.muted); v.note:SetPoint("TOPLEFT", PAD, -4); v.note:SetPoint("RIGHT", -PAD - 140, 0); v.note:SetWordWrap(true)
    v.go = Th.Button(v, "Inspect group", 128, function()
        local R = ns.Raid
        if R.BoardIsOpen() then R.BoardClose() else R.BoardOpen() end
        V.Refresh()
    end, true, 22)
    v.go:SetPoint("TOPRIGHT", -PAD, -2)
    v.cards = {}
    local function card(i)
        if v.cards[i] then return v.cards[i] end
        local c = Th.Panel(v, Th.C.panel, Th.C.border)
        c:SetSize(CARD_W, CARD_H)
        c.icon = Th.Icon(c, 24); c.icon:SetPoint("TOPLEFT", 8, -8)
        c.name = Th.Text(c, "", Th.C.white, true); c.name:SetPoint("LEFT", c.icon, "RIGHT", 6, 0); c.name:SetPoint("RIGHT", -8, 0); c.name:SetWordWrap(false)
        c.lines = {}
        for k = 1, 4 do
            local t = Th.Text(c, "", Th.C.text); t:SetPoint("TOPLEFT", 10, -36 - (k - 1) * 15); t:SetPoint("RIGHT", -8, 0); t:SetWordWrap(false)
            c.lines[k] = t
        end
        do -- F177: durability and resist line, then the key items they carry (item icons)
            local t = Th.Text(c, "", Th.C.text); t:SetPoint("TOPLEFT", 10, -96); t:SetPoint("RIGHT", -8, 0); t:SetWordWrap(false)
            c.prep, c.keys = t, {}
            for k = 1, 6 do
                local ic = Th.Icon(c, 16); ic:SetPoint("BOTTOMLEFT", 8 + (k - 1) * 18, 8)
                c.keys[k] = ic
            end
        end
        c.xp = Th.Text(c, "", Th.C.muted); c.xp:SetPoint("BOTTOMRIGHT", -8, 10); c.xp:SetWordWrap(false) -- F276 group XP (right of the key item icons)
        c.re = Th.Button(c, "Re-inspect", 76, function() if c.guid then ns.Raid.Reinspect(c.guid) end end, false, 18)
        c.re:SetPoint("BOTTOMRIGHT", -6, 6)
        v.cards[i] = c
        return c
    end
    function v.Refresh()
        local R = ns.Raid
        local open = R.BoardIsOpen()
        v.go:SetText(open and "Stop inspecting" or "Inspect group")
        local list = pc(_G.IsInGroup) and R.Cards() or {}
        local xpBy = {}
        for _, x in ipairs(pc(_G.IsInGroup) and R.XPRows() or {}) do xpBy[x.guid] = x end
        if #list == 0 then v.note:SetText("Join a group: each member gets a card with gear score, item level, enchants and their TorporSim version.")
        else v.note:SetText("Score = gear on the epic item-level scale, coloured against their level. One inspect every 1.5 s, kept 10 min, never in combat. " .. (open and "Inspecting..." or "Press Inspect group to read the cards.")) end
        local w = tonumber(v:GetWidth()) or 0
        if w <= 0 then w = 816 end
        local per = math.max(1, math.floor((w - 2 * PAD + 8) / (CARD_W + 8)))
        for i, rec in ipairs(list) do
            local c = card(i)
            c:ClearAllPoints(); c:SetPoint("TOPLEFT", PAD + ((i - 1) % per) * (CARD_W + 8), -40 - math.floor((i - 1) / per) * (CARD_H + 8))
            c.guid = rec.guid
            classIcon(c.icon, rec.class)
            local cc = Th.ClassColor and Th.ClassColor(rec.class)
            c.name:SetText(tostring(rec.name) .. "  |cff9aa0a8" .. tostring(rec.level or "") .. "|r")
            if cc then c.name:SetTextColor(cc[1], cc[2], cc[3]) end
            c.lines[1]:SetText(R.Chip(rec.score, rec.level)) -- F063: graded against their level
            c.lines[2]:SetText(rec.ilvl and string.format("Item level %.1f", rec.ilvl) or "Item level -")
            if rec.ench then
                local miss = rec.enchOf - rec.ench
                c.lines[3]:SetText(string.format("Enchanted %d/%d", rec.ench, rec.enchOf) .. (miss > 0 and ("  |cffff9f1c" .. miss .. " missing|r") or ""))
            else c.lines[3]:SetText("Enchanted -") end
            if rec.version then
                c.lines[4]:SetText("TorporSim " .. rec.version .. (rec.old and "  |cffff9f1cask them to update|r" or ""))
            else c.lines[4]:SetText("|cff9aa0a8No TorporSim answer|r") end
            local pp = R.PrepFor and R.PrepFor(rec.guid)
            c.prep:SetText(R.PrepLine(pp) or "|cff9aa0a8Ready check: no durability yet|r")
            local ks = R.PrepKeyItems(pp)
            for k, ic in ipairs(c.keys) do
                local it = ks[k]
                if it then
                    -- ns.Compat.ItemIcon: C_Item.GetItemIconByID first, the global only as fallback (WoW Forever has no global; 4.22.1 audit)
                    local tex = ns.Compat and ns.Compat.ItemIcon and ns.Compat.ItemIcon(it)
                    ic:SetItem(tex); ic:Show()
                else ic:Hide() end
            end
            if rec.state and rec.state ~= "done" then c.lines[1]:SetText(c.lines[1]:GetText() .. "  |cff9aa0a8(" .. rec.state .. ")|r") end
            local x = xpBy[rec.guid]
            c.xp:SetText(x and string.format("Level %.0f, %.0f%% to next", x.level, x.pct) or "")
            c:Show()
        end
        for i = #list + 1, #v.cards do v.cards[i]:Hide() end
    end
    return v
end

---------------------------------------------------------------- Boss debuffs
local function buildDebuffs(f, Th)
    local RD = ns.RaidHelp.Debuffs
    local v = _G.CreateFrame("Frame", nil, f); v:SetPoint("TOPLEFT", 0, -40); v:SetPoint("BOTTOMRIGHT")
    v.note = Th.Text(v, "A thin icon row under your target frame. The game draws each debuff live, in combat too: bright when up, dim when missing.", Th.C.muted)
    v.note:SetPoint("TOPLEFT", PAD, -4); v.note:SetPoint("RIGHT", -PAD, 0); v.note:SetWordWrap(true)
    local function set(k, val) RD.Cfg()[k] = val; pcall(RD.Apply); V.Refresh() end
    v.on = Th.Button(v, "", 150, function() set("on", not RD.Cfg().on) end, true, 22); v.on:SetPoint("TOPLEFT", PAD, -36)
    v.show = Th.Button(v, "", 170, function() local nx = { raid = "group", group = "always", always = "raid" }; set("show", nx[RD.Cfg().show]) end, false, 22)
    v.show:SetPoint("LEFT", v.on, "RIGHT", 8, 0)
    v.flip = Th.Button(v, "", 190, function() set("flipMissing", not RD.Cfg().flipMissing) end, false, 22); v.flip:SetPoint("LEFT", v.show, "RIGHT", 8, 0)
    v.flip.tip = "Missing debuffs bright with a red edge; the ones that are up dimmed"
    local CTK = ns.RaidHelp.CoTank
    v.cotank = Th.Button(v, "", 150, function() CTK.Cfg().on = not CTK.Cfg().on; pcall(CTK.Apply); V.Refresh() end, false, 22)
    v.cotank:SetPoint("LEFT", v.flip, "RIGHT", 8, 0)
    v.cotank.tip = "While you tank: the other tank's health bar and debuffs, click to target (the click is yours; built out of combat)"
    Th.Section(v, "Families", PAD, -70)
    v.fams = {}
    for i, p in ipairs(RD.PICKS) do
        local b = _G.CreateFrame("Button", nil, v)
        b:SetSize(300, 24)
        b:SetPoint("TOPLEFT", PAD + ((i - 1) % 2) * 310, -90 - math.floor((i - 1) / 2) * 28)
        b.icon = Th.Icon(b, 20); b.icon:SetPoint("LEFT", 0, 0)
        for _, fam in ipairs(RD.FAMILIES) do if fam.pick == p[1] then b.icon:SetItem(spellIcon(fam.ids[1])); break end end
        b.text = Th.Text(b, "", Th.C.text); b.text:SetPoint("LEFT", b.icon, "RIGHT", 6, 0); b.text:SetPoint("RIGHT"); b.text:SetWordWrap(false)
        b:SetScript("OnClick", function()
            local c = RD.Cfg()
            local cur = c.families[p[1]]
            if cur == nil then cur = p[3] end
            c.families[p[1]] = not cur
            for _, fam in ipairs(RD.FAMILIES) do if fam.pick == p[1] then c.families[fam.key] = nil end end
            pcall(RD.Apply); V.Refresh()
        end)
        b.pick = p
        v.fams[i] = b
    end
    v.up = Th.Text(v, "", Th.C.text); v.up:SetPoint("TOPLEFT", PAD, -90 - math.ceil(#RD.PICKS / 2) * 28 - 6); v.up:SetPoint("RIGHT", -PAD, 0); v.up:SetWordWrap(true)
    function v.Refresh()
        local c = RD.Cfg()
        v.on:SetText("Debuff row: " .. onOff(c.on))
        v.show:SetText("Show: " .. RD.SHOWS[c.show])
        v.flip:SetText("Highlight missing: " .. onOff(c.flipMissing))
        v.cotank:SetText("Co-tank frame: " .. onOff(ns.RaidHelp.CoTank.Cfg().on))
        for _, b in ipairs(v.fams) do
            local on = c.families[b.pick[1]]
            if on == nil then on = b.pick[3] end
            b.text:SetText((on and "|cff4ade80[on]|r  " or "|cff9aa0a8[off]|r ") .. b.pick[2])
            b.icon:SetAlpha(on and 1 or 0.4)
        end
        local line = RD.UptimeLine()
        if RD.Unavailable() then v.up:SetText("|cffff9f1cNot available on this client: the game's aura display could not be built (see /tsim bug).|r")
        else v.up:SetText(line or "Debuff uptime: shown here after a boss fight (needs the buff presence reader, Settings > Secret readers).") end
    end
    return v
end

---------------------------------------------------------------- Kicks & PI
local function buildKicks(f, Th)
    local RH = ns.RaidHelp
    local K, Q = RH.Kick, RH.Req
    local v = _G.CreateFrame("Frame", nil, f); v:SetPoint("TOPLEFT", 0, -40); v:SetPoint("BOTTOMRIGHT")
    Th.Section(v, "Kick order", PAD, -4)
    v.help = Th.Text(v, "One line per target: \"boss2: Brannoc, Glyn, Maltahl\" (labels boss1-5, add 1-4, focus). An interrupt moves to the next name.", Th.C.muted)
    v.help:SetPoint("TOPLEFT", PAD, -22); v.help:SetPoint("RIGHT", -PAD, 0); v.help:SetWordWrap(true)
    local bg = Th.Panel(v, Th.C.bg, Th.C.border); bg:SetPoint("TOPLEFT", PAD, -52); bg:SetSize(420, 96)
    v.block = editBox(bg, 408, 88, true); v.block:SetPoint("TOPLEFT", 6, -4)
    v.save = Th.Button(v, "Save", 90, function() K.SetBlock(v.block:GetText() or ""); V.Refresh() end, true, 22); v.save:SetPoint("TOPLEFT", bg, "TOPRIGHT", 10, 0)
    v.send = Th.Button(v, "Send to group", 120, function() K.SetBlock(v.block:GetText() or ""); K.Share(); V.Refresh() end, false, 22)
    v.send:SetPoint("TOPLEFT", v.save, "BOTTOMLEFT", 0, -6); v.send.tip = "Raid leader or assistant: everyone's order is replaced (sent after the fight if chat is locked)"
    v.prac = Th.Button(v, "Practice on focus", 140, function() if K.Watching() then K.Stop() else K.Start("focus") end; V.Refresh() end, false, 22)
    v.prac:SetPoint("TOPLEFT", v.send, "BOTTOMLEFT", 0, -6)
    v.kon = Th.Button(v, "", 140, function() local c = RH.Cfg(); c.parts.kick = not RH.PartOn("kick"); V.Refresh() end, false, 22)
    v.kon:SetPoint("TOPLEFT", v.prac, "BOTTOMLEFT", 0, -6)
    v.mine = Th.Text(v, "", Th.C.text); v.mine:SetPoint("TOPLEFT", bg, "BOTTOMLEFT", 0, -6); v.mine:SetPoint("RIGHT", -PAD, 0); v.mine:SetWordWrap(false)

    Th.Section(v, "Power Infusion / Innervate", PAD, -196)
    v.piIcon = Th.Icon(v, 20); v.piIcon:SetPoint("TOPLEFT", PAD, -216); v.piIcon:SetItem(spellIcon(Q.SPELLS.pi.id))
    v.innIcon = Th.Icon(v, 20); v.innIcon:SetPoint("LEFT", v.piIcon, "RIGHT", 4, 0); v.innIcon:SetItem(spellIcon(Q.SPELLS.inn.id))
    v.reqHelp = Th.Text(v, "Your request macros (TS PI ask, TS Inn ask) whisper the player you name. They get a popup only while the spell is ready.", Th.C.muted)
    v.reqHelp:SetPoint("LEFT", v.innIcon, "RIGHT", 8, 0); v.reqHelp:SetPoint("RIGHT", -PAD, 0); v.reqHelp:SetWordWrap(true)
    local rows = {
        { "My priest (PI asks go to)", function(t) Q.SetAsk("priest", t) end, function() return RH.Char().askPriest end },
        { "My druid (Innervate asks go to)", function(t) Q.SetAsk("druid", t) end, function() return RH.Char().askDruid end },
        { "I cast my PI / Innervate on", function(t) Q.SetTarget(Q.MySpell() == Q.SPELLS.inn and "inn" or "pi", t) end,
            function() local c = RH.Char(); return Q.MySpell() == Q.SPELLS.inn and c.innTarget or c.piTarget end },
    }
    v.eds = {}
    for i, r in ipairs(rows) do
        local lab = Th.Text(v, r[1], Th.C.text); lab:SetPoint("TOPLEFT", PAD, -248 - (i - 1) * 28); lab:SetWidth(210)
        local eb = editBox(v, 200, 20); eb:SetPoint("TOPLEFT", PAD + 220, -244 - (i - 1) * 28)
        eb:SetScript("OnEnterPressed", function(self) self:ClearFocus(); local t = (self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", ""); r[2](t ~= "" and t or nil); V.Refresh() end)
        eb.get = r[3]
        v.eds[i] = eb
    end
    v.ron = Th.Button(v, "", 150, function() local c = RH.Cfg(); c.parts.requests = not RH.PartOn("requests"); pcall(Q.Apply); V.Refresh() end, false, 22)
    v.ron:SetPoint("TOPLEFT", PAD + 440, -244)
    -- F212: the cooldown list and the AOE-taunt line are a column of the run window (Tracker), one switch for both
    v.con = Th.Button(v, "", 150, function()
        local on = not RH.PartOn("list")
        local c = RH.Cfg(); c.parts.list, c.parts.taunt = on, on
        if ns.Raid and ns.Raid.Cds then pcall(ns.Raid.Cds.Watch) end
        V.Refresh()
    end, false, 22)
    v.con:SetPoint("TOPLEFT", v.ron, "BOTTOMLEFT", 0, -6)
    v.fon = Th.Button(v, "", 150, function()
        local c = RH.Cfg(); c.parts.feast = not RH.PartOn("feast")
        if ns.Raid and ns.Raid.Cds then pcall(ns.Raid.Cds.Watch) end
        V.Refresh()
    end, false, 22)
    v.fon:SetPoint("TOPLEFT", v.con, "BOTTOMLEFT", 0, -6)
    v.fon.tip = "Who put down a feast or cauldron and about how long is left, in the run window (probe: spell ids still to confirm)"
    v.fsay = Th.Button(v, "Say feast line", 150, function() if ns.Raid and ns.Raid.Feast then pcall(ns.Raid.Feast.Say) end end, false, 22)
    v.fsay:SetPoint("TOPLEFT", v.fon, "BOTTOMLEFT", 0, -6)
    v.fsay.tip = "Says the newest feast or cauldron line in raid chat. Your click only; refused in a fight or while chat is locked"
    v.con.tip = "Raid cooldowns (defensives, externals, taunts, kicks) and the AOE-taunt hold line, in the run window"
    function v.Refresh()
        if not v.block:HasFocus() then v.block:SetText(K.Block() or "") end
        local l = K.MyLine()
        local from = RH.Char().kick
        v.mine:SetText(l and ("Your line: " .. l.unit .. " - " .. table.concat(l.names, ", ") .. (K.Watching() and ("  (next: " .. tostring(K.Next()) .. ")") or ""))
            or ("Your name is on no line yet." .. (type(from) == "table" and from.from and ("  Order from " .. from.from .. ".") or "")))
        v.prac:SetText(K.Watching() and "Stop watching" or "Practice on focus")
        v.kon:SetText("Kick box: " .. onOff(RH.PartOn("kick")))
        if v.send.SetEnabled then v.send:SetEnabled(RH.Lead("player")) end
        for i, eb in ipairs(v.eds) do if not eb:HasFocus() then eb:SetText(eb.get() or "") end; if i == 3 and eb.SetEnabled then eb:SetEnabled(Q.MySpell() ~= nil) end end
        v.ron:SetText("Request popup: " .. onOff(RH.PartOn("requests")))
        v.con:SetText("Cooldown list: " .. onOff(RH.PartOn("list")))
        v.fon:SetText("Feast tracker: " .. onOff(RH.PartOn("feast")))
    end
    return v
end

---------------------------------------------------------------- Blessings: plan grid
local function buildBless(f, Th)
    local B = ns.Blessings
    local v = _G.CreateFrame("Frame", nil, f); v:SetPoint("TOPLEFT", 0, -40); v:SetPoint("BOTTOMRIGHT")
    v.note = Th.Text(v, "", Th.C.muted); v.note:SetPoint("TOPLEFT", PAD, -4); v.note:SetPoint("RIGHT", -PAD, 0); v.note:SetWordWrap(true)
    v.on = Th.Button(v, "", 130, function() local c = B.Cfg(); c.on = not c.on; pcall(B.Apply); V.Refresh() end, true, 22); v.on:SetPoint("TOPLEFT", PAD, -36)
    v.auto = Th.Button(v, "Auto-assign", 110, function()
        local knows, me = {}, pc(_G.UnitGUID, "player")
        local function mine() local k = {}; for _, fam in ipairs(B.FAMILIES) do for _, id in ipairs(B.SINGLE[fam]) do if _G.C_SpellBook and pc(_G.C_SpellBook.IsSpellKnown, id) then k[fam] = true end end end; return k end
        if me then knows[me] = mine() end
        for g, p in pairs(B.Plans()) do local k = {}; for _, fam in pairs(p.plan) do k[fam] = true end; if not next(k) then k = { might = true, wisdom = true, kings = true } end; knows[g] = k end
        local a = me and B.AutoAssign(knows)[me]
        if a then local c = B.Cfg(); for _, cl in ipairs(B.CLASSES) do c.plan[cl] = a[cl] end; c.aura = a.aura; B.Share(); B.Paint() end
        V.Refresh()
    end, false, 22)
    v.auto:SetPoint("LEFT", v.on, "RIGHT", 8, 0); v.auto.tip = "Paladins who know the fewest blessings pick first; each class gets its wish list in order"
    v.free = Th.Button(v, "", 170, function() local c = B.Cfg(); c.free = not c.free; B.Share(); V.Refresh() end, false, 22); v.free:SetPoint("LEFT", v.auto, "RIGHT", 8, 0)
    v.free.tip = "Let any paladin in the group change your column"
    v.heads = {}
    for k = 1, 5 do
        local h = Th.Text(v, "", Th.C.gold); h:SetPoint("TOPLEFT", PAD + 150 + (k - 1) * 122, -70); h:SetWidth(116); h:SetJustifyH("CENTER"); h:SetWordWrap(false)
        v.heads[k] = h
    end
    v.rows = {}
    local NEXT = { might = "wisdom", wisdom = "kings", kings = nil }
    local rowsDef = {}
    for _, cl in ipairs(B.CLASSES) do rowsDef[#rowsDef + 1] = cl end
    rowsDef[#rowsDef + 1] = "AURA"
    for i, cl in ipairs(rowsDef) do
        local y = -88 - (i - 1) * 26
        local r = { cl = cl }
        r.icon = Th.Icon(v, 20); r.icon:SetPoint("TOPLEFT", PAD, y)
        if cl == "AURA" then r.icon:SetItem(spellIcon(465)) else classIcon(r.icon, cl) end
        r.label = Th.Text(v, cl == "AURA" and "Aura" or (cl:sub(1, 1) .. cl:sub(2):lower()), Th.C.text); r.label:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.label:SetWidth(110)
        r.cells = {}
        for k = 1, 5 do
            local b = Th.Button(v, "", 116, nil, false, 22)
            b:SetPoint("TOPLEFT", PAD + 150 + (k - 1) * 122, y + 1)
            b.ic = b:CreateTexture(nil, "OVERLAY"); b.ic:SetSize(16, 16); b.ic:SetPoint("LEFT", 4, 0)
            r.cells[k] = b
        end
        r.cells[1]:SetScript("OnClick", function()
            local c = B.Cfg()
            if cl == "AURA" then
                local idx = 0
                for j, a in ipairs(B.AURAS) do if a == c.aura then idx = j end end
                c.aura = B.AURAS[idx + 1]; B.Share()
            else
                local cur = c.plan[cl]
                B.SetPlan(cl, cur == nil and "might" or NEXT[cur])
            end
            V.Refresh()
        end)
        v.rows[i] = r
    end
    function v.Refresh()
        local c = B.Cfg()
        local pal = B.IsPaladin()
        v.note:SetText(pal and "Your column: click a cell to cycle Might, Wisdom, Kings, none. The plan goes to the group's paladins out of combat; the bless bar sits under the minimap."
            or "Paladins plan who blesses which class here. Forever has Might, Wisdom and Kings (no Light or Salvation). You see the group's paladins' plans.")
        v.on:SetText("Bless bar: " .. onOff(c.on)); if v.on.SetEnabled then v.on:SetEnabled(pal) end
        v.free:SetText("Free assignment: " .. onOff(c.free)); if v.free.SetEnabled then v.free:SetEnabled(pal) end
        if v.auto.SetEnabled then v.auto:SetEnabled(pal) end
        local cols = {}
        if pal then cols[1] = { name = "You", plan = c.plan, aura = c.aura, mine = true } end
        local others = {}
        for _, p in pairs(B.Plans()) do others[#others + 1] = p end
        table.sort(others, function(a, b) return tostring(a.name) < tostring(b.name) end)
        for _, p in ipairs(others) do if #cols < 5 then cols[#cols + 1] = { name = p.name, plan = p.plan, aura = p.aura } end end
        for k, h in ipairs(v.heads) do
            local col = cols[k]
            h:SetText(col and tostring(col.name) or (k == 1 and "No paladin plans yet" or ""))
        end
        for _, r in ipairs(v.rows) do
            for k, b in ipairs(r.cells) do
                local col = cols[k]
                if col then
                    local fam = r.cl == "AURA" and col.aura or col.plan[r.cl]
                    local label = r.cl == "AURA" and (fam and (fam:sub(1, 1):upper() .. fam:sub(2)) or "-") or (fam and B.NAMES[fam] or "-")
                    b:SetText("     " .. label)
                    if fam and r.cl ~= "AURA" then b.ic:SetTexture(spellIcon(B.SINGLE[fam][1])); b.ic:Show() else b.ic:Hide() end
                    if b.SetEnabled then b:SetEnabled(col.mine and true or false) end
                    b:Show()
                else b:Hide() end
            end
        end
    end
    return v
end

---------------------------------------------------------------- page
function V.Build(parent)
    local Th = ns.Theme
    if not (_G.CreateFrame and Th and ns.RaidHelp and ns.Raid and ns.Blessings) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    V.f = f
    f.tabs, f.views = {}, {}
    for i, t in ipairs(VIEWS) do
        local b = Th.Button(f, L[t[2]], 130, function() ui().view = t[1]; V.Refresh() end, false, 22)
        b:SetPoint("TOPLEFT", PAD + (i - 1) * 134, -PAD)
        f.tabs[t[1]] = b
    end
    f.views.group = buildGroup(f, Th)
    f.views.debuffs = buildDebuffs(f, Th)
    f.views.kicks = buildKicks(f, Th)
    f.views.bless = buildBless(f, Th)
    ns.Raid.OnCards = function() if f:IsShown() then V.Refresh() end end
    ns.Raid.BoardShown = function() local g = f.views.group; return not g.IsVisible or g:IsVisible() and true or false end
    V.Refresh()
    return f
end
function V.Refresh()
    local f = V.f
    if not f then return end
    local cur = ui().view
    if not f.views[cur] then cur = "group" end
    for k, view in pairs(f.views) do
        if k == cur then view:Show(); pcall(view.Refresh) else view:Hide() end
        local b = f.tabs[k]
        if b and b.SetBackdropBorderColor then local c = k == cur and ns.Theme.C.gold or ns.Theme.C.border; b:SetBackdropBorderColor(c[1], c[2], c[3], 1) end
    end
end
-- John's raid.inspect_group (Tools.lua): switch to the Group view
function V.ShowGroup() ui().view = "group"; V.Refresh() end

local U = ns.UI
if U and U.AddTab then
    U.AddTab("raid", L["Raid tools"], function(pane) V.Build(pane) end, function() V.Refresh() end)
end

return V
