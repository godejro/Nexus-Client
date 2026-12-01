-- Boss difficulty selection (Tibia 15, Summer Update 2026 boss levers).
--
-- Server -> client 0x2F, client -> server 0xC2. Layout as implemented by the
-- Crystal server (zimbadev/crystalserver, ProtocolGame::sendBossDifficultySelection
-- and parseBossDifficultySelection):
--   0x2F u8 kind/selected, u32 f1, u8 f2, u16 raceId, u16 f4, u16 highestInGroup,
--        u16 personalHighest, u32 badLuck (x1000 %), 5 x string (party banners),
--        u16 update, u8 n + n x string (penalties), u8 n + n x string (bonuses)
--   0x2F 0x01 alone closes the window.
--   0xC2 u32 context (1), u8 action (0 start, 2 preview, 1 close), [u16 difficulty]
-- Every received packet is written to nexus_bossdifficulty.log (hex) so the
-- layout can be checked against a real server.

local OPCODE_SERVER = 0x2F
local OPCODE_CLIENT = 0xC2
local ACTION_START, ACTION_CLOSE, ACTION_PREVIEW = 0, 1, 2
local LOG_FILE = '/nexus_bossdifficulty.log'

local window = nil
local state = nil
local registered = false
local logLines = {}

-- Diagnostics: every 0x2F packet (raw bytes before parsing), what was read
-- from it and every 0xC2 the client sent. Shown in the diagnostics window
-- (button in the boss window or Ctrl+Alt+B) and copyable to the clipboard.
local DIAG_MAX = 80
local DIAG_FILE = '/nexus_bossdifficulty_diag.txt'
local diag = {}
local diagWindow = nil
local lastRaw = nil
local lastError = nil
local packetsIn, packetsOut = 0, 0
local replaying = false
local refreshDiag

local function hexOf(raw)
    local out = {}
    for i = 1, #raw do out[i] = string.format('%02X', raw:byte(i)) end
    return table.concat(out, ' ')
end

local function addDiag(kind, text)
    diag[#diag + 1] = os.date('%H:%M:%S ') .. kind .. ' ' .. text
    while #diag > DIAG_MAX do table.remove(diag, 1) end
    if diagWindow and refreshDiag then addEvent(refreshDiag) end
end

local function writeLog(line)
    logLines[#logLines + 1] = os.date('%Y-%m-%d %H:%M:%S ') .. line
    while #logLines > 200 do table.remove(logLines, 1) end
    pcall(g_resources.writeFileContents, LOG_FILE, table.concat(logLines, '\n') .. '\n')
end

-- Bounds-checked reader. It never asks the C++ message for more bytes than
-- are left, so a layout change on the server cannot throw back into the
-- protocol and close the connection. Every consumed byte is kept as hex.
local function reader(msg)
    local r = { msg = msg, hex = {}, failed = false }
    local function rec(fmt, value) r.hex[#r.hex + 1] = string.format(fmt, value) end
    local function need(n)
        if r.failed or msg:getUnreadSize() < n then
            r.failed = true
            return false
        end
        return true
    end
    function r.u8() if not need(1) then return 0 end local v = msg:getU8() rec('%02X', v) return v end
    function r.u16() if not need(2) then return 0 end local v = msg:getU16() rec('%04X', v) return v end
    function r.u32() if not need(4) then return 0 end local v = msg:getU32() rec('%08X', v) return v end
    function r.str()
        if not need(2) then return '' end
        local len = msg:peekU16()
        if msg:getUnreadSize() < 2 + len then
            r.failed = true
            return ''
        end
        local s = msg:getString()
        rec('"%s"', s)
        return s
    end
    function r.unread() return msg:getUnreadSize() end
    -- Consume whatever is left so the protocol stays in sync; the bytes go
    -- to the log so the real layout can be read from it.
    function r.drain()
        local rest = {}
        while msg:getUnreadSize() > 0 do rest[#rest + 1] = string.format('%02X', msg:getU8()) end
        return table.concat(rest, ' ')
    end
    return r
end

local function send(action, difficulty)
    local protocol = g_game.getProtocolGame()
    local context = state and state.context or 1
    local bytes = { 0xC2, context % 256, math.floor(context / 256) % 256, math.floor(context / 65536) % 256, math.floor(context / 16777216) % 256, action }
    if action == ACTION_START or action == ACTION_PREVIEW then
        bytes[#bytes + 1] = (difficulty or 0) % 256
        bytes[#bytes + 1] = math.floor((difficulty or 0) / 256) % 256
    end
    local names = { [ACTION_START] = 'start', [ACTION_CLOSE] = 'close', [ACTION_PREVIEW] = 'preview' }
    local hex = {}
    for i, b in ipairs(bytes) do hex[i] = string.format('%02X', b) end
    addDiag('OUT', string.format('0xC2 %s%s: %s%s', names[action] or tostring(action),
        difficulty and (' difficulty=' .. difficulty) or '', table.concat(hex, ' '),
        protocol and '' or '  (NOT SENT: no game connection)'))
    if not protocol then return end
    packetsOut = packetsOut + 1
    local out = OutputMessage.create()
    out:addU8(OPCODE_CLIENT)
    out:addU32(state and state.context or 1)
    out:addU8(action)
    if action == ACTION_START or action == ACTION_PREVIEW then
        out:addU16(difficulty or 0)
    end
    protocol:send(out)
end

local function destroyWindow()
    if window then
        window:destroy()
        window = nil
    end
end

local function fillModifiers(panel, list, positive)
    panel:destroyChildren()
    for _, text in ipairs(list) do
        local label = g_ui.createWidget('BossDiffModifier', panel)
        label:setText((positive and '+  ' or '-  ') .. text)
        label:setColor(positive and '#7fdc7f' or '#e07070')
    end
end

-- Rules of the Boss Difficulty System (Summer Update 2026, CipSoft):
-- difficulty 0 is the practice mode (less damage taken, no loot, no Bosstiary
-- progress); a won fight unlocks everything up to the beaten difficulty + 3;
-- only the group leader can change the difficulty and start the fight.
local PRACTICE_PENALTIES = {}
local PRACTICE_INFO = {
    'Practice mode: you take reduced damage.',
    'No loot and no Bosstiary progress.',
    'You can still die in this mode.'
}

local function modeText(difficulty)
    if difficulty == 0 then
        return tr('Practice mode')
    end
    return tr('Difficulty %d', difficulty)
end

local function refreshInfo()
    if not window or not state then return end
    local penalties, bonuses = state.penalties, state.bonuses
    if state.selected == 0 then
        penalties = PRACTICE_PENALTIES
        bonuses = {}
        for _, line in ipairs(PRACTICE_INFO) do bonuses[#bonuses + 1] = tr(line) end
    elseif #penalties == 0 and #bonuses == 0 then
        bonuses = { tr('The server sent no description for difficulty %d.', state.selected) }
    end
    fillModifiers(window.infoBox.penalties, penalties, false)
    fillModifiers(window.infoBox.bonuses, bonuses, true)
    if state.selected == 0 then
        local bonusPanel = window.infoBox.bonuses
        for _, child in ipairs(bonusPanel:getChildren()) do child:setColor('#9fb7d8') end
    end
    local unlockTo = state.personalHighest + 3
    window.bossBox.modeLabel:setText(modeText(state.selected))
    window.bossBox.personalValue:setTooltip(tr('A won fight unlocks every difficulty up to the beaten one + 3 (next: %d).', unlockTo))
    window.bossBox.groupValue:setTooltip(tr('The group can pick up to the lowest unlocked difficulty among its members.'))
    window.partyBox.startButton:setTooltip(tr('Only the group leader can change the difficulty and start the fight.'))
end

local function refreshSpinner()
    if not window or not state then return end
    local spinner = window.bossBox.spinner
    local maxValue = math.max(state.minDifficulty, state.highestInGroup)
    state.selected = math.max(state.minDifficulty, math.min(state.selected, maxValue))
    spinner.value:setText(tostring(state.selected))
    spinner.first:setEnabled(state.selected > state.minDifficulty)
    spinner.prev:setEnabled(state.selected > state.minDifficulty)
    spinner.next:setEnabled(state.selected < maxValue)
    spinner.last:setEnabled(state.selected < maxValue)
    refreshInfo()
end

local function showWindow()
    if not window then
        window = g_ui.displayUI('bossdifficulty')
        local spinner = window.bossBox.spinner
        spinner.first:setText('|<')
        spinner.prev:setText('<')
        spinner.next:setText('>')
        spinner.last:setText('>|')
    end
    local raceData = state.raceId > 0 and g_things.getRaceData(state.raceId) or nil
    window.bossBox.bossName:setText(raceData and raceData.name ~= '' and raceData.name or tr('Boss'))
    local creature = window.bossBox.bossCreature
    if raceData and raceData.outfit then
        creature:setOutfit(raceData.outfit)
        creature:setVisible(true)
    else
        creature:setVisible(false)
    end
    window.bossBox.groupValue:setText(tostring(state.highestInGroup))
    window.bossBox.personalValue:setText(tostring(state.personalHighest))
    window.bossBox.badLuckValue:setText(string.format('%.2f%%', state.badLuck / 1000))
    for i = 1, 5 do
        local member = window.partyBox['member' .. i]
        local name = state.banners[i] or ''
        member:setText(#name > 18 and name:sub(1, 16) .. '...' or name)
        member:setVisible(name ~= '')
    end
    refreshSpinner()
    window:show()
    window:raise()
    window:focus()
end

local function logPacket(text)
    addDiag('READ', text)
    if replaying then return end
    writeLog(text)
    -- Also into nexus_client.log next to the exe, so the layout can be read
    -- without access to the user write folder.
    g_logger.info('[BossDifficulty] ' .. text)
end

local function onBossDifficulty(protocol, msg)
    local r = reader(msg)
    local ok, err = pcall(function()
        local kind = r.u8()
        if kind == 1 then
            -- 0x2F 0x01 is the whole close packet. The server often sends the
            -- next opcode in the same message (a new 0x2F when the lever is
            -- pulled again, or a text message): it must stay unread so the
            -- protocol reads it as its own packet.
            logPacket('0x2F close 01' .. (r.unread() > 0 and string.format(' (next opcode 0x%02X follows)', msg:peekU8()) or ''))
            if not replaying then
                state = nil
                addEvent(destroyWindow)
            end
            return
        end
        local s = { kind = kind }
        s.f1 = r.u32()
        -- The first u32 identifies this boss lever; the client sends it back
        -- with every action (start / preview / close), otherwise the server
        -- ignores start and preview.
        s.context = s.f1 > 0 and s.f1 or 1
        s.f2 = r.u8()
        s.raceId = r.u16()
        s.f4 = r.u16()
        s.highestInGroup = r.u16()
        s.personalHighest = r.u16()
        s.badLuck = r.u32()
        s.banners = {}
        for i = 1, 5 do s.banners[i] = r.str() end
        local headerOk = not r.failed
        s.update = r.u16()
        s.penalties = {}
        for _ = 1, r.u8() do
            local text = r.str()
            if r.failed then break end
            s.penalties[#s.penalties + 1] = text
        end
        s.bonuses = {}
        for _ = 1, r.u8() do
            local text = r.str()
            if r.failed then break end
            s.bonuses[#s.bonuses + 1] = text
        end
        local tailOk = not r.failed
        -- Anything after the descriptions is the next opcode of the same
        -- message: leave it for the protocol (unless this packet could not be
        -- read to its end: then its rest cannot be trusted).
        local rest = (not tailOk and r.unread() > 0) and r.drain() or ''
        logPacket(string.format('0x2F kind=%d race=%d f1=%d f2=%d f4=%d group=%d personal=%d header=%s tail=%s | %s || rest: %s',
            kind, s.raceId, s.f1, s.f2, s.f4, s.highestInGroup, s.personalHighest,
            tostring(headerOk), tostring(tailOk), table.concat(r.hex, ' '), rest))
        if not headerOk then
            return
        end
        local previous = (state and window) and state or nil
        if not tailOk then
            -- Descriptions did not match the known layout: keep the last
            -- good ones instead of guessing.
            s.penalties = previous and previous.penalties or {}
            s.bonuses = previous and previous.bonuses or {}
        end
        if previous then
            -- The first packet (lever) carries the boss. Later updates (arrows,
            -- party changes) use another layout, so they must not replace the
            -- boss or the player's records with misread values.
            if previous.raceId > 0 and s.raceId ~= previous.raceId then
                logPacket(string.format('0x2F update kept race=%d (packet said %d)', previous.raceId, s.raceId))
                s.raceId = previous.raceId
            end
            if s.personalHighest > 25 or s.highestInGroup > 25 then
                s.personalHighest = previous.personalHighest
                s.highestInGroup = previous.highestInGroup
                s.badLuck = previous.badLuck
            end
        end
        s.minDifficulty = 0
        -- Keep the player's own choice while the server only updates the window.
        if state and window then
            s.selected = state.selected
        else
            s.selected = s.f4 > 0 and s.f4 or (kind > 0 and kind or s.highestInGroup)
        end
        state = s
        addEvent(showWindow)
    end)
    if not ok then
        -- Never rethrow into the protocol: that closed the connection.
        pcall(r.drain)
        lastError = tostring(err)
        logPacket('0x2F LUA ERROR ' .. tostring(err) .. ' | ' .. table.concat(r.hex, ' '))
    end
end

function step(direction)
    if not state then return end
    local maxValue = math.max(state.minDifficulty, state.highestInGroup)
    if direction == 'first' then
        state.selected = state.minDifficulty
    elseif direction == 'last' then
        state.selected = maxValue
    else
        state.selected = state.selected + direction
    end
    refreshSpinner()
    send(ACTION_PREVIEW, state.selected)
end

function startFight()
    if not state then return end
    send(ACTION_START, state.selected)
end

function close()
    if state then
        send(ACTION_CLOSE)
    end
    state = nil
    destroyWindow()
end

-- The 0x2F handler is registered for the whole life of the module, not at
-- game start: on proxied logins (Igla) the protocol version can still be
-- unknown when onGameStart fires, the registration was then skipped and the
-- first boss packet arrived with no handler, which closed the connection.
-- The version is checked per packet instead.
local function bossWindowSupported()
    local protocol = g_game.getProtocolVersion and g_game.getProtocolVersion() or 0
    local client = g_game.getClientVersion and g_game.getClientVersion() or 0
    return math.max(protocol, client) >= 1530
end

local function captureRaw(msg)
    local ok, raw = pcall(function()
        local pos = msg:getReadSize()
        return tostring(msg:getBuffer()):sub(pos + 1, pos + msg:getUnreadSize())
    end)
    return ok and raw or nil
end

local function onBossPacket(protocol, msg)
    packetsIn = packetsIn + 1
    local raw = captureRaw(msg)
    if raw then
        lastRaw = raw
        addDiag('IN', string.format('0x2F %d bytes: %s', #raw, hexOf(raw)))
    else
        addDiag('IN', '0x2F (raw bytes not readable)')
    end
    if not bossWindowSupported() then
        -- Before 15.30 this opcode is not the boss window: read past it so
        -- the connection stays up, and log it.
        local rest = {}
        while msg:getUnreadSize() > 0 do rest[#rest + 1] = string.format('%02X', msg:getU8()) end
        g_logger.info('[BossDifficulty] 0x2F on protocol below 15.30 skipped: ' .. table.concat(rest, ' '))
        return
    end
    onBossDifficulty(protocol, msg)
end

local function register()
    if registered then return end
    ProtocolGame.unregisterOpcode(OPCODE_SERVER)
    ProtocolGame.registerOpcode(OPCODE_SERVER, onBossPacket)
    registered = true
end

local function unregister()
    if registered then
        ProtocolGame.unregisterOpcode(OPCODE_SERVER)
        registered = false
    end
    state = nil
    destroyWindow()
end

-- Diagnostics window ------------------------------------------------------

local function versionLine()
    local function call(f) local ok, v = pcall(f) return ok and tostring(v) or '?' end
    return string.format('client=%s protocol=%s online=%s supported=%s registered=%s window=%s',
        call(function() return g_game.getClientVersion() end),
        call(function() return g_game.getProtocolVersion() end),
        call(function() return g_game.isOnline() end),
        tostring(bossWindowSupported()), tostring(registered), tostring(window ~= nil))
end

local function stateLine()
    if not state then return 'state: none' end
    return string.format('state: kind=%d race=%d selected=%d min=%d group=%d personal=%d badLuck=%.2f%% penalties=%d bonuses=%d banners=%d',
        state.kind or -1, state.raceId or 0, state.selected or 0, state.minDifficulty or 0,
        state.highestInGroup or 0, state.personalHighest or 0, (state.badLuck or 0) / 1000,
        #(state.penalties or {}), #(state.bonuses or {}), #(state.banners or {}))
end

local function diagText()
    local lines = {
        'Nexus Client - Boss Difficulty diagnostics ' .. os.date('%Y-%m-%d %H:%M:%S'),
        versionLine(),
        stateLine(),
        string.format('packets: in=%d out=%d  last raw=%s  last error=%s',
            packetsIn, packetsOut, lastRaw and (#lastRaw .. ' bytes') or 'none', lastError or 'none'),
        string.rep('-', 60)
    }
    for _, line in ipairs(diag) do lines[#lines + 1] = line end
    if #diag == 0 then
        lines[#lines + 1] = 'No boss packets yet. Pull a boss lever (Make Believe) to receive one.'
    end
    return table.concat(lines, '\n')
end

refreshDiag = function()
    if not diagWindow then return end
    diagWindow.text:setText(diagText())
    diagWindow.replayButton:setEnabled(lastRaw ~= nil)
end

function diagnostics()
    if diagWindow then
        diagWindow:raise()
        diagWindow:focus()
        refreshDiag()
        return
    end
    diagWindow = g_ui.displayUI('bossdiag')
    refreshDiag()
    diagWindow:show()
    diagWindow:raise()
    diagWindow:focus()
end

function closeDiagnostics()
    if diagWindow then
        diagWindow:destroy()
        diagWindow = nil
    end
end

function copyDiagnostics()
    local text = diagText()
    g_window.setClipboardText(text)
    pcall(g_resources.writeFileContents, DIAG_FILE, text .. '\n')
    addDiag('INFO', 'copied to clipboard and saved to ' .. DIAG_FILE)
end

function clearDiagnostics()
    diag = {}
    lastError = nil
    refreshDiag()
end

-- Parse the last received packet again, without the server. Shows how the
-- current code reads it (after a fix, without pulling the lever again).
function replayLast()
    if not lastRaw then return end
    addDiag('INFO', 'replay of the last 0x2F packet (' .. #lastRaw .. ' bytes)')
    local ok, err = pcall(function()
        local msg = InputMessage.create()
        msg:setBuffer(lastRaw)
        replaying = true
        onBossDifficulty(nil, msg)
    end)
    replaying = false
    if not ok then addDiag('INFO', 'replay failed: ' .. tostring(err)) end
end

local function onGameEnd()
    state = nil
    destroyWindow()
end

function init()
    register()
    connect(g_game, { onGameStart = register, onGameEnd = onGameEnd })
    g_keyboard.bindKeyDown('Ctrl+Alt+B', diagnostics)
end

function terminate()
    g_keyboard.unbindKeyDown('Ctrl+Alt+B', diagnostics)
    disconnect(g_game, { onGameStart = register, onGameEnd = onGameEnd })
    unregister()
    closeDiagnostics()
end
