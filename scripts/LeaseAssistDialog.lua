LeaseAssistDialog = {}
local LeaseAssistDialog_mt = Class(LeaseAssistDialog, MessageDialog)
LeaseAssistDialog.NAME = "LeaseAssistDialog"
local modDirectory = g_currentModDirectory


function LeaseAssistDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or LeaseAssistDialog_mt)
    self.rows = {}
    return self
end


function LeaseAssistDialog.register()
    g_gui:loadProfiles(modDirectory .. "gui/guiProfiles.xml")
    g_gui:loadGui(modDirectory .. "gui/LeaseAssistDialog.xml", LeaseAssistDialog.NAME, LeaseAssistDialog.new())
end


function LeaseAssistDialog.show(mission, onClosed)
    local dialog = g_gui:showDialog(LeaseAssistDialog.NAME)
    if dialog ~= nil and dialog.target ~= nil then
        dialog.target:setMission(mission, onClosed)
    end
end


function LeaseAssistDialog:onCreate()
    LeaseAssistDialog:superClass().onCreate(self)
end


function LeaseAssistDialog:onGuiSetupFinished()
    LeaseAssistDialog:superClass().onGuiSetupFinished(self)
    self.equipmentList:setDataSource(self)
    self.equipmentList:setDelegate(self)
end


function LeaseAssistDialog:setMission(mission, onClosed)
    self.mission = mission
    self.onClosedCallback = onClosed
    self:refresh()
    FocusManager:setFocus(self.equipmentList)
end


function LeaseAssistDialog:refresh()
    self.rows = g_leaseAssist:getSelectionRows(self.mission)
    self.equipmentList:reloadData()
    local cost = g_leaseAssist:getLeaseCost(self.mission)
    if cost ~= nil then
        self.costText:setText(string.format(g_i18n:getText("la_dialog_cost"), g_i18n:formatMoney(cost, 0, true, true)))
    else
        self.costText:setText("")
    end
end


function LeaseAssistDialog:getNumberOfSections()
    return 1
end


function LeaseAssistDialog:getNumberOfItemsInSection(list, section)
    return #self.rows
end


function LeaseAssistDialog:populateCellForItemInSection(list, section, index, cell)
    local row = self.rows[index]
    if row == nil then
        return
    end

    local icon = cell:getAttribute("icon")
    icon:setVisible(row.image ~= nil)
    if row.image ~= nil then
        icon:setImageFilename(row.image)
    end
    cell:getAttribute("device"):setText(row.name)

    for _, state in ipairs({"own", "rent", "unneeded"}) do
        local element = cell:getAttribute(state)
        element:setVisible(row.state == state)
        element:setText(row.label)
    end
end


function LeaseAssistDialog:toggleRow(index)
    local row = self.rows[index]
    if row == nil or not row.canToggle then
        return
    end
    g_leaseAssist:setForcedRent(self.mission, index, not row.forced)
    self:refresh()
end


function LeaseAssistDialog:onClickRow(list, section, index)
    self:toggleRow(index)
end


function LeaseAssistDialog:onClickToggle()
    self:toggleRow(self.equipmentList.selectedIndex)
end


function LeaseAssistDialog:setAll(rent)
    for index, row in ipairs(self.rows) do
        if row.canToggle then
            g_leaseAssist:setForcedRent(self.mission, index, rent)
        end
    end
    self:refresh()
end


function LeaseAssistDialog:onClickAllOwn()
    self:setAll(false)
end


function LeaseAssistDialog:onClickAllRent()
    self:setAll(true)
end


function LeaseAssistDialog:onClickBack()
    self:close()
end


function LeaseAssistDialog:onClose()
    LeaseAssistDialog:superClass().onClose(self)
    local callback = self.onClosedCallback
    self.onClosedCallback = nil
    if callback ~= nil then
        callback()
    end
end
