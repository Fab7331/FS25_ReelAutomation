--
-- ReelAutomationEvent
-- Synchronisiert An/Aus und SET Pos 1 / Pos 2 im Multiplayer.
--

ReelAutomationEvent = {}
ReelAutomationEvent.TYPE_ENABLE = 1
ReelAutomationEvent.TYPE_SET    = 2 -- value: 1 = Pos 1 (ausgehoben), 2 = Pos 2 (abgesenkt)
ReelAutomationEvent.TYPE_REEL_SPEED = 3 -- Haspeldrehzahl nach Geschwindigkeit an/aus
ReelAutomationEvent.TYPE_TILT   = 4 -- Querneigung an/aus
ReelAutomationEvent.TYPE_REEL_MANUAL = 5 -- Haspeldrehzahl von Hand, value in Prozent
ReelAutomationEvent.TYPE_REEL_AUTO_SCALE = 6 -- Korrektur im AUTO-Modus, value in Prozent
ReelAutomationEvent.TYPE_LIFT_LIMIT = 7 -- Aushubhoehe in Prozent
ReelAutomationEvent.TYPE_DAMPING = 8 -- Daempfung im ausgehobenen Zustand an/aus
ReelAutomationEvent.SEND_NUM_BITS = 4 -- Typen bis 15

local ReelAutomationEvent_mt = Class(ReelAutomationEvent, Event)
InitEventClass(ReelAutomationEvent, "ReelAutomationEvent")

function ReelAutomationEvent.emptyNew()
    return Event.new(ReelAutomationEvent_mt)
end

function ReelAutomationEvent.new(vehicle, eventType, value)
    local self = ReelAutomationEvent.emptyNew()
    self.vehicle = vehicle
    self.eventType = eventType
    self.value = value
    return self
end

function ReelAutomationEvent:readStream(streamId, connection)
    self.vehicle = NetworkUtil.readNodeObject(streamId)
    self.eventType = streamReadUIntN(streamId, ReelAutomationEvent.SEND_NUM_BITS)
    if self.eventType == ReelAutomationEvent.TYPE_SET then
        self.value = streamReadUIntN(streamId, 2)
    elseif self.eventType == ReelAutomationEvent.TYPE_REEL_MANUAL or self.eventType == ReelAutomationEvent.TYPE_REEL_AUTO_SCALE
        or self.eventType == ReelAutomationEvent.TYPE_LIFT_LIMIT then
        self.value = streamReadUInt16(streamId)
    else
        self.value = streamReadBool(streamId)
    end
    self:run(connection)
end

function ReelAutomationEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.vehicle)
    streamWriteUIntN(streamId, self.eventType, ReelAutomationEvent.SEND_NUM_BITS)
    if self.eventType == ReelAutomationEvent.TYPE_SET then
        streamWriteUIntN(streamId, self.value or 1, 2)
    elseif self.eventType == ReelAutomationEvent.TYPE_REEL_MANUAL or self.eventType == ReelAutomationEvent.TYPE_REEL_AUTO_SCALE
        or self.eventType == ReelAutomationEvent.TYPE_LIFT_LIMIT then
        streamWriteUInt16(streamId, self.value or 100)
    else
        streamWriteBool(streamId, self.value == true)
    end
end

function ReelAutomationEvent:run(connection)
    if not connection:getIsServer() then
        g_server:broadcastEvent(self, false, connection, self.vehicle)
    end

    if self.vehicle ~= nil and self.vehicle:getIsSynchronized() and self.vehicle.spec_reelAuto ~= nil then
        if self.eventType == ReelAutomationEvent.TYPE_ENABLE then
            self.vehicle:raSetEnabled(self.value, true)
        elseif self.eventType == ReelAutomationEvent.TYPE_SET then
            self.vehicle:raSetPosition(self.value, true)
        elseif self.eventType == ReelAutomationEvent.TYPE_REEL_SPEED then
            self.vehicle:raSetReelSpeedEnabled(self.value, true)
        elseif self.eventType == ReelAutomationEvent.TYPE_TILT then
            self.vehicle:raSetTiltEnabled(self.value, true)
        elseif self.eventType == ReelAutomationEvent.TYPE_REEL_MANUAL then
            self.vehicle:raSetReelManual((self.value or 100) / 100, true)
        elseif self.eventType == ReelAutomationEvent.TYPE_REEL_AUTO_SCALE then
            self.vehicle:raSetReelAutoScale((self.value or 100) / 100, true)
        elseif self.eventType == ReelAutomationEvent.TYPE_LIFT_LIMIT then
            self.vehicle:raSetLiftLimit((self.value or 100) / 100, true)
        elseif self.eventType == ReelAutomationEvent.TYPE_DAMPING then
            self.vehicle:raSetDampingEnabled(self.value, true)
        end
    end
end

function ReelAutomationEvent.sendEvent(vehicle, eventType, value, noEventSend)
    if noEventSend == nil or noEventSend == false then
        local event = ReelAutomationEvent.new(vehicle, eventType, value)
        if g_server ~= nil then
            g_server:broadcastEvent(event, nil, nil, vehicle)
        else
            g_client:getServerConnection():sendEvent(event)
        end
    end
end
