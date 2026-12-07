-- Corner log for packet format problems on freshly added servers.
-- The protocol reports three kinds of events through g_game:
--   onPacketFormatAdapted(parser, detail)        format recognised, handled
--   onPacketFormatSkipped(parser, opcode, error)  window data dropped, game runs
--   onPacketFormatError(parser, opcode, error)    connection closed (ERROR 134)
-- Each event becomes one short line in the top-right corner for 15 s
-- (errors 30 s). Repeats of the same problem only refresh the line.
-- Nothing runs while no event arrives.

local panel
local lines = {}
local MAX_LINES = 5
local SHOW_MS = 15000
local ERROR_MS = 30000

local AREAS = {
    { 'parseStore', 'Store' }, { 'parseCompleteStorePurchase', 'Store' }, { 'parseMarket', 'Market' },
    { 'parsePrey', 'Prey' }, { 'parseBestiary', 'Bestiary' }, { 'parseBosstiary', 'Bosstiary' },
    { 'parseCyclopedia', 'Cyclopedia' }, { 'parseImbuement', 'Imbuement' }, { 'parseQuest', 'Quest log' },
    { 'parseOpenForge', 'Forge' }, { 'parseForge', 'Forge' }, { 'parseOpenWheelWindow', 'Wheel of Destiny' },
    { 'parseTaskBoard', 'Task board' }, { 'parseOpenRewardWall', 'Daily Reward' }, { 'parseDailyReward', 'Daily Reward' },
    { 'parseRewardHistory', 'Daily Reward' }, { 'parseAutomapFlag', 'Map markers' }, { 'parseHighscores', 'Highscores' },
    { 'parseClientEvent', 'Server event' }, { 'parseOpenOutfitWindow', 'Outfit window' },
    { 'parseMap', 'Map' }, { 'parseTile', 'Map' }, { 'parseUpdateTile', 'Map' }, { 'parseCreature', 'Creatures' },
    { 'parsePlayer', 'Player data' }, { 'parseOpenContainer', 'Containers' }, { 'parseContainer', 'Containers' },
}

local function areaOf(parser)
    parser = tostring(parser or '')
    for _, pair in ipairs(AREAS) do
        if parser:sub(1, #pair[1]) == pair[1] then return pair[2] end
    end
    return parser ~= '' and parser or 'Unknown packet'
end

local function ensurePanel()
    if panel and not panel:isDestroyed() then return panel end
    panel = g_ui.createWidget('UIWidget', g_ui.getRootWidget())
    panel:setId('compatLogPanel')
    panel:setPhantom(true)
    panel:setFocusable(false)
    panel:addAnchor(AnchorTop, 'parent', AnchorTop)
    panel:addAnchor(AnchorRight, 'parent', AnchorRight)
    panel:setMarginTop(6)
    panel:setMarginRight(6)
    panel:setWidth(360)
    panel:setLayout(UIVerticalLayout.create(panel))
    panel:getLayout():setFitChildren(true)
    panel:getLayout():setSpacing(2)
    return panel
end

local function removeLine(entry)
    if entry.event then removeEvent(entry.event) entry.event = nil end
    if entry.widget and not entry.widget:isDestroyed() then entry.widget:destroy() end
    for i, e in ipairs(lines) do
        if e == entry then table.remove(lines, i) break end
    end
    if #lines == 0 and panel and not panel:isDestroyed() then panel:hide() end
end

local function push(key, color, text, ms)
    local p = ensurePanel()
    p:show()
    p:raise()
    local entry
    for _, e in ipairs(lines) do
        if e.key == key then entry = e break end
    end
    if entry then
        entry.count = entry.count + 1
    else
        if #lines >= MAX_LINES then removeLine(lines[1]) end
        entry = { key = key, count = 1 }
        local w = g_ui.createWidget('UILabel', p)
        w:setTextWrap(true)
        w:setTextVerticalAutoResize(true)
        w:setTextAlign(AlignLeft)
        w:setBackgroundColor('#000000cc')
        w:setBorderWidth(1)
        w:setBorderColor(color)
        w:setPaddingLeft(5) w:setPaddingRight(5) w:setPaddingTop(3) w:setPaddingBottom(3)
        w:setPhantom(false)
        w.onClick = function() removeLine(entry) end
        entry.widget = w
        table.insert(lines, entry)
    end
    local suffix = entry.count > 1 and (' (x' .. entry.count .. ')') or ''
    entry.widget:setColor(color)
    entry.widget:setText(os.date('%H:%M') .. '  ' .. text .. suffix)
    if entry.event then removeEvent(entry.event) end
    entry.event = scheduleEvent(function() entry.event = nil removeLine(entry) end, ms)
end

local function opcodeText(opcode)
    return opcode and string.format(' 0x%02X', tonumber(opcode) or 0) or ''
end

local function onAdapted(parser, detail)
    push('a:' .. tostring(parser), '#7fd47f',
        tr('%s: server uses its own format (%s). Recognised and handled - fixed.', areaOf(parser), tostring(detail or '')), SHOW_MS)
end

local function onSkipped(parser, opcode)
    push('s:' .. tostring(parser), '#e8c15a',
        tr('%s%s: unknown server format. Window data skipped, game keeps running. Details in packet.log.', areaOf(parser), opcodeText(opcode)), SHOW_MS)
end

local function onError(parser, opcode, err, unhandled)
    local what = unhandled and tr('packet unknown to this client') or tr('unknown server format')
    push('e:' .. tostring(parser) .. ':' .. tostring(opcode), '#ff6b6b',
        tr('%s%s: %s - connection closed (ERROR 134). Not fixed automatically, details in packet.log.', areaOf(parser), opcodeText(opcode), what), ERROR_MS)
end

function init()
    connect(g_game, { onPacketFormatAdapted = onAdapted, onPacketFormatSkipped = onSkipped, onPacketFormatError = onError })
end

function terminate()
    disconnect(g_game, { onPacketFormatAdapted = onAdapted, onPacketFormatSkipped = onSkipped, onPacketFormatError = onError })
    for i = #lines, 1, -1 do removeLine(lines[i]) end
    if panel and not panel:isDestroyed() then panel:destroy() end
    panel = nil
end
