-- RaidView (the Raid tools page), group view: key-item icons on the group cards must go through
-- ns.Compat.ItemIcon so C_Item.GetItemIconByID works on clients without a global GetItemIcon
-- (WoW Forever). 4.22.1 audit finding. Theme/Raid/RaidHelp/Blessings are minimal fakes: only the
-- group card build + refresh path is exercised.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function mkObj(extra)
    return setmetatable(extra or {}, { __index = function(t, k)
        if type(k) == "string" and k:match("^%u") then return function() end end
        return rawget(t, k)
    end })
end

local function setup()
    Mock.reset({ name = "Maltahl" })
    _G.TorporSimCharDB = {}
    _G.CreateFrame = function()
        local f = mkObj()
        function f:GetWidth() return 816 end
        function f:GetHeight() return 600 end
        return f
    end
    _G.IsInGroup = function() return true end
    _G.GetItemIcon = nil -- WoW Forever: icons only via C_Item.GetItemIconByID
    _G.C_Item = { GetItemIconByID = function(id) return id == 16837 and 132587 or nil end }
    local ns = Mock.load("RaidView")
    ns.Theme = {
        C = { white = {}, text = {}, muted = {}, gold = {}, panel = {}, border = {}, bg = {} },
        Text = function() local f = mkObj(); function f:SetText(s) f.text = s end; return f end,
        Icon = function() local f = mkObj(); f.tex = mkObj(); function f:SetItem(t) f.item = t end; return f end,
        Button = function() local f = mkObj(); function f:SetText(s) f.text = s end; function f:CreateTexture() return mkObj() end; return f end,
        Panel = function() return mkObj() end,
        Section = function() return mkObj() end,
        ClassColor = function() return nil end,
    }
    ns.Raid = {
        BoardIsOpen = function() return false end,
        BoardOpen = function() end, BoardClose = function() end,
        Cards = function()
            return { { guid = "P-1", name = "Maltahl", class = "SHAMAN", level = 60, score = 100, ilvl = 200, ench = 3, enchOf = 5, version = "4.22.0" } }
        end,
        XPRows = function() return {} end,
        Chip = function() return "chip" end,
        PrepFor = function() return {} end,
        PrepLine = function() return "Ready" end,
        PrepKeyItems = function() return { 16837 } end,
        Reinspect = function() end,
    }
    ns.RaidHelp = {
        Debuffs = { Cfg = function() return { on = true, show = "raid" } end, Apply = function() end, PICKS = {}, FAMILIES = {}, SHOWS = {} },
        CoTank = { Cfg = function() return { on = false } end, Apply = function() end },
        Kick = { Block = function() return nil end, MyLine = function() return nil end, Watching = function() return false end },
        Req = { SPELLS = { pi = { id = 199691 }, inn = { id = 29166 } } },
        Cfg = function() return { parts = {} } end,
        PartOn = function() return true end,
        Char = function() return {} end,
    }
    ns.Blessings = {
        CLASSES = {}, FAMILIES = {}, SINGLE = {}, AURAS = {},
        Cfg = function() return { plan = {} } end,
        Share = function() end, Apply = function() end, IsPaladin = function() return false end,
        Plans = function() return {} end, SetPlan = function() end, AutoAssign = function() return nil end, Paint = function() end,
    }
    return ns, ns.RaidView
end

function T.test_group_card_key_icons_come_from_compat_item_icon()
    local _, V = setup()
    assert(V.Build(mkObj()), "RaidView builds with the fakes in place")
    local v = V.f.views.group
    local c = v and v.cards and v.cards[1]
    assert(c, "the group card was built")
    assert(c.keys and c.keys[1], "the card has key-item icon slots")
    assert(c.keys[1].item == 132587,
        "the key-item icon comes from ns.Compat.ItemIcon (C_Item.GetItemIconByID), got: " .. tostring(c.keys[1].item))
end

return T