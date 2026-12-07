-- Tray (AFK) mode and Windows notifications.
--
-- Minimize to tray: the client disappears from the screen and the taskbar,
-- an icon stays next to the clock. In the tray nothing is drawn (no map, no
-- effects, no texts), the process runs one step below normal priority and
-- memory used only for drawing is given back. The game loop (network, Lua,
-- bot) runs exactly as before. Click the icon or a notification to come back.
--
-- Needs an exe with g_window.hideToTray (Nexus Client with tray support);
-- with an older exe the options are shown but do nothing.

local DEFAULTS = {
    minimize = true, lowPriority = true, trayIcon = false,
    notify = true, background = true, silent = false,
    n_pm = true, n_player = true, n_gm = true, n_lowhp = true, n_death = true,
    n_disconnect = true, n_reconnect = true, n_stuck = true,
    lowhp = 30, stuckMin = 2, hotkey = 'Ctrl+Shift+H',
}
local COOLDOWN_MS = 15000
local KEY = 'nexusTray.'

local settings = {}
local optionPanel
local boundHotkey
local tooltipEvent, scanEvent
local lastNotify = {}
local seenPlayers = {}
local unexpectedEnd = false
local lowHpActive = false
local savedSound
local diedAt = -60000

local function supported()
    return g_window.hideToTray ~= nil
end

local function load()
    for key, default in pairs(DEFAULTS) do
        local name = KEY .. key
        if not g_settings.exists(name) then
            settings[key] = default
        elseif type(default) == 'boolean' then
            settings[key] = g_settings.getBoolean(name)
        elseif type(default) == 'number' then
            settings[key] = tonumber(g_settings.getNumber(name)) or default
        else
            settings[key] = g_settings.getString(name)
        end
    end
end

local function save(key, value)
    settings[key] = value
    g_settings.set(KEY .. key, value)
end

-- ---------------------------------------------------------------- notify
local lastPm = nil -- { name, time } of the PM shown in the newest notification
local function characterTitle()
    local player = g_game.isOnline() and g_game.getLocalPlayer()
    if not player then return g_app.getName() end
    local world = g_game.getWorldName and g_game.getWorldName() or ''
    return player:getName() .. (world ~= '' and (' · ' .. world) or '')
end

-- kind: 'pm', 'player', 'gm', 'lowhp', 'death', 'disconnect', 'reconnect', 'stuck'.
function notify(kind, text, force)
    -- Phone / Discord (client_alerts) has its own switches and cooldown.
    local alerts = modules.client_alerts
    if alerts and alerts.remote then pcall(alerts.remote, kind, characterTitle(), text) end
    if not supported() or not settings.notify then return false end
    if kind and settings['n_' .. kind] == false then return false end
    if settings.background and not force and g_window.hasFocus() and not g_window.isInTray() then return false end
    local now = g_clock.millis()
    local key = (kind or '') .. ':' .. tostring(text)
    if now - (lastNotify[key] or -COOLDOWN_MS) < COOLDOWN_MS then return false end
    lastNotify[key] = now
    g_window.showTrayNotification(characterTitle(), tostring(text or ''), settings.silent == true)
    if kind ~= 'pm' then lastPm = nil end
    return true
end

function stuckSeconds()
    return (tonumber(settings.stuckMin) or 2) * 60
end

-- ---------------------------------------------------------------- tooltip
local function botStatus()
    local bot = rawget(_G, 'NexusBot')
    if type(bot) ~= 'table' then return nil end
    local text = bot.enabled and 'Bot: ON' or 'Bot: OFF'
    local cave = bot.Automation and bot.Automation.CaveBot
    if bot.enabled and cave and cave.isOn and cave.isOn() and cave.status then
        text = text .. ' · ' .. tostring(cave.status)
    end
    return text
end

local function updateTooltip()
    if not supported() then return end
    local lines = {}
    local player = g_game.isOnline() and g_game.getLocalPlayer()
    if player then
        lines[1] = characterTitle()
        local maxHp, maxMp = player:getMaxHealth(), player:getMaxMana()
        local hp = maxHp > 0 and math.floor(player:getHealth() * 100 / maxHp) or 0
        local mp = maxMp > 0 and math.floor(player:getMana() * 100 / maxMp) or 0
        lines[2] = string.format('HP %d%% · MP %d%%', hp, mp)
        lines[3] = botStatus()
    else
        lines[1] = 'Nexus Client · offline'
    end
    local text = table.concat(lines, '\n')
    if #text > 120 then text = text:sub(1, 120) end
    g_window.setTrayTooltip(text)
end

-- ---------------------------------------------------------------- watching
local GM_PATTERNS = { '^gm ', '^cm ', '^god ', '^gamemaster', '^admin', '^%[gm%]', '^%[cm%]' }

local function isOwn(creature)
    local shield = creature:getShield()
    if shield and shield >= 3 and shield <= 10 then return true end -- party
    local emblem = creature:getEmblem()
    if emblem == 1 or emblem == 4 then return true end -- own guild / member
    local ok, vips = pcall(g_game.getVips)
    if ok and type(vips) == 'table' then
        local name = creature:getName():lower()
        for _, vip in pairs(vips) do
            if type(vip) == 'table' and tostring(vip[1] or vip.name or ''):lower() == name then return true end
        end
    end
    return false
end

local function scan()
    if not g_game.isOnline() then return end
    local player = g_game.getLocalPlayer()
    if not player then return end
    -- Low health.
    local maxHp = player:getMaxHealth()
    if maxHp > 0 then
        local percent = player:getHealth() * 100 / maxHp
        if percent <= (tonumber(settings.lowhp) or 30) and player:getHealth() > 0 then
            if not lowHpActive then
                lowHpActive = true
                notify('lowhp', string.format('Niskie HP: %d%%', math.floor(percent)))
            end
        elseif percent > (tonumber(settings.lowhp) or 30) + 10 then
            lowHpActive = false
        end
    end
    -- Players and gamemasters on screen.
    local pos = player:getPosition()
    if not pos then return end
    local now = {}
    for _, creature in ipairs(g_map.getSpectators(pos, false) or {}) do
        if creature:isPlayer() and creature ~= player and not creature:isLocalPlayer() then
            local name = creature:getName()
            now[name] = true
            if not seenPlayers[name] then
                local lower = name:lower()
                local gm = false
                for _, pattern in ipairs(GM_PATTERNS) do
                    if lower:find(pattern) then gm = true break end
                end
                if gm then
                    notify('gm', 'GM na ekranie: ' .. name)
                elseif not isOwn(creature) then
                    notify('player', 'Gracz na ekranie: ' .. name)
                end
            end
        end
    end
    seenPlayers = now
end

-- Clicking a private-message notification opens the chat with its sender
-- (lastPm is declared next to notify()).

local function openPrivateChat(name)
    local console = modules.game_console
    if not g_game.isOnline() or not console or not console.addPrivateChannel then return end
    console.addPrivateChannel(name)
    if console.isChatEnabled and not console.isChatEnabled() and console.toggleChat then console.toggleChat() end
    if console.consoleTextEdit then console.consoleTextEdit:focus() end
end

local function onTalk(name, level, mode, text)
    if mode == MessageModes.PrivateFrom then
        local message = tostring(text or '')
        if #message > 120 then message = message:sub(1, 117) .. '...' end
        if notify('pm', name .. ': ' .. message) then
            lastPm = { name = name, time = g_clock.millis() }
        end
    end
end

local function onDeath()
    diedAt = g_clock.millis()
    notify('death', 'Postać zginęła.')
end

local function onGameStart()
    seenPlayers, lowHpActive = {}, false
    if unexpectedEnd then
        unexpectedEnd = false
        notify('reconnect', 'Połączono ponownie.')
    end
end

local function onGameEnd()
    seenPlayers = {}
    -- Ended while nobody was looking (tray or background): most likely a kick
    -- or a lost connection, not a logout clicked by you.
    if g_clock.millis() - diedAt < 15000 then return end -- logout after death
    if g_window.isInTray() or not g_window.hasFocus() then
        unexpectedEnd = true
        notify('disconnect', 'Rozłączono z serwerem.')
    end
end

-- ---------------------------------------------------------------- tray state
local function quietSounds(quiet)
    if not g_sounds or not SoundChannels then return end
    local music = g_sounds.getChannel(SoundChannels.Music)
    local ambient = g_sounds.getChannel(SoundChannels.Ambient)
    if quiet then
        savedSound = {
            music = modules.client_options and modules.client_options.getOption('enableMusicSound'),
        }
        if music then music:setEnabled(false) end
        if ambient then ambient:setEnabled(false) end
    elseif savedSound then
        if music then music:setEnabled(savedSound.music == true) end
        if ambient then ambient:setEnabled(true) end
        savedSound = nil
    end
end

local function onTrayEvent(name)
    if name == 'notification-click' then
        -- Only the newest notification is clickable in Windows; a PM older
        -- than 10 minutes is not reopened.
        if lastPm and g_clock.millis() - lastPm.time < 600000 then
            local who = lastPm.name
            scheduleEvent(function() openPrivateChat(who) end, 50)
        end
        return
    end
    if name == 'hidden' then
        quietSounds(true)
        -- An open browser would keep using memory while nobody looks at it.
        if modules.game_wiki and modules.game_wiki.close then pcall(modules.game_wiki.close) end
        updateTooltip()
    elseif name == 'restored' then
        quietSounds(false)
    elseif name == 'notifications:on' or name == 'notifications:off' then
        save('notify', name == 'notifications:on')
        if optionPanel then
            local box = optionPanel:recursiveGetChildById('notify')
            if box then box:setChecked(settings.notify) end
        end
    end
end

function hide()
    if supported() then g_window.hideToTray() end
end

local function bindHotkey()
    if boundHotkey then
        pcall(g_keyboard.unbindKeyDown, boundHotkey, hide)
        boundHotkey = nil
    end
    local combo = tostring(settings.hotkey or '')
    -- Only real combinations (Ctrl+.., Shift+.., Alt+..) or F-keys: a single
    -- letter typed half-way would otherwise hide the client while you type.
    if combo == '' or not (combo:find('%+%S') or combo:match('^[Ff]%d%d?$')) then return end
    local ok = pcall(g_keyboard.bindKeyDown, combo, hide)
    if ok then boundHotkey = combo end
end

local function apply()
    if not supported() then return end
    g_window.setMinimizeToTray(settings.minimize == true)
    g_window.setTrayLowPriority(settings.lowPriority == true)
    g_window.setTrayIcon(settings.trayIcon == true)
    g_window.setTrayNotificationsChecked(settings.notify == true)
end

-- ---------------------------------------------------------------- options UI
local function refreshPanel()
    if not optionPanel then return end
    for key, default in pairs(DEFAULTS) do
        local widget = optionPanel:recursiveGetChildById(key)
        if widget then
            if type(default) == 'boolean' then widget:setChecked(settings[key] == true)
            elseif type(default) == 'number' then widget:setValue(settings[key])
            else widget:setText(settings[key]) end
        end
    end
    local hp = optionPanel:recursiveGetChildById('lowhpLabel')
    if hp then hp:setText(tr('Low health below') .. ': ' .. settings.lowhp .. '%') end
    local stuck = optionPanel:recursiveGetChildById('stuckMinLabel')
    if stuck then stuck:setText(tr('Standing still for') .. ': ' .. settings.stuckMin .. ' min') end
    local status = optionPanel:recursiveGetChildById('status')
    if status then
        status:setText(supported() and '' or tr('This exe has no tray support yet: update Nexus Client to use these options.'))
    end
end

function setFlag(key, value)
    if DEFAULTS[key] == nil or settings[key] == value then return end
    save(key, value == true)
    apply()
end

function setNumber(key, value)
    if DEFAULTS[key] == nil then return end
    save(key, tonumber(value) or DEFAULTS[key])
    refreshPanel()
end

function setHotkey(text)
    text = tostring(text or ''):gsub('^%s+', ''):gsub('%s+$', '')
    if text == settings.hotkey then return end
    save('hotkey', text)
    bindHotkey()
end

function init()
    load()
    connect(g_window, { onTrayEvent = onTrayEvent })
    connect(g_game, { onTalk = onTalk, onDeath = onDeath, onGameStart = onGameStart, onGameEnd = onGameEnd })
    apply()
    bindHotkey()
    if supported() then
        tooltipEvent = cycleEvent(updateTooltip, 3000)
        scanEvent = cycleEvent(scan, 1000)
    end
    if modules.client_options and modules.client_options.addButton then
        optionPanel = g_ui.loadUI('tray_options', modules.client_options:getPanel())
        if optionPanel then
            refreshPanel()
            modules.client_options.addButton('Misc.', 'Tray', optionPanel)
        end
    end
end

function terminate()
    disconnect(g_window, { onTrayEvent = onTrayEvent })
    disconnect(g_game, { onTalk = onTalk, onDeath = onDeath, onGameStart = onGameStart, onGameEnd = onGameEnd })
    if boundHotkey then pcall(g_keyboard.unbindKeyDown, boundHotkey, hide) boundHotkey = nil end
    if tooltipEvent then removeEvent(tooltipEvent) tooltipEvent = nil end
    if scanEvent then removeEvent(scanEvent) scanEvent = nil end
    if supported() then
        g_window.setMinimizeToTray(false)
        if g_window.isInTray() then g_window.restoreFromTray() end
    end
    if optionPanel then optionPanel:destroy() optionPanel = nil end
end
