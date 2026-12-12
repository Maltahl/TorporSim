-- TorporSim: opt-in for everything that talks to guildmates. Nothing is sent until the player said Yes (Comm.Send checks Consent.Get).
-- Adapted from the pattern of Olympus/Consent.lua (first-open question in plain words after login, never in combat or an instance,
-- asked once per question). Copyright (c) 2026 Olympus addon contributors, MIT (see NOTICE). Stored in TorporSimDB.comms.consent
-- (true / false / absent = never answered). Two questions:
--   net    talk to guildmates' TorporSim on the guild addon channel: version hello, pass on signed site news
--   activity  short activity notes to guildmates (level-ups, dungeon clears, profession milestones, /tsim lfg)
--   relay  let guildmates relay my progress (my export, encrypted and signed with my personal key) and my feedback
--   prices share my AH scan prices with guildmates and take theirs (GuildPrices.lua)
--   farms  TorporSync shares my own loot per mob (Farms.lua farmLoot) with the guild site's Gold farms page
--   trail  TorporSync uploads my movement trail and its events (Trail.lua, TrailEvents.lua) to the site's Map replay (only I see it);
--          recording in game stays on regardless (Settings "trail"); turning it off makes TorporSync delete what it uploaded
--   podium TorporSync adds the podium of my guild runs (RunCard.lua Entry podium/bossPods) to the run upload; asked after a guild run
--          and (text version 2) the guild run's boss fight replays (FightReplay.lua); my fight track to guildmates' TorporSim (Comm "F")
--   goals  TorporSync adds this character's goals (Butler.lua B.ShareBlock: kind, label and percent of each gold, item and kill goal, never a
--          gold amount, never another character) to the export for the guild site; off: goals stay in the game (F148)
--   guildbank  keep a local guild bank ledger and goal alerts (Guild.lua F109); item counts under a goal reach John only when asked
--   lfg    TorporSync uploads my live looking-for-group post (Lfg.lua, own character only) to the guild site's LFG board (F413); off: it is deleted there
--   pvpladder  counts of my PvP kills, best streak and duels (PvpLadder.lua Share, F112); no opponent names; off: owner-only
--   wpvp   zone captures I saw in the open world (WorldPvp.lua, F185): side + place to guildmates; quiet in instances; off: nothing
--   routes RouteRec.lua records my dungeon routes (floor, boss order, floor changes, object clicks, rares not seen; no names) and stages them for TorporSync's guild lane (F422)
--   pings  shift-click a spot on the dungeon Map tab to show it on your group's TorporSim (DungeonPins.lua, Comm group lane "D")
--   groupxp  my level and XP to the party's TorporSim for the group XP panel (Raid.lua, Comm group lane "X"); only my own numbers
--   qparty quest objective counts to your party's TorporSim (QuestPins.lua, Comm group lane "Q"; never a raid, never in combat)
--   shipshare  boat and zeppelin timings (loop anchor + my GUID) to my party or raid, also outside the guild (Ships.lua, Comm group lane "Z"); the guild lane "S" rides "net"
--   deathpins  my death place (corpse map position) to guildmates' TorporSim, drawn as a death pin on their world map (Positions.lua, Comm "K")
--   raidprep  my worst durability, fire/nature/frost/shadow resistance and which dungeon key items I carry go to my group's TorporSim on a ready check (Raid.lua F177, RaidHelp group lane "P"; never in combat)
--   partyquests  my dungeon quest states (on it / ready / done / can pick up) go to the members of my party who ask (PartyQuests.lua, F227,
--          Comm group lane "Y"); needs the setting partyQuestGrid too; asked when that is first switched on
--   stats  guild members may see this character's lifetime statistics (Stats.lua) on the site and they count in guild totals (F351;
--          the export's progress.statsGuild, server/progress.js on aggro F350); off: owner-only. Asked only in Settings > Privacy
--   rep    F101: my character's reputation standings count in the guild site's Reputation race and Class War chart (progress.repGuild);
--          off: owner-only. Non-guild players only ever show as "Non-guild <Class>". Asked only in Settings > Privacy
-- 4.20: no popup while a gamepad is the active input (C.PadActive): a controller player answers only in Settings > Privacy (C.PrivacyRows and
-- the rows under it) or with /tsim comms; /tsim comms <name> prints the full text.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = {}
ns.Consent = C

C.TEXT = {
    net = "TorporSim can talk to the TorporSim of your guildmates over the guild addon channel: it says hello (your TorporSim version, and whether TorporSync runs here) and passes on signed news from aggro.torpor.dk. Nothing goes outside your guild, nothing about your character is shared by this. Allow it?",
    relay = "Let guildmates relay your progress? Your export is encrypted and signed with your personal key, so the guildmates who pass it on cannot read or change it. Only a guildmate running TorporSync uploads it to aggro.torpor.dk. Allow it?",
    activity = "Share short activity notes with guildmates' TorporSim: level-ups, dungeon clears, profession milestones and your /tsim lfg note. Nothing else.",
    position = "Share your map position with guildmates' TorporSim and the guild site map (guild only). Off by default.",
    voice = "Proximity voice: let guildmates' TorporSim know roughly where you are, so each of them can turn your guild voice chat up when you are close and down when you are far. Your position goes only to guildmates (a slow guild beacon, and short whispers to the few guildmates near you), never to the site or the server, is kept in memory only and is never saved. Nothing is recorded. Inside dungeons and raids no position is sent. Off by default.",
    prices = "Share AH prices with the guild: after your auction house scans, the lowest price, market value and quantity per item go to guildmates' TorporSim, and theirs come to you. With TorporSync, your price history is also kept on the guild server (aggro.torpor.dk, guild only) for up to 400 days: hourly points for 14 days, daily summaries for 400 days. With TorporSync, the prices your other auction addons recorded on this WoW account (Auctionator, Blackthornes, and the sales and buys in TradeSkillMaster's own accounting) are shared the same way, as daily summaries. The price ladder of your newest scan (the cheapest listings per item) is kept there too, until a newer scan replaces it, at most 14 days. Turning this off deletes what you shared from the server. Off by default.",
    farms = "Share your loot per mob with the guild (needs TorporSync): kills, coin and items you looted per mob go to aggro.torpor.dk's Gold farms page (guild only), merged with guildmates'. Off by default.",
    podium = "Share the podium of your guild runs (needs TorporSync): when most of your group are guildmates, the run's top 3 in damage, healing, damage taken, interrupts and dispels (with their numbers), the numbers on everyone's run awards (like \"1.2M damage\") and the top 3 of each boss fight go to aggro.torpor.dk with the run, where only guild members can see them. Boss fights of those runs go too, as a fight replay: where each of you stood and your health, second by second, as far as the game shows it (your TorporSim also sends your own place in a fight to guildmates' TorporSim, after the fight). Players outside the guild are never named there, only their class. Off by default.",
    trail = "Upload my trail (needs TorporSync): where your characters went (map, position, time, dungeon visits) and the trail's events (level-ups, boss kills, rares, battlegrounds, your PvP kills and deaths, naming the other player or creature) go to aggro.torpor.dk's Map replay. Only you see them there; you may share the positions with the guild, never the events. Events are kept at most a year. Turning this off deletes your uploaded trail from the server at TorporSync's next sync (after a /reload or logout). TorporSim keeps recording in game either way. Off by default.",
    routes = "Record my dungeon routes (needs TorporSync to upload): while you run a dungeon, TorporSim notes on this computer which floor and subzone you are on, where the floor changes, the order and time of boss kills, the objects you click (like a gong or a control panel) and which rares you did not see. No chat and no names of other players. If your guild is confirmed, TorporSync uploads that to aggro.torpor.dk for guild members, who merge it into dungeon route maps. Turning this off stops recording and removes what waits for upload. Off by default.",
    wants = "Show guildmates the items you want (needs TorporSync): the items in your Gear Planner, your current spec's gear sets and your journal stars, each with how much it would help you, go to aggro.torpor.dk for guild members only. Their TorporSim's loot roll advice can then say \"Bo wants it\". Nothing else of yours goes with it. Turning this off deletes the list from the site. Off by default.",
    gear = "Share your gear score and level with your guild's TorporSim: one number for what you wear (the item level of an epic set worth the same) and your level, sent when you log in and when you change gear, never in combat. Guildmates see it on the Guild > Chat roster, also while you are offline. Nothing else. Off by default.",
    shipshare = "Share boat and zeppelin timings with your party: when you click a dock pin or ride a ship, your TorporSim sends that ship's loop timing and your character's GUID to the TorporSim of the people in your party or raid (also outside your guild), and answers a member who asks for timings. Nothing else, never your names, gold, mail or position. Needs the setting Share boat and zeppelin timings too. Off by default.",
    stats = "Show your lifetime statistics to the guild: your character's game statistics (the Statistics tab of the Achievements window: creatures killed, deaths, quests, gold looted, boss kills and the like) already go with your export to aggro.torpor.dk, where only you see them. With this on, guild members can see them on your character page too, and they count in the guild totals (sums only, shown when at least 5 members share, never your own numbers). They never go to John, the guild AI. Turning it off hides them from the guild at your next sync. Off by default.",
    rep = "Count my reputations in the guild's Reputation race and Class War chart: my character's standing with each faction (name, tier, progress) and its class go to the guild site, where guildmates see it by character name, and it counts in the class totals (shown only when at least 5 members share). If I am not in the guild I show only as Non-guild plus my class, never by name. My other characters' names, gold, mail and bags never go with it. It never goes to John, the guild AI. Turning it off removes me from the chart at your next sync. Off by default.",
    pings = "Ping map spots to your group: a shift-click on a boss or spot on the Dungeons & Raids map sends that spot (dungeon, floor, place and the boss name) to the TorporSim of the people in your party or raid, who see it on their map for a minute. Nothing else, and only when you shift-click. Off by default.",
    groupxp = "Show my level and XP to my group: your level, current XP and XP needed go to the TorporSim of the people in your party or raid at most every 2 seconds (never in combat), and theirs come to you for the group XP panel in Raid tools > Group. Nothing else; outsiders show there only as \"Non-guild <Class>\". Off by default.",
    goals = "Share my goals (needs TorporSync): for the character you play, each gold, item and kill goal from John's page (its name and how far along it is in percent) goes to aggro.torpor.dk, where guild members can see it. No gold amounts, and nothing about your other characters. Turning this off deletes the list from the site. Off by default.",
    guildbank = "Keep a local ledger of your guild bank: when you open it, TorporSim reads its gold, item counts and money log and warns you when something falls under a goal you set. It stays on this computer and is not sent to guildmates or the site; only when you ask John, item ids and counts that are under your goals go to John, never names or gold. Turning it off deletes the ledger. Players outside the guild show only as Non-guild. Off by default.",
    qparty = "Share quest progress with your party: your own quest objective counts (3/8 style, by quest number) go to the TorporSim of the people in your party (never a raid), who see them on creature tooltips; theirs come to you. Nothing is sent in combat, nothing leaves the group and nothing reaches the server. Off by default.",
    deathpins = "Share where I die with the guild: when you die, the place of your corpse (map, spot, zone and your name) goes to guildmates' TorporSim, who see a death pin on their world map for 30 minutes, and yours show theirs. It waits until the fight is over. Your own death pin on your map is always only yours. Players outside the guild are never named. Off by default.",
    raidprep = "Show my group my raid readiness: when a ready check starts, your worst armour durability, your fire, nature, frost and shadow resistance and which dungeon key items you carry (just yes or no per key) go to the TorporSim of the people in your party or raid, who see them on the raid cards; theirs come to you. Nothing is sent in combat, nothing leaves the group and nothing reaches the server. Off by default.",
    pvpladder = "Share my PvP numbers with the guild: your honorable kills, best kill streak and duels won and lost (counts only) go to guildmates and the guild site's PvP page. No opponent is named, and players outside the guild are never named at all. Needs the PvP recording option in Settings. Turning this off stops sharing. Off by default.",
    partyquests = "Show your party which dungeon quests you are on, have ready to hand in, have done or could pick up: when a member of your party opens the party quest grid in the Dungeons & Raids Quests tab, your TorporSim answers with those states for that one dungeon, to the party only (also outside your guild). Never your names, gold, mail or other characters, and never in combat. Off by default.",
    lfgcards = "Group finder cards: when you apply to a group on the game's group finder, the leader's TorporSim gets a small card about your character, and when you list a group, applicants' cards reach you. The card holds your class and level, and only the parts you tick in Settings: gear score, BiS have/total for that dungeon, boss kills there and the dungeon quests you still need. Guild leaders get your ticked parts; leaders outside your guild get class and level only unless you allow more. Players outside your guild show to you only as \"Non-guild <class>\". Sent by addon whisper, only from your click, never in combat or during a boss fight. Off by default.",
    lfg = "Share my live looking-for-group post with the guild (needs TorporSync): the group you look for in the game (your character's name, dungeon, role, who you need and a short note) goes to aggro.torpor.dk's Looking for group board, where only guild members see it, with the time you posted. It is greyed after 30 minutes and deleted after 24 hours. Posts from guildmates come to your TorporSim the same way. Turning this off deletes your post from the site at TorporSync's next sync; \"Delete my data\" on the site deletes it too. It never goes to John, the guild AI. Off by default.",
    raretimers = "Share rare timers: when you see a rare alive or kill one, its name number and whether it is alive or dead go to your guildmates' TorporSim and to your party or raid (also people outside your guild, who show to you only as Non-guild and their class), and theirs come to you. Never your position, name list or attempt counts. Needs the setting Rare timers too. Off by default.",
    personal = "Personal data, only you see it: your bags, bank, gold ledger (mailbox gold by kind and letter counts, never the letters), gear sets, reputation, quest and book progress, writ plan and John's to-do go into your export, and so do your open auctions on the auction house (item, quantity, price, time left), your posting group names (text you typed) and your 30-day auction totals (posted, sold, deposits, cancel fees, in copper), so your Me page on aggro.torpor.dk can show them. Only you see them there, never the guild. Off by default.",
    wpvp = "Share world-PvP captures with the guild: when a zone objective is captured in the open world, your TorporSim tells your guildmates' TorporSim which side took which place and that you were there, and theirs tell you. It feeds the guild's capture list and leaderboard on the PvP page. Nothing else goes with it, no opponent is named, and players outside the guild are never named at all (at most \"Non-guild <Class>\"). Quiet in dungeons and raids. Off by default.",
}
C.LOGIN_WAIT = 45
C.PAD_GRACE = 2 -- seconds a pad-focused consent popup ignores A/B (Ask)
-- the text version a Yes was given under (TorporSimDB.comms.ver[key]); a Yes under an older text is asked again (C.Reask). prices 2: the
-- text names the guild server's retention and the ladder upload (TorporSync uploads ladders only under 2)
C.VERSION = { prices = 3, podium = 2, personal = 2 } -- podium 2: the text names fight replays (TorporSync uploads them only under 2); prices 3: the text names the other addons' prices (TorporSync uploads those only under 3); personal 2: the text names the AH data (auctions, group names, 30-day totals; the export carries them only under 2)

local function now() return (_G.time or os.time)() end
local function state()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.comms) ~= "table" then d.comms = {} end
    local c = d.comms
    if type(c.consent) ~= "table" then c.consent = {} end
    if type(c.asked) ~= "table" then c.asked = {} end
    if type(c.ver) ~= "table" then c.ver = {} end
    return c
end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end

-- true only after an explicit Yes
function C.Get(key) return state().consent[key] == true end
function C.Answered(key) return state().consent[key] ~= nil end
function C.Set(key, v)
    if not C.TEXT[key] then return false end
    if key == "voice" and not v and C.Get("voice") and ns.Voice and ns.Voice.Leave then -- the leave beacon goes while the Yes still stands
        pcall(ns.Voice.Leave); if ns.Comm and ns.Comm.Pump then pcall(ns.Comm.Pump) end
    end
    local s = state()
    s.consent[key] = v and true or false
    s.asked[key] = now()
    s.ver[key] = C.VERSION[key]
    if ns.Fire then ns.Fire("CONSENT") end
    return true
end

local function busy()
    local f = _G.InCombatLockdown
    if type(f) == "function" and f() then return true end
    local g = _G.IsInInstance
    if type(g) == "function" then local ok, inst = pcall(g); if ok and inst then return true end end
    return false
end

-- a gamepad is the active input (4.20, owner: controller players answer only in Settings > Privacy or /tsim comms): the client's input
-- style when it has the API (InputDeviceInterfaceType Gamepad = 1), else the last GAME_PAD_ACTIVE_CHANGED
function C.OnPad(active) C.padOn = active and true or false end
function C.PadActive()
    local S = _G.C_InputInterfaceStyle
    if type(S) == "table" and type(S.GetCurrentStyle) == "function" then
        local ok, st = pcall(S.GetCurrentStyle)
        if ok and type(st) == "number" then return st == 1 end
    end
    return C.padOn == true
end

-- asks key once (never again after an answer or an earlier ask); false when it cannot ask now (busy, a gamepad, no popup API)
function C.Ask(key, after)
    local s = state()
    if not C.TEXT[key] or s.consent[key] ~= nil or s.asked[key] or busy() or C.PadActive() then return false end
    if type(_G.StaticPopup_Show) ~= "function" or type(_G.StaticPopupDialogs) ~= "table" then return false end
    -- one question at a time: showing another over a visible one would reuse it and fire its OnCancel ("override"), answering it No
    -- without a click; the caller retries later. Each answer goes to its own key. Only a click on No is a No: StaticPopup_Show also
    -- calls OnCancel (reason nil) when it shows nothing (dead/ghost: whileDead false, a cinematic, all popup frames busy) and with
    -- "override" from a reuse or the logout countdown
    local shownNow = _G.StaticPopup_Visible
    if type(shownNow) == "function" then local ok, up = pcall(shownNow, "TORPORSIM_CONSENT"); if ok and up then return false end end
    -- Forever's pad UI still hands focus to this popup when the panel the player was in closes (FrameControlsManager:FrameHidden
    -- focuses the next shown frame, skipGamepadAutoFocus or not); the popup then takes A (Yes) and B (No). A press in its first
    -- C.PAD_GRACE seconds of pad focus answers nothing and keeps it open (StaticPopup_OnClick hides only when the handler returns false)
    local padSince
    local function early(dlg)
        if not (type(dlg) == "table" and dlg.gamepadFocused) then return false end
        return not padSince or (_G.GetTime or os.clock)() - padSince < C.PAD_GRACE
    end
    _G.StaticPopupDialogs["TORPORSIM_CONSENT"] = {
        text = "TorporSim: %s", button1 = _G.YES or "Yes", button2 = _G.NO or "No", timeout = 0, whileDead = false, hideOnEscape = false,
        noCancelOnReuse = true, skipGamepadAutoFocus = true, -- not player-triggered: a stray pad press must not answer it
        OnUpdate = function(dlg)
            if type(dlg) == "table" and dlg.gamepadFocused then padSince = padSince or (_G.GetTime or os.clock)() else padSince = nil end
        end,
        OnAccept = function(dlg) if early(dlg) then return true end C.Set(key, true); if after then pcall(after, true) end end,
        OnCancel = function(dlg, _, reason)
            if reason == "override" then state().asked[key] = nil; return end -- taken away unanswered (logout countdown): asked again
            if reason ~= "clicked" then return end
            if early(dlg) then return true end
            C.Set(key, false); if after then pcall(after, false) end
        end,
    }
    s.asked[key] = now()
    local ok, dlg = pcall(_G.StaticPopup_Show, "TORPORSIM_CONSENT", C.TEXT[key])
    if not (ok and dlg) then s.asked[key] = nil; return false end -- nothing shown: not asked, the caller retries
    return true
end

-- a Yes under the current text
function C.Current(key) local s = state(); return s.consent[key] == true and (s.ver[key] or 1) >= (C.VERSION[key] or 1) end
-- a Yes given under an older text: asked again, once a login until answered (a popup lost to /reload or a disconnect comes back);
-- busy (combat, instance): retried every minute. Until answered it stays a Yes for the old use only. -> the key asked, or nil
function C.Reask()
    local s = state()
    if C.reaskShown then return nil end
    for key in pairs(C.VERSION) do
        if s.consent[key] == true and not C.Current(key) then
            local asked = s.asked[key]
            s.consent[key], s.asked[key] = nil, nil -- Ask only asks an unanswered, never asked question
            local ok = C.Ask(key)
            if s.consent[key] == nil then s.consent[key] = true end -- an answer given meanwhile stands
            if ok then C.reaskShown = key; return key end
            s.asked[key] = asked
            if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, C.Reask) end
            return nil
        end
    end
end

-- first run: one question after login, retried every minute until it could be asked
function C.FirstRun()
    if C.Answered("net") or state().asked.net then return C.Reask() end
    if not C.Ask("net") and _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, C.FirstRun) end
end

function C.Command(arg)
    arg = tostring(arg or ""):lower()
    local key, val = arg:match("^(%a+)%s+(%a+)$")
    if key and C.TEXT[key] and (val == "on" or val == "off") then
        C.Set(key, val == "on"); return say(key .. (val == "on" and " is on" or " is off"))
    end
    if C.TEXT[arg] then return say(arg .. " (" .. (C.Get(arg) and "on" or "off") .. "): " .. C.TEXT[arg]) end -- the full text, no popup needed
    for _, k in ipairs({ "net", "relay", "activity", "position", "prices", "personal", "farms", "podium", "trail", "routes", "wants", "goals", "gear", "stats", "rep", "pings", "pvpladder", "guildbank", "partyquests", "lfg", "qparty", "voice", "lfgcards", "shipshare", "deathpins", "groupxp", "wpvp", "raretimers", "raidprep" }) do
        say(k .. ": " .. (C.Get(k) and "on" or (C.Answered(k) and "off" or "not asked yet")))
    end
    say("/tsim comms <name> shows what it shares. /tsim comms net on|off, /tsim comms relay on|off, /tsim comms activity on|off, /tsim comms position on|off, /tsim comms prices on|off, /tsim comms personal on|off, /tsim comms farms on|off, /tsim comms podium on|off, /tsim comms trail on|off, /tsim comms routes on|off, /tsim comms wants on|off, /tsim comms goals on|off, /tsim comms gear on|off, /tsim comms stats on|off, /tsim comms pings on|off, /tsim comms pvpladder on|off, /tsim comms guildbank on|off, /tsim comms partyquests on|off, /tsim comms lfg on|off, /tsim comms qparty on|off, /tsim comms voice on|off, /tsim comms deathpins on|off, /tsim comms rep on|off, /tsim comms groupxp on|off, /tsim comms wpvp on|off, /tsim comms raretimers on|off, /tsim comms raidprep on|off, /tsim comms lfgcards on|off, /tsim comms shipshare on|off")
end

-- Settings > Privacy (4.20): the heading and a box per guild-channel question; the only place, with /tsim comms, a controller player answers.
-- The other questions follow under it (Settings.lua): prices, personal, farms / podium / trail (C.FarmsRow), wants. Hover = the full text.
C.PRIVACY_TITLE = "Privacy: what you share (off until ticked)"
C.PRIVACY_ROWS = { { "net", "Talk to guildmates' TorporSim (version hello, signed site news)" }, { "relay", "Let guildmates relay my progress (encrypted, signed)" },
    { "activity", "Share activity notes (level-ups, dungeon clears, /tsim lfg)" }, { "position", "Share my map position with the guild" },
    { "gear", "Share my gear score and level with the guild" }, { "goals", "Share my goals (names and percent, no gold) with the guild site" },
    { "routes", "Record my dungeon routes and share them with the guild (no names)" },
    { "stats", "Show my lifetime statistics to the guild (off: only I see them)" }, { "rep", "Count my reputations in the guild's Reputation race and Class War chart (off: only I see them)" }, { "pings", "Ping map spots to my group (shift-click a dungeon map pin)" },
    { "groupxp", "Show my level and XP to my group (group XP panel in Raid tools)" },
    { "pvpladder", "Share my PvP kill streak and duel counts with the guild (no names)" },
    { "guildbank", "Keep a local guild bank ledger and goal alerts (item counts go to John only when asked)" },
    { "partyquests", "Answer my party's quest grid with my dungeon quest states (party only)" },
    { "lfg", "Share my live looking-for-group post with the guild (needs TorporSync)" },
    { "qparty", "Share quest progress with my party (counts only, never a raid)" },
    { "lfgcards", "Group finder cards: apply and applicant cards by addon whisper" },
    { "shipshare", "Share boat and zeppelin timings with my party (also outside my guild)" },
    { "deathpins", "Share where I die with the guild (death pins on the map)" },
    { "raretimers", "Share rare timers with guild and group (a rare seen or killed; no position)" },
    { "wpvp", "Share world-PvP zone captures with the guild (side and place only)" },
    { "raidprep", "Show my group my durability, resistances and key items on a ready check" } }
function C.PrivacyRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10) -- a gap under the rows above
    h:SetText(C.PRIVACY_TITLE)
    for i, r in ipairs(C.PRIVACY_ROWS) do
        local key = r[1]
        local cb = _G.CreateFrame("CheckButton", "TorporSimOptConsent_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, y - 34 - (i - 1) * 28)
        local t = cb.Text or _G["TorporSimOptConsent_" .. key .. "Text"]
        if t then t:SetText(r[2]) end
        cb.tooltipText = C.TEXT[key]
        cb:SetScript("OnClick", function(self) C.Set(key, self:GetChecked() and true or false) end)
        cb:SetScript("OnShow", function(self) self:SetChecked(C.Get(key)) end)
        cb:SetChecked(C.Get(key))
    end
    local n = #C.PRIVACY_ROWS
    local LC = ns.LFGCards -- 4.20 F197: the per-character group finder card switches (TorporSimCharDB.lfg), under the consent box
    for i, r in ipairs(LC and LC.SETTING_ROWS or {}) do
        local cb = _G.CreateFrame("CheckButton", "TorporSimOptLfg_" .. r[1], parent, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 36, y - 34 - (n + i - 1) * 28)
        local t = cb.Text or _G["TorporSimOptLfg_" .. r[1] .. "Text"]
        if t then t:SetText(r[2]) end
        cb.tooltipText = C.TEXT.lfgcards
        cb:SetScript("OnClick", function(self) LC.SetSetting(r[1], self:GetChecked() and true or false, r[3]) end)
        cb:SetScript("OnShow", function(self) self:SetChecked(LC.GetSetting(r[1], r[3])) end)
        cb:SetChecked(LC.GetSetting(r[1], r[3]))
    end
    return 34 + (n + #(LC and LC.SETTING_ROWS or {})) * 28
end

-- the Settings panel boxes for consent "farms" and "podium" (Settings.lua puts them under the other consent boxes) -> their height
C.FARMS_LABEL = "Share my farm loot with the guild (kills and drops per mob)"
C.PODIUM_LABEL = "Share my guild runs' podium with the guild site (outsiders by class only)"
C.TRAIL_LABEL = "Upload my trail to my Map replay (only I see it; off deletes it from the server)"
function C.FarmsRow(parent, y)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptGuildFarms", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G.TorporSimOptGuildFarmsText
    if t then t:SetText(C.FARMS_LABEL) end
    cb:SetScript("OnClick", function(self) C.Set("farms", self:GetChecked() and true or false) end)
    cb:SetScript("OnShow", function(self) self:SetChecked(C.Get("farms")) end)
    cb:SetChecked(C.Get("farms"))
    local pb = _G.CreateFrame("CheckButton", "TorporSimOptGuildPodium", parent, "InterfaceOptionsCheckButtonTemplate") -- consent "podium", same box
    pb:SetPoint("TOPLEFT", 16, y - 28)
    local pt = pb.Text or _G.TorporSimOptGuildPodiumText
    if pt then pt:SetText(C.PODIUM_LABEL) end
    pb:SetScript("OnClick", function(self) C.Set("podium", self:GetChecked() and true or false) end)
    pb:SetScript("OnShow", function(self) self:SetChecked(C.Get("podium")) end)
    pb:SetChecked(C.Get("podium"))
    local tb = _G.CreateFrame("CheckButton", "TorporSimOptTrailUpload", parent, "InterfaceOptionsCheckButtonTemplate") -- consent "trail"
    tb:SetPoint("TOPLEFT", 16, y - 56)
    local tt = tb.Text or _G.TorporSimOptTrailUploadText
    if tt then tt:SetText(C.TRAIL_LABEL) end
    tb:SetScript("OnClick", function(self) C.Set("trail", self:GetChecked() and true or false) end)
    tb:SetScript("OnShow", function(self) self:SetChecked(C.Get("trail")) end)
    tb:SetChecked(C.Get("trail"))
    return 84
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        pcall(f.RegisterEvent, f, "GAME_PAD_ACTIVE_CHANGED")
        f:SetScript("OnEvent", function(self, e, active)
            if e == "GAME_PAD_ACTIVE_CHANGED" then C.OnPad(active); return end
            self:UnregisterEvent("PLAYER_ENTERING_WORLD")
            if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(C.LOGIN_WAIT, C.FirstRun) end
        end)
    end)
end
return C
