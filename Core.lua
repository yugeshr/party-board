local addonName, board = ...
local prefix = "PartyBoard1"
local getMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
local VERSION = getMetadata and getMetadata(addonName, "Version") or "0"
board.version = VERSION
local events = CreateFrame("Frame")
local peers, incoming, roster = {}, {}, {}
local queue, cursor, serial = {}, 1, 0
local localLog, lastSent = {}, nil
local scanAt, heartbeat, loaded
local rosterChannel
-- Compact heartbeat state: hash of what we last sent, peers known to speak P/R,
-- pending hash checks, and per-peer resend request throttles.
local sentHash, warnedOversize
local modern, verify, lastRequest = {}, {}, {}
local shareResults = {}
-- Announced versions per peer, and which version notices were already printed.
local versions, warnedOutdated, warnedNewer = {}, {}, {}
local stats = { snapshots = 0, pieces = 0, resendsServed = 0, throttled = 0, peers = {} }
board.requests = {}

local HEARTBEAT = 55
local PEER_TIMEOUT = 155
local VERIFY_GRACE = 6
local REQUEST_COOLDOWN = 10
local TRANSFER_IDLE = 15
local SHARE_RESULT_TTL = 60

-- Send budget. Every addon message costs one packet and its length plus 40 bytes.
-- After the client reports throttling, the rate drops to 1 packet/s and recovers
-- by 0.5 packets/s for every 30 seconds without another throttle.
local PACKET_RATE, PACKET_BURST = 4, 4
local BYTE_RATE, BYTE_BURST = 800, 1600
local MESSAGE_OVERHEAD = 40
local THROTTLED = Enum and Enum.SendAddonMessageResult
    and Enum.SendAddonMessageResult.AddonMessageThrottle or 3
local rate, rateChangedAt = PACKET_RATE, 0
local packetTokens, byteTokens, lastRefill = PACKET_BURST, BYTE_BURST, 0
local pausedUntil = 0

local function fullName(unit)
    if unit ~= "player" and not UnitExists(unit) then return end
    local name, realm = UnitFullName(unit)
    if not name or name == "" or name == UNKNOWNOBJECT then return end
    if not realm or realm == "" then realm = GetNormalizedRealmName() end
    return name .. "-" .. realm
end

-- Character identity with separators removed. With regional unique names
-- (WoW Forever), UnitFullName returns the surname in the realm slot while chat
-- and addon messages name the sender "First Surname"; elsewhere names are
-- "Name-Realm". Compacting makes every form of one character compare equal.
local function compactName(text)
    return (text:lower():gsub("[%s%-']", ""))
end

-- Key for a name built by fullName().
local function memberKey(full)
    if not full or full == "" then return end
    return compactName(full)
end

local function playerKey()
    return memberKey(fullName("player"))
end

local function encodeText(value)
    return (tostring(value or ""):gsub("[%%\t\r\n]", function(char)
        return string.format("%%%02X", char:byte())
    end))
end

local function decodeText(value)
    return (value:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

local function safeText(value)
    return (value:gsub("|", "||"):gsub("[%c]", " "))
end
board.safeText = safeText

-- djb2 over the exact snapshot text. Sender and receiver hash the same bytes.
local function hashText(text)
    local hash = 5381
    for i = 1, #text do
        hash = (hash * 33 + text:byte(i)) % 4294967296
    end
    return tostring(hash)
end

local function peerStats(name)
    local entry = stats.peers[name]
    if not entry then
        entry = { completed = 0, failed = 0, requested = 0 }
        stats.peers[name] = entry
    end
    return entry
end

local function readLog()
    local log, lines, metadata = {}, {}, {}
    local header
    if not C_QuestLog or not C_QuestLog.GetNumQuestLogEntries then return log, "", "" end
    for index = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(index)
        if info and info.isHeader then header = info.title end
        if info and not info.isHeader and info.questID and info.questID > 0 then
            local external = board.questData(info.questID)
            local level = tonumber(info.level)
            local quest = {
                level = level and level > 0 and level or external.level,
                zone = header and header ~= "" and header or external.zone,
                title = info.title or ("Quest " .. info.questID),
                ready = info.isComplete == true or info.isComplete == 1,
                objectives = {},
            }
            if not quest.ready and C_QuestLog.IsComplete then
                local complete = C_QuestLog.IsComplete(info.questID)
                quest.ready = complete == true or complete == 1
            end
            for _, objective in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
                local entry = {
                    text = objective.text or "",
                    done = objective.finished == true or objective.finished == 1,
                    count = tonumber(objective.numFulfilled),
                    total = tonumber(objective.numRequired),
                }
                quest.objectives[#quest.objectives + 1] = entry
            end
            log[info.questID] = quest
            metadata[#metadata + 1] = table.concat({info.questID, quest.level or "", encodeText(quest.zone)}, "\t")
            local fields = { info.questID, quest.ready and "1" or "0", encodeText(quest.title) }
            for _, entry in ipairs(quest.objectives) do
                fields[#fields + 1] = entry.done and "1" or "0"
                fields[#fields + 1] = entry.count or ""
                fields[#fields + 1] = entry.total or ""
                fields[#fields + 1] = encodeText(entry.text)
            end
            lines[#lines + 1] = table.concat(fields, "\t")
        end
    end
    table.sort(lines)
    table.sort(metadata)
    return log, table.concat(lines, "\n"), table.concat(metadata, "\n")
end

local function decodeLog(payload)
    local log = {}
    for line in payload:gmatch("[^\n]+") do
        local fields = {}
        for field in (line .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = field end
        local id = tonumber(fields[1])
        if not id or id < 1 or id % 1 ~= 0 or #fields < 3 or (#fields - 3) % 4 ~= 0 then return end
        local quest = { title = decodeText(fields[3]), ready = fields[2] == "1", objectives = {} }
        for i = 4, #fields, 4 do
            quest.objectives[#quest.objectives + 1] = {
                done = fields[i] == "1", count = tonumber(fields[i + 1]),
                total = tonumber(fields[i + 2]), text = decodeText(fields[i + 3]),
            }
        end
        log[id] = quest
    end
    return log
end

local function groupChannel()
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
    local instance = LE_PARTY_CATEGORY_INSTANCE
    if instance and IsInGroup(instance) then
        if not IsInRaid(instance) then return "INSTANCE_CHAT" end
    elseif IsInGroup() and not IsInRaid() then
        return "PARTY"
    end
end

local function messageCost(message)
    return #message + #prefix + MESSAGE_OVERHEAD
end

local function refillBudget(now)
    if rate < PACKET_RATE and now - rateChangedAt >= 30 then
        rate, rateChangedAt = math.min(PACKET_RATE, rate + 0.5), now
    end
    local elapsed = math.max(0, now - lastRefill)
    lastRefill = now
    packetTokens = math.min(PACKET_BURST, packetTokens + elapsed * rate)
    byteTokens = math.min(BYTE_BURST, byteTokens + elapsed * BYTE_RATE * rate / PACKET_RATE)
end

-- Sends one message on the group channel and charges it to the budget.
-- Returns false when there is no group channel or the client refused it as throttled.
local function send(message)
    local channel = groupChannel()
    if not channel then return false end
    local result = C_ChatInfo.SendAddonMessage(prefix, message, channel)
    packetTokens = packetTokens - 1
    byteTokens = byteTokens - messageCost(message)
    if result == THROTTLED then
        local now = GetTime()
        stats.throttled = stats.throttled + 1
        pausedUntil, rate, rateChangedAt = now + 1, 1, now
        return false
    end
    return true
end

local function refresh()
    if board.render then board.render() end
end

-- Compares dotted version strings numerically. Returns -1, 0 or 1.
local function compareVersions(a, b)
    local left, right = {}, {}
    for part in tostring(a):gmatch("%d+") do left[#left + 1] = tonumber(part) end
    for part in tostring(b):gmatch("%d+") do right[#right + 1] = tonumber(part) end
    for i = 1, math.max(#left, #right) do
        local x, y = left[i] or 0, right[i] or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

local function announceVersion()
    send("V:" .. VERSION)
end

local lastManualRefresh
function board.refreshParty()
    if not groupChannel() then return false end
    local now = GetTime()
    if lastManualRefresh and now - lastManualRefresh < 5 then
        return false, math.ceil(5 - (now - lastManualRefresh))
    end
    lastManualRefresh = now
    send("H")
    announceVersion()
    lastSent = nil
    scanAt = math.min(scanAt or math.huge, now + 0.4)
    return true
end

local pendingPayload
local function startSnapshot(snapshot)
    if not groupChannel() then return end
    local counts = {}
    for index, payload in ipairs(snapshot) do
        counts[index] = math.max(1, math.ceil(#payload / 220))
        if counts[index] > 200 then
            -- Too large to send. Stop heartbeats so peers time out instead of
            -- requesting resends that can never succeed.
            sentHash = nil
            if not warnedOversize then
                warnedOversize = true
                print("|cffebba71Party Board|r  Your quest log is too large to sync. Party members will not see your updates.")
            end
            return
        end
    end
    serial = serial + 1
    cursor, queue = 1, {}
    stats.snapshots = stats.snapshots + 1
    for index, kind in ipairs({ "S", "M" }) do
        local payload = snapshot[index]
        for i = 1, counts[index] do
            queue[#queue + 1] = ("%s:%d:%d:%d:%s"):format(kind, serial, i, counts[index], payload:sub((i - 1) * 220 + 1, i * 220))
        end
    end
end

local function scan()
    local quests, metadata
    localLog, quests, metadata = readLog()
    local signature = quests .. "\r" .. metadata
    if groupChannel() and signature ~= lastSent then
        lastSent = signature
        sentHash = hashText(signature)
        local snapshot = { quests, metadata }
        if queue[cursor] then pendingPayload = snapshot else startSnapshot(snapshot) end
    end
    refresh()
end

-- Ask one peer to resend its full snapshot. Only peers that understand R are asked.
local function requestResend(name)
    if not modern[name] or not roster[name] then return end
    local now = GetTime()
    if lastRequest[name] and now - lastRequest[name] < REQUEST_COOLDOWN then return end
    lastRequest[name] = now
    peerStats(name).requested = peerStats(name).requested + 1
    send("R:" .. roster[name])
end

-- True while a grouped peer has sent snapshots but never a compact heartbeat.
-- Older versions expire peers that stop sending full snapshots, so keep sending them.
local function hasLegacyPeer()
    for name in pairs(peers) do
        if roster[name] and not modern[name] then return true end
    end
end

-- Resolve a name received from another client or a system message to a roster
-- key, or to the player's own key. Accepts "Name-Realm", a bare same-realm
-- "Name", and "First Surname" / "First-Surname", optionally with a realm suffix.
local function resolveName(name)
    if type(name) ~= "string" or name == "" then return end
    local own = playerKey()
    local realm = GetNormalizedRealmName and GetNormalizedRealmName() or ""
    local candidates = { name, name .. "-" .. realm }
    local base = name:match("^(.+)%-[^-]+$")
    if base then candidates[#candidates + 1] = base end
    for _, candidate in ipairs(candidates) do
        local key = compactName(candidate)
        if roster[key] or key == own then return key end
    end
end

local function forgetPeer(name)
    peers[name], incoming[name], verify[name], board.requests[name] = nil, nil, nil, nil
end

local function updateRoster()
    local newRoster = {}
    local channel = groupChannel()
    if channel then
        for index = 1, 4 do
            local name = fullName("party" .. index)
            if name then newRoster[memberKey(name)] = name end
        end
    end
    local changed = channel ~= rosterChannel
    if changed then incoming, verify = {}, {} end
    rosterChannel = channel
    for name in pairs(roster) do
        if not newRoster[name] then
            forgetPeer(name)
            modern[name], lastRequest[name], stats.peers[name], shareResults[name] = nil, nil, nil, nil
            versions[name], warnedOutdated[name] = nil, nil
            changed = true
        end
    end
    for name in pairs(newRoster) do
        if not roster[name] then changed = true end
    end
    roster = newRoster
    if changed then
        lastSent, pendingPayload, queue, cursor = nil, nil, {}, 1
        scanAt = GetTime() + 0.4
        send("H")
        announceVersion()
    end
    refresh()
end

-- Best known Party Board version of a peer. Clients before 0.4.1 do not announce
-- one: compact heartbeats mean 0.4.0, full snapshots only mean 0.3.x or older.
local function peerVersion(key)
    if versions[key] then return versions[key], true end
    if modern[key] then return "0.4.0", false end
    if peers[key] then return "0.3.x or older", false end
end

local function isOutdated(key)
    local version, exact = peerVersion(key)
    if not version then return false end
    if exact then return compareVersions(version, VERSION) < 0 end
    -- Inferred: 0.4.0 is outdated only when we are newer; 0.3.x always is.
    if version == "0.4.0" then return compareVersions("0.4.0", VERSION) < 0 end
    return true
end

-- The newest version announced by any party member, when it is newer than ours.
local function newerPartyVersion()
    local newest
    for key, version in pairs(versions) do
        if roster[key] and compareVersions(version, VERSION) > 0
            and (not newest or compareVersions(version, newest) > 0) then
            newest = version
        end
    end
    return newest
end
board.newerPartyVersion = newerPartyVersion

-- Prints one chat notice per outdated teammate per session.
local function warnOutdatedPeers()
    for key, full in pairs(roster) do
        if not warnedOutdated[key] and isOutdated(key) then
            warnedOutdated[key] = true
            print(("|cffebba71Party Board|r  %s is using Party Board %s. You have %s. Ask them to update so sync keeps working.")
                :format(safeText(full:match("^[^-]+") or full), peerVersion(key), VERSION))
        end
    end
end

function board.members()
    local playerName = fullName("player")
    local player = memberKey(playerName)
    local members = { { key = playerName, label = "You", log = localLog } }
    local seen = {}
    if player then seen[player] = true end
    if groupChannel() then
        for index = 1, 4 do
            local name = fullName("party" .. index)
            local key = memberKey(name)
            if key and not seen[key] then
                seen[key] = true
                members[#members + 1] = { key = name, unit = "party" .. index, label = UnitName("party" .. index) or name, log = peers[key] and peers[key].log }
            end
        end
    end
    return members
end

-- Sync freshness and the latest quest-share result for one party member.
function board.peerInfo(name)
    local key = memberKey(name)
    if not key then return {} end
    local share = shareResults[key]
    if share and GetTime() - share.at > SHARE_RESULT_TTL then
        shareResults[key], share = nil, nil
    end
    local peer, state = peers[key], nil
    if peer then
        if incoming[key] or verify[key] then state = "updating" else state = "synced" end
    end
    return { seen = peer and peer.seen, state = state, share = share,
        version = peerVersion(key), outdated = isOutdated(key) }
end

-- Shares a quest from the player's log with the party, like the quest log's
-- Share Quest button. Must run from a click. Returns true when the share was
-- sent; the game then reports each member's result in chat.
function board.shareQuest(id)
    local quest = localLog[id]
    if not quest then return false, "That quest is no longer in your log." end
    if not groupChannel() then return false, "Join a party to share quests." end
    if C_QuestLog and C_QuestLog.IsPushableQuest and not C_QuestLog.IsPushableQuest(id) then
        return false, "This quest can't be shared."
    end
    if type(QuestLogPushQuest) ~= "function" or not (C_QuestLog and C_QuestLog.GetLogIndexForQuestID) then
        return false, "Sharing isn't available here. Use Share Quest in the quest log."
    end
    -- Resolve the live log index and confirm it still points at this quest.
    local index = C_QuestLog.GetLogIndexForQuestID(id)
    local info = index and C_QuestLog.GetInfo(index)
    if not info or info.isHeader or info.questID ~= id then
        return false, "That quest is no longer in your log."
    end
    local ok = pcall(QuestLogPushQuest, index)
    if not ok then return false, "The game refused to share this quest." end
    return true
end

function board.openQuest(id)
    local quest = localLog[id]
    if not quest then return end
    if not InCombatLockdown() and type(QuestMapFrame_OpenToQuestDetails) == "function" then
        QuestMapFrame_OpenToQuestDetails(id)
    end
    print("|cffebba71Party Board|r  Open the default quest log, select “" .. safeText(quest.title) .. "” and click Share Quest.")
end

local lastAsk = {}
function board.ask(member, id)
    member = memberKey(member)
    if not roster[member] or not peers[member] or not peers[member].log[id] then return end
    local key, now = member .. ":" .. id, GetTime()
    if lastAsk[key] and now - lastAsk[key] < 8 then return end
    if not send("A:" .. roster[member] .. ":" .. id) then return end
    lastAsk[key] = now
    return true
end

-- Quest share results arrive as system messages naming the recipient. Patterns are
-- built from the client's own ERR_QUEST_PUSH_* strings, so they follow its locale.
local shareMessages = {
    { "ERR_QUEST_PUSH_ACCEPTED_S", "Accepted", true },
    { "ERR_QUEST_PUSH_SUCCESS_S", "Share sent", true },
    { "ERR_QUEST_PUSH_ONQUEST_S", "Has quest", true },
    { "ERR_QUEST_PUSH_ALREADY_DONE_S", "Already done" },
    { "ERR_QUEST_PUSH_ALREADY_DONE_TO_RECIPIENT_S", "Already done" },
    { "ERR_QUEST_PUSH_DIFFERENTSERVERDAILY_S", "Daily done" },
    { "ERR_QUEST_PUSH_DIFFERENT_SERVER_DAILY_S", "Daily done" },
    { "ERR_QUEST_PUSH_NOT_DAILY_S", "Daily done" },
    { "ERR_QUEST_PUSH_DEAD_S", "Dead" },
    { "ERR_QUEST_PUSH_WRONG_FACTION_S", "Wrong faction" },
    { "ERR_QUEST_PUSH_LOW_FACTION_S", "Reputation" },
    { "ERR_QUEST_PUSH_HIGH_FACTION_S", "Reputation" },
    { "ERR_QUEST_PUSH_DECLINED_S", "Declined" },
    { "ERR_QUEST_PUSH_BUSY_S", "Busy" },
    { "ERR_QUEST_PUSH_LOG_FULL_S", "Log full" },
    { "ERR_QUEST_PUSH_TOO_FAR_S", "Too far" },
    { "ERR_QUEST_PUSH_NOT_IN_PARTY_S", "Not in party" },
    { "ERR_QUEST_PUSH_LOW_LEVEL_S", "Level too low" },
    { "ERR_QUEST_PUSH_HIGH_LEVEL_S", "Level too high" },
    { "ERR_QUEST_PUSH_CLASS_S", "Wrong class" },
    { "ERR_QUEST_PUSH_RACE_S", "Wrong race" },
    { "ERR_QUEST_PUSH_PREREQUISITE_S", "Missing prereq" },
    { "ERR_QUEST_PUSH_EXPANSION_S", "Expansion" },
    { "ERR_QUEST_PUSH_TIMER_EXPIRED_S", "Timer expired" },
    { "ERR_QUEST_PUSH_NOT_ALLOWED_S", "Not allowed" },
    { "ERR_QUEST_PUSH_INVALID_S", "Not eligible" },
    { "ERR_QUEST_PUSH_INVALID_TO_RECIPIENT_S", "Not eligible" },
}
local sharePatterns

local function formatToPattern(format)
    local pattern = format:gsub("%%%d?%$?s", "\001"):gsub("%%%d?%$?d", "\002")
    pattern = pattern:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    pattern = pattern:gsub("\001", "(.+)"):gsub("\002", "%%d+")
    return "^" .. pattern .. "$"
end

local function buildSharePatterns()
    local list = {}
    for _, entry in ipairs(shareMessages) do
        local format = _G[entry[1]]
        -- Only strings that name the recipient can be attributed to a column.
        if type(format) == "string" and format:find("%%%d?%$?s") then
            list[#list + 1] = { pattern = formatToPattern(format), label = entry[2], ok = entry[3] == true }
        end
    end
    return list
end

local function rosterKeyFor(name)
    name = name:gsub("|H.-|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local key = resolveName(name)
    if key and roster[key] then return key end
    local short = name:lower()
    for rosterKey, full in pairs(roster) do
        if (full:match("^[^-]+") or full):lower() == short then return rosterKey end
    end
end

local function onSystemMessage(text)
    if not groupChannel() or type(text) ~= "string" then return end
    sharePatterns = sharePatterns or buildSharePatterns()
    for _, entry in ipairs(sharePatterns) do
        local name = text:match(entry.pattern)
        if name then
            local key = rosterKeyFor(name)
            if key then
                shareResults[key] = { label = entry.label, ok = entry.ok, at = GetTime() }
                refresh()
            end
            return
        end
    end
end

function board.syncStatus()
    local tag = "|cffebba71Party Board|r  "
    local now = GetTime()
    local channel = groupChannel()
    if not channel then
        print(tag .. "Not syncing. Join a party or instance party (raids are not supported).")
        return
    end
    local remaining = queue[cursor] and (#queue - cursor + 1) or 0
    print(tag .. ("Version %s. "):format(VERSION) .. ("Channel %s. Sent %d snapshots (%d pieces), %d queued. Served %d resend requests. Heartbeat: %s.")
        :format(channel, stats.snapshots, stats.pieces, remaining, stats.resendsServed,
            hasLegacyPeer() and "full snapshots (an older version is in the party)" or "compact"))
    print(("  Send rate %.1f packets/s. Throttled by the game %d times."):format(rate, stats.throttled))
    for index = 1, 4 do
        local name = fullName("party" .. index)
        local key = memberKey(name)
        if key then
            local label = safeText(UnitName("party" .. index) or name)
            local peer, counts = peers[key], stats.peers[key] or { completed = 0, failed = 0, requested = 0 }
            local line
            if not peer then
                line = modern[key] and "Party Board detected, waiting for snapshot" or "No Party Board data"
            else
                local quests = 0
                for _ in pairs(peer.log) do quests = quests + 1 end
                local state
                if incoming[key] then state = "receiving"
                elseif verify[key] then state = "out of date, checking"
                elseif peer.hash then state = "in sync"
                else state = "metadata pending" end
                line = ("version %s%s, %d quests, %s, seen %ds ago"):format(
                    peerVersion(key), isOutdated(key) and " (outdated)" or "", quests, state, math.floor(now - peer.seen))
            end
            print(("  %s: %s. Transfers %d ok, %d failed. Resends requested %d.")
                :format(label, line, counts.completed, counts.failed, counts.requested))
        end
    end
end

local function receive(message, channel, sender)
    sender = resolveName(sender)
    local player = playerKey()
    if channel ~= rosterChannel or not sender or not roster[sender] or sender == player then return end
    if message == "H" then
        lastSent = nil
        scanAt = GetTime() + 0.4
        announceVersion()
        return
    end
    local announced = message:match("^V:([%d%.]+)$")
    if announced then
        modern[sender] = true
        versions[sender] = announced
        if compareVersions(announced, VERSION) > 0 and not warnedNewer[announced] then
            warnedNewer[announced] = true
            print(("|cffebba71Party Board|r  %s is using Party Board %s. You have %s. Update Party Board so sync keeps working.")
                :format(safeText((roster[sender] or sender):match("^[^-]+") or sender), announced, VERSION))
        end
        refresh()
        return
    end
    if message == "B" then
        -- The sender logged out or reloaded. Drop its data now instead of waiting for expiry.
        forgetPeer(sender)
        refresh()
        return
    end
    local pingHash = message:match("^P:(%d+)$")
    if pingHash then
        modern[sender] = true
        local peer = peers[sender]
        if peer then peer.seen = GetTime() end
        if peer and peer.hash == pingHash then
            verify[sender] = nil
        else
            -- A snapshot may already be on its way. Check again after a grace period.
            local check = verify[sender]
            if check then check.hash = pingHash
            else verify[sender] = { hash = pingHash, at = GetTime() + VERIFY_GRACE } end
        end
        refresh()
        return
    end
    local resendTarget = message:match("^R:([^:]+)$")
    if resendTarget then
        modern[sender] = true
        if resolveName(resendTarget) == player then
            stats.resendsServed = stats.resendsServed + 1
            lastSent = nil
            scanAt = math.min(scanAt or math.huge, GetTime() + 0.4)
        end
        return
    end
    local target, questID = message:match("^A:([^:]+):(%d+)$")
    if target then
        local id = tonumber(questID)
        if resolveName(target) == player and localLog[id] then
            board.requests[sender] = { id = id, expires = GetTime() + 90, name = roster[sender] }
            refresh()
            if board.showShareRequest then
                board.showShareRequest(sender, id, roster[sender], localLog[id].title)
            end
        end
        return
    end
    local kind, version, index, count, part = message:match("^([SM]):(%d+):(%d+):(%d+):(.*)$")
    version, index, count = tonumber(version), tonumber(index), tonumber(count)
    if not version or count < 1 or count > 200 or index < 1 or index > count or #part > 220 then return end
    local now = GetTime()
    local transfer = incoming[sender]
    if transfer and (transfer.kind ~= kind or transfer.version ~= version or transfer.count ~= count) then
        -- A different payload started. An unfinished S before its own M is a loss;
        -- anything else was superseded by newer data and is simply replaced.
        if transfer.kind == "S" and kind == "M" and transfer.version == version then
            peerStats(sender).failed = peerStats(sender).failed + 1
            requestResend(sender)
        end
        transfer = nil
    end
    if not transfer then
        transfer = { kind = kind, version = version, count = count, parts = {}, received = 0 }
        incoming[sender] = transfer
    end
    transfer.expires = now + TRANSFER_IDLE
    -- Pieces may arrive in any order; store by index and ignore duplicates.
    if not transfer.parts[index] then
        transfer.parts[index] = part
        transfer.received = transfer.received + 1
    end
    if transfer.received == count then
        local payload = table.concat(transfer.parts, "", 1, count)
        incoming[sender] = nil
        if kind == "S" then
            local log = decodeLog(payload)
            if not log then
                peerStats(sender).failed = peerStats(sender).failed + 1
                return
            end
            -- Retain known metadata while the matching metadata packet follows.
            local previous = peers[sender] and peers[sender].log
            for id, quest in pairs(log) do
                local old = previous and previous[id]
                if old then quest.level, quest.zone = old.level, old.zone end
            end
            peers[sender] = { log = log, seen = now, version = version, raw = payload }
        else
            local peer = peers[sender]
            if not peer or peer.version ~= version then return end
            for id, quest in pairs(peer.log) do quest.level, quest.zone = nil, nil end
            for line in payload:gmatch("[^\n]+") do
                local id, level, zone = line:match("^(%d+)\t([^\t]*)\t([^\t]*)$")
                local quest = peer.log[tonumber(id)]
                if quest then
                    quest.level = tonumber(level)
                    quest.zone = zone ~= "" and decodeText(zone) or nil
                end
            end
            if peer.raw then
                peer.hash = hashText(peer.raw .. "\r" .. payload)
                peer.raw = nil
                if verify[sender] and verify[sender].hash == peer.hash then verify[sender] = nil end
            end
            peerStats(sender).completed = peerStats(sender).completed + 1
        end
        refresh()
    end
end

events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_ENTERING_WORLD" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(prefix) end
        loaded, heartbeat = true, GetTime() + HEARTBEAT
        updateRoster()
        lastSent, scanAt = nil, GetTime() + 0.4
    elseif event == "PLAYER_LOGOUT" then
        if loaded then send("B") end
    elseif event == "GROUP_ROSTER_UPDATE" and loaded then
        updateRoster()
    elseif event == "CHAT_MSG_ADDON" and loaded then
        local tag, message, channel, sender = ...
        if tag == prefix then receive(message, channel, sender) end
    elseif event == "CHAT_MSG_SYSTEM" then
        if loaded then onSystemMessage(...) end
    elseif loaded then
        scanAt = scanAt or GetTime() + 0.35
    end
end)

events:SetScript("OnUpdate", function()
    if not loaded then return end
    local now = GetTime()
    if now >= heartbeat then
        heartbeat = now + HEARTBEAT
        -- Ping with the hash of the last snapshot before rescanning, so the ping
        -- always describes data peers have already been sent.
        if sentHash then send("P:" .. sentHash) end
        if groupChannel() then announceVersion() end
        if hasLegacyPeer() then lastSent = nil end
        scanAt = now
        local dirty
        for name, entry in pairs(peers) do
            if now - entry.seen > PEER_TIMEOUT then peers[name], dirty = nil, true end
        end
        for name, request in pairs(board.requests) do
            if request.expires < now then board.requests[name], dirty = nil, true end
        end
        if dirty then refresh() end
        -- By the first heartbeat every updated peer has announced its version.
        warnOutdatedPeers()
    end
    -- A transfer that stops receiving pieces lost some of them.
    for name, transfer in pairs(incoming) do
        if transfer.expires < now then
            incoming[name] = nil
            peerStats(name).failed = peerStats(name).failed + 1
            requestResend(name)
        end
    end
    for name, check in pairs(verify) do
        if now >= check.at then
            if incoming[name] then
                check.at = now + VERIFY_GRACE
            else
                verify[name] = nil
                local peer = peers[name]
                if not (peer and peer.hash == check.hash) then requestResend(name) end
            end
        end
    end
    if scanAt and now >= scanAt then scanAt = nil; scan() end
    refillBudget(now)
    while queue[cursor] and now >= pausedUntil and packetTokens >= 1
        and byteTokens >= messageCost(queue[cursor]) do
        if not send(queue[cursor]) then break end
        stats.pieces = stats.pieces + 1
        cursor = cursor + 1
        if not queue[cursor] then
            queue, cursor = {}, 1
            if pendingPayload then startSnapshot(pendingPayload); pendingPayload = nil end
        end
    end
end)
