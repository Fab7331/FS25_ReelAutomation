--
-- ReelAutomationExtras
--
-- 1) Haspeldrehzahl nach Fahrgeschwindigkeit
--    Die Haspel dreht ueber die animationNodes des Schneidwerks
--    (vehicle.cutter.animationNodes.animationNode, z. B. node="reel" rotSpeed="220").
--    Das Spiel dreht sie mit fester Drehzahl. Wir lesen Node, rotSpeed und
--    rotAxis aus der XML und drehen pro Frame um den Unterschied
--    (Faktor - 1) * rotSpeed weiter. Faktor = Fahrgeschwindigkeit / REF_SPEED,
--    begrenzt auf MIN..MAX. Reine Optik, laeuft auf jedem Client selbst.
--
-- 2) Querneigung an den Boden (+-5 Grad)
--    Links/rechts aussen am Schneidwerk (Schneid-Arbeitsflaeche) wird die
--    Bodenhoehe mit der Hoehe des Messerbalkens verglichen. Die Differenz der
--    Winkel wird langsam ausgeregelt, indem das Anbaugelenk am Maehdrescher
--    (jointTransform) um die Fahrzeug-Laengsachse gedreht und der Gelenk-Frame
--    neu gesetzt wird - wie es die Giants-Querneigung mit updateAttacherJoint
--    macht. Hat das Schneidwerk die Giants-Querneigung schon (automaticTilt mit
--    Nodes), bleibt unsere aus. Nur auf dem Server (Physik).
--

ReelAutomationExtras = {}
local X = ReelAutomationExtras

-- Haspeldrehzahl
X.REEL_REF_SPEED  = 7     -- km/h, bei dieser Geschwindigkeit dreht die Haspel wie im Original
X.REEL_MIN_FACTOR = 0.35  -- im Stand / sehr langsam
X.REEL_MAX_FACTOR = 1.8
X.REEL_BASE_SCALE = 0.7   -- generell 30 % langsamer als die Original-Drehzahl des Modells
X.REEL_SMOOTHING  = 600   -- ms Zeitkonstante fuer Drehzahlaenderungen
X.REEL_FADE_IN    = 2000  -- ms wie turnOnFadeTime im Spiel
X.REEL_FADE_OUT   = 3000

-- Querneigung
X.TILT_MAX       = math.rad(5)
X.TILT_SPEED     = math.rad(3) / 1000  -- rad pro ms
X.TILT_DEADBAND  = math.rad(0.15)
X.TILT_APPLY_EPS = math.rad(0.02)      -- ab dieser Aenderung wird das Gelenk neu gesetzt

local function isLowered(self)
    return self.getIsLowered ~= nil and self:getIsLowered(false) == true
end

local function clamp(v, a, b)
    if v < a then return a end
    if v > b then return b end
    return v
end

---------------------------------------------------------------------------
-- 1) Haspeldrehzahl
---------------------------------------------------------------------------
local function isReelName(name)
    if name == nil then
        return false
    end
    name = string.lower(name)
    return string.find(name, "reel") ~= nil or string.find(name, "haspel") ~= nil
end

-- in onLoad aufrufen (self.xmlFile ist dann noch offen)
function X.loadReelNodes(self)
    local spec = self.spec_reelAuto
    local xmlFile = self.xmlFile
    if xmlFile == nil then
        return
    end
    local nodes = {}
    local ok, err = pcall(function()
        xmlFile:iterate("vehicle.cutter.animationNodes.animationNode", function(_, key)
            local node = xmlFile:getValue(key .. "#node", nil, self.components, self.i3dMappings)
            if node ~= nil and isReelName(getName(node)) then
                local rotSpeedDeg = xmlFile:getFloat(key .. "#rotSpeed")
                local rotAxis = xmlFile:getInt(key .. "#rotAxis") or 2
                if rotSpeedDeg ~= nil and rotSpeedDeg ~= 0 then
                    nodes[#nodes + 1] = {
                        node = node,
                        speed = math.rad(rotSpeedDeg) / 1000, -- rad pro ms
                        ax = rotAxis == 1 and 1 or 0,
                        ay = rotAxis == 2 and 1 or 0,
                        az = rotAxis == 3 and 1 or 0
                    }
                end
            end
        end)
    end)
    if not ok then
        print("[ReelAutomation] Haspel-Nodes nicht lesbar: " .. tostring(err))
        return
    end
    if #nodes > 0 then
        spec.reelNodes = nodes
        spec.reelFactor = 1
        spec.reelAlpha = 0
    end
end

-- Die Animationsobjekte des Spiels (spec_cutter.animationNodes) zu unseren
-- Haspel-Nodes suchen. Deren Drehzahl-Feld skalieren wir direkt - eine
-- zusaetzliche Drehung am Node wird vom Spiel jedes Frame ueberschrieben.
local SPEED_KEYS = { "rotSpeed", "rotationSpeed", "speed", "maxSpeed" }

function X.linkReelAnimations(self)
    local spec = self.spec_reelAuto
    local cutterSpec = self.spec_cutter
    if spec.reelNodes == nil or cutterSpec == nil or type(cutterSpec.animationNodes) ~= "table" then
        return
    end
    local linked = 0
    for _, entry in ipairs(spec.reelNodes) do
        for _, anim in pairs(cutterSpec.animationNodes) do
            if type(anim) == "table" and (anim.node == entry.node or anim.rootNode == entry.node) then
                for _, key in ipairs(SPEED_KEYS) do
                    local value = rawget(anim, key)
                    if type(value) == "number" and value ~= 0 then
                        entry.anim = anim
                        entry.speedKey = key
                        entry.origSpeed = value
                        linked = linked + 1
                        break
                    end
                end
                if entry.anim == nil and not X.loggedAnimKeys then
                    -- Diagnose: welche Felder hat das Animationsobjekt?
                    X.loggedAnimKeys = true
                    local keys = {}
                    for k, v in pairs(anim) do
                        keys[#keys + 1] = string.format("%s=%s", tostring(k), type(v) == "number" and string.format("%.5f", v) or type(v))
                    end
                    table.sort(keys)
                    print("[ReelAutomation] Haspel-Animation ohne bekanntes Drehzahl-Feld: " .. table.concat(keys, ", "))
                end
                break
            end
        end
    end
    print(string.format("[ReelAutomation] %s: %d von %d Haspel-Animation(en) verknuepft", tostring(self:getName()), linked, #spec.reelNodes))
end

-- Drehzahl-Faktor fuer die Anzeige (1 = Original)
function X.getReelFactor(self)
    local spec = self.spec_reelAuto
    return spec ~= nil and spec.reelFactor or 1
end

function X.updateReelSpeed(self, spec, dt)
    local turnedOn = self.getIsTurnedOn ~= nil and self:getIsTurnedOn()

    -- eigene Ein-/Auslaufkurve wie die Animation des Spiels
    if turnedOn then
        spec.reelAlpha = math.min(1, spec.reelAlpha + dt / X.REEL_FADE_IN)
    else
        spec.reelAlpha = math.max(0, spec.reelAlpha - dt / X.REEL_FADE_OUT)
    end

    local target = spec.reelManual or 1
    if spec.reelSpeedEnabled and not isLowered(self) then
        -- ausgehoben: aktuelle Drehzahl halten, nicht der Fahrgeschwindigkeit folgen
        target = spec.reelFactor
    elseif spec.reelSpeedEnabled then
        local speed = self.getLastSpeed ~= nil and self:getLastSpeed() or 0
        target = clamp(speed / X.REEL_REF_SPEED, X.REEL_MIN_FACTOR, X.REEL_MAX_FACTOR)
        -- Korrektur von Hand im AUTO-Modus (- / +)
        target = clamp(target * (spec.reelAutoScale or 1), 0.2, 2.5)
    end
    spec.reelFactor = spec.reelFactor + (target - spec.reelFactor) * math.min(1, dt / X.REEL_SMOOTHING)

    -- 100 % in der Anzeige = REEL_BASE_SCALE der Original-Drehzahl
    local factor = spec.reelFactor * X.REEL_BASE_SCALE
    local extra = (factor - 1) * spec.reelAlpha
    for _, entry in ipairs(spec.reelNodes) do
        if entry.anim ~= nil then
            -- Drehzahl der Spiel-Animation setzen (Ein-/Auslauf macht das Spiel selbst)
            entry.anim[entry.speedKey] = entry.origSpeed * factor
        elseif math.abs(extra) >= 0.001 then
            -- Notloesung, falls keine Animation gefunden wurde
            rotateAboutLocalAxis(entry.node, entry.speed * extra * dt, entry.ax, entry.ay, entry.az)
            if self.setMovingToolDirty ~= nil then
                self:setMovingToolDirty(entry.node)
            end
        end
    end
end

---------------------------------------------------------------------------
-- 2) Querneigung
---------------------------------------------------------------------------
-- aeussere Punkte der Schneid-Arbeitsflaechen (links = groesseres x)
function X.initTilt(self)
    local spec = self.spec_reelAuto
    local cutterSpec = self.spec_cutter
    local workAreaSpec = self.spec_workArea
    if workAreaSpec == nil or workAreaSpec.workAreas == nil or self.getAttacherVehicle == nil then
        return
    end

    -- Giants-Querneigung mit eigenen Nodes am Schneidwerk vorhanden: nicht doppelt
    if cutterSpec ~= nil and cutterSpec.automaticTilt ~= nil and cutterSpec.automaticTilt.hasNodes then
        return
    end

    local cutterType = WorkAreaType ~= nil and WorkAreaType.CUTTER or nil
    local candidates = {}
    for _, workArea in ipairs(workAreaSpec.workAreas) do
        if cutterType == nil or workArea.type == cutterType then
            candidates[#candidates + 1] = workArea
        end
    end
    if #candidates == 0 then
        candidates = workAreaSpec.workAreas
    end

    local leftNode, rightNode, leftX, rightX = nil, nil, -math.huge, math.huge
    for _, workArea in ipairs(candidates) do
        for _, node in ipairs({ workArea.start, workArea.width }) do
            if node ~= nil then
                local x, _, _ = localToLocal(node, self.rootNode, 0, 0, 0)
                if x > leftX then
                    leftX, leftNode = x, node
                end
                if x < rightX then
                    rightX, rightNode = x, node
                end
            end
        end
    end
    if leftNode == nil or rightNode == nil or leftX - rightX < 1 then
        return
    end

    spec.tilt = {
        leftNode = leftNode,
        rightNode = rightNode,
        angle = 0,          -- aktuelle Zusatz-Drehung des Gelenks
        appliedAngle = 0,
        sign = 1,           -- wird gelernt, falls die Drehrichtung falsch herum ist
        refAngle = 0,
        refHeader = nil,
        wrongCount = 0,
        delta = 0
    }
end

-- Neigung links-hoch positiv: Boden und Messerbalken
local function measure(self, tilt)
    local lx, ly, lz = getWorldTranslation(tilt.leftNode)
    local rx, ry, rz = getWorldTranslation(tilt.rightNode)
    local dist = MathUtil.vector2Length(lx - rx, lz - rz)
    if dist < 0.5 then
        return nil, nil
    end
    local gl = getTerrainHeightAtWorldPos(g_terrainNode, lx, ly, lz)
    local gr = getTerrainHeightAtWorldPos(g_terrainNode, rx, ry, rz)
    return math.atan((gl - gr) / dist), math.atan((ly - ry) / dist)
end

local function getJoint(self)
    local attacher = self:getAttacherVehicle()
    if attacher == nil or attacher.getAttacherJointDescFromObject == nil then
        return nil, nil
    end
    local jointDesc = attacher:getAttacherJointDescFromObject(self)
    if jointDesc == nil or jointDesc.jointTransform == nil then
        return nil, nil
    end
    return attacher, jointDesc
end

-- Wird nach AttacherJoints.updateAttacherJointRotation aufgerufen (Hook in
-- register.lua): das Spiel setzt dort die Gelenk-Drehung zurueck, wir legen
-- unsere Querneigung wieder obendrauf.
function X.applyRoll(attacher, jointDesc, object)
    if object == nil or object.spec_reelAuto == nil then
        return
    end
    local tilt = object.spec_reelAuto.tilt
    if tilt == nil or tilt.appliedAngle == 0 then
        return
    end
    -- Laengsachse des Maehdreschers im Koordinatensystem des Gelenks
    local dx, dy, dz = localDirectionToWorld(attacher.rootNode, 0, 0, 1)
    local ax, ay, az = worldDirectionToLocal(jointDesc.jointTransform, dx, dy, dz)
    rotateAboutLocalAxis(jointDesc.jointTransform, tilt.appliedAngle * tilt.sign, ax, ay, az)
end

local function setJointAngle(self, attacher, jointDesc, tilt, angle)
    tilt.appliedAngle = angle
    -- setzt Grund-Drehung + Neigung (Hook) und uebernimmt sie ins Physik-Gelenk
    attacher:updateAttacherJointRotation(jointDesc, self)
    if jointDesc.jointIndex ~= nil and jointDesc.jointIndex ~= 0 then
        setJointFrame(jointDesc.jointIndex, 0, jointDesc.jointTransform)
    end
end

function X.updateTilt(self, spec, dt)
    local tilt = spec.tilt
    local attacher, jointDesc = getJoint(self)
    if attacher == nil then
        tilt.angle, tilt.appliedAngle = 0, 0
        return
    end

    -- Giants-Querneigung am Maehdrescher (Nodes dort) uebernimmt das schon
    local combineSpec = attacher.spec_combine
    local cutterSpec = self.spec_cutter
    if combineSpec ~= nil and combineSpec.automaticTilt ~= nil and combineSpec.automaticTilt.hasNodes
        and cutterSpec ~= nil and cutterSpec.automaticTilt ~= nil and cutterSpec.automaticTilt.isAvailable then
        return
    end

    local active = spec.tiltEnabled and isLowered(self) and jointDesc.jointIndex ~= nil and jointDesc.jointIndex ~= 0
    local target = 0
    if active then
        local ground, header = measure(self, tilt)
        if ground == nil then
            return
        end
        tilt.delta = tilt.delta + ((ground - header) - tilt.delta) * math.min(1, dt / 200)
        target = tilt.angle + tilt.delta

        -- Drehrichtung pruefen: aendert sich der Messerbalken gegen die Gelenk-Drehung,
        -- ist das Vorzeichen falsch (anders aufgebaute Gelenke)
        if tilt.refHeader == nil then
            tilt.refAngle, tilt.refHeader = tilt.appliedAngle, header
        elseif math.abs(tilt.appliedAngle - tilt.refAngle) >= math.rad(1) then
            local ratio = (header - tilt.refHeader) / (tilt.appliedAngle - tilt.refAngle)
            if ratio < -0.3 then
                tilt.wrongCount = tilt.wrongCount + 1
            elseif ratio > 0.3 then
                tilt.wrongCount = 0
            end
            tilt.refAngle, tilt.refHeader = tilt.appliedAngle, header
            if tilt.wrongCount >= 2 then
                tilt.sign = -tilt.sign
                tilt.wrongCount = 0
                tilt.angle = 0
                tilt.refHeader = nil
                print(string.format("[ReelAutomation] %s: Neigungsrichtung umgekehrt", tostring(self:getName())))
            end
        end
    else
        tilt.delta = 0
        tilt.refHeader = nil
    end
    target = clamp(target, -X.TILT_MAX, X.TILT_MAX)

    local diff = target - tilt.angle
    if math.abs(diff) > X.TILT_DEADBAND or (not active and tilt.angle ~= 0) then
        -- wie Giants: kleine Abweichungen langsamer
        local scale = math.min((math.abs(diff) / math.rad(1)) ^ 2, 1)
        local step = math.max(scale, 0.2) * X.TILT_SPEED * dt
        if math.abs(diff) <= step then
            tilt.angle = target
        else
            tilt.angle = tilt.angle + (diff > 0 and step or -step)
        end
    end

    if math.abs(tilt.angle - tilt.appliedAngle) >= X.TILT_APPLY_EPS
        or (tilt.angle == 0 and tilt.appliedAngle ~= 0) then
        setJointAngle(self, attacher, jointDesc, tilt, tilt.angle)
    end
    if tilt.angle ~= 0 then
        self:raiseActive()
    end
end

---------------------------------------------------------------------------
-- 3) Aushubhoehe begrenzen
---------------------------------------------------------------------------
-- Der Maehdrescher berechnet die Aushub-Stellung des Gelenks aus
-- upperDistanceToGround des Anbaugelenks am Schneidwerk (siehe
-- AttacherJoints:calculateAttacherJointMoveUpperLowerAlpha). Wir ruecken
-- diesen Wert Richtung lowerDistanceToGround. Wirkt ab dem naechsten Absenken
-- + Ausheben. shortcut: Schneidwerke mit heightNodes (Bodenabtastung) ignorieren das.
function X.applyLiftLimit(self)
    local spec = self.spec_reelAuto
    local oj = self.spec_attachable ~= nil and self.spec_attachable.attacherJoint or nil
    if spec == nil or oj == nil or oj.upperDistanceToGround == nil or oj.lowerDistanceToGround == nil then
        return
    end
    spec.liftOrigUpper = spec.liftOrigUpper or oj.upperDistanceToGround
    oj.upperDistanceToGround = spec.liftOrigUpper + (oj.lowerDistanceToGround - spec.liftOrigUpper) * (1 - spec.liftLimit)
end

---------------------------------------------------------------------------
-- 4) Daempfung im ausgehobenen Zustand (nur Server, Physik)
---------------------------------------------------------------------------
-- UNGETESTET: Feder/Daempfung der Auf/Ab-Achse (Achse 3) des Anbaugelenks,
-- pro Tonne Schneidwerk-Masse. Schwingt das Schneidwerk noch, DAMP_DAMPING_PER_T
-- erhoehen; wirkt es zu steif/traege, beide senken.
X.DAMP_SPRING_PER_T  = 5000
X.DAMP_DAMPING_PER_T = 1200

function X.updateDamping(self, spec)
    local attacher, jointDesc = getJoint(self)
    if attacher == nil then
        spec.damped = false
        return
    end
    local ji = jointDesc.jointIndex
    -- erst daempfen, wenn der Aushub fertig ist (waehrend der Fahrt schreibt das Spiel die Limits laufend neu)
    local up = spec.dampingEnabled and ji ~= nil and ji ~= 0 and not isLowered(self)
        and jointDesc.moveAlpha ~= nil and jointDesc.upperAlpha ~= nil
        and math.abs(jointDesc.moveAlpha - jointDesc.upperAlpha) < 0.02
    if up == (spec.damped == true) then
        return
    end
    spec.damped = up
    if ji == nil or ji == 0 then
        return
    end
    local spring, damping
    if up then
        local mass = self:getTotalMass(true)
        spring, damping = X.DAMP_SPRING_PER_T * mass, X.DAMP_DAMPING_PER_T * mass
    else
        -- Originalwerte wie beim Ankuppeln
        local oj = self.spec_attachable.attacherJoint
        spring = math.max(jointDesc.rotLimitSpring[3], oj.rotLimitSpring[3])
        damping = math.max(jointDesc.rotLimitDamping[3], oj.rotLimitDamping[3])
    end
    setJointRotationLimitSpring(ji, 2, spring, damping)
end
