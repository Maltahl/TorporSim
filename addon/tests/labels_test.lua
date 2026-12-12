-- F398: TorporSim's own words for the Crafts, Level Up and Disenchant tab labels (clean-room: none may equal a label of another addon).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/tests/[^/]*$") or ".") .. "/TorporSim/"
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function labels(tabs) local o = {}; for _, t in ipairs(tabs) do o[t[1]] = t[2] end return o end

local OLD = { "My Crafts", "All Recipes", "Your Time", "Recipes to Learn", "Road to 300", "Learn Next", "Auction House", "My Bags", "Find a Material" }

function T.test_crafts_tab_labels_are_ours_and_keys_unchanged()
    Mock.reset(); local ns = Mock.load("Crafts", "Disenchant"); local CB = ns.CraftsBook or ns.Crafts
    assert(CB and CB.TABS, "tab table exported")
    local l = labels(CB.TABS)
    eq(l.mine, "Known Recipes"); eq(l.all, "Every Recipe"); eq(l.time, "Farm or Craft"); eq(l.learn, "Not Yet Learned")
    eq(l.shuffle, "Shuffles"); eq(l.de, "Disenchant")
end

function T.test_level_up_tab_labels()
    Mock.reset(); local ns = Mock.load("Crafts", "Disenchant"); local CB = ns.CraftsBook or ns.Crafts
    assert(CB.LEVEL_TABS, "level up tab table exported")
    local l = labels(CB.LEVEL_TABS)
    eq(l.next, "Next Point"); eq(l.road, "Skill Path 1-300"); eq(l.learn, "Next to Train")
end

function T.test_disenchant_tab_labels()
    Mock.reset(); local D = Mock.load("Crafts", "Disenchant").Disenchant
    local l = labels(D.TABS)
    eq(l.ah, "On the AH"); eq(l.bags, "In My Bags"); eq(l.find, "Source a Material")
end

function T.test_old_labels_gone_from_code_strings()
    for _, f in ipairs({ "Crafts.lua", "Disenchant.lua" }) do
        local fh = assert(io.open(dir .. f)); local n = 0
        for line in fh:lines() do
            n = n + 1
            local code = line:gsub("%-%-.*$", ""):gsub("In My Bags", "")
            for _, old in ipairs(OLD) do
                assert(not code:find('"[^"]*' .. old .. '[^"]*"'), f .. ":" .. n .. " still says '" .. old .. "'")
            end
        end
        fh:close()
    end
end
return T
