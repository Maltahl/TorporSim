-- TorporSim: boss timeline bars (F214, spec naowh-raid-tools.md "Boss reminder timeline", clean-room; feeds F209).
-- Blizzard's own encounter timeline (C_EncounterTimeline, probed in game: see docs/evidence/4.20/blizzard-boss-timeline-b.md)
-- drawn as a few bars under the run window's lines. Forever hands out the ability name and icon as secret values in combat: they
-- go straight to SetText / SetTexture and are never compared, joined, formatted or stored. Time left is readable; a secret time
-- left means no bar. Every API call is pcall'd (unknown-probe). No protected calls, no Blizzard frame touched.
-- Setting bossTimeline (default on). John tools: boss.timeline (read), boss.timeline_show (action).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local BT = {}
ns.BossTimeline = BT
BT.MAX, BT.ROW = 5, 14
BT.SPAN = 20 -- a bar is full at this many seconds left

local live, ticker, ev, hostFrame

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function api() local C = _G.C_EncounterTimeline; return type(C) == "table" and C or nil end
local function call(name, ...)
    local C = api()
    if not C or type(C[name]) ~= "function" then return nil end
    local ok, a = pcall(C[name], ...)
    if ok then return a end
end
local function on() local S = ns.Settings; return not (S and S.Get) or S.Get("bossTimeline") ~= false end

function BT.Available() local C = api(); return C ~= nil and type(C.GetEventList) == "function" end
function BT.Live() return live == true end

-- -> { { id, left (s, readable), name, icon (both may be secret: sinks only) } } soonest first, at most BT.MAX
function BT.Read()
    local out = {}
    local list = call("GetEventList")
    if type(list) ~= "table" then return out end
    for _, id in ipairs(list) do
        if #out >= 64 then break end
        if not secret(id) then -- an id we cannot read cannot be queried or told apart
            local left = call("GetEventTimeRemaining", id)
            if not secret(left) and type(left) == "number" and left == left and left >= 0 then
                local info = call("GetEventInfo", id)
                if type(info) ~= "table" then info = {} end
                out[#out + 1] = { id = id, left = left, name = info.name, icon = info.iconFileID }
            end
        end
    end
    table.sort(out, function(a, b) if a.left ~= b.left then return a.left < b.left end return tostring(a.id) < tostring(b.id) end)
    for i = #out, BT.MAX + 1, -1 do out[i] = nil end
    return out
end

local function makeRow(f)
    local r = _G.CreateFrame("StatusBar", nil, f)
    r:SetSize(234, BT.ROW - 2)
    r:SetMinMaxValues(0, BT.SPAN)
    if r.SetStatusBarTexture then r:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8") end
    if r.SetStatusBarColor then r:SetStatusBarColor(0.8, 0.5, 0.1, 0.7) end
    r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(BT.ROW - 2, BT.ROW - 2); r.icon:SetPoint("LEFT", r, "LEFT", 0, 0)
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.name:SetPoint("LEFT", r.icon, "RIGHT", 3, 0)
    r.name:SetWidth(170); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
    r.time = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.time:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    return r
end

-- Paint the bars into window f, the first one `top` pixels below its top edge. -> pixels used (0 = nothing shown).
-- When f.btBase is set (the window's height without the bars) the window height is set too.
function BT.Paint(f, top)
    if not f or not _G.CreateFrame then return 0 end
    local bars = on() and BT.Read() or {}
    if #bars == 0 and not f.btRows then return 0 end
    f.btTop = top
    local ok = pcall(function()
        f.btRows = f.btRows or {}
        for i = 1, BT.MAX do
            local r = f.btRows[i]
            local b = bars[i]
            if b and not r then r = makeRow(f); f.btRows[i] = r end
            if r then
                if b then
                    r:ClearAllPoints(); r:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -(top + (i - 1) * BT.ROW))
                    r:SetValue(math.min(b.left, BT.SPAN))
                    r.icon:SetTexture(b.icon) -- sink: maybe secret
                    r.name:SetText(b.name)    -- sink: maybe secret
                    r.time:SetText(string.format("%.0f", b.left)) -- %.0f: %d overflows past 2^31
                    r:Show()
                else r:Hide() end
            end
        end
    end)
    local h = ok and #bars * BT.ROW or 0
    if f.btBase and f.SetHeight then f:SetHeight(f.btBase + h) end
    return h
end

local function repaint()
    local f = hostFrame
    if f and f.IsShown and f:IsShown() and f.btTop then BT.Paint(f, f.btTop) end
end
-- the Tracker window tells us where to draw
function BT.Host(f) hostFrame = f end

local function stopTicker() if ticker then pcall(ticker.Cancel, ticker); ticker = nil end end
local function startTicker()
    stopTicker()
    local T = _G.C_Timer
    if not (T and T.NewTicker) then return end
    local wrap = ns.Governor and ns.Governor.wrap
    local fn = wrap and wrap("BossTimeline", repaint) or function() pcall(repaint) end
    ticker = T.NewTicker(0.25, fn)
end

function BT.OnEvent(e)
    if e == "ENCOUNTER_START" then live = true; startTicker()
    elseif e == "ENCOUNTER_END" then live = false; stopTicker(); repaint()
    elseif e == "ENCOUNTER_TIMELINE_EVENT_ADDED" or e == "ENCOUNTER_TIMELINE_EVENT_REMOVED" then repaint() end
end

function BT.RegisterTools()
    local TL = ns.Tools
    if not TL or BT.toolsDone then return end
    BT.toolsDone = true
    TL.Register("boss.timeline", { kind = "read", desc = "Blizzard's boss timeline: whether the game offers it, how many bars are up and seconds to the next one (names and icons are hidden by the game, display only)",
        returns = "{ available, live, n, next (s) | nil }", run = function()
            local bars = BT.Read()
            return { available = BT.Available(), live = BT.Live(), n = #bars, next = bars[1] and math.floor(bars[1].left * 10 + 0.5) / 10 or nil }
        end })
    TL.Register("boss.timeline_show", { kind = "action", desc = "Turn the boss timeline bars in the run window on or off",
        args = { on = { type = "boolean", req = true } }, returns = "{ on }", run = function(a)
            if not ns.Settings then error("settings not loaded", 0) end
            ns.Settings.Set("bossTimeline", a.on)
            return { on = a.on }
        end })
end

if _G.CreateFrame then
    ev = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "ENCOUNTER_START", "ENCOUNTER_END", "ENCOUNTER_TIMELINE_EVENT_ADDED", "ENCOUNTER_TIMELINE_EVENT_REMOVED" }) do
        pcall(ev.RegisterEvent, ev, e) -- the timeline events are unknown-probe: a missing name must not break the rest
    end
    ev:SetScript("OnEvent", function(_, e) if e == "PLAYER_LOGIN" then BT.RegisterTools() else pcall(BT.OnEvent, e) end end)
end
