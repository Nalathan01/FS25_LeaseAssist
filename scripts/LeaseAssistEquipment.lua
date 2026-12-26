function LeaseAssist:resolveStoreItem(filename)
    if filename == nil or g_storeManager == nil then
        return nil
    end

    local item = g_storeManager.xmlFilenameToItem[string.lower(filename)]
    if item == nil then
        return nil
    end

    StoreItemUtil.loadSpecsFromXML(item)

    return item
end


function LeaseAssist:resolveStoreCategory(filename)
    local item = self:resolveStoreItem(filename)
    return item ~= nil and item.categoryName or nil
end


function LeaseAssist:getBrandIndex(filename)
    local item = self:resolveStoreItem(filename)
    return item ~= nil and item.brandIndex or nil
end


function LeaseAssist:getPrice(filename)
    local item = self:resolveStoreItem(filename)
    return item ~= nil and tonumber(item.price) or nil
end


function LeaseAssist:getDisplayName(filename)
    local item = self:resolveStoreItem(filename)
    if item ~= nil and type(item.name) == "string" and item.name ~= "" then
        return item.name
    end

    local base = tostring(filename or "?"):match("([^/\\]+)%.xml$")
    return base or tostring(filename or "?")
end


LeaseAssist.TRACTOR_CATEGORIES = {TRACTORSS = true, TRACTORSM = true, TRACTORSL = true}
LeaseAssist.TRACTOR_SIZE_RANK = {TRACTORSS = 1, TRACTORSM = 2, TRACTORSL = 3}

LeaseAssist.MISSION_EQUIVALENT_CATEGORIES = {
    fertilizeMission = {FERTILIZERSPREADERS = true, MANURESPREADERS = true, SLURRYTANKS = true, SPRAYERS = true},
}

LeaseAssist.HARVESTER_MOUNTED_CATEGORIES = {CUTTERS = true, CORNHEADERS = true, FORAGEHARVESTERCUTTERS = true}


function LeaseAssist:isTruckSubstitutableByTractor(ownedCategory, rentalCategory, hasSemiTrailerEntry)
    if rentalCategory ~= "TRUCKS" or hasSemiTrailerEntry then
        return false
    end
    return ownedCategory == "TRACTORSL"
end


function LeaseAssist:categoriesAreEquivalent(ownedCategory, rentalCategory, missionTypeName)
    if ownedCategory == nil or rentalCategory == nil then
        return false
    end
    if ownedCategory == rentalCategory then
        return true
    end
    if LeaseAssist.TRACTOR_CATEGORIES[ownedCategory] and LeaseAssist.TRACTOR_CATEGORIES[rentalCategory] then
        local ownedRank = LeaseAssist.TRACTOR_SIZE_RANK[ownedCategory]
        local rentalRank = LeaseAssist.TRACTOR_SIZE_RANK[rentalCategory]
        return ownedRank ~= nil and rentalRank ~= nil and ownedRank >= rentalRank
    end

    local equivalentSet = missionTypeName ~= nil and LeaseAssist.MISSION_EQUIVALENT_CATEGORIES[missionTypeName] or nil
    if equivalentSet ~= nil and equivalentSet[ownedCategory] and equivalentSet[rentalCategory] then
        return true
    end

    return false
end


function LeaseAssist:getNeededPowerKwForFilename(filename)
    local item = self:resolveStoreItem(filename)
    if item == nil or item.specs == nil then
        return nil
    end

    local neededPower = item.specs.neededPower
    if type(neededPower) ~= "table" then
        return nil
    end

    local minPower = math.huge
    for _, value in pairs(neededPower.config or {}) do
        minPower = math.min(minPower, value)
    end
    if minPower == math.huge then
        minPower = neededPower.base
    end
    return tonumber(minPower)
end


function LeaseAssist:getVehicleMotorPowerKw(vehicle)
    if vehicle == nil or vehicle.spec_motorized == nil or vehicle.configFileName == nil then
        return nil
    end

    local item = self:resolveStoreItem(vehicle.configFileName)
    if item == nil then
        return nil
    end

    local motorConfigId = vehicle.configurations ~= nil and vehicle.configurations.motor or nil
    local motorConfigs = item.configurations ~= nil and item.configurations.motor or nil
    if motorConfigId ~= nil and motorConfigs ~= nil and motorConfigs[motorConfigId] ~= nil and motorConfigs[motorConfigId].power ~= nil then
        return tonumber(motorConfigs[motorConfigId].power)
    end

    return item.specs ~= nil and tonumber(item.specs.power) or nil
end


function LeaseAssist:isTowingSlotCategory(category)
    return LeaseAssist.TRACTOR_CATEGORIES[category or ""] == true or category == "TRUCKS"
end


function LeaseAssist:getOwnedVehiclesWithCategory(farmId)
    local result = {}
    if g_currentMission == nil or g_currentMission.vehicleSystem == nil then
        return result
    end

    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if vehicle.getOwnerFarmId ~= nil and vehicle:getOwnerFarmId() == farmId then
            local category = self:resolveStoreCategory(vehicle.configFileName)
            if category ~= nil then
                table.insert(result, {vehicle = vehicle, category = category})
            end
        end
    end

    return result
end


function LeaseAssist:findBestOwnCandidate(entry, ownVehicles, claimed, missionTypeName, hasSemiTrailerEntry, neededPowerKw)
    local rentalBrandIndex = self:getBrandIndex(entry.info.filename)
    local rentalPrice = self:getPrice(entry.info.filename)
    local bestCandidateIndex = nil
    local bestCandidatePriceDiff = nil

    for index, owned in ipairs(ownVehicles) do
        local eligible = not claimed[index]
            and (self:categoriesAreEquivalent(owned.category, entry.category, missionTypeName)
                or self:isTruckSubstitutableByTractor(owned.category, entry.category, hasSemiTrailerEntry))

        if eligible and neededPowerKw ~= nil and owned.vehicle.spec_motorized ~= nil then
            local ownPower = self:getVehicleMotorPowerKw(owned.vehicle)
            eligible = ownPower == nil or ownPower >= neededPowerKw
        end

        if eligible then
            if rentalBrandIndex ~= nil and self:getBrandIndex(owned.vehicle.configFileName) == rentalBrandIndex then
                return index
            end

            local ownPrice = self:getPrice(owned.vehicle.configFileName)
            local priceDiff = (rentalPrice ~= nil and ownPrice ~= nil) and math.abs(ownPrice-rentalPrice) or nil
            if bestCandidateIndex == nil or (priceDiff ~= nil and (bestCandidatePriceDiff == nil or priceDiff < bestCandidatePriceDiff)) then
                bestCandidateIndex = index
                bestCandidatePriceDiff = priceDiff
            end
        end
    end

    return bestCandidateIndex
end


function LeaseAssist:getEntryTowingDemand(entry)
    if entry.matchedOwn ~= nil then
        local vehicle = entry.matchedOwn.vehicle
        if vehicle.spec_motorized ~= nil then
            return false, nil
        end

        if LeaseAssist.HARVESTER_MOUNTED_CATEGORIES[entry.matchedOwn.category] == true then
            return false, nil
        end
        return true, self:getNeededPowerKwForFilename(vehicle.configFileName)
    end

    if entry.isMotorized or LeaseAssist.HARVESTER_MOUNTED_CATEGORIES[entry.category or ""] == true then
        return false, nil
    end
    return true, entry.neededPower
end


function LeaseAssist:computeVehicleFilterResult(mission, farmId, forced)
    local ownUsedNames = {}
    local stillRentedNames = {}
    local skippedAsUnneededNames = {}

    if mission == nil or mission.vehiclesToLoad == nil or #mission.vehiclesToLoad == 0 then
        return {entries = {}, keptEntries = {}, ownUsedNames = ownUsedNames, stillRentedNames = stillRentedNames, skippedAsUnneededNames = skippedAsUnneededNames}
    end

    forced = forced or self:getForcedRent(mission)

    local resolved = {}
    local hasSemiTrailerEntry = false
    for _, info in ipairs(mission.vehiclesToLoad) do
        local item = self:resolveStoreItem(info.filename)
        local category = item ~= nil and item.categoryName or nil
        local isMotorized = item ~= nil and item.specs ~= nil and item.specs.power ~= nil
        table.insert(resolved, {info = info, category = category, isMotorized = isMotorized, neededPower = self:getNeededPowerKwForFilename(info.filename), forced = forced[#resolved + 1] == true})
        if category == "TRAILERSSEMI" then
            hasSemiTrailerEntry = true
        end
    end

    local ownVehicles = self:getOwnedVehiclesWithCategory(farmId)
    local claimed = {}
    local missionTypeName = mission.type ~= nil and mission.type.name or nil

    for _, entry in ipairs(resolved) do
        if not entry.forced and entry.category ~= nil and entry.category ~= "WEIGHTS" and not self:isTowingSlotCategory(entry.category) then
            local index = self:findBestOwnCandidate(entry, ownVehicles, claimed, missionTypeName, hasSemiTrailerEntry, nil)
            if index ~= nil then
                entry.matchedOwn = ownVehicles[index]
                claimed[index] = true
            end
        end
    end

    local anyNeedsTowing = false
    local maxNeededPowerKw = nil
    for _, entry in ipairs(resolved) do
        if entry.category ~= "WEIGHTS" and not self:isTowingSlotCategory(entry.category) then
            local needsTowing, neededPower = self:getEntryTowingDemand(entry)
            if needsTowing then
                anyNeedsTowing = true
                if neededPower ~= nil and (maxNeededPowerKw == nil or neededPower > maxNeededPowerKw) then
                    maxNeededPowerKw = neededPower
                end
            end
        end
    end

    local anyTractorReplacedByOwn = false
    for _, entry in ipairs(resolved) do
        if not entry.forced and entry.category ~= nil and self:isTowingSlotCategory(entry.category) then
            local index = self:findBestOwnCandidate(entry, ownVehicles, claimed, missionTypeName, hasSemiTrailerEntry, maxNeededPowerKw)
            if index ~= nil then
                entry.matchedOwn = ownVehicles[index]
                claimed[index] = true
                if LeaseAssist.TRACTOR_CATEGORIES[entry.category] == true then
                    anyTractorReplacedByOwn = true
                end
            end
        end
    end

    local keptEntries = {}
    for _, entry in ipairs(resolved) do
        local isTractor = LeaseAssist.TRACTOR_CATEGORIES[entry.category or ""] == true
        local isWeight = entry.category == "WEIGHTS"

        if entry.matchedOwn ~= nil then
            entry.state = "own"
            table.insert(ownUsedNames, entry.matchedOwn.vehicle:getFullName())
        elseif not entry.forced and ((isTractor and not anyNeedsTowing) or (isWeight and (anyTractorReplacedByOwn or not anyNeedsTowing))) then
            entry.state = "unneeded"
            table.insert(skippedAsUnneededNames, self:getDisplayName(entry.info.filename))
        else
            entry.state = "rent"
            table.insert(keptEntries, entry.info)
            table.insert(stillRentedNames, self:getDisplayName(entry.info.filename))
        end
    end

    return {entries = resolved, keptEntries = keptEntries, ownUsedNames = ownUsedNames, stillRentedNames = stillRentedNames, skippedAsUnneededNames = skippedAsUnneededNames}
end


function LeaseAssist:filterVehiclesToLoad(mission, farmId)
    local result = self:computeVehicleFilterResult(mission, farmId)
    if mission ~= nil then
        mission.vehiclesToLoad = result.keptEntries
    end
    return result.ownUsedNames, result.stillRentedNames, result.skippedAsUnneededNames
end
