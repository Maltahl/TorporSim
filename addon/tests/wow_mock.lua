-- Minimal WoW Forever API mock for luajit tests.
-- M.reset(over) installs a fresh Shaman character in _G; `over` fields replace the defaults.
-- M.load(files...) loads addon files into a fresh TorporSim namespace and returns it.
local M = {}
-- PUC lua5.1 has no `bit`: minimal unsigned shim (bxor/band/bor/bnot/rshift/lshift on 32-bit
-- values) so the suite also runs there. Ed25519.lua needs bor/bnot/lshift for SHA-512/256.
-- The client's bit library is variadic (bxor(a, b, c) etc.) and Crypto.lua/Ed25519.lua rely on that,
-- so the per-bit predicate folds over every argument.
if not _G.bit and not pcall(require, "bit") then
    local function op(f) return function(a, ...)
        local n = select("#", ...)
        if n == 0 then return a == nil and 0 or a % 4294967296 end
        if n == 1 then
            -- two args is the hot path (bit.band per combat-log event): fold without a per-call table,
            -- PUC's incremental GC would otherwise book ~48 KB of garbage per 1000 events
            local b = (... ) % 4294967296
            a = a % 4294967296
            local r, p = 0, 1
            for _ = 1, 32 do
                local acc = a % 2
                acc = (f(acc, b % 2) and 1 or 0)
                if acc == 1 then r = r + p end
                a = math.floor(a / 2)
                b = math.floor(b / 2)
                p = p * 2
            end
            return r
        end
        local vals = { a, ... }
        for i = 1, n + 1 do vals[i] = vals[i] % 4294967296 end
        local r, p = 0, 1
        for _ = 1, 32 do
            local acc = vals[1] % 2
            for i = 2, n + 1 do acc = (f(acc, vals[i] % 2) and 1 or 0) end
            if acc == 1 then r = r + p end
            for i = 1, n + 1 do vals[i] = math.floor(vals[i] / 2) end
            p = p * 2
        end
        return r
    end end
    _G.bit = { bxor = op(function(x, y) return x ~= y end), band = op(function(x, y) return x == 1 and y == 1 end),
        bor = op(function(x, y) return x == 1 or y == 1 end),
        bnot = function(a) return 4294967295 - (a % 4294967296) end,
        rshift = function(a, n) return math.floor((a % 4294967296) / 2 ^ n) end,
        lshift = function(a, n) return ((a % 4294967296) * 2 ^ n) % 4294967296 end }
end
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or "."
M.addon_dir = dir .. "/../TorporSim"
-- the aggro-guild checkout whose decoder the cross-checks run, in the order of tools/build-guild-addon.mjs: $AGGRO_DIR (or the older $AGGRO_GUILD),
-- the sibling of this repo, the owner's home checkout (a worktree has no sibling); the sibling path when none has the decoder (the test then skips)
function M.aggro_dir()
    local list = { os.getenv("AGGRO_DIR") or "", os.getenv("AGGRO_GUILD") or "", M.addon_dir .. "/../../../aggro-guild", (os.getenv("HOME") or "") .. "/Documents/ZED/ai-projects/aggro-guild" }
    for _, d in ipairs(list) do
        local h = io.open(d .. "/server/providers/addon.js")
        if h then h:close(); return d end
    end
    return list[3]
end

-- Positions (rowIdx, colIdx) per talent, from docs/shaman-tree.json (Elemental, Enhancement, Restoration).
local TREE = {
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{3,0},{3,1},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,0},{0,1},{0,2},{1,0},{1,1},{1,2},{2,0},{2,2},{2,3},{3,0},{3,1},{3,2},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{2,2},{3,0},{3,1},{3,2},{4,1},{4,2},{5,2},{6,1} },
}
local STARTS = { 1020, 5020, 9080 }

-- "0530031-053030310051212251-05" -> trait nodes for the C_Traits mock
local function trait_api(talents)
    local nodes, id = {}, 0
    local tabs = {}
    for part in (talents .. "-"):gmatch("([^-]*)-") do tabs[#tabs + 1] = part end
    for t = 1, 3 do
        for i, rc in ipairs(TREE[t]) do
            id = id + 1
            local rank = tonumber((tabs[t] or ""):sub(i, i)) or 0
            nodes[id] = { ID = id, isVisible = true, posX = STARTS[t] + rc[2] * 600, posY = 2130 + rc[1] * 600,
                activeRank = rank, ranksPurchased = rank, maxRanks = 5, entryIDs = { id } }
        end
    end
    return {
        GetConfigInfo = function() return { treeIDs = { 1 } } end,
        GetTreeNodes = function() local l = {} for k in pairs(nodes) do l[#l + 1] = k end table.sort(l) return l end,
        GetNodeInfo = function(_, nodeID) return nodes[nodeID] end,
        GetEntryInfo = function(_, e) return { definitionID = e } end,
        GetDefinitionInfo = function(d) return { spellID = 1000 + d } end,
        GetTreeCurrencyInfo = function() return { { spent = 0 } } end,
    }
end

local GEAR = {
    [1] = "|cff1eff00|Hitem:12345:0:0:0:0:0:0:0:60|h[Helm]|h|r",
    [16] = "|cff0070dd|Hitem:23456:2564:0:0:0:0:-12:0:60|h[Axe]|h|r",
}

-- Secret value sentinel (Midnight-style): compare/arith/concat raise, issecretvalue() is true. UnitPower/UnitPowerMax return it
-- while M.combat is set.
local function boom(what) return function() error("attempt to " .. what .. " a secret number value (mock)", 2) end end
M.SECRET = setmetatable({}, { __lt = boom("compare"), __le = boom("compare"), __add = boom("perform arithmetic on"),
    __sub = boom("perform arithmetic on"), __mul = boom("perform arithmetic on"), __div = boom("perform arithmetic on"),
    __unm = boom("perform arithmetic on"), __concat = boom("concatenate"), __eq = boom("compare"), __tostring = boom("convert") })
M.combat = false

function M.reset(over)
    over = over or {}
    local g = _G
    M.combat = false
    g.issecretvalue = function(v) return rawequal(v, M.SECRET) end
    g.TorporSimDB, g.FuryveinJackpotDB, g.TorporSim = nil, nil, nil
    g.UnitFullName = function() return over.name or "Torpor", over.realm or "Realm" end
    g.UnitName = function() return over.name or "Torpor" end
    g.GetRealmName = function() return "Realm" end
    g.UnitClass = function() return "Shaman", "SHAMAN" end
    g.UnitRace = function() return "Dwarf", "Dwarf", 3 end
    g.UnitLevel = function() return 60 end
    g.GetInventoryItemLink = function(_, slot) return GEAR[slot] end
    local stats = { 299, 120, 250, 285, 80 } -- str agi sta int spi
    g.UnitStat = function(_, i) return stats[i], stats[i], 0, 0 end
    g.UnitAttackPower = function() return 1000, 285, 0 end
    g.GetSpellBonusDamage = function(school) return school == 4 and 443 or 100 end
    g.GetHitModifier = function() return 3 end
    g.GetSpellHitModifier = function() return 1 end
    g.GetCritChance = function() return 22.5 end
    g.GetSpellCritChance = function() return 8.25 end
    g.UnitPower = function() if M.combat then return M.SECRET end return 3000 end
    g.UnitPowerMax = function() if M.combat then return M.SECRET end return 5515 end
    g.UnitDamage = function() return 300, 420, 0, 0, 0, 1, 1 end
    g.UnitAttackSpeed = function() return 3.6, 0 end
    g.C_ClassTalents = { GetActiveConfigID = function() return 1 end }
    g.C_Traits = trait_api(over.talents or "0530031-053030310051212251-05")
    local auras = over.auras or {} -- spellIds of the buffs on the player
    g.UnitBuff = function(_, i) local id = auras[i]; if id then return "Buff" .. id, "icon", 1, nil, 0, 0, "player", false, false, id end end
    g.GetWeaponEnchantInfo = nil
    g.C_Secrets = nil -- 4.20: tests that hide stats install their own
    if over.weaponEnchant then local w = over.weaponEnchant; g.GetWeaponEnchantInfo = function() return w[1], 1000, 1, w[2], false end end
    g.GetBuildInfo = function() return "1.60.1", "69913", "x", 16001 end
    g.GetLocale = function() return "enUS" end
    g.C_Container = nil; g.GetContainerNumSlots = nil; g.GetContainerItemLink = nil
    g.IsEquippableItem = function() return true end
    g.NUM_BAG_SLOTS = 4
    for k, v in pairs(over.globals or {}) do g[k] = v end
end

function M.with_bags(links)
    _G.C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and #links or 0 end,
        GetContainerItemLink = function(bag, slot) return links[slot] end,
    }
end

-- TorporSim_Data (Load-on-Demand, 4.20): run its TOC files as the client's LoadAddOn would; they fill _G.TorporSimData
local dataChunks
function M.data(force)
    if type(_G.TorporSimData) == "table" and not force then return _G.TorporSimData end
    if not dataChunks then
        dataChunks = {}
        local dir = M.addon_dir .. "/../TorporSim_Data"
        local toc = assert(io.open(dir .. "/TorporSim_Data.toc")):read("*a")
        for l in toc:gmatch("[^\r\n]+") do if l:match("%.lua$") and not l:match("^#") then dataChunks[#dataChunks + 1] = assert(loadfile(dir .. "/" .. l)) end end
    end
    for _, c in ipairs(dataChunks) do c("TorporSim_Data", {}) end
    return _G.TorporSimData
end

function M.load(...)
    local ns = {}
    local files = { ... }
    if files[1] ~= "Theme" then table.insert(files, 1, "Theme") end -- every UI file uses ns.Theme (TOC: loaded right after Json)
    local hasCompat = false
    for _, f in ipairs(files) do if f == "Compat" then hasCompat = true end end
    if not hasCompat then table.insert(files, 1, "Compat") end -- ns.Compat: C_* first, classic globals second (TOC: first file)
    local hasGov = false
    for _, f in ipairs(files) do if f == "Governor" then hasGov = true end end
    if not hasGov then table.insert(files, 2, "Governor") end -- ns.Governor: breaker + quiet gate every module may use (TOC: after Log)
    local hasRep = false
    for _, f in ipairs(files) do if f == "Rep" then hasRep = true end end
    if not hasRep then table.insert(files, 2, "Rep") end -- ns.Rep: reputation helpers Journal/Chars/Armory share (TOC: before Journal)
    for _, f in ipairs(files) do
        if f == "Data" then M.data() end -- its item tables: TorporSim_Data (Load-on-Demand, 4.20)
        local chunk = assert(loadfile(M.addon_dir .. "/" .. f .. ".lua"))
        chunk("TorporSim", ns)
    end
    _G.TorporSim = ns
    return ns
end

-- The wider client for the UI harness (tools/ui-harness): items, bags, money, AH, loot, guild, chat, map, sound, CVars, the
-- FrameXML helpers TorporSim touches. State-driven: st.set("bags", {[bag] = {links}}) / ("ah", {...}) / ("money", c) / ("unit", {...}).
-- W: wow_frames.lua (installed). Forever quirks: no combat log API at all, string.format("%d") overflows past 2^31, secret values in
-- combat (M.SECRET, see M.reset). Returns the state table.
function M.client(W, opts)
    local g = _G
    local st = { bags = {}, money = 1234567, ah = { items = {} }, items = {}, unit = {} }
    function st.set(k, v)
        st[k] = v
        if k == "bags" then W.Fire("BAG_UPDATE", 0); W.Fire("BAG_UPDATE_DELAYED") end
        if k == "money" then W.Fire("PLAYER_MONEY") end
        if k == "unit" then -- { level, name, class, race, zone }: the player
            if v.level then g.UnitLevel = function(u) if u == "player" or g.UnitIsUnit(u, "player") then return v.level end; return 60 end; W.Fire("PLAYER_LEVEL_UP", v.level) end
            if v.name then local m = st.member("player"); if m then m.name = v.name end end
            if v.class then local m = st.member("player"); if m then m.class = v.class end end
            if v.race then g.UnitRace = function() return v.race, v.race, 1 end end
            if v.zone then st.zone = v.zone; W.Fire("ZONE_CHANGED_NEW_AREA") end
        end
    end
    -- %d past 2^31 throws in the client (Forever note): make luajit do the same
    local fmt = string.format
    string.format = function(f, ...)
        if type(f) == "string" and f:find("%%[%-+ #0]*%d*d") then
            local i, args = 0, { ... }
            for spec in f:gmatch("%%[%-+ #0]*%d*%.?%d*([%a%%])") do
                if spec ~= "%" then
                    i = i + 1
                    local v = tonumber(args[i])
                    if spec == "d" and v and (v >= 2147483648 or v < -2147483648) then error("bad argument #" .. (i + 1) .. " to 'format' (integer overflow)", 2) end
                end
            end
        end
        return fmt(f, ...)
    end
    g.format = string.format
    -- item info: a stable fake per id (st.items[id] overrides: {name, quality, ilvl, equipLoc, sell, classID})
    local function itemOf(id)
        id = tonumber(id) or tonumber(tostring(id):match("item:(%d+)"))
        if not id then return nil end
        local o = st.items[id] or {}
        return id, o.name or ("Item " .. id), o.quality or 2, o.ilvl or 50, o.minLevel or 40, o.type or "Armor", o.subType or "Mail",
            o.stack or 1, o.equipLoc or "", o.icon or 134400, o.sell or 1000, o.classID or 4
    end
    local function link(id) local _, n, q = itemOf(id); return "|cff1eff00|Hitem:" .. id .. "::::::::60:::::|h[" .. n .. "]|h|r", q end
    st.link = link
    g.C_Item = {
        GetItemInfo = function(x) local id, n, q, il, ml, t, s, st_, el, ic, sp, cid = itemOf(x); if id then return n, link(id), q, il, ml, t, s, st_, el, ic, sp, cid end end,
        GetItemInfoInstant = function(x) local id, _, _, _, _, t, s, _, el, ic, _, cid = itemOf(x); if id then return id, t, s, el, ic, cid, 0 end end,
        GetItemNameByID = function(x) local _, n = itemOf(x); return n end,
        GetItemIconByID = function() return 134400 end,
        GetItemQualityByID = function(x) local _, _, q = itemOf(x); return q end,
        GetItemCount = function(id) local n = 0; for _, bag in pairs(st.bags) do for _, l in pairs(bag) do if tostring(l):find("item:" .. tostring(id) .. ":", 1, true) then n = n + 1 end end end; return n end,
        GetItemQualityColor = function(q) local c = ({ [0] = { .62, .62, .62, "ff9d9d9d" }, { 1, 1, 1, "ffffffff" }, { .12, 1, 0, "ff1eff00" }, { 0, .44, .87, "ff0070dd" }, { .64, .21, .93, "ffa335ee" }, { 1, .5, 0, "ffff8000" } })[q or 1] or { 1, 1, 1, "ffffffff" }; return c[1], c[2], c[3], c[4] end,
        RequestLoadItemDataByID = function() end, IsEquippableItem = function() return true end, DoesItemExistByID = function() return true end,
        IsItemDataCachedByID = function() return true end, GetItemLink = function() return nil end, GetDetailedItemLevelInfo = function() return 50 end,
        GetItemSpell = function() return nil end, GetItemStats = function() return {} end,
    }
    g.GetItemInfo, g.GetItemCount, g.GetItemIcon = nil, nil, nil -- Forever: C_Item only (Compat.lua)
    g.ITEM_QUALITY_COLORS = {}
    for q = 0, 7 do local r, gg, b, hex = g.C_Item.GetItemQualityColor(q); g.ITEM_QUALITY_COLORS[q] = { r = r, g = gg, b = b, hex = "|c" .. hex, color = { r = r, g = gg, b = b } } end
    g.RAID_CLASS_COLORS = {}
    for _, c in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }) do g.RAID_CLASS_COLORS[c] = { r = .8, g = .8, b = .8, colorStr = "ffcccccc" } end
    g.C_Container = {
        GetContainerNumSlots = function(bag) local b = st.bags[bag]; return b and math.max(#b, 16) or (bag == 0 and 16 or 0) end,
        GetContainerItemLink = function(bag, slot) local b = st.bags[bag]; return b and b[slot] end,
        GetContainerItemInfo = function(bag, slot) local b = st.bags[bag]; local l = b and b[slot]; if l then local id = tonumber(l:match("item:(%d+)")); return { stackCount = 1, itemID = id, hyperlink = l, quality = 2, iconFileID = 134400, isLocked = false } end end,
        GetContainerItemID = function(bag, slot) local b = st.bags[bag]; local l = b and b[slot]; return l and tonumber(l:match("item:(%d+)")) end,
        GetContainerNumFreeSlots = function() return 10, 0 end, PickupContainerItem = function() end, UseContainerItem = function() end,
        GetContainerItemDurability = function() return nil end, SplitContainerItem = function() end,
    }
    g.GetMoney = function() return st.money end
    g.GetCoinTextureString = function(c) return tostring(c) end
    g.Enum = g.Enum or {}
    g.Enum.BagIndex = g.Enum.BagIndex or { Backpack = 0, ReagentBag = 5, Bank = -1 }
    g.Enum.ItemQuality = g.Enum.ItemQuality or { Poor = 0, Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5 }
    g.Enum.TooltipDataType = g.Enum.TooltipDataType or { Item = 0, Unit = 2 }
    g.Enum.ItemClass = g.Enum.ItemClass or { Weapon = 2, Armor = 4, Recipe = 9, Tradegoods = 7, Consumable = 0 }
    g.GetLocale = function() return (opts and opts.locale) or "enUS" end
    g.UnitFactionGroup = function() return "Alliance", "Alliance" end
    g.UnitGUID = function(u) return u == "player" and "Player-1-00000001" or nil end
    g.UnitExists = function(u) return u == "player" end
    g.UnitIsUnit = function(a, b) return a == b end
    g.UnitHealth = function() if M.combat then return M.SECRET end return 4000 end
    g.UnitHealthMax = function() if M.combat then return M.SECRET end return 4000 end
    g.UnitAffectingCombat = function() return M.combat end
    g.UnitIsDeadOrGhost = function() return false end
    g.UnitXP, g.UnitXPMax, g.GetXPExhaustion = function() return 1000 end, function() return 5000 end, function() return nil end
    g.UnitSex = function() return 2 end
    g.UnitInRaid, g.UnitInParty, g.IsInGroup, g.IsInRaid, g.IsInGuild = function() return nil end, function() return false end, function() return false end, function() return false end, function() return true end
    g.GetNumGroupMembers = function() return 0 end
    g.GetGuildInfo = function(u) if u == "player" then return "Aggro", "Member", 3, "Realm" end end
    g.GetNumGuildMembers = function() return 3, 3, 3 end
    g.GetGuildRosterInfo = function(i) local n = ({ "Maltahl", "Brannoc", "Morrabelle" })[i]; if n then return n .. "-Realm", "Member", 3, 60, "Shaman", "Stormwind", "", "", true, 0, "SHAMAN" end end
    g.C_GuildInfo = { GuildRoster = function() end }
    g.GuildRoster = nil
    g.GetZoneText, g.GetRealZoneText, g.GetSubZoneText, g.GetMinimapZoneText = function() return "Stormwind City" end, function() return "Stormwind City" end, function() return "" end, function() return "Stormwind City" end
    g.GetInstanceInfo = function() return "Stormwind City", "none", 0, "", 0, 0, false, 0, 0 end
    g.IsInInstance = function() return false, "none" end
    g.C_Map = { GetBestMapForUnit = function() return 1453 end, GetPlayerMapPosition = function() return { x = 0.5, y = 0.5, GetXY = function() return 0.5, 0.5 end } end,
        GetMapInfo = function(id) return { mapID = id, name = "Stormwind City", mapType = 3, parentMapID = 1415 } end, GetMapChildrenInfo = function() return {} end,
        GetWorldPosFromMapPos = function() return 0, { x = 0, y = 0 } end, GetMapGroupID = function() return nil end,
        GetMapWorldSize = function() return 18000, 12000 end }
    g.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetNumQuestLogEntries = function() return 0, 0 end, GetInfo = function() return nil end,
        GetQuestIDForLogIndex = function() return nil end, GetTitleForQuestID = function() return nil end, IsOnQuest = function() return false end, GetQuestObjectives = function() return {} end }
    g.GetQuestsCompleted = function() return {} end
    g.IsQuestFlaggedCompleted = nil
    g.C_Reputation = { GetNumFactions = function() return 0 end, GetFactionDataByIndex = function() return nil end, GetFactionDataByID = function() return nil end, IsFactionParagon = function() return false end }
    g.GetNumSkillLines = nil
    g.C_TradeSkillUI = { GetAllProfessionTradeSkillLines = function() return {} end, GetProfessionInfoBySkillLineID = function() return nil end, IsTradeSkillReady = function() return false end }
    g.GetProfessions = function() return nil end
    g.C_CVar = { GetCVar = function() return "0" end, SetCVar = function() return true end, GetCVarBool = function() return false end }
    g.GetCVar, g.SetCVar = g.C_CVar.GetCVar, g.C_CVar.SetCVar
    g.PlaySound, g.PlaySoundFile, g.StopSound = function() return true, 1 end, function() return true, 1 end, function() end
    g.SOUNDKIT = setmetatable({}, { __index = function() return 1 end })
    g.IsShiftKeyDown, g.IsControlKeyDown, g.IsAltKeyDown, g.IsModifiedClick = function() return false end, function() return false end, function() return false end, function() return false end
    g.IsMouseButtonDown = function() return false end
    g.GetMouseFoci = function() return {} end
    g.hooksecurefunc = function(t, name, fn)
        if type(t) == "string" then t, name, fn = g, t, name end
        local orig = t[name]
        if type(orig) ~= "function" then error("hooksecurefunc(): " .. tostring(name) .. " is not a function", 2) end
        t[name] = function(...) local r = { orig(...) }; W.safe(fn, ...); return unpack(r) end
    end
    g.securecall = function(fn, ...) if type(fn) == "string" then fn = g[fn] end; return pcall(fn, ...) end
    g.issecurevariable = function() return true, nil end
    g.InCombatLockdown = function() return M.combat end
    g.C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end, SendAddonMessage = function() return true end, IsAddonMessagePrefixRegistered = function() return true end,
        SendAddonMessageLogged = function() return true end }
    g.SendChatMessage = function() end
    g.C_FriendList = { GetNumFriends = function() return 0 end, ShowFriends = function() end }
    g.ChatFrame_AddMessageEventFilter, g.ChatFrame_RemoveMessageEventFilter = function() end, function() end
    g.DEFAULT_CHAT_FRAME = W.CreateFrame("ScrollingMessageFrame", "ChatFrame1", g.UIParent)
    g.SELECTED_CHAT_FRAME = g.DEFAULT_CHAT_FRAME
    g.GameTooltip = W.CreateFrame("GameTooltip", "GameTooltip", g.UIParent, "GameTooltipTemplate")
    g.ItemRefTooltip = W.CreateFrame("GameTooltip", "ItemRefTooltip", g.UIParent, "GameTooltipTemplate")
    g.ShoppingTooltip1 = W.CreateFrame("GameTooltip", "ShoppingTooltip1", g.UIParent, "GameTooltipTemplate")
    g.ShoppingTooltip2 = W.CreateFrame("GameTooltip", "ShoppingTooltip2", g.UIParent, "GameTooltipTemplate")
    g.Minimap = W.CreateFrame("Frame", "Minimap", g.UIParent); g.Minimap:SetSize(140, 140); g.Minimap:SetPoint("TOPRIGHT", -20, -20)
    g.CharacterFrame = W.CreateFrame("Frame", "CharacterFrame", g.UIParent); g.CharacterFrame:SetSize(384, 512); g.CharacterFrame:SetPoint("TOPLEFT", 20, -100); g.CharacterFrame:Hide()
    g.WorldMapFrame = W.CreateFrame("Frame", "WorldMapFrame", g.UIParent); g.WorldMapFrame:Hide()
    g.WorldMapFrame.ScrollContainer = W.CreateFrame("Frame", nil, g.WorldMapFrame)
    g.WorldMapFrame.GetMapID = function() return 1453 end
    g.TooltipDataProcessor = { AddTooltipPostCall = function() end }
    g.C_TooltipInfo = { GetBagItem = function() return nil end, GetHyperlink = function() return nil end }
    g.MenuUtil = { CreateContextMenu = function() end }
    -- the game's Settings window: a canvas category's frame is shown in SettingsPanel.Container (a stand-in, about the real canvas size)
    local cats = {}
    g.Settings = { RegisterCanvasLayoutCategory = function(f, name) cats[name] = f; return { GetID = function() return name end, ID = name } end, RegisterAddOnCategory = function() end,
        OpenToCategory = function(id)
            local f = cats[id]
            if not f then return false end
            local P = g.SettingsPanel
            if not P then
                P = W.CreateFrame("Frame", "SettingsPanel", g.UIParent, "BackdropTemplate"); P:SetSize(920, 724); P:SetPoint("CENTER"); P:SetFrameStrata("HIGH")
                P:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
                P:SetBackdropColor(0.06, 0.06, 0.07, 0.97); P:SetBackdropBorderColor(0.5, 0.5, 0.5, 1)
                P.Container = W.CreateFrame("Frame", nil, P); P.Container:SetPoint("TOPLEFT", 240, -60); P.Container:SetPoint("BOTTOMRIGHT", -20, 50)
            end
            f:SetParent(P.Container); f:ClearAllPoints(); f:SetAllPoints(P.Container); P:Show(); f:Show()
            return true
        end,
        RegisterVerticalLayoutCategory = function(name) return { GetID = function() return name end, ID = name } end }
    g.StaticPopupDialogs = {}
    -- StaticPopup: four dialog frames (StaticPopup1..4) with the text and two buttons, like the client's. A click runs
    -- OnAccept/OnCancel ("clicked") and hides it unless the handler returns true. Showing the same `which` again reuses its frame and
    -- cancels it with "override" (unless noCancelOnReuse); another `which` takes the next free frame, stacked below the last one
    local pops = {}
    for n = 1, 4 do
        local pop = W.CreateFrame("Frame", "StaticPopup" .. n, g.UIParent, "BackdropTemplate")
        pop:SetSize(320, 100); pop:SetFrameStrata("DIALOG"); pop:Hide()
        if n == 1 then pop:SetPoint("TOP", 0, -135) else pop:SetPoint("TOP", pops[n - 1], "BOTTOM", 0, 0) end
        pop:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 2 })
        pop:SetBackdropColor(0.05, 0.05, 0.08, 0.95); pop:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
        pop.text = pop:CreateFontString("StaticPopup" .. n .. "Text", "ARTWORK", "GameFontHighlight"); pop.text:SetPoint("TOP", 0, -16); pop.text:SetWidth(290)
        local function popBtn(i, x)
            local btn = W.CreateFrame("Button", "StaticPopup" .. n .. "Button" .. i, pop, "UIPanelButtonTemplate")
            btn:SetSize(128, 21); btn:SetPoint("BOTTOM", x, 16)
            btn:SetScript("OnClick", function()
                local d = g.StaticPopupDialogs[pop.which]
                local fn = d and (i == 1 and d.OnAccept or d.OnCancel)
                local keep
                if fn then local ok, r = pcall(fn, pop, pop.data, "clicked"); if not ok then W.safe(error, r) end; keep = ok and r end
                if not keep then pop:Hide(); pop.which = nil end
            end)
            return btn
        end
        pop.button1, pop.button2 = popBtn(1, -70), popBtn(2, 70)
        pops[n] = pop
    end
    local function shownAs(which) for _, p in ipairs(pops) do if p:IsShown() and p.which == which then return p end end end
    g.StaticPopup_Show = function(which, a, b, data)
        local d = g.StaticPopupDialogs[which]
        if not d then return nil end
        local pop = shownAs(which)
        if pop then
            if d.OnCancel and not d.noCancelOnReuse then W.safe(d.OnCancel, pop, pop.data, "override") end
        else
            for _, p in ipairs(pops) do if not p:IsShown() then pop = p; break end end
            if not pop then return nil end -- all four in use: the client shows nothing
        end
        pop.which, pop.data = which, data
        pop.text:SetText(string.format(d.text or "", a or "", b or ""))
        pop.button1:SetText(d.button1 or ""); pop.button2:SetText(d.button2 or "")
        pop:SetHeight(pop.text:GetStringHeight() + 64) -- the client's StaticPopup_Resize: as tall as the text
        if d.button2 then pop.button2:Show() else pop.button2:Hide() end
        pop:Show()
        st.popups = st.popups or {}
        st.popups[#st.popups + 1] = { which = which, text = pop.text:GetText(), data = data }
        if d.OnShow then W.safe(d.OnShow, pop, data) end
        return pop
    end
    g.StaticPopup_Hide = function(which) local p = shownAs(which); if p then p:Hide(); p.which = nil end end
    g.StaticPopup_Visible = function(which) local p = shownAs(which); if p then return p:GetName(), p end end
    g.YES, g.NO, g.OKAY, g.CANCEL, g.ACCEPT = "Yes", "No", "Okay", "Cancel", "Accept"
    g.Mixin = function(o, ...) for _, m in ipairs({ ... }) do for k, v in pairs(m) do o[k] = v end end; return o end
    g.CreateFromMixins = function(...) return g.Mixin({}, ...) end
    g.CreateColor = function(r, gg, b, a) return { r = r, g = gg, b = b, a = a or 1, GetRGB = function(s) return s.r, s.g, s.b end, GetRGBA = function(s) return s.r, s.g, s.b, s.a end,
        WrapTextInColorCode = function(s, t) return t end, GenerateHexColor = function() return "ffffffff" end } end
    g.WrapTextInColorCode = function(t) return t end
    g.strtrim = function(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
    g.strsplit = function(sep, s, n) local out = {}; for p in (tostring(s) .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = p end; return unpack(out) end
    g.strjoin = function(sep, ...) return table.concat({ ... }, sep) end
    g.tinsert, g.tremove, g.wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end; return t end
    g.strlower, g.strupper, g.strfind, g.strsub, g.strlen, g.gsub, g.strmatch, g.strbyte, g.strchar, g.strrep = string.lower, string.upper, string.find, string.sub, string.len, string.gsub, string.match, string.byte, string.char, string.rep
    g.floor, g.ceil, g.abs, g.min, g.max, g.mod, g.sqrt = math.floor, math.ceil, math.abs, math.min, math.max, math.fmod, math.sqrt
    g.tContains = function(t, v) for _, x in pairs(t) do if x == v then return true end end; return false end
    g.CopyTable = function(t) local function c(x) if type(x) ~= "table" then return x end; local o = {}; for k, v in pairs(x) do o[k] = c(v) end; return o end; return c(t) end
    g.GetRealmName = function() return "Realm" end
    g.GetNormalizedRealmName = function() return "Realm" end
    g.BNGetInfo = function() return nil, "Maltahl#2231" end
    g.GetCurrentRegion, g.GetCurrentRegionName = function() return 3 end, function() return "EU" end
    g.IsLoggedIn = function() return true end
    g.GetServerTime = g.GetServerTime
    g.C_DateAndTime = { GetCurrentCalendarTime = function() local t = os.date("*t", g.time()); return { year = t.year, month = t.month, monthDay = t.day, weekday = t.wday, hour = t.hour, minute = t.min } end,
        GetServerTimeLocal = function() return g.time() end }
    g.C_Calendar = { GetNumDayEvents = function() return 0 end, OpenCalendar = function() end, GetMonthInfo = function() return { numDays = 31, firstWeekday = 1, month = 12, year = 2026 } end }
    -- the auction house (Forever: the modern engine's C_AuctionHouse; full scans through ReplicateItems): st.ah.items =
    -- { {id, buyout (per stack), count, owner, name, quality} }; ReplicateItems answers REPLICATE_ITEM_LIST_UPDATE a moment later
    local function ahItem(i) return st.ah.items[i + 1] end
    g.C_AuctionHouse = {
        ReplicateItems = function() st.ahQueried = (st.ahQueried or 0) + 1; g.C_Timer.After(0.5, function() W.Fire("REPLICATE_ITEM_LIST_UPDATE") end) end,
        GetNumReplicateItems = function() return #st.ah.items end,
        GetReplicateItemInfo = function(i)
            local a = ahItem(i)
            if a then return a.name or ("Item " .. a.id), 134400, a.count or 1, a.quality or 2, true, 50, 0, 0, 0, a.buyout or 0, 0, false, nil, a.owner or "Someone", nil, 0, a.id, true end
        end,
        GetReplicateItemLink = function(i) local a = ahItem(i); return a and link(a.id) end,
        GetReplicateItemTimeLeft = function() return 3 end,
        GetOwnedAuctions = function() return st.ah.owned or {} end, GetNumOwnedAuctions = function() return #(st.ah.owned or {}) end,
        GetAuctionHouseFaction = function() return 1 end, IsThrottledMessageSystemReady = function() return true end,
    }
    g.QueryAuctionItems, g.GetNumAuctionItems, g.GetAuctionItemInfo = nil, nil, nil -- the classic AH API is not there
    g.GetLootRollItemInfo = function(id) local r = st.roll and st.roll[id]; if r then return 134400, r.name or ("Item " .. r.id), r.count or 1, r.quality or 3, r.bop or true, true, true, false end end
    g.GetLootRollItemLink = function(id) local r = st.roll and st.roll[id]; return r and link(r.id) end
    g.GetLootRollTimeLeft = function() return 60000 end
    g.GroupLootFrame1 = W.CreateFrame("Frame", "GroupLootFrame1", g.UIParent); g.GroupLootFrame1:SetSize(250, 60); g.GroupLootFrame1:SetPoint("CENTER", 0, 200); g.GroupLootFrame1:Hide()
    g.GetNumLootItems = function() return 0 end
    g.GetLootSourceInfo = function() return nil end
    g.GetLootSlotLink = function() return nil end
    g.CombatLogGetCurrentEventInfo = nil -- Forever: there is no combat log (absent, not restricted)
    g.C_CombatLog = nil
    g.C_DamageMeter = nil
    g.GetTradePlayerItemLink, g.GetTradeTargetItemLink = function() return nil end, function() return nil end
    g.GetPlayerTradeMoney, g.GetTargetTradeMoney = function() return 0 end, function() return 0 end
    g.GetInboxNumItems = function() return 0, 0 end
    g.GetNumTalentTabs = function() return 3 end
    g.GetSpecialization = nil
    g.GetSpellInfo = nil
    g.C_Spell = { GetSpellInfo = function(id) return { name = "Spell " .. tostring(id), iconID = 136243, spellID = id } end, GetSpellName = function(id) return "Spell " .. tostring(id) end,
        GetSpellTexture = function() return 136243 end, IsSpellKnown = function() return false end, DoesSpellExist = function() return true end }
    g.IsSpellKnown, g.IsPlayerSpell = function() return false end, function() return false end
    g.GetNumTrainerServices = function() return 0 end
    g.GetMerchantNumItems = function() return 0 end
    g.GetBindLocation = function() return "Ironforge" end
    g.GetAccountExpansionLevel, g.GetExpansionLevel = function() return 0 end, function() return 0 end
    g.MAX_PLAYER_LEVEL = 60
    g.UIErrorsFrame = W.CreateFrame("ScrollingMessageFrame", "UIErrorsFrame", g.UIParent)
    g.RaidNotice_AddMessage = function() end
    g.RaidWarningFrame = W.CreateFrame("Frame", "RaidWarningFrame", g.UIParent)
    g.ChatEdit_InsertLink, g.ChatEdit_GetActiveWindow = function() return false end, function() return nil end
    g.HandleModifiedItemClick = function() return false end
    g.DressUpItemLink = function() end
    g.ToggleDropDownMenu, g.CloseDropDownMenus = function() end, function() end
    g.SetItemRef = function() end
    g.ReloadUI = function() st.reloaded = true end
    g.ShowUIPanel, g.HideUIPanel = function(f) if f then f:Show() end end, function(f) if f then f:Hide() end end
    g.PixelUtil = { SetSize = function(f, w, h) f:SetSize(w, h) end, SetPoint = function(f, ...) f:SetPoint(...) end, SetWidth = function(f, w) f:SetWidth(w) end,
        SetHeight = function(f, h) f:SetHeight(h) end, GetNearestPixelSize = function(v) return v end }
    g.EventRegistry = { RegisterCallback = function() end, TriggerEvent = function() end, RegisterFrameEventAndCallback = function() end }
    g.GetBuildInfo = function() return "1.60.1", "71139", "Dec 8 2026", 16001 end
    g.SetPortraitTexture = function(t) if t and t.SetTexture then t:SetTexture("Interface\\CharacterFrame\\TempPortrait") end end
    -- the group: st.group = { { name, class, dmg, heal, guild, me = true }, ... } as raid1..n (or party1..4 + player when <= 5)
    local function member(u)
        local grp = st.group
        if not grp then return u == "player" and st.me or nil end
        if u == "player" then for _, m in ipairs(grp) do if m.me then return m end end end
        local n = tonumber(tostring(u):match("^raid(%d+)$"))
        if n then return #grp > 5 and grp[n] or nil end
        n = tonumber(tostring(u):match("^party(%d+)$"))
        if n and #grp <= 5 then local i = 0; for _, m in ipairs(grp) do if not m.me then i = i + 1; if i == n then return m end end end end
    end
    st.member = member
    st.me = { name = (opts and opts.char and opts.char.name) or "Torpor", class = "SHAMAN", me = true }
    g.UnitName = function(u) if u == "boss1" and st.boss then return st.boss.name end; local m = member(u); if m then return m.name end; return nil end
    g.UnitFullName = function(u) local m = member(u); if m then return m.name, "Realm" end end
    g.UnitClass = function(u) local m = member(u); if m then local c = m.class or "SHAMAN"; return c:sub(1, 1) .. c:sub(2):lower(), c end end
    g.UnitExists = function(u) if u == "boss1" then return st.boss ~= nil end; return member(u) ~= nil end
    g.UnitIsUnit = function(a, b) local x, y = member(a), member(b); return x ~= nil and x == y end
    g.UnitIsInMyGuild = function(u) local m = member(u); return m and (m.guild or m.me) or false end
    g.UnitIsConnected = function(u) return member(u) ~= nil end
    g.UnitIsAFK = function() return false end
    g.IsInRaid = function() return st.group ~= nil and #st.group > 5 end
    g.IsInGroup = function() return st.group ~= nil end
    g.UnitInRaid = function(u) return g.IsInRaid() and member(u) ~= nil and 1 or nil end
    g.UnitInParty = function(u) return st.group ~= nil and member(u) ~= nil end
    g.GetNumGroupMembers = function() return st.group and #st.group or 0 end
    -- the damage meter (Forever's C_DamageMeter, feature-detected): each member's dmg/heal; nothing readable in combat (secret)
    g.Enum.DamageMeterType = { DamageDone = 0, HealingDone = 1, DamageTaken = 2, Interrupts = 3, Dispels = 4 }
    g.Enum.DamageMeterSessionType = { Overall = 0, Current = 1 }
    g.C_DamageMeter = { IsDamageMeterAvailable = function() return st.group ~= nil end, GetCombatSessionFromType = function(sess, attr)
        local src = {}
        for _, m in ipairs(st.group or {}) do
            local v = attr == 0 and m.dmg or attr == 1 and m.heal or attr == 2 and m.taken or 0
            if sess == 1 then v = math.floor((v or 0) / 10) end
            if M.combat then v = M.SECRET end
            src[#src + 1] = { name = m.name, classFilename = m.class, totalAmount = v }
        end
        return { combatSources = src }
    end }
    -- where the player is: st.instance = { name, type ("party"/"raid"), id (instanceID), zone }; nil = Stormwind
    -- positions in the instance (yards): st.pos(unit, t) -> x, y (nil: no data); the boss: st.boss = { name, hp 0..1 }
    g.UnitPosition = function(u)
        if u == "boss1" and st.boss then return 0, 0, 0, st.instance and st.instance.id or 0 end
        local x, y
        if st.pos then x, y = st.pos(u, g.GetTime()) end
        if x then return x, y, 0, st.instance and st.instance.id or 0 end
    end
    -- the flight master: st.taxi = { { name = "Ironforge, Dun Morogh", x, y, type = "CURRENT"|"REACHABLE" } }, st.onTaxi
    g.NumTaxiNodes = function() return #(st.taxi or {}) end
    g.TaxiNodeName = function(i) local n = st.taxi and st.taxi[i]; return n and n.name end
    g.TaxiNodeGetType = function(i) local n = st.taxi and st.taxi[i]; return n and (n.type or "REACHABLE") end
    g.TaxiNodePosition = function(i) local n = st.taxi and st.taxi[i]; if n then return n.x, n.y end end
    g.GetNumRoutes = function() return 1 end
    g.TaxiGetNodeSlot = function(i, h, src) if src then for k, n in ipairs(st.taxi or {}) do if n.type == "CURRENT" then return k end end end; return i end
    g.GetTaxiMapID = function() return 1415 end
    g.TakeTaxiNode = function(i) st.tookTaxi = i end
    g.TaxiRequestEarlyLanding = function() st.earlyLanding = true end
    g.UnitOnTaxi = function(u) return u == "player" and st.onTaxi or false end
    g.GetInstanceInfo = function() local i = st.instance; if i then return i.name, i.type, 0, "", i.size or 5, 0, false, i.id end; return "Stormwind City", "none", 0, "", 0, 0, false, 0 end
    g.IsInInstance = function() local i = st.instance; if i then return true, i.type end; return false, "none" end
    g.GetZoneText = function() return st.instance and (st.instance.zone or st.instance.name) or st.zone or "Stormwind City" end
    g.GetRealZoneText = g.GetZoneText
    -- the item cache: st.cold = true makes every item unknown until H.loadItems() (GET_ITEM_INFO_RECEIVED), as after a fresh login
    local cached, waiting = {}, {}
    local info = g.C_Item.GetItemInfo
    g.C_Item.GetItemInfo = function(x)
        local id = tonumber(x) or tonumber(tostring(x):match("item:(%d+)"))
        if st.cold and id and not cached[id] then waiting[id] = true; return nil end
        return info(x)
    end
    g.C_Item.GetItemNameByID = function(x) local n = g.C_Item.GetItemInfo(x); return n end
    g.C_Item.IsItemDataCachedByID = function(id) return not st.cold or cached[tonumber(id)] == true end
    g.C_Item.RequestLoadItemDataByID = function(id) id = tonumber(id); if id and st.cold and not cached[id] then waiting[id] = true end end
    local loads = {}
    g.Item = { CreateFromItemID = function(_, id)
        local o = { id = tonumber(id) }
        function o.ContinueOnItemLoad(self, fn) if not st.cold or cached[self.id] then W.safe(fn) else waiting[self.id] = true; loads[#loads + 1] = { self.id, fn } end end
        function o.IsItemDataCached(self) return not st.cold or cached[self.id] == true end
        function o.GetItemID(self) return self.id end
        function o.GetItemName(self) return (g.C_Item.GetItemInfo(self.id)) end
        function o.GetItemLink(self) local _, l = g.C_Item.GetItemInfo(self.id); return l end
        function o.IsItemEmpty() return false end
        return o
    end }
    g.Item.CreateFromItemLink = function(_, l) return g.Item:CreateFromItemID(tonumber(tostring(l):match("item:(%d+)"))) end
    function st.loadItems()
        local ids = {}
        for id in pairs(waiting) do ids[#ids + 1] = id end
        table.sort(ids)
        waiting = {}
        for _, id in ipairs(ids) do cached[id] = true end
        local l = loads; loads = {}
        for _, x in ipairs(l) do W.safe(x[2]) end
        for _, id in ipairs(ids) do W.Fire("GET_ITEM_INFO_RECEIVED", id, true); W.Fire("ITEM_DATA_LOAD_RESULT", id, true) end
        return #ids
    end
    return st
end

-- wraps every test_* of T so the globals it sets (CreateFrame, IsInGroup, C_Timer, ...) do not leak into later test files
function M.sandbox(T)
    for k, f in pairs(T) do
        if type(f) == "function" and k:find("^test_") then
            T[k] = function()
                local saved = {}
                for n, v in pairs(_G) do saved[n] = v end
                local ok, err = xpcall(f, function(e) return debug.traceback(tostring(e), 2) end)
                for n in pairs(_G) do if saved[n] == nil then _G[n] = nil end end
                for n, v in pairs(saved) do _G[n] = v end
                if not ok then error(err, 0) end
            end
        end
    end
    return T
end

return M
