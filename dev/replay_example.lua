-- Replays the player's real state offline: saved CraftPath settings + real Auctionator prices.
-- Globals: ADDON_DIR, TOOLS_DIR, SAVED (CraftPath.lua saved variables), PRICES (id:price:day lines)
local stub = dofile(TOOLS_DIR .. "/wowstub.lua")
function IsLoggedIn() return false end
local ns = stub.loadAddon(ADDON_DIR, "CraftPath")
dofile(SAVED) -- defines CraftPathDB as saved by the game
stub.fire("ADDON_LOADED", "CraftPath")
function GetRealmName() return "" end
stub.fire("PLAYER_LOGIN")
local DB, P, Planner, U = ns.DB, ns.Prices, ns.Planner, ns.Util

local count = 0
for line in io.lines(PRICES) do
    local id, price = line:match("^(%d+):(%d+)")
    if id then
        stub.ah[tonumber(id)] = tonumber(price)
        count = count + 1
    end
end
for spell in pairs(ns.char.known) do stub.known[spell] = true end
stub.skills[197] = { 222, 225 }

local NAMES = {
    [1257465] = "Runecloth Reagent Bag", [1257464] = "(your pick, spell 1257464)", [26085] = "Soul Pouch",
    [18405] = "Runecloth Bag", [27659] = "Enchanted Runecloth Bag", [1257443] = "Mageweave Reagent Bag",
    [18401] = "Bolt of Runecloth", [18402] = "Runecloth Belt",
}
local function name(r)
    return NAMES[r.spell] or ("spell " .. r.spell .. (r.item and (" -> item " .. r.item) or ""))
end
local function strip(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function show(label, opts, standing)
    stub.standing = standing
    local plan = Planner.Build(197, 222, 300, opts)
    print(("== %s: net %s, %d candidates, %d ignored for a missing price, %d cooldown"):format(
        label, strip(U.Money(plan.totals.net)), plan.candidates, #plan.skipped, plan.cooldownSkipped))
    local shown = 0
    for _, st in ipairs(plan.steps) do
        if st.type == "craft" and shown < 6 then
            shown = shown + 1
            print(("   %3d-%3d  ~%5.1fx %-32s net %-12s mats %s%s"):format(st.from, st.to, st.crafts, name(st.r),
                strip(U.NetMoney(st.cost)), strip(U.Money(st.mats)), st.pinned and "  [your pick]" or ""))
        end
    end
    local first
    for _, st in ipairs(plan.steps) do
        if st.type == "craft" then first = st break end
    end
    local alts = Planner.Alternatives(plan, first, "net")
    print(("   options for %d-%d (%d in all), by net cost per point:"):format(first.from, first.to, #alts))
    for i, alt in ipairs(alts) do
        if i <= 8 or alt.r.spell == 1257465 then
            print(("     %2d. %-32s %3d-%3d net/pt %-11s mats/pt %-10s recipe %s%s"):format(i, name(alt.r), alt.from, alt.to,
                strip(U.NetMoney(alt.perPoint)), strip(U.Money(alt.matsPerPoint)), strip(U.Money(alt.acq)),
                alt.current and "  <- current" or ""))
        end
    end
    return plan
end

print("prices loaded: " .. count)
local opts = CraftPathDB.opts
print(("saved settings: srcFavor=%s srcVendor=%s srcAH=%s sellMode=%s ahCap=%s minChance=%s pins=%d"):format(
    tostring(opts.srcFavor), tostring(opts.srcVendor), tostring(opts.srcAH), tostring(opts.sellMode),
    tostring(opts.ahCap), tostring(opts.minChance), Planner.PinCount(opts, 197)))

local bag = DB.Get(197).bySpell[1257465]
print(("Runecloth Reagent Bag in data: learn %d, yellow %d, grey %d, favor %s, rep %s, cooldown %s"):format(
    bag.learn, bag.low, bag.grey, tostring(bag.favor), tostring(DB.ReputationText(bag)), tostring(DB.HasCooldown(bag))))
local priced = Planner.PriceRecipe(197, 1257465, opts)
print(("   materials per craft %s, sells for %s (AH after cut) / %s (vendor)"):format(
    strip(U.Money(priced.mat)), strip(U.Money(priced.high)), strip(U.Money(priced.low))))

show("as saved (Merchant's Favor off)", opts, 4)
local noPins = {}
for k, v in pairs(opts) do noPins[k] = v end
noPins.pins = {}
show("as saved, without your pick", noPins, 4)
noPins.srcFavor = true
show("Merchant's Favor on, but not Friendly with the faction", noPins, 4)
show("Merchant's Favor on and Friendly", noPins, 5)
