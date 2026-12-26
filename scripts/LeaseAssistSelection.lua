function LeaseAssist:resetSelections()
    LeaseAssist.forcedRent = setmetatable({}, {__mode = "k"})
    LeaseAssist.forcedRentByConnection = setmetatable({}, {__mode = "k"})
end


function LeaseAssist:getForcedRent(mission)
    local store = LeaseAssist.forcedRent
    if LeaseAssist.missionStartConnection ~= nil then
        store = LeaseAssist.forcedRentByConnection[LeaseAssist.missionStartConnection]
    end
    return store ~= nil and store[mission] or {}
end


function LeaseAssist:setForcedRent(mission, index, rent)
    local set = LeaseAssist.forcedRent[mission] or {}
    set[index] = rent and true or nil
    LeaseAssist.forcedRent[mission] = set
    if g_client ~= nil then
        g_client:getServerConnection():sendEvent(LeaseAssistSelectionEvent.new(mission, set))
    end
end


function LeaseAssist:withOriginalList(mission, callback)
    local currentList = mission.vehiclesToLoad
    local originalList = LeaseAssist.previewRestoreByMission ~= nil and LeaseAssist.previewRestoreByMission[mission] or nil
    mission.vehiclesToLoad = originalList or currentList
    local result = callback()
    mission.vehiclesToLoad = currentList
    return result
end


function LeaseAssist:canChooseEquipment(mission)
    if mission == nil or mission.farmId ~= nil or mission.vehiclesToLoad == nil or g_currentMission == nil then
        return false
    end
    local farmId = g_currentMission:getFarmId()
    return self:withOriginalList(mission, function()
        local result = self:computeVehicleFilterResult(mission, farmId, {})
        return #result.ownUsedNames > 0 or #result.skippedAsUnneededNames > 0
    end)
end


function LeaseAssist:getSelectionRows(mission)
    local farmId = g_currentMission:getFarmId()
    return self:withOriginalList(mission, function()
        local forced = LeaseAssist.forcedRent[mission] or {}
        local automatic = self:computeVehicleFilterResult(mission, farmId, {})
        local current = self:computeVehicleFilterResult(mission, farmId, forced)
        local rows = {}
        for index, entry in ipairs(current.entries) do
            local item = self:resolveStoreItem(entry.info.filename)
            local auto = automatic.entries[index]
            local row = {
                name = self:getDisplayName(entry.info.filename),
                image = item ~= nil and item.imageFilename or nil,
                forced = forced[index] == true,
                canToggle = forced[index] == true or auto.state ~= "rent",
                state = entry.state
            }
            if entry.state == "own" then
                row.label = string.format(g_i18n:getText("la_dialog_state_own"), entry.matchedOwn.vehicle:getFullName())
            elseif entry.state == "unneeded" then
                row.label = g_i18n:getText("la_dialog_state_unneeded")
            elseif row.canToggle then
                row.label = g_i18n:getText("la_dialog_state_rent")
            else
                row.label = g_i18n:getText("la_dialog_state_rent_none")
            end
            table.insert(rows, row)
        end
        return rows
    end)
end


function LeaseAssist:getLeaseCost(mission)
    if mission.getVehicleCosts == nil then
        return nil
    end
    return self:withOriginalList(mission, function()
        local previewing = LeaseAssist.insideContractDetailsPreview
        LeaseAssist.insideContractDetailsPreview = false
        local cost = mission:getVehicleCosts()
        LeaseAssist.insideContractDetailsPreview = previewing
        return cost
    end)
end


function LeaseAssist:addChooseButton(frame, contract)
    local buttons = frame.menuButtonInfo
    if buttons == nil then
        return
    end

    local used = {}
    for index = #buttons, 1, -1 do
        if buttons[index].isLeaseAssistButton then
            table.remove(buttons, index)
        else
            used[buttons[index].inputAction] = true
        end
    end

    local mission = contract ~= nil and contract.mission or nil
    if not self:canChooseEquipment(mission) then
        return
    end

    for _, actionName in ipairs({"MENU_EXTRA_2", "MENU_EXTRA_1", "MENU_ACTIVATE"}) do
        local action = InputAction[actionName]
        if action ~= nil and not used[action] then
            table.insert(buttons, {
                isLeaseAssistButton = true,
                inputAction = action,
                text = g_i18n:getText("la_button_choose"),
                callback = function()
                    LeaseAssistDialog.show(mission, function()
                        LeaseAssist:refreshContractsFrame(frame)
                    end)
                end
            })
            frame:setMenuButtonInfoDirty()
            return
        end
    end
end


function LeaseAssist:refreshContractsFrame(frame)
    if frame.laDetailArgs ~= nil then
        frame:updateDetailContents(unpack(frame.laDetailArgs))
    end
    if frame.laButtonArgs ~= nil then
        frame:setButtonsForState(unpack(frame.laButtonArgs))
    end
    frame:setMenuButtonInfoDirty()
end


LeaseAssistSelectionEvent = {}
local LeaseAssistSelectionEvent_mt = Class(LeaseAssistSelectionEvent, Event)
InitEventClass(LeaseAssistSelectionEvent, "LeaseAssistSelectionEvent")


function LeaseAssistSelectionEvent.emptyNew()
    return Event.new(LeaseAssistSelectionEvent_mt)
end


function LeaseAssistSelectionEvent.new(mission, set)
    local self = LeaseAssistSelectionEvent.emptyNew()
    self.mission = mission
    self.indices = {}
    for index in pairs(set) do
        table.insert(self.indices, index)
    end
    return self
end


function LeaseAssistSelectionEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.mission)
    LeaseAssist:writeKeptIndices(streamId, self.indices)
end


function LeaseAssistSelectionEvent:readStream(streamId, connection)
    self.mission = NetworkUtil.readNodeObject(streamId)
    self.indices = LeaseAssist:readKeptIndices(streamId)
    self:run(connection)
end


function LeaseAssistSelectionEvent:run(connection)
    if g_server == nil or connection == nil or self.mission == nil or self.indices == nil then
        return
    end

    local set = {}
    for _, index in ipairs(self.indices) do
        set[index] = true
    end

    if connection:getIsServer() then
        LeaseAssist.forcedRent[self.mission] = set
    else
        local store = LeaseAssist.forcedRentByConnection[connection] or setmetatable({}, {__mode = "k"})
        store[self.mission] = set
        LeaseAssist.forcedRentByConnection[connection] = store
    end
end


LeaseAssist:resetSelections()
