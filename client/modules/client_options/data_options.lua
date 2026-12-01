local syncingMouseControls = false

local function applyMouseControlMode(mode, options, panels)
    mode = math.max(0, math.min(2, tonumber(mode) or 0))
    if syncingMouseControls then
        return
    end

    syncingMouseControls = true
    options.mouseControlMode.value = mode
    options.classicControl.value = mode == 1
    options.smartLeftClick.value = mode == 2

    g_settings.set('mouseControlMode', mode)
    g_settings.set('classicControl', mode == 1)
    g_settings.set('smartLeftClick', mode == 2)
    g_settings.save()

    scheduleEvent(function()
        if not panels or not panels.generalPanel then return end

        local mouseControlModeCombobox = panels.generalPanel:recursiveGetChildById('mouseControlMode')
        if mouseControlModeCombobox then
            mouseControlModeCombobox:setCurrentOptionByData(mode, true)
        end

        local lootControlModeCombobox = panels.generalPanel:recursiveGetChildById('lootControlMode')
        if lootControlModeCombobox then
            lootControlModeCombobox:setVisible(mode == 1)
        end
    end, 1)

    syncingMouseControls = false
end

local DEFAULT_KEYBOARD_DELAY = 250

-- Keyboard delay row: the slider works only while "Use Default" is off.
local function applyKeyboardDelay(useDefault, delay, panels)
    delay = math.max(30, math.min(1000, math.floor(tonumber(delay) or DEFAULT_KEYBOARD_DELAY)))
    if modules.game_walk and modules.game_walk.setKeyboardDelay then
        modules.game_walk.setKeyboardDelay(useDefault and DEFAULT_KEYBOARD_DELAY or delay)
    end
    local widget = panels and panels.generalPanel and panels.generalPanel:recursiveGetChildById('keyboardDelay')
    if widget then
        widget:setText(tr('Keyboard Delay: %d ms', delay))
        widget:setEnabled(not useDefault)
        local bar = widget:getChildById('valueBar')
        if bar then bar:setEnabled(not useDefault) end
    end
end

local function applyTurnModifiers(options, changedKey, changedValue)
    local list = {}
    for _, entry in ipairs({ { 'turnModCtrl', 'Control' }, { 'turnModShift', 'Shift' }, { 'turnModAlt', 'Alt' } }) do
        local on = entry[1] == changedKey and changedValue or (entry[1] ~= changedKey and options[entry[1]].value)
        if on then list[#list + 1] = entry[2] end
    end
    if modules.game_walk and modules.game_walk.setTurnModifiers then
        modules.game_walk.setTurnModifiers(list)
    end
end

return {
    uiTextureBrightness = {
        value = 100,
        action = function(value, options, controller, panels)
            value = math.max(35, math.min(100, tonumber(value) or 100))
            if g_ui.setTextureBrightness then g_ui.setTextureBrightness(value / 100) end
            local panel = panels and panels.interface
            local widget = panel and panel:recursiveGetChildById('uiTextureBrightness')
            if widget then widget:setText(string.format('UI texture brightness: %d%%', value)) end
        end
    },
    vsync                             = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            g_window.setVerticalSync(value)
        end
    },
    showFps                           = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            modules.client_topmenu.setFpsVisible(value)
        end
    },
    showPing                          = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            modules.client_topmenu.setPingVisible(value)
        end
    },
    showServerName = {
        value = false,
        action = function(value)
            modules.client_topmenu.setServerNameVisible(value)
        end
    },
    fullscreen                        = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            g_window.setFullscreen(value)
        end
    },
    classicControl                    = {
        value = g_platform.isMobile() and true or false,
        action = function(value, options, controller, panels, extraWidgets)
            local mode = value and 1 or (options.smartLeftClick.value and 2 or 0)
            applyMouseControlMode(mode, options, panels)
        end
    },
    smartLeftClick                    = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            local mode = options.classicControl.value and 1 or (value and 2 or 0)
            applyMouseControlMode(mode, options, panels)
        end
    },
    mouseControlMode                  = {
        value = 0, -- Default to "Regular Controls"
        action = function(value, options, controller, panels, extraWidgets)
            applyMouseControlMode(value, options, panels)
        end
    },
    lootControlMode                   = {
        value = 0, -- Default to "Loot: Right"
        action = function(value, options, controller, panels, extraWidgets)
            -- We need a small delay to ensure the UI updates correctly
            scheduleEvent(function()
                -- Update the lootControlMode combobox - get it fresh each time
                local lootControlModeCombobox = panels.generalPanel:recursiveGetChildById('lootControlMode')
                if lootControlModeCombobox then
                    -- Force the combobox to select the right option
                    for i = 0, 2 do
                        if i == value then
                            lootControlModeCombobox:setCurrentOptionByData(i)
                            break
                        end
                    end
                end
            end, 50)
        end
    },
    returnDisablesChat                = false,
    autoChaseOverride                 = true,
    talkOnRightClick                  = false,
    moveStack                         = false,
    -- Options > Controls (Tibia-style first page)
    walkRightMouse                    = false,
    turnToMoveDirection               = false,
    useDefaultKeyboardDelay           = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            applyKeyboardDelay(value, options.keyboardDelay.value, panels)
        end
    },
    keyboardDelay                     = {
        value = DEFAULT_KEYBOARD_DELAY,
        action = function(value, options, controller, panels, extraWidgets)
            applyKeyboardDelay(options.useDefaultKeyboardDelay.value, value, panels)
        end
    },
    turnModCtrl                       = {
        value = true,
        action = function(value, options) applyTurnModifiers(options, 'turnModCtrl', value) end
    },
    turnModShift                      = {
        value = false,
        action = function(value, options) applyTurnModifiers(options, 'turnModShift', value) end
    },
    turnModAlt                        = {
        value = false,
        action = function(value, options) applyTurnModifiers(options, 'turnModAlt', value) end
    },
    -- "Press CTRL to Drag Complete Stacks" is the inverse of moveStack:
    -- on, a drag asks for the amount and Ctrl+drag moves the whole stack.
    ctrlDragStacks                    = {
        value = true,
        action = function(value, options)
            options.moveStack.value = not value
            g_settings.set('moveStack', not value)
        end
    },
    showStatusMessagesInConsole       = true,
    showEventMessagesInConsole        = true,
    showInfoMessagesInConsole         = true,
    showTimestampsInConsole           = true,
    showLevelsInConsole               = true,
    showPrivateMessagesInConsole      = true,
    showOthersStatusMessagesInConsole = false,
    showPrivateMessagesOnScreen       = true,
    showLootMessagesOnScreen          = true,
    showHighlightedUnderline          = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            local settings = g_settings.getNode('game_console') or {}
            settings.showHighlightedUnderline = value
            g_settings.setNode('game_console', settings)
            if modules and modules.game_console and modules.game_console.setShowHighlightedUnderline then
                modules.game_console.setShowHighlightedUnderline(value)
            end
        end
    },
    showOutfitsOnList                 = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            CharacterList.updateCharactersAppearances(value)
        end
    },
    openMaximized                     = false,
    backgroundFrameRate               = {
        value = 501,
        action = function(value, options, controller, panels, extraWidgets)
            local text, v = value, value
            if value <= 0 or value >= 501 then
                text = 'max'
                v = 0
            end

            panels.graphicsPanel:recursiveGetChildById('backgroundFrameRate'):setText(tr('Game framerate limit: %s', text))
            local apply = (modules.client_options and modules.client_options.setForegroundFrameLimit) or setForegroundFrameLimit
            if apply then apply(v) else g_app.setMaxFps(v) end
        end
    },
    -- Frame limit while the client window is not focused (another window in
    -- front, a second client, the bot running in the background). Rendering
    -- 250+ frames nobody looks at is most of the CPU a background client uses.
    -- Game logic and the bot do not depend on it. 61 = off.
    -- Containers the bot opened only to read or sort them are hidden; this
    -- shows them (handy to check what the bot keeps open).
    showBotContainers                 = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            if modules.game_containers and modules.game_containers.setShowHidden then
                modules.game_containers.setShowHidden(value)
            end
        end
    },
    inactiveFrameRate                 = {
        value = 30,
        action = function(value, options, controller, panels, extraWidgets)
            local off = value <= 0 or value >= 61
            local widget = panels.graphicsPanel and panels.graphicsPanel:recursiveGetChildById('inactiveFrameRate')
            if widget then
                widget:setText(tr('Framerate limit in background: %s', off and tr('off') or value))
            end
            local apply = (modules.client_options and modules.client_options.setInactiveFrameLimit) or setInactiveFrameLimit
            if apply then apply(off and 0 or value) end
        end
    },
    enableAudio                       = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            if g_sounds then
                g_sounds.setAudioEnabled(value)
            end

            if value then
                extraWidgets.audioButton:setIcon('/images/topbuttons/button_mute_up')
            else
                extraWidgets.audioButton:setIcon('/images/topbuttons/button_mute_pressed')
            end
        end
    },
    enableMusicSound                  = {
        -- This is only the first-run default. options.lua registers it with
        -- g_settings.setDefault(), so an explicit user choice remains saved.
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            if g_sounds then
                g_sounds.getChannel(SoundChannels.Music):setEnabled(value)
            end
        end
    },
    musicSoundVolume                  = {
        value = 100,
        action = function(value, options, controller, panels, extraWidgets)
            if g_sounds then
                g_sounds.getChannel(SoundChannels.Music):setGain(value / 100)
            end
            panels.soundPanel:recursiveGetChildById('musicSoundVolume'):setText(tr('Music volume: %d', value))
        end
    },
    enableLights                      = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setDrawLights(value and options.ambientLight.value < 100)
            panels.graphicsEffectsPanel:recursiveGetChildById('ambientLight'):setEnabled(value)
        end
    },
    limitVisibleDimension             = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setLimitVisibleDimension(value)
        end
    },
    floatingEffect                    = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            g_map.setFloatingEffect(value)
        end
    },
    ambientLight                      = {
        value = 0,
        action = function(value, options, controller, panels, extraWidgets)
            panels.graphicsEffectsPanel:recursiveGetChildById('ambientLight'):setText(string.format(
                'Ambient light: %s%%', value))
            panels.gameMapPanel:setMinimumAmbientLight(value / 100)
            panels.gameMapPanel:setDrawLights(options.enableLights.value)
        end
    },
    displayNames                      = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setDrawNames(value)

            if g_gameConfig.isDrawingInformationByWidget() then
                modules.game_creatureinformation.toggleInformation()
            end
        end
    },
    displayHealth                     = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setDrawHealthBars(value)

            if g_gameConfig.isDrawingInformationByWidget() then
                modules.game_creatureinformation.toggleInformation()
            end
        end
    },
    displayMana                       = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setDrawManaBar(value)

            if g_gameConfig.isDrawingInformationByWidget() then
                modules.game_creatureinformation.toggleInformation()
            end
        end
    },
    displayHarmony                     = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setDrawHarmony(value)
        end
    },
    displayText                       = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            g_app.setDrawTexts(value)
        end
    },
    walkTeleportDelay                 = {
        value = 50,
        action = function(value, options, controller, panels, extraWidgets)
            -- The slider is no longer on the Controls page; the value still applies.
            local widget = panels.generalPanel and panels.generalPanel:recursiveGetChildById('walkTeleportDelay')
            if widget then widget:setText(string.format('Walk delay after teleport: %sms', value)) end
        end
    },
    walkStairsDelay                   = {
        value = 50,
        action = function(value, options, controller, panels, extraWidgets)
            -- The slider is no longer on the Controls page; the value still applies.
            local widget = panels.generalPanel and panels.generalPanel:recursiveGetChildById('walkStairsDelay')
            if widget then widget:setText(string.format('Walk delay after floor change: %sms', value)) end
        end
    },
    hotkeyDelay                       = {
        value = 70,
        action = function(value, options, controller, panels, extraWidgets)
            local widget = panels.generalPanel and panels.generalPanel:recursiveGetChildById('hotkeyDelay')
            if widget then widget:setText(string.format('Hotkey delay: %sms', value)) end
        end
    },
    crosshair                         = {
        value = 'default',
        action = function(value, options, controller, panels, extraWidgets)
            local crossPath = '/images/game/crosshair/'
            local newValue = value
            if newValue == 'disabled' then
                newValue = nil
            end

            panels.gameMapPanel:setCrosshairTexture(newValue and crossPath .. newValue or nil)
            panels.interface:recursiveGetChildById('crosshair'):setCurrentOptionByData(newValue, true)
        end
    },
    nativeCursor = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            if value then
                -- Disable animated cursor when native cursor is enabled
                if options.showAnimatedCursor.value then
                    options.showAnimatedCursor.value = false
                    g_settings.set('showAnimatedCursor', false)
                    panels.gameMapPanel:setCursorAnimations(false)
                    -- Update the UI checkbox
                    local widget = panels.interface:recursiveGetChildById('showAnimatedCursor')
                    if widget then
                        widget:setChecked(false)
                    end
                end
                -- Set native cursor mode flag
                g_mouse.setUseNativeCursor(true)
                -- Push cursor to mark as changed (prevents game from overriding)
                g_mouse.pushCursor('window')
                -- Then restore to native Windows cursor
                g_window.restoreMouseCursor()
            else
                g_mouse.setUseNativeCursor(false)
                g_mouse.popCursor('window')
            end
        end
    },
    enableHighlightMouseTarget        = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setDrawHighlightTarget(value)
        end
    },
    showAnimatedCursor = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            if value then
                -- Disable native cursor when animated cursor is enabled
                if options.nativeCursor.value then
                    options.nativeCursor.value = false
                    g_settings.set('nativeCursor', false)
                    g_mouse.popCursor('window')
                    -- Update the UI checkbox
                    local widget = panels.interface:recursiveGetChildById('nativeCursor')
                    if widget then
                        widget:setChecked(false)
                    end
                end
            end
            panels.gameMapPanel:setCursorAnimations(value)
        end
    },
    showDragIcon        = {
        value = true,
    },
    antialiasingMode                  = {
        value = 1,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setAntiAliasingMode(value)
            panels.graphicsPanel:recursiveGetChildById('antialiasingMode'):setCurrentOptionByData(value, true)
        end
    },
    optimizeFps                       = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            g_app.optimize(value)
        end
    },
    forceEffectOptimization           = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            g_app.forceEffectOptimization(value)
        end
    },
    drawEffectOnTop                   = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            g_app.setDrawEffectOnTop(value)
        end
    },
    floorViewMode                     = {
        value = 1,
        action = function(value, options, controller, panels, extraWidgets)
            panels.gameMapPanel:setFloorViewMode(value)
            panels.graphicsEffectsPanel:recursiveGetChildById('floorViewMode'):setCurrentOptionByData(value, true)

            local fadeMode = value == 1
            panels.graphicsEffectsPanel:recursiveGetChildById('floorFading'):setEnabled(fadeMode)
        end
    },
    floorFading                       = {
        value = 500,
        action = function(value, options, controller, panels, extraWidgets)
            panels.graphicsEffectsPanel:recursiveGetChildById('floorFading'):setText(string.format('Floor Fading: %s ms',
                value))
            panels.gameMapPanel:setFloorFading(tonumber(value))
        end
    },
    asyncTxtLoading                   = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            if g_game.isUsingProtobuf() then
                value = true
            elseif g_app.isEncrypted() then
                local asyncWidget = panels.graphicsPanel:recursiveGetChildById('asyncTxtLoading')
                asyncWidget:setEnabled(false)
                asyncWidget:setChecked(false)
                return
            end

            g_app.setLoadingAsyncTexture(value)
        end
    },
    -- Old 1x/1.5x/2x HUD scale; kept for the mobile zoom buttons only. On PC
    -- the finer UI scale below is used (an old value is taken over once).
    hudScale                          = {
        event = nil,
        value = g_platform.isMobile() and 2 or 0,
        action = function(value, options, controller, panels, extraWidgets)
            if not g_platform.isMobile() then return end
            value = value / 2
            if options.hudScale.event ~= nil then
                removeEvent(options.hudScale.event)
            end
            options.hudScale.event = scheduleEvent(function()
                g_app.setHUDScale(math.max(value + 0.5, 1))
                options.hudScale.event = nil
            end, 250)
        end
    },
    -- Size of the whole interface (windows, panels, texts), in finer steps.
    uiScale                           = {
        event = nil,
        steps = { 1.0, 1.1, 1.2, 1.25, 1.3, 1.4, 1.5, 1.6, 1.75, 2.0, 2.25, 2.5, 3.0 },
        value = 1,
        -- A missing setting reads as 0: then the old HUD scale is taken over.
        migrated = (function()
            if g_platform.isMobile() or not g_settings.exists('hudScale') then return 1 end
            local old = math.max((tonumber(g_settings.getNumber('hudScale')) or 0) / 2 + 0.5, 1)
            local best = 1
            for i, step in ipairs({ 1.0, 1.1, 1.2, 1.25, 1.3, 1.4, 1.5, 1.6, 1.75, 2.0, 2.25, 2.5, 3.0 }) do
                if math.abs(step - old) < 0.001 then best = i end
            end
            return best
        end)(),
        action = function(value, options, controller, panels, extraWidgets)
            if g_platform.isMobile() then return end
            local steps = options.uiScale.steps
            local index = math.floor(tonumber(value) or 0)
            if index < 1 then index = options.uiScale.migrated or 1 end
            local scale = steps[math.max(1, math.min(#steps, index))]
            if options.uiScale.event ~= nil then
                removeEvent(options.uiScale.event)
            end
            -- Applied a moment after the slider stops, so it does not jump while dragging.
            options.uiScale.event = scheduleEvent(function()
                g_app.setHUDScale(scale)
                options.uiScale.event = nil
            end, 400)
            local widget = panels.interfaceHUD and panels.interfaceHUD:recursiveGetChildById('uiScale')
            if widget then widget:setText(tr('Interface scale') .. string.format(': %d%%', math.floor(scale * 100 + 0.5))) end
        end
    },
    creatureInformationScale          = {
        value = g_platform.isMobile() and 2 or 0,
        action = function(value, options, controller, panels, extraWidgets)
            if value == 0 then
                value = g_window.getDisplayDensity() - 0.5
            else
                value = value / 2
            end
            g_app.setCreatureInformationScale(math.max(value + 0.5, 1))
            panels.interfaceHUD:recursiveGetChildById('creatureInformationScale'):setText(string.format(
                'Creature Information Scale: %sx', math.max(value + 0.5, 1)))
        end
    },
    staticTextScale                   = {
        value = g_platform.isMobile() and 2 or 0,
        action = function(value, options, controller, panels, extraWidgets)
            if value == 0 then
                value = g_window.getDisplayDensity() - 0.5
            else
                value = value / 2
            end
            g_app.setStaticTextScale(math.max(value + 0.5, 1))
            panels.interfaceHUD:recursiveGetChildById('staticTextScale'):setText(string.format('Message Scale: %sx',
                math.max(value + 0.5, 1)))
        end
    },
    animatedTextScale                 = {
        value = g_platform.isMobile() and 2 or 0,
        action = function(value, options, controller, panels, extraWidgets)
            if value == 0 then
                value = g_window.getDisplayDensity() - 0.5
            else
                value = value / 2
            end
            g_app.setAnimatedTextScale(math.max(value + 0.5, 1))
            panels.interfaceHUD:recursiveGetChildById('animatedTextScale'):setText(
                tr('Animated Message Scale: %sx', math.max(value + 0.5, 1)))
        end
    },
    showLeftExtraPanel                = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            modules.game_interface.getLeftExtraPanel():setOn(value)
            -- Update action bars when left extra panel visibility changes
            if modules.game_actionbar and modules.game_actionbar.updateVisibleWidgetsExternal then
                addEvent(function()
                    modules.game_actionbar.updateVisibleWidgetsExternal()
                end)
            end
        end
    },
    showLeftPanel                     = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            modules.game_interface.getLeftPanel():setOn(value)
            -- Update action bars when left panel visibility changes
            if modules.game_actionbar and modules.game_actionbar.updateVisibleWidgetsExternal then
                addEvent(function()
                    modules.game_actionbar.updateVisibleWidgetsExternal()
                end)
            end
        end
    },
    showRightExtraPanel               = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            modules.game_interface.getRightExtraPanel():setOn(value)
            -- Update action bars when right extra panel visibility changes
            if modules.game_actionbar and modules.game_actionbar.updateVisibleWidgetsExternal then
                addEvent(function()
                    modules.game_actionbar.updateVisibleWidgetsExternal()
                end)
            end
        end
    },
    showSpellGroupCooldowns           = {
        value = true,
        action = function(value, options, controller, panels, extraWidgets)
            modules.game_cooldown.setSpellGroupCooldownsVisible(value)
        end
    },
    dontStretchShrink                 = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            addEvent(function()
                modules.game_interface.updateStretchShrink()
            end)
        end
    },
    setEffectAlphaScroll              = {
        value = 100,
        action = function(value, options, controller, panels, extraWidgets)
            g_client.setEffectAlpha(value / 100)
            panels.graphicsEffectsPanel:recursiveGetChildById('setEffectAlphaScroll'):setText(tr('Opacity Effect: %s%%',
                value))
        end
    },
    setMissileAlphaScroll             = {
        value = 100,
        action = function(value, options, controller, panels, extraWidgets)
            g_client.setMissileAlpha(value / 100)
            panels.graphicsEffectsPanel:recursiveGetChildById('setMissileAlphaScroll'):setText(tr(
                'Opacity Missile: %s%%', value))
        end
    },
    distFromCenScrollbar              = {
        value = 0,
        action = function(value, options, controller, panels, extraWidgets)
            local bar = modules.game_healthcircle.optionPanel:recursiveGetChildById('distFromCenScrollbar')
            bar:setText(tr('Distance: %s', bar:recursiveGetChildById('valueBar'):getValue()))
            modules.game_healthcircle.setDistanceFromCenter(bar:recursiveGetChildById('valueBar'):getValue())
        end
    },
    opacityScrollbar                  = {
        value = 0,
        action = function(value, options, controller, panels, extraWidgets)
            local bar = modules.game_healthcircle.optionPanel:recursiveGetChildById('opacityScrollbar')
            bar:setText(tr('Opacity: %s', bar:recursiveGetChildById('valueBar'):getValue() / 100))
            modules.game_healthcircle.setCircleOpacity(bar:recursiveGetChildById('valueBar'):getValue() / 100)
        end
    },
    profile                           = {
        value = 1,
        action = function(value, options)
            if tonumber(options.profile.value) == tonumber(value) then return end
            if modules.game_bot and modules.game_bot.save then modules.game_bot.save() end
            local manager = modules.client_botprofiles
            if manager and manager.queueProfileChange then manager.queueProfileChange() end
        end
    },
    rightJoystick                     = {
        value = false,
        action = function(value, options, controller, panels, extraWidgets)
            if not g_platform.isMobile() then return end
            if value == true then
                modules.game_shortcuts.getPanel():breakAnchors()
                modules.game_shortcuts.getPanel():addAnchor(AnchorBottom, "parent", AnchorBottom)
                modules.game_shortcuts.getPanel():addAnchor(AnchorLeft, "parent", AnchorLeft)

                modules.game_joystick.getPanel():breakAnchors()
                modules.game_joystick.getPanel():addAnchor(AnchorBottom, "parent", AnchorBottom)
                modules.game_joystick.getPanel():addAnchor(AnchorRight, "parent", AnchorRight)
            else
                modules.game_joystick.getPanel():breakAnchors()
                modules.game_joystick.getPanel():addAnchor(AnchorBottom, "parent", AnchorBottom)
                modules.game_joystick.getPanel():addAnchor(AnchorLeft, "parent", AnchorLeft)

                modules.game_shortcuts.getPanel():breakAnchors()
                modules.game_shortcuts.getPanel():addAnchor(AnchorBottom, "parent", AnchorBottom)
                modules.game_shortcuts.getPanel():addAnchor(AnchorRight, "parent", AnchorRight)
            end
        end
    },
    showExpiryInInvetory              = {
        value = true,
        event = nil,
        action = function(value, options, controller, panels, extraWidgets)
            if options.showExpiryInContainers.event ~= nil then
                removeEvent(options.showExpiryInInvetory.event)
            end
            options.showExpiryInInvetory.event = scheduleEvent(function()
                modules.game_inventory.reloadInventory()
                options.showExpiryInInvetory.event = nil
            end, 100)
        end
    },
    showExpiryInContainers            = {
        value = true,
        event = nil,
        action = function(value, options, controller, panels, extraWidgets)
            if options.showExpiryInContainers.event ~= nil then
                removeEvent(options.showExpiryInContainers.event)
            end
            options.showExpiryInContainers.event = scheduleEvent(function()
                modules.game_containers.reloadContainers()
                options.showExpiryInContainers.event = nil
            end, 100)
        end
    },
    showExpiryOnUnusedItems           = true,
    framesRarity                      = {
        value = 'frames',
        event = nil,
        action = function(value, options, controller, panels, extraWidgets)
            local newValue = value
            if newValue == 'None' then
                newValue = nil
            end
            panels.interface:recursiveGetChildById('frames'):setCurrentOptionByData(newValue, true)
            if options.framesRarity.event ~= nil then
                removeEvent(options.framesRarity.event)
            end
            options.framesRarity.event = scheduleEvent(function()
                modules.game_containers.reloadContainers()
                options.framesRarity.event = nil
            end, 100)
        end
    },
    autoSwitchPreset                  = false,
    listKeybindsPanel                 = {
        action = function(value, options, controller, panels, extraWidgets)
            listKeybindsComboBox(value)
        end
    },
    graphicalCooldown = {
        value = true,
        action = function(value)
            modules.game_actionbar.toggleCooldownOption()
        end,
    },
    cooldownSecond = {
        value = true,
        action = function(value)
            modules.game_actionbar.toggleCooldownOption()
        end,
    },
    actionBarShowBottom1 = {
        value = true,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar13") or false
            modules.game_actionbar.configureActionBar('actionBarShowBottom1', allBox and value)
        end,
    },
    actionBarShowBottom2 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar13") or false
            modules.game_actionbar.configureActionBar('actionBarShowBottom2', allBox and value)
        end,
    },
    actionBarShowBottom3 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar13") or false
            modules.game_actionbar.configureActionBar('actionBarShowBottom3', allBox and value)
        end,
    },
    actionBarShowLeft1 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar46") or false
            modules.game_actionbar.configureActionBar('actionBarShowLeft1', allBox and value)
        end,
    },
    actionBarShowLeft2 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar46") or false
            modules.game_actionbar.configureActionBar('actionBarShowLeft2', allBox and value)
        end,
    },
    actionBarShowLeft3 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar46") or false
            modules.game_actionbar.configureActionBar('actionBarShowLeft3', allBox and value)
        end,
    },
    actionBarShowRight1 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar79") or false
            modules.game_actionbar.configureActionBar('actionBarShowRight1', allBox and value)
            return true
        end,
    },
    actionBarShowRight2 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar79") or false
            modules.game_actionbar.configureActionBar('actionBarShowRight2', allBox and value)
        end,
    },
    actionBarShowRight3 = {
        value = false,
        action = function(value)
            local allBox = modules.client_options.getOption("allActionBar79") or false
            modules.game_actionbar.configureActionBar('actionBarShowRight3', allBox and value)
        end,
    },
    allActionBar46 = {
        value = false,
        action = function(value)
            local huds = {"actionBarShowLeft1", "actionBarShowLeft2", "actionBarShowLeft3"}
            for _, actionBar in pairs(huds) do
                local hud =  panels.actionbars:recursiveGetChildById(actionBar)
                if value then
                    hud:enable()
                else
                    hud:disable()
                end
                modules.game_actionbar.configureActionBar(actionBar, (value and hud:isChecked()))
            end
        end,
    },
    allActionBar13 = {
        value = true,
        action = function(value)
            local huds = {"actionBarShowBottom1", "actionBarShowBottom2", "actionBarShowBottom3"}
            for _, actionBar in pairs(huds) do
                local hud =  panels.actionbars:recursiveGetChildById(actionBar)
                if value then
                    hud:enable()
                else
                    hud:disable()
                end
                modules.game_actionbar.configureActionBar(actionBar, (value and hud:isChecked()))
            end
        end,
    },
    allActionBar79 = {
        value = false,
        action = function(value)
            local huds = {"actionBarShowRight1", "actionBarShowRight2", "actionBarShowRight3"}
            for _, actionBar in pairs(huds) do
                local hud = panels.actionbars:recursiveGetChildById(actionBar)
                if value then
                    hud:enable()
                else
                    hud:disable()
                end
                modules.game_actionbar.configureActionBar(actionBar, (value and hud:isChecked()))
            end
        end,
    },
    actionTooltip = {
        value = true,
        action = function(value)
            modules.game_actionbar.updateVisibleOptions('tooltip', value)
        end,
    },
    showSpellParameters = {
        value = true,
        action = function(value)
            modules.game_actionbar.updateVisibleOptions('parameter', value)
        end,
    },
    showHKObjectsBars = {
        value = true,
        action = function(value)
            modules.game_actionbar.updateVisibleOptions('amount', value)
        end,
    },
    showAssignedHKButton = {
        value = true,
        action = function(value)
            modules.game_actionbar.updateVisibleOptions('hotkey', value)
        end,
    },
    actionBarBottomLocked = false,
    actionBarLeftLocked = false,
    actionBarRightLocked = false,
    setOwnSpellEffectAlphaScroll = {
        value = 100,
        action = function(value, options, controller, panels, extraWidgets)
            panels.graphicsEffectsPanel:recursiveGetChildById('setOwnSpellEffectAlphaScroll'):setText(string.format('Own Spells Effect: %s %%',
                value))
            g_client.setOwnSpellEffectAlpha(value / 100)
        end
    },
    setOtherPlayerSpellEffectAlphaScroll = {
        value = 100,
        action = function(value, options, controller, panels, extraWidgets)
            panels.graphicsEffectsPanel:recursiveGetChildById('setOtherPlayerSpellEffectAlphaScroll'):setText(string.format('Other Player Spells Effect: %s %%',
                value))
           g_client.setOtherPlayerSpellEffectAlpha(value / 100)
        end
    },
    setCreatureSpellEffectAlphaScroll = {
        value = 100,
        action = function(value, options, controller, panels, extraWidgets)
            panels.graphicsEffectsPanel:recursiveGetChildById('setCreatureSpellEffectAlphaScroll'):setText(string.format('Creature Spells Effect: %s %%',
                value))
            g_client.setCreatureSpellEffectAlpha(value / 100)
        end
    },
    setBossAreaCreatureEffectAlphaScroll = {
        value = 100,
        action = function(value, options, controller, panels, extraWidgets)
            panels.graphicsEffectsPanel:recursiveGetChildById('setBossAreaCreatureEffectAlphaScroll'):setText(string.format('Boss Area Creature Effect: %s %%',
                value))
           g_client.setBossAreaCreatureEffectAlpha(value / 100)
        end
    },
    showInfoBanner = true,
}
