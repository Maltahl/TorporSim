-- TorporSim: dialogue pane (F328). Quest and gossip text in one pane that replaces GossipFrame and QuestFrame visually, through the
-- swap helper (F306, mode "cover": alpha 0 + our mouse shield; theirs is never hidden, its OnHide ends the conversation). Number keys
-- pick the rows (gossip options and quests; a reward choice), 1 accepts / continues / completes, 2 declines or closes, 0 completes
-- when a reward choice has to be picked first. Keys work out of combat only and never with Shift / Ctrl / Alt held; every other key
-- passes through to the game. Nothing is ever accepted, completed or picked from an event: only the player's key press or click does
-- (F272 quest automation stays its own thing, it runs on the same events). A reward choice is never taken for the player.
-- "Blizzard's window" on the pane and "Use Blizzard's ..." in Settings > Windows switch back (TorporSimDB.swap, both frames together).
-- TorporSimDB.dialogue = { pos = {left, top}, keys = true }. Dialogue text is read from the API and drawn, never stored or sent.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local D = { kind = nil, picked = nil }
ns.Dialogue = D
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent

-- QuestFrame (not GossipFrame) shows QUEST_GREETING, so a greeting belongs to the quest registration
D.KEYS = { gossip = "dialogue_gossip", greeting = "dialogue_quest", detail = "dialogue_quest", progress = "dialogue_quest", complete = "dialogue_quest" }
D.W, D.H, D.MAXROWS = 400, 400, 9

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function str(v) v = NS(v); return type(v) == "string" and v ~= "" and v or nil end
local function num(v) v = NS(v); return type(v) == "number" and v or nil end
local function combat() return pc(_G.InCombatLockdown) and true or false end
local function flag(v) v = NS(v); return v and true or false end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.dialogue) ~= "table" then d.dialogue = {} end
    if type(d.dialogue.keys) ~= "boolean" then d.dialogue.keys = true end
    return d.dialogue
end
local function T() return ns.Theme end

---------------------------------------------------------------- settings
function D.On() return not (ns.Swap and ns.Swap.UseBlizzard("dialogue_gossip") and ns.Swap.UseBlizzard("dialogue_quest")) end
function D.SetUseBlizzard(v)
    if not ns.Swap then return false end
    ns.Swap.SetUseBlizzard("dialogue_gossip", v and true or false)
    ns.Swap.SetUseBlizzard("dialogue_quest", v and true or false)
    return true
end
function D.Keys() return db().keys end
function D.SetKeys(v) db().keys = v and true or false; return true end

---------------------------------------------------------------- model (reads the live API)
local function gossipRows(rows)
    local G = _G.C_GossipInfo
    if not G then return end
    for _, q in ipairs(pc(G.GetActiveQuests) or {}) do
        local id = type(q) == "table" and num(q.questID)
        if id and flag(q.isComplete) then
            rows[#rows + 1] = { label = str(q.title) or L["Quest"], sub = L["Ready to hand in"], icon = "Interface\\Icons\\INV_Misc_QuestionMark", act = function() pc(G.SelectActiveQuest, id) end }
        end
    end
    for _, q in ipairs(pc(G.GetAvailableQuests) or {}) do
        local id = type(q) == "table" and num(q.questID)
        if id then
            rows[#rows + 1] = { label = str(q.title) or L["Quest"], sub = L["New quest"], icon = "Interface\\Icons\\INV_Misc_Note_01", act = function() pc(G.SelectAvailableQuest, id) end }
        end
    end
    for _, q in ipairs(pc(G.GetActiveQuests) or {}) do
        local id = type(q) == "table" and num(q.questID)
        if id and not flag(q.isComplete) then
            rows[#rows + 1] = { label = str(q.title) or L["Quest"], sub = L["In progress"], icon = "Interface\\Icons\\INV_Misc_Note_02", act = function() pc(G.SelectActiveQuest, id) end }
        end
    end
    for _, o in ipairs(pc(G.GetOptions) or {}) do
        local id = type(o) == "table" and num(o.gossipOptionID)
        if id then rows[#rows + 1] = { label = str(o.name) or "?", icon = num(o.icon) or "Interface\\Icons\\INV_Misc_Book_09", act = function() pc(G.SelectOption, id) end } end
    end
end

local function greetingRows(rows)
    for i = 1, num(pc(_G.GetNumActiveQuests)) or 0 do
        local title, done = pc(_G.GetActiveTitle, i)
        if flag(done) then rows[#rows + 1] = { label = str(title) or L["Quest"], sub = L["Ready to hand in"], icon = "Interface\\Icons\\INV_Misc_QuestionMark", act = function() pc(_G.SelectActiveQuest, i) end } end
    end
    for i = 1, num(pc(_G.GetNumAvailableQuests)) or 0 do
        local title = pc(_G.GetAvailableTitle, i)
        rows[#rows + 1] = { label = str(title) or L["Quest"], sub = L["New quest"], icon = "Interface\\Icons\\INV_Misc_Note_01", act = function() pc(_G.SelectAvailableQuest, i) end }
    end
    for i = 1, num(pc(_G.GetNumActiveQuests)) or 0 do
        local title, done = pc(_G.GetActiveTitle, i)
        if not flag(done) then rows[#rows + 1] = { label = str(title) or L["Quest"], sub = L["In progress"], icon = "Interface\\Icons\\INV_Misc_Note_02", act = function() pc(_G.SelectActiveQuest, i) end } end
    end
end

local function itemOf(link)
    link = str(link)
    if not link then return nil end
    local ok, id = pcall(function() return link:match("item:([0-9]+)") end)
    return ok and tonumber(id) or nil
end
local function closeQuest() pc(_G.CloseQuest) end

-- kind: "gossip" | "greeting" | "detail" | "progress" | "complete" -> { kind, title, body, rows, primary, secondary, primaryKey, money, xp }
function D.Model(kind)
    local m = { kind = kind, rows = {}, primaryKey = "1" }
    if kind == "gossip" then
        m.title = str(pc(_G.UnitName, "npc")) or L["Dialogue"]
        m.body = str(pc(_G.C_GossipInfo and _G.C_GossipInfo.GetText)) or ""
        gossipRows(m.rows)
    elseif kind == "greeting" then
        m.title = str(pc(_G.UnitName, "npc")) or L["Dialogue"]
        m.body = str(pc(_G.GetGreetingText)) or ""
        greetingRows(m.rows)
    else
        m.title = str(pc(_G.GetTitleText)) or L["Quest"]
        if kind == "detail" then
            local text, obj = str(pc(_G.GetQuestText)), str(pc(_G.GetObjectiveText))
            m.body = (text or "") .. (obj and ((text and "\n\n" or "") .. obj) or "")
            m.primary = { label = L["Accept"], act = function() pc(_G.AcceptQuest) end }
            m.secondary = { label = L["Decline"], act = function() pc(_G.DeclineQuest) end }
        elseif kind == "progress" then
            m.body = str(pc(_G.GetProgressText)) or ""
            local ok = pc(_G.IsQuestCompletable) and true or false
            m.primary = { label = L["Continue"], disabled = not ok, act = function() if ok then pc(_G.CompleteQuest) end end }
            m.secondary = { label = L["Close"], act = closeQuest }
        else -- complete
            m.body = str(pc(_G.GetRewardText)) or ""
            local n = num(pc(_G.GetNumQuestChoices)) or 0
            m.choices = n
            for i = 1, n do
                local name, tex, _, q = pc(_G.GetQuestItemInfo, "choice", i)
                local link = str(pc(_G.GetQuestItemLink, "choice", i))
                tex = NS(tex)
                if type(tex) ~= "number" and type(tex) ~= "string" then tex = nil end
                m.rows[#m.rows + 1] = { label = str(name) or "?", icon = tex, quality = num(q), item = itemOf(link), choice = i, selectable = n > 1,
                    picked = D.picked == i and i <= n, sub = n > 1 and L["Reward choice"] or L["Reward"],
                    act = n > 1 and function() D.picked = i end or nil }
            end
            m.money, m.xp = num(pc(_G.GetRewardMoney)), num(pc(_G.GetRewardXP))
            local pick = n <= 1 and n or D.picked
            if n > 1 and not (type(pick) == "number" and pick >= 1 and pick <= n) then pick = nil end
            m.primary = { label = L["Complete"], disabled = pick == nil, act = function()
                -- validated again against the live choices at press time: a stale pick is never sent
                local cnt = num(pc(_G.GetNumQuestChoices)) or 0
                local pk = cnt <= 1 and cnt or D.picked
                if type(pk) == "number" and pk >= 0 and pk <= cnt and (cnt <= 1 or pk >= 1) then pc(_G.GetQuestReward, pk) end
            end }
            if n > 1 then m.primaryKey = "0" else m.secondary = { label = L["Close"], act = closeQuest } end
        end
        if kind == "detail" or kind == "progress" then m.secondaryKey = "2" end
        if kind == "complete" and (m.choices or 0) <= 1 then m.secondaryKey = "2" end
    end
    local k = 0
    for _, r in ipairs(m.rows) do
        if r.act and k < D.MAXROWS then k = k + 1; r.key = k end
    end
    return m
end

---------------------------------------------------------------- window
local win, rowsUI = nil, {}
local ROW_H = 28

local function body(f, m)
    f.title:SetText(m.title or "")
    f.body:SetText(m.body or "")
    f.scroll:SetVerticalScroll(0)
    local h = (f.body.GetStringHeight and f.body:GetStringHeight()) or 60
    f.bodyChild:SetHeight(math.max(h + 4, 20))
end

local function draw()
    local f, m = win, D.model
    if not f or not m then return end
    body(f, m)
    local Tm = T()
    for i, ui in ipairs(rowsUI) do
        local r = m.rows[i]
        if r then
            ui.data = r
            ui:Show()
            local key = r.key and ("[" .. r.key .. "] ") or ""
            local nm = r.label
            if r.quality and Tm and Tm.QualityColor then nm = Tm.Hex(Tm.QualityColor(r.quality), r.label) end
            ui.name:SetText(key .. nm)
            ui.sub:SetText(r.sub or "")
            ui.icon:SetShown(r.icon ~= nil)
            if r.icon then ui.icon:SetItem(r.icon, r.quality) end
            ui.bg:SetShown(r.picked and true or false)
        else ui:Hide(); ui.data = nil end
    end
    local extra = {}
    if m.xp and m.xp > 0 then extra[#extra + 1] = string.format("%.0f XP", m.xp) end
    if m.money and m.money > 0 and Tm then extra[#extra + 1] = Tm.Coin(m.money) end
    f.extra:SetText(table.concat(extra, "   "))
    local p, s = m.primary, m.secondary
    f.primary:SetShown(p ~= nil)
    if p then
        f.primary:SetText(p.label .. (m.primaryKey and ("  [" .. m.primaryKey .. "]") or ""))
        if p.disabled then f.primary:Disable() else f.primary:Enable() end
    end
    f.secondary:SetShown(s ~= nil)
    if s then f.secondary:SetText(s.label .. (m.secondaryKey and ("  [" .. m.secondaryKey .. "]") or "")) end
end

function D.Refresh(kind)
    if kind and kind ~= D.kind then D.kind = kind; D.picked = nil end
    if not D.kind then return end
    D.activeKey = D.KEYS[D.kind]
    D.model = D.Model(D.kind)
    if win then draw() end
end

-- the model rows by key; "0" and the secondary key are the buttons
local function byKey(k)
    local m = D.model
    if not m then return nil end
    if k == m.primaryKey and m.primary then return m.primary end
    if k == m.secondaryKey and m.secondary then return m.secondary end
    if k:match("^[1-9]$") then
        for _, r in ipairs(m.rows) do if r.key == tonumber(k) then return r end end
    end
end
local function press(a)
    if not a or a.disabled or not a.act or combat() then return end -- keys, rows and buttons alike: nothing in combat
    a.act()
    if D.kind == "complete" then D.Refresh() end -- a pick repaints; a taken reward ends with QUEST_FINISHED
end
D.Press = press

-- the propagate flag is read by the client after OnKeyDown returns: false only for the consumed key, true again a frame later
local function restore() if win then pcall(win.SetPropagateKeyboardInput, win, true) end end
local function later()
    local C = _G.C_Timer
    if C and C.After then pcall(C.After, 0, restore) else restore() end
end
local lastKey, lastT
local REPEAT = 0.3

local function modifier()
    return (pc(_G.IsShiftKeyDown) or pc(_G.IsControlKeyDown) or pc(_G.IsAltKeyDown)) and true or false
end

local function build()
    local Tm = T()
    local f = Tm.Panel(_G.UIParent, Tm.C.bg, Tm.C.border)
    _G.TorporSimDialogue = f
    f:SetSize(D.W, D.H); f:SetFrameStrata("HIGH"); f:SetClampedToScreen(true)
    local p = db().pos
    if type(p) == "table" and p[1] then f:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", p[1], p[2]) else f:SetPoint("TOPLEFT", 16, -116) end
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); db().pos = { self:GetLeft(), self:GetTop() } end)
    f.title = Tm.Heading(f, "", 14); f.title:SetPoint("TOPLEFT", 12, -12); f.title:SetWidth(D.W - 170)
    f.close = Tm.Button(f, "x", 22, function() f:Hide() end); f.close:SetPoint("TOPRIGHT", -8, -8); f.close.tip = L["Close (ends the conversation)"]
    f.switch = Tm.Button(f, L["Blizzard's window"], 120, function()
        local key = D.activeKey or D.KEYS[D.kind or "gossip"]
        if ns.Swap and key then ns.Swap.Switch(key) end
    end)
    f.switch:SetPoint("RIGHT", f.close, "LEFT", -6, 0); f.switch.tip = L["Open the game's dialogue window instead (this visit only)"]
    local sf = _G.CreateFrame("ScrollFrame", nil, f)
    sf:SetPoint("TOPLEFT", 12, -44); sf:SetSize(D.W - 24, 120)
    local child = _G.CreateFrame("Frame", nil, sf)
    child:SetSize(D.W - 24, 120); sf:SetScrollChild(child)
    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(self, d) self:SetVerticalScroll(math.max(0, self:GetVerticalScroll() - d * 24)) end)
    f.scroll, f.bodyChild = sf, child
    f.body = Tm.Text(child, "", Tm.C.text, true); f.body:SetPoint("TOPLEFT", 0, 0); f.body:SetWidth(D.W - 32); f.body:SetWordWrap(true)
    f.extra = Tm.Text(f, "", Tm.C.gold); f.extra:SetPoint("BOTTOMLEFT", 14, 44)
    for i = 1, D.MAXROWS + 3 do
        local r = Tm.Row(f, ROW_H)
        r:SetPoint("TOPLEFT", 8, -172 - (i - 1) * ROW_H); r:SetPoint("RIGHT", f, "RIGHT", -8, 0)
        r.icon:SetSize(22, 22); r.name:SetWidth(D.W - 170); r.val:Hide()
        r.sub:ClearAllPoints(); r.sub:SetPoint("RIGHT", -8, 0); r.sub:SetWidth(100)
        r:SetScript("OnClick", function(self) if self.data and not combat() then press(self.data) end end)
        r:Hide()
        rowsUI[i] = r
    end
    f.primary = Tm.Button(f, "", 150, function() press(D.model and D.model.primary) end, true, 26); f.primary:SetPoint("BOTTOMRIGHT", -12, 10)
    f.secondary = Tm.Button(f, "", 120, function() press(D.model and D.model.secondary) end, false, 26); f.secondary:SetPoint("RIGHT", f.primary, "LEFT", -8, 0)
    -- Escape (and arming the keyboard) from the theme helper; our handler runs first for the number keys
    Tm.EscClose(f)
    local esc = f:GetScript("OnKeyDown")
    f:SetScript("OnKeyDown", function(self, k)
        if k ~= "ESCAPE" and db().keys and not combat() and not modifier() then
            local a = byKey(tostring(k))
            if a then
                self:SetPropagateKeyboardInput(false)
                local now = num(pc(_G.GetTime))
                local rep = now and lastKey == k and lastT and now - lastT < REPEAT
                lastKey, lastT = k, now
                if not rep then press(a) end -- auto-repeat of a held key is eaten, not acted on again
                later()
                return
            end
        end
        self:SetPropagateKeyboardInput(true) -- every other key goes on to the game (also in combat: never left false)
        if esc then esc(self, k) end
    end)
    f:HookScript("OnShow", function() lastKey, lastT = nil, nil; restore() end)
    f:SetScript("OnHide", function()
        later()
        if D.swapping then return end
        D.End()
        if ns.Swap and D.activeKey then ns.Swap.Restore(D.activeKey) end
        D.kind, D.model, D.picked, D.activeKey = nil, nil, nil, nil
    end)
    win = f
    return f
end

-- ends the NPC conversation (our own close path); the game's frame then hides itself
function D.End()
    if D.kind == "gossip" or D.kind == "greeting" then
        local G = _G.C_GossipInfo
        if D.kind == "gossip" and G and G.CloseGossip then pc(G.CloseGossip) elseif D.kind == "greeting" then closeQuest() else pc(_G.CloseGossip) end
    elseif D.kind then closeQuest() end
end

-- what the API shows now: the event-set hint wins only while its text is really there
local function has(kind)
    local G = _G.C_GossipInfo
    if kind == "gossip" then
        if not G then return false end
        return str(pc(G.GetText)) ~= nil or #(pc(G.GetOptions) or {}) > 0 or #(pc(G.GetAvailableQuests) or {}) > 0 or #(pc(G.GetActiveQuests) or {}) > 0
    elseif kind == "greeting" then
        return str(pc(_G.GetGreetingText)) ~= nil or (num(pc(_G.GetNumActiveQuests)) or 0) > 0 or (num(pc(_G.GetNumAvailableQuests)) or 0) > 0
    elseif kind == "detail" then return str(pc(_G.GetQuestText)) ~= nil
    elseif kind == "progress" then return str(pc(_G.GetProgressText)) ~= nil
    elseif kind == "complete" then return str(pc(_G.GetRewardText)) ~= nil end
    return false
end
local GROUP = { dialogue_gossip = { "gossip" }, dialogue_quest = { "detail", "progress", "complete", "greeting" } }
function D.Derive(hint, key)
    if hint and has(hint) then return hint end
    for _, k in ipairs(GROUP[key or D.KEYS[hint or ""] or ""] or {}) do if has(k) then return k end end
    return hint
end

function D.Open(kind)
    if not _G.CreateFrame or not T() then return end
    if not win then build() end
    if not win:IsShown() then D.picked = nil end
    D.Refresh(D.Derive(kind, D.KEYS[kind or ""]))
    win:Show()
    draw()
end
-- does the shown kind belong to the closing key (or kind)? greeting is shown by QuestFrame but also closed by GOSSIP_CLOSED
local BELONGS = { dialogue_gossip = { gossip = true, greeting = true }, dialogue_quest = { detail = true, progress = true, complete = true, greeting = true } }
local function belongs(arg)
    local set = BELONGS[arg] or BELONGS[D.KEYS[arg] or ""]
    if arg == "greeting" then set = BELONGS.dialogue_gossip end
    return set and D.kind and set[D.kind] or false
end
-- the swap helper (switch to Blizzard's) or a game event closes ours: not our own close path. A no-op unless the shown kind is theirs.
function D.Close(keyOrKind)
    if not win then return end
    if keyOrKind ~= nil and not belongs(keyOrKind) then return end
    D.swapping = true; win:Hide(); D.swapping = false
    D.kind, D.model, D.picked, D.activeKey = nil, nil, nil, nil
    D.gossipKind, D.questKind = nil, nil
    return true
end
function D.IsShown() return win ~= nil and win:IsShown() end

---------------------------------------------------------------- swap registration and events
if ns.Swap and ns.Swap.Register then
    ns.Swap.Register("dialogue_gossip", { frame = "GossipFrame", label = L["gossip window"], mode = "cover",
        show = function() D.Open(D.gossipKind or "gossip") end, hide = function() D.Close("dialogue_gossip") end })
    ns.Swap.Register("dialogue_quest", { frame = "QuestFrame", label = L["quest window"], mode = "cover",
        show = function() D.Open(D.questKind or "detail") end, hide = function() D.Close("dialogue_quest") end })
end

local EV = {
    GOSSIP_SHOW = function() D.gossipKind = "gossip"; if D.IsShown() then D.Refresh("gossip") end end,
    QUEST_GREETING = function() D.questKind = "greeting"; D.picked = nil; if D.IsShown() then D.Refresh("greeting") end end,
    QUEST_DETAIL = function() D.questKind = "detail"; D.picked = nil; if D.IsShown() then D.Refresh("detail") end end,
    QUEST_PROGRESS = function() D.questKind = "progress"; D.picked = nil; if D.IsShown() then D.Refresh("progress") end end,
    QUEST_COMPLETE = function() D.questKind = "complete"; D.picked = nil; if D.IsShown() then D.Refresh("complete") end end,
    QUEST_ITEM_UPDATE = function() if D.IsShown() then D.Refresh() end end,
    GOSSIP_CLOSED = function() D.gossipKind = nil; D.Close("dialogue_gossip") end,
    QUEST_FINISHED = function() D.questKind = nil; D.Close("dialogue_quest") end,
    -- combat: the keys and buttons are off, so the pane steps aside and Blizzard's window is back
    PLAYER_REGEN_DISABLED = function()
        restore()
        if D.IsShown() then
            local key = D.activeKey
            D.Close()
            if ns.Swap and key then ns.Swap.Restore(key) end
            restore()
        end
    end,
}
D.events = EV
if _G.CreateFrame then
    pcall(function()
        local ev = _G.CreateFrame("Frame")
        for e in pairs(EV) do pcall(ev.RegisterEvent, ev, e) end
        ev:SetScript("OnEvent", function(_, e, ...) local h = EV[e]; if h then pcall(h, ...) end end)
    end)
end

---------------------------------------------------------------- John tools (F300): settings only; never an option pick, accept or hand-in
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("dialogue.status", { kind = "read", desc = "TorporSim dialogue pane: on (replaces the game's gossip and quest windows), number keys, open now",
        returns = "{ on, keys, open }",
        run = function() return { on = D.On(), keys = D.Keys(), open = D.IsShown() } end })
    Tools.Register("dialogue.set_on", { kind = "action", desc = "Use the TorporSim dialogue pane (on) or the game's own gossip and quest windows (off)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return D.SetUseBlizzard(not a.on) end })
    Tools.Register("dialogue.set_keys", { kind = "action", desc = "Number keys pick rows in the dialogue pane (out of combat only)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return D.SetKeys(a.on) end })
end

return D
