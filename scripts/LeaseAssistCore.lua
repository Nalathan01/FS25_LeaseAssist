LeaseAssist = {}
LeaseAssist.LOG_PREFIX = "[Lease Assist]"

local LeaseAssist_mt = Class(LeaseAssist)


function LeaseAssist:logError(message)
    Logging.error("%s", message)
end


LeaseAssist.INFO_DIALOG_SUPPRESS_MS = 2000
local originalInfoDialogShow = nil


function LeaseAssist:installInfoDialogSuppression()
    if InfoDialog == nil or InfoDialog.show == nil then
        self:logError(string.format("%s InfoDialog nicht gefunden, Unterdrueckung nicht installiert", self.LOG_PREFIX))
        return
    end

    originalInfoDialogShow = InfoDialog.show
    InfoDialog.show = function(text, ...)
        if LeaseAssist.suppressInfoDialogMsRemaining ~= nil and LeaseAssist.suppressInfoDialogMsRemaining > 0
            and g_i18n ~= nil and text == g_i18n:getText("contract_vehiclesAtShop") then
            LeaseAssist.suppressInfoDialogMsRemaining = 0
            return
        end
        return originalInfoDialogShow(text, ...)
    end
end


function LeaseAssist:showOwnMessageAndSuppressVanilla(message)
    LeaseAssist.suppressInfoDialogMsRemaining = LeaseAssist.INFO_DIALOG_SUPPRESS_MS
    if originalInfoDialogShow ~= nil then
        originalInfoDialogShow(message)
    end
end


function LeaseAssist:update(dt)
    if LeaseAssist.suppressInfoDialogMsRemaining ~= nil and LeaseAssist.suppressInfoDialogMsRemaining > 0 then
        LeaseAssist.suppressInfoDialogMsRemaining = LeaseAssist.suppressInfoDialogMsRemaining-dt
    end
end


function LeaseAssist.new()
    local self = setmetatable({}, LeaseAssist_mt)

    self.isServer = false
    self.isClient = false
    self.isLoaded = false

    LeaseAssist.suppressInfoDialogMsRemaining = 0

    return self
end


function LeaseAssist:loadMap(name)
    self.isServer = g_server ~= nil
    self.isClient = g_client ~= nil
    self.isLoaded = true
    self:resetSelections()

    self:installSpawnVehiclesHook()
    self:installMissionStartConnectionHook()
    self:installVehicleCostPreviewHook()
    if self.isClient then
        self:installInfoDialogSuppression()
        self:installContractDetailsPreviewHook()
        self:installLeaseButtonHook()
        LeaseAssistDialog.register()
    end
end


function LeaseAssist:deleteMap()
end


local leaseAssistInstance = LeaseAssist.new()
g_leaseAssist = leaseAssistInstance
addModEventListener(leaseAssistInstance)
