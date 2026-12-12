--
-- Registriert die Haspelautomatik und haengt sie an alle Fahrzeugtypen mit
-- Schneidwerk (Cutter) und Hydraulik-Funktionen (Cylindered) an.
--

local modName = g_currentModName
local modDirectory = g_currentModDirectory

source(modDirectory .. "scripts/ReelAutomationEvent.lua")
source(modDirectory .. "scripts/ReelAutomationHud.lua")
source(modDirectory .. "scripts/ReelAutomationExtras.lua")

-- Querneigung: nach dem Zuruecksetzen der Gelenk-Drehung durch das Spiel
-- unsere Neigung wieder auftragen
if AttacherJoints ~= nil and AttacherJoints.updateAttacherJointRotation ~= nil then
    AttacherJoints.updateAttacherJointRotation = Utils.appendedFunction(AttacherJoints.updateAttacherJointRotation,
        function(vehicle, jointDesc, object)
            if ReelAutomationExtras ~= nil then
                ReelAutomationExtras.applyRoll(vehicle, jointDesc, object)
            end
        end)
end

g_specializationManager:addSpecialization("reelAutomation", "ReelAutomation", modDirectory .. "scripts/ReelAutomation.lua", nil)

local function getSpecName()
    -- je nach Spielversion mit oder ohne Mod-Prefix registriert
    local prefixed = modName .. ".reelAutomation"
    if g_specializationManager:getSpecializationByName(prefixed) ~= nil then
        return prefixed
    end
    return "reelAutomation"
end

local function addToVehicleTypes(typeManager)
    if typeManager.typeName ~= "vehicle" then
        return
    end

    local specName = getSpecName()
    local count = 0

    for typeName, typeEntry in pairs(typeManager:getTypes()) do
        if typeEntry.specializations ~= nil
            and SpecializationUtil.hasSpecialization(Cutter, typeEntry.specializations)
            and SpecializationUtil.hasSpecialization(Cylindered, typeEntry.specializations)
            and (typeEntry.specializationsByName == nil or typeEntry.specializationsByName[specName] == nil) then
            typeManager:addSpecialization(typeName, specName)
            count = count + 1
        end
    end

    print(string.format("[ReelAutomation] an %d Fahrzeugtyp(en) angehaengt (%s)", count, specName))
end

if TypeManager.validateTypes ~= nil then
    TypeManager.validateTypes = Utils.prependedFunction(TypeManager.validateTypes, addToVehicleTypes)
else
    TypeManager.finalizeTypes = Utils.prependedFunction(TypeManager.finalizeTypes, addToVehicleTypes)
end
