-- F084 QuestItem.lua: the quest-item quick-use button (secure item button, built out of combat only, one hardware click per use).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local created, combat, log, special
local function buttons() local n = 0; for _, b in ipairs(created) do if b.name == "TorporSimQuestItem" then n = n + 1 end end return n end

local function newButton(name)
    local b = { name = name, attrs = {}, shown = false, calls = {}, hooks = {} }
    return setmetatable(b, { __index = function(_, k)
        if k == "SetAttribute" then return function(s, a, v) if combat then error("protected in combat") end s.attrs[a] = v end end
        if k == "Show" then return function(s) if combat then error("protected in combat") end s.shown = true end end
        if k == "Hide" then return function(s) if combat then error("protected in combat") end s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "RegisterForClicks" then return function(s, ...) s.clicks = { ... } end end
        if k == "HookScript" then return function(s, n, fn) s.hooks[n] = fn end end
        if k == "SetScript" then return function(s, n, fn) s.hooks[n] = fn end end
        if k == "CreateTexture" or k == "CreateFontString" then return function() return newButton() end end
        if k == "SetTexture" then return function(s, t) s.tex = t end end
        if k == "SetText" then return function(s, t) s.text = t end end
        return function() end
    end })
end

local function setup(o)
    o = o or {}
    Mock.reset()
    combat, created, log = false, {}, o.log or { { title = "Zone", isHeader = true }, { title = "Fetch", questID = 11 }, { title = "Burn", questID = 12 } }
    special = o.special or { [3] = { "|cffffffff|Hitem:5555::::::::20|h[Torch]|h|r", "Interface\\Icons\\Torch", 1, 0 } }
    _G.InCombatLockdown = function() return combat end
    _G.C_QuestLog = { GetNumQuestLogEntries = function() return #log end, GetInfo = function(i) return log[i] end,
        IsQuestFlaggedCompleted = function() return false end }
    _G.GetQuestLogSpecialItemInfo = function(i) local s = special[i]; if s then return s[1], s[2], s[3], s[4] end end
    _G.C_SuperTrack = { GetSuperTrackedQuestID = function() return o.tracked or 0 end }
    _G.CreateFrame = function(_, name) local b = newButton(name); created[#created + 1] = b; if name then _G[name] = b end; return b end
    _G.UIParent = newButton("UIParent")
    _G.TorporSimDB = nil
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Tools", "QuestItem")
    return ns.QuestItem, ns
end

function T.test_find_reads_the_active_quest_item()
    local Q = setup()
    local it = Q.Find()
    assert(it and it.id == 5555 and it.index == 3 and it.icon == "Interface\\Icons\\Torch", tostring(it and it.id))
end

function T.test_find_prefers_super_tracked_quest()
    local Q = setup({ special = { [2] = { "|Hitem:1111|h[A]|h", "ia" }, [3] = { "|Hitem:2222|h[B]|h", "ib" } }, tracked = 12 })
    assert(Q.Find().id == 2222)
end

function T.test_no_quest_item_no_button()
    local Q = setup({ special = {} })
    assert(Q.Find() == nil)
    assert(Q.Update() == nil and buttons() == 0, "no frame for nothing")
end

function T.test_button_is_secure_item_click_with_icon()
    local Q = setup()
    local b = Q.Update()
    assert(b and b.shown and b.name == "TorporSimQuestItem")
    assert(b.attrs.type == "item" and b.attrs.item == "item:5555", tostring(b.attrs.item))
    assert(Q.icon() == "Interface\\Icons\\Torch", "item icon shown")
    assert(b.clicks and b.clicks[1] == "LeftButtonUp")
    -- one button only, however often it updates
    Q.Update(); Q.Update()
    assert(buttons() == 1)
end

function T.test_never_touches_the_secure_button_in_combat_then_catches_up()
    local Q = setup()
    local b = Q.Update()
    combat = true
    special[3] = { "|Hitem:7777|h[New]|h", "icon2" }
    assert(Q.Update() == nil) -- in combat: no attribute writes (the mock errors on them)
    assert(b.attrs.item == "item:5555")
    combat = false
    Q.OnEvent("PLAYER_REGEN_ENABLED")
    assert(b.attrs.item == "item:7777")
    -- a first appearance in combat creates nothing
    local Q2 = setup()
    combat = true
    assert(Q2.Update() == nil and buttons() == 0)
end

function T.test_item_gone_hides_out_of_combat_and_option_off_hides()
    local Q, ns = setup()
    local b = Q.Update()
    special[3] = nil
    Q.Update()
    assert(b.shown == false)
    special[3] = { "|Hitem:5555|h[Torch]|h", "i" }
    assert(Q.Update() == b and b.shown)
    ns.Settings.Set("questItemButton", false)
    Q.Update()
    assert(b.shown == false)
end

function T.test_john_tools_are_safe_and_registered()
    local Q, ns = setup()
    local r = ns.Tools.reg["questitem.current"]
    assert(r and r.kind == "read")
    local cur = r.run({})
    assert(cur.id == 5555 and cur.name == "Torch", tostring(cur.name))
    local a = ns.Tools.reg["questitem.button"]
    assert(a and a.kind == "action")
    a.run({ on = false })
    assert(ns.Settings.Get("questItemButton") == false)
    assert(not ns.Tools.reg["questitem.use"], "using an item is the player's click, not a John tool")
end
return T
