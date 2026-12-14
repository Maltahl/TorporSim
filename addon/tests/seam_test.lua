-- Seam: TOC load order, Track/UI -> Export.BuildExport, export JSON valid and accepted by site/import.js.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."

local function toc()
    local files, text = {}, assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    for l in text:gmatch("[^\r\n]+") do local f = l:match("^([%w_]+)%.lua$"); if f then files[#files + 1] = f end end
    return files, text
end

function T.test_toc_order_and_savedvariables()
    local files, text = toc()
    assert(table.concat(files, ",") == "Blocked,Compat,Secrets,Diagnostics,Json,Theme,HolidayThemes,Log,Governor,Settings,Calendar,Session,Tips,Progress,Swap,StatsData,Stats,Export,Track,Import,Profiles,SetupPresets,Setup,Wanted,UI,SetupView,Panels,Overlay,Data,Level,StatWeights,Raid,RaidHelp,BiS,Lockouts,Tracker,BossTimeline,Awards,RunCard,History,Chars,TalentData,TalentSpellIDs,Talents,Professions,Queue,Attune,Way,Pin,Guide,AH,ItemScan,PriceHistory,PriceRule,Market,Tooltip,AuctionTools,Craft,Crafts,EnchantData,Enchants,Disenchant,Guild,War,All,Orders,Shop,Browse,Favor,Books,Sell,MarketStats,FlipPrep,MarketTools,Ledger,LedgerView,Butler,MacroData,Macros,ActionSets,Transfer,Farms,Zones,Where,Ed25519,Crypto,Codec,Consent,Comm,GearScore,SiteKey,Updates,Activity,LevelUp,Trail,TrailEvents,Positions,FightReplay,GuildPrices,Journey,FlightTimer,Fights,Calls,Layer,Voice,Relay,Strip,ClassHelp,ClassHud,Blessings,RaidView,Marks,MapData,Leyline,MapLayer,Tools,Tour,BossCards,WayTools,RunShare,Trainer,DownRank,TrainerView,SpellEff,Field,RaidPrep,ShipsData,Ships,Pad,TauntSpells,RoleRules,RoleTools,Travel,MailSend,MailBook,MailView,Mailbox,PriceString,SearchString,Groups,CheatSheet,Sniper,John,Campfire,SleepingBags,LevelConsumables,GuildData,Lfg,LFGPost,QuestGraph,JournalArt,Rep,Journal,JournalSets,PartyQuests,JournalView,DungeonPins,DungeonMapWindow,RouteFollow,BGTimers,GuildTabs,ArmoryView,Armory,Planner,GearSets,Personal,MyLists,DropTable,Collections,Service,PlayerMarks,Games,LFGChat,LFGCards,LFGLeader,LFGFilter,LFGBadges,GuildChat,LFGWindow,GuildBot,Plugin,Dump,Rolls,QoL,CVars,Arrange,Alts,AltTasks,Nicknames,AuraFilter,MobHealth,FriendsList,WorldBuffs,Rares,Attempts,QuestItem,ReminderData,Reminders,Radar,QuestList,QuestPins,UnitFrames,LeftoverQuests,Readiness,Palette,UIPresets,Auras,Trade,TooltipSkin,Gather,Nameplates,PvpLadder,RouteRec,PhoneAlerts,HealerMana,ScoutData,Scout,CharTabs,Chat,ChatView,Threat,Map,RaidFrames,CastBars,Cooldowns,Bags,WorldPvp,Bars,Sounds,MinimapSkin,Mover,AddonSets,Cursor,Dialogue,ClickCast,BankAlt,ChatSkin,ChatSocial,ChatAlerts,Heat,FrameRules,ChatHistory,HeaderAccent", table.concat(files, ","))
    assert(text:find("## SavedVariables: TorporSimDB", 1, true), "SavedVariables missing")
    assert(text:find("## SavedVariablesPerCharacter: TorporSimCharDB", 1, true), "per-character tabs need TorporSimCharDB")
    assert(text:find("## X-License: GPL-3.0-or-later", 1, true), "license line")
    for _, f in ipairs({ "LICENSE", "NOTICE" }) do assert(io.open(Mock.addon_dir .. "/" .. f), f .. " missing") end
    assert(text:find("## Interface: 16001", 1, true), "interface")
    assert(text:find("## OptionalDeps: OneForAll, TomTom", 1, true), "OneForAll loads first when present")
end

local function load_all(over)
    Mock.reset(over)
    local frame = setmetatable({}, { __index = function() return function(s) return s end end })
    _G.CreateFrame = function() return frame end
    _G.UIParent, _G.Minimap = frame, nil
    _G.UnitPower = function() return 100 end
    _G.GetTime = function() return 0 end
    _G.SlashCmdList = {}
    local ns = {}
    for _, f in ipairs(toc()) do
        local path = Mock.addon_dir .. "/" .. f .. ".lua"
        local h = io.open(path)
        if h then h:close(); assert(loadfile(path))("TorporSim", ns) end -- Panels/Overlay may not exist yet
    end
    return ns
end

-- review wave 9: one Comm kind per handler (a second Register of the same letter silently replaces the first), and the party lane,
-- which reaches people outside the guild, never rides the guild-only "net" consent
function T.test_comm_kinds_unique_and_group_lane_not_net()
    Mock.reset()
    local frame = setmetatable({}, { __index = function() return function(s) return s end end })
    _G.CreateFrame = function() return frame end
    _G.UIParent, _G.Minimap = frame, nil
    _G.UnitPower = function() return 100 end
    _G.GetTime = function() return 0 end
    _G.SlashCmdList = {}
    local ns, seen, dup, grp, cur = {}, {}, {}, {}, nil
    for _, f in ipairs(toc()) do
        local path = Mock.addon_dir .. "/" .. f .. ".lua"
        local h = io.open(path)
        if h then
            h:close()
            cur = f
            assert(loadfile(path))("TorporSim", ns)
            if f == "Comm" and ns.Comm then
                -- Comm.lua registers its own kinds (H, L, X) while it loads, before this wrapper exists: read them from its source
                for k in assert(io.open(Mock.addon_dir .. "/Comm.lua")):read("*a"):gmatch('Comm%.Register%("(%u)"') do seen[k] = seen[k] or "Comm" end
                local reg = ns.Comm.Register
                ns.Comm.Register = function(kind, fn, need, want, opts)
                    if seen[kind] then dup[#dup + 1] = kind .. " (" .. seen[kind] .. " then " .. cur .. ")" end -- no exemption: Comm.lua:381 owns "L" for Tracker.OnLeaderMsg, Layer moved to "E"
                    seen[kind] = seen[kind] or cur
                    if opts and opts.group and need == "net" then grp[#grp + 1] = kind end
                    return reg(kind, fn, need, want, opts)
                end
            end
        end
    end
    assert(#dup == 0, "Comm kind registered twice: " .. table.concat(dup, ", "))
    assert(#grp == 0, "party-lane kind under the guild-only net consent: " .. table.concat(grp, ", "))
end

local function shown_export(over)
    local ns = load_all(over)
    assert(ns.BuildExport and ns.Track and ns.UI and _G.TorporSim == ns, "shared namespace")
    local text
    ns.UI.Show = function(t) text = t end
    ns.UI.Slash("export")
    local json = ns.UnpackString(text, { "TSIM-CHAR1" }) -- /tsim shows the TSIM-CHAR1 string; the site gets this JSON from it
    assert(json and json:sub(1, 1) == "{", tostring(text))
    return json
end

function T.test_slash_uses_real_export_and_json_is_valid()
    local text = shown_export()
    local f = os.tmpname(); local h = io.open(f, "w"); h:write(text); h:close()
    local ok = os.execute('python3 -c "import json,sys;json.load(open(sys.argv[1],encoding=\'utf-8\'))" ' .. f)
    os.remove(f)
    assert(ok == 0 or ok == true, "export is not valid JSON")
end

function T.test_export_accepted_by_import_js()
    local text = shown_export()
    local f = os.tmpname(); local h = io.open(f, "w"); h:write(text); h:close()
    local js = 'import(require("url").pathToFileURL(require("path").resolve("' .. root .. '/site/import.js")).href).then(m=>{const r=m.parseExport(require("fs").readFileSync(process.argv[1],"utf8"));' ..
        'console.log(JSON.stringify(r));process.exit(r.ok===true?0:3)}).catch(e=>{console.log(String(e));process.exit(/not implemented/.test(String(e))?77:4)})'
    local p = io.popen("node --input-type=commonjs -e '" .. js .. "' " .. f .. " 2>&1; echo EXIT=$?")
    local out = p:read("*a"); p:close(); os.remove(f)
    if out:find("EXIT=77", 1, true) then print("skip import.js (T3 stub)") return end
    assert(out:find("EXIT=0", 1, true), out)
end

function T.test_active_aura_reaches_active_buffs()
    local text = shown_export({ auras = { 9885 } })
    local f = os.tmpname(); local h = io.open(f, "w"); h:write(text); h:close()
    local js = 'import(require("url").pathToFileURL(require("path").resolve("' .. root .. '/site/import.js")).href).then(m=>{const r=m.parseExport(require("fs").readFileSync(process.argv[1],"utf8"));' ..
        'console.log("KEYS="+r.profile.activeBuffs.join())})'
    local p = io.popen("node --input-type=commonjs -e '" .. js .. "' " .. f .. " 2>&1")
    local out = p:read("*a"); p:close(); os.remove(f)
    assert(out:find("KEYS=mark_of_the_wild", 1, true), out)
end

return T
