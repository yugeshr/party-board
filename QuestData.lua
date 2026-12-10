local _, board = ...
local cache = {}

local function get(entity, id, field)
    if not entity or type(entity.Get) ~= "function" then return end
    local ok, value = pcall(entity.Get, id, field)
    if ok then return value end
end

local function names(ids, entity, results, seen)
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
        local name = get(entity, id, "name")
        if type(name) == "string" and name ~= "" and not seen[name] then
            seen[name] = true
            results[#results + 1] = name
        end
    end
end

function board.questData(id)
    if cache[id] then return cache[id] end
    local db = LibQuestieDB
    if not db or not db.Quest then return {} end
    local level = tonumber(get(db.Quest, id, "questLevel"))
    local area = tonumber(get(db.Quest, id, "zoneOrSort"))
    local zone = area and area > 0 and C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
    local finishers = get(db.Quest, id, "finishedBy")
    local results, seen = {}, {}
    if type(finishers) == "table" then
        names(finishers[1], db.Npc, results, seen)
        names(finishers[2], db.Object, results, seen)
    end
    local data = {
        level = level and level > 0 and level or nil,
        zone = type(zone) == "string" and zone ~= "" and zone or nil,
        finisher = #results > 0 and table.concat(results, ", ") or nil,
    }
    if data.level or data.zone or data.finisher then cache[id] = data end
    return data
end

-- Turn-in waypoints -----------------------------------------------------------

-- QuestieDB stores spawns by zone (area) ID with 0-100 coordinates; waypoints
-- need the game's map ID. QuestieDB ships the conversion table through its
-- support API, either as a table or as Lua table source.
local areaMaps

-- QuestieDB keeps some tables as Lua table source. Data only: evaluated with no
-- access to globals.
local function decodeTable(source)
    if type(source) == "table" then return source end
    if type(source) ~= "string" or #source > 2000000 or not loadstring then return end
    local fn = loadstring(source) or loadstring("return " .. source)
    if not fn then return end
    if setfenv then setfenv(fn, {}) end
    local ok, value = pcall(fn)
    if ok and type(value) == "table" then return value end
end

local function readAreaMaps(db)
    if areaMaps ~= nil then return areaMaps or nil end
    areaMaps = false
    if not (db.Support and type(db.Support.Get) == "function") then return end
    local ok, support = pcall(db.Support.Get, "ZoneDB")
    local private = ok and type(support) == "table" and type(support.private) == "table" and support.private
    local base = private and decodeTable(private.areaIdToUiMapId)
    if base then
        -- Merge QuestieDB's corrections over the base table.
        local merged = {}
        for area, mapID in pairs(base) do merged[area] = mapID end
        for area, mapID in pairs(decodeTable(private.areaIdToUiMapIdOverride) or {}) do merged[area] = mapID end
        areaMaps = merged
    end
    return areaMaps or nil
end

local function validPoint(x, y)
    return type(x) == "number" and type(y) == "number" and x >= 0 and x <= 100 and y >= 0 and y <= 100
end

-- Adds every spawn of the given NPCs or objects. spawnsOf(id) returns
-- { [areaID] = { { x, y }, ... } } with 0-100 coordinates; mapOf(areaID) a map ID.
local function addSpawns(list, ids, spawnsOf, nameOf, mapOf, source)
    for _, finisher in ipairs(type(ids) == "table" and ids or {}) do
        local name = nameOf(finisher)
        local spawns = spawnsOf(finisher)
        for area, points in pairs(type(spawns) == "table" and spawns or {}) do
            local mapID = tonumber(mapOf(area))
            for _, point in ipairs(mapID and type(points) == "table" and points or {}) do
                local x, y = type(point) == "table" and point[1], type(point) == "table" and point[2]
                if validPoint(x, y) then
                    list[#list + 1] = { mapID = mapID, x = x / 100, y = y / 100, source = source,
                        name = type(name) == "string" and name ~= "" and name or nil }
                end
            end
        end
    end
end

-- Source 1: the standalone QuestieDB library.
local function fromQuestieDB(id)
    local db = LibQuestieDB
    if not db or not db.Quest then return {} end
    local maps = readAreaMaps(db)
    local finishers = get(db.Quest, id, "finishedBy")
    local list = {}
    if maps and type(finishers) == "table" then
        for slot, entity in ipairs({ db.Npc, db.Object }) do
            addSpawns(list, finishers[slot],
                function(finisher) return get(entity, finisher, "spawns") end,
                function(finisher) return get(entity, finisher, "name") end,
                function(area) return maps[area] end, "QuestieDB")
        end
    end
    return list
end

-- Source 2: the full Questie addon's own database. Internal API, so every call
-- is guarded; a Questie update that changes it just turns this source off.
local function questieModules()
    local loader = _G.QuestieLoader
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return end
    local ok, db = pcall(loader.ImportModule, loader, "QuestieDB")
    if not ok or type(db) ~= "table" or type(db.QueryQuestSingle) ~= "function" then return end
    local found, zones = pcall(loader.ImportModule, loader, "ZoneDB")
    if not found or type(zones) ~= "table" or type(zones.GetUiMapIdByAreaId) ~= "function" then return end
    return db, zones
end

local function query(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, value = pcall(fn, ...)
    if ok then return value end
end

local function fromQuestie(id)
    local db, zones = questieModules()
    if not db then return {} end
    local finishers = query(db.QueryQuestSingle, id, "finishedBy")
    local list = {}
    if type(finishers) ~= "table" then return list end
    local function mapOf(area)
        local mapID = query(zones.GetUiMapIdByAreaId, zones, area)
        if type(mapID) ~= "number" then mapID = query(zones.GetUiMapIdByAreaId, area) end
        return mapID
    end
    for slot, single in ipairs({ db.QueryNPCSingle, db.QueryObjectSingle }) do
        addSpawns(list, finishers[slot],
            function(finisher) return query(single, finisher, "spawns") end,
            function(finisher) return query(single, finisher, "name") end,
            mapOf, "Questie")
    end
    return list
end

-- Source 3: the game's own quest pins. Only for quests in your log that are
-- complete, because before that the game points at objectives instead.
local function fromGame(id)
    local log = C_QuestLog
    if not (log and log.GetLogIndexForQuestID and log.GetLogIndexForQuestID(id)) then return {} end
    if not (log.IsComplete and query(log.IsComplete, id)) then return {} end
    local name = board.questData(id).finisher
    if log.GetNextWaypoint then
        local ok, mapID, x, y = pcall(log.GetNextWaypoint, id)
        if ok and type(mapID) == "number" and type(x) == "number" and type(y) == "number" then
            return { { mapID = mapID, x = x, y = y, name = name, source = "game" } }
        end
    end
    if not (log.GetQuestsOnMap and C_Map and C_Map.GetBestMapForUnit) then return {} end
    -- The game only lists a map's own quests, so check your zone, then every
    -- zone on your continent.
    local playerMap = C_Map.GetBestMapForUnit("player")
    local maps, seen = {}, {}
    local function add(mapID)
        if type(mapID) == "number" and not seen[mapID] then seen[mapID] = true; maps[#maps + 1] = mapID end
    end
    add(playerMap)
    local info = playerMap and C_Map.GetMapInfo and C_Map.GetMapInfo(playerMap)
    local continentType = Enum and Enum.UIMapType and Enum.UIMapType.Continent or 2
    local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
    while info and info.mapType and info.mapType > continentType and info.parentMapID and info.parentMapID > 0 do
        info = C_Map.GetMapInfo(info.parentMapID)
    end
    if info and info.mapType == continentType and C_Map.GetMapChildrenInfo then
        for _, child in ipairs(query(C_Map.GetMapChildrenInfo, info.mapID, zoneType, true) or {}) do
            add(type(child) == "table" and child.mapID)
        end
    end
    for _, mapID in ipairs(maps) do
        for _, quest in ipairs(query(log.GetQuestsOnMap, mapID) or {}) do
            if type(quest) == "table" and quest.questID == id and not quest.isMapIndicatorQuest
                and type(quest.x) == "number" and type(quest.y) == "number" then
                return { { mapID = mapID, x = quest.x, y = quest.y, name = name, source = "game" } }
            end
        end
    end
    return {}
end

local locationCache, gameCache = {}, {}
local MISS_RETRY, GAME_REFRESH = 30, 5

-- The game's pins move with your quest state, so they are only kept briefly.
local function cachedGame(id)
    local now = GetTime()
    local cached = gameCache[id]
    if not cached or now - cached.at >= GAME_REFRESH then
        cached = { list = fromGame(id), at = now }
        gameCache[id] = cached
    end
    return cached.list
end

-- Every known spot where the quest can be turned in: { mapID, x, y, name, source }
-- with x and y from 0 to 1. Database results are cached; misses retry after a
-- while because Questie builds its database after login.
local function turnInLocations(id)
    local cached = locationCache[id]
    if not cached or (#cached.list == 0 and GetTime() - cached.at >= MISS_RETRY) then
        local list = fromQuestieDB(id)
        if #list == 0 then list = fromQuestie(id) end
        cached = { list = list, at = GetTime() }
        locationCache[id] = cached
    end
    if #cached.list > 0 then return cached.list end
    return cachedGame(id)
end

function board.hasTurnInLocation(id)
    return #turnInLocations(id) > 0
end

-- /pb pins: which location sources this client offers, and what your own
-- ready quests resolve to.
function board.printLocationSources()
    local function yes(value) return value and "|cff66dd66yes|r" or "|cffff6666no|r" end
    local db = LibQuestieDB
    local log, map = C_QuestLog or {}, C_Map or {}
    print("|cffebba71Party Board|r turn-in location sources")
    print("  QuestieDB addon: " .. yes(db and db.Quest) .. "   zone table: " .. yes(db and db.Quest and readAreaMaps(db)))
    print("  Questie addon database: " .. yes(questieModules()))
    print("  Game quest pins: next waypoint " .. yes(log.GetNextWaypoint) .. "   quests on map " .. yes(log.GetQuestsOnMap))
    print("  Arrows: TomTom " .. yes(type(_G.TomTom) == "table") .. "   map pin " .. yes(map.SetUserWaypoint)
        .. "   map pin link " .. yes(map.GetUserWaypointHyperlink))
    print("  Waypoints setting: " .. (board.waypointMode and board.waypointMode().name or "Automatic"))
    local own = board.members and board.members()[1]
    local ready = 0
    for id, quest in pairs(own and own.log or {}) do
        if quest.ready then
            ready = ready + 1
            local list = turnInLocations(id)
            local first = list[1]
            print("  " .. board.safeText(quest.title) .. ": " .. (first and ("%s, %d spot(s), map %d at %.1f, %.1f"):format(
                first.source, #list, first.mapID, first.x * 100, first.y * 100) or "|cffff6666no location|r"))
        end
    end
    if ready == 0 then print("  No quests ready to turn in right now.") end
end

-- Prefers the closest spot on the player's current map, otherwise the first one.
local function bestLocation(id)
    local list = turnInLocations(id)
    if #list == 0 then return end
    local playerMap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local position = playerMap and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(playerMap, "player")
    local px, py
    if position then px, py = position:GetXY() end
    local best, bestDistance
    for _, location in ipairs(list) do
        if location.mapID == playerMap then
            local distance = px and ((location.x - px) ^ 2 + (location.y - py) ^ 2) or 0
            if not bestDistance or distance < bestDistance then best, bestDistance = location, distance end
        end
    end
    return best or list[1]
end

local lastWaypoint

-- Points the player at the quest's turn-in NPC or object. Uses TomTom when it is
-- installed, otherwise the game's own map waypoint. Replaces the previous
-- Party Board waypoint so only one is active. Returns success and a message.
local function tomTomAvailable()
    local tomTom = _G.TomTom
    return type(tomTom) == "table" and type(tomTom.AddWaypoint) == "function"
end

local function mapPinAvailable()
    return C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates and true or false
end

-- Waypoint targets for the settings dropdown. The map pin is the game's own
-- waypoint, tracked so the game's arrow and arrows that follow it (such as
-- EllesmereUI's) point there.
board.waypointModes = {
    { key = "auto", name = "Automatic" },
    { key = "tomtom", name = "TomTom", available = tomTomAvailable },
    { key = "pin", name = "Map pin (EllesmereUI)", available = mapPinAvailable },
    { key = "both", name = "TomTom and map pin" },
}

function board.waypointMode()
    local mode = PartyBoardSettings and PartyBoardSettings.waypoints
    for _, entry in ipairs(board.waypointModes) do
        if entry.key == mode then return entry end
    end
    return board.waypointModes[1]
end

local function setTomTom(location, target)
    local tomTom = _G.TomTom
    if lastWaypoint and type(tomTom.RemoveWaypoint) == "function" then
        pcall(tomTom.RemoveWaypoint, tomTom, lastWaypoint)
    end
    local ok, uid = pcall(tomTom.AddWaypoint, tomTom, location.mapID, location.x, location.y,
        { title = "Turn in: " .. target, from = "Party Board", persistent = false, minimap = true, world = true, crazy = true })
    if ok then lastWaypoint = uid end
    return ok
end

-- The game's map pin isn't changed during combat.
local function setMapPin(location)
    if InCombatLockdown and InCombatLockdown() then return false, "combat" end
    if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(location.mapID) then return false end
    if not pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(location.mapID, location.x, location.y)) then
        return false
    end
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
    end
    return true
end

function board.setTurnInWaypoint(id)
    local location = bestLocation(id)
    if not location then return false, "No turn-in location is known for this quest." end
    local target = location.name or "turn-in"
    local mode = board.waypointMode().key
    local hasTomTom, hasPin = tomTomAvailable(), mapPinAvailable()
    local useTomTom = hasTomTom and (mode == "tomtom" or mode == "both" or mode == "auto")
    local usePin = hasPin and (mode == "pin" or mode == "both" or (mode == "auto" and not hasTomTom))
    if mode == "tomtom" and not hasTomTom then
        return false, "TomTom isn't installed. Change Waypoints in Party Board settings."
    end
    if mode == "pin" and not hasPin then
        return false, "Map pins aren't available in this game version."
    end
    local tomTomSet = useTomTom and setTomTom(location, target)
    local pinSet, why = false, nil
    if usePin then pinSet, why = setMapPin(location) end
    if tomTomSet and pinSet then return true, "TomTom and map pin pointing to " .. target end
    if tomTomSet then
        return true, "TomTom is pointing to " .. target .. (why == "combat" and " (map pin skipped in combat)" or "")
    end
    if pinSet then return true, "Map pin set to " .. target end
    if why == "combat" then return false, "Can't set a map pin during combat." end
    if not hasTomTom and not hasPin then return false, "Install TomTom to get turn-in waypoints." end
    return false, "Couldn't set a waypoint here."
end

-- Chat-safe text: no escape sequences, cut on a character boundary.
local function chatText(text, limit)
    text = tostring(text or ""):gsub("|", "")
    if #text > limit then
        text = text:sub(1, limit):gsub("[\192-\255][\128-\191]*$", "") .. "..."
    end
    return text
end

local lastShared = 0
local SHARE_COOLDOWN = 3

-- Posts the turn-in spot to party (or raid) chat: NPC, zone and coordinates as
-- plain text, plus the game's clickable map pin link when the client has one.
-- The game only makes that link from your current map pin, so the pin is set
-- briefly for the link and then put back as it was.
function board.shareTurnInLocation(id, questTitle)
    if not (IsInGroup and IsInGroup()) then return false, "Join a party to share the turn-in location." end
    local location = bestLocation(id)
    if not location then return false, "No turn-in location is known for this quest." end
    local now = GetTime()
    if now - lastShared < SHARE_COOLDOWN then return false, "Wait a moment before sharing again." end
    local mapInfo = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(location.mapID)
    local zone = mapInfo and mapInfo.name
    local pin
    if C_Map and C_Map.SetUserWaypoint and C_Map.GetUserWaypointHyperlink and UiMapPoint
        and UiMapPoint.CreateFromCoordinates and not (InCombatLockdown and InCombatLockdown())
        and (not C_Map.CanSetUserWaypointOnMap or C_Map.CanSetUserWaypointOnMap(location.mapID)) then
        local before = C_Map.GetUserWaypoint and query(C_Map.GetUserWaypoint)
        if pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(location.mapID, location.x, location.y)) then
            local ok, link = pcall(C_Map.GetUserWaypointHyperlink)
            if ok and type(link) == "string" and link ~= "" then pin = link end
        end
        if before then
            pcall(C_Map.SetUserWaypoint, before)
        elseif C_Map.ClearUserWaypoint then
            pcall(C_Map.ClearUserWaypoint)
        end
    end
    local message = ("Turn in %s at %s: %s(%.1f, %.1f)"):format(
        chatText(questTitle, 60), chatText(location.name or "the quest giver", 40),
        zone and (chatText(zone, 40) .. " ") or "", location.x * 100, location.y * 100)
    if pin then message = message .. " " .. pin end
    local channel = IsInRaid and IsInRaid() and "RAID" or "PARTY"
    local post = C_ChatInfo and C_ChatInfo.SendChatMessage or _G.SendChatMessage
    if type(post) ~= "function" or not pcall(post, message, channel) then
        return false, "Couldn't post to party chat."
    end
    lastShared = now
    return true, "Shared the turn-in location with your party"
end
