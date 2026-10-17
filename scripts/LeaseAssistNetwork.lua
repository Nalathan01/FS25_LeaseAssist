function LeaseAssist:installSpawnVehiclesHook()
    if AbstractMission == nil or AbstractMission.spawnVehicles == nil then
        self:logError(string.format("%s AbstractMission:spawnVehicles nicht gefunden, Hook nicht installiert", self.LOG_PREFIX))
        return
    end

    AbstractMission.spawnVehicles = Utils.overwrittenFunction(AbstractMission.spawnVehicles, function(mission, superFunc)
        local ok, err = pcall(function()
            LeaseAssist:handleSpawnVehicles(mission)
        end)
        if not ok then
            LeaseAssist:logError(string.format("%s Fehler beim Filtern der Miet Fahrzeuge: %s", LeaseAssist.LOG_PREFIX, tostring(err)))
        end

        return superFunc(mission)
    end)
end


function LeaseAssist:handleSpawnVehicles(mission)
    if mission == nil or mission.farmId == nil then
        return
    end

    local ownUsedNames, stillRentedNames, skippedAsUnneededNames = self:filterVehiclesToLoad(mission, mission.farmId)

    if #ownUsedNames > 0 or #skippedAsUnneededNames > 0 then
        mission.leaseAssistKeptFilenames = {}
        for _, info in ipairs(mission.vehiclesToLoad) do
            table.insert(mission.leaseAssistKeptFilenames, info.filename)
        end
        local message = self:buildRentSummaryMessage(ownUsedNames, stillRentedNames)
        LeaseAssistNotifyEvent.sendToConnection(message, nil)
    end
end


function LeaseAssist:saveKeptVehicles(mission, xmlFile, key)
    if mission.leaseAssistKeptFilenames == nil then
        return
    end

    local baseKey = key .. ".leaseAssist"
    xmlFile:setBool(baseKey .. "#filtered", true)
    for index, filename in ipairs(mission.leaseAssistKeptFilenames) do
        xmlFile:setString(string.format("%s.vehicle(%d)#filename", baseKey, index-1), filename)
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
    mission.leaseAssistKeptFilenames = savedFilenames
end


function LeaseAssist:installMissionSavegameHooks()
    if AbstractMission == nil or AbstractMission.saveToXMLFile == nil or AbstractMission.loadFromXMLFile == nil then
        self:logError(string.format("%s AbstractMission save/load nicht gefunden, Spielstand Hook nicht installiert", self.LOG_PREFIX))
        return
    end

    AbstractMission.saveToXMLFile = Utils.appendedFunction(AbstractMission.saveToXMLFile, function(mission, xmlFile, key)
        local ok, err = pcall(function()
            LeaseAssist:saveKeptVehicles(mission, xmlFile, key)
        end)
        if not ok then
            LeaseAssist:logError(string.format("%s Fehler beim Speichern der Miet Filterung: %s", LeaseAssist.LOG_PREFIX, tostring(err)))
        end
    end)

    AbstractMission.loadFromXMLFile = Utils.overwrittenFunction(AbstractMission.loadFromXMLFile, function(mission, superFunc, xmlFile, key)
        local success = superFunc(mission, xmlFile, key)
        if success then
            local ok, err = pcall(function()
                LeaseAssist:restoreKeptVehicles(mission, xmlFile, key)
            end)
            if not ok then
                LeaseAssist:logError(string.format("%s Fehler beim Laden der Miet Filterung: %s", LeaseAssist.LOG_PREFIX, tostring(err)))
            end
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

        local ok, result = pcall(function()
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

        if ok then
            return result
        end
        LeaseAssist:logError(string.format("%s Fehler bei der Mietpreis Vorschau: %s", LeaseAssist.LOG_PREFIX, tostring(result)))
        return superFunc(mission)
    end)
end


function LeaseAssist:installContractDetailsPreviewHook()
    if InGameMenuContractsFrame == nil or InGameMenuContractsFrame.updateDetailContents == nil then
        self:logError(string.format("%s InGameMenuContractsFrame:updateDetailContents nicht gefunden, Icon Vorschau nicht installiert", self.LOG_PREFIX))
        return
    end

    LeaseAssist.previewRestoreByMission = {}

    InGameMenuContractsFrame.updateDetailContents = Utils.overwrittenFunction(InGameMenuContractsFrame.updateDetailContents, function(frame, superFunc, ...)
        local wasAlreadyInside = LeaseAssist.insideContractDetailsPreview
        LeaseAssist.insideContractDetailsPreview = true

        local args = {...}
        local ok, results = pcall(function()
            return {superFunc(frame, unpack(args))}
        end)

        if not wasAlreadyInside then
            LeaseAssist.insideContractDetailsPreview = false
            for mission, originalList in pairs(LeaseAssist.previewRestoreByMission) do
                mission.vehiclesToLoad = originalList
            end
            LeaseAssist.previewRestoreByMission = {}
        end

        if ok then
            return unpack(results)
        end
        LeaseAssist:logError(string.format("%s Fehler bei der Icon Vorschau: %s", LeaseAssist.LOG_PREFIX, tostring(results)))
        return superFunc(frame, unpack(args))
    end)
end
