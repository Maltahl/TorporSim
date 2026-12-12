-- 4.20: a controller player never gets a consent popup (a stray A/B press must not answer one); consent only through Settings > Privacy
-- and /tsim comms. Gamepad = C_InputInterfaceStyle.GetCurrentStyle() == Gamepad (1), or GAME_PAD_ACTIVE_CHANGED(true) seen.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function pad(style) _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return style end } end

function T.test_no_consent_popup_for_a_controller_player()
    local ns = F.setup(); local Co = ns.Consent
    pad(1)
    for _, k in ipairs({ "net", "relay", "activity" }) do assert(not Co.Ask(k), k .. ": no popup with a gamepad"); end
    Co.FirstRun()
    eq(#F.popups, 0, "first run: no popup")
    -- a Yes under an older text is not re-asked by popup either; the old Yes stands for its old use
    TorporSimDB.comms.consent.prices, TorporSimDB.comms.ver.prices = true, 1
    eq(Co.Reask(), nil); eq(#F.popups, 0, "no re-ask popup"); eq(Co.Get("prices"), true)
    assert(not Co.Answered("relay") and not TorporSimDB.comms.asked.relay, "not marked asked: the mouse player later still gets the question")
    -- Settings / slash still answer it
    Co.Command("relay on"); assert(Co.Get("relay"), "/tsim comms relay on")
    Co.Set("activity", true); assert(Co.Get("activity"), "the Settings box")
    _G.C_InputInterfaceStyle = nil
end

function T.test_pad_event_without_style_api_and_back_to_mouse()
    local ns = F.setup(); local Co = ns.Consent
    _G.C_InputInterfaceStyle = nil
    Co.OnPad(true)
    assert(not Co.Ask("net")); eq(#F.popups, 0)
    Co.OnPad(false)
    assert(Co.Ask("net"), "mouse again: asked as before"); eq(#F.popups, 1)
    pad(0); Co.OnPad(true) -- the style API wins when it exists: it says keyboard and mouse
    assert(not Co.PadActive() == true, "style 0 = mouse")
    _G.C_InputInterfaceStyle = nil
end

function T.test_consent_texts_cover_trail_podium_positions_and_400_day_prices()
    local ns = F.setup(); local t = ns.Consent.TEXT
    assert(t.trail:find("Off by default", 1, true) and t.trail:find("only you see", 1, true) or t.trail:find("Only you see", 1, true), "trail: off by default, only you")
    assert(t.podium:find("where each of you stood", 1, true), "podium names boss-fight positions")
    assert(t.prices:find("400 days", 1, true), "prices: 400-day retention")
    -- /tsim comms <key> prints the full text (a controller player reads it there, no hover needed)
    ns.Consent.Command("trail")
    local all = table.concat(F.printed, "\n")
    assert(all:find("Upload my trail", 1, true), "the trail text printed: " .. all:sub(1, 200))
end

-- /tsim comms (no args): the help line names "<key> on|off" for every consent key (4.20 review: lfgcards and shipshare were missing)
function T.test_comms_help_line_lists_every_key()
    local ns = F.setup()
    ns.Consent.Command("")
    local help
    for _, l in ipairs(F.printed) do if l:find("/tsim comms <name>", 1, true) then help = l end end
    assert(help, "help line printed")
    for k in pairs(ns.Consent.TEXT) do assert(help:find("/tsim comms " .. k .. " on|off", 1, true), "help line misses " .. k) end
end

-- Settings > Privacy: a heading and one box per guild-channel question (net, relay, activity, position), each with its full text as the tip;
-- the other questions keep their own rows under it (prices, personal, farms / podium / trail, wants)
function T.test_settings_privacy_section_answers_every_channel_question()
    local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
    Mock.reset()
    local ns = Mock.load("Settings", "Consent")
    _G.CreateFrame = function(_, name)
        local b = { scripts = {}, checked = false, Text = { SetText = function(self, t) self.t = t end } }
        function b:SetPoint() end
        function b:SetScript(k, f) self.scripts[k] = f end
        function b:GetScript(k) return self.scripts[k] end
        function b:SetChecked(v) self.checked = v and true or false end
        function b:GetChecked() return self.checked end
        if name then _G[name] = b end
        return b
    end
    local heads = {}
    local parent = { CreateFontString = function() local t = {}; function t:SetPoint() end; function t:SetText(x) heads[#heads + 1] = x end; return t end }
    local h = ns.Consent.PrivacyRows(parent, -100)
    eq(h, 34 + 22 * 28, "a heading (with a gap above) and twenty-two boxes (4.20: raid readiness, rare timers, reputation race, group XP, gear score, dungeon routes, lifetime statistics, map pings, PvP counts, party quest answers, group finder cards, ship timings)")
    assert(heads[1] and heads[1]:find("Privacy", 1, true), "the Privacy heading")
    for _, k in ipairs({ "net", "relay", "activity", "position", "gear", "goals", "guildbank", "stats", "pings", "qparty", "pvpladder", "routes", "partyquests", "lfg", "lfgcards", "deathpins", "wpvp", "rep", "groupxp", "raretimers", "raidprep" }) do
        local b = _G["TorporSimOptConsent_" .. k]
        assert(b, k .. " box"); eq(b.tooltipText, ns.Consent.TEXT[k], k .. " tip = the consent text")
        b:SetChecked(true); b:GetScript("OnClick")(b); eq(ns.Consent.Get(k), true, k .. " on")
        b:SetChecked(false); b:GetScript("OnClick")(b); eq(ns.Consent.Get(k), false); eq(ns.Consent.Answered(k), true, k .. " an explicit No")
        _G["TorporSimOptConsent_" .. k] = nil
    end
    _G.CreateFrame = nil
end
return F.wrap(T)
