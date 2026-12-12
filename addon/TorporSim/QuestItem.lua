-- TorporSim: the quest-item quick-use button (4.20, F084; spec blackthornes-equipment.md E17 neighbourhood, clean room). When a quest in
-- your log has a usable quest item, one small secure button shows its icon; a click uses the item (type "item"), one hardware click per use.
-- The button is created, re-pointed, shown and hidden out of combat only (a secure frame's attributes and Show/Hide are protected in
-- combat); a change that arrives in combat waits for PLAYER_REGEN_ENABLED. One button on UIParent, no window.
-- Item use is never done from our Lua: only the player's click reaches the secure handler. Reads are pcall'd; a secret value is skipped.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Q = {}
ns.QuestItem = Q

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function opt() local S = ns.Settings; if S and S.Get then local v = S.Get("questItemButton"); return v ~= false end return true end
local function idOf(link) return type(link) == "string" and not secret(link) and tonumber(link:match("item:(%d+)")) or nil end

-- the quest log's entries as { index, questID }, headers skipped
local function entries()
    local out = {}
    local C = _G.C_QuestLog
    local n = tonumber((C and pc(C.GetNumQuestLogEntries) or pc(_G.GetNumQuestLogEntries))) or 0
    for i = 1, n do
        local info = C and C.GetInfo and pc(C.GetInfo, i)
        if type(info) == "table" and not info.isHeader and not secret(info.questID) then out[#out + 1] = { index = i, questID = info.questID }
        elseif not info then
            local title, _, _, header = pc(_G.GetQuestLogTitle, i)
            if title and not header then out[#out + 1] = { index = i } end
        end
    end
    return out
end

-- -> { id, link, icon, index, questID, name, charges } of the usable quest item to offer, or nil. The super-tracked quest's item first,
-- else the first quest in the log that has one.
function Q.Find()
    local tracked = tonumber((pc(_G.C_SuperTrack and _G.C_SuperTrack.GetSuperTrackedQuestID))) or 0
    local first, pick
    for _, e in ipairs(entries()) do
        local link, icon, charges = pc(_G.GetQuestLogSpecialItemInfo, e.index)
        local id = idOf(link)
        if id then
            local it = { id = id, link = link, icon = type(icon) == "string" and icon or tonumber(icon), index = e.index, questID = e.questID,
                name = type(link) == "string" and link:match("%[(.-)%]") or nil, charges = charges }
            first = first or it
            if tracked > 0 and e.questID == tracked then pick = it; break end
        end
    end
    return pick or first
end

local btn, dirty
function Q.icon() return btn and btn.iconTex and btn.iconTex.tex end

local function make()
    if btn then return btn end
    if inCombat() or not _G.CreateFrame then return nil end
    local ok, b = pcall(_G.CreateFrame, "Button", "TorporSimQuestItem", _G.UIParent, "SecureActionButtonTemplate")
    if not ok or not b then return nil end
    btn = b
    pcall(b.SetSize, b, 40, 40)
    pcall(b.SetPoint, b, "CENTER", _G.UIParent, "CENTER", 0, -200)
    pcall(b.SetFrameStrata, b, "MEDIUM")
    pcall(b.RegisterForClicks, b, "LeftButtonUp")
    b.iconTex = b:CreateTexture(nil, "ARTWORK")
    pcall(b.iconTex.SetAllPoints, b.iconTex, b)
    pcall(b.HookScript, b, "OnEnter", function(self)
        local tip, it = _G.GameTooltip, Q.shown
        if tip and it and it.link and pc(tip.SetOwner, tip, self, "ANCHOR_LEFT") ~= false then pc(tip.SetHyperlink, tip, it.link); pc(tip.Show, tip) end
    end)
    return btn
end

-- out of combat: show / re-point / hide the button for the current quest item -> the button when shown, else nil. In combat: only
-- remembers that an update is due.
function Q.Update()
    if inCombat() then dirty = true; return nil end
    dirty = nil
    local it = opt() and Q.Find() or nil
    if not it then
        Q.shown = nil
        if btn then btn:Hide() end
        return nil
    end
    local b = make()
    if not b then return nil end
    if not (Q.shown and Q.shown.id == it.id) then
        b:SetAttribute("type", "item")
        b:SetAttribute("item", "item:" .. string.format("%.0f", it.id))
    end
    if b.iconTex and it.icon then pc(b.iconTex.SetTexture, b.iconTex, it.icon) end
    Q.shown = it
    b:Show()
    return b
end

function Q.OnEvent(e)
    if e == "PLAYER_REGEN_ENABLED" then if dirty then Q.Update() end
    elseif e == "PLAYER_REGEN_DISABLED" then dirty = true
    else Q.Update() end -- quest log / bag / login events: coalesced by the dirty flag when in combat
end

if _G.CreateFrame and not Q.frame then
    local fr = _G.CreateFrame("Frame")
    Q.frame = fr
    for _, e in ipairs({ "PLAYER_LOGIN", "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "BAG_UPDATE_DELAYED",
        "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "SUPER_TRACKING_CHANGED" }) do pcall(fr.RegisterEvent, fr, e) end
    local G = ns.Guard or function(_, fn) return fn end
    pcall(fr.SetScript, fr, "OnEvent", G("QuestItem.OnEvent", function(_, e) Q.OnEvent(e) end))
end

---------------------------------------------------------------- John tools (F300): reading and the on/off setting only; using the item is the click
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("questitem.current", { kind = "read", desc = "The quest item the quick-use button offers now (name, id, quest id) or false",
        returns = "{ id, name, questID } | false",
        run = function() local it = Q.Find(); return it and { id = it.id, name = it.name, questID = it.questID } or false end })
    Tools.Register("questitem.button", { kind = "action", desc = "Show or hide the quest-item quick-use button (a setting)",
        args = { on = { type = "boolean", req = true } },
        run = function(a) local S = ns.Settings; if not (S and S.Set) then return false end S.Set("questItemButton", a.on); Q.Update(); return true end })
end

return Q
