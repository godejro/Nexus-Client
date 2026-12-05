-- Diagnostics for freshly added servers. For two minutes after login it
-- logs, once per item id, items near the player whose graphics have several
-- animation phases ([ItemAnim]); and every time Market or NPC trade opens,
-- the balance the client has ([BalanceView]). Cost: one scan of ~15x11
-- tiles every 3 s for 2 minutes, then nothing.

local scanEvent
local seen = {}
local scans = 0

local function scan()
    scanEvent = nil
    local player = g_game.getLocalPlayer()
    if not g_game.isOnline() or not player then return end
    local p = player:getPosition()
    if p then
        for dx = -8, 8 do
            for dy = -6, 6 do
                local tile = g_map.getTile({ x = p.x + dx, y = p.y + dy, z = p.z })
                if tile then
                    for _, item in ipairs(tile:getItems() or {}) do
                        local id = item:getId()
                        if not seen[id] then
                            local tt = g_things.getThingType(id, ThingCategoryItem)
                            local phases = tt and tt:getAnimationPhases() or 0
                            if phases > 1 then
                                seen[id] = true
                                g_logger.info(string.format('[ItemAnim] id=%d phases=%d animateAlways=%s pos=%d,%d,%d stack=%d profile=%s',
                                    id, phases, tostring(tt:isAnimateAlways()), p.x + dx, p.y + dy, p.z,
                                    tile:getThingStackPos(item), tostring(g_game.getActiveProfileId and g_game.getActiveProfileId() or '?')))
                            end
                        end
                    end
                end
            end
        end
    end
    scans = scans + 1
    if scans < 40 then scanEvent = scheduleEvent(scan, 3000) end
end

local function balanceView(where)
    local player = g_game.getLocalPlayer()
    if not player then return end
    g_logger.info(string.format('[BalanceView] %s bank=%s gold=%s coins=%s transferable=%s', where,
        tostring(player:getResourceBalance(0)), tostring(player:getResourceBalance(1)),
        tostring(player:getResourceBalance(90)), tostring(player:getResourceBalance(91))))
end

local function onGameStart()
    seen, scans = {}, 0
    if scanEvent then removeEvent(scanEvent) end
    scanEvent = scheduleEvent(scan, 3000)
end

local function onGameEnd()
    if scanEvent then removeEvent(scanEvent) scanEvent = nil end
end

local WATCHED = { [0] = 'bank', [1] = 'gold', [90] = 'coins', [91] = 'transferable' }
local function onResourcesBalanceChange(value, oldValue, resourceType)
    if WATCHED[resourceType] then
        g_logger.info(string.format('[BalanceChange] %s %s -> %s', WATCHED[resourceType], tostring(oldValue), tostring(value)))
    end
end

local function onMarketEnter() balanceView('market') end
local function onOpenNpcTrade() balanceView('npc-trade') end

function init()
    connect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd, onMarketEnter = onMarketEnter, onOpenNpcTrade = onOpenNpcTrade, onResourcesBalanceChange = onResourcesBalanceChange })
    if g_game.isOnline() then onGameStart() end
end

function terminate()
    disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd, onMarketEnter = onMarketEnter, onOpenNpcTrade = onOpenNpcTrade, onResourcesBalanceChange = onResourcesBalanceChange })
    onGameEnd()
end
