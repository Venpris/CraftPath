-- Loads the whole addon the way the client would and drives the window and event handlers.
local stub = dofile(TOOLS_DIR .. "/wowstub.lua")
function IsLoggedIn() return false end

local ns = stub.loadAddon(ADDON_DIR, "CraftPath")
local DB, P, UI, U = ns.DB, ns.Prices, ns.UI, ns.Util

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        print("  FAIL: " .. msg)
    end
end
local function strip(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

print("== startup")
check(stub.registered.ADDON_LOADED ~= nil, "ADDON_LOADED registered")
stub.fire("ADDON_LOADED", "SomethingElse")
check(CraftPathDB == nil, "ignores other addons")
stub.fire("ADDON_LOADED", "CraftPath")
check(type(CraftPathDB) == "table" and CraftPathDB.opts.sellMode == "best", "saved variables initialised")
stub.fire("PLAYER_LOGIN")
check(ns.char ~= nil and CraftPathDB.chars["Tester-TestRealm"] == ns.char, "character record")
check(type(SlashCmdList.CRAFTPATH) == "function" and SLASH_CRAFTPATH1 == "/craftpath", "slash command")
check(type(CraftPath_OnAddonCompartmentClick) == "function", "compartment function")

-- prices
local sell = {}
for id, price in ns.Data.sellPrices:gmatch("(%d+):(%d+)") do sell[tonumber(id)] = tonumber(price) end
for id, price in pairs(sell) do
    if id % 10 ~= 3 then stub.ah[id] = math.max(5, math.floor(price * (2 + (id % 7)) * 0.9)) end
end
stub.skills[197] = { 40, 75 }
stub.skills[171] = { 120, 150 }

print("== window")
SlashCmdList.CRAFTPATH("")
stub.runTimers()
check(UI.IsShown(), "window opens")
check(UI.state.skillLine == 171 or UI.state.skillLine == 197, "picked one of the character's professions: " .. tostring(UI.state.skillLine))
local function visibleRows()
    local n = 0
    for _, f in ipairs(stub.frames) do
        if f.__kind == "Button" and f.data and f.__shown then n = n + 1 end
    end
    return n
end
check(UI.state.plan ~= nil and #UI.state.plan.steps > 0, "plan built on open")
check(visibleRows() > 0, "rows rendered")

SlashCmdList.CRAFTPATH("tailoring")
stub.runTimers()
check(UI.state.skillLine == 197, "slash profession switch")
check(UI.state.from == 40, "from follows current skill: " .. tostring(UI.state.from))
print("  summary: " .. strip(CraftPathFrame and "" or "") .. tostring(#UI.state.display) .. " route rows")

-- exercise every row's tooltip and click handlers on each tab
local function exercise(tab)
    UI.state.tab = tab
    UI.state.offset = 0
    UI.Render()
    local rows = #UI.state.display
    local seen = 0
    for offset = 0, math.max(0, rows - 1), 5 do
        UI.state.offset = offset
        UI.Render()
        for _, f in ipairs(stub.frames) do
            if f.__kind == "Button" and f.data and f.__shown then
                seen = seen + 1
                f.__scripts.OnEnter(f)
                f.__scripts.OnLeave(f)
                f.__scripts.OnClick(f, "LeftButton")
            end
        end
    end
    print(string.format("  tab %-5s rows %d, handlers exercised %d", tab, rows, seen))
    check(rows > 0 and seen > 0, tab .. " tab shows rows")
end
exercise("route")
exercise("mats")
exercise("sell")

-- sample of what the user would read
UI.state.tab = "route"
UI.state.offset = 0
UI.Render()
for i = 1, math.min(8, #UI.state.display) do
    local c = UI.state.display[i].cols
    print("    " .. strip(table.concat({ c[1] or "", c[2] or "", c[3] or "", c[4] or "", c[5] or "" }, " | ")))
end

-- the clicks above may have picked recipes; start the next checks from a clean route
local function resetChoices()
    CraftPathDB.opts.pins = {}
    for k in pairs(CraftPathDB.opts.exclude) do CraftPathDB.opts.exclude[k] = nil end
    UI.state.tab = "route"
    -- a rebuild keeps whatever view is open, so go back to the top of the route explicitly
    UI.state.optionsFor, UI.state.offset, UI.state.routeOffset = nil, 0, 0
    UI.Recalculate()
end
local function visible(kind)
    local found = {}
    for _, f in ipairs(stub.frames) do
        if f.__kind == "Button" and f.data and f.__shown and (not kind or f.data.kind == kind) then found[#found + 1] = f end
    end
    return found
end
resetChoices()

print("== options for a skill range")
local craftRows = visible("craft")
check(#craftRows > 0, "no craft rows to click")
local clicked = craftRows[1]
local clickedStep = clicked.data.step
clicked.__scripts.OnClick(clicked, "LeftButton")
check(UI.state.optionsFor == clickedStep, "clicking a range opens its options")
check(#visible("back") == 1, "options view has a way back")
local optionRows = visible("option")
check(#optionRows > 0, "options view lists recipes")
local currentSeen = 0
for _, f in ipairs(optionRows) do
    if f.data.alt.current then currentSeen = currentSeen + 1 end
    f.__scripts.OnEnter(f)
    f.__scripts.OnLeave(f)
end
print("  options shown for skill " .. clickedStep.from .. "-" .. clickedStep.to .. ": " .. #UI.state.display - 1)
for i = 1, math.min(4, #UI.state.display) do
    local c = UI.state.display[i].cols
    print("    " .. strip(table.concat({ c[1] or "", c[2] or "", c[3] or "", c[4] or "", c[5] or "" }, " | ")))
end
-- the ranking can be switched to plain material cost and back
local function fullOptionOrder()
    local order = {}
    for _, row in ipairs(UI.state.display) do
        if row.kind == "option" and row.alt.full and not row.alt.lowChance then order[#order + 1] = row.alt end
    end
    return order
end
check(CraftPathDB.opts.optionRank == "net", "options start ranked by net cost")
local rankRow = visible("rank")[1]
check(rankRow ~= nil, "options view has a ranking switch")
if rankRow then
    rankRow.__scripts.OnClick(rankRow, "LeftButton")
    check(CraftPathDB.opts.optionRank == "mats", "ranking switched to materials")
    check(UI.state.optionsFor == clickedStep, "switching the ranking stays on the options")
    local order = fullOptionOrder()
    for i = 2, #order do
        check(order[i].matsPerPoint >= order[i - 1].matsPerPoint - 1e-6, "options not ranked by materials")
    end
    for i = 1, math.min(4, #UI.state.display) do
        local c = UI.state.display[i].cols
        print("    " .. strip(table.concat({ c[1] or "", c[2] or "", c[3] or "", c[4] or "", c[5] or "", c[6] or "" }, " | ")))
    end
    rankRow = visible("rank")[1]
    rankRow.__scripts.OnClick(rankRow, "LeftButton")
    check(CraftPathDB.opts.optionRank == "net", "ranking switched back to net cost")
    order = fullOptionOrder()
    for i = 2, #order do
        check(order[i].perPoint >= order[i - 1].perPoint - 1e-6, "options not ranked by net cost")
    end
end

-- back returns to the route without changing anything
local back = visible("back")[1]
back.__scripts.OnClick(back, "LeftButton")
check(UI.state.optionsFor == nil and #visible("craft") > 0, "back returns to the route")
check(next(CraftPathDB.opts.pins) == nil or #(CraftPathDB.opts.pins[197] or {}) == 0, "looking at options changed nothing")

-- pick a different recipe for the range
clicked = visible("craft")[1]
clicked.__scripts.OnClick(clicked, "LeftButton")
local choice
for _, f in ipairs(visible("option")) do
    if not f.data.alt.current and f.data.alt.full then choice = f break end
end
check(choice ~= nil, "a second option exists for the first range")
if choice then
    local alt = choice.data.alt
    choice.__scripts.OnClick(choice, "LeftButton")
    check(UI.state.optionsFor == nil, "picking returns to the route")
    local pins = CraftPathDB.opts.pins[197]
    check(pins and #pins == 1 and pins[1].spell == alt.r.spell and pins[1].from == alt.from and pins[1].to == alt.to, "pick stored")
    local pinnedRow
    for _, f in ipairs(visible("craft")) do
        if f.data.step.pinned and f.data.step.r.spell == alt.r.spell then pinnedRow = f end
    end
    check(pinnedRow ~= nil, "route shows the picked recipe")
    if pinnedRow then
        check(pinnedRow.data.cols[2]:find("your pick", 1, true) ~= nil, "picked stretch is labelled")
        -- its options view offers to hand the choice back
        pinnedRow.__scripts.OnClick(pinnedRow, "LeftButton")
        local unpin = visible("unpin")[1]
        check(unpin ~= nil, "picked stretch offers to undo the pick")
        if unpin then
            unpin.__scripts.OnClick(unpin, "LeftButton")
            check(#(CraftPathDB.opts.pins[197] or {}) == 0, "undoing the pick removes it")
        end
    end
end
-- the reset button clears picks and exclusions together
CraftPathDB.opts.pins[197] = { { from = 50, to = 60, spell = 2393 } }
CraftPathDB.opts.exclude[12345] = true
local resetButton
for _, f in ipairs(stub.frames) do
    if f.__kind == "Button" and f.__text == "Reset my choices" then resetButton = f end
end
check(resetButton ~= nil, "reset button exists")
if resetButton then
    resetButton.__scripts.OnClick(resetButton)
    check(next(CraftPathDB.opts.exclude) == nil and next(CraftPathDB.opts.pins) == nil, "reset clears picks and exclusions")
end
resetChoices()

print("== exclude via right-click")
local before = UI.state.plan.totals.net
local target
for _, f in ipairs(stub.frames) do
    if f.__kind == "Button" and f.data and f.__shown and f.data.kind == "craft" then target = f break end
end
check(target ~= nil, "found a craft row")
local excludedSpell = target.data.step.r.spell
target.__scripts.OnClick(target, "RightButton")
check(CraftPathDB.opts.exclude[excludedSpell] == true, "recipe excluded")
for _, st in ipairs(UI.state.plan.steps) do
    check(not (st.r and st.type == "craft" and st.r.spell == excludedSpell), "excluded recipe still used")
end
print("  net before " .. strip(U.Money(before)) .. " after " .. strip(U.Money(UI.state.plan.totals.net)))

print("== left-out recipes in the options view")
-- the recipe just excluded is listed under the options, with its reason, and can be brought back
local firstCraft = visible("craft")[1]
firstCraft.__scripts.OnClick(firstCraft, "LeftButton")
local hiddenIndex, hiddenCount = nil, 0
for index, row in ipairs(UI.state.display) do
    if row.kind == "hidden" then
        hiddenCount = hiddenCount + 1
        check(row.wide == true and row.cols[2]:find(row.hidden.reason, 1, true) ~= nil, "left-out row shows its reason")
        if row.hidden.r.spell == excludedSpell then hiddenIndex = index end
    end
end
check(hiddenCount > 0, "options view lists left-out recipes")
check(hiddenIndex ~= nil, "the excluded recipe is listed as left out")
print("  left-out recipes listed: " .. hiddenCount)
if hiddenIndex then
    print("    " .. strip(UI.state.display[hiddenIndex].cols[1] .. " | " .. UI.state.display[hiddenIndex].cols[2]))
    -- scroll it into view, hover it, then click to stop excluding it
    UI.state.offset = hiddenIndex - 1
    UI.Render()
    local target2
    for _, f in ipairs(visible("hidden")) do
        f.__scripts.OnEnter(f)
        f.__scripts.OnLeave(f)
        if f.data.hidden.r.spell == excludedSpell then target2 = f end
    end
    check(target2 ~= nil, "excluded recipe row is on screen")
    if target2 then
        target2.__scripts.OnClick(target2, "LeftButton")
        check(CraftPathDB.opts.exclude[excludedSpell] == nil, "clicking it stops excluding it")
    end
end
resetChoices()

print("== Auctionator shopping list")
local ok, result = P.CreateShoppingList("CraftPath: test", { { name = "Linen Cloth", qty = 40 } })
check(ok and stub.shoppingList and stub.shoppingList.name == "CraftPath: test" and #stub.shoppingList.terms == 1, "shopping list created")
local ok2, msg2 = P.SearchAuctionHouse({ { name = "Linen Cloth", qty = 40 } })
check(ok2 == false and msg2:find("auction house") ~= nil, "search needs the AH open")

print("== merchant scan")
local merchant = { { id = 2320, price = 12, stack = 1, avail = -1 }, { id = 2321, price = 450, stack = 5, avail = -1 },
    { id = 2553, price = 300, stack = 1, avail = 1 }, { id = 99999, price = 1, stack = 1, avail = -1 } }
function GetMerchantNumItems() return #merchant end
function GetMerchantItemID(i) return merchant[i].id end
C_MerchantFrame = { GetItemInfo = function(i)
    local m = merchant[i]
    return { price = m.price, stackCount = m.stack, numAvailable = m.avail, hasExtendedCost = false }
end }
stub.fire("MERCHANT_SHOW")
stub.runTimers()
check(CraftPathDB.vendor[2320] == 12, "unlimited vendor price stored")
check(CraftPathDB.vendor[2321] == 90, "stack price divided")
check(CraftPathDB.vendorLtd[2553] == 300, "limited recipe price stored")
check(CraftPathDB.vendor[99999] == nil, "irrelevant item ignored")
check(P.VendorBuy(2320) == 12, "learned price wins")
check(select(1, P.RecipeVendorPrice(2553, 50)) == 300, "recipe vendor price used")

print("== trainer scan")
local services = { { spell = 2385, cost = 61, skill = 12 }, { spell = 424242, cost = 5, skill = 1 } }
function GetNumTrainerServices() return #services end
function IsTradeskillTrainer() return true end
C_TooltipInfo = { GetTrainerService = function(i) return { type = 1, id = services[i].spell } end }
function GetTrainerServiceCost(i) return services[i].cost end
function GetTrainerServiceSkillReq(i) return "Tailoring", services[i].skill, true end
stub.fire("TRAINER_SHOW")
stub.runTimers()
check(CraftPathDB.trainer[2385] and CraftPathDB.trainer[2385].cost == 61 and CraftPathDB.trainer[2385].skill == 12, "trainer data stored")
check(CraftPathDB.trainer[424242] == nil, "unknown spell ignored")
check(DB.Get(197).bySpell[2385].learn == 12 and DB.Get(197).bySpell[2385].trainCost == 61, "trainer data applied")

print("== profession window scan")
ProfessionsFrame = CreateFrame("Frame", "ProfessionsFrame")
local prof = DB.Get(197)
local changedSpell, movedSpell
C_TradeSkillUI = {
    GetBaseProfessionInfo = function() return { professionID = 197, professionName = "Tailoring" } end,
    IsTradeSkillLinked = function() return false end,
    IsDataSourceChanging = function() return false end,
    GetRecipeInfo = function(spell)
        local r = prof.bySpell[spell]
        if not r then return nil end
        local grey = r.grey
        if spell == movedSpell then grey = grey + 10 end
        return { learned = (r.learn <= 40 and r.src:find("T", 1, true) ~= nil), maxTrivialLevel = grey }
    end,
    GetRecipeSchematic = function(spell)
        local r = prof.bySpell[spell]
        local slots = {}
        for i, re in ipairs(r.reagents) do
            local qty = re[2]
            if spell == changedSpell and i == 1 then qty = qty + 3 end
            slots[i] = { reagentType = 1, required = true, quantityRequired = qty, reagents = { { itemID = re[1] } } }
        end
        slots[#slots + 1] = { reagentType = 0, required = false, quantityRequired = 1, reagents = { { itemID = 1 } } }
        return { recipeID = spell, quantityMin = r.min, quantityMax = r.max, outputItemID = r.item, reagentSlotSchematics = slots }
    end,
    OpenRecipe = function() end,
    -- one recipe is currently on a 2 hour cooldown
    GetRecipeCooldown = function(spell)
        if spell == prof.list[90].spell then return 7200, false, 0, 0 end
        return nil
    end,
}
changedSpell, movedSpell = prof.list[30].spell, prof.list[60].spell
local oldQty, oldGrey = prof.list[30].reagents[1][2], prof.list[60].grey
stub.fire("TRADE_SKILL_SHOW")
stub.runTimers()
check(ns.professionButton ~= nil, "button added to the profession window")
check(DB.lastScan and DB.lastScan.skillLine == 197 and DB.lastScan.learned > 0, "scan ran")
local p2 = DB.Get(197)
check(p2.bySpell[changedSpell].reagents[1][2] == oldQty + 3, "changed reagent picked up from the client")
check(p2.bySpell[movedSpell].grey == oldGrey + 10, "moved threshold picked up from the client")
check(DB.IsKnown(2385) == true or ns.char.known[2385] == true, "known recipes recorded")
local cdSpell = prof.list[90].spell
check(CraftPathDB.cooldown[cdSpell] == true, "recipe seen on cooldown is remembered")
check(DB.HasCooldown(DB.Get(197).bySpell[cdSpell]) == true, "remembered cooldown is honoured")
check(DB.HasCooldown(DB.Get(197).bySpell[18560]) == true, "Mooncloth is a cooldown recipe")
print(string.format("  scan: learned %d, thresholds agree %d/%d, materials agree %d/%d, changed %d",
    DB.lastScan.learned, DB.lastScan.greyMatch, DB.lastScan.greySeen, DB.lastScan.reagMatch, DB.lastScan.reagSeen, DB.lastScan.changed))
ns.professionButton.__scripts.OnClick(ns.professionButton)
stub.runTimers()

print("== skill change follows")
stub.skills[197] = { 47, 75 }
UI.Show(197)
stub.fire("SKILL_LINES_CHANGED")
stub.runTimers()
check(UI.state.from == 47, "from updated after skill change: " .. tostring(UI.state.from))

print("== options view survives automatic refreshes")
-- Reproduces the "thrown back to the route for no reason" bug: the route rebuilds itself on
-- game events, and that must not close the options view or lose the scroll position.
resetChoices()
stub.skills[197] = { 47, 75 }
UI.Show(197)
stub.runTimers()
-- settle: scans until the profession window has nothing new to report
stub.fire("TRADE_SKILL_SHOW")
stub.runTimers()
stub.fire("TRADE_SKILL_SHOW")
stub.runTimers()
local firstRow = visible("craft")[1]
local openedStep = firstRow.data.step
check(openedStep.to - openedStep.from >= 2, "first stretch is long enough for this test")
firstRow.__scripts.OnClick(firstRow, "LeftButton")
check(UI.state.optionsFor == openedStep, "options opened")
UI.state.offset = 2
UI.Render()

-- 1. the profession window updating with nothing new must not rebuild anything
local planBefore = UI.state.plan
stub.fire("TRADE_SKILL_SHOW")
stub.runTimers()
check(UI.state.plan == planBefore, "a scan that learned nothing rebuilt the route")
check(UI.state.optionsFor == openedStep and UI.state.offset == 2, "options view disturbed by a profession window update")

-- 2. a real rebuild (auction house closed, prices may have changed) keeps the view and the scroll
stub.fire("AUCTION_HOUSE_CLOSED")
stub.runTimers()
check(UI.state.plan ~= planBefore, "closing the auction house should rebuild the route")
check(UI.state.optionsFor ~= nil, "thrown back to the route by an automatic rebuild")
if UI.state.optionsFor then
    check(UI.state.optionsFor ~= openedStep and UI.state.optionsFor.from == openedStep.from,
        "options moved to the matching stretch of the new route")
end
check(UI.state.offset == 2, "scroll position lost on rebuild: " .. tostring(UI.state.offset))
check(#visible("option") > 0 and #visible("craft") == 0, "options are still what is on screen")

-- 3. the late item-data retry and a learned recipe do the same
ns.pendingItems = true
UI.state.retried = false
UI.Recalculate()
stub.runTimers()
check(UI.state.optionsFor ~= nil, "thrown back to the route by the item-data retry")
stub.fire("NEW_RECIPE_LEARNED", 424242)
stub.runTimers()
check(UI.state.optionsFor ~= nil, "thrown back to the route by learning a recipe")

-- 4. a skill-up inside the stretch keeps the options open, now for the rest of that stretch
stub.skills[197] = { 48, 75 }
stub.fire("SKILL_LINES_CHANGED")
stub.runTimers()
check(UI.state.from == 48, "skill followed")
check(UI.state.optionsFor ~= nil and UI.state.optionsFor.from == 48, "options lost after a skill-up")

-- 5. changing a setting while looking at the options stays on the options
CraftPathDB.opts.srcQuest = not CraftPathDB.opts.srcQuest
UI.Recalculate()
check(UI.state.optionsFor ~= nil, "options lost after changing a setting")
CraftPathDB.opts.srcQuest = not CraftPathDB.opts.srcQuest

-- 6. once the skill has passed the whole stretch there is nothing left to show: back to the route
local finished = UI.state.optionsFor.to
stub.skills[197] = { finished, 75 }
stub.fire("SKILL_LINES_CHANGED")
stub.runTimers()
check(UI.state.optionsFor == nil and #visible("craft") > 0, "stays on a stretch that is already done")

-- 7. on the route itself an automatic rebuild keeps the scroll position too
UI.state.offset = 3
UI.Render()
stub.fire("AUCTION_HOUSE_CLOSED")
stub.runTimers()
check(UI.state.optionsFor == nil and UI.state.offset == 3, "route scroll position lost on rebuild: " .. tostring(UI.state.offset))

-- 8. going into the options and back returns to where the route was scrolled
local scrolledRow = visible("craft")[1]
check(scrolledRow ~= nil, "a craft row is visible while scrolled")
if scrolledRow then
    scrolledRow.__scripts.OnClick(scrolledRow, "LeftButton")
    check(UI.state.optionsFor ~= nil and UI.state.offset == 0, "options open at their top")
    local backRow = visible("back")[1]
    backRow.__scripts.OnClick(backRow, "LeftButton")
    check(UI.state.optionsFor == nil and UI.state.offset == 3, "back did not return to the scrolled route")
    -- and picking an option does the same
    scrolledRow = visible("craft")[1]
    scrolledRow.__scripts.OnClick(scrolledRow, "LeftButton")
    local anyOption = visible("option")[1]
    anyOption.__scripts.OnClick(anyOption, "LeftButton")
    check(UI.state.optionsFor == nil, "picking an option returns to the route")
    check(UI.state.offset == 3, "picking an option lost the route position: " .. tostring(UI.state.offset))
end
resetChoices()
stub.skills[197] = { 47, 75 }

print("== other commands")
SlashCmdList.CRAFTPATH("status")
SlashCmdList.CRAFTPATH("help")
SlashCmdList.CRAFTPATH("nonsense")
SlashCmdList.CRAFTPATH("forget")
check(next(CraftPathDB.vendor) == nil and next(CraftPathDB.live) == nil, "forget clears learned data")
for _, profEntry in ipairs(DB.professions) do
    UI.Show(profEntry.id)
    stub.runTimers()
    check(UI.state.plan ~= nil and UI.state.plan.skillLine == profEntry.id, "plan for " .. profEntry.name)
    for _, tab in ipairs({ "route", "mats", "sell" }) do
        UI.state.tab = tab
        UI.Render()
    end
end
CraftPath_OnAddonCompartmentClick()
check(not UI.IsShown(), "compartment click toggles the window closed")
print("  chat lines printed: " .. #stub.chat)
for i = math.max(1, #stub.chat - 5), #stub.chat do print("    " .. strip(stub.chat[i])) end

print(failures == 0 and "ALL UI CHECKS PASSED" or (failures .. " CHECK(S) FAILED"))
