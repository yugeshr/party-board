local _, board = ...
local reader

local function readable(value)
    return not issecretvalue or not issecretvalue(value)
end

local function clean(text)
    if not readable(text) or type(text) ~= "string" then return "" end
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        :gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", "")
        :match("^%s*(.-)%s*$"))
end

local function parse(lines, names, progress)
    local current
    for _, line in ipairs(lines) do
        if readable(line) and type(line) == "table" then
            local right = clean(line.rightText)
            local left = line.leftText
            if not readable(left) or type(left) ~= "string" then left = "" end
            for part in (left .. "\n"):gmatch("(.-)\n") do
                local text = clean(part)
                local member = names[(text:gsub(":%s*$", ""))]
                if member then
                    current = nil
                    if not member.log then
                        current = { objectives = {}, native = true }
                        local previous = progress[member.key]
                        if not previous or #previous.objectives == 0 then progress[member.key] = current end
                    end
                elseif current then
                    local count, total = (text .. " " .. right):match("(%d+)%s*/%s*(%d+)")
                    if count and tonumber(total) > 0 then
                        count, total = tonumber(count), tonumber(total)
                        current.objectives[#current.objectives + 1] = {
                            text = right == "" and text or (text .. " " .. right),
                            count = count, total = total, done = count >= total,
                        }
                        right = ""
                    elseif text ~= "" then
                        current = nil
                    end
                end
            end
        end
    end
end

-- The tooltip widget can resolve display text that is missing from the raw lines.
local function renderedLines(id)
    if not reader then
        reader = CreateFrame("GameTooltip", "PartyBoardProgressReader", UIParent, "GameTooltipTemplate")
        reader:SetAlpha(0)
        reader:EnableMouse(false)
    end
    if type(reader.SetQuestPartyProgress) ~= "function" then return {} end
    reader:SetOwner(UIParent, "ANCHOR_NONE")
    reader:ClearLines()
    local ok = pcall(reader.SetQuestPartyProgress, reader, id, true, true)
    local lines = {}
    if ok then
        for index = 1, reader:NumLines() do
            local left = _G["PartyBoardProgressReaderTextLeft" .. index]
            local right = _G["PartyBoardProgressReaderTextRight" .. index]
            lines[index] = { leftText = left and left:GetText(), rightText = right and right:GetText() }
        end
    end
    reader:Hide()
    return lines
end

function board.nativeProgress(id, members)
    local names, progress = {}, {}
    for index = 2, #members do
        local member = members[index]
        if names[member.label] == nil then names[member.label] = member else names[member.label] = false end
        names[member.key] = member
    end
    if C_TooltipInfo and C_TooltipInfo.GetQuestPartyProgress then
        local ok, data = pcall(C_TooltipInfo.GetQuestPartyProgress, id, true, true)
        if ok and readable(data) and type(data) == "table" and readable(data.lines) and type(data.lines) == "table" then
            parse(data.lines, names, progress)
        end
    end
    for index = 2, #members do
        local member = members[index]
        local entry = progress[member.key]
        if not member.log and (not entry or #entry.objectives == 0) then
            parse(renderedLines(id), names, progress)
            break
        end
    end
    if C_QuestLog and C_QuestLog.IsUnitOnQuest then
        for index = 2, #members do
            local member = members[index]
            if not member.log and not progress[member.key] and member.unit then
                local ok, present = pcall(C_QuestLog.IsUnitOnQuest, member.unit, id)
                if ok and readable(present) and present == true then
                    progress[member.key] = { objectives = {}, native = true }
                end
            end
        end
    end
    return progress
end
