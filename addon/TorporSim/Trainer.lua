-- TorporSim: "Train all" on the class trainer (F044, trainer-planner spec 4.6). One small dock on the stock class trainer frame (no
-- window of its own, off by default: Settings "trainAll"). The batch comes from the one trainer scan (Log.TrainerServices): class
-- trainer only (never professions; fails closed when IsTradeskillTrainer is missing or errors), out of combat, available rows that are not ignored. The confirm names the count and the total;
-- on accept the list is read again and must match (same ids, rows, costs) or nothing is bought. BuyTrainerService runs only from
-- that click, from the last row to the first; a 5 s timer (restarted by each learned event) closes the batch. John never buys:
-- trainer.prepare_all is a "prepare" tool, the player's click opens the same confirm. hooksecurefunc only, nothing replaced.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local TR = {}
ns.Trainer = TR
TR.TIMEOUT = 5

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end
local function num(v) return tonumber(v) or 0 end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function money() return num(pc(_G.GetMoney)) end

-- copper -> "1g 20s" (copper dropped from 10g, as Theme.Coin); %.0f so totals past 2^31 never overflow
function TR.Gold(c)
    c = math.floor(num(c))
    local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local t = {}
    if g > 0 then t[#t + 1] = string.format("%.0fg", g) end
    if g >= 10 then k = 0 end
    if s > 0 or (g > 0 and k > 0) then t[#t + 1] = string.format("%.0fs", s) end
    if k > 0 or #t == 0 then t[#t + 1] = string.format("%.0fc", k) end
    return table.concat(t, " ")
end

local function enabled() local S = ns.Settings; return S and S.Get and S.Get("trainAll") == true end

local function ignored(id)
    local p = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB.trainerPlan
    return type(p) == "table" and type(p.ignore) == "table" and id ~= nil and p.ignore[id] and true or false
end

-- -> { items = {{index, spellId, name, rank, cost}}, n, total, short } | nil, why
function TR.Batch()
    if inCombat() then return nil, "in combat" end
    -- fail closed: only a present, working IsTradeskillTrainer answering false/nil lets a class batch through
    if type(_G.IsTradeskillTrainer) ~= "function" then return nil, "profession check unavailable" end
    local okp, trade = pcall(_G.IsTradeskillTrainer)
    if not okp then return nil, "profession check unavailable" end
    if trade then return nil, "profession trainer" end
    local Lg = ns.Log
    if not (Lg and Lg.TrainerServices) then return nil, "no scan" end
    local svc = Lg.TrainerServices()
    local b = { items = {}, n = 0, total = 0 }
    for _, s in ipairs(svc or {}) do
        if s.state == "available" and s.index and s.spellId ~= nil and not ignored(s.spellId) then
            b.items[#b.items + 1] = { index = s.index, spellId = s.spellId, name = s.name, rank = s.rank, cost = num(s.cost) }
            b.n, b.total = b.n + 1, b.total + num(s.cost)
        end
    end
    if b.n == 0 then return nil, "nothing to train" end
    b.short = math.max(0, b.total - money())
    return b
end

local function same(a, b)
    if a.n ~= b.n or a.total ~= b.total then return false end
    for i, x in ipairs(a.items) do
        local y = b.items[i]
        if not y or x.index ~= y.index or x.spellId ~= y.spellId or x.cost ~= y.cost then return false end
    end
    return true
end

local pend -- { n, learned, spent, items (descending), gen }
function TR.Pending() return pend ~= nil end

local function finish()
    local p = pend
    if not p then return end
    pend = nil
    print(string.format("TorporSim: learned %.0f of %.0f spells, spent %s.", p.learned, p.n, TR.Gold(p.spent)))
    TR.Refresh()
end
local function arm()
    local p = pend
    if not p then return end
    p.gen = p.gen + 1
    local g = p.gen
    pc(_G.C_Timer and _G.C_Timer.After, TR.TIMEOUT, function() if pend == p and p.gen == g then finish() end end)
end

-- the player's accepted click: re-read, compare, buy from the last row up -> true when the purchases went out
function TR.Accept(batch)
    if pend or type(batch) ~= "table" then return false end
    if not enabled() then print("TorporSim: Train all is turned off in settings."); return false end
    if not (_G.C_Timer and type(_G.C_Timer.After) == "function") then print("TorporSim: no timer available, nothing was bought."); return false end
    local now = TR.Batch()
    if not now or not same(batch, now) then print("TorporSim: the trainer list changed, nothing was bought. Press Train all again."); return false end
    if now.short > 0 then print("TorporSim: you are short by " .. TR.Gold(now.short) .. ", nothing was bought."); return false end
    pend = { n = now.n, learned = 0, spent = 0, bought = {}, gen = 0 }
    for i = now.n, 1, -1 do
        local it = now.items[i]
        pend.bought[#pend.bought + 1] = it
        pc(_G.BuyTrainerService, it.index)
    end
    arm()
    TR.Refresh()
    return true
end

-- a learned event counts one bought spell (first bought = highest row); every one restarts the 5 s timer
function TR.OnEvent(e)
    if e == "LEARNED_SPELL_IN_SKILL_LINE" and pend then
        local it = pend.bought[pend.learned + 1]
        pend.learned = pend.learned + 1
        pend.spent = pend.spent + (it and it.cost or 0)
        if pend.learned >= pend.n then finish() else arm() end
    elseif e == "TRAINER_SHOW" or e == "TRAINER_UPDATE" then
        if enabled() then TR.Mount() end -- Blizzard_TrainerUI loads on demand: the frame may exist only from the first update
        if not pend then TR.Refresh() end
    elseif (e == "PLAYER_REGEN_ENABLED" or e == "PLAYER_REGEN_DISABLED" or e == "PLAYER_MONEY") and not pend then
        TR.Refresh()
    elseif e == "TRAINER_CLOSED" then
        pend = nil
        TR.Refresh()
    end
end

-- the confirm: count and total; on accept TR.Accept runs inside the popup's click
function TR.Confirm(batch, onAccept)
    local D = _G.StaticPopupDialogs
    if type(D) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then print("TorporSim: Train all needs the confirm popup, which is missing."); return false end
    D.TORPORSIM_TRAIN_ALL = { text = "Train %s spells for %s?", button1 = _G.OKAY or "OK", button2 = _G.CANCEL or "Cancel", timeout = 0,
        hideOnEscape = true, whileDead = false, preferredIndex = 3, OnAccept = function() onAccept() end }
    return pc(_G.StaticPopup_Show, "TORPORSIM_TRAIN_ALL", string.format("%.0f", batch.n), TR.Gold(batch.total)) and true or false
end
function TR.Press()
    if not enabled() then return print("TorporSim: Train all is turned off in settings.") end
    local b, why = TR.Batch()
    if not b then return print("TorporSim: " .. tostring(why)) end
    TR.Confirm(b, function() TR.Accept(b) end)
end

---------------------------------------------------------------- the dock on the class trainer frame
local ui
local ICON_MAX = 8
function TR.Refresh()
    if not ui then return end
    pcall(function()
        local b = enabled() and not pend and TR.Batch() or nil
        local show = (enabled() and (b ~= nil or pend ~= nil)) and true or false
        ui.frame:SetShown(show)
        if not show then return end
        ui.btn:SetText(pend and "Training..." or string.format("Train all (%.0f, %s)", b.n, TR.Gold(b.total)))
        if pend or (b and b.short > 0) then ui.btn:Disable() else ui.btn:Enable() end
        for i = 1, ICON_MAX do
            local it = b and b.items[i]
            local tex = it and it.spellId and pc(_G.C_Spell and _G.C_Spell.GetSpellTexture, it.spellId)
            ui.icon[i]:SetTexture(tex)
            ui.icon[i]:SetShown(tex ~= nil)
        end
    end)
end
function TR.Mount()
    if ui or not _G.CreateFrame then return end
    local parent = _G.ClassTrainerFrame
    if not parent then return end
    local ok, f = pcall(_G.CreateFrame, "Frame", "TorporSimTrainDock", parent)
    if not ok or not f then return end
    pcall(function()
        f:SetSize(190, 62); f:SetPoint("TOPLEFT", parent, "BOTTOMLEFT", 10, 2)
        local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0.05, 0.05, 0.08, 0.92)
        ui = { frame = f, icon = {} }
        for i = 1, ICON_MAX do
            local t = f:CreateTexture(nil, "ARTWORK"); t:SetSize(20, 20); t:SetPoint("TOPLEFT", 6 + (i - 1) * 22, -6); ui.icon[i] = t
        end
        local btn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        btn:SetSize(178, 22); btn:SetPoint("TOPLEFT", 6, -32)
        btn:SetScript("OnClick", function() TR.Press() end) -- a hardware click: the confirm popup, then the buys
        ui.btn = btn
        if _G.hooksecurefunc and parent.Hide then pcall(_G.hooksecurefunc, parent, "Hide", function() TR.Refresh() end) end
    end)
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_MONEY" }) do
        pcall(f.RegisterEvent, f, e)
    end
    pcall(f.SetScript, f, "OnEvent", function(_, e)
        pcall(function()
            TR.OnEvent(e)
        end)
    end)
end

---------------------------------------------------------------- John tools (F300): prepare only, never a buy from John
local Tl = ns.Tools
if Tl and Tl.Register then
    Tl.Register("trainer.prepare_all", { kind = "prepare", desc = "Prepare a Train all button for the open class trainer (the player clicks, then confirms)",
        returns = "{ prepared = label }",
        run = function()
            if not enabled() then error("Train all is turned off in settings", 0) end
            local b, why = TR.Batch()
            if not b then error(tostring(why), 0) end
            return { label = string.format("Train all: %.0f spells, %s", b.n, TR.Gold(b.total)), click = function() TR.Press() end }
        end })
    Tl.Register("trainer.plan", { kind = "read", desc = "What the open class trainer can teach now: count and total cost (copper)",
        returns = "{ n, cost, short } | false",
        run = function()
            local b = TR.Batch()
            if not b then return false end
            return { n = b.n, cost = b.total, short = b.short }
        end })
end

return TR
