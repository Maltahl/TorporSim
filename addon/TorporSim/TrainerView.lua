-- TorporSim: our trainer plan inside the class trainer window (F311, owner decision 2026-12-11 window audit; spec trainer-planner.md 4.2/4.7,
-- our own design, clean room). Instead of a copy on the Levelling page, the stock ClassTrainerFrame rows get a small mark each (planned now,
-- next two levels, skipped, bars on a low rank) and a strip above the frame sums the cost and says if you can afford it. A toggle goes back:
-- off = marks gone and the Levelling page shows its own copy again.
-- Forever's frame is not known yet, so everything is probed and nil-safe: frame by name, update function by name (hooksecurefunc only, never
-- replaced), rows by name pattern, service index by the row's id. Nothing found = quiet no-op (the Levelling copy stays). Our marks are our own
-- frames, children of ours; the Blizzard frame is never hidden, written to, or given a script. Probe result: V.Probe(), tool trainer.probe.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local V = {}
ns.TrainerView = V

V.FRAME = "ClassTrainerFrame"
V.UPDATE_FNS = { "ClassTrainerFrame_Update" } -- probe list: every one that exists as a function is post-hooked
-- Forever (Blizzard_TrainerUI/Mainline): rows live in f.ScrollBox (unnamed, pooled, re-initialised on scroll by this function)
V.ROW_INIT_FN = "ClassTrainerFrame_InitServiceButton"
V.ROW_PATTERNS = { "ClassTrainerSkill", "ClassTrainerFrameSkillButton", "ClassTrainerScrollFrameButton" } -- probe list, 1..MAX_ROWS each
V.MAX_ROWS = 25
V.TIP_MAX = 8

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function coin(c) local T = ns.Theme; return T and T.Coin and T.Coin(c) or string.format("%.0f", tonumber(c) or 0) end

local function sv()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.trainerView) ~= "table" then d.trainerView = {} end
    return d.trainerView
end
local function plan()
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then c = {}; _G.TorporSimCharDB = c end
    if type(c.trainerPlan) ~= "table" then c.trainerPlan = {} end
    if type(c.trainerPlan.ignore) ~= "table" then c.trainerPlan.ignore = {} end
    return c.trainerPlan
end

function V.Enabled() return sv().off ~= true end
function V.SetEnabled(on)
    sv().off = (on == false) or nil
    V.Refresh()
    if ns.Where and ns.Where.Refresh then pcall(ns.Where.Refresh) end
    return true
end
function V.IsSkipped(id) return id ~= nil and plan().ignore[id] == true end
function V.Skip(id, on)
    id = tonumber(id)
    if not id then return false end
    plan().ignore[id] = on and true or nil
    V.Refresh()
    return true
end

-- the plan for the open class trainer -> { rows = { [serviceIndex] = { kind = planned|next|skip, down = true?, id, cost, name } },
--   planned = {n, cost}, next = {n, cost}, skipped = n, down = n, short = copper still missing for planned + next }
-- o = { level, money } (tests); services come from Log.TrainerServices (the one trainer scan)
function V.Build(o)
    o = o or {}
    local lv = tonumber(o.level) or tonumber(pc(_G.UnitLevel, "player")) or 1
    local money = tonumber(o.money) or tonumber(pc(_G.GetMoney)) or 0
    local p = { rows = {}, planned = { n = 0, cost = 0 }, next = { n = 0, cost = 0 }, skipped = 0, down = 0, level = lv }
    local Lg = ns.Log
    local all = V.scan
    if V.dirty or not all then -- one scan per trainer event: the update hook fires on every scroll (spec 5: coalesced, never per frame)
        all = nil
        if Lg and Lg.TrainerServices and not pc(_G.IsTradeskillTrainer) then local _, a = pc(Lg.TrainerServices); all = a end
        V.scan, V.dirty = all or {}, false
        all = V.scan
    end
    local low = {}
    local Tr = ns.DownRank
    for _, r in ipairs(Tr and Tr.Stale and Tr.Stale() or {}) do if type(r.name) == "string" then low[r.name] = true end end
    for _, s in ipairs(all or {}) do
        local kind
        if s.state ~= "used" then
            local l = tonumber(s.level) or 0
            if l <= lv and s.state == "available" then kind = "planned" elseif l > lv and l <= lv + 2 then kind = "next" end
            if kind and V.IsSkipped(s.spellId) then kind = "skip" end
        end
        if kind and s.index then
            local row = { kind = kind, id = s.spellId, cost = tonumber(s.cost) or 0, name = s.name, rank = s.rank, level = s.level }
            if low[s.name] then row.down = true; p.down = p.down + 1 end
            p.rows[s.index] = row
            if kind == "skip" then p.skipped = p.skipped + 1
            else p[kind].n, p[kind].cost = p[kind].n + 1, p[kind].cost + row.cost end
        end
    end
    p.short = math.max(0, p.planned.cost + p.next.cost - money)
    return p
end

function V.SummaryText(p)
    if p.planned.n + p.next.n + p.skipped == 0 then return "Train plan: nothing to learn in the next 2 levels" end
    local t = string.format("Train plan: %.0f planned %s, %.0f next %s", p.planned.n, coin(p.planned.cost), p.next.n, coin(p.next.cost))
    if p.skipped > 0 then t = t .. string.format(", %.0f skipped", p.skipped) end
    if p.down > 0 then t = t .. string.format(", %.0f on a low bar rank", p.down) end
    local need = p.planned.cost + p.next.cost
    if need > 0 then t = t .. (p.short > 0 and (". Short by " .. coin(p.short)) or ". You can afford it") end
    return t
end

---------------------------------------------------------------- frame side (all probed)
local state = { hooked = {}, marks = {}, byIndex = {}, rows = {} }
V.state = state
local MARK_TEXT = { planned = "Plan", next = "Next", skip = "Skip" }
local MARK_COLOR = { planned = "|cff40D040", next = "|cffF0B938", skip = "|cff909090" }

local function frame() local f = _G[V.FRAME]; return type(f) == "table" and f or nil end

local function findRows()
    local f = frame()
    local sb = f and f.ScrollBox
    if type(sb) == "table" and type(sb.ForEachFrame) == "function" then
        local out = {}
        pc(sb.ForEachFrame, sb, function(r) out[#out + 1] = r end)
        if #out > 0 then return out, "ScrollBox" end
    end
    for _, pat in ipairs(V.ROW_PATTERNS) do
        local out = {}
        for i = 1, V.MAX_ROWS do
            local r = _G[pat .. i]
            if type(r) == "table" then out[#out + 1] = r end
        end
        if #out > 0 then return out, pat end
    end
    return {}
end

-- the service index a visible row stands for: its id, else the scroll offset + its place
local function indexOf(row, place)
    if type(row.GetElementData) == "function" then -- a ScrollBox row: its node's data (Blizzard's own InitServiceButton reads it so)
        local d = pc(row.GetElementData, row)
        d = type(d) == "table" and (type(d.data) == "table" and d.data or d) or nil
        return d and tonumber(d.skillIndex) -- nil: a category header row
    end
    local id = tonumber(pc(row.GetID, row))
    if id and id > 0 then return id end
    local off = 0
    local F = _G.FauxScrollFrame_GetOffset
    local sf = _G.ClassTrainerListScrollFrame
    if type(F) == "function" and type(sf) == "table" then off = tonumber(pc(F, sf)) or 0 end
    return off + place
end

local function ensureOverlay()
    if state.strip then return state.strip end
    local f = frame()
    if not f or type(_G.CreateFrame) ~= "function" then return nil end
    local ok, o = pcall(_G.CreateFrame, "Frame", nil, f)
    if not ok or not o then return nil end
    local fs = o:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 8, 4)
    fs:SetJustifyH("LEFT")
    if fs.SetWidth then fs:SetWidth(math.max(160, (tonumber(pc(f.GetWidth, f)) or 340) - 90)) end
    local T = ns.Theme
    local b = T and T.Button and T.Button(o, "Plan: on", 60, function() V.SetEnabled(not V.Enabled()) end, false, 18)
    if b then b:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", -8, 2) end
    state.strip = { frame = o, text = fs, btn = b }
    return state.strip
end

local function markFor(row)
    local m = state.marks[row]
    if m then return m end
    local ok, b = pcall(_G.CreateFrame, "Button", nil, state.strip.frame)
    if not ok or not b then return nil end
    b:SetSize(44, 14)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("CENTER")
    b.label = fs
    if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    b:SetScript("OnClick", function(self, mouse) if mouse == "RightButton" and self.spellId then V.Skip(self.spellId, not V.IsSkipped(self.spellId)) end end)
    b:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if not G or not self.tip then return end
        G:SetOwner(self, "ANCHOR_LEFT"); G:SetText(self.tip); G:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    b:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    state.marks[row] = b
    return b
end

function V.MarkFor(index) return state.byIndex[index] end
function V.Strip() return state.strip end

function V.Refresh()
    local f = frame()
    if not f or not state.strip then return end
    local on = V.Enabled() and not pc(_G.IsTradeskillTrainer) and pc(f.IsShown, f) ~= false
    state.byIndex = {}
    -- the strip's own toggle stays reachable while the trainer shows (to switch the plan on again); only marks and text go when off
    local shown = not pc(_G.IsTradeskillTrainer) and pc(f.IsShown, f) ~= false
    state.strip.frame[shown and "Show" or "Hide"](state.strip.frame)
    if state.strip.btn then state.strip.btn:SetText(V.Enabled() and "Plan: on" or "Plan: off") end
    state.strip.text:SetText("")
    local p = (on and V.Build()) or nil
    if p then state.strip.text:SetText(V.SummaryText(p)) end
    local rows = findRows()
    state.rows = rows
    -- a ScrollBox releases rows when the list shrinks: marks of rows no longer listed go (they hang on the strip, not the row)
    local listed = {}
    for _, row in ipairs(rows) do listed[row] = true end
    for row, m in pairs(state.marks) do if not listed[row] then m.kind, m.spellId = nil, nil; m:Hide() end end
    for place, row in ipairs(rows) do
        local m = markFor(row)
        local rowData = p and pc(row.IsShown, row) ~= false and p.rows[indexOf(row, place)] or nil
        if m then
            if rowData then
                m.kind, m.spellId = rowData.kind, rowData.id
                m.label:SetText((MARK_COLOR[rowData.kind] or "") .. (MARK_TEXT[rowData.kind] or "") .. (rowData.down and " Low" or "") .. "|r")
                m.tip = string.format("%s %s: %s.%s\nRight-click: %s", tostring(rowData.name), tostring(rowData.rank or ""),
                    rowData.kind == "skip" and "skipped, not in the cost total" or (rowData.kind == "next" and "next 2 levels" or "planned now"),
                    rowData.down and "\nYour action bars hold an older rank of this spell." or "", rowData.kind == "skip" and "put back on the plan" or "skip this spell")
                m:Show()
                state.byIndex[indexOf(row, place)] = m
            else
                m.kind, m.spellId = nil, nil
                m:Hide()
            end
        end
    end
end

-- finds the frame and post-hooks its update function(s) -> true when the frame exists (hooks may still be none: events drive refresh)
function V.Attach()
    local f = frame()
    if not f then return false end
    if not ensureOverlay() then return false end
    for _, name in ipairs(V.UPDATE_FNS) do
        if not state.hooked[name] and type(_G[name]) == "function" and type(_G.hooksecurefunc) == "function" then
            if pcall(_G.hooksecurefunc, name, function() pcall(V.Refresh) end) then state.hooked[name] = true end
        end
    end
    -- scrolling re-uses rows for other services: one refresh per frame after the ScrollBox re-initialised its rows
    if not state.hooked[V.ROW_INIT_FN] and type(_G[V.ROW_INIT_FN]) == "function" and type(_G.hooksecurefunc) == "function" then
        if pcall(_G.hooksecurefunc, V.ROW_INIT_FN, function()
            local C = _G.C_Timer
            if state.queued or not (C and C.After) then return end
            state.queued = true
            C.After(0, function() state.queued = false; pcall(V.Refresh) end)
        end) then state.hooked[V.ROW_INIT_FN] = true end
    end
    if not state.onshow and type(f.HookScript) == "function" then
        state.onshow = pcall(f.HookScript, f, "OnShow", function() pcall(V.Refresh) end)
    end
    sv().seen = true
    V.Refresh()
    return true
end

function V.Probe()
    local f = frame()
    local fn
    for _, name in ipairs(V.UPDATE_FNS) do if state.hooked[name] then fn = name; break end end
    local rows, pat = findRows()
    local r = { frame = f ~= nil, fn = fn, rows = #rows, pattern = pat, seen = sv().seen == true, enabled = V.Enabled() }
    return r
end

function V.Active() return frame() ~= nil and state.strip ~= nil and V.Enabled() end
-- the Levelling page drops its "Train next" copy only once the frame was seen on this client and the overlay is on
function V.Replaces() return sv().seen == true and V.Enabled() and frame() ~= nil end

function V.OnEvent(e, a1)
    if e ~= "PLAYER_MONEY" and e ~= "ADDON_LOADED" then V.dirty = true end
    if e == "TRAINER_SHOW" or e == "TRAINER_UPDATE" or e == "PLAYER_LOGIN" or (e == "ADDON_LOADED" and type(a1) == "string" and a1:find("^Blizzard_.*Trainer")) then
        if not state.strip then V.Attach() else V.Refresh() end
    elseif e == "PLAYER_LEVEL_UP" or e == "PLAYER_MONEY" or e == "LEARNED_SPELL_IN_SKILL_LINE" or e == "TRAINER_CLOSED" then
        V.Refresh()
    end
end

if type(_G.CreateFrame) == "function" then
    local ok, fr = pcall(_G.CreateFrame, "Frame")
    if ok and fr then
        for _, e in ipairs({ "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED", "PLAYER_LOGIN", "ADDON_LOADED", "PLAYER_LEVEL_UP", "PLAYER_MONEY", "LEARNED_SPELL_IN_SKILL_LINE" }) do pcall(fr.RegisterEvent, fr, e) end
        fr:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("TrainerView.OnEvent", function(_, e, a1) V.OnEvent(e, a1) end))
    end
end

-- Settings: one box
function V.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Trainer")
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptTrainerPlan", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y - 34)
    local t = cb.Text or _G.TorporSimOptTrainerPlanText
    if t then t:SetText("Show my train plan in the trainer window") end
    cb.tooltipText = "Marks on the spell rows and a cost strip above the window. Off: the plan shows on the Levelling page instead."
    cb:SetChecked(V.Enabled())
    cb:SetScript("OnShow", function(self) self:SetChecked(V.Enabled()) end)
    cb:SetScript("OnClick", function(self) V.SetEnabled(self:GetChecked() and true or false) end)
    return 34 + 28
end

---------------------------------------------------------------- John tools (F300): reads and safe settings only, nothing is learned
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("trainer.plan", { kind = "read", desc = "The open class trainer's plan: spells to learn now and in the next 2 levels with the cost total (empty when no class trainer is open)",
        returns = "{ planned, next, skipped, cost, short, rows = { { name, level, cost, kind } } (8 at most) }",
        run = function()
            V.dirty = true
            local p, rows = V.Build(), {}
            local idx = {}
            for i in pairs(p.rows) do idx[#idx + 1] = i end
            table.sort(idx)
            for k, i in ipairs(idx) do
                if k <= V.TIP_MAX then local r = p.rows[i]; rows[k] = { name = r.name, level = r.level, cost = r.cost, kind = r.kind } end
            end
            return { planned = p.planned.n, next = p.next.n, skipped = p.skipped, cost = p.planned.cost + p.next.cost, short = p.short, rows = rows }
        end })
    Tools.Register("trainer.skip", { kind = "action", desc = "Leave a trainer spell out of the train plan (or put it back); nothing is learned",
        args = { id = { type = "id", req = true }, on = { type = "boolean", req = true } }, returns = "true",
        run = function(a) return V.Skip(a.id, a.on) end })
    Tools.Register("trainer.overlay", { kind = "action", desc = "Show the train plan inside the trainer window (on) or on the Levelling page (off)",
        args = { on = { type = "boolean", req = true } }, returns = "true", run = function(a) return V.SetEnabled(a.on) end })
    Tools.Register("trainer.probe", { kind = "read", desc = "What the trainer window overlay found on this client: frame, hooked update function, row count",
        returns = "{ frame, fn, rows, pattern, seen, enabled }", run = function() return V.Probe() end })
end

return V
