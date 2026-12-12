-- F101 Reputation race + Class War chart (opt-in): consent "rep" (off by default, own Settings > Privacy row), the export's repGuild flag,
-- John tool rep.race_status (consent state only: no alt names, gold or mail ever).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function client()
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimDB = {}
    _G.InCombatLockdown = function() return Mock.combat end
end

function T.test_rep_consent_text_row_and_default_off()
    client()
    local ns = Mock.load("Consent")
    local C = ns.Consent
    assert(C.TEXT.rep and C.TEXT.rep:find("Off by default", 1, true), "text says off by default")
    assert(C.TEXT.rep:find("Non-guild", 1, true) and C.TEXT.rep:find("at least 5", 1, true), "text names the Non-guild label and the 5-contributor floor")
    assert(C.TEXT.rep:find("John", 1, true), "text names John")
    eq(C.Get("rep"), false, "off by default")
    local row
    for _, r in ipairs(C.PRIVACY_ROWS) do if r[1] == "rep" then row = r end end
    assert(row and row[2]:find("reputation", 1, true), "a Privacy row")
end

function T.test_export_carries_rep_flag_and_nothing_private()
    client()
    local ns = Mock.load("Json", "Consent", "Progress", "Export")
    local s = assert(ns.BuildExport())
    assert(s:find('"repGuild":false', 1, true), "off: false")
    ns.Consent.Set("rep", true)
    assert(ns.BuildExport():find('"repGuild":true', 1, true), "on: true")
end

function T.test_john_tool_reports_consent_only()
    client()
    local ns = Mock.load("Consent", "Tools")
    local r = assert(ns.Tools.reg["rep.race_status"], "tool registered")
    eq(r.kind, "read")
    local out = ns.Tools.Call("rep.race_status", {})
    eq(out.ok, true); eq(out.r.on, false)
    ns.Consent.Set("rep", true)
    out = ns.Tools.Call("rep.race_status", {})
    eq(out.r.on, true)
    for k in pairs(out.r) do assert(k == "on" or k == "page", "no private field: " .. k) end
end

return T
