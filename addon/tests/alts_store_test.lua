-- F357 account-wide alt data store (owner-only), clean-room spec wow-forever-cleanroom/specs/alts-datastore.md section 7.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- event frames: every CreateFrame records its OnEvent; fire(e, ...) runs them all
local handlers
local function frame()
    local f = { ev = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "RegisterEvent" then return function(s, e) s.ev[e] = true end end
        if k == "SetScript" then return function(s, n, fn) if n == "OnEvent" then handlers[#handlers + 1] = { f = s, fn = fn } end end end
        return function() end
    end })
end
local function fire(e, ...) for _, h in ipairs(handlers) do if h.f.ev[e] then h.fn(h.f, e, ...) end end end

-- a Forever player: UnitName gives first name and surname; GetRealmName empty, the normalised name the server form
local function forever(over)
    over = over or {}
    Mock.reset({ globals = over.globals })
    handlers = {}
    _G.CreateFrame = frame
    _G.C_Timer = nil
    _G.UnitName = function() return "Maltahl", "Furyvein" end
    _G.GetRealmName = function() return "" end
    _G.GetNormalizedRealmName = function() return "CAMWOWEU4Realm8PvP" end
    _G.UnitGUID = function() return "Player-1-0001" end
    _G.UnitFactionGroup = function() return "Horde" end
    _G.time = function() return over.now or 1000000 end
    _G.GetMoney = function() return 12345 end
    local bags = over.bags or {}
    _G.C_Container = {
        GetContainerNumSlots = function(b) return #(bags[b] or {}) end,
        GetContainerItemLink = function(b, s) return (bags[b] or {})[s] end,
        GetContainerItemInfo = function(b, s) local l = (bags[b] or {})[s]; return l and { stackCount = 2 } or nil end,
    }
    _G.Enum = { BagIndex = { ReagentBag = 5, Keyring = -2 } }
    return Mock.load(unpack(over.files or { "Json", "Export", "Chars", "Alts" }))
end
local function link(id, rest) return "|Hitem:" .. id .. (rest or ":0:0:0:0:0:0:0:60") .. "|h[x]|h" end

function T.test_key_first_surname_realm_normalised()
    local ns = forever()
    eq(ns.CharKey(), "Maltahl Furyvein-PvP")
    eq(ns.RealmName(), "PvP")
    _G.GetRealmName = function() return "Doomhowl" end
    eq(ns.RealmName(), "Doomhowl", "a realm without a type keeps its name")
    _G.GetRealmName, _G.GetNormalizedRealmName = function() return "" end, nil
    _G.UnitFullName = function() return "Maltahl", "" end
    eq(ns.RealmName(), "?", "nothing readable")
    local e = ns.Chars.Save()
    eq(e.name, "Maltahl"); eq(e.surname, "Furyvein"); eq(e.guid, "Player-1-0001"); eq(e.faction, "Horde")
    eq(ns.Chars.DisplayName(e), "Maltahl Furyvein", "full name, no '?' realm")
end

function T.test_first_name_key_migrated_on_login()
    local ns = forever()
    _G.TorporSimDB = {
        chars = {
            ["Maltahl-"] = { name = "Maltahl", realm = "", class = "shaman", journey = { v = 1 }, bank = { { 5, 1 } }, bankAt = 7 },
            ["Maltahl-Other"] = { name = "Maltahl", realm = "Other", class = "mage", journey = { v = 9 } }, -- another character
            ["Maltahl Furyvein-CAMWOWEU4Realm8PvP"] = { name = "Maltahl", class = "shaman", replays = { v = 2 } }, -- the other realm spelling
            ["Maltahl Stormhide-PvP"] = { name = "Maltahl", surname = "Stormhide", class = "shaman", replays = { v = 3 } }, -- another surname
        },
        transfers = { jobs = { { from = "Maltahl-", to = "Alt-", state = "open" }, { from = "Alt-", to = "Maltahl-", state = "sent" } } },
        craftAlts = { ["Maltahl-"] = { name = "Maltahl", profs = {} } },
    }
    local e = ns.Chars.Save()
    local d = _G.TorporSimDB
    eq(d.chars["Maltahl-"], nil, "old key gone")
    eq(d.chars["Maltahl Furyvein-PvP"], e)
    eq(e.journey.v, 1, "journey kept"); eq(e.bankAt, 7, "bank kept")
    eq(d.chars["Maltahl-Other"].journey.v, 9, "the mage is another character")
    eq(e.replays.v, 2, "the other realm spelling merged"); eq(d.chars["Maltahl Furyvein-CAMWOWEU4Realm8PvP"], nil)
    eq(d.chars["Maltahl Stormhide-PvP"].replays.v, 3, "another surname is another character")
    eq(d.transfers.jobs[1].from, "Maltahl Furyvein-PvP"); eq(d.transfers.jobs[2].to, "Maltahl Furyvein-PvP")
    assert(d.craftAlts["Maltahl Furyvein-PvP"] and not d.craftAlts["Maltahl-"], "craft mirror rekeyed")
end

function T.test_bank_only_written_while_open()
    local ns = forever({ bags = { [0] = { link(10) }, [-1] = { link(20), link(30, ":1900:0:0:0:0:-12:0:60") }, [-2] = { link(40) }, [5] = { link(50) } } })
    fire("BAG_UPDATE_DELAYED")
    local d = _G.TorporSimDB
    local e = d.chars[ns.CharKey()]
    eq(e and e.bank, nil, "no bank before a visit")
    fire("BANKFRAME_OPENED")
    e = d.chars[ns.CharKey()]
    eq(#e.bank, 2); eq(e.bankAt, 1000000)
    eq(e.bank[2][3], "item:30:1900:0:0:0:0:-12", "a suffixed item keeps its item string")
    eq(d.bank, nil, "the old Level.lua bank cache is not written")
    -- keyring and reagent bag are their own locations; the reagent bag also counts as carried
    eq(ns.Chars.Items(e, "keyring")[1][1], 40)
    eq(ns.Chars.Items(e, "reagent")[1][1], 50)
    local carried = {}
    for _, it in ipairs(ns.Chars.Items(e, "bags")) do carried[it[1]] = true end
    assert(carried[10] and carried[50] and not carried[40], "bags = carried bags + reagent bag")
    -- Level/Export read the bank from the store: equippables with their suffix
    local bank = ns.BankEquippables()
    eq(#bank, 2); eq(bank[2].random_suffix, -12); eq(bank[2].loc, "bank")
    fire("BANKFRAME_CLOSED")
    _G.C_Container.GetContainerNumSlots = function() return 0 end
    fire("BAG_UPDATE_DELAYED")
    eq(#d.chars[ns.CharKey()].bank, 2, "closed bank: the snapshot stays")
end

function T.test_mail_to_alt_appears_in_post_then_replaced_by_inbox()
    local ns = forever()
    local A = ns.Alts
    _G.TorporSimDB = { chars = { ["Bank Alt-PvP"] = { name = "Bank", class = "mage" } } }
    A.Posted("Bank Alt-PvP", { { 7, 3 } }, 500)
    local alt = _G.TorporSimDB.chars["Bank Alt-PvP"]
    eq(ns.Chars.Items(alt, "mail")[1][2], 3, "in the post")
    eq(alt.mailIn[1].from, "Maltahl"); eq(alt.mailIn[1].money, 500); eq(alt.mailIn[1].post, true)
    -- the alt logs in and opens its mailbox: the real inbox replaces the guess
    local saved = _G.TorporSimDB
    ns = forever({ files = { "Json", "Export", "Chars", "Mailbox", "Alts" } }); A = ns.Alts -- F363: Mailbox.lua is the one inbox reader
    _G.TorporSimDB = saved
    _G.UnitName = function() return "Bank", "Alt" end
    _G.GetInboxNumItems = function() return 1 end
    _G.GetInboxHeaderInfo = function() return nil, nil, "Someone", "Hi", 10, 0, 29.5, 1 end
    _G.GetInboxItemLink = function(_, a) return a == 1 and link(9) or nil end
    _G.GetInboxItem = function(_, a) if a == 1 then return "Nine", 9, "tex", 4 end end
    A.ScanMail()
    local mail = ns.Chars.Items(alt, "mail")
    eq(#mail, 1); eq(mail[1][1], 9); eq(mail[1][2], 4)
    eq(alt.mailIn[1].from, "Someone"); eq(alt.mailIn[1].expiresAt, 1000000 + math.floor(29.5 * 86400))
    eq(alt.mailIn[1].post, nil)
end

function T.test_rested_projection_resting_vs_not()
    local ns = forever()
    local C = ns.Chars
    local e = { xp = 0, xpMax = 1000, rested = 100, restedAt = 0, resting = true, level = 30 }
    eq(C.RestedNow(e, 8 * 3600), 150, "+5 % of a level per 8 h resting")
    eq(C.RestedNow({ xpMax = 1000, rested = 100, restedAt = 0, resting = false }, 8 * 3600), 112.5, "a quarter outside an inn")
    eq(C.RestedNow(e, 1000 * 3600), 1500, "cap 150 % of a level")
    eq(C.RestedPct(e, 8 * 3600), 15)
end

function T.test_cooldown_absolute_time()
    local ns = forever({ now = 5000 })
    _G.C_TradeSkillUI = {
        GetAllRecipeIDs = function() return { 11, 12 } end,
        GetRecipeCooldown = function(id) if id == 11 then return 3600 end return 0 end,
    }
    ns.Alts.ScanCooldowns()
    local e = _G.TorporSimDB.chars[ns.CharKey()]
    eq(e.cds[11], 5000 + 3600); eq(e.cds[12], nil)
    local due = ns.Alts.Cooldowns(e, 5000 + 3601)
    eq(due[1].id, 11); eq(due[1].ready, true)
end

function T.test_quests_and_played_and_auctions()
    local ns = forever()
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return 2 end,
        GetInfo = function(i) if i == 1 then return { isHeader = true, title = "Zone" } end return { questID = 77, title = "Rats", level = 12 } end,
        IsComplete = function(id) return id == 77 end,
    }
    ns.Alts.ScanQuests()
    local e = _G.TorporSimDB.chars[ns.CharKey()]
    eq(e.quests[77].t, "Rats"); eq(e.quests[77].done, true)
    ns.Alts.OnPlayed(7200)
    eq(e.played, 7200); eq(e.playedAt, 1000000)
    _G.C_AuctionHouse = { GetOwnedAuctions = function() return { { itemKey = { itemID = 5 }, quantity = 2, status = 0 }, { itemKey = { itemID = 6 }, quantity = 1, status = 1 } } end }
    ns.Alts.ScanAuctions()
    local ah = ns.Chars.Items(e, "ah")
    eq(#ah, 1, "a sold auction is not on the AH"); eq(ah[1][1], 5); eq(ah[1][2], 2)
    assert(ns.Chars.LocAt(e, "ah") == 1000000)
end

function T.test_forget_wipes_mail_and_auctions()
    local ns = forever()
    _G.TorporSimDB = { chars = { ["Bank Alt-PvP"] = { loc = { mail = { { 1, 1 } }, ah = { { 2, 1 } } }, mailIn = { {} } } },
        craftAlts = { ["Bank Alt-PvP"] = {} }, bank = { ["Bank Alt-PvP"] = {} } }
    ns.Chars.Forget("Bank Alt-PvP")
    eq(_G.TorporSimDB.chars["Bank Alt-PvP"], nil); eq(_G.TorporSimDB.craftAlts["Bank Alt-PvP"], nil); eq(_G.TorporSimDB.bank["Bank Alt-PvP"], nil)
end

function T.test_charjson_excludes_private_fields()
    local ns = forever()
    local e = ns.Chars.Save()
    e.loc = { mail = { { 1, 1 } }, ah = { { 2, 1 } }, keyring = { { 3, 1 } } }
    e.mailIn, e.cds, e.quests, e.played = { { from = "SecretSender" } }, { [11] = 1 }, { [77] = { t = "SecretQuest" } }, 999
    ns.Chars.Cache()
    local j = _G.TorporSimDB.chars[ns.CharKey()].charJson
    assert(type(j) == "string" and #j > 10, "export built")
    for _, k in ipairs({ "mailIn", "SecretSender", "SecretQuest", '"cds"', '"quests"', '"played"', '"loc"', '"keyring"' }) do
        assert(not j:find(k, 1, true), "charJson carries " .. k)
    end
    for _, k in ipairs(ns.Alts.PRIVATE) do assert(not j:find('"' .. k .. '"', 1, true), "charJson carries " .. k) end
end

function T.test_no_comm_send_of_alt_fields()
    local sent = {}
    local ns = forever({ globals = { C_ChatInfo = { SendAddonMessage = function(...) sent[#sent + 1] = { ... } end }, SendAddonMessage = function(...) sent[#sent + 1] = { ... } end } })
    ns.Comm = setmetatable({}, { __index = function() return function(...) sent[#sent + 1] = { ... } end end })
    _G.GetInboxNumItems = function() return 0 end
    for _, e in ipairs({ "PLAYER_LOGIN", "MAIL_INBOX_UPDATE", "OWNED_AUCTIONS_UPDATED", "QUEST_LOG_UPDATE", "TRADE_SKILL_LIST_UPDATE", "PLAYER_UPDATE_RESTING",
        "BANKFRAME_OPENED", "BAG_UPDATE_DELAYED", "PLAYER_LOGOUT" }) do fire(e) end
    fire("TIME_PLAYED_MSG", 100, 10)
    ns.Alts.Posted("X-Y", { { 1, 1 } }, 0)
    eq(#sent, 0, "nothing of the alt store leaves on comms")
end

function T.test_john_tools_are_actions_without_alt_data()
    local ns = forever({ files = { "Json", "Export", "Chars", "Tools", "Alts" } })
    local opened
    ns.UI = { Open = function(tab) opened = tab end }
    _G.TorporSimDB = { chars = { ["Bank Alt-PvP"] = { name = "Bank", surname = "Alt", class = "mage" } } }
    local r = ns.Tools.Call("alts.open", { name = "bank alt" })
    assert(r.ok and r.r == true, tostring(r.err)); eq(opened, "chars")
    eq(ns.Chars.Selected(), "Bank Alt-PvP")
    eq(ns.Tools.Call("alts.open", { name = "nobody" }).r, false)
    for _, t in ipairs(ns.Tools.List()) do
        if t.name:find("^alts%.") then eq(t.kind, "action", t.name .. " returns no alt data") end
    end
end

-- review r1: Trail/Journey/RunCard write under the new key at PLAYER_ENTERING_WORLD, before the first (debounced) save; the old key's
-- history must move over before that, not be dropped because the new entry already has the field
function T.test_migration_runs_before_other_modules_write()
    local ns = forever()
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.TorporSimDB = { chars = { ["Maltahl-"] = { name = "Maltahl", class = "shaman", trail = { v = 1, chunks = { { m = 1, s = 5, d = "0,1" } } } } } }
    fire("ADDON_LOADED", "TorporSim")
    -- a module's first write (Trail.lua trail()): key, entry, field
    local d, k = _G.TorporSimDB, ns.CharKey()
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    if type(d.chars[k].trail) ~= "table" then d.chars[k].trail = { v = 1, chunks = {} } end
    ns.Chars.Save()
    eq(#d.chars["Maltahl Furyvein-PvP"].trail.chunks, 1, "old trail kept")
    eq(d.chars["Maltahl-"], nil, "old key gone")
end

-- review r1: Wanted's owned set (OwnedItems: Armory, Overlay, Planner) still counts the bank after Level.lua stopped writing TorporSimDB.bank
function T.test_owned_items_include_store_bank()
    local ns = forever({ files = { "Json", "Export", "Wanted", "Chars", "Alts" }, bags = { [-1] = { link(20) } } })
    _G.C_Item = { IsEquippableItem = function() return true end }
    fire("BANKFRAME_OPENED")
    assert(ns.OwnedItems()[20], "bank item owned")
end

-- every test puts the globals it touched back (later test files run in the same Lua state)
local TOUCHED = { "CreateFrame", "C_Timer", "UnitName", "GetRealmName", "GetNormalizedRealmName", "UnitGUID", "UnitFactionGroup", "time", "GetMoney",
    "C_Container", "Enum", "UnitFullName", "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxItemLink", "GetInboxItem", "C_TradeSkillUI", "C_QuestLog",
    "C_AuctionHouse", "C_ChatInfo", "SendAddonMessage", "TorporSimDB", "TorporSim", "UnitClass", "C_Item" }
local out = {}
for name, fn in pairs(T) do
    out[name] = function()
        local saved = {}
        for _, k in ipairs(TOUCHED) do saved[k] = _G[k] end
        local ok, err = pcall(fn)
        for _, k in ipairs(TOUCHED) do _G[k] = saved[k] end
        if not ok then error(err, 0) end
    end
end
return out
