-- TorporSim: settings (/tsim options, Interface Options), "what's new" once per update and the gentle export reminder.
-- Stored per account in TorporSimDB.settings (defaults below); other modules read ns.Settings.Get(key) lazily, so a missing
-- Settings.lua changes nothing. Every client call under pcall; nothing runs in combat.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Settings = S

local DEFAULTS = { sessionPanel = false, tips = true, tipsBeyond20 = false, queueAutoShow = true, calendarExport = true,
    exportReminder = true, mailExpiry = true, altTasks = true, timerDefault = 30,
    mailHold = true, mailKeepPlayer = true, mailPauseCombat = true, mailPace = 0.15, -- F363 Mailbox.lua: stranger-gold hold, keep player letters, pause in combat, collect pace (s)
    guildLore = true, guildDrops = true, guildQuests = true, reduceMotion = false, headerAccent = true, fontScale = 100, johnVoice = false, johnSpeaks = true, johnFont = "normal", trail = true, runCard = true, timer = true, toasts = true, levelBurst = true, marketWithAH = true,
    calendarMonth = false, keepGuildChat = true, hideAvoided = true, priceWindow = 7, flightTimer = true, flightLock = false, shipTimers = true, shipShare = true, shipZoneList = false, flightChime = true, flightArrow = true, farmPopup = true, farmTips = true,
    rollAdvice = true, rollMilestone = true, rollBars = true, rollAutoGreed = false, rollAutoPass = false, rollNeedPct = 1, runFollowLeader = false, runShare = false,
    guildBot = false, fieldCount = false,
    bossTimeline = true,
    replacedPct = false, bisAlert = true, bisAlertSound = false, -- 4.20 gear: Level.lua upgrade % base, BiS.lua drop alert
    lootKeep = false, lootKeepMethod = "freeforall", -- F279 Raid.lua: party leader keeps the loot method (off by default)
    pvpLadder = false, -- F112 PvpLadder.lua: record my kill streaks and duels (this computer only, off by default)
    tradeGuard = true, autoCombatLog = false, rareAlert = false, rareAlertSound = false, rareAlertKilled = false, rareTimers = false, -- F078 Attempts.lua: share rare sightings (also needs consent raretimers); F204 Rares.lua: the rare-nearby alert (spec: off by default)
    radar = false, radarSound = false, radarTag = true, -- F079 Radar.lua: enemy player radar (open world), ping, KOS nameplate tag
    palette = true, keepWhispers = true, farmFocus = true, farmAuto = true, healerRegen = false, debuffSound = false, effLine = false, effParts = "eff_both", effUsePower = true, effUseTalents = true, effDecimals = 1, questItemButton = true, chatSkin = false, chatSkinShort = true, chatSkinClass = true, chatSkinUrl = true, chatSkinSize = 0, chatEmotes = false, chatEmotesArt = true, games = true, novaReset = false, heatMap = false,
    tipBudget = 3, tipKey = "ALT", tipCombat = 1, tipHint = true, mountFarm = true, mountSave = true, epicFarm = true, epicSave = true,
    partyQuestGrid = false, -- F227 PartyQuests.lua: answer and ask the party quest grid (also needs consent "partyquests"; off by default)
    pinTomTom = true, waySmart = true, followPolestar = false, mapTown = true, mapLevels = true, wbuffAlerts = true, shopMarks = true, enchantText = true,
    badList = false, -- F165 Guild.lua: private bad-player list + group warning (owner-only, never shared, off by default)
    autoOpen = false,
    trainAll = false, -- F044 Trainer.lua: Train all button docked to the class trainer (spec: off by default)
    scoutOn = false, scoutAlert = true, scoutKey = "SHIFT", tipTeach = "key", fishNoLure = false, fishAutoLoot = true, fishLoud = false, fishKey = "",
    tipOtherSpecs = false, tipAltsSelf = false, tipAltsWorn = true, tipAltsMail = true, tipAltsAH = true, tipAltsFaction = false, tipAltsRealm = false, tipHelps = true } -- Tooltip.lua: compact lines (2/3/0 = only with the key), full-mode key (ALT/CTRL/NONE = always full), lines in combat -- calendarMonth: the guild calendar opens on the month grid (else this week + next)
local TIMER_MIN, TIMER_MAX = 15, 120
local JOHN_FONTS = { small = true, normal = true, large = true } -- text size of the John window
-- label, key for the options panel checkboxes
local CHECKS = {
    { "sessionPanel", "Show the session panel at login" }, { "heatMap", "Kill heat map: show where I kill on the world map and minimap" }, { "farmFocus", "Farm focus: hold toasts and popups while a farm run is going" }, { "farmAuto", "Start a farm run when I loot an open-world corpse" },
    { "tips", "Tips for new players" },
    { "tipsBeyond20", "Show tips beyond level 20" }, { "queueAutoShow", "Open the craft queue with the trade skill window" },
    { "calendarExport", "Send the game calendar with the export" }, { "exportReminder", "Remind me when my export is old" },
    { "altTasks", "Alt task list: ready profession cooldowns, mail waiting and the shopping list across your characters (out of combat)" },
    { "mailExpiry", "At login: name characters whose mail with items or gold expires within 3 days" },
    { "mailHold", "Mail: hold gold from strangers (never collected; Return, Trust or Take anyway)" },
    { "mailKeepPlayer", "Mail: Collect All leaves letters from players (pick From players on purpose)" },
    { "mailPauseCombat", "Mail: pause collecting in combat" },
    { "guildLore", "Guild data: zone lore toast on entering a new zone" }, { "guildDrops", "Guild data: drop rate line on item tooltips" },
    { "guildQuests", "Guild data: quest chain lines on quest tooltips" }, { "reduceMotion", "Reduce motion (no fading toasts)" }, { "headerAccent", "Seasonal and raid-night tint on the window header" },
    { "toasts", "Show notices as toasts (off: chat lines)" }, { "levelBurst", "Golden burst when you level up" },
    { "effLine", "Spell tooltips: show mana efficiency (amount per mana and per second; Shift shows it once)" },
    { "johnVoice", "Read John's answers aloud (text to speech)" },
    { "johnSpeaks", "John speaks his answers (needs TorporSync voice)" },
    { "trail", "Record my movement trail in game (uploaded only with \"Upload my trail\")" },
    { "timer", "Dungeon timer: clock, medal times and boss splits in the tracker" },
    { "bossTimeline", "Run window: show the game's boss timeline as bars during boss fights" },
    { "runFollowLeader", "Dungeon timer: follow the party leader's first pull (and share mine when I lead)" },
    { "novaReset", "Dungeon timer: accept Nova Instance Tracker reset notices from the party leader (receive only)" },
    { "runShare", "Dungeon timer: share finished runs as a string and compare against a pasted run (copy and paste only)" },
    { "runCard", "End-of-run card with awards and 3D group models" },
    { "marketWithAH", "With Blizzard's auction house (Settings > Windows): open the market window beside it" },
    { "farmPopup", "Show top farms after a scan" }, { "farmTips", "Farm info on mob tooltips" },
    { "fieldCount", "Field journal: count fish caught, herbs picked and dishes cooked" },
    { "keepGuildChat", "Keep guild chat history (this computer only, 14 days)" },
    { "games", "Allow guild mini-games with TorporSim guildmates (dice, tic-tac-toe, trivia)" },
    { "hideAvoided", "Group finder: hide players you marked Avoid (else they sink to the bottom)" },
    { "keepWhispers", "Keep whisper history across /reload (this computer only, 30 days)" },
    { "flightTimer", "Flight timer: countdown bar on flight paths" }, { "flightLock", "Lock the flight timer bar in place" },
    { "flightArrow", "After a flight, point the arrow to the next route step" }, { "flightChime", "Chime 10 seconds before a flight lands" },
    { "partyQuestGrid", "Party quest grid: ask my party and answer them with my dungeon quest states (party only, asks once)" },
    { "shipTimers", "Boat and zeppelin timers: when the next one leaves (click a dock pin, or ride one, to time it)" },
    { "shipShare", "Share boat and zeppelin timings with guild and group (needs the guild comms consent; the party also needs Privacy: shipshare)" },
    { "pinTomTom", "Mirror the map pin to TomTom (only the current pin)" },
    { "tipOtherSpecs", "Item tooltips: other specs that rank the item (#1 = their sim BiS, #2 = Pre-BiS / phase lists)" },
    { "waySmart", "Smart map pin: point to a vendor when bags are 90% full or gear is worn, and to your class trainer when new ranks are ready" },
    { "followPolestar", "Follow Polestar's guide target (public API only; off clears only our pin)" },
    { "tipAltsSelf", "Item tooltips, alt counts: include this character" },
    { "tipAltsWorn", "Item tooltips, alt counts: include worn gear" }, { "tipAltsMail", "Item tooltips, alt counts: include mail" },
    { "tipAltsAH", "Item tooltips, alt counts: include auctions" },
    { "tipHelps", "Item tooltips: 'Helps <alt>' for unbound items one of your other characters could wear" },
    { "tipAltsFaction", "Item tooltips, alt counts: same faction only" }, { "tipAltsRealm", "Item tooltips, alt counts: same realm only" },
    { "mapTown", "World map: town pins (mailbox, spirit healer, services, boats)" },
    { "mapLevels", "World map: zone levels and fishing skill when hovering a zone" },
    { "rollAdvice", "Loot rolls: John's advice beside the roll frame" },
    { "rollMilestone", "Loot rolls: tint John's advice for a levelling milestone (a big jump or a fresh tier piece)" },
    { "rollBars", "Loot rolls: party tallies (need / greed / pass) and the winner under the roll frames" },
    { "rollAutoGreed", "Loot rolls: auto greed (or disenchant) on greens that are no upgrade (never BoP)" },
    { "rollAutoPass", "Loot rolls: auto pass on items you cannot use (never BoP)" },
    { "mountFarm", "Levelling guides: mount gold farm step (level 40 mount)" },
    { "mountSave", "Levelling guides: mount fund steps 1-40 (sent when you chose Save now on the site)" },
    { "epicFarm", "Levelling guides: Epic mount plan at level 60" },
    { "epicSave", "Levelling guides: epic fund steps 40-60 (sent when you chose Save now on the site)" },
    { "replacedPct", "Upgrade %: of the item it replaces (off: of your whole character)" },
    { "healerRegen", "Healer gear: weigh Spirit and Intellect by your own mana regen (default healer weights only)" },
    { "bisAlert", "BiS drop alert: a toast when a top-2 pick of your BiS list drops" },
    { "bisAlertSound", "BiS drop alert: play a sound" },
    { "wbuffAlerts", "World buff warnings: a banner when a world buff is about to drop (shared with the guild under guild network talk)" },
    { "lootKeep", "Party loot: when I lead a party, keep my chosen loot method (free-for-all unless changed; never in a raid or in combat)" },
    { "pvpLadder", "PvP: record my kill streaks and duel results (only on this computer)" },
    { "rareAlert", "Rare alert: a card with a Target button when a rare is near (nameplate, target or mouseover)" },
    { "rareAlertSound", "Rare alert: play a sound (never in dungeons or raids)" },
    { "chatSkin", "Chat skin: restyle the game's chat frames in place (the next three are its options)" },
    { "chatSkinShort", "Chat skin: short channel names (Trade -> T)" }, { "chatSkinClass", "Chat skin: class colours on names" },
    { "chatSkinUrl", "Chat skin: web addresses become links that open a copy box" },
    { "chatEmotes", "Chat emotes: :smile: :heart: :star: ... shown as our own small pictures on this screen only (nothing is sent)" },
    { "chatEmotesArt", "Chat emotes: pictures (off = a plain [name])" },
    { "questItemButton", "Quest item button: a small button to use the quest item of your active quest (out of combat)" },
    { "rareAlertKilled", "Rare alert: also for rares you have killed" },
    { "rareTimers", "Rare timers: share rares I see or kill with guild and group (needs the Privacy answer too; off by default)" },
    { "palette", "Ctrl+K search: find pages, settings and dungeons from anywhere (not in combat, not while typing)" },
    { "autoCombatLog", "Raids: write the game's combat log file (WoWCombatLog.txt) while you are inside, off when you leave" },
    { "debuffSound", "Raid debuff sound: the game plays a sound when a chosen debuff lands on you (set up by John; raids only)" },
    { "tradeGuard", "Trade guard: lock Accept (two clicks) when a trade underpays, offers stranger gold or breaks a loaded guild deal" },
    { "radar", "Enemy radar: list enemy players seen nearby in the open world (nameplate, target, mouseover); non-guild players show only as Non-guild <Class>" },
    { "radarSound", "Enemy radar: play a sound when a new enemy shows up" },
    { "radarTag", "Enemy radar: a KOS tag on the nameplate of a kill-on-sight enemy" },
    { "shopMarks", "Upgrade marks on merchant and auction house rows" },
    { "trainAll", "Class trainer: Train all button (asks first, one click per batch)" },
    { "scoutOn", "Mob scout: armor cut and tameable on unit tooltips (casts, immunities, teaches with the details key)" },
    { "scoutAlert", "Mob scout: hunters get a toast when a beast at their level teaches a higher pet rank" },
    { "fishNoLure", "One-key fishing: cast without a lure" }, { "fishAutoLoot", "One-key fishing: auto loot while fishing (temporary)" },
    { "fishLoud", "One-key fishing: louder splash, no music (temporary)" },
    { "badList", "Private avoid list: warn me when a player I listed joins my group (this computer only, never shared)" },
    { "enchantText", "Enchant text on character slots: the best enchant for a piece that has none or a worse one" },
    { "autoOpen", "Downtime opener: open clams and loot crates one at a time while resting or on a taxi (never in combat, encounters or locked boxes)" },
}
S.CHECKS = CHECKS -- Tools.lua settings.get: the label explains the key
-- F336: TorporSync's config backup (torporsync/src/backup.rs); the addon cannot copy files, so it only says where they are
S.BACKUP_NOTE = "Backups: TorporSync copies these settings while the game is closed and keeps the last 10 on this computer. "
    .. "To go back: close the game and run torporsync restore."
local NEED_STEPS = { 0.5, 1, 2, 3, 5 } -- Rolls.lua: John says Need from this gain (% of your gear value)
local NEWS = { -- ascending: { major*1000+minor, line }
    { 4011, "4.11: craft queue - queue recipes on aggro.torpor.dk and craft them from a panel beside the trade skill window." },
    { 4012, "4.12: calendar export - holidays, battleground weekends and raid resets go to the guild site." },
    { 4013, "4.13: /tsim session (panel, play timer), /tsim tips for new players, and /tsim options." },
    { 4014, "4.14: every boss kill now counts for guild challenges and achievements, no matter how many you kill (dungeon, raid and boss challenges)." },
    { 4015, "4.15: one TorporSim window (/tsim guild open) with Dungeons & raids, Talents, Levelling, Challenges, Achievements and Calendar. Guild members: get TorporSim_Guild from aggro.torpor.dk for the data." },
    { 4020, "4.20: TorporSim can be your bags, action bars, cast bars, raid frames and world map (switches in Settings); AH groups, sniper and craft operations; faster login." },
}

local function now() return (_G.time or os.time)() end
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return nil end
    local ok, a = pcall(f, ...)
    if ok then return a end
end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.settings) ~= "table" then d.settings = {} end
    return d.settings
end

function S.Get(key)
    local v, d = db()[key], DEFAULTS[key]
    if type(v) ~= type(d) then return d end
    if key == "timerDefault" then return math.max(TIMER_MIN, math.min(TIMER_MAX, math.floor(v))) end
    if key == "mailPace" then return math.max(0.1, math.min(1, v)) end
    return v
end
-- F215 (Profiles.lua): the declared settings (a copy) and the ones that act for the player (arrive off from a pasted profile)
function S.Defaults() local t = {}; for k, v in pairs(DEFAULTS) do t[k] = v end; return t end
S.ACTING = { rollAutoGreed = true, rollAutoPass = true, badList = true, partyQuestGrid = true, lootKeep = true }
local LOOT_METHODS = { freeforall = true, roundrobin = true, group = true, needbeforegreed = true } -- never master (needs a named looter)
function S.Set(key, v)
    if DEFAULTS[key] == nil then return end
    if key == "timerDefault" then v = math.max(TIMER_MIN, math.min(TIMER_MAX, math.floor(tonumber(v) or DEFAULTS[key])))
    elseif key == "fontScale" then -- 90/100/115/130 %: the nearest step
        local best = 100
        for _, p in ipairs({ 90, 100, 115, 130 }) do if math.abs(p - (tonumber(v) or 100)) < math.abs(best - (tonumber(v) or 100)) then best = p end end
        v = best
    elseif key == "johnFont" then v = JOHN_FONTS[v] and v or DEFAULTS.johnFont
    elseif key == "lootKeepMethod" then v = LOOT_METHODS[v] and v or DEFAULTS.lootKeepMethod
    elseif key == "rollNeedPct" then
        local best = 1
        for _, p in ipairs(NEED_STEPS) do if math.abs(p - (tonumber(v) or 1)) < math.abs(best - (tonumber(v) or 1)) then best = p end end
        v = best
    elseif key == "effParts" then v = ({ eff_mana = "eff_mana", eff_time = "eff_time", eff_both = "eff_both" })[v] or "eff_both"
    elseif key == "effDecimals" then v = math.max(0, math.min(2, math.floor(tonumber(v) or 1)))
    elseif key == "tipBudget" then v = ({ [0] = 0, [2] = 2, [3] = 3 })[tonumber(v)] or 3
    elseif key == "tipCombat" then v = ({ [1] = 1, [2] = 2, [3] = 3 })[tonumber(v)] or 1
    elseif key == "tipKey" then v = ({ ALT = "ALT", CTRL = "CTRL", NONE = "NONE" })[v] or "ALT" -- never SHIFT: the game's compare key
    elseif key == "scoutKey" then v = ({ SHIFT = "SHIFT", ALT = "ALT", CTRL = "CTRL" })[v] or "SHIFT"
    elseif key == "tipTeach" then v = ({ off = "off", key = "key", always = "always" })[v] or "key"
    elseif key == "priceWindow" then v = ({ [1] = 1, [7] = 7, [14] = 14 })[tonumber(v)] or 7 -- PriceRule's average: 24h / 7d / 14d
    elseif key == "chatSkinSize" then v = tonumber(v) or 0; v = v <= 0 and 0 or math.max(9, math.min(20, math.floor(v))) -- 0 = the game's own size
    else v = v and true or false end
    db()[key] = v
    if (key:find("^chatSkin") or key:find("^chatEmotes")) and ns.ChatSkin and ns.ChatSkin.Apply then pcall(ns.ChatSkin.Apply) end
    if key == "bisAlert" and ns.BiS and ns.BiS.Listen then pcall(ns.BiS.Listen) end -- loot events only while the alert is on
    if key == "trainAll" and v and ns.Trainer and ns.Trainer.Mount then pcall(ns.Trainer.Mount); if ns.Trainer.Refresh then pcall(ns.Trainer.Refresh) end end -- trainer already open: dock now
    if key == "shopMarks" and ns.Overlay and ns.Overlay.RefreshShops then pcall(ns.Overlay.RefreshShops) end -- off clears them now
    if (key == "headerAccent" or key == "reduceMotion") and ns.UI and ns.UI.RefreshAccent then pcall(ns.UI.RefreshAccent) end
    if key == "palette" and ns.Palette and ns.Palette.Bind then pcall(ns.Palette.Bind) end -- Ctrl+K binds or unbinds now (out of combat; else at combat end)
    if key == "debuffSound" and ns.Raid and ns.Raid.DebuffZone then pcall(ns.Raid.DebuffZone) end -- register / remove sounds now
    if key == "partyQuestGrid" and ns.PartyQuests and ns.PartyQuests.Sync then pcall(ns.PartyQuests.Sync) end -- listeners only while on; asks the consent once
    if key == "enchantText" and ns.Overlay and ns.Overlay.RefreshEnchants then pcall(ns.Overlay.RefreshEnchants) end
    if (key == "replacedPct" or key == "healerRegen") and ns.Level and ns.Level.Invalidate then ns.Level.Invalidate() end
    return v
end

---------------------------------------------------------------- what's new + export reminder
local function toc()
    local get = (_G.C_AddOns and _G.C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
    if type(get) ~= "function" then return nil end
    local ok, v = pcall(get, "TorporSim", "Version")
    return ok and type(v) == "string" and v or nil
end
local function num(ver)
    local a, b = tostring(ver or ""):match("^(%d+)%.(%d+)")
    return a and tonumber(a) * 1000 + tonumber(b) or nil
end

function S.WhatsNew()
    local v = toc()
    local cur = num(v)
    if not cur then return end
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    _G.TorporSimDB = d
    if d.lastSeenVersion == v then return end
    local last = num(d.lastSeenVersion) or 0
    d.lastSeenVersion = v
    local lines = {}
    for _, n in ipairs(NEWS) do if n[1] > last and n[1] <= cur then lines[#lines + 1] = n[2] end end
    for i = math.max(1, #lines - 2), #lines do say(lines[i]) end
    if #lines > 0 then say("Type /tsim help for every command.") end
    return true
end

-- the one-time "What's new in 4.20" notice: banner then bullets in chat (no window). Once per NEWS_VERSION; /tsim whatsnew shows it again.
S.NEWS_VERSION = "4.20"
S.BANNER = "|TInterface\\AddOns\\TorporSim\\Media\\whatsnew_banner.tga:72:144|t"
S.NEWS_BULLETS = {
    "Optional TorporSim bags, action bars, cast bars, raid frames and world map (switches in Settings)",
    "Auction house: post, shop and restock by group, plus a repeating sniper",
    "Who can craft it: your alts' professions in one list",
    "Rejoin levelling guide built from your quest log",
    "Guild LFG board and one-click group posts",
    "Boss defeated tracker, and weekly fun awards on the guild site",
    "Faster login: item tables load when first needed",
}
function S.ShowNews(force)
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    _G.TorporSimDB = d
    if not force and d.newsSeen == S.NEWS_VERSION then return false end
    d.newsSeen = S.NEWS_VERSION
    pcall(print, S.BANNER)
    say("What's new in " .. S.NEWS_VERSION .. ":")
    for _, b in ipairs(S.NEWS_BULLETS) do pcall(print, "  - " .. b) end
    return true
end

local function inCombat()
    local c = call("InCombatLockdown")
    return c and true or false
end
local reminded
-- returns true when the line was printed; waits (false) while in combat
function S.ExportReminder()
    if reminded or not S.Get("exportReminder") then return end
    local C = ns.Chars
    local chars = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.chars
    local key = type(C) == "table" and C.Key and C.Key()
    local e = type(chars) == "table" and key and chars[key]
    local t = type(e) == "table" and tonumber(e.export)
    if not t then return end
    local age = now() - t
    if age <= 3 * 86400 then return end
    local day = math.floor(now() / 86400)
    local d = _G.TorporSimDB
    if d.lastReminderDay == day then return end
    if inCombat() then return false end
    reminded, d.lastReminderDay = true, day
    say(string.format("Your guild page data is %d days old - /tsim export", math.floor(age / 86400)))
    return true
end

local build
function S.OnEvent(e)
    if e == "PLAYER_ENTERING_WORLD" then
        if S.started then return end
        S.started = true
        pcall(S.Register)
        S.WhatsNew()
        S.ShowNews()
        S.ExportReminder()
    elseif e == "PLAYER_REGEN_ENABLED" and S.started then S.ExportReminder() end
end

---------------------------------------------------------------- options panel (one frame: Interface Options category, else standalone)
function build()
    if S.panel then return S.panel end
    local CF = _G.CreateFrame
    if type(CF) ~= "function" then return nil end
    local okf, outer = pcall(CF, "Frame", "TorporSimOptionsPanel", _G.UIParent)
    if not okf or not outer then return nil end
    -- the registered panel scrolls (UI harness 2026-12-11: ~1100 px of boxes ran past the Settings canvas, "Upload my trail" with them);
    -- the boxes sit on `f`, the scroll child
    local oks, sf = pcall(CF, "ScrollFrame", "TorporSimOptionsScroll", outer, "UIPanelScrollFrameTemplate")
    if not oks or not sf then oks, sf = pcall(CF, "ScrollFrame", "TorporSimOptionsScroll", outer) end
    local f = oks and sf and CF("Frame", nil, sf) or outer
    S.panel, S.scroll, S.content, S.boxes = outer, oks and sf or nil, f, {}
    outer.name = "TorporSim"
    pcall(function()
        outer:SetSize(400, 560)
        if S.scroll then sf:SetPoint("TOPLEFT", 0, -4); sf:SetPoint("BOTTOMRIGHT", -28, 4); sf:SetScrollChild(f) end
        f:SetSize(380, 40 + #CHECKS * 26 + 166)
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", 16, -16); title:SetText("TorporSim")
        for i, c in ipairs(CHECKS) do
            local cb = CF("CheckButton", "TorporSimOpt" .. c[1], f, "InterfaceOptionsCheckButtonTemplate")
            cb:SetPoint("TOPLEFT", 16, -20 - i * 26)
            local t = cb.Text or _G["TorporSimOpt" .. c[1] .. "Text"]
            if t then t:SetText(c[2]) end
            cb:SetScript("OnClick", function(self)
                local on = self:GetChecked() and true or false
                S.Set(c[1], on)
                if c[1] == "followPolestar" and ns.Way and ns.Way.FeedSet then pcall(ns.Way.FeedSet, on) end -- subscribe / drop the pin now
            end)
            S.boxes[c[1]] = cb
        end
        local sl = CF("Slider", "TorporSimOptTimer", f, "OptionsSliderTemplate")
        sl:SetPoint("TOPLEFT", 20, -50 - #CHECKS * 26 - 14); sl:SetWidth(260)
        sl:SetMinMaxValues(TIMER_MIN, TIMER_MAX); sl:SetValueStep(5)
        if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
        local lbl = _G.TorporSimOptTimerText
        local function paint(v) if lbl then lbl:SetText("Parent timer default: " .. math.floor(v) .. " min") end end
        sl:SetScript("OnValueChanged", function(_, v) paint(v); S.Set("timerDefault", v) end)
        S.slider, S.paint = sl, paint
        local fb = CF("Button", "TorporSimOptJohnFont", f, "UIPanelButtonTemplate") -- John window text size: small > normal > large
        fb:SetSize(220, 22); fb:SetPoint("TOPLEFT", 20, -50 - #CHECKS * 26 - 50)
        fb:SetScript("OnClick", function()
            local nx = { small = "normal", normal = "large", large = "small" }
            S.Set("johnFont", nx[S.Get("johnFont")])
            S.Refresh()
            if ns.John and ns.John.ApplyFont then pcall(ns.John.ApplyFont) end
        end)
        S.fontBtn = fb
        local cb = CF("Button", "TorporSimOptClearChat", f, "UIPanelButtonTemplate") -- wipes the kept guild chat (GuildChat.lua)
        cb:SetSize(130, 22); cb:SetPoint("LEFT", fb, "RIGHT", 8, 0); cb:SetText("Clear chat history")
        cb:SetScript("OnClick", function() if ns.GuildChat then ns.GuildChat.Clear() end end)
        local pw = CF("Button", "TorporSimOptPriceWindow", f, "UIPanelButtonTemplate") -- PriceRule.lua: the average for posting prices
        pw:SetSize(260, 22); pw:SetPoint("TOPLEFT", fb, "BOTTOMLEFT", 0, -6)
        pw:SetScript("OnClick", function() S.Set("priceWindow", ({ [1] = 7, [7] = 14, [14] = 1 })[S.Get("priceWindow")]); S.Refresh() end)
        S.windowBtn = pw
        local rn = CF("Button", "TorporSimOptRollNeed", f, "UIPanelButtonTemplate") -- Rolls.lua: John's Need threshold
        rn:SetSize(260, 22); rn:SetPoint("TOPLEFT", pw, "BOTTOMLEFT", 0, -6)
        rn:SetScript("OnClick", function()
            local cur, nx = S.Get("rollNeedPct"), NEED_STEPS[1]
            for i, p in ipairs(NEED_STEPS) do if p == cur then nx = NEED_STEPS[i % #NEED_STEPS + 1] end end
            S.Set("rollNeedPct", nx); S.Refresh()
        end)
        S.needBtn = rn
        -- the main window's scale, 50 % to 150 % in 10 % steps (left click up, right click down; wraps): UI.SetScale saves it
        local sc = CF("Button", "TorporSimOptScale", f, "UIPanelButtonTemplate")
        sc:SetSize(80, 22); sc:SetPoint("LEFT", rn, "RIGHT", 6, 0) -- ends at x 366, inside the 380 px panel
        if sc.RegisterForClicks then pcall(sc.RegisterForClicks, sc, "LeftButtonUp", "RightButtonUp") end
        sc:SetScript("OnClick", function(_, btn) S.StepScale(btn == "RightButton" and -1 or 1); S.Refresh() end)
        S.scaleBtn = sc
        outer.refresh = S.Refresh
        outer:SetScript("OnShow", S.Refresh)
        local extra = ns.Crafts and ns.Crafts.SettingsRows and select(2, pcall(ns.Crafts.SettingsRows, f, -50 - #CHECKS * 26 - 140)) -- legacy talent ranks (Crafts.lua)
        if tonumber(extra) then f:SetHeight(f:GetHeight() + extra) end
        local vx = ns.Consent and ns.Consent.PrivacyRows and select(2, pcall(ns.Consent.PrivacyRows, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0))) -- the Privacy heading + net/relay/activity/position
        if tonumber(vx) then f:SetHeight(f:GetHeight() + vx); extra = (tonumber(extra) or 0) + vx end -- the consent rows below follow it
        local gx = ns.GuildPrices and ns.GuildPrices.SettingsRow and select(2, pcall(ns.GuildPrices.SettingsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0))) -- "Share AH prices with the guild" (consent "prices")
        if tonumber(gx) then f:SetHeight(f:GetHeight() + gx) end
        local px = ns.Personal and ns.Personal.SettingsRow and select(2, pcall(ns.Personal.SettingsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0) - (tonumber(gx) or 0))) -- consent "personal"
        if tonumber(px) then f:SetHeight(f:GetHeight() + px) end
        local fx = ns.Consent and ns.Consent.FarmsRow and select(2, pcall(ns.Consent.FarmsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0) - (tonumber(gx) or 0) - (tonumber(px) or 0))) -- consent "farms"
        if tonumber(fx) then f:SetHeight(f:GetHeight() + fx) end
        local wx = ns.Rolls and ns.Rolls.SettingsRow and select(2, pcall(ns.Rolls.SettingsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0) - (tonumber(gx) or 0) - (tonumber(px) or 0) - (tonumber(fx) or 0))) -- consent "wants"
        if tonumber(wx) then f:SetHeight(f:GetHeight() + wx) end
        -- 4.20: the tracking reminder (ClassHelp.lua) and the secret-value readers (Secrets.lua, Diagnostics part)
        local yoff = (tonumber(extra) or 0) + (tonumber(gx) or 0) + (tonumber(px) or 0) + (tonumber(fx) or 0) + (tonumber(wx) or 0)
        for _, m in ipairs({ ns.ClassHelp, ns.ClassHud, ns.Secrets, ns.QoL, ns.CVars, ns.Swap, ns.CharTabs, ns.Arrange, ns.UnitFrames, ns.RaidFrames, ns.ClickCast, ns.CastBars, ns.Bars, ns.Cooldowns, ns.MinimapSkin, ns.Threat, ns.TooltipSkin, ns.Nameplates, ns.TrainerView, ns.Auras, ns.Mover, ns.Cursor, ns.FrameRules, ns.ItemScan }) do -- QoL.lua: writs, spam filter, UI switches; Swap.lua (F306): Settings > Windows; Arrange.lua (F216); UnitFrames.lua (F319): Frames > Unit frames
            local hx = m and m.SettingsRows and select(2, pcall(m.SettingsRows, f, -50 - #CHECKS * 26 - 140 - yoff))
            if tonumber(hx) then f:SetHeight(f:GetHeight() + hx); yoff = yoff + hx end
        end
        local prx = ns.Profiles and ns.Profiles.SettingsRows and select(2, pcall(ns.Profiles.SettingsRows, f, -(f:GetHeight() - 16))) -- F215: Profiles + share string
        if tonumber(prx) then f:SetHeight(f:GetHeight() + prx) end
        local mx = ns.Macros and ns.Macros.SettingsRows and select(2, pcall(ns.Macros.SettingsRows, f, -(f:GetHeight() - 16))) -- F193: smart macros
        if tonumber(mx) then f:SetHeight(f:GetHeight() + mx) end
        local bx = ns.ActionSets and ns.ActionSets.SettingsRows and select(2, pcall(ns.ActionSets.SettingsRows, f, -(f:GetHeight() - 16))) -- F202/F184: action bar sets + macro/keybind sync
        if tonumber(bx) then f:SetHeight(f:GetHeight() + bx) end
        local bn = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") -- F336
        bn:SetPoint("TOPLEFT", 20, -(f:GetHeight() - 6)); bn:SetWidth(340); bn:SetJustifyH("LEFT"); bn:SetText(S.BACKUP_NOTE)
        f:SetHeight(f:GetHeight() + 40); S.backupNote = bn
    end)
    return outer
end

-- one 10 % step of the main window's scale (dir 1 up, -1 down), wrapping 150 % <-> 50 % -> the new scale
function S.StepScale(dir)
    local U = ns.UI
    if not (U and U.SetScale) then return nil end
    local d = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.ui) == "table" and _G.TorporSimDB.ui or {}
    local cur = tonumber(d.scale) or 1
    local nx = math.floor(cur * 10 + 0.5) / 10 + (dir or 1) * 0.1
    if nx > U.SCALE_MAX + 0.001 then nx = U.SCALE_MIN elseif nx < U.SCALE_MIN - 0.001 then nx = U.SCALE_MAX end
    return U.SetScale(nx)
end
function S.Refresh()
    if S.scaleBtn then
        local d = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.ui) == "table" and _G.TorporSimDB.ui or {}
        pcall(S.scaleBtn.SetText, S.scaleBtn, string.format("Scale %d%%", math.floor((tonumber(d.scale) or 1) * 100 + 0.5)))
        S.scaleBtn.tooltipText = "Window scale (50 % to 150 %): left click bigger, right click smaller"
    end
    if S.windowBtn then local w = S.Get("priceWindow"); pcall(S.windowBtn.SetText, S.windowBtn, "Posting price: average over " .. (w == 1 and "24 hours" or w .. " days")) end
    if S.needBtn then pcall(S.needBtn.SetText, S.needBtn, string.format("Loot rolls: John says Need from +%s%% gear", tostring(S.Get("rollNeedPct")))) end
    if S.fontBtn then pcall(S.fontBtn.SetText, S.fontBtn, "John window text size: " .. S.Get("johnFont")) end
    for k, cb in pairs(S.boxes or {}) do pcall(cb.SetChecked, cb, S.Get(k)) end
    if S.slider then pcall(S.slider.SetValue, S.slider, S.Get("timerDefault")); if S.paint then pcall(S.paint, S.Get("timerDefault")) end end
end

-- Settings API (canvas category) when the client has it, else the deprecated InterfaceOptions category
function S.Register()
    local f = build()
    if not f or S.cat or S.registered then return end
    local St = _G.Settings
    if type(St) == "table" and type(St.RegisterCanvasLayoutCategory) == "function" and type(St.RegisterAddOnCategory) == "function" then
        local ok, cat = pcall(St.RegisterCanvasLayoutCategory, f, "TorporSim")
        if ok and cat then pcall(St.RegisterAddOnCategory, cat); S.cat = cat; return end
    end
    if _G.InterfaceOptions_AddCategory then S.registered = pcall(_G.InterfaceOptions_AddCategory, f) end
end

function S.Open(registerOnly)
    local f = build()
    if not f then return say("settings panel is not available - settings live in TorporSimDB.settings") end
    pcall(S.Register)
    if registerOnly then return end
    if S.cat and type(_G.Settings) == "table" and type(_G.Settings.OpenToCategory) == "function" then
        local id = type(S.cat.GetID) == "function" and S.cat:GetID() or S.cat.ID or S.cat
        if pcall(_G.Settings.OpenToCategory, id) then return end
    end
    if _G.InterfaceOptions_AddCategory then
        if not S.registered then S.registered = pcall(_G.InterfaceOptions_AddCategory, f) end
        local open = _G.InterfaceOptionsFrame_OpenToCategory
        if registerOnly then return end
        if S.registered and type(open) == "function" then pcall(open, f); pcall(open, f); return end -- the client needs it twice
    end
    if registerOnly then return end
    pcall(function()
        if not S.standalone then
            S.standalone = true
            f:SetPoint("CENTER"); f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
            f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
            if ns.Theme and ns.Theme.Backdrop then pcall(ns.Theme.Backdrop, f, ns.Theme.C.panel, ns.Theme.C.border) end
            local x = _G.CreateFrame("Button", nil, f, "UIPanelCloseButton"); x:SetPoint("TOPRIGHT", 0, 0)
            if ns.Theme and ns.Theme.EscClose then ns.Theme.EscClose(f) end -- F221: Esc closes it (not UISpecialFrames: taint)
            if ns.Pad then ns.Pad.Attach(f, {}) end -- F218: controller navigation
        end
        if f:IsShown() then f:Hide() else f:Show() end
    end)
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(S.OnEvent, e) end)
        S.frame = f
    end)
end

return S
