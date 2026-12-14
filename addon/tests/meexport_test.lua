-- 4.21 P5 addon -> site #/me parity: Progress.lua carries the profession cooldowns, the <72h alt mail and the
-- BiS run-next card next to lockouts and the trainer cost plan (master prompt P5.1: cooldowns / mailExpiry / bisRunNext).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    return Mock.load("Progress")
end

function T.test_export_carries_cooldowns_mail_and_bis_card()
    local ns = setup()
    local nowT = 1700000000
    _G.time = function() return nowT end
    ns.Chars = {
        Key = function() return "me" end,
        Rows = function() return { { key = "me", e = { cds = { [999] = nowT + 60 }, mailIn = { { expiresAt = nowT + 3600, items = 2 } } } }, { key = "alt", e = {} } } end,
        CdLines = function(e) return { { id = 999, name = "Arcane Vitality", readyAt = e.cds[999], ready = false, text = "Arcane Vitality  ready in 1 m" } } end,
        MailExpiring = function() return 1, nowT + 3600 end,
    }
    ns.BiS = { Next = function() return { have = 3, total = 17, toEnchant = 2, next = { { name = "Stratholme", kind = "dungeon", n = 2, gain = 11 } } } end }
    local p = ns.Progress.Export()
    assert(p.cooldowns and p.cooldowns[1].id == 999 and p.cooldowns[1].name == "Arcane Vitality", "the profession CDs of this character")
    assert(p.mailExpiry and p.mailExpiry.n == 1 and p.mailExpiry.soon == nowT + 3600, "the <72h mail of this character")
    local b = p.bisRunNext
    assert(b and b.have == 3 and b.total == 17 and b.toEnchant == 2 and b.next[1].name == "Stratholme", "the BiS run-next card")
end

function T.test_export_without_chars_or_bis_has_no_card_fields()
    local ns = setup()
    local p = ns.Progress.Export()
    assert(p.cooldowns == nil and p.mailExpiry == nil and p.bisRunNext == nil, "absent modules lose only their own fields")
end

return T