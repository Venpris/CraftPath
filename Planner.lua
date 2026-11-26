-- Planner: picks, for every skill point, the craft with the lowest expected net
-- cost (materials bought minus what the crafted items sell for), and decides
-- which unknown recipes are worth their one-time price.
local _, ns = ...
local U, DB, P = ns.Util, ns.DB, ns.Prices

local Planner = {}
ns.Planner = Planner

local BIG = 5e8        -- cost of a skill point nothing can cover (50,000g)
local PENALTY = 1e7    -- pushes crafts below the preferred skill-up chance to last resort
local MIN_P = 0.02
local huge = math.huge

--- Chance that one craft at skill `s` gives a skill point.
function Planner.Chance(r, s)
    if s < r.learn or s >= r.grey then return 0 end
    if s < r.low then return 1 end
    local span = r.grey - r.low
    if span <= 0 then return 0 end
    return (r.grey - s) / span
end

--------------------------------------------------------------------------------
-- Pricing context (one per plan)
--------------------------------------------------------------------------------

local function newContext(skillLine, opts)
    local cap = tonumber(opts.ahCap) or 0
    return {
        skillLine = skillLine,
        prof = DB.Get(skillLine),
        opts = opts,
        side = DB.PlayerSide(),
        market = {},
        memo = {},
        sale = {},
        skipped = {},
        minChance = math.max(MIN_P, (tonumber(opts.minChance) or 20) / 100),
        cap = cap > 0 and cap or huge,
    }
end

local function market(ctx, itemID)
    local m = ctx.market[itemID]
    if m == nil then
        local price, src = P.Market(itemID)
        m = price and { price, src } or false
        ctx.market[itemID] = m
    end
    if m then return m[1], m[2] end
    return nil
end

--- Can this recipe be used to make an intermediate material without planning for it?
local function canCraftIntermediate(ctx, r, maxLearn)
    if r.learn > maxLearn then return false end
    -- cooldown crafts (Mooncloth, transmutes) cannot supply materials in bulk: buy those instead
    if DB.HasCooldown(r) then return false end
    local exclude = ctx.opts.exclude
    if exclude and exclude[r.spell] then return false end
    if DB.IsKnown(r.spell) or r.src:find("S", 1, true) then return true end
    if ctx.opts.srcTrainer and r.src:find("T", 1, true) and (not r.side or not ctx.side or r.side == ctx.side) then
        return true
    end
    return false
end

--- Cheapest way to get one unit of an item: buy it, or craft it from cheaper parts.
--- Returns price, source ("ah" | "vendor" | "premium" | "craft"), recipe used to craft it.
local function unitCost(ctx, itemID, maxLearn, depth, visiting)
    local key
    if depth == 0 then
        key = itemID * 1000 + maxLearn
        local m = ctx.memo[key]
        if m ~= nil then
            if m then return m[1], m[2], m[3] end
            return nil
        end
    end
    local price, src = market(ctx, itemID)
    local via
    local producers = depth < 3 and ctx.prof.byItem[itemID]
    if producers then
        visiting = visiting or {}
        if not visiting[itemID] then
            visiting[itemID] = true
            for _, r in ipairs(producers) do
                if canCraftIntermediate(ctx, r, maxLearn) then
                    local total, ok = 0, true
                    for _, reagent in ipairs(r.reagents) do
                        local p = unitCost(ctx, reagent[1], maxLearn, depth + 1, visiting)
                        if not p then
                            ok = false
                            break
                        end
                        total = total + p * reagent[2]
                    end
                    if ok then
                        local each = total / ((r.min + r.max) / 2)
                        if not price or each < price then
                            price, src, via = each, "craft", r
                        end
                    end
                end
            end
            visiting[itemID] = nil
        end
    end
    if key then ctx.memo[key] = price and { price, src, via } or false end
    return price, src, via
end

--- What one crafted item is worth: `high` for the first few sold on the AH, `low` after that.
local function saleValues(ctx, itemID)
    if not itemID then return 0, 0 end
    local m = ctx.sale[itemID]
    if m then return m[1], m[2] end
    local mode = ctx.opts.sellMode
    local high, low = 0, 0
    if mode ~= "none" then
        local vendor = P.VendorSell(itemID) or 0
        high, low = vendor, vendor
        if mode ~= "vendor" then
            local ah = P.AH(itemID)
            if ah and ah * P.AH_CUT > high then high = ah * P.AH_CUT end
        end
        if ctx.opts.useDisenchant then
            local de = P.Disenchant(itemID)
            if de then
                de = de * P.AH_CUT
                if de > low then low = de end
                if de > high then high = de end
            end
        end
    end
    ctx.sale[itemID] = { high, low }
    return high, low
end

--- One-time cost of getting a recipe. Returns cost, how, isEstimate; nil when out of reach.
local function acquisition(ctx, r)
    if DB.IsKnown(r.spell) then return 0, "known" end
    local src = r.src
    if src:find("S", 1, true) then return 0, "auto" end
    if r.side and ctx.side and r.side ~= ctx.side then return nil end
    local opts = ctx.opts
    local best, how, estimate
    local function offer(cost, kind, isEstimate)
        if cost and (not best or cost < best) then
            best, how, estimate = cost, kind, isEstimate
        end
    end
    if opts.srcTrainer and src:find("T", 1, true) then
        offer(r.trainCost or 0, "trainer")
    end
    if src:find("V", 1, true) and r.teach then
        local hasVendor = (not r.vendorsRaw or r.vendorsRaw == "") or #DB.Vendors(r) > 0
        if hasVendor and DB.ReputationMet(r) then
            if r.favor then
                -- needs Merchant's Favor on top of the gold price
                if opts.srcFavor then
                    local price, isEstimate = P.RecipeVendorPrice(r.teach, r.learn)
                    offer(price, "favor", isEstimate)
                end
            elseif opts.srcVendor then
                local price, isEstimate = P.RecipeVendorPrice(r.teach, r.learn)
                offer(price, "vendor", isEstimate)
            end
        end
    end
    if opts.srcAH and r.teach and not r.bound then
        offer(P.AH(r.teach), "ah")
    end
    if opts.srcQuest and src:find("Q", 1, true) then
        offer(0, "quest")
    end
    return best, how, estimate
end

--- Why `acquisition` found no way to get a recipe, in words the player can act on.
local function whyUnavailable(ctx, r)
    local opts, src = ctx.opts, r.src
    if r.side and ctx.side and r.side ~= ctx.side then return "other faction only" end
    local reasons = {}
    if src:find("T", 1, true) and not opts.srcTrainer then
        reasons[#reasons + 1] = "trainer recipes are switched off"
    end
    if src:find("V", 1, true) then
        local hasVendor = (not r.vendorsRaw or r.vendorsRaw == "") or #DB.Vendors(r) > 0
        if not r.teach then
            reasons[#reasons + 1] = "vendor recipe with no known recipe item"
        elseif not hasVendor then
            reasons[#reasons + 1] = "sold only to the other faction"
        else
            if r.favor and not opts.srcFavor then
                reasons[#reasons + 1] = "Merchant's Favor recipes are switched off"
            elseif not r.favor and not opts.srcVendor then
                reasons[#reasons + 1] = "vendor recipes are switched off"
            end
            if not DB.ReputationMet(r) then
                reasons[#reasons + 1] = "needs " .. (DB.ReputationText(r) or "reputation")
            end
        end
    end
    if r.teach and not r.bound then
        if not opts.srcAH then
            reasons[#reasons + 1] = "auction house recipes are switched off"
        elseif not P.AH(r.teach) then
            reasons[#reasons + 1] = "recipe not seen on the auction house"
        end
    end
    if src:find("Q", 1, true) and not opts.srcQuest then
        reasons[#reasons + 1] = "quest recipes are switched off"
    end
    if #reasons == 0 then
        if src:find("D", 1, true) then
            reasons[1] = r.bound and "drop only, binds when picked up" or "drop only"
        else
            reasons[1] = "no known way to get the recipe"
        end
    end
    return table.concat(reasons, "; ")
end

--- What the recipe would cost to get if nothing were switched off (nil when unknown).
local function potentialAcquisition(r)
    if DB.IsKnown(r.spell) or r.src:find("S", 1, true) then return 0 end
    local best
    local function offer(cost)
        if cost and (not best or cost < best) then best = cost end
    end
    if r.src:find("T", 1, true) then offer(r.trainCost or 0) end
    if r.src:find("V", 1, true) and r.teach then offer((P.RecipeVendorPrice(r.teach, r.learn))) end
    if r.teach and not r.bound then offer(P.AH(r.teach)) end
    return best
end

--- Builds a priced candidate for a recipe, or nil plus the reagent that has no price.
local function prepare(ctx, r)
    local c = { r = r, prices = {}, srcs = {}, vias = {} }
    local mat = 0
    for i, reagent in ipairs(r.reagents) do
        local price, src, via = unitCost(ctx, reagent[1], r.learn, 0)
        if not price then return nil, reagent[1] end
        c.prices[i], c.srcs[i], c.vias[i] = price, src, via
        mat = mat + price * reagent[2]
    end
    c.mat = mat
    c.yield = r.item and (r.min + r.max) / 2 or 0
    c.high, c.low = saleValues(ctx, r.item)
    return c
end

local function perPoint(ctx, c, s)
    local p = Planner.Chance(c.r, s)
    if p < MIN_P then return nil end
    local cost = (c.mat - c.yield * c.high) / (p * c.r.nsk)
    if p < ctx.minChance then cost = cost + PENALTY end
    return cost
end

--------------------------------------------------------------------------------
-- Simulation
--------------------------------------------------------------------------------

--- Net cost of `crafts` crafts given what earlier crafts left in the bags. Materials made
--- earlier are used first (giving up the sale they were counted for); output is valued at
--- the AH price until the per-item cap is reached, then at the fallback value.
local function marginal(c, crafts, inv, cap)
    local r = c.r
    local reagents, prices = r.reagents, c.prices
    local cost = 0
    for i = 1, #reagents do
        local reagent = reagents[i]
        local need = reagent[2] * crafts
        local iv = inv[reagent[1]]
        if iv and iv.qty > 0 then
            local take = iv.qty < need and iv.qty or need
            local lowUnits = iv.qty - iv.ahQty
            local fromLow = lowUnits < take and lowUnits or take
            cost = cost + fromLow * iv.low + (take - fromLow) * iv.high
            need = need - take
        end
        cost = cost + need * prices[i]
    end
    if c.yield > 0 then
        local out = c.yield * crafts
        if c.high > c.low then
            local iv = inv[r.item]
            local room = cap - (iv and iv.ahQty or 0)
            if room < 0 then room = 0 end
            local atHigh = out < room and out or room
            cost = cost - atHigh * c.high - (out - atHigh) * c.low
        else
            cost = cost - out * c.low
        end
    end
    return cost
end

local function apply(c, crafts, inv, cap, buys, skill)
    local r = c.r
    local reagents = r.reagents
    for i = 1, #reagents do
        local reagent = reagents[i]
        local need = reagent[2] * crafts
        local iv = inv[reagent[1]]
        if iv and iv.qty > 0 then
            local take = iv.qty < need and iv.qty or need
            local lowUnits = iv.qty - iv.ahQty
            local fromLow = lowUnits < take and lowUnits or take
            iv.qty = iv.qty - take
            iv.ahQty = iv.ahQty - (take - fromLow)
            if iv.ahQty < 0 then iv.ahQty = 0 end
            if iv.qty < 1e-9 then iv.qty, iv.ahQty = 0, 0 end
            need = need - take
        end
        if buys and need > 1e-9 then
            local b = buys[reagent[1]]
            if not b then
                b = { qty = 0, learn = 0, first = skill }
                buys[reagent[1]] = b
            end
            b.qty = b.qty + need
            if r.learn > b.learn then b.learn = r.learn end
        end
    end
    if c.yield > 0 then
        local iv = inv[r.item]
        if not iv then
            iv = { qty = 0, ahQty = 0, high = c.high, low = c.low }
            inv[r.item] = iv
        end
        local out = c.yield * crafts
        iv.qty = iv.qty + out
        if c.high > c.low then
            local room = cap - iv.ahQty
            if room > 0 then iv.ahQty = iv.ahQty + (out < room and out or room) end
        end
    end
end

local function copyInventory(inv)
    local copy = {}
    for itemID, iv in pairs(inv) do
        if iv.qty > 0 then
            copy[itemID] = { qty = iv.qty, ahQty = iv.ahQty, high = iv.high, low = iv.low }
        end
    end
    return copy
end

--- Walks from `from` to `to` one skill point at a time using only `list`.
--- Returns net cost, uncovered points, used set; with record=true also segments, inventory, buys.
--- ctx.pinAt[skill] names the recipe the player chose for that point; it wins when usable.
local function simulate(ctx, list, from, to, record)
    local bySkill = {}
    for i = 1, #list do
        local c = list[i]
        for s = c.lo, c.hi do
            local bucket = bySkill[s]
            if not bucket then
                bucket = {}
                bySkill[s] = bucket
            end
            bucket[#bucket + 1] = c
        end
    end

    local inv, used = {}, {}
    local segments = record and {} or nil
    local buys = record and {} or nil
    local total, gaps = 0, 0
    local cap, minChance = ctx.cap, ctx.minChance
    local pinAt = ctx.pinAt
    local s = from
    local lastC
    while s < to do
        local bucket = bySkill[s]
        local bestC, bestScore, bestCost, bestCrafts, bestP
        local pinned = pinAt and pinAt[s]
        if pinned then
            local p = Planner.Chance(pinned.r, s)
            if p >= MIN_P then
                bestC, bestCrafts, bestP = pinned, 1 / p, p
                bestCost = marginal(pinned, bestCrafts, inv, cap)
            else
                pinned = nil
            end
        end
        if not bestC and bucket then
            for i = 1, #bucket do
                local c = bucket[i]
                local p = Planner.Chance(c.r, s)
                if p >= MIN_P then
                    local crafts = 1 / p
                    local cost = marginal(c, crafts, inv, cap)
                    local score = cost / c.r.nsk
                    if p < minChance then score = score + PENALTY end
                    -- stay on the current recipe unless another is better by more than ~2%
                    if c == lastC then score = score - (math.abs(score) * 0.02 + 1) end
                    if not bestScore or score < bestScore then
                        bestC, bestScore, bestCost, bestCrafts, bestP = c, score, cost, crafts, p
                    end
                end
            end
        end
        if not bestC then
            local nextS = to
            for t = s + 1, to - 1 do
                if bySkill[t] then
                    nextS = t
                    break
                end
            end
            gaps = gaps + (nextS - s)
            if record then segments[#segments + 1] = { gap = true, from = s, to = nextS } end
            s = nextS
        else
            local isPinned = pinned ~= nil
            local last = record and segments[#segments]
            local continues = last and last.c == bestC and (last.pinned or false) == isPinned
            -- what is in the bags when a new stretch starts, so its alternatives can be costed later
            local snapshot = (record and not continues) and copyInventory(inv) or nil
            apply(bestC, bestCrafts, inv, cap, buys, s)
            total = total + bestCost
            used[bestC] = true
            lastC = bestC
            local step = bestC.r.nsk
            if record then
                if continues then
                    last.to = s + step
                    last.crafts = last.crafts + bestCrafts
                    last.cost = last.cost + bestCost
                    last.pLast = bestP
                else
                    segments[#segments + 1] = {
                        c = bestC, from = s, to = s + step, crafts = bestCrafts, cost = bestCost,
                        pFirst = bestP, pLast = bestP, inv = snapshot, pinned = isPinned or nil,
                    }
                end
            end
            s = s + step
        end
    end
    return total, gaps, used, segments, inv, buys
end

local function fullCost(ctx, list, from, to)
    local total, gaps, used = simulate(ctx, list, from, to, false)
    for c in pairs(used) do total = total + c.acq end
    return total + gaps * BIG, used
end

--- Prices a single recipe the way the planner would: { mat =, prices = {}, srcs = {}, high =, low = }.
--- Returns nil plus the item ID when a material has no price.
function Planner.PriceRecipe(skillLine, spell, opts)
    local prof = DB.Get(skillLine)
    local r = prof and prof.bySpell[spell]
    if not r then return nil end
    return prepare(newContext(skillLine, opts), r)
end

--------------------------------------------------------------------------------
-- Public entry point
--------------------------------------------------------------------------------

--- Builds the cheapest route. Returns a plan table, or nil and a message.
function Planner.Build(skillLine, from, to, opts)
    local prof = DB.Get(skillLine)
    if not prof then return nil, "No recipe data for this profession." end
    from = math.max(1, math.floor(tonumber(from) or 1))
    to = math.min(375, math.floor(tonumber(to) or 300))
    local plan = {
        skillLine = skillLine, from = from, to = to,
        steps = {}, shopping = {}, sell = {}, skipped = {},
        hidden = {}, -- recipes in range that are left out: { r =, reason =, excluded =, cooldown = }
        totals = { mats = 0, sales = 0, recipes = 0, ranks = 0, net = 0 },
        stale = 0, estimates = 0, gapPoints = 0, cooldownSkipped = 0,
    }
    if to <= from then
        plan.empty = true
        return plan
    end

    local ctx = newContext(skillLine, opts)
    local exclude = opts.exclude or {}

    -- 1. price every recipe that could give a point in range
    local cands = {}
    for _, r in ipairs(prof.list) do
        if r.grey > from and r.learn < to and r.grey > r.learn and #r.reagents > 0 then
            local acq, how, estimate, reason
            local isCooldown = false
            if exclude[r.spell] then
                reason = "excluded by you"
            elseif DB.HasCooldown(r) then
                -- one craft every few days is no way to level
                plan.cooldownSkipped = plan.cooldownSkipped + 1
                reason, isCooldown = "has a cooldown", true
            else
                acq, how, estimate = acquisition(ctx, r)
                if not acq then reason = whyUnavailable(ctx, r) end
            end
            if acq then
                local c, missing = prepare(ctx, r)
                if c then
                    c.acq, c.how, c.estimate = acq, how, estimate
                    c.lo = math.max(from, r.learn)
                    c.hi = math.min(to, r.grey) - 1
                    local pp = {}
                    for s = c.lo, c.hi do pp[s] = perPoint(ctx, c, s) end
                    c.pp = pp
                    cands[#cands + 1] = c
                else
                    plan.skipped[#plan.skipped + 1] = { r = r, missing = missing }
                    reason = "no price for " .. U.ItemName(missing)
                end
            end
            if reason then
                plan.hidden[#plan.hidden + 1] = {
                    r = r, reason = reason, excluded = exclude[r.spell] and true or nil,
                    cooldown = isCooldown or nil,
                }
            end
        end
    end

    -- skill ranges where the player picked the recipe themselves
    local pinAt
    local pins = opts.pins and opts.pins[skillLine]
    if pins then
        local bySpell = {}
        for _, c in ipairs(cands) do bySpell[c.r.spell] = c end
        for _, pin in ipairs(pins) do
            local c = bySpell[pin.spell]
            if c then
                for s = math.max(pin.from, c.lo), math.min(pin.to - 1, c.hi) do
                    pinAt = pinAt or {}
                    pinAt[s] = c
                    c.pinned = true
                end
            end
        end
    end
    ctx.pinAt = pinAt

    -- 2. start from what is already known, then add the recipes that pay for themselves
    local best, enabled, pool = {}, {}, {}
    for s = from, to - 1 do best[s] = BIG end
    local function enable(c)
        enabled[#enabled + 1] = c
        for s = c.lo, c.hi do
            local v = c.pp[s]
            if v and v < best[s] then best[s] = v end
        end
    end
    for _, c in ipairs(cands) do
        if c.acq <= 0 or c.pinned then enable(c) else pool[#pool + 1] = c end
    end
    if pinAt then
        -- nothing else can improve a point the player has decided
        for s in pairs(pinAt) do best[s] = -huge end
    end
    for _ = 1, 80 do
        local bestGain, bestIndex = 0, nil
        for i = 1, #pool do
            local c = pool[i]
            local gain, pp = -c.acq, c.pp
            for s = c.lo, c.hi do
                local v = pp[s]
                if v then
                    local b = best[s]
                    if v < b then gain = gain + b - v end
                end
            end
            if gain > bestGain then bestGain, bestIndex = gain, i end
        end
        if not bestIndex then break end
        enable(table.remove(pool, bestIndex))
    end

    -- 3. drop bought recipes that the full simulation shows are not worth it
    local current, used = fullCost(ctx, enabled, from, to)
    local bought = {}
    for c in pairs(used) do
        if c.acq > 0 and not c.pinned then bought[#bought + 1] = c end
    end
    table.sort(bought, function(a, b)
        if a.acq ~= b.acq then return a.acq > b.acq end
        return a.r.spell < b.r.spell
    end)
    for i = 1, math.min(#bought, 20) do
        local drop = bought[i]
        local trial = {}
        for _, c in ipairs(enabled) do
            if c ~= drop then trial[#trial + 1] = c end
        end
        local cost = fullCost(ctx, trial, from, to)
        if cost < current - 0.5 then
            enabled, current = trial, cost
        end
    end

    -- 4. final pass, recorded
    local net, gaps, usedFinal, segments, inv, buys = simulate(ctx, enabled, from, to, true)
    plan.gapPoints = gaps
    plan.craftNet = net

    -- shopping list: expand crafted intermediates down to what must be bought
    local shop, inter = {}, {}
    local function expand(itemID, qty, maxLearn, depth, first)
        local price, src, via = unitCost(ctx, itemID, maxLearn, 0)
        if src == "craft" and via and depth < 4 then
            local crafts = qty / ((via.min + via.max) / 2)
            local entry = inter[via.spell]
            if not entry then
                entry = { r = via, crafts = 0, first = first }
                inter[via.spell] = entry
            end
            entry.crafts = entry.crafts + crafts
            if first < entry.first then entry.first = first end
            for _, reagent in ipairs(via.reagents) do
                expand(reagent[1], reagent[2] * crafts, maxLearn, depth + 1, first)
            end
        else
            local entry = shop[itemID]
            if not entry then
                entry = { id = itemID, qty = 0, cost = 0, src = src or "ah" }
                shop[itemID] = entry
            end
            entry.qty = entry.qty + qty
            entry.cost = entry.cost + qty * (price or 0)
        end
    end
    for itemID, b in pairs(buys) do
        expand(itemID, b.qty, b.learn, 0, b.first or from)
    end
    local totals = plan.totals
    for _, entry in pairs(shop) do
        entry.unit = entry.qty > 0 and entry.cost / entry.qty or 0
        entry.have = U.ItemCount(entry.id)
        if entry.src == "ah" then
            local age = P.Age(entry.id)
            entry.age = age
            if not age or age > 7 then plan.stale = plan.stale + 1 end
        end
        totals.mats = totals.mats + entry.cost
        plan.shopping[#plan.shopping + 1] = entry
    end
    table.sort(plan.shopping, function(a, b)
        if a.cost ~= b.cost then return a.cost > b.cost end
        return a.id < b.id
    end)

    -- what is left over to sell at the end
    for itemID, iv in pairs(inv) do
        if iv.qty > 0.01 then
            local ahQty = math.min(iv.ahQty, iv.qty)
            local value = ahQty * iv.high + (iv.qty - ahQty) * iv.low
            totals.sales = totals.sales + value
            plan.sell[#plan.sell + 1] = {
                id = itemID, qty = iv.qty, ahQty = ahQty, high = iv.high, low = iv.low, value = value,
            }
        end
    end
    table.sort(plan.sell, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.id < b.id
    end)

    -- steps, in the order you would do them
    local steps = plan.steps
    local _, playerCap = DB.GetSkill(skillLine)
    plan.hasProfession = playerCap ~= nil
    local ranks = ns.Data.ranks[skillLine] or {}
    local rankDone = {}
    local function addRankSteps(reaching)
        for index, rank in ipairs(ranks) do
            local priorCap = rank[5] - 75
            if not rankDone[index] and reaching > priorCap and to > priorCap and (playerCap or 75) <= priorCap then
                rankDone[index] = true
                steps[#steps + 1] = {
                    type = "rank", name = rank[2], cost = rank[3], level = rank[4],
                    req = rank[1], priorCap = priorCap,
                }
                totals.ranks = totals.ranks + rank[3]
            end
        end
    end

    for _, entry in pairs(inter) do
        local r = entry.r
        if not DB.IsKnown(r.spell) and not r.src:find("S", 1, true) then
            local acq, how, estimate = acquisition(ctx, r)
            entry.acq, entry.how, entry.estimate = acq or 0, how or "trainer", estimate
        end
    end
    local interList = {}
    for _, entry in pairs(inter) do interList[#interList + 1] = entry end
    table.sort(interList, function(a, b)
        if a.first ~= b.first then return a.first < b.first end
        return a.r.spell < b.r.spell
    end)
    local nextInter = 1
    -- materials you make yourself are listed just before the craft that first needs them
    local function addIntermediates(beforeSkill)
        while interList[nextInter] and interList[nextInter].first < beforeSkill do
            local entry = interList[nextInter]
            nextInter = nextInter + 1
            if entry.how then
                steps[#steps + 1] = { type = "learn", r = entry.r, cost = entry.acq, how = entry.how, estimate = entry.estimate }
                totals.recipes = totals.recipes + entry.acq
            end
            steps[#steps + 1] = { type = "inter", r = entry.r, crafts = entry.crafts }
        end
    end

    local learned = {}
    for _, seg in ipairs(segments) do
        addRankSteps(seg.to)
        addIntermediates(seg.to)
        if seg.gap then
            steps[#steps + 1] = { type = "gap", from = seg.from, to = seg.to }
        else
            local c = seg.c
            if c.acq > 0 or (c.how ~= "known" and c.how ~= "auto") then
                if not learned[c] then
                    learned[c] = true
                    steps[#steps + 1] = { type = "learn", r = c.r, cost = c.acq, how = c.how, estimate = c.estimate }
                    totals.recipes = totals.recipes + c.acq
                    if c.estimate then plan.estimates = plan.estimates + 1 end
                end
            end
            steps[#steps + 1] = {
                type = "craft", r = c.r, c = c, from = seg.from, to = seg.to,
                crafts = seg.crafts, cost = seg.cost, pFirst = seg.pFirst, pLast = seg.pLast,
                inv = seg.inv, pinned = seg.pinned,
                mats = seg.crafts * c.mat, -- what the materials cost if nothing made here sells
            }
        end
    end

    addIntermediates(huge)

    totals.net = totals.mats - totals.sales + totals.recipes + totals.ranks
    plan.usedCount = 0
    for _ in pairs(usedFinal) do plan.usedCount = plan.usedCount + 1 end
    plan.candidates = #cands
    -- kept so the alternatives for any stretch can be costed without rebuilding the plan
    plan.cands, plan.ctx, plan.usedSet = cands, ctx, usedFinal
    return plan
end

--------------------------------------------------------------------------------
-- Alternatives for one stretch of the route
--------------------------------------------------------------------------------

--- Every recipe that could cover (part of) a craft step's skill range, cheapest first.
--- Each is costed exactly like the route's own choice: starting from what is in the bags at
--- that point, crafting only that recipe across the range. Entry fields:
---   r, c            the recipe and its priced candidate
---   from, to        the part of the range it can cover; full = covers all of it
---   crafts, cost    expected crafts and net cost of crafting over that part
---   acq, how        one-time cost of a recipe the route does not already use (0 if none)
---   perPoint        (cost + acq) per skill point, the default ranking value
---   mats            plain material cost of those crafts, as if nothing made sells
---   matsPerPoint    (mats + acq) per skill point, the ranking value when rankBy == "mats"
---   lowChance       dips below the preferred skill-up chance somewhere in the range
---   current         the route's own choice
function Planner.Alternatives(plan, step, rankBy)
    local list = {}
    if not plan or not plan.cands or not step or step.type ~= "craft" then return list end
    local ctx, from, to = plan.ctx, step.from, step.to
    local cap, minChance = ctx.cap, ctx.minChance
    for _, c in ipairs(plan.cands) do
        local r = c.r
        if r.learn < to and r.grey > from then
            local inv = copyInventory(step.inv or {})
            local cost, crafts, points, lowChance = 0, 0, 0, false
            local first, last, pFirst, pLast
            for s = from, to - 1 do
                local p = Planner.Chance(r, s)
                if p >= MIN_P then
                    local n = 1 / p
                    cost = cost + marginal(c, n, inv, cap)
                    apply(c, n, inv, cap)
                    crafts, points = crafts + n, points + 1
                    first, last = first or s, s
                    pFirst, pLast = pFirst or p, p
                    if p < minChance then lowChance = true end
                end
            end
            if points > 0 then
                local needsRecipe = c.acq > 0 and not plan.usedSet[c]
                local acq = needsRecipe and c.acq or 0
                list[#list + 1] = {
                    r = r, c = c, from = first, to = last + 1, full = points == to - from,
                    points = points, crafts = crafts, cost = cost, pFirst = pFirst, pLast = pLast,
                    acq = acq, how = c.how, estimate = c.estimate, lowChance = lowChance,
                    perPoint = (cost + acq) / points, current = c == step.c,
                    mats = crafts * c.mat, matsPerPoint = (crafts * c.mat + acq) / points,
                }
            end
        end
    end
    local key = rankBy == "mats" and "matsPerPoint" or "perPoint"
    table.sort(list, function(a, b)
        if a.full ~= b.full then return a.full end
        if a.lowChance ~= b.lowChance then return not a.lowChance end
        if a[key] ~= b[key] then return a[key] < b[key] end
        return a.r.spell < b.r.spell
    end)
    return list
end

--- Recipes that could give points in a craft step's range but are left out, each with the
--- reason. Where the materials can be priced the entry also says what it would cost
--- (crafts, cost, mats, acq when the recipe's price is known, perPoint, matsPerPoint), so
--- the player can judge whether lifting the restriction is worth it.
function Planner.Hidden(plan, step, rankBy)
    local list = {}
    if not plan or not plan.hidden or not step or step.type ~= "craft" then return list end
    local ctx, from, to = plan.ctx, step.from, step.to
    for _, h in ipairs(plan.hidden) do
        local r = h.r
        if r.learn < to and r.grey > from then
            local first, last
            for s = from, to - 1 do
                if Planner.Chance(r, s) >= MIN_P then
                    first, last = first or s, s
                end
            end
            if first then
                local entry = {
                    r = r, reason = h.reason, excluded = h.excluded, from = first, to = last + 1,
                    full = first == from and last == to - 1,
                }
                local c = not h.cooldown and prepare(ctx, r) or nil
                if c then
                    local inv = copyInventory(step.inv or {})
                    local cost, crafts, points = 0, 0, 0
                    for s = first, last do
                        local n = 1 / Planner.Chance(r, s)
                        cost = cost + marginal(c, n, inv, ctx.cap)
                        apply(c, n, inv, ctx.cap)
                        crafts, points = crafts + n, points + 1
                    end
                    local acq = potentialAcquisition(r)
                    entry.c, entry.crafts, entry.points = c, crafts, points
                    entry.cost, entry.mats, entry.acq = cost, crafts * c.mat, acq
                    entry.perPoint = (cost + (acq or 0)) / points
                    entry.matsPerPoint = (crafts * c.mat + (acq or 0)) / points
                end
                list[#list + 1] = entry
            end
        end
    end
    local key = rankBy == "mats" and "matsPerPoint" or "perPoint"
    table.sort(list, function(a, b)
        local av, bv = a[key], b[key]
        if (av ~= nil) ~= (bv ~= nil) then return av ~= nil end
        if av and av ~= bv then return av < bv end
        if a.r.learn ~= b.r.learn then return a.r.learn < b.r.learn end
        return a.r.spell < b.r.spell
    end)
    return list
end

--- Makes `spell` the player's choice for skill points [from, to) of a profession,
--- replacing whatever was pinned there before.
function Planner.SetPin(opts, skillLine, from, to, spell)
    Planner.ClearPins(opts, skillLine, from, to)
    local pins = opts.pins[skillLine]
    pins[#pins + 1] = { from = from, to = to, spell = spell }
end

--- Removes the player's choices that overlap [from, to); with no range, all of a profession's.
function Planner.ClearPins(opts, skillLine, from, to)
    opts.pins = opts.pins or {}
    local kept = {}
    if from and to then
        for _, pin in ipairs(opts.pins[skillLine] or {}) do
            if pin.to <= from or pin.from >= to then
                kept[#kept + 1] = pin
            else
                -- keep the parts of an older choice that stick out on either side
                if pin.from < from then kept[#kept + 1] = { from = pin.from, to = from, spell = pin.spell } end
                if pin.to > to then kept[#kept + 1] = { from = to, to = pin.to, spell = pin.spell } end
            end
        end
    end
    opts.pins[skillLine] = kept
end

function Planner.PinCount(opts, skillLine)
    local pins = opts.pins and opts.pins[skillLine]
    return pins and #pins or 0
end
