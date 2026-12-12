--
-- ReelAutomationHud
-- Kleines HUD im LS25-Stil fuer die Haspelautomatik.
--
--  * Erscheint, sobald man in einem Gespann mit Schneidwerk (mit Haspel) sitzt.
--  * Zwei Spalten: Pos 1 (ausgehoben) | Pos 2 (abgesenkt), jeweils mit SET.
--  * Klick auf "AUTO AN/AUS" schaltet die Automatik.
--  * Knoepfe sind anklickbar, sobald der Mauszeiger sichtbar ist. Maus-Modus
--    (Taste, Standard Strg + J - wie bei der Auto-Teilbreitenschaltung) zeigt den Zeiger an; dann kann das HUD auch mit
--    der linken Maustaste verschoben werden. Position in modSettings.
--

ReelAutomationHud = {}
local H = ReelAutomationHud

H.MOD_DIRECTORY = g_currentModDirectory
H.SETTINGS_FILE = "FS25_ReelAutomation.xml"

-- Pixel bei 1920x1080 und HUD-Groesse 100 %
H.WIDTH_PX        = 260
H.PADDING_PX      = 6
H.HEADER_PX       = 18
H.SEPARATOR_PX    = 9
H.CAPTION_PX      = 10
H.BUTTON_PX       = 18
H.SET_BUTTON_W_PX = 36
H.AUTO_BUTTON_W_PX = 64
H.TEXT_SIZE_PX    = 12
H.SMALL_SIZE_PX   = 9
H.HINT_SIZE_PX    = 12

H.REFRESH_INTERVAL = 500

H.posX = nil
H.posY = nil
H.editMode = false
H.dragging = false
H.vehicle = nil
H.searchTimer = 0
H.lastToggleTime = -1

local function txt(key, fallback)
    if g_i18n ~= nil and g_i18n:hasText(key) then
        return g_i18n:getText(key)
    end
    return fallback
end

local function hudColor(name, fallback)
    if HUD ~= nil and HUD.COLOR ~= nil and HUD.COLOR[name] ~= nil then
        return HUD.COLOR[name]
    end
    return fallback
end

local COLOR_BACKGROUND = { 0, 0, 0, 0.7 }
local COLOR_ACTIVE     = { 0.42, 0.75, 0.13, 1 }
local COLOR_TEXT_DIM   = { 1, 1, 1, 0.55 }
local COLOR_BUTTON     = { 1, 1, 1, 0.12 }

---------------------------------------------------------------------------
-- Skalierung
---------------------------------------------------------------------------
H.uiScaleValue = nil
H.uiScaleTime = -100000

local function readUiScale()
    local gs = g_gameSettings
    if gs == nil then
        return nil
    end
    local keys = {}
    if GameSettings ~= nil and GameSettings.SETTING ~= nil and GameSettings.SETTING.UI_SCALE ~= nil then
        keys[#keys + 1] = GameSettings.SETTING.UI_SCALE
    end
    keys[#keys + 1] = "uiScale"
    for _, key in ipairs(keys) do
        local ok, value = pcall(gs.getValue, gs, key)
        value = ok and tonumber(value) or nil
        if value ~= nil and value > 0 then
            return value
        end
    end
    local direct = tonumber(gs.uiScale)
    if direct ~= nil and direct > 0 then
        return direct
    end
    return nil
end

local function uiScale()
    local now = g_time or 0
    if H.uiScaleValue == nil or now - H.uiScaleTime > 1000 then
        H.uiScaleTime = now
        H.uiScaleValue = readUiScale() or 1
    end
    return H.uiScaleValue
end

local function px(x, y)
    local s = uiScale()
    return getNormalizedScreenValues(x * s, y * s)
end

local function getCurrentVehicle()
    if g_localPlayer ~= nil and g_localPlayer.getCurrentVehicle ~= nil then
        return g_localPlayer:getCurrentVehicle()
    end
    if g_currentMission ~= nil then
        return g_currentMission.controlledVehicle
    end
    return nil
end

local function createOverlay(sliceId)
    if g_overlayManager ~= nil and sliceId ~= nil then
        local ok, overlay = pcall(g_overlayManager.createOverlay, g_overlayManager, sliceId, 0, 0, 0, 0)
        if ok and overlay ~= nil then
            return overlay
        end
    end
    return Overlay.new(H.MOD_DIRECTORY .. "overlay_pixel.dds", 0, 0, 0, 0)
end

---------------------------------------------------------------------------
-- Overlays
---------------------------------------------------------------------------
function H.createOverlays()
    if H.background ~= nil then
        return
    end
    H.background = createOverlay("gui.shortcutBox2")
    H.background:setColor(unpack(hudColor("BACKGROUND", COLOR_BACKGROUND)))
    H.plain = createOverlay(g_plainColorSliceId)

    if ThreePartOverlay ~= nil then
        local ok, bar = pcall(function()
            local b = ThreePartOverlay.new()
            b:setLeftPart("gui.progressbar_left", 0, 0)
            b:setMiddlePart("gui.progressbar_middle", 0, 0)
            b:setRightPart("gui.progressbar_right", 0, 0)
            return b
        end)
        if ok then
            H.roundBar = bar
        end
    end
end

function H.deleteOverlays()
    if H.background ~= nil then
        H.background:delete()
        H.background = nil
    end
    if H.plain ~= nil then
        H.plain:delete()
        H.plain = nil
    end
    if H.roundBar ~= nil then
        if H.roundBar.delete ~= nil then
            H.roundBar:delete()
        end
        H.roundBar = nil
    end
end

local function renderRect(x, y, w, h, color)
    local o = H.plain
    o:setPosition(x, y)
    o:setDimension(w, h)
    o:setColor(color[1], color[2], color[3], color[4])
    o:render()
end

local function renderRounded(x, y, w, h, color)
    local bar = H.roundBar
    if bar == nil then
        renderRect(x, y, w, h, color)
        return
    end
    local cap = math.min(w * 0.5, (px(3, 0)))
    local ok = pcall(function()
        bar:setLeftPart(nil, cap, h)
        bar:setMiddlePart(nil, math.max(0, w - 2 * cap), h)
        bar:setRightPart(nil, cap, h)
        bar:setColor(color[1], color[2], color[3], color[4])
        bar:setPosition(x, y)
        bar:render()
    end)
    if not ok then
        H.roundBar = nil
        renderRect(x, y, w, h, color)
    end
end

---------------------------------------------------------------------------
-- Position
---------------------------------------------------------------------------
function H.getSize()
    -- Kopf + Zeile Pos 1/2 (Beschriftung + Knopf) + einzeilige Drehzahl
    local height = 2 * H.PADDING_PX + H.HEADER_PX
        + H.SEPARATOR_PX + H.CAPTION_PX + 3 + H.BUTTON_PX
        + 2 * (H.SEPARATOR_PX + H.BUTTON_PX)
    return px(H.WIDTH_PX, height)
end

H.FALLBACK_MARGIN_PX = 40

function H.getSafeArea()
    local mx, my = px(H.FALLBACK_MARGIN_PX, H.FALLBACK_MARGIN_PX)
    return g_hudAnchorLeft or mx, g_hudAnchorRight or (1 - mx), g_hudAnchorBottom or my, g_hudAnchorTop or (1 - my)
end

function H.clampPosition()
    local w, h = H.getSize()
    local left, right, bottom, top = H.getSafeArea()
    H.posX = math.max(left, math.min(right - w, H.posX))
    H.posY = math.max(bottom, math.min(top - h, H.posY))
end

local function getSettingsPath()
    if getUserProfileAppPath == nil then
        return nil
    end
    return getUserProfileAppPath() .. "modSettings/" .. H.SETTINGS_FILE
end

function H.loadSettings()
    local w, _ = H.getSize()
    H.posX = 0.5 - w * 0.5
    H.posY = 0.12
    H.closed = false

    local path = getSettingsPath()
    if path ~= nil and fileExists(path) then
        local xmlFile = XMLFile.load("raHudSettings", path)
        if xmlFile ~= nil then
            H.posX = xmlFile:getFloat("reelAutomation.hud#posX", H.posX)
            H.posY = xmlFile:getFloat("reelAutomation.hud#posY", H.posY)
            H.closed = xmlFile:getBool("reelAutomation.hud#closed", false)
            xmlFile:delete()
        end
    end
    H.clampPosition()
end

function H.saveSettings()
    local path = getSettingsPath()
    if path == nil or H.posX == nil then
        return
    end
    createFolder(getUserProfileAppPath() .. "modSettings/")
    local xmlFile = XMLFile.create("raHudSettings", path, "reelAutomation")
    if xmlFile ~= nil then
        xmlFile:setFloat("reelAutomation.hud#posX", H.posX)
        xmlFile:setFloat("reelAutomation.hud#posY", H.posY)
        xmlFile:setBool("reelAutomation.hud#closed", H.closed == true)
        xmlFile:save()
        xmlFile:delete()
    end
end

---------------------------------------------------------------------------
-- Daten
---------------------------------------------------------------------------
function H.findHeader()
    local vehicle = getCurrentVehicle()
    if vehicle == nil then
        return nil
    end
    local root = vehicle.rootVehicle or vehicle
    local vehicles = { root }
    if root.getChildVehicles ~= nil then
        vehicles = root:getChildVehicles()
    end
    for _, v in pairs(vehicles) do
        local spec = v.spec_reelAuto
        if spec ~= nil and spec.hasFeatures then
            return v
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Maus-Modus
---------------------------------------------------------------------------
function H.setEditMode(on)
    if H.editMode == on then
        return
    end
    H.editMode = on
    H.dragging = false
    if on then
        H.closed = false -- Maus-Modus blendet ein geschlossenes HUD wieder ein
    end
    if g_inputBinding ~= nil then
        if on then
            H.prevCursorState = g_inputBinding.getShowMouseCursor ~= nil and g_inputBinding:getShowMouseCursor() or false
            g_inputBinding:setShowMouseCursor(true)
        else
            g_inputBinding:setShowMouseCursor(H.prevCursorState == true)
            H.prevCursorState = nil
        end
    end
    if not on then
        H.saveSettings()
    end
end

function H.toggleEditMode()
    if g_time ~= nil and H.lastToggleTime == g_time then
        return
    end
    H.lastToggleTime = g_time or -1
    H.setEditMode(not H.editMode)
end

local function isInside(x, y)
    local w, h = H.getSize()
    return x >= H.posX and x <= H.posX + w and y >= H.posY and y <= H.posY + h
end

local function isInRect(rect, x, y)
    return rect ~= nil and x ~= nil and x >= rect[1] and x <= rect[1] + rect[3] and y >= rect[2] and y <= rect[2] + rect[4]
end

local function isCursorShown()
    if H.editMode then
        return true
    end
    return g_inputBinding ~= nil and g_inputBinding.getShowMouseCursor ~= nil and g_inputBinding:getShowMouseCursor() == true
end

---------------------------------------------------------------------------
-- Zeichnen
---------------------------------------------------------------------------
local function isGameUiVisible()
    if g_gui ~= nil and g_gui.getIsGuiVisible ~= nil and g_gui:getIsGuiVisible() then
        return false
    end
    local mission = g_currentMission
    if mission ~= nil and mission.hud ~= nil and mission.hud.getIsVisible ~= nil and not mission.hud:getIsVisible() then
        return false
    end
    return true
end

function H.draw()
    local vehicle = H.vehicle
    if vehicle == nil or vehicle.isDeleted or vehicle.spec_reelAuto == nil then
        return
    end
    if not isGameUiVisible() then
        return
    end
    if H.posX == nil then
        H.loadSettings()
    end
    if H.closed then
        H.buttons = nil
        return
    end
    H.clampPosition()
    H.createOverlays()

    local RA = ReelAutomation
    local spec = vehicle.spec_reelAuto

    local w, h = H.getSize()
    local x, y = H.posX, H.posY
    local padX, padY = px(H.PADDING_PX, H.PADDING_PX)
    local _, headerH = px(0, H.HEADER_PX)
    local _, sepH = px(0, H.SEPARATOR_PX)
    local _, captionH = px(0, H.CAPTION_PX)
    local _, btnH = px(0, H.BUTTON_PX)
    local setW = px(H.SET_BUTTON_W_PX, 0)
    local autoW = px(H.AUTO_BUTTON_W_PX, 0)
    local _, textSize = px(0, H.TEXT_SIZE_PX)
    local _, smallSize = px(0, H.SMALL_SIZE_PX)
    local _, hintSize = px(0, H.HINT_SIZE_PX)
    local _, onePxY = px(0, 1)
    local _, gap3 = px(0, 3)

    local active = hudColor("ACTIVE", COLOR_ACTIVE)
    local cursor = isCursorShown()
    local left, right = x + padX, x + w - padX
    local lowered = RA.getIsHeaderLowered(vehicle)
    H.buttons = {}

    H.background:setPosition(x, y)
    H.background:setDimension(w, h)
    H.background:render()

    if H.editMode then
        local lineW, lineH = px(2, 2)
        renderRect(x, y, w, lineH, active)
        renderRect(x, y + h - lineH, w, lineH, active)
        renderRect(x, y, lineW, h, active)
        renderRect(x + w - lineW, y, lineW, h, active)
    end

    -- maxW: Text wird verkleinert, wenn er nicht in die Breite passt
    local function text(posX, midY, size, str, align, bold, color, maxW)
        setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_MIDDLE)
        setTextAlignment(align or RenderText.ALIGN_LEFT)
        setTextBold(bold == true)
        if maxW ~= nil and maxW > 0 and getTextWidth ~= nil then
            local w = getTextWidth(size, str)
            if w > maxW then
                size = size * maxW / w
            end
        end
        color = color or { 1, 1, 1, 1 }
        setTextColor(color[1], color[2], color[3], color[4] or 1)
        renderText(posX, midY, size, str)
    end

    local function button(rect, label, size, fgColor)
        local bg = COLOR_BUTTON
        local fg = fgColor or { 1, 1, 1, 1 }
        if cursor and isInRect(rect, H.mouseX, H.mouseY) then
            bg = active
            fg = { 1, 1, 1, 1 }
        end
        renderRounded(rect[1], rect[2], rect[3], rect[4], bg)
        text(rect[1] + rect[3] * 0.5, rect[2] + rect[4] * 0.5, size, label, RenderText.ALIGN_CENTER, true, fg, rect[3] * 0.9)
    end

    local cy = y + h - padY

    -- 1) Kopfzeile: Titel | AUTO AN/AUS | x (schliessen)
    local headerMid = cy - headerH * 0.5
    local closeW = px(H.HEADER_PX, 0)
    local gap4 = px(4, 0)
    local closeRect = { right - closeW, headerMid - headerH * 0.5, closeW, headerH }
    local autoRect = { closeRect[1] - gap4 - autoW, closeRect[2], autoW, headerH }
    text(left, headerMid, textSize, utf8ToUpper(txt("ra_hudTitle", "Haspelautomatik")), RenderText.ALIGN_LEFT, true, nil, autoRect[1] - left - gap4)
    local stateText = utf8ToUpper(string.format("%s %s", txt("ra_hudAuto", "Auto"),
        spec.enabled and txt("ra_stateOn", "AN") or txt("ra_stateOff", "AUS")))
    H.buttons.toggle = autoRect
    H.buttons.close = closeRect
    button(autoRect, stateText, textSize * 0.85, spec.enabled and active or COLOR_TEXT_DIM)
    button(closeRect, "x", textSize, COLOR_TEXT_DIM)
    cy = cy - headerH

    renderRect(left, cy - sepH * 0.5, right - left, onePxY, { 1, 1, 1, 0.15 })
    cy = cy - sepH

    -- 2) Pos 1 (ausgehoben) | Pos 2 (abgesenkt)
    local colGap = px(12, 0)
    local colW = (right - left - colGap) * 0.5
    local columns = {
        { which = 1, caption = txt("ra_hudPos1", "Pos 1 - ausgehoben"), current = not lowered },
        { which = 2, caption = txt("ra_hudPos2", "Pos 2 - abgesenkt"),  current = lowered }
    }
    local captionMid = cy - captionH * 0.5
    local btnY = cy - captionH - gap3 - btnH
    for i, col in ipairs(columns) do
        local colX = left + (i - 1) * (colW + colGap)
        -- aktueller Zustand des Schneidwerks in Akzentfarbe
        text(colX, captionMid, smallSize, utf8ToUpper(col.caption), RenderText.ALIGN_LEFT, col.current, col.current and active or COLOR_TEXT_DIM, colW)

        local isSet = spec.isSet[col.which] == true
        local value = isSet and (spec.labels[col.which] or "OK") or "-"
        text(colX, btnY + btnH * 0.5, textSize, value, RenderText.ALIGN_LEFT, true, isSet and { 1, 1, 1, 1 } or COLOR_TEXT_DIM, colW - setW - px(6, 0))

        local rect = { colX + colW - setW, btnY, setW, btnH }
        H.buttons["set" .. col.which] = rect
        button(rect, txt("ra_hudSet", "SET"), textSize * 0.85)
    end
    local onePxX = px(1, 0)
    renderRect(left + colW + colGap * 0.5, btnY, onePxX, captionH + gap3 + btnH, { 1, 1, 1, 0.12 })
    cy = btnY

    -- 3) Haspeldrehzahl, einzeilig: BESCHRIFTUNG   [-] 112 % [+] [AUTO|MAN]
    renderRect(left, cy - sepH * 0.5, right - left, onePxY, { 1, 1, 1, 0.15 })
    cy = cy - sepH
    btnY = cy - btnH
    local rowMid = btnY + btnH * 0.5

    local pmW = px(18, 0)
    local valueW = px(44, 0)
    local smallGap = px(4, 0)
    local toggleRect = { right - setW, btnY, setW, btnH }
    local plusRect = { toggleRect[1] - smallGap - pmW, btnY, pmW, btnH }
    local minusRect = { plusRect[1] - valueW - pmW, btnY, pmW, btnH }

    local caption = utf8ToUpper(txt("ra_hudReelSpeed", "Haspeldrehzahl"))
    -- AUTO mit Korrektur: "HASPELDREHZAHL +10 %"
    if spec.reelNodes ~= nil and spec.reelSpeedEnabled and math.abs((spec.reelAutoScale or 1) - 1) >= 0.001 then
        caption = string.format("%s %+d %%", caption, math.floor(((spec.reelAutoScale or 1) - 1) * 100 + 0.5))
    end
    text(left, rowMid, smallSize, caption, RenderText.ALIGN_LEFT, false, COLOR_TEXT_DIM, minusRect[1] - left - smallGap)

    if spec.reelNodes ~= nil then
        local isAuto = spec.reelSpeedEnabled
        H.buttons.reel = toggleRect
        H.buttons.reelMinus = minusRect
        H.buttons.reelPlus = plusRect
        button(minusRect, "-", textSize * 1.2)
        button(plusRect, "+", textSize * 1.2)
        local reelValue = string.format("%d %%", math.floor((spec.reelFactor or 1) * 100 + 0.5))
        text(minusRect[1] + pmW + valueW * 0.5, rowMid, textSize, reelValue, RenderText.ALIGN_CENTER, true, { 1, 1, 1, 1 }, valueW - px(4, 0))
        button(toggleRect, isAuto and txt("ra_hudAutoShort", "AUTO") or txt("ra_hudManual", "MAN"), textSize * 0.85, isAuto and active or { 1, 1, 1, 1 })
    else
        text(right, rowMid, textSize, "-", RenderText.ALIGN_RIGHT, true, COLOR_TEXT_DIM)
    end
    cy = btnY

    -- 4) Aushubhoehe + Daempfung: BESCHRIFTUNG   [-] 80 % [+] [DAEMPF]
    renderRect(left, cy - sepH * 0.5, right - left, onePxY, { 1, 1, 1, 0.15 })
    cy = cy - sepH
    btnY = cy - btnH
    rowMid = btnY + btnH * 0.5
    local dampRect = { right - setW, btnY, setW, btnH }
    local liftPlus = { dampRect[1] - smallGap - pmW, btnY, pmW, btnH }
    local liftMinus = { liftPlus[1] - valueW - pmW, btnY, pmW, btnH }
    H.buttons.damp, H.buttons.liftPlus, H.buttons.liftMinus = dampRect, liftPlus, liftMinus
    text(left, rowMid, smallSize, utf8ToUpper(txt("ra_hudLift", "Aushub")), RenderText.ALIGN_LEFT, false, COLOR_TEXT_DIM, liftMinus[1] - left - smallGap)
    button(liftMinus, "-", textSize * 1.2)
    button(liftPlus, "+", textSize * 1.2)
    text(liftMinus[1] + pmW + valueW * 0.5, rowMid, textSize, string.format("%d %%", math.floor((spec.liftLimit or 1) * 100 + 0.5)), RenderText.ALIGN_CENTER, true, { 1, 1, 1, 1 }, valueW - px(4, 0))
    button(dampRect, txt("ra_hudDamp", "DÄMPF"), textSize * 0.85, spec.dampingEnabled and active or COLOR_TEXT_DIM)

    if H.editMode then
        local _, _, _, safeTop = H.getSafeArea()
        local hintY = y + h + hintSize
        if hintY + hintSize > safeTop then
            hintY = y - hintSize
        end
        text(x + w * 0.5, hintY, hintSize, txt("ra_hudMoveHint", "Ziehen zum Verschieben, Knoepfe anklicken - Strg + J beendet"), RenderText.ALIGN_CENTER, false)
    end

    setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_BASELINE)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextColor(1, 1, 1, 1)
    setTextBold(false)
end

---------------------------------------------------------------------------
-- Einhaengen
---------------------------------------------------------------------------
local listener = {}

function listener:loadMap(name)
    H.vehicle = nil
    H.editMode = false
    H.dragging = false
    H.posX = nil
end

function listener:deleteMap()
    if H.editMode then
        H.setEditMode(false)
    end
    H.deleteOverlays()
    H.vehicle = nil
end

function listener:update(dt)
    H.searchTimer = H.searchTimer - dt
    if H.searchTimer <= 0 then
        H.searchTimer = H.REFRESH_INTERVAL
        H.vehicle = H.findHeader()
    end
    if H.vehicle ~= nil and (H.vehicle.isDeleted or getCurrentVehicle() == nil) then
        H.vehicle = nil
    end
    if H.editMode and H.vehicle == nil and not (g_gui ~= nil and g_gui:getIsGuiVisible()) then
        H.setEditMode(false)
    end
end

function listener:draw()
    local ok, err = pcall(H.draw)
    if not ok and not H.errorLogged then
        H.errorLogged = true
        Logging.error("[ReelAutomation] HUD-Fehler: %s", tostring(err))
    end
end

function listener:mouseEvent(posX, posY, isDown, isUp, button)
    H.mouseX, H.mouseY = posX, posY
    if H.vehicle == nil or H.posX == nil or not isCursorShown() then
        return
    end
    if g_gui ~= nil and g_gui:getIsGuiVisible() then
        return
    end

    if isDown and button == Input.MOUSE_BUTTON_LEFT and H.buttons ~= nil then
        if isInRect(H.buttons.set1, posX, posY) then
            H.vehicle:raSetPosition(1)
            return
        elseif isInRect(H.buttons.set2, posX, posY) then
            H.vehicle:raSetPosition(2)
            return
        elseif isInRect(H.buttons.toggle, posX, posY) then
            H.vehicle:raSetEnabled(not H.vehicle.spec_reelAuto.enabled)
            return
        elseif isInRect(H.buttons.reel, posX, posY) then
            H.vehicle:raSetReelSpeedEnabled(not H.vehicle.spec_reelAuto.reelSpeedEnabled)
            return
        elseif isInRect(H.buttons.liftMinus, posX, posY) then
            ReelAutomation.changeLiftLimit(H.vehicle, -1)
            return
        elseif isInRect(H.buttons.liftPlus, posX, posY) then
            ReelAutomation.changeLiftLimit(H.vehicle, 1)
            return
        elseif isInRect(H.buttons.damp, posX, posY) then
            H.vehicle:raSetDampingEnabled(not H.vehicle.spec_reelAuto.dampingEnabled)
            return
        elseif isInRect(H.buttons.reelMinus, posX, posY) then
            ReelAutomation.changeReelManual(H.vehicle, -1)
            return
        elseif isInRect(H.buttons.reelPlus, posX, posY) then
            ReelAutomation.changeReelManual(H.vehicle, 1)
            return
        elseif isInRect(H.buttons.close, posX, posY) then
            H.closed = true
            H.buttons = nil
            if H.editMode then
                H.setEditMode(false) -- speichert auch "closed"
            else
                H.saveSettings()
            end
            return
        end
    end

    if not H.editMode then
        return
    end

    if isDown and button == Input.MOUSE_BUTTON_LEFT and isInside(posX, posY) then
        H.dragging = true
        H.dragOffsetX = posX - H.posX
        H.dragOffsetY = posY - H.posY
    elseif isUp and button == Input.MOUSE_BUTTON_LEFT and H.dragging then
        H.dragging = false
        H.saveSettings()
    end

    if H.dragging then
        H.posX = posX - H.dragOffsetX
        H.posY = posY - H.dragOffsetY
        H.clampPosition()
    end
end

addModEventListener(listener)
