--
-- ReelAutomation (Haspelautomatik)
-- Specialization fuer Schneidwerke (Cutter + Cylindered).
--
--  * Pos 1 = Haspelstellung beim AUSHEBEN (Vorgewende)
--  * Pos 2 = Haspelstellung beim ABSENKEN (Arbeitsstellung)
--
-- Der Spieler stellt die Haspel von Hand ein und speichert die Stellung im HUD
-- (SET). Gemerkt wird die Stellung aller Haspel-Funktionen (Hoehe AXIS_CUTTER_REEL2,
-- vor/zurueck AXIS_CUTTER_REEL). Hat das Schneidwerk keine so markierten
-- Funktionen, werden alle steuerbaren Hydraulik-Funktionen genommen.
--
-- Beim Wechsel ausgehoben <-> abgesenkt faehrt die Haspel auf die passende
-- Stellung. Gefahren werden nur Funktionen, die sich zwischen Pos 1 und Pos 2
-- unterscheiden. Bewegt der Spieler selbst, bricht die Fahrt ab.
-- Gesteuert wird nur auf dem Server, das Spiel gleicht die Stellung ab.
--

ReelAutomation = {}
local RA = ReelAutomation

RA.MOD_NAME = g_currentModName
RA.SPEC_NAME = (g_currentModName or "FS25_ReelAutomation") .. ".reelAutomation"

RA.POS_RAISED  = 1 -- ausgehoben
RA.POS_LOWERED = 2 -- abgesenkt

RA.TOLERANCE      = 0.004 -- Zielgenauigkeit (Anteil des Verstellbereichs)
RA.MIN_DIFFERENCE = 0.01  -- Funktionen, die sich zwischen Pos 1 und 2 weniger unterscheiden, bleiben stehen
RA.MOVE_TIMEOUT   = 15000 -- ms, laenger faehrt die Automatik nicht
RA.RAISE_DELAY    = 600   -- ms nach dem Ausheben, bis die Haspel auf Pos 1 faehrt
RA.LOWER_DELAY    = 600   -- ms nach dem Absenken, bis die Haspel auf Pos 2 faehrt

local function txt(key, fallback)
    if g_i18n ~= nil and g_i18n:hasText(key) then
        return g_i18n:getText(key)
    end
    return fallback
end
RA.txt = txt

---------------------------------------------------------------------------
-- Moving Tools
---------------------------------------------------------------------------
local function hasRange(tool)
    return (tool.rotMin ~= nil and tool.rotMax ~= nil and tool.rotSpeed ~= nil)
        or (tool.transMin ~= nil and tool.transMax ~= nil and tool.transSpeed ~= nil)
        or (tool.animName ~= nil and tool.animSpeed ~= nil)
end

local function isControllableTool(tool)
    return tool ~= nil and tool.node ~= nil and tool.axisActionIndex ~= nil and hasRange(tool)
end

-- "height" (AXIS_CUTTER_REEL2 / REEL_TRANSLATE_Y), "fore" (AXIS_CUTTER_REEL / REEL_TRANSLATE_X) oder nil
local function getReelKind(tool)
    local axis = tool.axis
    if axis == nil and InputAction ~= nil then
        if InputAction.AXIS_CUTTER_REEL2 ~= nil and tool.axisActionIndex == InputAction.AXIS_CUTTER_REEL2 then
            axis = "AXIS_CUTTER_REEL2"
        elseif InputAction.AXIS_CUTTER_REEL ~= nil and tool.axisActionIndex == InputAction.AXIS_CUTTER_REEL then
            axis = "AXIS_CUTTER_REEL"
        end
    end
    local icon = tool.axisActionIcon
    if type(icon) == "string" then
        if string.find(icon, "REEL_TRANSLATE_Y") then
            return "height"
        elseif string.find(icon, "REEL_TRANSLATE_X") then
            return "fore"
        end
    end
    if type(axis) == "string" and string.find(axis, "REEL") then
        if string.find(axis, "REEL2") then
            return "height"
        end
        return "fore"
    end
    return nil
end

local function getState(self, tool)
    return Cylindered.getMovingToolState(self, tool)
end

local function stop(tool)
    tool.curTargetPosition = nil
    tool.curTargetDirection = nil
end

-- Tool Richtung Ziel fahren lassen; true = angekommen
local function driveTo(self, tool, target)
    local diff = target - getState(self, tool)
    if math.abs(diff) <= RA.TOLERANCE then
        stop(tool)
        return true
    end
    local speed = math.max(0.15, math.min(1, math.abs(diff) * 8))
    tool.curTargetPosition = target
    tool.curTargetDirection = diff > 0 and speed or -speed
    return false
end

local function driveAll(self, spec, states)
    local done = true
    for index, target in pairs(states) do
        local tool = spec.tools[index]
        if tool ~= nil then
            local isActive = self.getIsMovingToolActive == nil or self:getIsMovingToolActive(tool)
            if isActive then
                if not driveTo(self, tool, target) then
                    done = false
                end
            else
                stop(tool)
            end
        end
    end
    return done
end

local function stopAll(spec)
    for _, tool in pairs(spec.tools) do
        stop(tool)
    end
end

local function snapshot(self, spec)
    local states = {}
    for index, tool in pairs(spec.tools) do
        states[index] = getState(self, tool)
    end
    return states
end

local function isPlayerMoving(spec)
    for _, tool in pairs(spec.tools) do
        if tool.move ~= nil and tool.move ~= 0 then
            return true
        end
    end
    return false
end

local function encodeStates(states)
    local parts = {}
    for index, value in pairs(states) do
        parts[#parts + 1] = string.format("%d:%.4f", index, value)
    end
    return table.concat(parts, " ")
end

local function decodeStates(text)
    if text == nil or text == "" then
        return nil
    end
    local states = {}
    for i, v in string.gmatch(text, "(%d+):(%-?[%d%.]+)") do
        states[tonumber(i)] = tonumber(v)
    end
    return next(states) ~= nil and states or nil
end

---------------------------------------------------------------------------
-- Anzeige-Texte: "H 45 %  V 30 %" (Hoehe / vor-zurueck in % des Verstellbereichs)
---------------------------------------------------------------------------
function RA.buildLabel(spec, states)
    if states == nil then
        return nil
    end
    local parts = {}
    if spec.heightIndex ~= nil and states[spec.heightIndex] ~= nil then
        parts[#parts + 1] = string.format("%s %d%%", txt("ra_short_height", "H"), math.floor(states[spec.heightIndex] * 100 + 0.5))
    end
    if spec.foreIndex ~= nil and states[spec.foreIndex] ~= nil then
        parts[#parts + 1] = string.format("%s %d%%", txt("ra_short_fore", "V"), math.floor(states[spec.foreIndex] * 100 + 0.5))
    end
    if #parts == 0 then
        -- keine Haspel-Achse erkannt: Funktion mit der kleinsten Nummer
        local best = nil
        for index, _ in pairs(states) do
            if best == nil or index < best then
                best = index
            end
        end
        if best ~= nil then
            parts[1] = string.format("%d%%", math.floor(states[best] * 100 + 0.5))
        end
    end
    return table.concat(parts, "  ")
end

---------------------------------------------------------------------------
-- Specialization
---------------------------------------------------------------------------
function RA.initSpecialization()
    if Vehicle ~= nil and Vehicle.xmlSchemaSavegame ~= nil then
        local base = "vehicles.vehicle(?)." .. RA.SPEC_NAME
        Vehicle.xmlSchemaSavegame:register(XMLValueType.BOOL, base .. "#enabled", "Haspelautomatik an", true)
        Vehicle.xmlSchemaSavegame:register(XMLValueType.STRING, base .. "#pos1", "Haspelstellung ausgehoben")
        Vehicle.xmlSchemaSavegame:register(XMLValueType.STRING, base .. "#pos2", "Haspelstellung abgesenkt")
        Vehicle.xmlSchemaSavegame:register(XMLValueType.BOOL, base .. "#reelSpeed", "Haspeldrehzahl nach Fahrgeschwindigkeit", true)
        Vehicle.xmlSchemaSavegame:register(XMLValueType.FLOAT, base .. "#reelManual", "Haspeldrehzahl von Hand (Faktor)", 1)
        Vehicle.xmlSchemaSavegame:register(XMLValueType.FLOAT, base .. "#reelAutoScale", "Korrektur der Haspeldrehzahl im AUTO-Modus (Faktor)", 1)
        Vehicle.xmlSchemaSavegame:register(XMLValueType.FLOAT, base .. "#liftLimit", "Aushubhoehe (Anteil des vollen Aushubs)", 1)
        Vehicle.xmlSchemaSavegame:register(XMLValueType.BOOL, base .. "#damping", "Daempfung im ausgehobenen Zustand", false)
        Vehicle.xmlSchemaSavegame:register(XMLValueType.BOOL, base .. "#tilt", "Querneigung an den Boden anpassen", true)
    end
end

function RA.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(Cutter, specializations)
       and SpecializationUtil.hasSpecialization(Cylindered, specializations)
end

function RA.registerFunctions(vehicleType)
    SpecializationUtil.registerFunction(vehicleType, "raSetEnabled", RA.raSetEnabled)
    SpecializationUtil.registerFunction(vehicleType, "raSetPosition", RA.raSetPosition)
    SpecializationUtil.registerFunction(vehicleType, "raSetReelSpeedEnabled", RA.raSetReelSpeedEnabled)
    SpecializationUtil.registerFunction(vehicleType, "raSetTiltEnabled", RA.raSetTiltEnabled)
    SpecializationUtil.registerFunction(vehicleType, "raSetReelManual", RA.raSetReelManual)
    SpecializationUtil.registerFunction(vehicleType, "raSetReelAutoScale", RA.raSetReelAutoScale)
    SpecializationUtil.registerFunction(vehicleType, "raSetLiftLimit", RA.raSetLiftLimit)
    SpecializationUtil.registerFunction(vehicleType, "raSetDampingEnabled", RA.raSetDampingEnabled)
end

function RA.registerEventListeners(vehicleType)
    for _, name in ipairs({ "onLoad", "onPostLoad", "onUpdate", "onRegisterActionEvents", "onReadStream", "onWriteStream" }) do
        SpecializationUtil.registerEventListener(vehicleType, name, RA)
    end
end

function RA:onLoad(savegame)
    self.spec_reelAuto = {
        enabled = true,
        tools = nil,          -- [movingToolIndex] = tool
        heightIndex = nil,
        foreIndex = nil,
        positions = {},       -- [1|2] = { [index] = state }   (nur Server/Host verlaesslich)
        isSet = { false, false },
        labels = {},
        lastLowered = nil,
        moving = nil,         -- Ziel-Position, die gerade angefahren wird
        moveTarget = nil,
        moveStart = 0,
        actionEvents = {},
        reelSpeedEnabled = true, -- true = AUTO (nach Fahrgeschwindigkeit), false = MAN
        reelManual = 1.0,        -- Haspeldrehzahl von Hand (Faktor, 1 = Original)
        reelAutoScale = 1.0,     -- Korrektur im AUTO-Modus (Faktor auf die Automatik)
        tiltEnabled = true,      -- Querneigung +-5 Grad an den Boden
        liftLimit = 1.0,         -- Aushubhoehe (Anteil des vollen Aushubs, 1 = voll)
        dampingEnabled = false   -- Daempfung im ausgehobenen Zustand
    }
    -- Haspel-Rotationsnodes aus der XML (solange sie noch offen ist)
    ReelAutomationExtras.loadReelNodes(self)
end

function RA:onPostLoad(savegame)
    local spec = self.spec_reelAuto
    local cyl = self.spec_cylindered

    ReelAutomationExtras.initTilt(self)
    ReelAutomationExtras.linkReelAnimations(self)

    local reelTools, allTools = {}, {}
    for index, tool in ipairs(cyl ~= nil and cyl.movingTools or {}) do
        if isControllableTool(tool) then
            allTools[index] = tool
            local kind = getReelKind(tool)
            if kind ~= nil then
                reelTools[index] = tool
                if kind == "height" and spec.heightIndex == nil then
                    spec.heightIndex = index
                elseif kind == "fore" and spec.foreIndex == nil then
                    spec.foreIndex = index
                end
            end
        end
    end

    if next(reelTools) ~= nil then
        spec.tools = reelTools
    elseif next(allTools) ~= nil then
        spec.tools = allTools
    end

    -- HUD/Tasten nur, wenn das Schneidwerk irgendetwas davon kann
    spec.hasFeatures = spec.tools ~= nil or spec.reelNodes ~= nil or spec.tilt ~= nil
    if not spec.hasFeatures then
        return
    end

    if savegame ~= nil and savegame.xmlFile ~= nil and savegame.key ~= nil then
        local key = savegame.key .. "." .. RA.SPEC_NAME
        local enabled = savegame.xmlFile:getValue(key .. "#enabled")
        if enabled ~= nil then
            spec.enabled = enabled
        end
        local reelSpeed = savegame.xmlFile:getValue(key .. "#reelSpeed")
        if reelSpeed ~= nil then
            spec.reelSpeedEnabled = reelSpeed
        end
        local reelManual = savegame.xmlFile:getValue(key .. "#reelManual")
        if reelManual ~= nil then
            spec.reelManual = RA.clampReelManual(reelManual)
        end
        local reelAutoScale = savegame.xmlFile:getValue(key .. "#reelAutoScale")
        if reelAutoScale ~= nil then
            spec.reelAutoScale = RA.clampReelAutoScale(reelAutoScale)
        end
        local tilt = savegame.xmlFile:getValue(key .. "#tilt")
        if tilt ~= nil then
            spec.tiltEnabled = tilt
        end
        local liftLimit = savegame.xmlFile:getValue(key .. "#liftLimit")
        if liftLimit ~= nil then
            spec.liftLimit = RA.clampLiftLimit(liftLimit)
        end
        local damping = savegame.xmlFile:getValue(key .. "#damping")
        if damping ~= nil then
            spec.dampingEnabled = damping
        end
        ReelAutomationExtras.applyLiftLimit(self)
        for which = 1, (spec.tools ~= nil and 2 or 0) do
            local states = decodeStates(savegame.xmlFile:getValue(key .. "#pos" .. which))
            if states ~= nil then
                -- nur Funktionen, die es (noch) gibt
                for index, _ in pairs(states) do
                    if spec.tools[index] == nil then
                        states[index] = nil
                    end
                end
                if next(states) ~= nil then
                    spec.positions[which] = states
                    spec.isSet[which] = true
                    spec.labels[which] = RA.buildLabel(spec, states)
                end
            end
        end
    end
end

function RA:saveToXMLFile(xmlFile, key, usedModNames)
    local spec = self.spec_reelAuto
    if spec == nil or not spec.hasFeatures then
        return
    end
    xmlFile:setValue(key .. "#enabled", spec.enabled)
    xmlFile:setValue(key .. "#reelSpeed", spec.reelSpeedEnabled)
    xmlFile:setValue(key .. "#reelManual", spec.reelManual)
    xmlFile:setValue(key .. "#reelAutoScale", spec.reelAutoScale)
    xmlFile:setValue(key .. "#tilt", spec.tiltEnabled)
    xmlFile:setValue(key .. "#liftLimit", spec.liftLimit)
    xmlFile:setValue(key .. "#damping", spec.dampingEnabled)
    for which = 1, 2 do
        if spec.positions[which] ~= nil then
            xmlFile:setValue(key .. "#pos" .. which, encodeStates(spec.positions[which]))
        end
    end
end

---------------------------------------------------------------------------
-- An/Aus und SET (mit Multiplayer-Event)
---------------------------------------------------------------------------
function RA:raSetEnabled(enabled, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil or spec.enabled == enabled then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_ENABLE, enabled, noEventSend)
    spec.enabled = enabled
    if not enabled and spec.tools ~= nil and spec.moving ~= nil then
        stopAll(spec)
        spec.moving = nil
    end
    RA.updateActionText(self)
end

function RA:raSetReelSpeedEnabled(enabled, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil or spec.reelSpeedEnabled == enabled then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_REEL_SPEED, enabled, noEventSend)
    spec.reelSpeedEnabled = enabled
end

RA.REEL_MANUAL_MIN  = 0.2
RA.REEL_MANUAL_MAX  = 2.0
RA.REEL_MANUAL_STEP = 0.05

function RA.clampReelManual(value)
    value = math.max(RA.REEL_MANUAL_MIN, math.min(RA.REEL_MANUAL_MAX, value))
    return math.floor(value / RA.REEL_MANUAL_STEP + 0.5) * RA.REEL_MANUAL_STEP
end

-- Haspeldrehzahl von Hand (Faktor); schaltet auf MAN
function RA:raSetReelManual(value, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil then
        return
    end
    value = RA.clampReelManual(value)
    if spec.reelSpeedEnabled then
        self:raSetReelSpeedEnabled(false, noEventSend)
    end
    if math.abs(spec.reelManual - value) < 0.001 then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_REEL_MANUAL, math.floor(value * 100 + 0.5), noEventSend)
    spec.reelManual = value
end

RA.REEL_AUTO_SCALE_MIN = 0.5
RA.REEL_AUTO_SCALE_MAX = 2.0

function RA.clampReelAutoScale(value)
    value = math.max(RA.REEL_AUTO_SCALE_MIN, math.min(RA.REEL_AUTO_SCALE_MAX, value))
    return math.floor(value / RA.REEL_MANUAL_STEP + 0.5) * RA.REEL_MANUAL_STEP
end

-- Korrektur im AUTO-Modus: die Automatik bleibt an, ihr Ergebnis wird mit
-- diesem Faktor multipliziert (1.10 = immer 10 % schneller)
function RA:raSetReelAutoScale(value, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil then
        return
    end
    value = RA.clampReelAutoScale(value)
    if math.abs(spec.reelAutoScale - value) < 0.001 then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_REEL_AUTO_SCALE, math.floor(value * 100 + 0.5), noEventSend)
    spec.reelAutoScale = value
end

-- - / + : im AUTO-Modus Korrektur der Automatik, im MAN-Modus feste Drehzahl
function RA.changeReelManual(self, direction)
    local spec = self.spec_reelAuto
    if spec == nil or spec.reelNodes == nil then
        return
    end
    if spec.reelSpeedEnabled then
        self:raSetReelAutoScale(spec.reelAutoScale + direction * RA.REEL_MANUAL_STEP)
    else
        self:raSetReelManual(spec.reelManual + direction * RA.REEL_MANUAL_STEP)
    end
end

-- Aushubhoehe: 100 % = voller Aushub, weniger = Schneidwerk steigt nicht ganz hoch.
-- Gilt ab dem naechsten Absenken + Ausheben.
RA.LIFT_LIMIT_MIN  = 0.3
RA.LIFT_LIMIT_STEP = 0.05

function RA.clampLiftLimit(value)
    value = math.max(RA.LIFT_LIMIT_MIN, math.min(1, value))
    return math.floor(value / RA.LIFT_LIMIT_STEP + 0.5) * RA.LIFT_LIMIT_STEP
end

function RA:raSetLiftLimit(value, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil then
        return
    end
    value = RA.clampLiftLimit(value)
    if math.abs(spec.liftLimit - value) < 0.001 then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_LIFT_LIMIT, math.floor(value * 100 + 0.5), noEventSend)
    spec.liftLimit = value
    ReelAutomationExtras.applyLiftLimit(self)
end

function RA.changeLiftLimit(self, direction)
    local spec = self.spec_reelAuto
    if spec ~= nil then
        self:raSetLiftLimit(spec.liftLimit + direction * RA.LIFT_LIMIT_STEP)
    end
end

function RA:raSetDampingEnabled(enabled, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil or spec.dampingEnabled == enabled then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_DAMPING, enabled, noEventSend)
    spec.dampingEnabled = enabled
end

function RA:raSetTiltEnabled(enabled, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil or spec.tiltEnabled == enabled then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_TILT, enabled, noEventSend)
    spec.tiltEnabled = enabled
end

-- aktuelle Haspelstellung als Pos 1 (ausgehoben) bzw. Pos 2 (abgesenkt) merken
function RA:raSetPosition(which, noEventSend)
    local spec = self.spec_reelAuto
    if spec == nil or spec.tools == nil or (which ~= 1 and which ~= 2) then
        return
    end
    ReelAutomationEvent.sendEvent(self, ReelAutomationEvent.TYPE_SET, which, noEventSend)

    local states = snapshot(self, spec)
    spec.positions[which] = states
    spec.isSet[which] = true
    spec.labels[which] = RA.buildLabel(spec, states)

    if self.isServer and spec.moving ~= nil then
        stopAll(spec)
        spec.moving = nil
    end

    if self.isClient and noEventSend ~= true and g_currentMission ~= nil and g_currentMission.showBlinkingWarning ~= nil then
        local name = which == 1 and txt("ra_pos1", "Pos 1 (ausgehoben)") or txt("ra_pos2", "Pos 2 (abgesenkt)")
        g_currentMission:showBlinkingWarning(string.format(txt("ra_saved", "Haspel: %s gespeichert"), name), 1500)
    end
end

---------------------------------------------------------------------------
-- Steuerung
---------------------------------------------------------------------------
-- Zielstellung: nur Funktionen, die sich zwischen Pos 1 und Pos 2 unterscheiden
local function getTargetStates(spec, which)
    local target = spec.positions[which]
    if target == nil then
        return nil
    end
    local other = spec.positions[3 - which]
    local states = {}
    for index, value in pairs(target) do
        local ref = other ~= nil and other[index] or nil
        if ref == nil or math.abs(value - ref) >= RA.MIN_DIFFERENCE then
            states[index] = value
        end
    end
    return next(states) ~= nil and states or nil
end

function RA.getIsHeaderLowered(self)
    if self.getIsLowered == nil then
        return false
    end
    return self:getIsLowered(false) == true
end

function RA:onUpdate(dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)
    local spec = self.spec_reelAuto
    if spec == nil or not spec.hasFeatures then
        return
    end
    if self.isServer and spec.tools ~= nil then
        RA.updatePositions(self, spec, dt)
    end
    if self.isServer and spec.tilt ~= nil then
        ReelAutomationExtras.updateTilt(self, spec, dt)
    end
    if self.isClient and spec.reelNodes ~= nil then
        ReelAutomationExtras.updateReelSpeed(self, spec, dt)
    end
    if self.isServer then
        ReelAutomationExtras.updateDamping(self, spec)
    end
end

-- Haspelstellung Pos 1 / Pos 2 beim Ausheben / Absenken (nur Server)
function RA.updatePositions(self, spec, dt)

    local lowered = RA.getIsHeaderLowered(self)
    if spec.lastLowered == nil then
        spec.lastLowered = lowered
        return
    end

    if lowered ~= spec.lastLowered then
        spec.lastLowered = lowered
        -- erst nach einer kurzen Verzoegerung losfahren; wird vorher wieder
        -- umgeschaltet, gilt nur der neue Zustand
        spec.pending = nil
        if spec.enabled then
            spec.pending = lowered and RA.POS_LOWERED or RA.POS_RAISED
            spec.pendingSince = g_time
        end
    end

    if spec.pending ~= nil then
        local delay = spec.pending == RA.POS_LOWERED and RA.LOWER_DELAY or RA.RAISE_DELAY
        if not spec.enabled or isPlayerMoving(spec) then
            spec.pending = nil
        elseif g_time - spec.pendingSince >= delay then
            local states = getTargetStates(spec, spec.pending)
            if states ~= nil then
                spec.moving = spec.pending
                spec.moveTarget = states
                spec.moveStart = g_time
            end
            spec.pending = nil
        else
            -- eine laufende Fahrt in die alte Richtung sofort stoppen
            if spec.moving ~= nil and spec.moving ~= spec.pending then
                stopAll(spec)
                spec.moving = nil
            end
            self:raiseActive()
        end
    end

    if spec.moving ~= nil then
        if isPlayerMoving(spec) then
            -- Spieler greift ein: Fahrt abbrechen
            stopAll(spec)
            spec.moving = nil
        elseif driveAll(self, spec, spec.moveTarget) or g_time - spec.moveStart > RA.MOVE_TIMEOUT then
            stopAll(spec)
            spec.moving = nil
        else
            self:raiseActive()
        end
    end
end

---------------------------------------------------------------------------
-- Multiplayer: Anfangszustand fuer beitretende Spieler
---------------------------------------------------------------------------
function RA:onReadStream(streamId, connection)
    local spec = self.spec_reelAuto
    spec.enabled = streamReadBool(streamId)
    spec.reelSpeedEnabled = streamReadBool(streamId)
    spec.reelManual = streamReadUInt16(streamId) / 100
    spec.reelAutoScale = streamReadUInt16(streamId) / 100
    spec.tiltEnabled = streamReadBool(streamId)
    spec.liftLimit = streamReadUInt16(streamId) / 100
    spec.dampingEnabled = streamReadBool(streamId)
    ReelAutomationExtras.applyLiftLimit(self)
    for which = 1, 2 do
        spec.isSet[which] = streamReadBool(streamId)
        local label = streamReadString(streamId)
        spec.labels[which] = label ~= "" and label or nil
    end
end

function RA:onWriteStream(streamId, connection)
    local spec = self.spec_reelAuto
    streamWriteBool(streamId, spec.enabled)
    streamWriteBool(streamId, spec.reelSpeedEnabled)
    streamWriteUInt16(streamId, math.floor(spec.reelManual * 100 + 0.5))
    streamWriteUInt16(streamId, math.floor(spec.reelAutoScale * 100 + 0.5))
    streamWriteBool(streamId, spec.tiltEnabled)
    streamWriteUInt16(streamId, math.floor(spec.liftLimit * 100 + 0.5))
    streamWriteBool(streamId, spec.dampingEnabled)
    for which = 1, 2 do
        streamWriteBool(streamId, spec.isSet[which] == true)
        streamWriteString(streamId, spec.labels[which] or "")
    end
end

---------------------------------------------------------------------------
-- Tastenbelegung
---------------------------------------------------------------------------
function RA:onRegisterActionEvents(isActiveForInput, isActiveForInputIgnoreSelection)
    if not self.isClient then
        return
    end
    local spec = self.spec_reelAuto
    if spec == nil then
        return
    end

    self:clearActionEventsTable(spec.actionEvents)
    spec.toggleEventId = nil

    if isActiveForInputIgnoreSelection and spec.hasFeatures then
        local function add(action, callback, prio)
            if action == nil then
                return nil
            end
            local _, id = self:addActionEvent(spec.actionEvents, action, self, callback, false, true, false, true, nil)
            if id ~= nil then
                g_inputBinding:setActionEventTextPriority(id, prio)
            end
            return id
        end
        -- wie bei der Auto-Teilbreitenschaltung: An/Aus (Strg + K) und
        -- HUD-Maus-Modus (Strg + J) in der Tastenhilfe
        spec.toggleEventId = add(InputAction.RA_TOGGLE, RA.actionEventToggle, GS_PRIO_NORMAL)
        add(InputAction.RA_HUD_MOUSE, RA.actionEventHudMouse, GS_PRIO_LOW)
        -- optionale SET-Tasten (ohne Standardbelegung) nicht in der Tastenhilfe
        local id1 = add(InputAction.RA_SET_POS1, RA.actionEventSetPos1, GS_PRIO_VERY_LOW)
        local id2 = add(InputAction.RA_SET_POS2, RA.actionEventSetPos2, GS_PRIO_VERY_LOW)
        -- Haspeldrehzahl von Hand (ohne Standardbelegung)
        local id3, id4 = nil, nil
        if spec.reelNodes ~= nil then
            id3 = add(InputAction.RA_REEL_FASTER, RA.actionEventReelFaster, GS_PRIO_VERY_LOW)
            id4 = add(InputAction.RA_REEL_SLOWER, RA.actionEventReelSlower, GS_PRIO_VERY_LOW)
        end
        for _, id in ipairs({ id1, id2, id3, id4 }) do
            if id ~= nil then
                g_inputBinding:setActionEventTextVisibility(id, false)
            end
        end
        RA.updateActionText(self)
    end
end

function RA.actionEventToggle(self, actionName, inputValue, callbackState, isAnalog)
    self:raSetEnabled(not self.spec_reelAuto.enabled)
end

function RA.actionEventSetPos1(self, actionName, inputValue, callbackState, isAnalog)
    self:raSetPosition(RA.POS_RAISED)
end

function RA.actionEventSetPos2(self, actionName, inputValue, callbackState, isAnalog)
    self:raSetPosition(RA.POS_LOWERED)
end

function RA.actionEventReelFaster(self, actionName, inputValue, callbackState, isAnalog)
    RA.changeReelManual(self, 1)
end

function RA.actionEventReelSlower(self, actionName, inputValue, callbackState, isAnalog)
    RA.changeReelManual(self, -1)
end

function RA.actionEventHudMouse(self, actionName, inputValue, callbackState, isAnalog)
    if ReelAutomationHud ~= nil then
        ReelAutomationHud.toggleEditMode()
    end
end

function RA.updateActionText(self)
    local spec = self.spec_reelAuto
    if spec ~= nil and spec.toggleEventId ~= nil then
        local state = spec.enabled and txt("ra_stateOn", "AN") or txt("ra_stateOff", "AUS")
        g_inputBinding:setActionEventText(spec.toggleEventId, string.format("%s: %s", txt("ra_name", "Haspelautomatik"), state))
    end
end
