-- Minimal stand-in for the WoW client so the addon's files can be loaded and exercised offline.
-- Globals expected: ADDON_DIR (set by the runner).
local stub = {}

io.stdout:setvbuf("no")

-- A permissive widget: every method exists, returns another widget or a sensible value.
local widgetMeta
local function newWidget(kind, name)
    return setmetatable({ __kind = kind, __name = name, __scripts = {}, __shown = true }, widgetMeta)
end
local methods = {}
function methods:SetScript(event, fn) self.__scripts[event] = fn end
function methods:GetScript(event) return self.__scripts[event] end
function methods:HookScript(event, fn) self.__scripts[event] = fn end
function methods:Show() self.__shown = true; local f = self.__scripts.OnShow; if f then f(self) end end
function methods:Hide() self.__shown = false; local f = self.__scripts.OnHide; if f then f(self) end end
function methods:SetShown(v) if v then self:Show() else self:Hide() end end
function methods:IsShown() return self.__shown end
function methods:IsVisible() return self.__shown end
function methods:SetText(t) self.__text = t end
function methods:GetText() return self.__text or "" end
function methods:SetNumber(n) self.__text = tostring(n) end
function methods:GetNumber() return tonumber(self.__text) or 0 end
function methods:SetChecked(v) self.__checked = v and true or false end
function methods:GetChecked() return self.__checked or false end
function methods:SetValue(v) self.__value = v; local f = self.__scripts.OnValueChanged; if f then f(self, v) end end
function methods:GetValue() return self.__value or 0 end
function methods:SetMinMaxValues(a, b) self.__min, self.__max = a, b end
function methods:GetMinMaxValues() return self.__min or 0, self.__max or 0 end
function methods:GetWidth() return self.__w or 100 end
function methods:GetHeight() return self.__h or 20 end
function methods:SetWidth(w) self.__w = w end
function methods:SetHeight(h) self.__h = h end
function methods:SetSize(w, h) self.__w, self.__h = w, h end
function methods:GetStringWidth() return #(self.__text or "") * 6 end
function methods:GetName() return self.__name end
function methods:GetParent() return self.__parent end
function methods:GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
function methods:GetLeft() return 0 end
function methods:GetTop() return 0 end
function methods:GetEffectiveScale() return 1 end
function methods:CreateFontString() local w = newWidget("FontString"); w.__parent = self; return w end
function methods:CreateTexture() local w = newWidget("Texture"); w.__parent = self; return w end
function methods:RegisterEvent(event) stub.registered[event] = self; return true end
function methods:NumLines() return 0 end
widgetMeta = {
    __index = function(t, key)
        local m = methods[key]
        if m then return m end
        if type(key) == "string" and key:match("^[A-Z]") then
            -- unknown widget method: accept anything; child-region style keys (Text, Left...) get a widget
            if key == "Text" or key == "text" or key == "Left" or key == "Right" or key == "Middle" then
                local w = newWidget("Region")
                rawset(t, key, w)
                return w
            end
            return function() return nil end
        end
        return nil
    end,
}

stub.registered = {}
stub.frames = {}
stub.timers = {}

function CreateFrame(kind, name, parent, template)
    local w = newWidget(kind, name)
    w.__parent = parent
    w.__template = template
    stub.frames[#stub.frames + 1] = w
    if name then _G[name] = w end
    return w
end

UIParent = newWidget("Frame", "UIParent")
GameTooltip = newWidget("GameTooltip", "GameTooltip")
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) stub.chat[#stub.chat + 1] = msg end }
stub.chat = {}
UISpecialFrames = {}
SlashCmdList = {}
BackdropTemplateMixin = {}
ITEM_QUALITY_COLORS = { [0] = { hex = "|cff9d9d9d" }, [1] = { hex = "|cffffffff" }, [2] = { hex = "|cff1eff00" } }
FACTION_STANDING_LABEL5 = "Friendly"
FACTION_STANDING_LABEL6 = "Honored"
FACTION_STANDING_LABEL7 = "Revered"
FACTION_STANDING_LABEL8 = "Exalted"

C_Timer = { After = function(delay, fn) stub.timers[#stub.timers + 1] = fn end }
function stub.runTimers()
    local guard = 0
    while #stub.timers > 0 and guard < 1000 do
        guard = guard + 1
        local fn = table.remove(stub.timers, 1)
        fn()
    end
end

function GetTime() return os.clock() end
function time() return os.time() end
function UnitFactionGroup() return stub.faction or "Alliance" end
function UnitName() return "Tester" end
function GetRealmName() return "TestRealm" end
function UnitLevel() return 60 end
function InCombatLockdown() return false end
function IsShiftKeyDown() return false end
function PlaySound() end
tinsert = table.insert
tremove = table.remove
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
format = string.format

Enum = {
    SpellBookSpellBank = { Player = 0 },
    CraftingReagentType = { Modifying = 0, Basic = 1, Finishing = 2, Automatic = 3 },
    TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 },
    TooltipDataType = { Spell = 1 },
}

stub.known = {}       -- [spellID] = true
stub.skills = {}      -- [skillLine] = { rank, maxRank }
stub.items = {}       -- [itemID] = { name=, sell= } optional overrides
stub.counts = {}

C_SpellBook = { IsSpellKnown = function(spell) return stub.known[spell] or false end }
C_SkillInfo = {
    GetSkillLineInfoByID = function(id)
        local s = stub.skills[id]
        if not s then return nil end
        return { skillID = id, rank = s[1], maxRank = s[2], modifier = 0, name = "skill" .. id }
    end,
}
C_Item = {
    GetItemNameByID = function(id) local it = stub.items[id]; return it and it.name or nil end,
    GetItemIconByID = function() return 134400 end,
    GetItemQualityByID = function() return 1 end,
    GetItemInfo = function(id)
        local it = stub.items[id]
        if not it then return nil end
        return it.name, "|cffffffff|Hitem:" .. id .. "|h[" .. it.name .. "]|h|r", 1, 1, 1, "Type", "Sub", 20, "", 134400, it.sell or 0
    end,
    RequestLoadItemDataByID = function() end,
    GetItemCount = function(id) return stub.counts[id] or 0 end,
}
C_Spell = {
    GetSpellName = function(id) return stub.spellNames and stub.spellNames[id] or nil end,
    GetSpellTexture = function() return 134400 end,
    RequestLoadSpellData = function() end,
}
C_Map = { GetAreaInfo = function(id) return "Zone" .. id end }
C_Reputation = { GetFactionDataByID = function(id) return { name = "Faction" .. id, reaction = stub.standing or 4 } end }
C_AddOns = { IsAddOnLoaded = function() return true end }

-- Auctionator public API double
stub.ah = {}    -- [itemID] = price
stub.age = {}
Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(caller, id)
        assert(type(caller) == "string" and caller ~= "", "callerID")
        assert(type(id) == "number", "itemID must be a number")
        return stub.ah[id]
    end,
    GetAuctionAgeByItemID = function(caller, id) return stub.age[id] or (stub.ah[id] and 1 or nil) end,
    GetDisenchantPriceByItemID = function() return nil end,
    ConvertToSearchString = function(caller, term) return term.searchString .. ";" .. tostring(term.quantity) end,
    CreateShoppingList = function(caller, name, terms) stub.shoppingList = { name = name, terms = terms } end,
    MultiSearchAdvanced = function(caller, terms) stub.search = terms end,
} } }

--- Loads the addon's files in TOC order and returns its private namespace.
function stub.loadAddon(dir, name, skip)
    local ns = {}
    local toc = assert(io.open(dir .. "/" .. name .. ".toc", "r"))
    local files = {}
    for line in toc:lines() do
        line = line:gsub("\r", "")
        if line ~= "" and not line:match("^#") and not (skip and skip[line]) then
            files[#files + 1] = (line:gsub("\\", "/"))
        end
    end
    toc:close()
    for _, file in ipairs(files) do
        local chunk, err = loadfile(dir .. "/" .. file)
        if not chunk then error("load " .. file .. ": " .. tostring(err), 0) end
        local ok, runErr = xpcall(function() chunk(name, ns) end, debug.traceback)
        if not ok then error("run " .. file .. ": " .. tostring(runErr), 0) end
    end
    stub.files = files
    return ns
end

function stub.fire(event, ...)
    local frame = stub.registered[event]
    if frame and frame.__scripts.OnEvent then
        frame.__scripts.OnEvent(frame, event, ...)
        return true
    end
    return false
end

return stub
