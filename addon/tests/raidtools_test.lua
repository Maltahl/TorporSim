-- RaidHelp.lua group lane, kick rotation (F210) and PI/Innervate requests (F211); spec naowh-raid-cooldowns.md s9 (the parts these
-- two rows own). Fakes: group roster, addon messages, unit cast events, macros, spell cooldowns, whispers.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local sent, chat, macros, frames, sounds
local function obj()
    local f = { pts = {}, shown = true, ev = {}, uev = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() end end end })
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:RegisterUnitEvent(e, u) self.uev[e] = u end
    function f:UnregisterAllEvents() self.ev, self.uev = {}, {} end
    function f:SetScript(n, fn) self[n] = fn end
    function f:CreateFontString() local t = obj(); function t:SetText(s) self.text = s end; return t end
    function f:CreateTexture() return obj() end
    function f:SetText(s) self.text = s end
    frames[#frames + 1] = f
    return f
end
local roster -- unit -> { name, leader, assist }
local function setup(over)
    Mock.reset({ name = "Maltahl" })
    over = over or {}
    sent, chat, macros, frames, sounds = {}, {}, {}, {}, 0
    roster = over.roster or { player = { "Maltahl" }, raid1 = { "Maltahl" }, raid2 = { "Brannoc", leader = true }, raid3 = { "Morrabelle" }, raid4 = { "Glyn", assist = true } }
    _G.UnitName = function(u) local r = roster[u]; if r then return r[1] end end
    _G.UnitIsUnit = function(a, b) return a == b or (roster[a] and roster[b] and roster[a][1] == roster[b][1]) end
    _G.IsInRaid = function() return true end
    _G.IsInGroup = function() return true end
    _G.GetNumGroupMembers = function() local n = 0; for u in pairs(roster) do if u:match("^raid") then n = n + 1 end end; return n end
    _G.UnitIsGroupLeader = function(u) return roster[u] and roster[u].leader or false end
    _G.UnitIsGroupAssistant = function(u) return roster[u] and roster[u].assist or false end
    _G.InCombatLockdown = function() return over.combat or false end
    _G.GetTime = function() return over.clock or 100 end
    _G.C_ChatInfo = {
        InChatMessagingLockdown = function() return over.lockdown or false end,
        RegisterAddonMessagePrefix = function() return true end,
        SendAddonMessage = function(p, text, dist) sent[#sent + 1] = { p = p, text = text, dist = dist }; return over.sendCode or 0 end,
    }
    _G.CreateFrame = function() return obj() end
    _G.UIParent = obj()
    _G.C_Timer = { After = function() end, NewTicker = function() return { Cancel = function() end } end }
    _G.PlaySound = function() sounds = sounds + 1 end
    _G.SOUNDKIT = { RAID_WARNING = 8959 }
    _G.print = function(m) chat[#chat + 1] = tostring(m) end
    _G.GetNumMacros = function() local n = 0; for _, m in pairs(macros) do if m.char then n = n + 1 end end; return 0, over.charMacros or n end
    _G.GetMacroIndexByName = function(name) return macros[name] and macros[name].idx or 0 end
    _G.CreateMacro = function(name, icon, body, perChar) local n = 0; for _ in pairs(macros) do n = n + 1 end; macros[name] = { idx = 121 + n, body = body, char = perChar, created = true }; return 121 + n end
    _G.EditMacro = function(i, name, icon, body) for n, m in pairs(macros) do if m.idx == i then m.body = body; m.edited = (m.edited or 0) + 1 end end; return i end
    _G.C_SpellBook = { IsSpellKnown = function(id) return over.known and over.known[id] or false end }
    _G.C_Spell = { GetSpellCooldown = function() return over.cd end, GetSpellTexture = function() return 135939 end }
    _G.UnitCastingDuration = function() return nil end
    local ns = Mock.load("Export", "RaidHelp")
    _G.TorporSimDB = { raidCds = { on = true, parts = { kick = true, requests = true } } }
    _G.TorporSimCharDB = {}
    return ns.RaidHelp, over
end

---------------------------------------------------------------- lane
function T.test_send_held_in_lockdown()
    local RH, over = setup({ lockdown = true })
    RH.Lane.Send("K", "hello")
    assert(#sent == 0, "no SendAddonMessage in lockdown")
    over.lockdown = false
    RH.Lane.OnEvent("ENCOUNTER_END")
    assert(#sent == 1 and sent[1].dist == "RAID" and sent[1].p == RH.Lane.PREFIX, "exactly one send at fight end")
    RH.Lane.OnEvent("PLAYER_REGEN_ENABLED")
    assert(#sent == 1, "nothing left to send")
end

function T.test_send_not_held_by_combat_alone()
    local RH = setup({ combat = true, lockdown = false })
    RH.Lane.Send("K", "hello")
    assert(#sent == 1)
end

function T.test_send_refused_stays_pending()
    local RH, over = setup({ sendCode = 3 })
    RH.Lane.Send("K", "hello")
    assert(#sent == 1)
    over.sendCode = 0
    RH.Lane.OnEvent("PLAYER_REGEN_ENABLED")
    assert(#sent == 2, "retried at REGEN")
    RH.Lane.OnEvent("PLAYER_REGEN_ENABLED")
    assert(#sent == 2)
end

function T.test_lane_chunks_and_reassembles_long_bodies()
    local RH = setup()
    local body = string.rep("Brannoc Morrabelle Glyn ", 30)
    RH.Lane.Send("K", body)
    assert(#sent >= 3)
    local got
    RH.Lane.handlers.Z = function(sender, b) got = { sender, b } end
    for _, m in ipairs(sent) do RH.Lane.OnAddon(m.p, "Z" .. m.text:sub(2), "RAID", "Brannoc") end
    assert(got and got[2] == body and got[1] == "Brannoc")
end

function T.test_lane_ignores_strangers_and_secret_senders()
    local RH = setup()
    local n = 0
    RH.Lane.handlers.Z = function() n = n + 1 end
    RH.Lane.OnAddon(RH.Lane.PREFIX, "Z11hi", "RAID", "Stranger")
    RH.Lane.OnAddon(RH.Lane.PREFIX, "Z11hi", "RAID", Mock.SECRET)
    RH.Lane.OnAddon(RH.Lane.PREFIX, "Z11hi", "RAID", "Morrabelle")
    assert(n == 1)
end

---------------------------------------------------------------- kick rotation (F210)
function T.test_kick_parse_labels()
    local RH = setup()
    local lines = RH.Kick.Parse("boss2: Brannoc Maltahl\nfocus: Glyn Morrabelle\nMaltahl Glyn\nBrannoc Glyn")
    assert(lines[1].unit == "boss2" and lines[2].unit == "focus" and lines[3].unit == "boss2" and lines[4].unit == "boss3",
        lines[1].unit .. lines[2].unit .. lines[3].unit .. lines[4].unit)
    assert(#lines[1].names == 2 and lines[1].names[2] == "Maltahl")
    local l2 = RH.Kick.Parse("boss1: Brannoc-Realm, Glyn Ashford, Maltahl")
    assert(l2[1].names[1] == "Brannoc" and l2[1].names[2] == "Glyn Ashford", "commas keep First Surname; realm suffix dropped")
end

function T.test_kick_my_line_drops_strangers()
    local RH = setup()
    RH.Kick.SetBlock("boss1: Brannoc Stranger Maltahl\nboss2: Glyn")
    local l = RH.Kick.MyLine()
    assert(l and l.unit == "boss1" and #l.names == 2 and l.names[2] == "Maltahl")
end

function T.test_kick_advance_on_interrupt_only()
    local RH = setup()
    RH.Kick.SetBlock("boss1: Brannoc Maltahl Glyn")
    RH.Kick.Start()
    assert(RH.Kick.Next() == "Brannoc" and RH.Kick.State() == "next")
    RH.Kick.OnCast("UNIT_SPELLCAST_START", "boss1"); RH.Kick.OnCast("UNIT_SPELLCAST_STOP", "boss1")
    assert(RH.Kick.Next() == "Brannoc", "a finished cast keeps the index")
    RH.Kick.OnCast("UNIT_SPELLCAST_START", "boss1"); RH.Kick.OnCast("UNIT_SPELLCAST_INTERRUPTED", "boss1")
    assert(RH.Kick.Next() == "Maltahl")
    RH.Kick.OnCast("UNIT_SPELLCAST_START", "boss1")
    assert(RH.Kick.State() == "now" and sounds == 1, "my kick now: a cue")
    RH.Kick.OnCast("UNIT_SPELLCAST_INTERRUPTED", "boss1"); RH.Kick.OnCast("UNIT_SPELLCAST_INTERRUPTED", "boss1")
    assert(RH.Kick.Next() == "Brannoc", "wraps")
    RH.Kick.OnCast("UNIT_SPELLCAST_INTERRUPTED", "boss2")
    assert(RH.Kick.Next() == "Brannoc", "other units are not my line")
end

function T.test_kick_watch_registers_only_my_unit()
    local RH = setup()
    RH.Kick.SetBlock("focus: Maltahl Glyn")
    RH.Kick.OnEvent("ENCOUNTER_START")
    local f = RH.Kick.frame
    assert(f.uev.UNIT_SPELLCAST_INTERRUPTED == "focus" and f.uev.UNIT_SPELLCAST_START == "focus")
    RH.Kick.OnEvent("ENCOUNTER_END")
    assert(not f.uev.UNIT_SPELLCAST_START and not RH.Kick.Watching())
end

function T.test_kick_share_only_from_leader()
    local RH = setup()
    RH.Kick.SetBlock("boss1: Maltahl")
    RH.Lane.OnAddon(RH.Lane.PREFIX, "K11boss1: Morrabelle", "RAID", "Morrabelle")
    assert(RH.Kick.Block() == "boss1: Maltahl", "non-assist ignored")
    RH.Lane.OnAddon(RH.Lane.PREFIX, "K11boss1: Glyn Maltahl", "RAID", "Glyn")
    assert(RH.Kick.Block() == "boss1: Glyn Maltahl", "assist replaces the block")
    assert(chat[#chat]:find("Glyn", 1, true), "one chat line names the sender")
end

function T.test_kick_send_needs_lead()
    local RH = setup()
    RH.Kick.SetBlock("boss1: Maltahl Glyn")
    assert(RH.Kick.Share() == false and #sent == 0, "not leader or assist")
    roster.raid1.assist = true; roster.player.assist = true
    assert(RH.Kick.Share() == true and #sent == 1)
end

---------------------------------------------------------------- PI / Innervate requests (F211)
local PI = 10060
function T.test_request_popup_any_whisper_in_lockdown()
    local RH = setup({ known = { [PI] = true }, cd = Mock.SECRET })
    RH.Req.Apply()
    RH.Req.OnWhisper(Mock.SECRET, Mock.SECRET)
    assert(RH.Req.popup and RH.Req.popup.shown, "popup shown")
    assert(rawequal(RH.Req.popup.who.text, Mock.SECRET), "secret sender drawn with SetText, never read")
    assert(sounds == 1)
end

function T.test_request_ignored_when_not_ready()
    local RH = setup({ known = { [PI] = true }, cd = { startTime = 90, duration = 180, isOnGCD = false } })
    RH.Req.Apply()
    RH.Req.OnWhisper("pi pls", "Brannoc")
    assert(not (RH.Req.popup and RH.Req.popup.shown))
end

function T.test_request_word_boundary()
    local RH = setup({ known = { [PI] = true }, cd = { startTime = 0, duration = 0 } })
    RH.Req.Apply()
    RH.Req.OnWhisper("pickup the flag", "Brannoc")
    assert(not (RH.Req.popup and RH.Req.popup.shown), "pickup is not pi")
    RH.Req.OnWhisper("pls pi", "Stranger")
    assert(not (RH.Req.popup and RH.Req.popup.shown), "readable sender must be in my group")
    RH.Req.OnWhisper("pls pi", "Brannoc")
    assert(RH.Req.popup.shown and RH.Req.popup.who.text == "Brannoc")
end

function T.test_parts_off_by_default()
    local RH = setup({ known = { [PI] = true }, cd = { startTime = 0, duration = 0 } })
    _G.TorporSimDB.raidCds = nil
    RH.Req.Apply()
    assert(not (RH.Req.frame and RH.Req.frame.ev.CHAT_MSG_WHISPER), "no whisper listening until the player turns requests on")
    assert(RH.Req.OnWhisper("pi", "Brannoc") == false)
    RH.Kick.SetBlock("boss1: Maltahl"); RH.Kick.OnEvent("ENCOUNTER_START")
    assert(not RH.Kick.Watching(), "kick box off by default")
end

function T.test_request_not_listening_without_the_spell()
    local RH = setup({ known = {} })
    RH.Req.Apply()
    assert(not (RH.Req.frame and RH.Req.frame.ev.CHAT_MSG_WHISPER))
end

function T.test_macro_write_deferred_in_combat()
    local RH, over = setup({ known = { [PI] = true }, combat = true })
    RH.Req.SetTarget("pi", "Morrabelle Vale")
    local n = 0
    for _ in pairs(macros) do n = n + 1 end
    assert(n == 0, "0 macro writes in combat")
    over.combat = false
    RH.Req.OnEvent("PLAYER_REGEN_ENABLED")
    local m = macros["TS PI cast"]
    assert(m and m.body:find("@Morrabelle-Vale", 1, true) and m.body:find("Power Infusion", 1, true), m and m.body)
    RH.Req.SetTarget("pi", "Glyn")
    assert(macros["TS PI cast"].edited == 1, "edited in place")
end

function T.test_ask_macro_whispers_the_chosen_priest()
    local RH = setup()
    RH.Req.SetAsk("priest", "Brannoc Stone")
    assert(macros["TS PI ask"] and macros["TS PI ask"].body == "/w Brannoc-Stone pi", macros["TS PI ask"] and macros["TS PI ask"].body)
end

function T.test_macro_slots_full()
    local RH = setup({ known = { [PI] = true }, charMacros = 30 })
    RH.Req.SetTarget("pi", "Glyn")
    assert(not macros["TS PI cast"], "no CreateMacro")
    assert(#chat == 1 and chat[1]:find("30", 1, true), chat[1])
end

return Mock.sandbox(T)
