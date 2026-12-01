local options = dofile("data_options")
-- Default of every option as shipped, for the Reset button.
local optionDefaults = {}
for key, obj in pairs(options) do
    if type(obj) == 'table' then
        optionDefaults[key] = obj.value
    else
        optionDefaults[key] = obj
    end
end
local settingsSaveEvent = nil

local function scheduleSettingsSave()
    if settingsSaveEvent then
        removeEvent(settingsSaveEvent)
    end
    settingsSaveEvent = scheduleEvent(function()
        settingsSaveEvent = nil
        g_settings.save()
    end, 250)
end

panels = {
    generalPanel = nil,
    graphicsPanel = nil,
    soundPanel = nil,
    gameMapPanel = nil,
    graphicsEffectsPanel = nil,
    interfaceHUD = nil,
    interface = nil,
    misc = nil,
    miscHelp = nil,
    keybindsPanel = nil
}

-- Hook into application exit to ensure settings are saved
local function onAppExit()
    g_settings.save()
end

-- Register the exit hook when the module is loaded
connect(g_app, { onExit = onAppExit })

-- LuaFormatter off
local buttons = { {

    text = "Controls",
    icon = "/images/icons/icon_controls",
    open = "generalPanel",
    subCategories = { {
        text = "General Hotkeys",
        open = "keybindsPanel"
    } }
}, {
    text = "Interface",
    icon = "/images/icons/icon_interface",
    open = "interface",
    subCategories = { {
        text = "HUD",
        open = "interfaceHUD"
    }, {
        text = "Console",
        open = "interfaceConsole"
    }, {
        text = "Action Bars",
        open = "actionbars"
    } }
}, {
    text = "Graphics",
    icon = "/images/icons/icon_graphics",
    open = "graphicsPanel",
    subCategories = { {
        text = "Effects",
        open = "graphicsEffectsPanel"
    } }
}, {
    text = "Misc.",
    icon = "/images/icons/icon_misc",
    open = "misc",
    subCategories = { --[[ {
        text = "GamePlay",
        open = "GamePlay"
    },  {
        text = "Screenshots",
        open = "Screenshots"
    }, ]] {
        text = "Help",
        open = "miscHelp"
    } }
} }

-- LuaFormatter on
local extraWidgets = {
    audioButton = nil,
    optionsButton = nil,
    logoutButton = nil,
    optionsButtons = nil
}

local function toggleDisplays()
    if options['displayNames'].value and options['displayHealth'].value and options['displayMana'].value and options['displayHarmony'].value then
        setOption('displayNames', false)
    elseif options['displayHealth'].value then
        setOption('displayHealth', false)
        setOption('displayMana', false)
        setOption('displayHarmony', false)
    else
        if not options['displayNames'].value and not options['displayHealth'].value then
            setOption('displayNames', true)
        else
            setOption('displayHealth', true)
            setOption('displayMana', true)
            setOption('displayHarmony', true)
        end
    end
end

local function toggleOption(key)
    setOption(key, not getOption(key))
end

local function setupComboBox()
    local crosshairCombo = panels.interface:recursiveGetChildById('crosshair')
    local antialiasingModeCombobox = panels.graphicsPanel:recursiveGetChildById('antialiasingMode')
    local floorViewModeCombobox = panels.graphicsEffectsPanel:recursiveGetChildById('floorViewMode')
    local framesRarityCombobox = panels.interface:recursiveGetChildById('frames')
    local vocationPresetsCombobox = panels.keybindsPanel:recursiveGetChildById('list')
    local listKeybindsPanel = panels.keybindsPanel:recursiveGetChildById('list')
    local mouseControlModeCombobox = panels.generalPanel:recursiveGetChildById('mouseControlMode')
    local lootControlModeCombobox = panels.generalPanel:recursiveGetChildById('lootControlMode')

    for k, v in pairs({ { 'Disabled', 'disabled' }, { 'Default', 'default' }, { 'Full', 'full' }, { 'Animation', 'animation' } }) do
        crosshairCombo:addOption(v[1], v[2])
    end

    crosshairCombo.onOptionChange = function(comboBox, option)
        setOption('crosshair', comboBox:getCurrentOption().data)
    end

    mouseControlModeCombobox:addOption('Regular Controls', 0)
    mouseControlModeCombobox:addOption('Classic Controls', 1)
    mouseControlModeCombobox:addOption('Left Smart-Click', 2)

    lootControlModeCombobox:addOption('Loot: Right', 0)
    lootControlModeCombobox:addOption('Loot: SHIFT+Right', 1)
    lootControlModeCombobox:addOption('Loot: Left', 2)
    
    lootControlModeCombobox.onOptionChange = function(comboBox, option)
        setOption('lootControlMode', comboBox:getCurrentOption().data)
    end

    mouseControlModeCombobox.onOptionChange = function(comboBox, option)
        local selectedOption = comboBox:getCurrentOption().data
        setOption('mouseControlMode', selectedOption)
        
        -- The mouseControlMode action handler will take care of updating
        -- classicControl and smartLeftClick, and their UI visibility
    end

    for k, t in pairs({ 'None', 'Antialiasing', 'Smooth Retro' }) do
        antialiasingModeCombobox:addOption(t, k - 1)
    end

    antialiasingModeCombobox.onOptionChange = function(comboBox, option)
        setOption('antialiasingMode', comboBox:getCurrentOption().data)
    end


    for k, t in pairs({ 'Normal', 'Fade', 'Locked', 'Always', 'Always with transparency' }) do
        floorViewModeCombobox:addOption(t, k - 1)
    end

    floorViewModeCombobox.onOptionChange = function(comboBox, option)
        setOption('floorViewMode', comboBox:getCurrentOption().data)
    end

    for k, v in pairs({ { 'None', 'none' }, { 'Frames', 'frames' }, { 'Corners', 'corners' } }) do
        framesRarityCombobox:addOption(v[1], v[2])
    end

    framesRarityCombobox.onOptionChange = function(comboBox, option)
        setOption('framesRarity', comboBox:getCurrentOption().data)
    end

    local profileCombobox = panels.misc:recursiveGetChildById('profile')

    for i = 1, 10 do
        profileCombobox:addOption(tostring(i), i)
    end

    profileCombobox.onOptionChange = function(comboBox, option)
        setOption('profile', comboBox:getCurrentOption().data)
    end

    for _, preset in ipairs(Keybind.presets) do
        listKeybindsPanel:addOption(preset)
    end
    listKeybindsPanel.onOptionChange = function(comboBox, option)
        setOption('listKeybindsPanel', option)
    end
    panels.keybindsPanel.presets.list:setCurrentOption(Keybind.currentPreset)
end

local setupTries = 0
local function setup()
    -- After a language change all modules reload; wait for the game interface.
    if not modules.game_interface or not modules.game_interface.getMapPanel then
        setupTries = setupTries + 1
        if setupTries < 50 then scheduleEvent(setup, 100) end
        return
    end
    panels.gameMapPanel = modules.game_interface.getMapPanel()

    setupComboBox()

    -- load options
    -- Each option loads on its own: after a language change every module is
    -- reloaded, and one option whose module was not ready yet (action bars,
    -- for example) used to stop the loop, so the options after it, such as
    -- the action bar settings or Enable lights, came back unchecked.
    local failed = {}
    for k, obj in pairs(options) do
        if k ~= 'mouseControlMode' and k ~= 'classicControl' and k ~= 'smartLeftClick' then
            local v = obj.value
            local value
            if type(v) == 'boolean' then
                value = g_settings.getBoolean(k)
            elseif type(v) == 'number' then
                value = g_settings.getNumber(k)
            elseif type(v) == 'string' then
                value = g_settings.getString(k)
            end
            if value ~= nil then
                local ok, err = false, 'game interface not loaded'
                if modules.game_interface then
                    ok, err = pcall(setOption, k, value, true)
                end
                if not ok then
                    obj.value = value
                    failed[k] = value
                    g_logger.debug(string.format('[client_options] %s not applied yet: %s', k, tostring(err)))
                end
            end
        end
    end
    local tries = 0
    local function retryFailed()
        tries = tries + 1
        local left = false
        for k, value in pairs(failed) do
            if modules.game_interface and pcall(setOption, k, value, true) then
                failed[k] = nil
            else
                left = true
            end
        end
        if left and tries < 10 then
            scheduleEvent(retryFailed, 500)
        elseif left then
            for k in pairs(failed) do
                g_logger.warning(string.format('[client_options] Could not apply option %s', k))
            end
        end
    end
    if next(failed) then
        scheduleEvent(retryFailed, 300)
    end

    -- Load these linked settings once, in a deterministic order. The old pairs()
    -- loop could restore Classic and then overwrite it with another legacy flag.
    local mouseControlMode = g_settings.getNumber('mouseControlMode')
    if mouseControlMode < 0 or mouseControlMode > 2 then
        mouseControlMode = 0
    end
    if mouseControlMode == 0 then
        if g_settings.getBoolean('classicControl') then
            mouseControlMode = 1
        elseif g_settings.getBoolean('smartLeftClick') then
            mouseControlMode = 2
        end
    end
    setOption('mouseControlMode', mouseControlMode, true)
    
    -- Schedule combobox updates to ensure they happen after UI setup is complete
    scheduleEvent(function()
        local mouseControlModeCombobox = panels.generalPanel:recursiveGetChildById('mouseControlMode')
        local lootControlModeCombobox = panels.generalPanel:recursiveGetChildById('lootControlMode')
        
        if mouseControlModeCombobox then
            -- Use setCurrentOptionByData for more precise control
            for i = 0, 2 do
                if i == options.mouseControlMode.value then
                    mouseControlModeCombobox:setCurrentOptionByData(i, true)
                    break
                end
            end
        end
        
        if lootControlModeCombobox then
            -- Use setCurrentOptionByData for more precise control
            for i = 0, 2 do
                if i == options.lootControlMode.value then
                    lootControlModeCombobox:setCurrentOptionByData(i, true)
                    break
                end
            end
        end
        
        -- Update loot control mode visibility
        if lootControlModeCombobox and mouseControlModeCombobox then
            if options.mouseControlMode.value == 1 then
                lootControlModeCombobox:setVisible(true)
            else
                lootControlModeCombobox:setVisible(false)
            end
        end
    end, 100)

    -- The Sound page is gone: game sounds (and the bot's alarms, which use
    -- g_sounds.play) always reach Windows. The top bar mute button still
    -- silences the client until the next start.
    pcall(setOption, 'enableAudio', true, true)

    -- Reloaded while in game (language change): put the options gear back.
    if g_game.isOnline() then
        scheduleEvent(function() pcall(setupOptionsMainButton) end, 200)
    end

    local talkOnRightClick = panels.generalPanel:recursiveGetChildById('talkOnRightClick')
    if talkOnRightClick then
        local parent = talkOnRightClick:getParent()
        parent:setVisible(false)
        parent:setHeight(0)
        parent:setMarginTop(0)
    end
end


controller = Controller:new()
controller:setUI('options')

-- Frame limits: the user's limit while the window is focused, a lower one
-- while it is in the background. Focus has no event in Lua, so it is checked
-- twice a second (one cheap call).
local foregroundFps = 0
local inactiveFps = 30
local lastFocus = nil
local focusWatchEvent = nil

local function windowFocused()
    if g_window.hasFocus then return g_window.hasFocus() end
    return true
end

function applyFrameLimit()
    local fps = foregroundFps
    if inactiveFps > 0 and not windowFocused() then
        fps = foregroundFps > 0 and math.min(foregroundFps, inactiveFps) or inactiveFps
    end
    if g_app.getMaxFps() ~= fps then
        g_app.setMaxFps(fps)
    end
end

function setForegroundFrameLimit(fps)
    foregroundFps = fps or 0
    applyFrameLimit()
end

function setInactiveFrameLimit(fps)
    inactiveFps = fps or 0
    applyFrameLimit()
end

local function startFocusWatch()
    if focusWatchEvent then return end
    focusWatchEvent = cycleEvent(function()
        local focused = windowFocused()
        if focused ~= lastFocus then
            lastFocus = focused
            applyFrameLimit()
        end
    end, 500)
end

local function stopFocusWatch()
    if focusWatchEvent then
        removeEvent(focusWatchEvent)
        focusWatchEvent = nil
    end
end

function controller:onInit()
    startFocusWatch()
    -- "Press CTRL to Drag Complete Stacks" replaces "Move stacks directly"
    -- (its inverse): keep what the player had chosen before.
    if not g_settings.exists('ctrlDragStacks') then
        g_settings.set('ctrlDragStacks', not g_settings.getBoolean('moveStack'))
    end
    for k, obj in pairs(options) do
        if type(obj) ~= "table" then
            obj = { value = obj }
            options[k] = obj
        end
        g_settings.setDefault(k, obj.value)
    end

    extraWidgets.audioButton = modules.client_topmenu.addTopRightToggleButton('audioButton', tr('Audio'),
        '/images/topbuttons/button_mute_up', function() toggleOption('enableAudio') end)

    extraWidgets.optionsButton = modules.client_topmenu.addTopRightToggleButton('optionsButton', tr('Options'),
        '/images/topbuttons/button_options', toggle)

    extraWidgets.logoutButton = modules.client_topmenu.addTopRightToggleButton('logoutButton', tr('Exit'),
        '/images/topbuttons/logout', toggle)

    panels.generalPanel = g_ui.loadUI('styles/controls/general', controller.ui.optionsTabContent)
    panels.keybindsPanel = g_ui.loadUI('styles/controls/keybinds', controller.ui.optionsTabContent)

    panels.graphicsPanel = g_ui.loadUI('styles/graphics/graphics', controller.ui.optionsTabContent)
    panels.graphicsEffectsPanel = g_ui.loadUI('styles/graphics/effects', controller.ui.optionsTabContent)

    panels.interface = g_ui.loadUI('styles/interface/interface', controller.ui.optionsTabContent)
    panels.interfaceConsole = g_ui.loadUI('styles/interface/console', controller.ui.optionsTabContent)
    panels.interfaceHUD = g_ui.loadUI('styles/interface/HUD', controller.ui.optionsTabContent)
    panels.actionbars = g_ui.loadUI('styles/interface/actionbars', controller.ui.optionsTabContent)

    panels.soundPanel = g_ui.loadUI('styles/sound/audio', controller.ui.optionsTabContent)

    panels.misc = g_ui.loadUI('styles/misc/misc', controller.ui.optionsTabContent)
    panels.miscHelp = g_ui.loadUI('styles/misc/help', controller.ui.optionsTabContent)

    self.ui:hide()

    configureCharacterCategories()
    addEvent(setup)
    
    -- Add a special delayed event to update comboboxes after everything is loaded
    scheduleEvent(function()
        local mouseControlModeCombobox = panels.generalPanel:recursiveGetChildById('mouseControlMode')
        local lootControlModeCombobox = panels.generalPanel:recursiveGetChildById('lootControlMode')
        
        if mouseControlModeCombobox then
            for i = 0, 2 do
                if i == options.mouseControlMode.value then
                    mouseControlModeCombobox:setCurrentOptionByData(i, true)
                    break
                end
            end
        end
        
        if lootControlModeCombobox then
            for i = 0, 2 do
                if i == options.lootControlMode.value then
                    lootControlModeCombobox:setCurrentOptionByData(i, true)
                    break
                end
            end
        end
    end, 1000)  -- 1 second delay to make sure everything is loaded
    
    init_binds()

    Keybind.new("UI", "Toggle Fullscreen", "Ctrl+Shift+F", "")
    Keybind.bind("UI", "Toggle Fullscreen", {
        {
            type = KEY_DOWN,
            callback = function() toggleOption('fullscreen') end,
        }
    })
    Keybind.new("UI", "Show/hide FPS / lag indicator", "", "")
    Keybind.bind("UI", "Show/hide FPS / lag indicator", { {
        type = KEY_DOWN,
        callback = function()
            toggleOption('showPing')
            toggleOption('showFps')
        end
    } })

    Keybind.new("UI", "Show/hide Creature Names and Bars", "Ctrl+N", "")
    Keybind.bind("UI", "Show/hide Creature Names and Bars", {
        {
            type = KEY_DOWN,
            callback = toggleDisplays,
        }
    })

    Keybind.new("Sound", "Mute/unmute", "", "")
    Keybind.bind("Sound", "Mute/unmute", {
        {
            type = KEY_DOWN,
            callback = function() toggleOption('enableAudio') end,
        }
    })
end

function controller:onTerminate()
    stopFocusWatch()
    -- Make sure all settings are saved before terminating
    if settingsSaveEvent then
        removeEvent(settingsSaveEvent)
        settingsSaveEvent = nil
    end
    g_settings.save()
    
    -- Disconnect from app exit
    disconnect(g_app, { onExit = onAppExit })
    
    extraWidgets.optionsButton:destroy()
    extraWidgets.audioButton:destroy()
    panels = {}
    extraWidgets = {}
    buttons = {}
    Keybind.delete("UI", "Toggle Fullscreen")
    Keybind.delete("UI", "Show/hide Creature Names and Bars")
    Keybind.delete("UI", "Show/hide FPS / lag indicator")
    Keybind.delete("Sound", "Mute/unmute")

    terminate_binds()
end

function controller:onGameStart()
    if g_settings.getBoolean("autoSwitchPreset") then
        local name = g_game.getCharacterName()
        if Keybind.selectPreset(name) then
            panels.keybindsPanel.presets.list:setCurrentOption(name, true)
            updateKeybinds()
            if modules.game_actionbar and modules.game_actionbar.selectHotkeySet then
                if not modules.game_actionbar.selectHotkeySet(name) then
                    g_logger.warning(string.format("[client_options] Failed to sync action bar hotkey set '%s' on startup.", name))
                end
            end
        end
    end
    if not g_game.getFeature(GameEffectSource) then
        panels.graphicsEffectsPanel.clientEffectOpacity:show()
        panels.graphicsEffectsPanel.clientMissileOpacity:show()
        panels.graphicsEffectsPanel.GameEffectSource:hide()
    else
        -- setEffectAlpha writes the same slot as "Own Spells Effect", so forcing it
        -- to 1 here silently reset that slider to 100% on every login. Re-apply the
        -- saved per-source values instead.
        g_client.setMissileAlpha(1)
        g_client.setOwnSpellEffectAlpha((tonumber(getOption('setOwnSpellEffectAlphaScroll')) or 100) / 100)
        g_client.setOtherPlayerSpellEffectAlpha((tonumber(getOption('setOtherPlayerSpellEffectAlphaScroll')) or 100) / 100)
        g_client.setCreatureSpellEffectAlpha((tonumber(getOption('setCreatureSpellEffectAlphaScroll')) or 100) / 100)
        g_client.setBossAreaCreatureEffectAlpha((tonumber(getOption('setBossAreaCreatureEffectAlphaScroll')) or 100) / 100)
        panels.graphicsEffectsPanel.clientEffectOpacity:hide()
        panels.graphicsEffectsPanel.clientMissileOpacity:hide()
        panels.graphicsEffectsPanel.GameEffectSource:show()
    end
end

function setOption(key, value, force)
    if not modules.game_interface then
        return
    end

    local option = options[key]
    if option == nil then
        g_logger.warning(string.format("[client_options] Attempted to set unknown option: '%s'", key))
        return
    end
    
    if not force and option.value == value then
        return
    end

    if option.action then
        -- Before login some game windows do not exist yet: the setting is
        -- still stored and applied when the game starts.
        local ok, err = pcall(option.action, value, options, controller, panels, extraWidgets)
        if not ok and g_game.isOnline() then
            g_logger.warning(string.format("[client_options] '%s': %s", key, tostring(err)))
        end
    end


    -- change value for keybind updates
    for _, panel in pairs(panels) do
        local widget = panel:recursiveGetChildById(key)
        if widget then
            if widget:getStyle().__class == 'UICheckBox' then
                widget:setChecked(value)
            elseif widget:getStyle().__class == 'UIScrollBar' then
                widget:setValue(value)
            elseif key == 'nexusBotChoice' then
                widget:setCurrentOptionByData(value, true)
            elseif widget:recursiveGetChildById('valueBar') then
                widget:recursiveGetChildById('valueBar'):setValue(value)
            end
            break
        end
    end

    option.value = value
    g_settings.set(key, value)
    if not force then
        scheduleSettingsSave()
    end
end

function setupOptionsMainButton()
    -- After a language change every module reloads and the main panel builds
    -- its buttons again, so a button from before the reload is gone.
    if extraWidgets.optionsButtons and not extraWidgets.optionsButtons:isDestroyed() then
        return
    end
    if not modules.game_mainpanel or not modules.game_mainpanel.addSpecialToggleButton then
        return
    end

    extraWidgets.optionsButtons = modules.game_mainpanel.addSpecialToggleButton('optionsMainButton', tr('Options'),
        '/images/options/button_options', toggle, true)
end

function getOption(key)
    local option = options[key]
    if option == nil then
        g_logger.warning(string.format("[client_options] Attempted to get unknown option: '%s'", key))
        return nil
    end
    return option.value
end

-- Values when the window was opened (or last applied): Cancel goes back to them.
local optionsSnapshot = nil

local function takeSnapshot()
    optionsSnapshot = {}
    for key, obj in pairs(options) do
        optionsSnapshot[key] = obj.value
    end
end

function applyOptions()
    g_settings.save()
    takeSnapshot()
end

function cancelOptions()
    if optionsSnapshot then
        -- Linked mouse settings are restored through mouseControlMode alone.
        for key, value in pairs(optionsSnapshot) do
            if key ~= 'classicControl' and key ~= 'smartLeftClick' and options[key] and options[key].value ~= value then
                pcall(setOption, key, value)
            end
        end
    end
    hide()
end

-- Defaults of the Controls page (Reset button).
local CONTROLS_PAGE_OPTIONS = {
    'mouseControlMode', 'lootControlMode', 'walkRightMouse', 'useDefaultKeyboardDelay', 'keyboardDelay',
    'turnModCtrl', 'turnModShift', 'turnModAlt', 'turnToMoveDirection', 'ctrlDragStacks',
    'autoChaseOverride', 'returnDisablesChat', 'openMaximized', 'displayText', 'hotkeyDelay',
    'walkTeleportDelay', 'walkStairsDelay'
}
function resetControls()
    for _, key in ipairs(CONTROLS_PAGE_OPTIONS) do
        local default = optionDefaults[key]
        if default ~= nil and options[key] then
            pcall(setOption, key, default)
        end
    end
end

------------------------------------------------------------------------------
-- Search: every option text in every page, matched while typing.
------------------------------------------------------------------------------
local function categoryOfPanel(panelName)
    for _, category in ipairs(buttons) do
        if category.open == panelName then
            return category.text, nil
        end
        for _, sub in ipairs(category.subCategories or {}) do
            if sub.open == panelName then
                return category.text, sub.text
            end
        end
    end
end

local function collectEntries()
    local entries = {}
    local seen = {}
    local function walk(widget, panelName)
        for _, child in ipairs(widget:getChildren()) do
            local id = child:getId()
            if id ~= 'toolTipWidget' and child:getClassName() ~= 'UIComboBox' then
                local text = child.getText and child:getText() or ''
                if type(text) == 'string' and text:len() > 2 and child:getClassName() ~= 'UITextEdit' then
                    local clean = text:gsub('\n', ' ')
                    local key = panelName .. '|' .. clean
                    if not seen[key] then
                        seen[key] = true
                        local tooltip = child.tooltip
                        local tip = child:getChildById('toolTipWidget')
                        if tip and tip.tooltip then tooltip = tip.tooltip end
                        entries[#entries + 1] = {
                            text = clean, lower = clean:lower(), tooltip = type(tooltip) == 'string' and tooltip:lower() or '',
                            widget = child, panel = panelName
                        }
                    end
                end
                walk(child, panelName)
            end
        end
    end
    for _, category in ipairs(buttons) do
        local names = { category.open }
        for _, sub in ipairs(category.subCategories or {}) do names[#names + 1] = sub.open end
        for _, name in ipairs(names) do
            local panel = panels[name]
            if panel and not panel:isDestroyed() and categoryOfPanel(name) then
                walk(panel, name)
            end
        end
    end
    return entries
end

local function highlight(widget)
    if not widget or widget:isDestroyed() then return end
    local scroll = widget:getParent()
    while scroll and scroll:getClassName() ~= 'UIScrollArea' do scroll = scroll:getParent() end
    if scroll and scroll.ensureChildVisible then
        local row = widget
        while row:getParent() and row:getParent() ~= scroll do row = row:getParent() end
        pcall(scroll.ensureChildVisible, scroll, row)
    end
    local old = widget:getBackgroundColor()
    widget:setBackgroundColor('#ffd70044')
    scheduleEvent(function()
        if not widget:isDestroyed() then widget:setBackgroundColor(old) end
    end, 1500)
end

local function openEntry(entry)
    local category, sub = categoryOfPanel(entry.panel)
    clearSearch()
    if category then
        openOptionsCategory(category, sub)
        scheduleEvent(function() highlight(entry.widget) end, 50)
    end
end

local lastResults = {}

function searchOptions(text)
    local resultsPanel = controller.ui.searchResults
    if not resultsPanel then return end
    text = (text or ''):lower():gsub('^%s+', ''):gsub('%s+$', '')
    if text:len() < 2 then
        resultsPanel:hide()
        lastResults = {}
        return
    end
    local list = resultsPanel.searchList
    list:destroyChildren()
    lastResults = {}
    for _, entry in ipairs(collectEntries()) do
        if entry.lower:find(text, 1, true) or entry.tooltip:find(text, 1, true) then
            lastResults[#lastResults + 1] = entry
        end
    end
    for _, entry in ipairs(lastResults) do
        local category, sub = categoryOfPanel(entry.panel)
        local row = g_ui.createWidget('OptionsSearchResult', list)
        row:setText(string.format('%s%s  >  %s', category, sub and ('  >  ' .. sub) or '', entry.text))
        row.onClick = function() openEntry(entry) end
    end
    resultsPanel.searchHeader:setText(#lastResults > 0 and
        tr('%d result(s) for "%s" - click one to open it', #lastResults, text) or
        tr('No option matches "%s"', text))
    resultsPanel:show()
    resultsPanel:raise()
end

function clearSearch()
    local edit = controller.ui.optionsSearch
    if edit and edit:getText() ~= '' then
        edit:setText('')
    end
    if controller.ui.searchResults then
        controller.ui.searchResults:hide()
    end
    lastResults = {}
end

function onWindowEnter()
    if lastResults[1] and controller.ui.searchResults and controller.ui.searchResults:isVisible() then
        openEntry(lastResults[1])
        return
    end
    hide()
end

-- Opens on the first page (Controls) when no page is shown yet.
local function openFirstPage()
    local selected = controller.ui.selectedOption
    if selected and not selected:isDestroyed() and selected:isExplicitlyVisible() then
        return
    end
    local firstCategory = controller.ui.optionsTabBar:getChildByIndex(1)
    if not firstCategory then
        return
    end
    controller.ui.openedCategory = firstCategory
    firstCategory.Button:onClick()
    local panelToShow = panels[firstCategory.open]
    if panelToShow then
        panelToShow:show()
        controller.ui.selectedOption = panelToShow
    end
end

-- Hotkeys Manager keeps hotkeys per character: only after login.
local function updateHotkeysButton()
    local button = controller.ui:recursiveGetChildById('hotkeysButton')
    if button then
        local online = g_game.isOnline()
        button:setEnabled(online)
        button:setTooltip(online and '' or tr('Available after login (hotkeys are saved per character).'))
    end
end

function show()
    takeSnapshot()
    pcall(openFirstPage)
    pcall(updateHotkeysButton)
    controller.ui:show()
    controller.ui:raise()
    controller.ui:focus()
    if extraWidgets.optionsButton then
        extraWidgets.optionsButton:setOn(true)
    end
end

function isVisible()
    return controller.ui ~= nil and controller.ui:isVisible()
end

function hide()
    -- Save all settings when closing the options window
    g_settings.save()
    clearSearch()
    controller.ui:hide()
    if extraWidgets.optionsButton then
        extraWidgets.optionsButton:setOn(false)
    end
end

function saveOptions()
    g_settings.save()
end

function toggle()
    if controller.ui:isVisible() then
        hide()
        return
    end
    show()
    updateKeybinds()
end

function addTab(name, panel, icon)
    print("to prevent the error use Ex = g_ui.loadUI('option_healthcircle',modules.client_options:getPanel()) ")
end

function removeTab(v)
    print("to prevent the error use Ex   modules.client_options.addButton('Interface', 'HP/MP Circle', optionPanel)")
end

local function toggleSubCategories(parent, isOpen)
    for subId, _ in ipairs(parent.subCategories) do
        local subWidget = parent:getChildById(subId)
        if subWidget then
            subWidget:setVisible(isOpen)
        end
    end
    parent:setHeight(isOpen and parent.openedSize or parent.closedSize)
    parent.opened = isOpen
    parent.Button.Arrow:setVisible(not isOpen)
end

local function close(parent)
    if parent.subCategories then
        toggleSubCategories(parent, false)
    end
end

local function open(parent)
    local oldOpen = controller.ui.openedCategory
    if oldOpen and oldOpen ~= parent then
        close(oldOpen)
    end
    toggleSubCategories(parent, true)
    controller.ui.openedCategory = parent
end

function selectCharacterPage()
    local selectedOption = controller.ui.selectedOption
    if selectedOption then
        selectedOption:hide()
    end
    if controller.ui.InfoBase then
        controller.ui.InfoBase:setVisible(true)
        controller.ui.InfoBase:show()
    end
end

local function createSubWidget(parent, subId, subButton)
    local subWidget = g_ui.createWidget("OptionsCategory", parent)
    subWidget:setId(subId)
    subWidget.Button.Icon:setIcon(subButton.icon)
    subWidget.Button.Title:setText(subButton.text)
    subWidget:setVisible(false)
    subWidget.open = subButton.open
    subWidget.callbackFunc = subButton.callbackFunc

    function subWidget.Button.onClick()
        local selectedOption = controller.ui.selectedOption
        closeCharacterButtons()
        parent.Button:setChecked(false)
        parent.Button.Arrow:setVisible(true)
        parent.Button.Arrow:setImageSource("")
        subWidget.Button:setChecked(true)
        subWidget.Button.Arrow:setVisible(true)
        subWidget.Button.Arrow:setImageSource("/images/ui/icon-arrow7x7-right")

        if selectedOption then
            selectedOption:hide()
        end

        local panelToShow = panels[subWidget.open]
        if panelToShow then
            panelToShow:show()
            panelToShow:setVisible(true)
            controller.ui.selectedOption = panelToShow
        else
            print("Error: panelToShow is nil or does not exist in panels")
        end
        if subWidget.callbackFunc then
            subWidget.callbackFunc()
        end
    end

    subWidget:addAnchor(AnchorHorizontalCenter, "parent", AnchorHorizontalCenter)
    if subId == 1 then
        subWidget:addAnchor(AnchorTop, "parent", AnchorTop)
        subWidget:setMarginTop(21)
    else
        subWidget:addAnchor(AnchorTop, "prev", AnchorBottom)
        subWidget:setMarginTop(-1)
    end

    return subWidget
end

function configureCharacterCategories()
    controller.ui.optionsTabBar:destroyChildren()

    for id, button in ipairs(buttons) do
        local widget = g_ui.createWidget("OptionsCategory", controller.ui.optionsTabBar)
        widget:setId(id)
        widget.Button.Icon:setIcon(button.icon)
        widget.Button.Title:setText(button.text)
        widget.open = button.open

        if button.subCategories then
            widget.subCategories = button.subCategories
            widget.subCategoriesSize = #button.subCategories
            widget.Button.Arrow:setVisible(true)

            for subId, subButton in ipairs(button.subCategories) do
                createSubWidget(widget, subId, subButton)
            end
        end

        widget:addAnchor(AnchorHorizontalCenter, "parent", AnchorHorizontalCenter)
        if id == 1 then
            widget:addAnchor(AnchorTop, "parent", AnchorTop)
            widget:setMarginTop(10)
        else
            widget:addAnchor(AnchorTop, "prev", AnchorBottom)
            widget:setMarginTop(10)
        end

        function widget.Button.onClick()
            local parent = widget
            local oldOpen = controller.ui.openedCategory

            if oldOpen and oldOpen ~= parent then
                if oldOpen.Button then
                    oldOpen.Button:setChecked(false)
                    oldOpen.Button.Arrow:setImageSource("/images/ui/icon-arrow7x7-down")
                end

                close(oldOpen)
            end

            if parent.subCategoriesSize then
                -- Every category row is 22 px; each sub-row adds 21 px (the
                -- frames share one border line), so all rows line up.
                parent.closedSize = 22
                parent.openedSize = 22 + 21 * parent.subCategoriesSize

                if not parent.opened then
                    open(parent)
                end
            end

            widget.Button:setChecked(true)
            widget.Button.Arrow:setImageSource("/images/ui/icon-arrow7x7-right")
            widget.Button.Arrow:setVisible(true)

            if controller.ui.selectedOption then
                controller.ui.selectedOption:hide()
            end

            local panelToShow = panels[parent.open]
            if panelToShow then
                closeCharacterButtons()
                panelToShow:show()
                panelToShow:setVisible(true)
                controller.ui.selectedOption = panelToShow
            else
                print("Error: panelToShow is nil or does not exist in panels")
            end

            controller.ui.openedCategory = parent
        end
    end
end

function closeCharacterButtons()
    for i = 1, controller.ui.optionsTabBar:getChildCount() do
        local widget = controller.ui.optionsTabBar:getChildByIndex(i)
        if widget and widget.subCategories then
            for subId, _ in ipairs(widget.subCategories) do
                local subWidget = widget:getChildById(subId)
                if subWidget then
                    subWidget.Button:setChecked(false)
                    subWidget.Button.Arrow:setVisible(false)
                end
            end
        end
    end
end

function createCategory(text, icon, openPanel, subCategories)
    local newCategory = {
        text = text,
        icon = icon,
        open = type(openPanel) == "string" and openPanel or getPanelName(openPanel),
        subCategories = subCategories
    }
    table.insert(buttons, newCategory)
    if type(openPanel) ~= "string" then
        panels[getPanelName(openPanel)] = openPanel
    end
    configureCharacterCategories()
end

function removeCategory(categoryText, subcategoryText)
    for i, category in ipairs(buttons) do
        if category.text == categoryText then
            if subcategoryText then
                if category.subCategories then
                    for j, subcategory in ipairs(category.subCategories) do
                        if subcategory.text == subcategoryText then
                            panels[subcategory.open] = nil
                            table.remove(category.subCategories, j)
                            break
                        end
                    end
                end
            else
                panels[category.open] = nil
                if category.subCategories then
                    for _, subcategory in ipairs(category.subCategories) do
                        panels[subcategory.open] = nil
                    end
                end
                table.remove(buttons, i)
            end
            configureCharacterCategories()
            return
        end
    end
end

function removeButton(categoryText, buttonText)
    for _, category in ipairs(buttons) do
        if category.text == categoryText then
            if category.subCategories then
                for i, subcategory in ipairs(category.subCategories) do
                    if subcategory.text == buttonText then
                        panels[subcategory.open] = nil
                        table.remove(category.subCategories, i)
                        configureCharacterCategories()
                        return
                    end
                end
            end
        end
    end
end

function addButton(categoryText, buttonText, openPanel, callback)
    for _, category in ipairs(buttons) do
        if category.text == categoryText then
            if not category.subCategories then
                category.subCategories = {}
            end
            local panelName = type(openPanel) == "string" and openPanel or getPanelName(openPanel)
            table.insert(category.subCategories, {
                text = buttonText,
                open = panelName,
                callbackFunc = callback
            })
            if type(openPanel) ~= "string" then
                panels[panelName] = openPanel
            end
            configureCharacterCategories()
            return
        end
    end
end

function getPanelName(panel)
    for name, p in pairs(panels) do
        if p == panel then
            return name
        end
    end
    return "panel_" .. tostring(panel):match("userdata: 0x(%x+)")
end

function addSubcategoryToCategory(categoryText, newSubcategory)
    addButtonToCategory(categoryText, newSubcategory)
end

function getPanel()
    return controller.ui.optionsTabContent
end

function openOptionsCategory(category, subcategory)
    if not controller.ui:isVisible() then
        show()
    end
    for i = 1, controller.ui.optionsTabBar:getChildCount() do
        local widget = controller.ui.optionsTabBar:getChildByIndex(i)
        if widget and widget.Button.Title:getText() == category then
            widget.Button:onClick()
            if subcategory and widget.subCategories then
                for subId, _ in ipairs(widget.subCategories) do
                    local subWidget = widget:getChildById(subId)
                    if subWidget and subWidget.Button.Title:getText() == subcategory then
                        subWidget.Button:onClick()
                        return true
                    end
                end
            end
            return true
        end
    end
    return false
end
