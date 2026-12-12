-- F306: Blizzard frame swap helper (Swap.lua). Post-hooks only (HookScript), never Hide() a session frame (AH, mail, chat:
-- alpha 0 + our mouse shield), in combat leave Blizzard's frame alone (queued to PLAYER_REGEN_ENABLED), toggle back per frame.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local events -- the helper's event frame handler
local function fake(name)
    local f = { shown = false, alpha = 1, mouse = true, hooks = {}, hides = 0, name = name }
    function f:HookScript(n, fn) self.hooks[n] = self.hooks[n] or {}; table.insert(self.hooks[n], fn) end
    function f:SetScript() error("SetScript on a Blizzard frame") end
    local function run(self, n) for _, fn in ipairs(self.hooks[n] or {}) do fn(self) end end
    function f:Show() if not self.shown then self.shown = true; run(self, "OnShow") end end
    function f:Hide() self.hides = self.hides + 1; if self.shown then self.shown = false; run(self, "OnHide") end end
    function f:IsShown() return self.shown end
    function f:SetAlpha(a) self.alpha = a end
    function f:EnableMouse(v) self.mouse = v end
    function f:GetFrameStrata() return "MEDIUM" end
    function f:GetFrameLevel() return 5 end
    _G[name] = f
    return f
end
local function setup()
    Mock.reset()
    _G.InCombatLockdown = function() return Mock.combat end
    _G.HideUIPanel = function(f) f:Hide() end
    _G.ShowUIPanel = function(f) f:Show() end
    local made = {}
    _G.CreateFrame = function()
        local o = { shown = false, ev = {} }
        function o:RegisterEvent(e) self.ev[e] = true end
        function o:SetScript(n, fn) if n == "OnEvent" then events = fn end end
        for _, m in ipairs({ "SetAllPoints", "SetFrameStrata", "SetFrameLevel", "EnableMouse", "EnableMouseWheel" }) do o[m] = function() end end
        function o:Show() self.shown = true end
        function o:Hide() self.shown = false end
        function o:IsShown() return self.shown end
        made[#made + 1] = o
        return o
    end
    _G.print = function() end
    for _, n in ipairs({ "FriendsFrame", "AuctionHouseFrame", "AuctionFrame", "MailFrame", "ChatFrame1" }) do _G[n] = nil end
    local ns = Mock.load("Swap")
    return ns.Swap, made
end
local function view()
    local v = { open = false, shows = 0 }
    v.show = function() v.open = true; v.shows = v.shows + 1 end
    v.hide = function() v.open = false end
    return v
end

function T.test_hide_mode_hides_from_onshow_and_shows_ours()
    local W = setup(); local f = fake("FriendsFrame"); local v = view()
    W.Register("friends", { frame = "FriendsFrame", label = "friends list", mode = "hide", show = v.show, hide = v.hide })
    f:Show()
    eq(f.shown, false, "theirs hidden from its own OnShow hook"); eq(v.open, true, "ours shown")
end

function T.test_hide_mode_switch_reopens_theirs_once()
    local W = setup(); local f = fake("FriendsFrame"); local v = view(); local closes = 0
    W.Register("friends", { frame = "FriendsFrame", label = "friends list", mode = "hide", show = v.show, hide = function() closes = closes + 1; v.hide() end })
    f:Show(); eq(f.shown, false)
    W.Switch("friends")
    eq(f.shown, true, "theirs reopened"); eq(v.open, false); eq(closes, 1, "ours closed once")
    W.Switch("friends")
    eq(f.shown, false); eq(v.open, true)
    W.Restore("friends") -- our close path
    eq(W.UseBlizzard("friends"), false, "the switch ends with our window")
end

function T.test_session_frames_never_hidden_but_covered()
    local W, made = setup()
    for _, name in ipairs({ "AuctionHouseFrame", "MailFrame", "ChatFrame1" }) do
        local f = fake(name); local v = view()
        W.Register(name, { frame = name, label = name, mode = "hide", show = v.show, hide = v.hide }) -- asked for hide: refused
        f:Show()
        eq(f.hides, 0, name .. " never Hide()"); eq(f.shown, true, name .. " stays shown"); eq(f.alpha, 0, name .. " faded")
        eq(v.open, true, name .. " ours shown")
    end
    eq(_G.ChatFrame1.mouse, false, "chat: mouse off instead of a shield")
    local shields = 0
    for _, o in ipairs(made) do if o.shown then shields = shields + 1 end end
    eq(shields, 2, "a mouse shield over the AH and the mailbox")
end

function T.test_cover_session_end_restores_and_closes_ours()
    local W = setup(); local f = fake("MailFrame"); local v = view()
    local r = W.Register("mail", { frame = "MailFrame", label = "mailbox", mode = "cover", show = v.show, hide = v.hide })
    f:Show(); eq(f.alpha, 0); eq(r.shield:IsShown(), true)
    f:Hide() -- the game ended the mail session (CloseMail)
    eq(f.alpha, 1, "alpha restored"); eq(r.shield:IsShown(), false, "shield gone"); eq(v.open, false, "ours closed")
end

function T.test_setting_use_blizzard_leaves_theirs_alone()
    local W = setup(); local f = fake("AuctionHouseFrame"); local v = view()
    W.Register("ah", { frame = "AuctionHouseFrame", label = "auction house", mode = "cover", show = v.show, hide = v.hide })
    W.SetUseBlizzard("ah", true)
    eq(_G.TorporSimDB.swap.ah, true, "saved per account")
    f:Show()
    eq(f.alpha, 1); eq(v.open, false)
    W.SetUseBlizzard("ah", false) -- toggled back while the AH is open: takes over at once
    eq(f.alpha, 0); eq(v.open, true)
    W.SetUseBlizzard("ah", true)
    eq(f.alpha, 1); eq(v.open, false)
end

function T.test_switch_is_one_session_only()
    local W = setup(); local f = fake("AuctionHouseFrame"); local v = view()
    W.Register("ah", { frame = "AuctionHouseFrame", label = "auction house", mode = "cover", show = v.show, hide = v.hide })
    f:Show(); eq(f.alpha, 0)
    W.Switch("ah") -- the one-click button on our view
    eq(f.alpha, 1, "Blizzard's back"); eq(v.open, false); eq(f.shown, true, "session still open")
    W.Switch("ah"); eq(f.alpha, 0); eq(v.open, true)
    W.Switch("ah"); f:Hide(); f:Show()
    eq(f.alpha, 0, "the next session follows the setting again"); eq(v.open, true)
    eq(_G.TorporSimDB and _G.TorporSimDB.swap and _G.TorporSimDB.swap.ah, nil, "switch saves nothing")
end

function T.test_combat_leaves_blizzard_alone_until_regen()
    local W = setup(); local f = fake("FriendsFrame"); local v = view()
    W.Register("friends", { frame = "FriendsFrame", label = "friends list", mode = "hide", show = v.show, hide = v.hide })
    Mock.combat = true
    f:Show()
    eq(f.shown, true, "not hidden in combat"); eq(f.hides, 0); eq(v.open, true, "ours opens beside it")
    Mock.combat = false
    events(nil, "PLAYER_REGEN_ENABLED")
    eq(f.shown, false, "hidden after combat")
end

function T.test_load_on_demand_frame_and_reload_while_shown()
    local W = setup(); local v = view()
    W.Register("ah", { frame = "AuctionHouseFrame", label = "auction house", mode = "cover", show = v.show, hide = v.hide })
    _G.AuctionHouseFrame = nil
    local f = fake("AuctionHouseFrame"); f.shown = true -- loaded later, already open (a /reload at the auctioneer)
    events(nil, "ADDON_LOADED", "Blizzard_AuctionHouseUI")
    eq(f.alpha, 0, "taken over once attached"); eq(v.open, true)
    events(nil, "ADDON_LOADED", "Other")
    eq(#f.hooks.OnShow, 1, "hooked once")
end

function T.test_failed_view_restores_blizzard()
    local W = setup(); local f = fake("MailFrame")
    W.Register("mail", { frame = "MailFrame", label = "mailbox", mode = "cover", show = function() error("boom") end, hide = function() end })
    f:Show()
    eq(f.alpha, 1, "a broken view never leaves an invisible mailbox"); eq(f.shown, true)
end

function T.test_settings_rows_one_box_per_frame()
    local W = setup(); local v = view()
    W.Register("ah", { frame = "AuctionHouseFrame", label = "auction house", mode = "cover", show = v.show, hide = v.hide })
    W.Register("mail", { frame = "MailFrame", label = "mailbox", mode = "cover", show = v.show, hide = v.hide })
    local boxes, texts = {}, {}
    _G.CreateFrame = function(kind, name)
        local o = { kind = kind, Text = { SetText = function(_, t) texts[#texts + 1] = t end } }
        setmetatable(o, { __index = function() return function() end end })
        function o:SetScript(n, fn) self[n] = fn end
        function o:SetChecked(c) self.checked = c end
        function o:GetChecked() return self.checked end
        if kind == "CheckButton" then boxes[#boxes + 1] = o end
        return o
    end
    local parent = setmetatable({ CreateFontString = function() return setmetatable({ SetText = function(_, t) texts[#texts + 1] = t end }, { __index = function() return function() end end }) end }, { __index = function() return function() end end })
    local h = W.SettingsRows(parent, -100)
    eq(#boxes, 2); assert(h > 0, "height")
    assert(table.concat(texts, "|"):find("Use Blizzard's auction house", 1, true), table.concat(texts, "|"))
    boxes[2].checked = true; boxes[2].OnClick(boxes[2])
    eq(W.UseBlizzard("mail"), true)
end

function T.test_classic_auction_frame_never_hidden()
    local W = setup(); local f = fake("AuctionFrame"); local v = view()
    W.Register("ah", { frame = "AuctionFrame", label = "auction house", mode = "hide", show = v.show, hide = v.hide })
    f:Show()
    eq(f.hides, 0, "AuctionFrame (the older AH frame Market.lua/AH.lua fall back to) never Hide()"); eq(f.alpha, 0)
end

function T.test_hide_mode_switch_in_combat_keeps_ours_until_regen()
    local W = setup(); local f = fake("FriendsFrame"); local v = view()
    W.Register("friends", { frame = "FriendsFrame", label = "friends list", mode = "hide", show = v.show, hide = v.hide })
    f:Show(); eq(f.shown, false); eq(v.open, true)
    Mock.combat = true
    W.Switch("friends")
    eq(v.open, true, "ours stays open: theirs cannot reopen in combat")
    Mock.combat = false
    events(nil, "PLAYER_REGEN_ENABLED")
    eq(f.shown, true, "theirs reopened after combat"); eq(v.open, false)
end

function T.test_skip_leaves_the_blizzard_frame_alone()
    local W = setup(); local f = fake("FriendsFrame"); local v = view(); local tab = 2
    W.Register("friends", { frame = "FriendsFrame", label = "friends list", mode = "hide", show = v.show, hide = v.hide, skip = function() return tab ~= 1 end })
    f:Show()
    eq(f.shown, true, "who tab: theirs stays"); eq(v.open, false, "ours not opened")
    f:Hide(); tab = 1; f:Show()
    eq(f.shown, false, "friends tab: taken over"); eq(v.open, true)
    tab = 2; f:Show() -- /who while ours is open
    eq(f.shown, true, "who tab with ours open: theirs stays"); eq(v.open, true, "ours stays too")
end

return T
