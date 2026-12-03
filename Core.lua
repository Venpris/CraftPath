-- Start-up, saved settings, game events and slash commands.
local ADDON, ns = ...
local U, DB, P, UI = ns.Util, ns.DB, ns.Prices, ns.UI

local events = CreateFrame("Frame")
local handlers = {}

local function register(event)
    -- an event this client does not have must not stop the addon from loading
    pcall(events.RegisterEvent, events, event)
end

local function initSavedVariables()
    CraftPathDB = CraftPathDB or {}
    local db = CraftPathDB
    db.opts = db.opts or {}
    for key, value in pairs(ns.defaults) do
        if db.opts[key] == nil then db.opts[key] = value end
    end
    if db.opts.sellMode ~= "best" and db.opts.sellMode ~= "vendor" and db.opts.sellMode ~= "none" then
        db.opts.sellMode = "best"
    end
    db.opts.exclude = db.opts.exclude or {}
    db.opts.pins = db.opts.pins or {}  -- [skillLine] = { { from =, to =, spell = }, ... } picked by the player
    db.vendor = db.vendor or {}       -- [itemID] = unit price seen at a vendor (unlimited stock)
    db.vendorLtd = db.vendorLtd or {} -- same, limited stock
    db.trainer = db.trainer or {}     -- [spellID] = { cost =, skill = } seen at a trainer
    db.live = db.live or {}           -- [spellID] = corrections read from the profession window
    db.cooldown = db.cooldown or {}   -- [spellID] = true for recipes seen on a cooldown
    db.chars = db.chars or {}
end

local function initCharacter()
    local name = UnitName and UnitName("player") or "?"
    local realm = GetRealmName and GetRealmName() or "?"
    local key = tostring(name) .. "-" .. tostring(realm)
    local char = CraftPathDB.chars[key]
    if not char then
        char = { known = {} }
        CraftPathDB.chars[key] = char
    end
    char.known = char.known or {}
    ns.char = char
end

--- A small button above the profession window that opens the route for that profession.
local function addProfessionButton()
    if ns.professionButton or not ProfessionsFrame then return end
    local b = CreateFrame("Button", nil, ProfessionsFrame, "UIPanelButtonTemplate")
    b:SetSize(96, 22)
    b:SetText("CraftPath")
    b:SetPoint("BOTTOMRIGHT", ProfessionsFrame, "TOPRIGHT", -4, 1)
    b:SetScript("OnClick", function()
        local skillLine
        local api = C_TradeSkillUI
        if api and api.GetBaseProfessionInfo then
            local ok, info = pcall(api.GetBaseProfessionInfo)
            if ok and type(info) == "table" then
                if info.professionID and ns.Data.recipes[info.professionID] then
                    skillLine = info.professionID
                elseif info.parentProfessionID and ns.Data.recipes[info.parentProfessionID] then
                    skillLine = info.parentProfessionID
                end
            end
        end
        UI.Toggle(skillLine)
    end)
    ns.professionButton = b
end

local lastScanAt = 0

--- Reads the open profession window; `force` skips the 5 second rest between scans.
local function scanProfession(force)
    U.Debounce("scanProfession", 0.6, function()
        local now = GetTime and GetTime() or 0
        if force ~= true and now - lastScanAt < 5 then return end
        lastScanAt = now
        local ok, skillLine, changed, stateChanges = pcall(DB.ScanOpenProfession)
        -- the profession window updates all the time; only rebuild when the scan learned something
        if ok and skillLine and ((changed or 0) > 0 or (stateChanges or 0) > 0)
            and UI.IsShown() and UI.state.skillLine == skillLine then
            UI.Recalculate()
        end
        if ok and changed and changed > 0 and CraftPathDB.opts.verbose then
            U.Print("Updated " .. changed .. " recipe(s) from the profession window.")
        end
    end)
end

function handlers.ADDON_LOADED(name)
    if name ~= ADDON then return end
    initSavedVariables()
    if IsLoggedIn and IsLoggedIn() then initCharacter() end
end

function handlers.PLAYER_LOGIN()
    if not CraftPathDB then initSavedVariables() end
    initCharacter()
end

function handlers.TRADE_SKILL_SHOW()
    addProfessionButton()
    scanProfession(true)
end

handlers.TRADE_SKILL_LIST_UPDATE = function() scanProfession(false) end
handlers.TRADE_SKILL_DATA_SOURCE_CHANGED = function() scanProfession(true) end
handlers.NEW_RECIPE_LEARNED = function(spellID)
    if ns.char and type(spellID) == "number" then ns.char.known[spellID] = true end
    scanProfession(true)
    if UI.IsShown() then
        U.Debounce("learned", 0.8, UI.Recalculate)
    end
end

function handlers.SKILL_LINES_CHANGED()
    U.Debounce("skill", 1.0, UI.OnSkillChanged)
end

function handlers.MERCHANT_SHOW()
    U.Debounce("merchant", 0.5, function() pcall(P.ScanMerchant) end)
end
handlers.MERCHANT_UPDATE = handlers.MERCHANT_SHOW

function handlers.TRAINER_SHOW()
    U.Debounce("trainer", 0.5, function() pcall(DB.ScanTrainer) end)
end
handlers.TRAINER_UPDATE = handlers.TRAINER_SHOW

function handlers.GET_ITEM_INFO_RECEIVED()
    if UI.IsShown() then
        U.Debounce("itemInfo", 0.7, UI.Render)
    end
end

function handlers.AUCTION_HOUSE_CLOSED()
    -- a scan may just have refreshed the prices
    if UI.IsShown() then
        U.Debounce("ahClosed", 1.0, UI.Recalculate)
    end
end

events:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then handler(...) end
end)
for event in pairs(handlers) do register(event) end

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------

local function findProfession(text)
    for _, prof in ipairs(DB.professions) do
        local name = DB.ProfessionName(prof.id):lower()
        if name:find(text, 1, true) == 1 or prof.name:lower():find(text, 1, true) == 1 then
            return prof.id
        end
    end
    return nil
end

local function printStatus()
    U.Print("version " .. ns.version .. (P.HasAuctionator() and " - Auctionator found" or " - |cffff6060Auctionator not loaded|r"))
    local live, vendor, trainer = 0, 0, 0
    for _ in pairs(CraftPathDB.live) do live = live + 1 end
    for _ in pairs(CraftPathDB.vendor) do vendor = vendor + 1 end
    for _ in pairs(CraftPathDB.trainer) do trainer = trainer + 1 end
    U.Print(live .. " recipe correction(s) from the profession window, " .. vendor .. " vendor price(s), "
        .. trainer .. " trainer price(s) learned so far.")
    local scan = DB.lastScan
    if scan then
        U.Print(string.format("Last scan of %s: %d known; thresholds agree %d/%d, materials agree %d/%d.",
            DB.ProfessionName(scan.skillLine), scan.learned, scan.greyMatch, scan.greySeen, scan.reagMatch, scan.reagSeen))
    end
end

SLASH_CRAFTPATH1 = "/craftpath"
SLASH_CRAFTPATH2 = "/cpath"
SlashCmdList["CRAFTPATH"] = function(msg)
    if not CraftPathDB then return end
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "status" then
        printStatus()
    elseif msg == "forget" then
        U.Wipe(CraftPathDB.live)
        U.Wipe(CraftPathDB.vendor)
        U.Wipe(CraftPathDB.vendorLtd)
        U.Wipe(CraftPathDB.trainer)
        U.Wipe(CraftPathDB.cooldown)
        DB.Invalidate()
        U.Print("Forgot everything learned from vendors, trainers and the profession window.")
        if UI.IsShown() then UI.Recalculate() end
    elseif msg == "help" then
        U.Print("/craftpath - open or close the window")
        U.Print("/craftpath <profession> - open on that profession, e.g. /craftpath tailoring")
        U.Print("/craftpath status - what the addon has learned in game")
        U.Print("/craftpath forget - drop learned vendor/trainer prices and recipe corrections")
    elseif msg ~= "" then
        local skillLine = findProfession(msg)
        if skillLine then
            UI.Show(skillLine)
        else
            U.Print("Unknown profession or command \"" .. msg .. "\". Try /craftpath help.")
        end
    else
        UI.Toggle()
    end
end

-- Addon compartment (minimap addon list) entry point named in the TOC.
function CraftPath_OnAddonCompartmentClick()
    if CraftPathDB then UI.Toggle() end
end
