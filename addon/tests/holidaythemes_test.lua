-- HolidayThemes H.at against known calendar dates (review r1: the generated wday mapping was off by one
-- day and the "last X of the month" check missed occurrences landing on day 24/25). The site's
-- holiday-particles.js activeAt() is the reference implementation; these dates are its answers.
-- Timestamps are UTC noon, so no timezone can move the date.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_week_rules_fire_on_the_right_day()
    Mock.reset()
    -- run.lua keeps _G between files: an earlier file may leave a frozen _G.time closure, which would
    -- make every date "equal" to Easter; pin the real clock for the duration of this test
    local oldT, oldD = _G.time, _G.date
    _G.time, _G.date = os.time, os.date
    local H = Mock.load("HolidayThemes").HolidayThemes
    -- UK Early May bank holiday = first Monday of May: 2026-05-04, not 05-05
    eq(H.at(1777896000), "uk:early-may-bank-holiday", "first Monday of May 2026 is the 4th")
    eq(H.at(1777982400), nil, "the day after is not a holiday")
    -- UK Spring bank holiday = last Monday of May: 2026-05-25 (day 25: the old `> 25` check missed it)
    eq(H.at(1779710400), "uk:spring-bank-holiday", "last Monday of May 2026 is the 25th")
    eq(H.at(1779796800), nil, "the day after is not a holiday")
    -- UK Summer bank holiday = last Monday of August: 2026-08-31
    eq(H.at(1788177600), "uk:summer-bank-holiday")
    -- review r2: the week BEFORE a last-day occurrence must be nil. The old lastDay read
    -- (local-midnight epoch back through "!*t") lost a day east of UTC and fired 2026-08-24 too.
    eq(H.at(1787572800), nil, "2026-08-24 is not the last Monday of August 2026")
    -- STX = last Sunday of July: 2026-07-26, and 2021-07-25 (a last Sunday landing on the 25th)
    eq(H.at(1785067200), "wow:stranglethorn-fishing-extravaganza", "last Sunday of July 2026 is the 26th")
    eq(H.at(1785153600), nil, "the day after is not a holiday")
    eq(H.at(1627214400), "wow:stranglethorn-fishing-extravaganza", "last Sunday of July 2021 is the 25th")
    -- and Easter Sunday still wins its own day (the frozen-clock bug made every day Easter)
    eq(H.at(1775390400), "dk:p-skedag", "Easter Sunday 2026 is the 5th of April")
    -- review r3: a DST switch between Easter Sunday and the target day shifted the fixed-86400
    -- comparison by an hour and the holiday never fired. 2024-03-31 was that switch day in dk/pl.
    eq(H.at(1711972800), "dk:2-p-skedag", "Easter Monday 2024-04-01 fires across the DST switch")
    eq(H.at(1717070400), "pl:bo-e-cia-o", "Corpus Christi 2024-05-30 (easter+60) fires across the switch")
    eq(H.at(1712059200), nil, "2024-04-02 is not an easter-rule day")
    _G.time, _G.date = oldT, oldD
end

return T
