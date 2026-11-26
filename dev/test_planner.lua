-- Offline checks for the data layer and the planner. Globals: ADDON_DIR, TOOLS_DIR, JIT (optional "off").
local stub = dofile(TOOLS_DIR .. "/wowstub.lua")
if JIT == "off" and jit then jit.off() end

local ns = stub.loadAddon(ADDON_DIR, "CraftPath", SKIP_UI == "1" and { ["UI.lua"] = true, ["Core.lua"] = true } or nil)
CraftPathDB = { opts = {}, vendor = {}, vendorLtd = {}, trainer = {}, live = {}, exclude = {}, chars = {} }
ns.char = { known = {} }
local DB, P, Planner, U = ns.DB, ns.Prices, ns.Planner, ns.Util

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        print("  FAIL: " .. msg)
    end
end

-- synthetic but deterministic auction prices derived from vendor values
local sell = {}
for id, price in ns.Data.sellPrices:gmatch("(%d+):(%d+)") do sell[tonumber(id)] = tonumber(price) end
local function fillPrices(noGaps)
    stub.ah = {}
    for id, price in pairs(sell) do
        if noGaps or id % 10 ~= 3 then
            stub.ah[id] = math.max(5, math.floor(price * (2 + (id % 7)) * 0.9))
        end
    end
end
fillPrices(false)

print("== data")
local total = 0
for _, prof in ipairs(DB.professions) do
    local p = DB.Get(prof.id)
    check(p ~= nil, "no data for " .. prof.name)
    total = total + #p.list
    for _, r in ipairs(p.list) do
        check(r.learn >= 1 and r.learn <= 400, prof.name .. " learn range " .. r.spell)
        check(r.low <= r.grey, prof.name .. " low>grey " .. r.spell)
        check(#r.reagents > 0, prof.name .. " no reagents " .. r.spell)
        for _, re in ipairs(r.reagents) do
            check(re[1] > 0 and re[2] > 0, "bad reagent " .. r.spell)
        end
        check(r.min >= 1 and r.max >= r.min, "bad yield " .. r.spell)
    end
end
print("  recipes parsed: " .. total)
check(total > 2000, "expected >2000 recipes")
check(DB.SpellProfession(2329) == 171, "spell index")
check(DB.TeachItemSpell(2553) == 3230, "teach index")

print("== chance")
local r = { learn = 40, low = 50, grey = 90, nsk = 1 }
check(Planner.Chance(r, 39) == 0, "below learn")
check(Planner.Chance(r, 40) == 1, "orange")
check(Planner.Chance(r, 50) == 1, "at yellow")
check(math.abs(Planner.Chance(r, 70) - 0.5) < 1e-9, "midpoint")
check(Planner.Chance(r, 90) == 0, "grey")

print("== money")
check(U.Money(123456):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") == "12g 34s", "money gold " .. U.Money(123456))
check(U.Money(0):find("0") ~= nil, "money zero")

local function strip(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function validate(plan, label, from, to)
    check(plan ~= nil, label .. ": no plan")
    if not plan then return end
    -- contiguous coverage
    local s = from
    local craftNet = 0
    for _, step in ipairs(plan.steps) do
        if step.type == "craft" or step.type == "gap" then
            check(step.from == s, label .. ": gap in coverage at " .. s .. " (step from " .. tostring(step.from) .. ")")
            s = step.to
            if step.type == "craft" then
                craftNet = craftNet + step.cost
                check(step.crafts > 0 and step.crafts == step.crafts, label .. ": bad crafts")
                check(step.pFirst > 0 and step.pFirst <= 1, label .. ": bad chance")
            end
        end
    end
    check(s == to, label .. ": ends at " .. s .. " not " .. to)
    local t = plan.totals
    check(t.net == t.net, label .. ": NaN total")
    local diff = math.abs(craftNet - (t.mats - t.sales))
    check(diff < math.max(5, math.abs(craftNet) * 1e-6), label .. string.format(": craft net %.1f != mats-sales %.1f", craftNet, t.mats - t.sales))
    check(math.abs(t.net - (t.mats - t.sales + t.recipes + t.ranks)) < 1, label .. ": net sum")
end

local function summarize(plan, name, lines)
    local t = plan.totals
    print(string.format("  %-15s net %-12s mats %-12s sales %-12s recipes %-10s ranks %-8s steps %d gaps %d skipped %d cands %d",
        name, strip(U.Money(t.net)), strip(U.Money(t.mats)), strip(U.Money(t.sales)), strip(U.Money(t.recipes)),
        strip(U.Money(t.ranks)), #plan.steps, plan.gapPoints, #plan.skipped, plan.candidates or 0))
    for i = 1, math.min(lines or 0, #plan.steps) do
        local st = plan.steps[i]
        if st.type == "craft" then
            print(string.format("      %3d-%3d craft x%-6.1f spell %-8d %3.0f%%-%3.0f%%  net %s", st.from, st.to, st.crafts, st.r.spell,
                st.pFirst * 100, st.pLast * 100, strip(U.NetMoney(st.cost))))
        elseif st.type == "learn" then
            print(string.format("      learn spell %-8d via %-8s cost %s%s", st.r.spell, st.how, strip(U.Money(st.cost)), st.estimate and " (est)" or ""))
        elseif st.type == "rank" then
            print(string.format("      train %s (cost %s)", st.name, strip(U.Money(st.cost))))
        elseif st.type == "inter" then
            print(string.format("      intermediate x%.1f spell %d", st.crafts, st.r.spell))
        else
            print(string.format("      GAP %d-%d", st.from, st.to))
        end
    end
end

local opts = {}
for k, v in pairs(ns.defaults) do opts[k] = v end
opts.exclude = {}

print("== plans 1-300, nothing known, default options")
local clock = os.clock
for _, prof in ipairs(DB.professions) do
    local t0 = clock()
    local plan, err = Planner.Build(prof.id, 1, 300, opts)
    local dt = clock() - t0
    check(plan ~= nil, prof.name .. ": " .. tostring(err))
    if plan then
        validate(plan, prof.name, 1, 300)
        summarize(plan, prof.name, prof.id == 197 and 40 or 0)
        print(string.format("      build time %.0f ms, shopping %d items, sell %d items", dt * 1000, #plan.shopping, #plan.sell))
    end
end

print("== variants (tailoring)")
local function variant(label, change, from, to)
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.exclude = {}
    change(o)
    local plan = Planner.Build(197, from or 1, to or 300, o)
    validate(plan, label, from or 1, to or 300)
    summarize(plan, label, 0)
    return plan
end
local base = variant("default", function() end)
local vendorOnly = variant("vendor-only", function(o) o.sellMode = "vendor" end)
local noSell = variant("no-sell", function(o) o.sellMode = "none" end)
local noCap = variant("no-cap", function(o) o.ahCap = 0 end)
local noLearn = variant("known-only", function(o) o.srcTrainer, o.srcVendor, o.srcAH = false, false, false end)
check(noSell.totals.net >= vendorOnly.totals.net - 1, "no-sell should not be cheaper than vendor-only")
check(vendorOnly.totals.net >= base.totals.net - 1, "vendor-only should not be cheaper than best")
check(noCap.totals.net <= base.totals.net + 1, "no cap should not cost more than cap 10")
check(noSell.totals.sales == 0, "no-sell has sales")
-- with sales ignored a stretch never costs more than its materials (reused crafts can make it less)
for _, st in ipairs(noSell.steps) do
    if st.type == "craft" then
        check(st.cost >= -1e-6 and st.cost <= st.mats + 1e-6,
            string.format("ignore-sales stretch %d-%d costs %.1f against materials %.1f", st.from, st.to, st.cost, st.mats))
    end
end
check(noLearn.totals.recipes == 0, "known-only bought recipes")
variant("75-150", function() end, 75, 150)
variant("min 50%", function(o) o.minChance = 50 end)
local ex = variant("exclude-first", function(o)
    for _, st in ipairs(base.steps) do
        if st.type == "craft" then o.exclude[st.r.spell] = true break end
    end
end)
check(ex.totals.net >= base.totals.net - 1, "excluding a recipe made the plan cheaper")

print("== known recipes and skill caps")
stub.skills[197] = { 60, 75 }
for _, rr in ipairs(DB.Get(197).list) do
    if rr.learn <= 60 and rr.src:find("T", 1, true) then stub.known[rr.spell] = true end
end
local plan = Planner.Build(197, 60, 300, opts)
validate(plan, "tailoring 60-300", 60, 300)
summarize(plan, "from 60, cap 75", 12)
local ranks = 0
for _, st in ipairs(plan.steps) do if st.type == "rank" then ranks = ranks + 1 end end
check(ranks == 3, "expected 3 rank steps, got " .. ranks)

print("== learned corrections")
CraftPathDB.live[2385] = { grey = 80, low = 50, reagents = "2996:2,2320:1" }
CraftPathDB.trainer[2385] = { cost = 77, skill = 12 }
DB.Invalidate(197)
local rr = DB.Get(197).bySpell[2385]
check(rr.grey == 80 and rr.low == 50 and rr.learn == 12 and rr.trainCost == 77, "override applied")
check(rr.reagents[1][1] == 2996 and rr.reagents[1][2] == 2, "reagent override applied")
CraftPathDB.live[2385], CraftPathDB.trainer[2385] = nil, nil
DB.Invalidate(197)

print("== cooldown recipes")
local function usesSpell(p, spell)
    for _, st in ipairs(p.steps) do
        if st.r and st.r.spell == spell then return true end
    end
    return false
end
-- make Mooncloth dear to buy and nearly free to craft: the planner must still not craft it
stub.ah[14342], stub.ah[14256] = 300000, 100
local moon = Planner.Build(197, 250, 300, opts)
validate(moon, "tailoring 250-300", 250, 300)
check(not usesSpell(moon, 18560), "Mooncloth is crafted despite its cooldown")
check(moon.cooldownSkipped >= 1, "cooldown recipe not counted as left out")
-- Mooncloth Leggings (18440) need 4 Mooncloth: those must be priced at the auction house
local leggings = Planner.PriceRecipe(197, 18440, opts)
check(leggings ~= nil, "Mooncloth Leggings could not be priced")
if leggings then
    local found = false
    for i, re in ipairs(DB.Get(197).bySpell[18440].reagents) do
        if re[1] == 14342 then
            found = true
            check(leggings.srcs[i] == "ah" and leggings.prices[i] == 300000,
                "Mooncloth priced as " .. tostring(leggings.srcs[i]) .. " " .. tostring(leggings.prices[i]))
        end
    end
    check(found, "Mooncloth Leggings do not list Mooncloth")
end
-- with no auction price for Mooncloth, recipes that need it drop out instead of crafting it
stub.ah[14342] = nil
check(Planner.PriceRecipe(197, 18440, opts) == nil, "Mooncloth Leggings priced without a Mooncloth price")
-- transmutes never appear in an alchemy route, even with everything known
for _, rr2 in ipairs(DB.Get(171).list) do stub.known[rr2.spell] = true end
local alch = Planner.Build(171, 200, 300, opts)
validate(alch, "alchemy 200-300", 200, 300)
for _, spell in ipairs({ 11479, 11480, 17187, 17559, 17560, 17561, 17562, 17563, 17564, 17565, 17566, 25146, 1317279 }) do
    check(not usesSpell(alch, spell), "transmute " .. spell .. " used in the route")
end
check(alch.cooldownSkipped >= 10, "alchemy cooldown recipes not counted: " .. tostring(alch.cooldownSkipped))
for _, rr2 in ipairs(DB.Get(171).list) do stub.known[rr2.spell] = nil end
-- a cooldown the client reports is honoured even when the recipe is not on the bundled list
local firstSpell
for _, st in ipairs(Planner.Build(129, 1, 100, opts).steps) do
    if st.type == "craft" then firstSpell = st.r.spell break end
end
check(firstSpell ~= nil, "first aid route has a craft")
GetSpellBaseCooldown = function(spell) return spell == firstSpell and 345600000 or 0, 0 end
DB.Invalidate(129)
local firstAid = Planner.Build(129, 1, 100, opts)
check(not usesSpell(firstAid, firstSpell), "client-reported cooldown ignored")
GetSpellBaseCooldown = nil
DB.Invalidate(129)
print("  tailoring 250-300 left out " .. moon.cooldownSkipped .. ", alchemy 200-300 left out " .. alch.cooldownSkipped)

print("== alternatives for a stretch, and the player's own picks")
stub.ah[14342] = 300000
local route = Planner.Build(197, 1, 300, opts)
local checkedSteps, pickStep, pickAlt = 0, nil, nil
for _, st in ipairs(route.steps) do
    if st.type == "craft" then
        local alts = Planner.Alternatives(route, st)
        check(#alts > 0, "no alternatives for " .. st.from .. "-" .. st.to)
        local current, lastFull
        for i, alt in ipairs(alts) do
            if alt.current then
                check(current == nil, "two current options for " .. st.from)
                current = alt
            end
            check(alt.points > 0 and alt.from >= st.from and alt.to <= st.to, "option outside its range")
            check(alt.full == (alt.points == st.to - st.from), "full flag wrong")
            check(math.abs(alt.perPoint - (alt.cost + alt.acq) / alt.points) < 1e-6, "per point wrong")
            -- within the fully covering, normal-chance group the list is cheapest first
            if alt.full and not alt.lowChance then
                if lastFull then check(alt.perPoint >= lastFull.perPoint - 1e-6, "options not sorted at " .. st.from) end
                lastFull = alt
            end
            if i > 1 then check(not (alt.full and not alts[i - 1].full), "partial option ranked above a full one") end
        end
        -- the same options ranked by plain material cost, as if nothing made sells
        check(math.abs(st.mats - st.crafts * st.c.mat) < 1e-6, "step materials figure wrong at " .. st.from)
        local byMats = Planner.Alternatives(route, st, "mats")
        check(#byMats == #alts, "material ranking lists a different set of options")
        local lastMats
        for _, alt in ipairs(byMats) do
            check(alt.mats >= 0 and math.abs(alt.mats - alt.crafts * alt.c.mat) < 1e-6, "materials figure wrong")
            check(math.abs(alt.matsPerPoint - (alt.mats + alt.acq) / alt.points) < 1e-6, "materials per point wrong")
            if alt.full and not alt.lowChance then
                if lastMats then
                    check(alt.matsPerPoint >= lastMats.matsPerPoint - 1e-6, "options not sorted by materials at " .. st.from)
                end
                lastMats = alt
            end
        end
        check(current ~= nil, "route's own choice missing from the options for " .. st.from)
        if current then
            -- costed from the same starting point, the route's choice must match the route
            check(current.full, "route's choice does not cover its own range")
            check(math.abs(current.cost - st.cost) < math.max(1, math.abs(st.cost) * 1e-6),
                string.format("current option cost %.2f differs from route %.2f at %d", current.cost, st.cost, st.from))
            check(math.abs(current.crafts - st.crafts) < 1e-6, "current option crafts differ from route")
            check(current.acq == 0, "route's own recipe counted as an extra purchase")
        end
        checkedSteps = checkedSteps + 1
        if not pickStep and st.to - st.from >= 5 then
            for _, alt in ipairs(alts) do
                if alt.full and not alt.current and not alt.lowChance then
                    pickStep, pickAlt = st, alt
                    break
                end
            end
        end
    end
end
check(checkedSteps > 5, "too few craft steps checked")
check(pickStep ~= nil, "no stretch with a second full option to pick")
if pickStep then
    local pinOpts = {}
    for k, v in pairs(opts) do pinOpts[k] = v end
    pinOpts.exclude, pinOpts.pins = {}, {}
    Planner.SetPin(pinOpts, 197, pickAlt.from, pickAlt.to, pickAlt.r.spell)
    check(Planner.PinCount(pinOpts, 197) == 1, "pin not stored")
    local pinnedPlan = Planner.Build(197, 1, 300, pinOpts)
    validate(pinnedPlan, "pinned tailoring", 1, 300)
    local covered = 0
    for _, st in ipairs(pinnedPlan.steps) do
        if st.type == "craft" then
            local a, b = math.max(st.from, pickAlt.from), math.min(st.to, pickAlt.to)
            if b > a then
                check(st.r.spell == pickAlt.r.spell, "picked range " .. a .. "-" .. b .. " uses another recipe")
                check(st.pinned == true, "picked stretch not marked as picked")
                covered = covered + (b - a)
            elseif st.pinned then
                check(false, "a stretch outside the pick is marked as picked")
            end
        end
    end
    check(covered == pickAlt.to - pickAlt.from, "pick covers " .. covered .. " of " .. (pickAlt.to - pickAlt.from))
    print(string.format("  picked spell %d for %d-%d: net %s -> %s", pickAlt.r.spell, pickAlt.from, pickAlt.to,
        strip(U.Money(route.totals.net)), strip(U.Money(pinnedPlan.totals.net))))

    -- a newer pick replaces the overlapping part of an older one and keeps the rest
    Planner.SetPin(pinOpts, 197, 100, 120, 111)
    Planner.SetPin(pinOpts, 197, 105, 110, 222)
    local parts = {}
    for _, pin in ipairs(pinOpts.pins[197]) do
        if pin.spell == 111 or pin.spell == 222 then parts[#parts + 1] = pin.spell .. ":" .. pin.from .. "-" .. pin.to end
    end
    table.sort(parts)
    check(table.concat(parts, ",") == "111:100-105,111:110-120,222:105-110", "pin trimming: " .. table.concat(parts, ","))
    -- picks for recipes that cannot be used are ignored rather than breaking the plan
    local ignored = Planner.Build(197, 1, 300, pinOpts)
    validate(ignored, "plan with unusable picks", 1, 300)
    Planner.ClearPins(pinOpts, 197)
    check(Planner.PinCount(pinOpts, 197) == 0, "clearing picks")
end
stub.ah[14342] = nil

print("== recipes that are left out, and why")
local function hiddenEntry(p, spell)
    for _, h in ipairs(p.hidden) do
        if h.r.spell == spell then return h end
    end
end
local function isCandidate(p, spell)
    for _, c in ipairs(p.cands) do
        if c.r.spell == spell then return true end
    end
    return false
end
local function withOpts(change)
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.exclude, o.pins = {}, {}
    if change then change(o) end
    return o
end
-- Runecloth Reagent Bag (1257465) is a Merchant's Favor recipe that also needs Friendly standing
stub.standing = 4
local leftOut = Planner.Build(197, 215, 260, withOpts())
local bagEntry = hiddenEntry(leftOut, 1257465)
check(bagEntry ~= nil and not isCandidate(leftOut, 1257465), "favor recipe should be left out by default")
if bagEntry then
    check(bagEntry.reason:find("Merchant's Favor recipes are switched off", 1, true) ~= nil, "reason names the switch: " .. bagEntry.reason)
    check(bagEntry.reason:find("needs ", 1, true) ~= nil, "reason names the reputation: " .. bagEntry.reason)
    print("  Runecloth Reagent Bag: " .. bagEntry.reason)
end
-- nothing in range goes missing: every recipe is either usable or listed with a reason
local inRange = 0
for _, rr3 in ipairs(DB.Get(197).list) do
    if rr3.grey > 215 and rr3.learn < 260 and rr3.grey > rr3.learn and #rr3.reagents > 0 then inRange = inRange + 1 end
end
check(leftOut.candidates + #leftOut.hidden == inRange,
    string.format("%d usable + %d left out ~= %d recipes in range", leftOut.candidates, #leftOut.hidden, inRange))
for _, h in ipairs(leftOut.hidden) do
    check(type(h.reason) == "string" and h.reason ~= "", "left-out recipe " .. h.r.spell .. " has no reason")
end
-- switch on, still not Friendly: only the reputation is in the way
local notFriendly = Planner.Build(197, 215, 260, withOpts(function(o) o.srcFavor = true end))
bagEntry = hiddenEntry(notFriendly, 1257465)
check(bagEntry ~= nil and bagEntry.reason:find("needs ", 1, true) ~= nil
    and bagEntry.reason:find("switched off", 1, true) == nil, "reputation alone: " .. tostring(bagEntry and bagEntry.reason))
-- Friendly: it becomes a normal option
stub.standing = 5
local friendly = Planner.Build(197, 215, 260, withOpts(function(o) o.srcFavor = true end))
check(hiddenEntry(friendly, 1257465) == nil and isCandidate(friendly, 1257465), "favor recipe usable once Friendly")
stub.standing = nil
-- the other reasons
local late = Planner.Build(197, 240, 300, withOpts(function(o) o.exclude[18402] = true end))
local moonEntry = hiddenEntry(late, 18560)
check(moonEntry ~= nil and moonEntry.reason == "has a cooldown" and moonEntry.cooldown == true, "cooldown reason")
local excludedEntry = hiddenEntry(late, 18402)
check(excludedEntry ~= nil and excludedEntry.reason == "excluded by you" and excludedEntry.excluded == true, "excluded reason")
-- a recipe you could get, but with a material nobody sells, says which material
check(#late.skipped > 0, "expected some recipes with an unpriced material")
for _, skippedRecipe in ipairs(late.skipped) do
    local entry = hiddenEntry(late, skippedRecipe.r.spell)
    check(entry ~= nil and entry.reason:find("no price for ", 1, true) == 1,
        "missing price reason for " .. skippedRecipe.r.spell .. ": " .. tostring(entry and entry.reason))
end
-- Mooncloth Leggings (18440) is a drop whose recipe is not on the auction house
local leggingsEntry = hiddenEntry(late, 18440)
check(leggingsEntry ~= nil and leggingsEntry.reason:find("not seen on the auction house", 1, true) ~= nil,
    "drop recipe reason: " .. tostring(leggingsEntry and leggingsEntry.reason))
local offEntry
for _, h in ipairs(Planner.Build(197, 215, 260, withOpts(function(o) o.srcVendor = false; o.srcAH = false end)).hidden) do
    if h.reason:find("vendor recipes are switched off", 1, true) then offEntry = h end
end
check(offEntry ~= nil, "switched-off vendor recipes say so")

-- for one stretch: what is left out, priced where possible, cheapest first
stub.standing = 4
local stretchPlan = Planner.Build(197, 215, 260, withOpts())
local stretch
for _, st in ipairs(stretchPlan.steps) do
    if st.type == "craft" then stretch = st break end
end
local out = Planner.Hidden(stretchPlan, stretch, "net")
check(#out > 0, "nothing listed as left out for " .. stretch.from .. "-" .. stretch.to)
local sawUnpriced, lastPriced, sawBag = false, nil, false
for _, h in ipairs(out) do
    check(h.from >= stretch.from and h.to <= stretch.to and h.to > h.from, "left-out recipe outside the stretch")
    if h.perPoint then
        check(not sawUnpriced, "a priced left-out recipe is listed after an unpriced one")
        check(h.crafts > 0 and h.points == h.to - h.from and h.perPoint == h.perPoint, "left-out figures")
        if lastPriced then check(h.perPoint >= lastPriced - 1e-6, "left-out recipes not cheapest first") end
        lastPriced = h.perPoint
    else
        sawUnpriced = true
    end
    if h.r.spell == 1257465 then
        sawBag = true
        check(h.perPoint ~= nil and h.acq == 5375, "bag priced with its recipe cost: " .. tostring(h.acq))
    end
end
check(sawBag, "Runecloth Reagent Bag listed for the stretch it fits")
check(#Planner.Hidden(stretchPlan, stretch, "mats") == #out, "ranking changes the list length")
stub.standing = nil
print("  " .. #stretchPlan.hidden .. " left out for 215-260, " .. #out .. " of them fit skill " .. stretch.from .. "-" .. stretch.to)

print("== no Auctionator")
local saved = Auctionator
Auctionator = nil
local plan2 = Planner.Build(129, 1, 300, opts)
check(plan2 ~= nil, "plan without Auctionator")
summarize(plan2, "first aid, no AH", 0)
Auctionator = saved

print(failures == 0 and "ALL PLANNER CHECKS PASSED" or (failures .. " CHECK(S) FAILED"))
