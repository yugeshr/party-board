local _, board = ...
local WIDTH, HEIGHT = 780, 510
local MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT = 356, 200, 1000, 760
-- 50 = left inset plus room for the scrollbar inside the dialog border.
local LIST = WIDTH - 50
local QUEST_HEIGHT, ZONE_HEIGHT, ZONE_GAP = 30, 28, 8
-- Player columns never grow wider than this; extra width goes to quest titles.
local MAX_CELL = 150
local READY_ICON = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12:12|t "
local LOGO_TEXTURE = "Interface/AddOns/PartyBoard/Media/Minimap.tga"
local CHEVRON_TEXTURE = "Interface/AddOns/PartyBoard/Media/Chevron"
-- Styles. Palette tables are updated in place when the style changes, so code
-- holding a reference (unpack(surface), hover scripts) always sees the current
-- colors. A nil accent means the player's class color.
local THEMES = {
    { key = "dark", name = "Dark", colors = {
        white = { .92, .92, .92 }, muted = { .58, .58, .60 },
        panel = { .060, .060, .065, .94 }, stripe = { .085, .085, .090, .94 },
        surface = { .115, .115, .120, 1 }, selectedRow = { .150, .150, .160, 1 },
        inset = { .03, .03, .035, .9 }, divider = { 0, 0, 0, 1 }, thumb = { .38, .38, .40, 1 } } },
    { key = "slate", name = "Slate", colors = {
        white = { .92, .93, .96 }, muted = { .58, .62, .70 },
        panel = { .070, .082, .105, .95 }, stripe = { .092, .105, .132, .95 },
        surface = { .125, .142, .175, 1 }, selectedRow = { .165, .185, .228, 1 },
        inset = { .040, .048, .065, .9 }, divider = { .015, .02, .035, 1 }, thumb = { .35, .40, .50, 1 } },
        accent = { .36, .66, 1 } },
    { key = "classic", name = "Classic", colors = {
        white = { .94, .93, .90 }, muted = { .65, .66, .69 },
        panel = { .090, .070, .053, .96 }, stripe = { .135, .104, .075, .96 },
        surface = { .192, .135, .079, 1 }, selectedRow = { .20, .144, .082, 1 },
        inset = { .055, .042, .030, .9 }, divider = { .34, .25, .14, 1 }, thumb = { .50, .37, .21, 1 } },
        accent = { .96, .75, .43 } },
}
local white, muted = { 1, 1, 1 }, { 1, 1, 1 }
local green = { .45, .85, .55 }
local amber = { .96, .75, .43 }
local panel, stripe, surface, selectedRow = { 0, 0, 0, 1 }, { 0, 0, 0, 1 }, { 0, 0, 0, 1 }, { 0, 0, 0, 1 }
local inset, divider, thumbColor = { 0, 0, 0, 1 }, { 0, 0, 0, 1 }, { 0, 0, 0, 1 }
local accent, accentLine = { 1, 1, 1 }, { 1, 1, 1, .7 }
local accentHex = "ffffff"
local palette = { white = white, muted = muted, panel = panel, stripe = stripe, surface = surface,
    selectedRow = selectedRow, inset = inset, divider = divider, thumb = thumbColor }
local currentTheme

local function themeByKey(key)
    for _, theme in ipairs(THEMES) do if theme.key == key then return theme end end
    return THEMES[1]
end

local function loadTheme(key)
    local theme = themeByKey(key)
    currentTheme = theme
    for name, color in pairs(theme.colors) do
        local target = palette[name]
        for index = 1, #color do target[index] = color[index] end
    end
    local color = theme.accent
    if not color then
        local _, class = UnitClass("player")
        local classColor = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
        color = classColor and { classColor.r, classColor.g, classColor.b } or { .31, .67, .95 }
    end
    accent[1], accent[2], accent[3] = color[1], color[2], color[3]
    accentLine[1], accentLine[2], accentLine[3] = color[1], color[2], color[3]
    accentHex = ("%02x%02x%02x"):format(math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255))
end
loadTheme("dark")

-- Everything colored once at creation registers a painter that reapplies it.
local painters = {}
local function paint(painter)
    painters[#painters + 1] = painter
    painter()
end

local FLAT = "Interface/Buttons/WHITE8X8"
local flatBackdrop = { bgFile = FLAT, edgeFile = FLAT, edgeSize = 1 }

-- Bar textures. Built-in ones ship with the game client; more come from
-- LibSharedMedia when another addon provides it. Nothing is bundled.
local BUILTIN_TEXTURES = {
    { name = "Flat" },
    { name = "Blizzard", path = "Interface\\TargetingFrame\\UI-StatusBar" },
    { name = "Blizzard Raid Bar", path = "Interface\\RaidFrame\\Raid-Bar-Hp-Fill" },
    { name = "Blizzard Character Skills Bar", path = "Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar" },
}
local barTexture, barTextureName, texturedBackdrop = nil, "Flat", flatBackdrop

local function sharedMedia()
    local libStub = _G.LibStub
    if type(libStub) ~= "table" and type(libStub) ~= "function" then return end
    local ok, media = pcall(libStub, "LibSharedMedia-3.0", true)
    if ok and type(media) == "table" and media.List and media.Fetch then return media end
end

local function textureChoices()
    local list, seen = {}, { Solid = true }
    for _, choice in ipairs(BUILTIN_TEXTURES) do
        list[#list + 1] = choice
        seen[choice.name] = true
    end
    local media = sharedMedia()
    if media then
        local ok, names = pcall(media.List, media, "statusbar")
        for _, name in ipairs(ok and type(names) == "table" and names or {}) do
            if type(name) == "string" and not seen[name] then
                local found, path = pcall(media.Fetch, media, "statusbar", name, true)
                if found and path and (type(path) == "string" or type(path) == "number") then
                    seen[name] = true
                    list[#list + 1] = { name = name, path = path, shared = true }
                end
            end
        end
    end
    return list
end

local function loadTexture(name)
    for _, choice in ipairs(textureChoices()) do
        if choice.name == name then
            barTexture, barTextureName = choice.path, choice.name
            texturedBackdrop = barTexture and { bgFile = barTexture, edgeFile = FLAT, edgeSize = 1 } or flatBackdrop
            return
        end
    end
    barTexture, barTextureName, texturedBackdrop = nil, "Flat", flatBackdrop
end

-- Colors a texture: solid when flat, otherwise the bar texture tinted.
local function shade(texture, r, g, b, alpha)
    if barTexture then
        texture:SetTexture(barTexture)
        texture:SetVertexColor(r, g, b, alpha or 1)
    else
        texture:SetColorTexture(r, g, b, alpha or 1)
        texture:SetVertexColor(1, 1, 1, 1)
    end
end

-- Needs a frame created with BackdropTemplate. Textured skins use the bar texture.
local function skin(frame, background, border, textured)
    paint(function()
        frame:SetBackdrop(textured and texturedBackdrop or flatBackdrop)
        frame:SetBackdropColor(unpack(background or panel))
        frame:SetBackdropBorderColor(unpack(border or divider))
    end)
end

local function fill(frame, layer, r, g, b, alpha)
    local texture = frame:CreateTexture(nil, layer)
    texture:SetAllPoints()
    texture:SetColorTexture(r, g, b, alpha)
    return texture
end

-- A fill that follows the current style and texture.
local function area(frame, layer, color)
    local texture = fill(frame, layer, 0, 0, 0, 0)
    paint(function() shade(texture, unpack(color)) end)
    return texture
end

local function label(frame, font, color)
    local text = frame:CreateFontString(nil, "OVERLAY", font or "GameFontNormalSmall")
    color = color or white
    paint(function() text:SetTextColor(unpack(color)) end)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    return text
end

local function rule(frame, edge, color)
    local texture = frame:CreateTexture(nil, "BORDER")
    texture:SetHeight(1)
    texture:SetPoint(edge .. "LEFT")
    texture:SetPoint(edge .. "RIGHT")
    paint(function() texture:SetColorTexture(unpack(color)) end)
end

local function disclosure(parent, color, point, offset)
    local icon = parent:CreateTexture(nil, "OVERLAY")
    icon:SetSize(12, 12)
    icon:SetPoint(point, offset, 0)
    paint(function() icon:SetVertexColor(unpack(color)) end)
    return icon
end

local function setDisclosure(icon, expanded)
    icon:SetTexture(CHEVRON_TEXTURE .. (expanded and "Down.tga" or "Right.tga"))
end

local function button(parent, width, height, title, color, click, template)
    local item = CreateFrame("Button", nil, parent, template)
    item:SetSize(width, height)
    fill(item, "HIGHLIGHT", 1, 1, 1, .06)
    item.text = label(item, nil, color)
    item.text:SetPoint("CENTER")
    item.text:SetText(title)
    item:SetScript("OnClick", click)
    return item
end

-- Flat gray button whose border lights up in the accent color on hover.
local function actionButton(parent, width, height, title, click)
    local item = CreateFrame("Button", nil, parent, "BackdropTemplate")
    item:SetSize(width, height)
    skin(item, surface, nil, true)
    fill(item, "HIGHLIGHT", 1, 1, 1, .05)
    local text = item:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT", 2, 0)
    text:SetPoint("RIGHT", -2, 0)
    text:SetWordWrap(false)
    item:SetFontString(text)
    item:SetText(title)
    item:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(accent)) end)
    item:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(divider)) end)
    item:SetScript("OnClick", click)
    return item
end

local function closeButton(parent, click)
    local item = actionButton(parent, 20, 20, "X", click)
    item:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(.9, .3, .3, 1)
        self:GetFontString():SetTextColor(1, .4, .4)
    end)
    item:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(unpack(divider))
        self:GetFontString():SetTextColor(unpack(white))
    end)
    return item
end

-- Replaces the template's stone scrollbar art with a thin flat track and thumb.
-- Mouse-wheel scrolling is unchanged; failures leave the stock look.
local function skinScrollBar(scrollFrame)
    local name = scrollFrame:GetName()
    local bar = scrollFrame.ScrollBar or (name and _G[name .. "ScrollBar"])
    if not bar or not bar.GetThumbTexture then return end
    local thumb = bar:GetThumbTexture()
    for _, region in ipairs({ bar:GetRegions() }) do
        if region ~= thumb and region.SetAlpha then region:SetAlpha(0) end
    end
    local barName = bar:GetName()
    for _, part in ipairs({ "ScrollUpButton", "ScrollDownButton" }) do
        local arrow = bar[part] or (barName and _G[barName .. part])
        if arrow then
            arrow:SetAlpha(0)
            arrow:EnableMouse(false)
        end
    end
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", scrollFrame, "TOPRIGHT", 8, 0)
    bar:SetPoint("BOTTOMLEFT", scrollFrame, "BOTTOMRIGHT", 8, 0)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("TOP")
    track:SetPoint("BOTTOM")
    track:SetWidth(8)
    track:SetColorTexture(0, 0, 0, .45)
    if thumb then
        thumb:SetSize(6, 36)
        paint(function() thumb:SetColorTexture(unpack(thumbColor)) end)
    end
end

local frame = CreateFrame("Frame", "PartyBoardWindow", UIParent, "BackdropTemplate")
frame:SetSize(WIDTH, HEIGHT)
frame:SetPoint("CENTER")
frame:SetFrameStrata("DIALOG")
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:SetResizable(true)
frame:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT)
skin(frame, panel)
frame:Hide()
tinsert(UISpecialFrames, frame:GetName())

local header = CreateFrame("Frame", nil, frame)
header:SetPoint("TOPLEFT", 1, -1)
header:SetPoint("TOPRIGHT", -1, -1)
header:SetHeight(36)
area(header, "BACKGROUND", surface)
rule(header, "BOTTOM", accentLine)
header:EnableMouse(true)
header:RegisterForDrag("LeftButton")
local movingWindow, resizingWindow
local function rememberPosition()
    local x, y = frame:GetCenter()
    local ux, uy = UIParent:GetCenter()
    if not x or not ux then return end
    PartyBoardSettings = PartyBoardSettings or {}
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    PartyBoardSettings.x, PartyBoardSettings.y = x * scale - ux, y * scale - uy
end
header:SetScript("OnDragStart", function()
    if PartyBoardSettings and PartyBoardSettings.lockPosition then return end
    movingWindow = true
    frame:StartMoving()
end)
header:SetScript("OnDragStop", function()
    if not movingWindow then return end
    movingWindow = nil
    frame:StopMovingOrSizing()
    rememberPosition()
end)
local logo = header:CreateTexture(nil, "ARTWORK")
logo:SetSize(23, 23)
logo:SetPoint("LEFT", 10, 0)
logo:SetTexture(LOGO_TEXTURE)
local title = label(header, "GameFontNormalLarge", white)
title:SetPoint("LEFT", logo, "RIGHT", 7, 0)
paint(function() title:SetText("Party |cff" .. accentHex .. "Board|r") end)
local sync = label(header, nil, muted)
sync:SetPoint("RIGHT", -62, 0)
local close = closeButton(header, function() frame:Hide() end)
close:SetPoint("RIGHT", -8, 0)

-- Settings gear next to the close button. A grey gear icon that takes the
-- accent color on hover.
local gear = actionButton(header, 20, 20, "", function() board.toggleSettings() end)
gear:SetPoint("RIGHT", close, "LEFT", -4, 0)
gear.icon = gear:CreateTexture(nil, "ARTWORK")
gear.icon:SetPoint("TOPLEFT", 3, -3)
gear.icon:SetPoint("BOTTOMRIGHT", -3, 3)
gear.icon:SetTexture("Interface\\Icons\\INV_Misc_Gear_01")
gear.icon:SetTexCoord(.08, .92, .08, .92)
gear.icon:SetDesaturated(true)
paint(function() gear.icon:SetVertexColor(unpack(white)) end)
gear:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(unpack(accent))
    self.icon:SetDesaturated(false)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Settings")
    GameTooltip:Show()
end)
gear:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(unpack(divider))
    self.icon:SetDesaturated(true)
    GameTooltip:Hide()
end)

local filterIndex, query, expanded = 1, "", nil
local compactFilters = { "All quests", "Missing mine", "Missing theirs", "Turn-ins", "My turn-ins" }
local filters = { "All quests", "Missing from my log", "Missing from a teammate’s log", "Ready to turn in", "My turn-ins" }
local zoneCollapsed = {}
local playerCollapsed = {}
local difficultyColors = { [0] = "999999", [1] = "66cc55", [2] = "ffdd55", [3] = "ff9944", [4] = "ff6161" }

local function levelBadge(id, level)
    if not level then return "" end
    local color
    if GetQuestDifficultyColor then
        local rgb = GetQuestDifficultyColor(level)
        if rgb and rgb.r and rgb.g and rgb.b then
            color = ("%02x%02x%02x"):format(math.floor(rgb.r * 255), math.floor(rgb.g * 255), math.floor(rgb.b * 255))
        end
    end
    if not color and C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer then
        color = difficultyColors[C_PlayerInfo.GetContentDifficultyQuestForPlayer(id)]
    end
    if not color and UnitLevel then
        local delta = level - UnitLevel("player")
        local greenRange = GetQuestGreenRange and GetQuestGreenRange() or 5
        local rank = delta >= 5 and 4 or delta >= 3 and 3 or delta >= -2 and 2 or delta >= -greenRange and 1 or 0
        color = difficultyColors[rank]
    end
    return "|cff" .. (color or "ebba71") .. "[" .. level .. "]|r "
end
local popup = CreateFrame("Frame", nil, frame, "BackdropTemplate")
popup:SetFrameLevel(frame:GetFrameLevel() + 30)
popup:SetClampedToScreen(true)
skin(popup, surface)
popup:EnableMouse(true)
popup:Hide()
local menuItems = {}
local function openMenu(anchor, entries)
    if popup:IsShown() and popup.anchor == anchor then popup:Hide(); return end
    popup.anchor = anchor
    popup:ClearAllPoints()
    if anchor:GetBottom() and anchor:GetBottom() > 30 + #entries * 25 then
        popup:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -2)
    else
        popup:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 0, 2)
    end
    popup:SetSize(218, #entries * 25 + 6)
    for index, entry in ipairs(entries) do
        local item = menuItems[index]
        if not item then
            item = button(popup, 212, 25, "", white)
            item.text:ClearAllPoints()
            item.text:SetPoint("LEFT", 8, 0)
            item.text:SetPoint("RIGHT", -8, 0)
            item:SetPoint("TOPLEFT", 3, -3 - (index - 1) * 25)
            menuItems[index] = item
        end
        item.text:SetText(entry.title)
        item:SetScript("OnClick", function() popup:Hide(); entry.action() end)
        item:Show()
    end
    for index = #entries + 1, #menuItems do menuItems[index]:Hide() end
    popup:Show()
end

local filter = button(frame, 164, 28, filters[1], white, function(self)
    local entries = {}
    for index, name in ipairs(filters) do
        entries[index] = { title = name, action = function()
            filterIndex = index
            PartyBoardSettings = PartyBoardSettings or {}
            PartyBoardSettings.lastFilter = index
            board.render(true)
        end }
    end
    openMenu(self, entries)
end, "BackdropTemplate")
filter:SetPoint("TOPRIGHT", -13, -49)
skin(filter, surface, nil, true)
filter:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(accent)) end)
filter:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(divider)) end)
filter.text:ClearAllPoints()
filter.text:SetPoint("LEFT", 9, 0)
filter.text:SetPoint("RIGHT", -18, 0)
setDisclosure(disclosure(filter, muted, "RIGHT", -5), true)

local search = CreateFrame("EditBox", nil, frame, "BackdropTemplate")
search:SetSize(372, 28)
search:SetPoint("TOPLEFT", 13, -49)
skin(search, inset)
search:EnableMouse(true)
search:SetFontObject("GameFontHighlightSmall")
search:SetAutoFocus(false)
search:SetScript("OnEditFocusGained", function(self) self:SetBackdropBorderColor(unpack(accent)) end)
search:SetScript("OnEditFocusLost", function(self) self:SetBackdropBorderColor(unpack(divider)) end)
search:SetTextInsets(8, 8, 0, 0)
search:SetMaxLetters(100)
local placeholder = label(search, nil, muted)
placeholder:SetPoint("LEFT", 9, 0)
placeholder:SetText("Search quests")
search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
search:SetScript("OnTextChanged", function(self)
    query = string.lower(self:GetText())
    placeholder:SetShown(query == "")
    board.render(true)
end)

local columns = CreateFrame("Frame", nil, frame, "BackdropTemplate")
columns:SetPoint("TOPLEFT", 13, -85)
columns:SetSize(LIST, 33)
skin(columns, surface, nil, true)
local questHead = label(columns, nil, muted)
questHead:SetPoint("LEFT", 8, 0)
questHead:SetText("Quest")
local memberHead = {}

local scroll = CreateFrame("ScrollFrame", "PartyBoardQuestScroll", frame, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", columns, "BOTTOMLEFT", 0, -4)
scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -37, 37)
pcall(skinScrollBar, scroll)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(LIST, 1)
scroll:SetScrollChild(content)
local empty = label(content, nil, muted)
empty:SetPoint("TOPLEFT", 8, -15)
local footerBar = CreateFrame("Frame", nil, frame)
footerBar:SetPoint("BOTTOMLEFT", 1, 1)
footerBar:SetPoint("BOTTOMRIGHT", -1, 1)
footerBar:SetHeight(30)
area(footerBar, "BACKGROUND", surface)
rule(footerBar, "TOP", divider)
local footer = label(footerBar, nil, muted)
footer:SetPoint("LEFT", 13, 0)
-- Short confirmations survive re-renders until they expire.
local footerNotice, footerNoticeUntil
local function showNotice(text)
    footerNotice, footerNoticeUntil = text, GetTime() + 4
    footer:SetText(text)
end
local notice = actionButton(frame, 110, 22, "Share request")
notice:SetPoint("BOTTOMRIGHT", -98, 5)
local refreshButton = actionButton(frame, 70, 22, "Refresh", function()
    local requested, wait = board.refreshParty()
    if requested then
        showNotice("Requested fresh party quest logs")
    elseif wait then
        showNotice("Refresh available in " .. wait .. "s")
    end
end)
refreshButton:SetPoint("BOTTOMRIGHT", -26, 5)

-- Incoming Ask requests open the game's standard dialog on top of everything,
-- even with the board closed. The footer's Share request button stays as a
-- fallback for a dialog dismissed with Escape.
local function answerShareRequest(data, accept)
    board.requests[data.sender] = nil
    if accept then
        local shared, reason = board.shareQuest(data.id)
        local message = shared and ("Shared " .. data.title .. " with your party") or reason
        if frame:IsShown() then
            showNotice(message)
        elseif not shared then
            print("|cffebba71Party Board|r  " .. message)
        end
    end
    board.render()
end

if StaticPopupDialogs then
    StaticPopupDialogs.PARTYBOARD_SHARE_REQUEST = {
        text = "%s asks you to share a quest:\n\n%s",
        button1 = "Share",
        button2 = "Not now",
        OnAccept = function(_, data) answerShareRequest(data, true) end,
        OnCancel = function(_, data) answerShareRequest(data, false) end,
        timeout = 90,
        whileDead = true,
        hideOnEscape = true,
        multiple = 1,
        preferredIndex = 3,
    }
end

function board.showShareRequest(sender, id, fullName, questTitle)
    if not (StaticPopupDialogs and StaticPopup_Show) then return end
    local name = board.safeText((fullName or sender):match("^[^-]+") or sender)
    local title = board.safeText(questTitle or ("Quest " .. id))
    StaticPopup_Show("PARTYBOARD_SHARE_REQUEST", name, "|cffffd100" .. title .. "|r",
        { sender = sender, id = id, title = title })
    if PlaySound and SOUNDKIT and SOUNDKIT.IG_PLAYER_INVITE then PlaySound(SOUNDKIT.IG_PLAYER_INVITE) end
end

local grip = button(frame, 19, 19, "//", muted)
grip:SetPoint("BOTTOMRIGHT", -3, 6)
grip:SetScript("OnMouseDown", function(_, mouseButton)
    if mouseButton ~= "LeftButton" then return end
    resizingWindow = true
    frame:StartSizing("BOTTOMRIGHT")
end)

local function finishResize()
    if not resizingWindow then return end
    resizingWindow = nil
    frame:StopMovingOrSizing()
    rememberPosition()
    PartyBoardSettings = PartyBoardSettings or {}
    PartyBoardSettings.width, PartyBoardSettings.height = frame:GetSize()
end
grip:SetScript("OnMouseUp", finishResize)

local function tooltip(anchor, titleText, detail)
    GameTooltip:SetOwner(anchor, "ANCHOR_TOP")
    GameTooltip:SetText(titleText)
    if detail then GameTooltip:AddLine(detail, .76, .77, .80, true) end
    GameTooltip:Show()
end

local function ageText(seconds)
    if seconds < 10 then return "just now" end
    if seconds < 60 then return math.floor(seconds) .. "s ago" end
    return math.floor(seconds / 60) .. "m ago"
end

-- Status line under a player's name: latest share result for 60s, otherwise how
-- recently their quest log was confirmed. Also sets the heading tooltip text.
-- The most quests a log can hold, or nil when the game doesn't say.
local function maxQuests()
    local fn = C_QuestLog and C_QuestLog.GetMaxNumQuestsCanAccept
    if fn then
        local ok, value = pcall(fn)
        local count = ok and tonumber(value) or nil
        if count and count > 0 then return count end
    end
    local count = tonumber(_G.MAX_QUESTS) or tonumber(_G.MAX_QUESTLOG_QUESTS)
    if count and count > 0 then return count end
end

-- Adds "Quest log: 23/25" to a heading tooltip. Returns true when the log is full.
local function describeLogSize(log, tip)
    if not log then return false, tip end
    local count = 0
    for _ in pairs(log) do count = count + 1 end
    local cap = maxQuests()
    tip = tip .. "\nQuest log: " .. count .. (cap and ("/" .. cap) or "") .. " quests"
    if cap and count >= cap then return true, tip .. " (full, can't accept shared quests)" end
    if cap and count >= cap - 2 then tip = tip .. " (nearly full)" end
    return false, tip
end

local function updateHeadingStatus(heading)
    local member = heading.member
    if not member or not heading:IsShown() then return end
    local text, color, tip
    if not member.unit then
        text, color, tip = "", muted, "Your quest log. Party Board " .. board.version
        local full
        full, tip = describeLogSize(member.log, tip)
        if full then text, color = "Log full", amber end
        local newer = board.newerPartyVersion()
        if newer then
            text, color = "Update", amber
            tip = tip .. "\nA party member has Party Board " .. newer .. ". Update to keep sync working."
        end
    else
        local info = board.peerInfo(member.key)
        if member.log and info.seen then
            local age = GetTime() - info.seen
            if info.state == "updating" then
                text, color = "Updating", muted
            else
                text, color = age < 10 and "Synced" or ageText(age), age > 120 and amber or muted
            end
            tip = "Quest log synced, last confirmed " .. ageText(age)
        else
            text, color = "No log", muted
            tip = "No Party Board data. Progress shown comes from the game where available."
        end
        if info.version then
            tip = tip .. "\nParty Board " .. info.version
            if info.outdated then
                text, color = "Outdated", amber
                tip = tip .. ". Ask them to update to " .. board.version .. "."
            end
        end
        local full
        full, tip = describeLogSize(member.log, tip)
        if full then text, color = "Log full", amber end
        if info.share then
            text, color = info.share.label, info.share.ok and green or amber
            tip = tip .. "\nLast share: " .. info.share.label .. " (" .. ageText(GetTime() - info.share.at) .. ")"
        end
    end
    heading.syncText = tip
    heading.status:SetText(heading.collapsed and "" or text)
    heading.status:SetTextColor(unpack(color))
end

local function makeMemberHeading()
    local heading = CreateFrame("Button", nil, columns)
    fill(heading, "HIGHLIGHT", 1, 1, 1, .06)
    heading.name = label(heading)
    heading.name:SetPoint("TOP", 0, -4)
    heading.name:SetJustifyH("CENTER")
    heading.status = label(heading, nil, muted)
    heading.status:SetPoint("BOTTOM", 0, 4)
    heading.status:SetJustifyH("CENTER")
    -- Class-colored underline that continues as the column tint below.
    heading.line = heading:CreateTexture(nil, "ARTWORK")
    heading.line:SetHeight(2)
    heading.line:SetPoint("BOTTOMLEFT", 3, 0)
    heading.line:SetPoint("BOTTOMRIGHT", -3, 0)
    heading:SetScript("OnClick", function(self)
        if not self.member.unit then return end
        playerCollapsed[self.member.key] = not self.collapsed
        GameTooltip:Hide()
        board.render()
    end)
    heading:SetScript("OnEnter", function(self)
        local detail = self.syncText
        if self.member.unit then
            detail = detail .. "\nClick to " .. (self.collapsed and "expand" or "collapse") .. " this column"
        end
        tooltip(self, board.safeText(self.member.label), detail)
    end)
    heading:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return heading
end

for index = 1, 5 do memberHead[index] = makeMemberHeading() end

local doneColor = { .48, .66, .54 }

-- True when the player has already turned this quest in.
local function completedByMe(id)
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        return C_QuestLog.IsQuestFlaggedCompleted(id) == true
    end
    if IsQuestFlaggedCompleted then return IsQuestFlaggedCompleted(id) == true end
    return false
end

-- Wide columns spell out states; narrow ones fall back to symbols.
local WORD_WIDTH = 56

local function progress(quest, synced, cellWidth, completed)
    if not quest then
        if completed then return "Done", doneColor, "Already completed", "You have turned this quest in." end
        local words = cellWidth >= WORD_WIDTH
        if synced then
            return words and "Missing" or "—", words and amber or muted, "Not in log",
                "Not in this player's active quest log. They may already have completed it."
        end
        return words and "Unknown" or "?", muted, "Unknown", "No Party Board data for this quest."
    end
    local objectives = quest.objectives
    local lines, done = {}, 0
    for _, entry in ipairs(objectives) do
        if entry.done then done = done + 1 end
        lines[#lines + 1] = board.safeText(entry.text)
    end
    local detail = #lines > 0 and table.concat(lines, "\n") or nil
    local source = quest.native and " (game tooltip)" or ""
    if quest.ready then return "Turn in", green, "Ready to turn in", detail end
    if #objectives == 1 then
        local entry = objectives[1]
        if entry.count and entry.total and entry.total > 0 then
            return entry.count .. "/" .. entry.total, white, "Quest progress" .. source, detail
        end
    end
    if quest.native and #objectives > 1 then
        local counts = {}
        for _, entry in ipairs(objectives) do
            counts[#counts + 1] = entry.count .. "/" .. entry.total
        end
        local summary = table.concat(counts, "  ")
        if #summary * 6 <= cellWidth - 8 then return summary, white, "Quest progress" .. source, detail end
    end
    if #objectives > 0 then return done .. "/" .. #objectives, white, "Objectives complete" .. source, detail end
    return "Active", white, "In progress" .. source, detail
end

-- One-line party status for a quest row, e.g. "2/3 have  ·  1 ready  ·  1 missing".
local function summarize(total, have, ready, absent, unknown, doneMine)
    if ready == total then return "Everyone ready", green end
    local parts = { have == total and "Everyone has it" or (have .. "/" .. total .. " have") }
    if ready > 0 then parts[#parts + 1] = ready .. " ready" end
    if absent > 0 then parts[#parts + 1] = absent .. " missing" end
    if doneMine then parts[#parts + 1] = "you completed it" end
    if unknown > 0 then parts[#parts + 1] = unknown .. " unknown" end
    return table.concat(parts, "  ·  "), muted
end

local rows = {}
local function makeRow()
    local row = CreateFrame("Frame", nil, content)
    row:SetWidth(LIST)
    row.background = fill(row, "BACKGROUND", unpack(panel))
    rule(row, "BOTTOM", divider)
    row.quest = button(row, 190, QUEST_HEIGHT, "", white, function()
        -- Shift-click links the quest in chat, like the quest log does.
        if IsShiftKeyDown() and board.linkQuest(row.id, row.rawTitle, row.level) then return end
        if expanded == row.id then expanded = nil else expanded = row.id end
        board.render()
    end)
    row.quest:SetPoint("TOPLEFT")
    row.quest.text:ClearAllPoints()
    row.quest.text:SetPoint("LEFT", 22, 0)
    row.quest.text:SetPoint("RIGHT", -8, 0)
    -- Titles one step larger than everything else in the row, so they lead the eye.
    row.quest.text:SetFontObject("GameFontHighlight")
    row.quest.arrow = disclosure(row.quest, muted, "LEFT", 7)
    row.quest:SetScript("OnEnter", function(self) tooltip(self, row.title, "Click for objective details\nShift-click to link it in chat") end)
    row.quest:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Party summary under the title, e.g. "1 ready · 2 missing".
    row.summary = label(row.quest, nil, muted)
    row.summary:SetPoint("TOPLEFT", 22, -21)
    row.summary:SetPoint("TOPRIGHT", -8, -21)
    -- Shown in the action column when a quest can't be shared.
    row.note = label(row, nil, muted)
    row.note:SetJustifyH("CENTER")
    row.cells, row.tints = {}, {}
    for index = 1, 5 do
        -- Faint class-colored tint down the whole column, behind cells and details.
        local tint = row:CreateTexture(nil, "BACKGROUND", nil, 1)
        tint:SetColorTexture(1, 1, 1, 0)
        row.tints[index] = tint
        local cell = CreateFrame("Frame", nil, row)
        cell:EnableMouse(true)
        cell.badge = fill(cell, "BACKGROUND", .30, .62, .40, .16)
        cell.badge:ClearAllPoints()
        cell.badge:SetPoint("TOPLEFT", 2, -5)
        cell.badge:SetPoint("BOTTOMRIGHT", -4, 5)
        cell.text = label(cell)
        cell.text:SetPoint("CENTER")
        cell.text:SetJustifyH("CENTER")
        cell:SetScript("OnEnter", function(self) tooltip(self, self.status, self.detail) end)
        cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
        -- Turn in cells point a waypoint at the quest's turn-in NPC or object.
        -- Shift-click also posts the location to party chat.
        cell:SetScript("OnMouseUp", function(self, mouseButton)
            if mouseButton ~= "LeftButton" or not self.waypointId then return end
            local _, message = board.setTurnInWaypoint(self.waypointId)
            if IsShiftKeyDown() then
                local _, shared = board.shareTurnInLocation(self.waypointId, row.rawTitle)
                message = shared
            end
            showNotice(message)
        end)
        cell.objectives = label(row, nil, muted)
        cell.objectives:SetWordWrap(true)
        row.cells[index] = cell
    end
    row.action = actionButton(row, 72, 24, "", function()
        if not row.ask then
            local shared, reason = board.shareQuest(row.id)
            showNotice(shared and ("Shared " .. row.title .. " with your party") or reason)
            return
        end
        local entries = {}
        local id = row.id
        for _, member in ipairs(row.holders) do
            entries[#entries + 1] = { title = "Ask " .. board.safeText(member.label), action = function()
                if board.ask(member.key, id) then
                    showNotice("Asked " .. board.safeText(member.label) .. " to share")
                else
                    showNotice("Could not ask " .. board.safeText(member.label) .. " yet. Try again shortly")
                end
            end }
        end
        openMenu(row.action, entries)
    end)
    row.action:SetPoint("TOPRIGHT", -2, -3)
    row.detail = label(row, nil, muted)
    row.detail:SetPoint("TOPLEFT", 20, -QUEST_HEIGHT - 3)
    row.detail:SetWidth(LIST - 30)
    row.detail:SetWordWrap(true)
    return row
end

local function collect(members)
    local quests, results = {}, {}
    for _, member in ipairs(members) do
        for id, quest in pairs(member.log or {}) do
            local entry = quests[id] or { id = id, title = quest.title, sort = quest.title:lower(), readyCount = 0 }
            entry.level = entry.level or quest.level
            entry.zone = entry.zone or quest.zone
            if quest.ready then entry.readyCount = entry.readyCount + 1 end
            quests[id] = entry
        end
    end
    for id, entry in pairs(quests) do
        local external = board.questData(id)
        entry.level = entry.level or external.level
        entry.zone = entry.zone or external.zone or "Other quests"
        entry.finisher = external.finisher
        local missingPeer = false
        for index = 2, #members do
            local log = members[index].log
            if log and not log[id] then missingPeer = true end
        end
        local named = entry.sort:find(query, 1, true) or entry.zone:lower():find(query, 1, true)
        local own = members[1].log[id]
        if named and (filterIndex == 1 or (filterIndex == 2 and not own and not completedByMe(id))
            or (filterIndex == 3 and missingPeer) or (filterIndex == 4 and entry.readyCount > 0)
            or (filterIndex == 5 and own and own.ready)) then
            results[#results + 1] = entry
        end
    end
    local turnInsFirst = PartyBoardSettings and PartyBoardSettings.turnInsFirst
    table.sort(results, function(a, b)
        if a.zone ~= b.zone then
            if a.zone == "Other quests" then return false end
            if b.zone == "Other quests" then return true end
            return a.zone < b.zone
        end
        if turnInsFirst and (a.readyCount > 0) ~= (b.readyCount > 0) then return a.readyCount > 0 end
        if a.sort == b.sort then return a.id < b.id end
        return a.sort < b.sort
    end)
    return results
end

local sections = {}
local function isCollapsed(zone)
    if query ~= "" then return false end
    if zoneCollapsed[zone] ~= nil then return zoneCollapsed[zone] end
    return PartyBoardSettings and PartyBoardSettings.startCollapsed or false
end

local function section(index, zone, ready, offset)
    local group = sections[index]
    if not group then
        group = CreateFrame("Button", nil, content)
        group:SetScript("OnClick", function(self)
            if query ~= "" then return end
            zoneCollapsed[self.zone] = not isCollapsed(self.zone)
            board.render()
        end)
        fill(group, "HIGHLIGHT", 1, 1, 1, .05)
        group:SetSize(LIST, ZONE_HEIGHT)
        area(group, "BACKGROUND", surface)
        rule(group, "BOTTOM", divider)
        -- Accent stripe on the left edge marks the zone header.
        group.mark = group:CreateTexture(nil, "ARTWORK")
        group.mark:SetPoint("TOPLEFT")
        group.mark:SetPoint("BOTTOMLEFT")
        group.mark:SetWidth(2)
        group.arrow = disclosure(group, accent, "LEFT", 6)
        group.name = label(group, "GameFontNormal", white)
        group.name:SetPoint("LEFT", 22, 0)
        group.count = label(group, nil, green)
        group.count:SetPoint("RIGHT", -10, 0)
        sections[index] = group
    end
    group:SetWidth(LIST)
    group.name:SetWidth(LIST - 105)
    group:SetPoint("TOPLEFT", 0, -offset)
    group.zone = zone
    local open = not isCollapsed(zone)
    setDisclosure(group.arrow, open)
    -- Open zones get the accent; collapsed ones step back.
    group.name:SetTextColor(unpack(open and white or muted))
    group.arrow:SetVertexColor(unpack(open and accent or muted))
    group.mark:SetColorTexture(accent[1], accent[2], accent[3], open and .9 or .25)
    group.name:SetText(board.safeText(zone))
    group.count:SetText(ready > 0 and (ready .. " ready") or "")
    group:Show()
end

local hasUnsyncedPeers

function board.render(resetScroll)
    if not frame:IsShown() then return end
    popup:Hide()
    LIST = frame:GetWidth() - 50
    columns:SetWidth(LIST)
    content:SetWidth(LIST)
    local compact = frame:GetWidth() < 500
    local filterWidth = compact and 116 or 184
    filter:SetWidth(filterWidth)
    filter.text:SetText((compact and compactFilters or filters)[filterIndex])
    search:SetWidth(frame:GetWidth() - filterWidth - 35)
    local members = board.members()
    local entries = collect(members)
    local synced, requestEntries = 0, {}
    for _, member in ipairs(members) do
        if member.log then synced = synced + 1 end
    end
    hasUnsyncedPeers = synced < #members
    sync:SetText(#members == 1 and "Solo" or (synced .. "/" .. #members .. " synced"))
    refreshButton:SetShown(#members > 1)
    local actionWidth = #members == 1 and 0 or (compact and 56 or 78)
    local questWidth = math.floor(LIST * (#members == 1 and .73 or #members > 3 and .34 or .42))
    questWidth = math.min(questWidth, LIST - actionWidth - #members * 34)
    local collapsedCount = 0
    for _, member in ipairs(members) do
        if member.unit and playerCollapsed[member.key] then collapsedCount = collapsedCount + 1 end
    end
    local fullWidth = math.floor((LIST - questWidth - actionWidth - collapsedCount * 26) / (#members - collapsedCount))
    if fullWidth > MAX_CELL then
        fullWidth = MAX_CELL
        questWidth = LIST - actionWidth - collapsedCount * 26 - (#members - collapsedCount) * fullWidth
    end
    local cellLayouts, cellLeft = {}, questWidth
    local alignedDetails = LIST >= 535 and fullWidth >= 68
    for index, heading in ipairs(memberHead) do
        local member = members[index]
        heading:SetShown(member ~= nil)
        if member then
            local collapsed = member.unit ~= nil and playerCollapsed[member.key] == true
            local cellWidth = collapsed and 26 or fullWidth
            local _, class = UnitClass(member.unit or "player")
            local classColor = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
            local r, g, b = white[1], white[2], white[3]
            if classColor then r, g, b = classColor.r, classColor.g, classColor.b end
            cellLayouts[index] = { left = cellLeft, width = cellWidth, collapsed = collapsed, color = { r, g, b } }
            heading:ClearAllPoints()
            heading:SetPoint("TOPLEFT", cellLeft, 0)
            heading:SetSize(cellWidth, 33)
            heading.name:SetWidth(cellWidth - 4)
            heading.status:SetWidth(cellWidth - 4)
            heading.member, heading.collapsed = member, collapsed
            heading.name:SetTextColor(r, g, b)
            heading.line:SetColorTexture(r, g, b, .85)
            local leader = #members > 1 and UnitIsGroupLeader and UnitIsGroupLeader(member.unit or "player")
            local crown = leader and "|TInterface\\GroupFrame\\UI-Group-LeaderIcon:11:11:0:0|t " or ""
            heading.name:SetText(collapsed and "+" or (crown .. board.safeText(member.label)))
            updateHeadingStatus(heading)
            cellLeft = cellLeft + cellWidth
        end
    end
    -- Rows grow a second line with the party summary when there is room.
    local showSummary = not compact and #members > 1
    local baseHeight = showSummary and 38 or QUEST_HEIGHT
    local offset, sectionIndex, visible, previousZone, zoneReady = 0, 0, 0, nil, {}
    for _, entry in ipairs(entries) do
        zoneReady[entry.zone] = (zoneReady[entry.zone] or 0) + (entry.readyCount > 0 and 1 or 0)
    end
    for _, entry in ipairs(entries) do
        if entry.zone ~= previousZone then
            if previousZone then offset = offset + ZONE_GAP end
            previousZone, sectionIndex = entry.zone, sectionIndex + 1
            section(sectionIndex, entry.zone, zoneReady[entry.zone], offset)
            offset = offset + ZONE_HEIGHT
        end
        if not isCollapsed(entry.zone) then
            visible = visible + 1
            local row = rows[visible]
            if not row then row = makeRow(); rows[visible] = row end
            row.id, row.title, row.rawTitle, row.level, row.holders = entry.id, board.safeText(entry.title), entry.title, entry.level, {}
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -offset)
            row:SetWidth(LIST)
            row.detail:SetWidth(LIST - 30)
            row.detail:ClearAllPoints()
            row.detail:SetPoint("TOPLEFT", 20, -baseHeight - 3)
            row.quest:SetSize(questWidth, baseHeight)
            row.quest.text:ClearAllPoints()
            if showSummary then
                row.quest.text:SetPoint("TOPLEFT", 22, -7)
                row.quest.text:SetPoint("TOPRIGHT", -8, -7)
            else
                row.quest.text:SetPoint("LEFT", 22, 0)
                row.quest.text:SetPoint("RIGHT", -8, 0)
            end
            row.summary:SetShown(showSummary)
            row.action:ClearAllPoints()
            row.action:SetPoint("TOPRIGHT", -2, -math.floor((baseHeight - 24) / 2))
            local isExpanded = expanded == row.id
            local level = levelBadge(entry.id, entry.level)
            setDisclosure(row.quest.arrow, isExpanded)
            row.quest.text:SetText(level .. row.title)
            if isExpanded then
                shade(row.background, unpack(selectedRow))
            elseif visible % 2 == 0 then
                shade(row.background, unpack(stripe))
            else
                shade(row.background, unpack(panel))
            end
            local missing, details = false, {}
            local have, ready, absent, unknown, doneMine = 0, 0, 0, 0, false
            local detailHeight = 0
            local native = hasUnsyncedPeers and board.nativeProgress(row.id, members) or {}
            for slot, cell in ipairs(row.cells) do
                local member = members[slot]
                local layout = cellLayouts[slot]
                local tint = row.tints[slot]
                tint:SetShown(member ~= nil)
                if member then
                    tint:ClearAllPoints()
                    tint:SetPoint("TOPLEFT", layout.left, 0)
                    tint:SetPoint("BOTTOMLEFT", layout.left, 1)
                    tint:SetWidth(layout.width - 1)
                    tint:SetColorTexture(layout.color[1], layout.color[2], layout.color[3], .07)
                end
                cell:SetShown(member ~= nil and not layout.collapsed)
                local showObjectives = member ~= nil and isExpanded and alignedDetails and not layout.collapsed
                cell.objectives:SetShown(showObjectives)
                if member then
                    local cellWidth = layout.width
                    local quest = member.log and member.log[row.id]
                    local completed = slot == 1 and not quest and completedByMe(row.id)
                    local known = quest or native[member.key]
                    if known then
                        have = have + 1
                        if known.ready then ready = ready + 1 end
                    elseif completed then
                        doneMine = true
                    elseif member.log then
                        absent = absent + 1
                    else
                        unknown = unknown + 1
                    end
                    local value, color, status, detail = progress(known, member.log, cellWidth, completed)
                    cell:ClearAllPoints()
                    cell:SetPoint("TOPLEFT", layout.left, 0)
                    cell:SetSize(cellWidth, baseHeight)
                    cell.text:SetWidth(cellWidth - 4)
                    local isReady = known and known.ready or false
                    if isReady and cellWidth < 54 then value = "Ready"
                    elseif isReady and cellWidth >= 76 then value = READY_ICON .. value end
                    -- Turn-ins get a soft green wash and green text, not a solid block.
                    cell.badge:SetShown(isReady)
                    local emphasize = slot == 1 and (not PartyBoardSettings or PartyBoardSettings.highlightMine ~= false)
                    if emphasize then
                        shade(cell.badge, .30, .62, .40, .30)
                        if isReady then color = { .66, .95, .74 } end
                    else
                        shade(cell.badge, .30, .62, .40, .16)
                    end
                    cell.text:SetText(value)
                    cell.text:SetTextColor(unpack(color))
                    cell.status, cell.detail = status, detail
                    if quest and quest.ready and entry.finisher then
                        local destination = "Turn in to " .. board.safeText(entry.finisher)
                        cell.detail = detail and (destination .. "\n" .. detail) or destination
                    end
                    cell.waypointId = isReady and board.hasTurnInLocation(row.id) and row.id or nil
                    if cell.waypointId then
                        cell.detail = (cell.detail and (cell.detail .. "\n") or "") .. "|cff66ccffClick to set a waypoint|r"
                            .. (#members > 1 and "\n|cff66ccffShift-click to also share it in party chat|r" or "")
                    end
                    if slot > 1 and quest then row.holders[#row.holders + 1] = member end
                    if slot > 1 and member.log and not quest then missing = true end
                    if showObjectives then
                        cell.objectives:ClearAllPoints()
                        cell.objectives:SetPoint("TOPLEFT", layout.left + 5, -baseHeight - 3)
                        cell.objectives:SetWidth(cellWidth - 10)
                        cell.objectives:SetText(detail or status)
                        detailHeight = math.max(detailHeight, cell.objectives:GetStringHeight())
                    elseif isExpanded and not alignedDetails and not layout.collapsed then
                        details[#details + 1] = board.safeText(member.label) .. "  ·  " .. (detail and detail:gsub("\n", "  /  ") or status)
                    end
                end
            end
            if showSummary then
                local text, color = summarize(#members, have, ready, absent, unknown, doneMine)
                row.summary:SetText(text)
                row.summary:SetTextColor(unpack(color))
            end
            local own = members[1].log[row.id]
            row.ask = not own
            local canShare = not C_QuestLog or not C_QuestLog.IsPushableQuest or C_QuestLog.IsPushableQuest(row.id)
            row.action:SetWidth(math.max(44, actionWidth - 6))
            -- No point asking for a quest you have already completed.
            row.action:SetShown((own and missing and canShare) or (not own and #row.holders > 0 and not completedByMe(row.id)))
            row.action:SetText(row.ask and "Ask" or "Share")
            -- Say why there is no Share button instead of leaving the space empty.
            local unshareable = own and missing and not canShare and actionWidth >= 70
            row.note:SetShown(unshareable)
            if unshareable then
                row.note:ClearAllPoints()
                row.note:SetPoint("RIGHT", row, "TOPRIGHT", -2, -math.floor(baseHeight / 2))
                row.note:SetWidth(actionWidth - 4)
                row.note:SetText("Not shareable")
            end
            row.detail:SetWidth(alignedDetails and questWidth - 27 or LIST - 30)
            row.detail:SetShown(isExpanded and (not alignedDetails or entry.finisher ~= nil))
            if isExpanded and entry.finisher then
                table.insert(details, 1, "Turn in  ·  " .. board.safeText(entry.finisher))
            end
            row.detail:SetText(isExpanded and table.concat(details, "\n") or "")
            local height = isExpanded and baseHeight + 11 + math.max(detailHeight, row.detail:GetStringHeight()) or baseHeight
            row:SetHeight(height)
            offset = offset + height
            row:Show()
        end
    end
    for index = sectionIndex + 1, #sections do sections[index]:Hide() end
    for index = visible + 1, #rows do rows[index]:Hide() end
    empty:SetShown(#entries == 0)
    empty:SetText(query ~= "" and "No matching quests" or "No quests in this view")
    content:SetHeight(math.max(1, offset, scroll:GetHeight()))
    scroll:UpdateScrollChildRect()
    if resetScroll then scroll:SetVerticalScroll(0) end
    if scroll:GetVerticalScroll() > scroll:GetVerticalScrollRange() then
        scroll:SetVerticalScroll(scroll:GetVerticalScrollRange())
    end
    footer:SetWidth(frame:GetWidth() - 125)
    if footerNotice and GetTime() < footerNoticeUntil then
        footer:SetText(footerNotice)
    else
        footerNotice = nil
        -- The symbol legend only matters when columns are too narrow for words.
        footer:SetText(#entries .. (#entries == 1 and " quest" or " quests")
            .. (fullWidth < WORD_WIDTH and "  ·  — Not in log  ·  ? Unknown" or ""))
    end
    for sender, request in pairs(board.requests) do
        local quest = members[1].log[request.id]
        if quest and request.expires > GetTime() then
            requestEntries[#requestEntries + 1] = { title = board.safeText((request.name or sender):match("^[^-]+") or sender) .. " · " .. board.safeText(quest.title),
                action = function()
                    board.requests[sender] = nil
                    local shared, reason = board.shareQuest(request.id)
                    showNotice(shared and ("Shared " .. board.safeText(quest.title) .. " with your party") or reason)
                    board.render()
                end }
        end
    end
    notice:SetShown(#requestEntries > 0)
    if #requestEntries > 0 then footer:SetWidth(frame:GetWidth() - 229) end
    notice:SetScript("OnClick", function(self) openMenu(self, requestEntries) end)
end

local needsLayout, opacityElapsed, nativeElapsed, statusElapsed = false, 0, 0, 0
local function updateOpacity()
    local dim = not PartyBoardSettings or PartyBoardSettings.dimWhileMoving ~= false
    local interacting = movingWindow or resizingWindow or popup:IsShown()
        or frame:IsMouseOver() or search:HasFocus()
    local moving = GetUnitSpeed and GetUnitSpeed("player") > 0
    -- Window opacity setting, further dimmed while moving.
    local opacity = (PartyBoardSettings and tonumber(PartyBoardSettings.opacity) or 100) / 100
    local movingLevel = (PartyBoardSettings and tonumber(PartyBoardSettings.dimLevel) or 45) / 100
    frame:SetAlpha(opacity * (dim and moving and not interacting and movingLevel or 1))
end

frame:SetScript("OnSizeChanged", function() needsLayout = true end)
frame:SetScript("OnUpdate", function(_, elapsed)
    if footerNotice and GetTime() >= footerNoticeUntil then needsLayout = true end
    if needsLayout then
        needsLayout = false
        board.render()
    end
    nativeElapsed = nativeElapsed + elapsed
    if nativeElapsed >= 2 and hasUnsyncedPeers and not popup:IsShown() and not resizingWindow then
        nativeElapsed = 0
        board.render()
    end
    statusElapsed = statusElapsed + elapsed
    if statusElapsed >= 1 then
        statusElapsed = 0
        for _, heading in ipairs(memberHead) do updateHeadingStatus(heading) end
    end
    opacityElapsed = opacityElapsed + elapsed
    if opacityElapsed >= .08 then
        opacityElapsed = 0
        updateOpacity()
    end
end)
frame:SetScript("OnHide", function()
    finishResize()
    if movingWindow then
        movingWindow = nil
        frame:StopMovingOrSizing()
        rememberPosition()
    end
    popup:Hide()
    search:ClearFocus()
    frame:SetAlpha(1)
end)
SLASH_PARTYBOARD1 = "/pb"
SLASH_PARTYBOARD2 = "/partyboard"
function board.resetPosition()
    if PartyBoardSettings then PartyBoardSettings.x, PartyBoardSettings.y = nil, nil end
    frame:ClearAllPoints()
    frame:SetPoint("CENTER")
end

local function applyScale(scale)
    frame:SetScale(scale / 100)
    local saved = PartyBoardSettings
    frame:ClearAllPoints()
    if saved and type(saved.x) == "number" and type(saved.y) == "number" then
        frame:SetPoint("CENTER", UIParent, "CENTER", saved.x, saved.y)
    else
        frame:SetPoint("CENTER")
    end
end

function board.toggle()
    if frame:IsShown() then frame:Hide(); return end
    local saved = PartyBoardSettings
    if saved and type(saved.x) == "number" and type(saved.y) == "number" then
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", UIParent, "CENTER", saved.x, saved.y)
    end
    local default = saved and saved.defaultView or 1
    filterIndex = default == 0 and (saved.lastFilter or 1) or default
    if not filters[filterIndex] then filterIndex = 1 end
    zoneCollapsed = {}
    frame:Show()
    board.render(true)
    updateOpacity()
end

SlashCmdList.PARTYBOARD = function(command)
    local option = command:lower():match("^%s*(.-)%s*$")
    if option == "settings" then
        board.toggleSettings()
    elseif option == "reset" then
        board.resetPosition()
    elseif option == "debug" then
        board.syncStatus()
    elseif option == "pins" then
        board.printLocationSources()
    else
        board.toggle()
    end
end

local settings = CreateFrame("Frame", "PartyBoardOptions", UIParent, "BackdropTemplate")
settings:SetSize(316, 488)
settings:SetPoint("CENTER")
settings:SetFrameStrata("DIALOG")
settings:SetFrameLevel(frame:GetFrameLevel() + 45)
settings:SetClampedToScreen(true)
skin(settings, panel)
settings:EnableMouse(true)
settings:Hide()
tinsert(UISpecialFrames, settings:GetName())

local settingsHeader = CreateFrame("Frame", nil, settings)
settingsHeader:SetPoint("TOPLEFT", 1, -1)
settingsHeader:SetPoint("TOPRIGHT", -1, -1)
settingsHeader:SetHeight(30)
area(settingsHeader, "BACKGROUND", surface)
rule(settingsHeader, "BOTTOM", accentLine)
local optionsTitle = label(settingsHeader, "GameFontNormal", white)
optionsTitle:SetPoint("LEFT", 12, 0)
paint(function() optionsTitle:SetText("Party |cff" .. accentHex .. "Board|r settings") end)
local closeSettings = closeButton(settingsHeader, function() settings:Hide() end)
closeSettings:SetPoint("RIGHT", -6, 0)

local minimapButton = CreateFrame("Button", "PartyBoardMinimapButton", Minimap)
minimapButton:SetSize(32, 32)
minimapButton:SetFrameStrata("MEDIUM")
minimapButton:SetFrameLevel(Minimap:GetFrameLevel() + 8)
minimapButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
minimapButton:RegisterForDrag("LeftButton")
local icon = minimapButton:CreateTexture(nil, "ARTWORK")
icon:SetAllPoints()
icon:SetTexture(LOGO_TEXTURE)
minimapButton:SetHighlightTexture("Interface/Minimap/UI-Minimap-ZoomButton-Highlight")

local function placeButton()
    local angle = PartyBoardSettings and PartyBoardSettings.minimapAngle or math.rad(225)
    local radius = Minimap:GetWidth() / 2 + 3
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function option(text, offset, property, default, onChange)
    local check = CreateFrame("CheckButton", nil, settings, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", 10, offset)
    check:SetSize(24, 24)
    local caption = label(check)
    caption:SetPoint("LEFT", check, "RIGHT", 4, 0)
    caption:SetText(text)
    check:SetHitRectInsets(0, -190, 0, 0)
    local function current()
        local value = PartyBoardSettings and PartyBoardSettings[property]
        if value == nil then return default end
        return value
    end
    check:SetScript("OnShow", function(self) self:SetChecked(current()) end)
    check:SetScript("OnClick", function(self)
        PartyBoardSettings = PartyBoardSettings or {}
        PartyBoardSettings[property] = self:GetChecked() and true or false
        onChange(PartyBoardSettings[property])
    end)
end

option("Show minimap icon", -40, "showMinimap", true, function(shown) minimapButton:SetShown(shown) end)
option("Sort turn-ins first within each zone", -68, "turnInsFirst", false, function() board.render() end)
option("Dim board while moving", -96, "dimWhileMoving", true, updateOpacity)
option("Start with zones collapsed", -124, "startCollapsed", false, function()
    zoneCollapsed = {}
    board.render(true)
end)
option("Lock window position", -152, "lockPosition", false, function() end)
option("Highlight my turn-ins", -180, "highlightMine", true, function() board.render() end)
option("Sound when everyone is ready to turn in", -208, "readySound", true, function() end)

local function settingPicker(titleText, y, property, values, default, display, onChange)
    local titleLabel = label(settings)
    titleLabel:SetPoint("TOPLEFT", 14, y - 7)
    titleLabel:SetText(titleText)
    local control = CreateFrame("Frame", nil, settings)
    control:SetSize(174, 24)
    control:SetPoint("TOPRIGHT", -13, y)
    area(control, "BACKGROUND", inset)
    local valueLabel = label(control)
    valueLabel:SetPoint("CENTER")
    valueLabel:SetWidth(130)
    valueLabel:SetJustifyH("CENTER")
    local function read() return PartyBoardSettings and PartyBoardSettings[property] or default end
    local function update() valueLabel:SetText(display(read())) end
    local function step(direction)
        local selected = 1
        for index, value in ipairs(values) do if value == read() then selected = index; break end end
        PartyBoardSettings = PartyBoardSettings or {}
        PartyBoardSettings[property] = values[(selected - 1 + direction) % #values + 1]
        update()
        if onChange then onChange(read()) end
    end
    local previous = actionButton(control, 22, 24, "<", function() step(-1) end)
    previous:SetPoint("LEFT")
    local nextValue = actionButton(control, 22, 24, ">", function() step(1) end)
    nextValue:SetPoint("RIGHT")
    control:SetScript("OnShow", update)
    return update
end

settingPicker("Default view", -240, "defaultView", {1, 4, 5, 0}, 1,
    function(value) return value == 0 and "Last used" or filters[value] or filters[1] end)
local refreshScale = settingPicker("Window scale", -269, "scale", {80, 90, 100, 110, 120}, 100,
    function(value) return value .. "%" end, applyScale)

-- Style and texture dropdowns. Both recolor everything immediately.
local function repaint()
    for _, painter in ipairs(painters) do painter() end
    board.render()
end

local function applyTheme(key)
    loadTheme(key)
    repaint()
end

local function applyTexture(name)
    loadTexture(name)
    repaint()
end

local LIST_ROWS, LIST_ITEM = 10, 22
local openList

-- entries() returns { title, selected, preview (texture path or nil), action }.
-- Opens upward, scrolls with the mouse wheel when there are many entries.
local function settingDropdown(titleText, y, entries, current)
    local titleLabel = label(settings)
    titleLabel:SetPoint("TOPLEFT", 14, y - 7)
    titleLabel:SetText(titleText)
    local list = CreateFrame("Frame", nil, settings, "BackdropTemplate")
    local dropdown = button(settings, 174, 24, "", white, function()
        if list:IsShown() then list:Hide(); return end
        if openList then openList:Hide() end
        -- The settings window can move into the game's options, so recompute.
        list:SetFrameLevel(settings:GetFrameLevel() + 10)
        list.entries, list.offset = entries(), 0
        list:Refresh()
        list:Show()
        openList = list
    end, "BackdropTemplate")
    dropdown:SetPoint("TOPRIGHT", -13, y)
    skin(dropdown, inset)
    dropdown:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(accent)) end)
    dropdown:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(divider)) end)
    dropdown.text:ClearAllPoints()
    dropdown.text:SetPoint("LEFT", 9, 0)
    dropdown.text:SetPoint("RIGHT", -18, 0)
    setDisclosure(disclosure(dropdown, muted, "RIGHT", -5), false)
    local function update() dropdown.text:SetText(current()) end

    list:SetPoint("BOTTOMRIGHT", dropdown, "TOPRIGHT", 0, 2)
    list:SetWidth(214)
    list:SetFrameLevel(settings:GetFrameLevel() + 10)
    list:EnableMouse(true)
    list:EnableMouseWheel(true)
    skin(list, surface)
    list:Hide()
    list.items = {}
    function list:Refresh()
        local shown = math.min(LIST_ROWS, #self.entries)
        self:SetHeight(shown * LIST_ITEM + 6)
        for index = 1, LIST_ROWS do
            local item = self.items[index]
            local entry = index <= shown and self.entries[index + self.offset]
            if not item and entry then
                item = button(self, 208, LIST_ITEM, "", white, function(clicked)
                    list:Hide()
                    clicked.entry.action()
                    update()
                end)
                item.text:ClearAllPoints()
                item.text:SetPoint("LEFT", 8, 0)
                item.text:SetPoint("RIGHT", -64, 0)
                item.preview = item:CreateTexture(nil, "ARTWORK")
                item.preview:SetSize(50, 12)
                item.preview:SetPoint("RIGHT", -8, 0)
                item:SetPoint("TOPLEFT", 3, -3 - (index - 1) * LIST_ITEM)
                self.items[index] = item
            end
            if item then
                item.entry = entry or nil
                item:SetShown(entry and true or false)
                if entry then
                    item.text:SetText(entry.title)
                    item.text:SetTextColor(unpack(entry.selected and accent or white))
                    item.preview:SetShown(entry.preview ~= nil)
                    if entry.preview then
                        item.preview:SetTexture(entry.preview)
                        item.preview:SetVertexColor(accent[1], accent[2], accent[3], 1)
                    end
                end
            end
        end
    end
    list:SetScript("OnMouseWheel", function(self, delta)
        self.offset = math.max(0, math.min(#self.entries - LIST_ROWS, self.offset - delta))
        self:Refresh()
    end)
    list:SetScript("OnHide", function(self) if openList == self then openList = nil end end)
    settings:HookScript("OnShow", update)
    settings:HookScript("OnHide", function() list:Hide() end)
    return update
end

settingDropdown("Style", -298, function()
    local entries = {}
    for _, theme in ipairs(THEMES) do
        entries[#entries + 1] = { title = theme.name, selected = theme == currentTheme, action = function()
            PartyBoardSettings = PartyBoardSettings or {}
            PartyBoardSettings.style = theme.key
            applyTheme(theme.key)
        end }
    end
    return entries
end, function() return currentTheme.name .. (currentTheme.accent and "" or "  ·  class color") end)

settingDropdown("Texture", -327, function()
    local entries = {}
    for _, choice in ipairs(textureChoices()) do
        entries[#entries + 1] = { title = choice.name, selected = choice.name == barTextureName,
            preview = choice.path, action = function()
                PartyBoardSettings = PartyBoardSettings or {}
                PartyBoardSettings.texture = choice.name
                applyTexture(choice.name)
            end }
    end
    return entries
end, function() return barTextureName end)

settingDropdown("Waypoints", -356, function()
    local entries = {}
    for _, mode in ipairs(board.waypointModes) do
        local missing = mode.available and not mode.available()
        entries[#entries + 1] = { title = mode.name .. (missing and "  (not available)" or ""),
            selected = mode == board.waypointMode(), action = function()
                PartyBoardSettings = PartyBoardSettings or {}
                PartyBoardSettings.waypoints = mode.key
            end }
    end
    return entries
end, function() return board.waypointMode().name end)

local refreshOpacity = settingPicker("Window opacity", -385, "opacity", {100, 90, 80, 70, 60, 50, 40}, 100,
    function(value) return value .. "%" end, updateOpacity)
-- How far the board fades while you move (Dim board while moving).
local refreshDim = settingPicker("Moving opacity", -414, "dimLevel", {80, 60, 45, 30, 20}, 45,
    function(value) return value .. "%" end, updateOpacity)

local reset = actionButton(settings, 115, 25, "Reset layout", function()
    board.resetPosition()
    frame:SetSize(WIDTH, HEIGHT)
    if PartyBoardSettings then
        PartyBoardSettings.minimapAngle = nil
        PartyBoardSettings.width, PartyBoardSettings.height, PartyBoardSettings.scale = nil, nil, nil
        PartyBoardSettings.opacity, PartyBoardSettings.dimLevel = nil, nil
    end
    applyScale(100)
    refreshScale()
    refreshOpacity()
    refreshDim()
    updateOpacity()
    placeButton()
end)
reset:SetPoint("BOTTOMLEFT", 13, 13)

function board.toggleSettings()
    if settings.embedded then return end
    settings:SetShown(not settings:IsShown())
end

-- Key bindings (Bindings.xml): Key Bindings > Party Board.
BINDING_NAME_PARTYBOARD_TOGGLE = "Party Board: Show or hide the board"
BINDING_NAME_PARTYBOARD_SETTINGS = "Party Board: Settings"
function PartyBoard_Toggle() board.toggle() end
function PartyBoard_ToggleSettings() board.toggleSettings() end

-- Puts a quest link into the open chat box, or opens one with it.
function board.linkQuest(id, title, level)
    local link
    if type(GetQuestLink) == "function" then
        local ok, value = pcall(GetQuestLink, id)
        -- Only trust it if it is this quest's link.
        if ok and type(value) == "string" and value:find("quest:" .. id .. ":", 1, true) then link = value end
    end
    if not link then
        local name = tostring(title or ("Quest " .. id)):gsub("|", "")
        link = ("|cffffff00|Hquest:%d:%d|h[%s]|h|r"):format(id, tonumber(level) or -1, name)
    end
    local insert = _G.ChatEdit_InsertLink or (_G.ChatFrameUtil and _G.ChatFrameUtil.InsertLink)
    if insert and insert(link) then return true end
    local open = _G.ChatFrame_OpenChat or (_G.ChatFrameUtil and _G.ChatFrameUtil.OpenChat)
    if open then open(link); return true end
    return false
end

-- "Everyone ready": a sound and a message when every synced party member can
-- turn in the same quest. Runs with the board closed too. The first check
-- after login or a party change only records the state, so it doesn't sound
-- for quests that were already ready.
local readyWatch = CreateFrame("Frame")
local everyoneReady, watchElapsed, watchParty = {}, 0, nil
readyWatch:SetScript("OnUpdate", function(_, elapsed)
    watchElapsed = watchElapsed + elapsed
    if watchElapsed < 1 then return end
    watchElapsed = 0
    local members = board.members()
    local keys, current = {}, {}
    for index, member in ipairs(members) do keys[index] = member.key end
    local party = table.concat(keys, ",")
    if #members > 1 then
        for id, quest in pairs(members[1].log or {}) do
            if quest.ready then
                local all = true
                for index = 2, #members do
                    local log = members[index].log
                    local theirs = log and log[id]
                    if not (theirs and theirs.ready) then all = false; break end
                end
                if all then current[id] = quest.title end
            end
        end
    end
    local enabled = not PartyBoardSettings or PartyBoardSettings.readySound ~= false
    if enabled and party == watchParty then
        for id, questTitle in pairs(current) do
            if not everyoneReady[id] then
                local message = "Everyone is ready to turn in " .. board.safeText(questTitle)
                if PlaySound and SOUNDKIT then
                    PlaySound(SOUNDKIT.READY_CHECK or SOUNDKIT.IG_QUEST_LIST_COMPLETE or 8960)
                end
                if frame:IsShown() then showNotice(message) else print("|cffebba71Party Board|r  " .. message) end
                break
            end
        end
    end
    everyoneReady, watchParty = current, party
end)

-- Party Board page in the game's Options > AddOns. It hosts the same settings
-- window, moved in while the page is open and returned when it closes.
local optionsPanel = CreateFrame("Frame")
optionsPanel.name = "Party Board"
optionsPanel:Hide()

local function removeSpecialFrame(name)
    for index = #UISpecialFrames, 1, -1 do
        if UISpecialFrames[index] == name then tremove(UISpecialFrames, index) end
    end
end

optionsPanel:SetScript("OnShow", function(self)
    -- Escape should close the options page, not just the embedded window.
    removeSpecialFrame(settings:GetName())
    settings.embedded = true
    settings:SetParent(self)
    settings:SetFrameStrata(self:GetFrameStrata())
    settings:SetFrameLevel(self:GetFrameLevel() + 2)
    settings:ClearAllPoints()
    settings:SetPoint("TOPLEFT", 10, -10)
    closeSettings:Hide()
    settings:Hide()
    settings:Show()
end)

optionsPanel:SetScript("OnHide", function()
    if not settings.embedded then return end
    settings.embedded = nil
    settings:Hide()
    settings:SetParent(UIParent)
    settings:SetFrameStrata("DIALOG")
    settings:SetFrameLevel(frame:GetFrameLevel() + 45)
    settings:ClearAllPoints()
    settings:SetPoint("CENTER")
    closeSettings:Show()
    tinsert(UISpecialFrames, settings:GetName())
end)

-- Options > AddOns > Party Board. Where the game has its settings list
-- (Settings.RegisterVerticalLayoutCategory), the page is built from the game's
-- own rows: checkboxes, dropdowns, sliders, section headers, and its Defaults
-- button. Every row reads and writes PartyBoardSettings, the same values the
-- board's own settings window uses. Older clients get the board's window
-- embedded in a page instead.
local function nativeSettingsAvailable()
    return Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterProxySetting
        and Settings.CreateCheckbox and Settings.CreateDropdown and Settings.CreateSlider
        and Settings.CreateSliderOptions and Settings.CreateControlTextContainer
        and Settings.RegisterAddOnCategory and Settings.VarType and true or false
end

local function registerNativeSettings()
    local category, layout = Settings.RegisterVerticalLayoutCategory("Party Board")
    local function saved(key, default)
        local value = PartyBoardSettings and PartyBoardSettings[key]
        if value == nil then return default end
        return value
    end
    local function save(key, value)
        PartyBoardSettings = PartyBoardSettings or {}
        PartyBoardSettings[key] = value
    end
    local function setting(key, varType, label, default, onChange)
        return Settings.RegisterProxySetting(category, "PARTYBOARD_" .. key:upper(), varType, label, default,
            function() return saved(key, default) end,
            function(value)
                save(key, value)
                if onChange then onChange(value) end
            end)
    end
    local function header(text)
        if layout and CreateSettingsListSectionHeaderInitializer then
            layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text))
        end
    end
    local function checkbox(key, label, default, tooltip, onChange)
        Settings.CreateCheckbox(category, setting(key, Settings.VarType.Boolean, label, default, onChange), tooltip)
    end
    local function dropdown(key, varType, label, default, options, tooltip, onChange)
        Settings.CreateDropdown(category, setting(key, varType, label, default, onChange), function()
            local container = Settings.CreateControlTextContainer()
            for _, option in ipairs(options()) do container:Add(option[1], option[2]) end
            return container:GetData()
        end, tooltip)
    end
    local function slider(key, label, default, low, high, step, tooltip, onChange)
        local options = Settings.CreateSliderOptions(low, high, step)
        if options.SetLabelFormatter and MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Label then
            options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value)
                return math.floor(value + .5) .. "%"
            end)
        end
        Settings.CreateSlider(category, setting(key, Settings.VarType.Number, label, default, onChange), options, tooltip)
    end
    local Number, String = Settings.VarType.Number, Settings.VarType.String

    header("Board")
    dropdown("defaultView", Number, "Default view", 1, function()
        return { { 1, filters[1] }, { 4, filters[4] }, { 5, filters[5] }, { 0, "Last used" } }
    end, "The view the board opens with.")
    checkbox("turnInsFirst", "Sort turn-ins first within each zone", false,
        "List quests someone can turn in at the top of each zone.", function() board.render() end)
    checkbox("startCollapsed", "Start with zones collapsed", false,
        "Open the board with every zone collapsed.", function()
            zoneCollapsed = {}
            board.render(true)
        end)
    checkbox("highlightMine", "Highlight my turn-ins", true,
        "Make your own Turn in cells brighter than your teammates'.", function() board.render() end)
    checkbox("readySound", "Sound when everyone is ready to turn in", true,
        "Play the ready-check sound when every party member can turn in the same quest.")
    checkbox("showMinimap", "Show minimap icon", true, nil, function(shown) minimapButton:SetShown(shown) end)
    checkbox("lockPosition", "Lock window position", false, "Stop the board from being dragged.")

    header("Appearance")
    dropdown("style", String, "Style", "dark", function()
        local list = {}
        for _, theme in ipairs(THEMES) do
            list[#list + 1] = { theme.key, theme.name .. (theme.accent and "" or " (class color)") }
        end
        return list
    end, "Colors of the board and its settings window.", applyTheme)
    dropdown("texture", String, "Texture", "Flat", function()
        local list = {}
        for _, choice in ipairs(textureChoices()) do list[#list + 1] = { choice.name, choice.name } end
        return list
    end, "Bar texture for rows, headers and buttons. LibSharedMedia textures appear when another addon provides them.",
        applyTexture)
    slider("scale", "Window scale", 100, 80, 120, 10, nil, applyScale)
    slider("opacity", "Window opacity", 100, 40, 100, 10, "How see-through the board is.", updateOpacity)
    checkbox("dimWhileMoving", "Dim board while moving", true,
        "Fade the board while your character moves. Hover over it or stop moving to bring it back.", updateOpacity)
    slider("dimLevel", "Moving opacity", 45, 20, 80, 5, "How far the board fades while you move.", updateOpacity)

    header("Turn-in waypoints")
    dropdown("waypoints", String, "Waypoints", "auto", function()
        local list = {}
        for _, mode in ipairs(board.waypointModes) do
            local missing = mode.available and not mode.available()
            list[#list + 1] = { mode.key, mode.name .. (missing and " (not available)" or "") }
        end
        return list
    end, "Where a click on a Turn in cell points you. The map pin is the game's own waypoint, which the game's arrow and EllesmereUI's arrow follow.")

    if layout and CreateSettingsButtonInitializer then
        layout:AddInitializer(CreateSettingsButtonInitializer("Window layout", "Reset layout",
            function() reset:Click() end, "Center the board and restore its default size, scale and opacity.", false))
    end
    Settings.RegisterAddOnCategory(category)
end

local registration = CreateFrame("Frame")
registration:RegisterEvent("PLAYER_LOGIN")
registration:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    if nativeSettingsAvailable() and pcall(registerNativeSettings) then return end
    pcall(function()
        if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
            Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(optionsPanel, optionsPanel.name))
        elseif InterfaceOptions_AddCategory then
            InterfaceOptions_AddCategory(optionsPanel)
        end
    end)
end)

minimapButton:SetScript("OnClick", function(_, mouseButton)
    if mouseButton == "RightButton" then board.toggleSettings() else board.toggle() end
end)
minimapButton:SetScript("OnEnter", function(self)
    tooltip(self, "Party Board", "Left click · Show or hide\nRight click · Settings\nDrag · Move icon")
end)
minimapButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
minimapButton:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
        local x, y = GetCursorPosition()
        local centerX, centerY = Minimap:GetCenter()
        if not centerX then return end
        local scale = Minimap:GetEffectiveScale()
        PartyBoardSettings = PartyBoardSettings or {}
        PartyBoardSettings.minimapAngle = math.atan2(y / scale - centerY, x / scale - centerX)
        placeButton()
    end)
end)
minimapButton:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

local minimapEvents = CreateFrame("Frame")
minimapEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
local restoredSize
minimapEvents:SetScript("OnEvent", function()
    if not restoredSize then
        restoredSize = true
        local saved = PartyBoardSettings
        loadTexture(saved and saved.texture or "Flat")
        applyTheme(saved and saved.style or "dark")
        applyScale(saved and tonumber(saved.scale) or 100)
        if saved and type(saved.width) == "number" and type(saved.height) == "number" then
            frame:SetSize(math.max(MIN_WIDTH, math.min(MAX_WIDTH, saved.width)),
                math.max(MIN_HEIGHT, math.min(MAX_HEIGHT, saved.height)))
        end
    end
    placeButton()
    minimapButton:SetShown(not PartyBoardSettings or PartyBoardSettings.showMinimap ~= false)
end)

local levelEvents = CreateFrame("Frame")
levelEvents:RegisterEvent("PLAYER_LEVEL_UP")
levelEvents:SetScript("OnEvent", function() needsLayout = true end)
