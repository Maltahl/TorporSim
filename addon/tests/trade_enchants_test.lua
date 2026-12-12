-- F287 trade-window enchants (Craft.lua): with the Enchanting window open and someone's item in the trade window's "will not be
-- traded" slot, your enchants that fit it are listed (asked-for first), and one secure click casts the enchant onto their item.
-- Clean-room spec wow-forever-cleanroom/specs/naowh-guild-crafters.md (sections 2, 4, 5, 9). Runs on the widget layer.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- the Enchanting window: four enchants, a wand (an item, never an enchant) and a cloak enchant we lack the dust for
local R = {
    [13646] = { name = "Enchant Bracer - Lesser Deflection", mats = { { 10940, 1, 5 } } },
    [13931] = { name = "Enchant Bracer - Deflection", mats = { { 10998, 1, 5 } } },
    [20008] = { name = "Enchant Bracer - Greater Intellect", mats = { { 11176, 3, 0 } } },
    [13635] = { name = "Enchant Cloak - Defense", mats = { { 10998, 1, 0 } } },
    [13915] = { name = "Enchant Weapon - Demonslaying", mats = { { 11134, 1, 5 } } },
    [20030] = { name = "Enchant 2H Weapon - Superior Impact", mats = { { 16203, 4, 9 } } },
    [14807] = { name = "Greater Magic Wand", out = 11288, mats = { { 10940, 1, 5 } } },
}
local IDS = { 13646, 13931, 20008, 13635, 13915, 20030, 14807 }
local GREY = { [13646] = 150, [13931] = 190, [20008] = 255, [13635] = 205, [13915] = 230, [20030] = 295 }

local W, crafted
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    crafted = {}
    _G.C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        GetBaseProfessionInfo = function() return { professionName = "Enchanting", skillLevel = 260, maxSkillLevel = 300 } end,
        GetAllRecipeIDs = function() return IDS end,
        GetRecipeInfo = function(id) local r = R[id]; return r and { learned = true, name = r.name, relativeDifficulty = 2 } end,
        GetRecipeSchematic = function(id) local r = R[id]; if not r then return nil end
            local sl = {}
            for i, m in ipairs(r.mats) do sl[i] = { required = true, quantityRequired = m[2], reagents = { { itemID = m[1] } } } end
            return { outputItemID = r.out, quantityMin = 1, reagentSlotSchematics = sl } end,
        CraftRecipe = function(id, n) crafted[#crafted + 1] = id; return true end,
    }
    local have = {}
    for _, r in pairs(R) do for _, m in ipairs(r.mats) do have[m[1]] = m[3] end end
    _G.C_Item = { GetItemCount = function(id) return have[id] or 0 end,
        GetItemInfo = function(x) return "Thing", x, 2, 50, 45, "Armor", "Cloth", 1, o.loc or "INVTYPE_WRIST", 132606 end,
        GetItemInfoInstant = function() return 16710, "Armor", "Cloth", o.loc or "INVTYPE_WRIST", 132606 end }
    _G.ProfessionsFrame = W.CreateFrame("Frame", "ProfessionsFrame", _G.UIParent); _G.ProfessionsFrame:SetSize(400, 400)
    if o.profClosed then _G.ProfessionsFrame:Hide() end
    _G.TradeFrame = W.CreateFrame("Frame", "TradeFrame", _G.UIParent); _G.TradeFrame:SetSize(338, 424); _G.TradeFrame:SetPoint("TOPLEFT", 20, -100)
    _G.TradeRecipientItem7ItemButton = W.CreateFrame("Button", "TradeRecipientItem7ItemButton", _G.TradeFrame)
    _G.GetTradeTargetItemLink = function(i) if i == 7 and o.item ~= false then return "|cff1eff00|Hitem:16710::::::::50:::::|h[Shadowcraft Bracers]|h|r" end end
    _G.UnitGUID = function(u) if u == "NPC" then return o.partner or "Player-1-0000AAAA" end end
    _G.IsModifierKeyDown = function() return o.mod or false end
    _G.SpellIsTargeting = function() return o.targeting or false end
    local ns = Mock.load("Json", "Settings", "Crafts", "Craft", "Tools")
    ns.Crafts.Data = function()
        local recs = {}
        for s, g in pairs(GREY) do recs[#recs + 1] = { s = s, gr = g } end
        return { profs = { Enchanting = { recipes = recs } } }
    end
    return ns, ns.Craft, o
end

function T.test_trade_enchant_fit_by_slot()
    local _, C = setup()
    assert(C.EnchantFits("Enchant Bracer - Deflection", "INVTYPE_WRIST"), "bracer on wrist")
    assert(not C.EnchantFits("Enchant Bracer - Deflection", "INVTYPE_CHEST"), "bracer not on chest")
    assert(C.EnchantFits("Enchant Chest - Major Health", "INVTYPE_ROBE"), "chest on a robe")
    assert(C.EnchantFits("Enchant Weapon - Crusader", "INVTYPE_2HWEAPON"), "1H enchants fit any melee weapon")
    assert(C.EnchantFits("Enchant Weapon - Crusader", "INVTYPE_WEAPONOFFHAND"), "off hand weapon")
    assert(not C.EnchantFits("Enchant 2H Weapon - Agility", "INVTYPE_WEAPON"), "2H enchant not on a 1H weapon")
    assert(not C.EnchantFits("Enchant Weapon - Crusader", "INVTYPE_RANGED"), "bows take scopes, not enchants")
    assert(not C.EnchantFits("Enchant Shield - Stamina", "INVTYPE_HOLDABLE"), "shield enchant not on an off-hand book")
    assert(not C.EnchantFits("Greater Magic Wand", "INVTYPE_WRIST"), "a crafted item is not an enchant")
    assert(not C.EnchantFits("Enchant Bracer - Deflection", nil), "no item")
end

function T.test_asked_first_then_grey_highest_lacking_greyed()
    local _, C = setup()
    C.MarkAsk("can you do |cffffd000|Henchant:13646|h[Enchanting: Enchant Bracer - Lesser Deflection]|h|r ?", "Player-1-0000AAAA")
    local l = C.TradeEnchants()
    eq(#l, 3, "three bracer enchants")
    eq(l[1].spell, 13646, "asked first")
    assert(l[1].asked, "marked asked")
    eq(l[2].spell, 20008, "then the highest grey level")
    eq(l[3].spell, 13931)
    assert(l[2].lacking and not l[1].lacking, "the one without Greater Eternal Essence is greyed")
    eq(l[2].label, "Bracer - Greater Intellect", "short label")
end

function T.test_asked_marks_belong_to_the_trade_partner()
    local _, C = setup({ partner = "Player-1-0000BBBB" })
    C.MarkAsk("|Henchant:13646|h[x]|h", "Player-1-0000AAAA")
    local l = C.TradeEnchants()
    eq(l[1].spell, 20008, "someone else's ask does not count")
end

function T.test_marks_cap_20_senders_secret_dropped_survive_close()
    local _, C = setup()
    eq(C.MarkAsk(Mock.SECRET, "Player-1-0000AAAA"), 0, "secret text")
    eq(C.MarkAsk("|Henchant:13646|h[x]|h", Mock.SECRET), 0, "secret sender")
    eq(C.MarkAsk("no links here", "Player-1-0000AAAA"), 0)
    eq(C.MarkAsk("|Henchant:13646|h[x]|h and |Henchant:13931|h[y]|h", "Player-1-0000AAAA"), 2)
    W.Fire("TRADE_CLOSED"); W.Fire("TRADE_SHOW")
    assert(C.asked["Player-1-0000AAAA"][13931], "marks survive a cancelled and reopened trade")
    for i = 1, 19 do C.MarkAsk("|Henchant:1|h[z]|h", "Player-1-" .. i) end
    assert(C.asked["Player-1-0000AAAA"], "20 senders kept")
    C.MarkAsk("|Henchant:1|h[z]|h", "Player-1-new")
    eq(C.asked["Player-1-0000AAAA"], nil, "past 20 all marks clear")
    assert(C.asked["Player-1-new"][1], "the new mark stays")
end

function T.test_chat_events_mark_asks()
    local _, C = setup()
    W.Fire("CHAT_MSG_WHISPER", "|Henchant:13931|h[x]|h pls", "Bob-Realm", "", "", "", "", 0, 0, "", 0, 1, "Player-1-0000AAAA")
    assert(C.asked["Player-1-0000AAAA"] and C.asked["Player-1-0000AAAA"][13931], "whisper marks")
    W.Fire("CHAT_MSG_GUILD", "|Henchant:13646|h[x]|h", "Bob-Realm", "", "", "", "", 0, 0, "", 0, 1, "Player-1-0000CCCC")
    eq(C.asked["Player-1-0000CCCC"], nil, "guild chat is not a request")
end

function T.test_click_starts_the_enchant_and_clicks_their_slot()
    local _, C = setup()
    W.Fire("TRADE_SHOW"); W.Advance(0.5)
    local p = C.TradePanel()
    assert(p and p:IsShown(), "strip shows beside the trade window")
    local b = p.rows[1]
    eq(b:GetAttribute("clickbutton"), _G.TradeRecipientItem7ItemButton, "clicks their slot")
    W.Run(b, "PreClick", "LeftButton")
    eq(crafted[1], 20008, "CraftRecipe of that enchant")
    eq(b:GetAttribute("type"), "click", "the secure click goes on")
end

function T.test_modified_click_no_cast()
    local _, C, o = setup()
    W.Fire("TRADE_SHOW"); W.Advance(0.5)
    local b = C.TradePanel().rows[1]
    o.mod = true
    W.Run(b, "PreClick", "LeftButton")
    eq(#crafted, 0, "modifier: nothing starts")
    eq(b:GetAttribute("type"), nil, "and the secure click is off")
    o.mod, o.targeting = false, true
    W.Run(b, "PreClick", "LeftButton")
    eq(#crafted, 0, "a spell already on the cursor: nothing starts")
    eq(b:GetAttribute("type"), nil, "and their item is not clicked with it")
end

function T.test_trade_panel_closes_on_combat()
    local _, C = setup()
    W.Fire("TRADE_SHOW"); W.Advance(0.5)
    local p = C.TradePanel()
    assert(p:IsShown())
    W.Fire("PLAYER_REGEN_DISABLED")
    assert(not p:IsShown(), "closed for combat")
    eq(p:GetNumPoints(), 0, "anchor on the trade frame released")
    W.S.combat = true
    W.Fire("TRADE_TARGET_ITEM_CHANGED", 7)
    assert(not p:IsShown(), "never shown in combat")
    W.S.combat = false
    W.Fire("PLAYER_REGEN_ENABLED"); W.Advance(0.5)
    assert(p:IsShown(), "back after combat")
    W.Fire("TRADE_CLOSED")
    assert(not p:IsShown(), "closes with the trade")
end

function T.test_no_item_or_no_fit_no_strip()
    local _, C = setup({ item = false })
    W.Fire("TRADE_SHOW"); W.Advance(0.5)
    local p = C.TradePanel()
    assert(not (p and p:IsShown()), "empty slot: no strip")
end

function T.test_enchanting_window_closed_no_strip()
    local _, C = setup({ profClosed = true })
    W.Fire("TRADE_SHOW"); W.Advance(0.5)
    local p = C.TradePanel()
    assert(not (p and p:IsShown()), "profession window shut: no strip")
    eq(#C.TradeEnchants(), 0)
end

function T.test_john_tool_lists_fits_without_names()
    local ns, C = setup()
    C.MarkAsk("|Henchant:13646|h[x]|h", "Player-1-0000AAAA")
    C.RegisterTools()
    local r = ns.Tools.Call("enchant.fits", {})
    assert(r.ok, r.err)
    eq(r.r.item, 16710)
    eq(r.r.n, 3)
    eq(r.r.list[1].s, 13646); eq(r.r.list[1].a, true)
    local j = ns.Json.encode(r.r)
    assert(not j:find("Player"), "no partner identity in John's result")
    assert(#j <= ns.Tools.RESULT_MAX, "fits on the strip")
end

function T.test_trade_closed_in_combat_never_touches_the_protected_strip()
    local _, C = setup()
    W.Fire("TRADE_SHOW"); W.Advance(0.5)
    local p = C.TradePanel()
    W.Fire("PLAYER_REGEN_DISABLED")
    W.S.combat = true
    local touched
    p.Hide = function() touched = "Hide" end
    p.ClearAllPoints = function() touched = "ClearAllPoints" end
    W.Fire("TRADE_CLOSED") -- combat cancels the trade: the strip has secure children, Hide() here is a blocked action
    eq(touched, nil, "no protected call in combat")
end

function T.test_whisper_during_trade_moves_the_ask_to_the_top()
    local _, C = setup()
    W.Fire("TRADE_SHOW"); W.Advance(0.5)
    local p = C.TradePanel()
    eq(p.rows[1].spell, 20008, "highest grey first before any ask")
    W.Fire("CHAT_MSG_WHISPER", "|Henchant:13931|h[x]|h pls", "Bob-Realm", "", "", "", "", 0, 0, "", 0, 1, "Player-1-0000AAAA")
    eq(p.rows[1].spell, 13931, "asked enchant moves up while the trade is open")
end

return T
