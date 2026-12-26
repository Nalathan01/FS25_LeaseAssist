function LeaseAssist:installSpawnVehiclesHook()
    if AbstractMission == nil or AbstractMission.spawnVehicles == nil then
        self:logError(string.format("%s AbstractMission:spawnVehicles nicht gefunden, Hook nicht installiert", self.LOG_PREFIX))
        return
    end

    AbstractMission.spawnVehicles = Utils.overwrittenFunction(AbstractMission.spawnVehicles, function(mission, superFunc)
        LeaseAssist:handleSpawnVehicles(mission)
        return superFunc(mission)
    end)
end


function LeaseAssist:handleSpawnVehicles(mission)
    if mission == nil or mission.farmId == nil then
        return
    end

    local ownUsedNames, stillRentedNames, skippedAsUnneededNames = self:filterVehiclesToLoad(mission, mission.farmId)

    if #ownUsedNames > 0 or #skippedAsUnneededNames > 0 then
        mission.leaseAssistFiltered = true
        mission.leaseAssistKeptIndices = self:computeKeptIndices(mission)
        if g_server ~= nil and mission.leaseAssistKeptIndices ~= nil then
            g_server:broadcastEvent(LeaseAssistKeptVehiclesEvent.new(mission, mission.leaseAssistKeptIndices))
        end
        local message = self:buildRentSummaryMessage(ownUsedNames, stillRentedNames)
        LeaseAssistNotifyEvent.sendToConnection(message, LeaseAssist.missionStartConnection)
    end
end


function LeaseAssist:installMissionStartConnectionHook()
    if MissionStartEvent == nil or MissionStartEvent.run == nil then
        self:logError(string.format("%s MissionStartEvent:run nicht gefunden, Spieler Verbindung fuer Meldung nicht verfuegbar", self.LOG_PREFIX))
        return
    end

    MissionStartEvent.run = Utils.overwrittenFunction(MissionStartEvent.run, function(event, superFunc, connection)
        LeaseAssist.missionStartConnection = nil
        if connection ~= nil and not connection:getIsServer() then
            LeaseAssist.missionStartConnection = connection
        end
        local results = {superFunc(event, connection)}
        LeaseAssist.missionStartConnection = nil
        return unpack(results)
    end)
end


function LeaseAssist:getFullVehicleGroup(mission)
    if mission.vehicleGroupIdentifier == nil or mission.getVehicleGroupFromIdentifier == nil then
        return nil
    end
    return (mission:getVehicleGroupFromIdentifier(mission.vehicleGroupIdentifier))
end


function LeaseAssist:computeKeptIndices(mission)
    local fullList = self:getFullVehicleGroup(mission)
    if fullList == nil or mission.vehiclesToLoad == nil then
        return nil
    end

    local usedIndices = {}
    local keptIndices = {}
    for _, info in ipairs(mission.vehiclesToLoad) do
        for index, fullInfo in ipairs(fullList) do
            if not usedIndices[index] and fullInfo.filename == info.filename then
                usedIndices[index] = true
                table.insert(keptIndices, index)
                break
            end
        end
    end
    return keptIndices
end


function LeaseAssist:applyKeptIndices(mission, keptIndices)
    local fullList = self:getFullVehicleGroup(mission)
    if fullList == nil then
        return
    end

    local keptEntries = {}
    for _, index in ipairs(keptIndices) do
        if fullList[index] ~= nil then
            table.insert(keptEntries, fullList[index])
        end
    end
    mission.vehiclesToLoad = keptEntries
    mission.leaseAssistFiltered = true
    mission.leaseAssistKeptIndices = keptIndices
end


function LeaseAssist:saveKeptVehicles(mission, xmlFile, key)
    if not mission.leaseAssistFiltered or mission.vehiclesToLoad == nil then
        return
    end

    local baseKey = key .. ".leaseAssist"
    xmlFile:setBool(baseKey .. "#filtered", true)
    for index, info in ipairs(mission.vehiclesToLoad) do
        xmlFile:setString(string.format("%s.vehicle(%d)#filename", baseKey, index-1), info.filename)
    end
end


function LeaseAssist:restoreKeptVehicles(mission, xmlFile, key)
    local baseKey = key .. ".leaseAssist"
    if not xmlFile:getBool(baseKey .. "#filtered", false) or mission.vehiclesToLoad == nil then
        return
    end

    local savedFilenames = {}
    for _, vehicleKey in xmlFile:iterator(baseKey .. ".vehicle") do
        local filename = xmlFile:getString(vehicleKey .. "#filename")
        if filename ~= nil then
            table.insert(savedFilenames, filename)
        end
    end

    local usedIndices = {}
    local keptEntries = {}
    for _, filename in ipairs(savedFilenames) do
        for index, info in ipairs(mission.vehiclesToLoad) do
            if not usedIndices[index] and info.filename == filename then
                usedIndices[index] = true
                table.insert(keptEntries, info)
                break
            end
        end
    end

    mission.vehiclesToLoad = keptEntries
    mission.leaseAssistFiltered = true
    mission.leaseAssistKeptIndices = self:computeKeptIndices(mission)
end


function LeaseAssist:writeKeptIndices(streamId, keptIndices)
    if streamWriteBool(streamId, keptIndices ~= nil) then
        streamWriteUInt8(streamId, #keptIndices)
        for _, index in ipairs(keptIndices) do
            streamWriteUInt8(streamId, index)
        end
    end
end


function LeaseAssist:readKeptIndices(streamId)
    if not streamReadBool(streamId) then
        return nil
    end

    local keptIndices = {}
    local count = streamReadUInt8(streamId)
    for _ = 1, count do
        table.insert(keptIndices, streamReadUInt8(streamId))
    end
    return keptIndices
end


function LeaseAssist:installMissionStreamHooks()
    if AbstractMission == nil or AbstractMission.writeStream == nil or AbstractMission.readStream == nil then
        self:logError(string.format("%s AbstractMission write/readStream nicht gefunden, Multiplayer Sync nicht installiert", self.LOG_PREFIX))
        return
    end

    AbstractMission.writeStream = Utils.appendedFunction(AbstractMission.writeStream, function(mission, streamId, connection)
        LeaseAssist:writeKeptIndices(streamId, mission.leaseAssistKeptIndices)
    end)

    AbstractMission.readStream = Utils.appendedFunction(AbstractMission.readStream, function(mission, streamId, connection)
        local keptIndices = LeaseAssist:readKeptIndices(streamId)
        if keptIndices ~= nil then
            LeaseAssist:applyKeptIndices(mission, keptIndices)
        end
    end)
end


LeaseAssist:installMissionStreamHooks()


LeaseAssistKeptVehiclesEvent = {}
local LeaseAssistKeptVehiclesEvent_mt = Class(LeaseAssistKeptVehiclesEvent, Event)
InitEventClass(LeaseAssistKeptVehiclesEvent, "LeaseAssistKeptVehiclesEvent")


function LeaseAssistKeptVehiclesEvent.emptyNew()
    return Event.new(LeaseAssistKeptVehiclesEvent_mt)
end


function LeaseAssistKeptVehiclesEvent.new(mission, keptIndices)
    local self = LeaseAssistKeptVehiclesEvent.emptyNew()
    self.mission = mission
    self.keptIndices = keptIndices
    return self
end


function LeaseAssistKeptVehiclesEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.mission)
    LeaseAssist:writeKeptIndices(streamId, self.keptIndices)
end


function LeaseAssistKeptVehiclesEvent:readStream(streamId, connection)
    self.mission = NetworkUtil.readNodeObject(streamId)
    self.keptIndices = LeaseAssist:readKeptIndices(streamId)
    self:run(connection)
end


function LeaseAssistKeptVehiclesEvent:run(connection)
    if connection == nil or not connection:getIsServer() then
        return
    end
    if self.mission ~= nil and self.keptIndices ~= nil then
        LeaseAssist:applyKeptIndices(self.mission, self.keptIndices)
    end
end


function LeaseAssist:installMissionSavegameHooks()
    if AbstractMission == nil or AbstractMission.saveToXMLFile == nil or AbstractMission.loadFromXMLFile == nil then
        self:logError(string.format("%s AbstractMission save/load nicht gefunden, Spielstand Hook nicht installiert", self.LOG_PREFIX))
        return
    end

    AbstractMission.saveToXMLFile = Utils.appendedFunction(AbstractMission.saveToXMLFile, function(mission, xmlFile, key)
        LeaseAssist:saveKeptVehicles(mission, xmlFile, key)
    end)

    AbstractMission.loadFromXMLFile = Utils.overwrittenFunction(AbstractMission.loadFromXMLFile, function(mission, superFunc, xmlFile, key)
        local success = superFunc(mission, xmlFile, key)
        if success then
            LeaseAssist:restoreKeptVehicles(mission, xmlFile, key)
        end
        return success
    end)
end


LeaseAssist:installMissionSavegameHooks()


function LeaseAssist:buildRentSummaryMessage(ownUsedNames, stillRentedNames)
    local parts = {}
    if #ownUsedNames > 0 then
        table.insert(parts, string.format(g_i18n:getText("la_notification_own_used"), table.concat(ownUsedNames, ", ")))
    end
    if #stillRentedNames > 0 then
        table.insert(parts, string.format(g_i18n:getText("la_notification_rented"), table.concat(stillRentedNames, ", ")))
    else
        table.insert(parts, g_i18n:getText("la_notification_nothing_rented"))
    end
    return table.concat(parts, "\n")
end


LeaseAssistNotifyEvent = {}
local LeaseAssistNotifyEvent_mt = Class(LeaseAssistNotifyEvent, Event)
InitEventClass(LeaseAssistNotifyEvent, "LeaseAssistNotifyEvent")


function LeaseAssistNotifyEvent.emptyNew()
    return Event.new(LeaseAssistNotifyEvent_mt)
end


function LeaseAssistNotifyEvent.new(message)
    local self = LeaseAssistNotifyEvent.emptyNew()
    self.message = tostring(message or "")
    return self
end


function LeaseAssistNotifyEvent:readStream(streamId, connection)
    self.message = streamReadString(streamId)
    self:run(connection)
end


function LeaseAssistNotifyEvent:writeStream(streamId, connection)
    streamWriteString(streamId, tostring(self.message or ""))
end


function LeaseAssistNotifyEvent:run(connection)
    if self.message == nil or self.message == "" then
        return
    end
    if connection ~= nil and not connection:getIsServer() then
        return
    end
    if g_leaseAssist ~= nil then
        g_leaseAssist:showOwnMessageAndSuppressVanilla(self.message)
    end
end


function LeaseAssistNotifyEvent.sendToConnection(message, connection)
    if connection ~= nil and connection.sendEvent ~= nil then
        connection:sendEvent(LeaseAssistNotifyEvent.new(message))
    elseif g_server ~= nil then
        LeaseAssistNotifyEvent.new(message):run(nil)
    end
end


function LeaseAssist:installVehicleCostPreviewHook()
    if AbstractMission == nil or AbstractMission.getVehicleCosts == nil then
        self:logError(string.format("%s AbstractMission:getVehicleCosts nicht gefunden, Preisvorschau nicht installiert", self.LOG_PREFIX))
        return
    end

    AbstractMission.getVehicleCosts = Utils.overwrittenFunction(AbstractMission.getVehicleCosts, function(mission, superFunc)
        if mission.farmId ~= nil or mission.vehiclesToLoad == nil then
            return superFunc(mission)
        end

        local farmId = g_currentMission ~= nil and g_currentMission:getFarmId() or nil
        if farmId == nil then
            return superFunc(mission)
        end

        if LeaseAssist.insideContractDetailsPreview then
            if LeaseAssist.previewRestoreByMission[mission] == nil then
                local originalList = mission.vehiclesToLoad
                local filterResult = LeaseAssist:computeVehicleFilterResult(mission, farmId)
                mission.vehiclesToLoad = filterResult.keptEntries
                LeaseAssist.previewRestoreByMission[mission] = originalList
            end
            return superFunc(mission)
        end

        local originalList = mission.vehiclesToLoad
        local filterResult = LeaseAssist:computeVehicleFilterResult(mission, farmId)
        if #filterResult.keptEntries == #originalList then
            return superFunc(mission)
        end

        mission.vehiclesToLoad = filterResult.keptEntries
        local cost = superFunc(mission)
        mission.vehiclesToLoad = originalList
        return cost
    end)
end


function LeaseAssist:installContractDetailsPreviewHook()
    if InGameMenuContractsFrame == nil or InGameMenuContractsFrame.updateDetailContents == nil then
        self:logError(string.format("%s InGameMenuContractsFrame:updateDetailContents nicht gefunden, Icon Vorschau nicht installiert", self.LOG_PREFIX))
        return
    end

    LeaseAssist.previewRestoreByMission = {}

    InGameMenuContractsFrame.updateDetailContents = Utils.overwrittenFunction(InGameMenuContractsFrame.updateDetailContents, function(frame, superFunc, ...)
        LeaseAssist:restorePreviewLists()
        LeaseAssist.insideContractDetailsPreview = true
        frame.laDetailArgs = {...}

        local results = {superFunc(frame, ...)}

        LeaseAssist.insideContractDetailsPreview = false
        LeaseAssist:restorePreviewLists()

        return unpack(results)
    end)
end


function LeaseAssist:isNothingToLease(mission)
    if mission == nil or mission.farmId ~= nil or mission.vehiclesToLoad == nil then
        return false
    end

    local farmId = g_currentMission ~= nil and g_currentMission:getFarmId() or nil
    if farmId == nil then
        return false
    end

    local currentList = mission.vehiclesToLoad
    local originalList = LeaseAssist.previewRestoreByMission ~= nil and LeaseAssist.previewRestoreByMission[mission] or nil
    if originalList ~= nil then
        mission.vehiclesToLoad = originalList
    end

    local hadVehicles = #mission.vehiclesToLoad > 0
    local keptCount = #self:computeVehicleFilterResult(mission, farmId).keptEntries
    mission.vehiclesToLoad = currentList

    return hadVehicles and keptCount == 0
end


function LeaseAssist:installLeaseButtonHook()
    if InGameMenuContractsFrame == nil or InGameMenuContractsFrame.setButtonsForState == nil then
        self:logError(string.format("%s InGameMenuContractsFrame:setButtonsForState nicht gefunden, Mieten Button Hook nicht installiert", self.LOG_PREFIX))
        return
    end

    InGameMenuContractsFrame.setButtonsForState = Utils.overwrittenFunction(InGameMenuContractsFrame.setButtonsForState, function(frame, superFunc, ...)
        frame.laButtonArgs = {...}
        local results = {superFunc(frame, ...)}

        local contract = frame.getSelectedContract ~= nil and frame:getSelectedContract() or nil
        if contract ~= nil and frame.menuButtonInfo ~= nil and LeaseAssist:isNothingToLease(contract.mission) then
            for index = #frame.menuButtonInfo, 1, -1 do
                if frame.menuButtonInfo[index].inputAction == InputAction.MENU_CANCEL then
                    table.remove(frame.menuButtonInfo, index)
                end
            end
            frame:setMenuButtonInfoDirty()
        end

        LeaseAssist:addChooseButton(frame, contract)

        return unpack(results)
    end)
end


function LeaseAssist:restorePreviewLists()
    for mission, originalList in pairs(LeaseAssist.previewRestoreByMission) do
        mission.vehiclesToLoad = originalList
    end
    LeaseAssist.previewRestoreByMission = {}
end
