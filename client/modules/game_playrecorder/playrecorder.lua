-- (Client module game_playrecorder: works without the nexus_dodatki add-ons.)
-- Nagrywanie expienia do nauki "ludzkiego" CaveBota: chodzenie, atakowanie,
-- zabijanie, zostawianie i omijanie potworów, lurowanie.
--
-- Włączasz i wyłączasz ręcznie: przycisk z czerwoną kropką (panel przycisków
-- po prawej, przy Store) albo Ctrl+Alt+R. Na mapie widać wtedy napis REC.
-- Zapis: CWELBOT/nagrania/<data>_<czas>_<n>.jsonl, jedna linia = jedno zdarzenie.
-- Każda akcja ma pole src: "gracz" albo "bot", więc da się też nagrać bota
-- i porównać z Twoją grą.
--
-- Zdarzenia:
--   walk / click_walk / autowalk / turn / stop_walk  komendy ruchu
--   step        każdy krok (dt = ms od poprzedniego kroku, by = czym)
--   attack      atak: cel, odległość, HP celu, seenMs = ile był na ekranie
--   target_end  koniec celu (killed = zabity)
--   mon_in      potwór wszedł na ekran (odległość)
--   mon_out     potwór zniknął z ekranu: attacked, killed, ile był na ekranie,
--               najmniejsza odległość; nieatakowany = zostawiony/ominięty
--   snap        co 0,5 s: pozycja, cel, potwory "id:dx:dy:hp" (dx, dy względem
--               postaci), adj = ile przy postaci (lure)
--   mon_step    każdy krok potwora: mid, mx/my (gdzie wszedł), x/y = postać,
--               d = odległość od postaci po kroku
--   mon_invis   potwór stał się niewidzialny / widzialny (gdy serwer go
--               przysyła z niewidzialnym wyglądem)
--   hit         obrażenia od potwora: kto, ile; unseen = nikt o tej nazwie
--               nie jest widoczny na ekranie (niewidzialny albo poza widokiem)
--   walk_blocked  serwer cofnął krok: kierunek, kratka docelowa (tx, ty), czy wygląda
--               na wolną (free), czy stoi na niej widoczny / niewidzialny
--               potwór, okolica 3x3 tej kratki ('.' wolne, '#' ściana,
--               'm' potwór, 'i' niewidzialny, '@' postać)
--   spell       wypowiedziany spell (np. area z Magic Shootera), src gracz/bot
--   map         mapa okolicy (19x15 kratek wokół postaci), gdy odejdziesz
--               o 5 kratek od poprzedniej: '.' przejście, '#' ściana/brak,
--               '@' postać; rows od góry, ox/oy = lewy górny róg
--
-- Nic nie zmienia w grze: każda akcja idzie dalej dokładnie tak samo.

local ID = 'play_recorder'
local function log(fmt, ...) g_logger.info('[Nagrywanie] ' .. string.format(fmt, ...)) end
local HOTKEY = 'Ctrl+Alt+R'
local SNAPSHOT_MS = 500      -- stan i potwory dwa razy na sekundę
local SCAN_MS = 200          -- wejścia i wyjścia potworów z ekranu
local FLUSH_MS = 15000       -- zapis na dysk
local PART_LINES = 2000      -- nowy plik co tyle linii

local rec = nil              -- { name, part, lines, buffer, started }
local firstSeen = {}         -- id potwora -> kiedy pierwszy raz na ekranie
local seenInfo = {}          -- id -> { name, minDist, attacked, lastHp }
local lastMove = { src = nil, kind = nil, at = 0 }   -- ostatnia komenda ruchu
local MAP_W, MAP_H = 19, 15  -- mapa okolicy (widok 15x11 z zapasem)
local MAP_EVERY = 5          -- nowa mapa po odejściu o tyle kratek
local lastMap = nil          -- { x, y, z } środek ostatniej mapy
local MOVES = { walk = true, autowalk = true, click_walk = true, turn = true, stop_walk = true }
local lastStepAt = 0
local lastTarget = nil       -- { id, name, hp }
local label = nil
local button = nil

local function now() return g_clock.millis() end

-- ---------- JSON (płaskie tabele: liczby, teksty, bool) ----------
local function esc(s)
    return (tostring(s):gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' elseif c == '\\' then return '\\\\' end
        return string.format('\\u%04x', c:byte())
    end))
end

local function encode(t)
    local parts = {}
    for k, v in pairs(t) do
        local tv = type(v)
        local val
        if tv == 'number' then
            val = (v == math.floor(v)) and string.format('%d', v) or string.format('%.3f', v)
        elseif tv == 'boolean' then
            val = v and 'true' or 'false'
        elseif tv == 'table' then
            val = encode(v)
        elseif v ~= nil then
            val = '"' .. esc(v) .. '"'
        end
        if val then parts[#parts + 1] = '"' .. esc(k) .. '":' .. val end
    end
    return '{' .. table.concat(parts, ',') .. '}'
end

-- ---------- kto wywołał akcję ----------
local BOT_SOURCES = { 'nexus_bot', 'CWELBOT', 'cwelbot', 'nexus_dodatki' }
local function source()
    for level = 3, 16 do
        local info = debug.getinfo(level, 'S')
        if not info then break end
        local src = info.source or ''
        -- Pomijamy ramki samego nagrywania i opakowania z api.lua dodatków.
        if src ~= '=[C]' and not src:find('playrecorder', 1, true) and not src:find('play_recorder', 1, true)
            and not src:find('nexus_dodatki/api', 1, true) then
            for _, name in ipairs(BOT_SOURCES) do
                if src:find(name, 1, true) then return 'bot' end
            end
        end
    end
    return 'gracz'
end

-- ---------- stan postaci ----------
local function player() return g_game.isOnline() and g_game.getLocalPlayer() or nil end

local function posOf(thing)
    local ok, p = pcall(function() return thing:getPosition() end)
    if ok and p then return { x = p.x, y = p.y, z = p.z } end
end

local function invisible(c)
    local ok, v = pcall(function() return c:isInvisible() end)
    return ok and v or false
end

local function dist(a, b)
    if not a or not b or a.z ~= b.z then return -1 end
    return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y))
end

local function monstersAround(p)
    local list = {}
    if not p then return list end
    local ok, specs = pcall(g_map.getSpectators, p, false)
    if not ok or not specs then return list end
    for _, c in ipairs(specs) do
        if c:isMonster() and not c:isDead() then list[#list + 1] = c end
    end
    return list
end

local function botState()
    local A = NexusBot and NexusBot.Automation
    local cave = A and A.CaveBot
    local target = A and A.TargetBot   -- silnik Targetingu (A.Targeting to tylko jego stan)
    local function on(m) local ok, v = pcall(function() return m and m.isOn and m.isOn() end) return ok and v or false end
    return on(cave), on(target)
end

local function base(kind, src)
    local p = player()
    local e = { t = now(), ev = kind, src = src }
    if p then
        local pos = posOf(p)
        e.x, e.y, e.z = pos and pos.x, pos and pos.y, pos and pos.z
    end
    return e
end

-- ---------- zapis ----------
local function flush()
    if not rec or #rec.buffer == 0 and not rec.dirty then return end
    local files = NexusBot and NexusBot.Files
    local dir = files and files.directory and files.directory('nagrania') or '/CWELBOT/nagrania'
    local path = dir .. '/' .. rec.name .. '_' .. rec.part .. '.jsonl'
    rec.text[#rec.text + 1] = table.concat(rec.buffer, '\n')
    rec.buffer = {}
    rec.dirty = false
    local content = table.concat(rec.text, '\n') .. '\n'
    if files and files.write then files.write(path, content)
    else pcall(g_resources.makeDir, dir) g_resources.writeFileContents(path, content) end
    if rec.lines >= PART_LINES then
        rec.part = rec.part + 1
        rec.lines = 0
        rec.text = {}
    end
end

local function add(e)
    if not rec then return end
    rec.buffer[#rec.buffer + 1] = encode(e)
    rec.lines = rec.lines + 1
    rec.count = rec.count + 1
    if rec.lines >= PART_LINES then flush() end
end

local function command(kind, extra)
    if not rec then return end
    local src = source()
    if MOVES[kind] then lastMove = { src = src, kind = kind, at = now(), dir = extra and extra.dir } end
    local e = base(kind, src)
    for k, v in pairs(extra or {}) do e[k] = v end
    add(e)
end

local function creatureInfo(c, from)
    if not c then return {} end
    local ok, info = pcall(function()
        local id = c:getId()
        local cpos = posOf(c)
        local seen = firstSeen[id]
        return {
            target = c:getName(), tid = id, thp = c:getHealthPercent(),
            tdist = dist(from, cpos), tmonster = c:isMonster(),
            seenMs = seen and (now() - seen) or nil,
        }
    end)
    return ok and info or {}
end

-- ---------- mapa okolicy ----------
local function dumpMap(pos)
    local ox, oy = pos.x - math.floor(MAP_W / 2), pos.y - math.floor(MAP_H / 2)
    local rows = {}
    for y = 0, MAP_H - 1 do
        local row = {}
        for x = 0, MAP_W - 1 do
            local tx, ty = ox + x, oy + y
            local ch = '#'
            if tx == pos.x and ty == pos.y then
                ch = '@'
            else
                local tile = g_map.getTile({ x = tx, y = ty, z = pos.z })
                if tile then
                    local ok, walk = pcall(tile.isWalkable, tile, true)
                    if ok and walk then ch = '.' end
                end
            end
            row[#row + 1] = ch
        end
        rows[#rows + 1] = table.concat(row)
    end
    add({ t = now(), ev = 'map', src = 'system', ox = ox, oy = oy, z = pos.z,
          x = pos.x, y = pos.y, rows = table.concat(rows, '/') })
    lastMap = { x = pos.x, y = pos.y, z = pos.z }
end

local function maybeMap(pos)
    if not rec or not pos then return end
    if not lastMap or lastMap.z ~= pos.z or dist(lastMap, pos) >= MAP_EVERY then
        dumpMap(pos)
    end
end

-- ---------- zablokowany krok ----------
local DIR_OFFSET = {
    [0] = { 0, -1 }, [1] = { 1, 0 }, [2] = { 0, 1 }, [3] = { -1, 0 },
    [4] = { 1, -1 }, [5] = { 1, 1 }, [6] = { -1, 1 }, [7] = { -1, -1 },
}

local function tileChar(pos, me)
    if me and pos.x == me.x and pos.y == me.y then return '@' end
    local tile = g_map.getTile(pos)
    if not tile then return '#' end
    local okW, walk = pcall(tile.isWalkable, tile, true)
    if not okW or not walk then return '#' end
    local okC, creatures = pcall(tile.getCreatures, tile)
    for _, c in ipairs(okC and creatures or {}) do
        local okM, m = pcall(function() return c:isMonster() end)
        if okM and m then return invisible(c) and 'i' or 'm' end
    end
    return '.'
end

local function onBlocked(direction)
    local p = player()
    local pos = p and posOf(p)
    if not rec or not pos then return end
    local dir = direction
    if dir == nil and lastMove.kind == 'walk' then dir = lastMove.dir end
    local off = DIR_OFFSET[dir or -1]
    local e = base('walk_blocked', lastMove.src or 'nieznane')
    e.dir = dir
    e.by = lastMove.kind
    if off then
        local target = { x = pos.x + off[1], y = pos.y + off[2], z = pos.z }
        e.tx, e.ty = target.x, target.y
        local ch = tileChar(target, pos)
        e.free = ch == '.'
        e.monster = ch == 'm'
        e.invisibleMonster = ch == 'i'
        e.wall = ch == '#'
        local rows = {}
        for dy = -1, 1 do
            local row = {}
            for dx = -1, 1 do
                row[#row + 1] = tileChar({ x = target.x + dx, y = target.y + dy, z = pos.z }, pos)
            end
            rows[#rows + 1] = table.concat(row)
        end
        e.around = table.concat(rows, '/')
    end
    add(e)
end

-- ---------- napis REC ----------
local function showLabel(on)
    if button and not button:isDestroyed() then button:setOn(on) end
    if label then label:destroy() label = nil end
    if not on then return end
    local panel = modules.game_interface and modules.game_interface.getMapPanel and modules.game_interface.getMapPanel()
    if not panel then return end
    label = g_ui.createWidget('Label', panel)
    label:setId('nexusRecLabel')
    label:setText('REC  (' .. HOTKEY .. ')')
    label:setColor('#ff4d4d')
    label:setFont('verdana-11px-rounded')
    label:setPhantom(true)
    label:addAnchor(AnchorTop, 'parent', AnchorTop)
    label:addAnchor(AnchorHorizontalCenter, 'parent', AnchorHorizontalCenter)
    label:setMarginTop(6)
    label:resizeToText()
end

local function start()
    rec = { name = os.date('%Y%m%d_%H%M%S'), part = 1, lines = 0, count = 0,
            buffer = {}, text = {}, started = now() }
    seenInfo = {}
    lastMap = nil
    firstSeen = {}
    local p = player()
    local e = base('start', 'system')
    e.name = p and p:getName() or nil
    e.speed = p and p:getSpeed() or nil
    e.ping = g_game.getPing and g_game.getPing() or nil
    e.cave, e.targeting = botState()
    add(e)
    showLabel(true)
    local pp = p and posOf(p)
    if pp then dumpMap(pp) end
    log('play_recorder: nagrywanie START -> CWELBOT/nagrania/%s_*.jsonl', rec.name)
end

local function stop()
    if not rec then return end
    add(base('stop', 'system'))
    flush()
    log('play_recorder: nagrywanie STOP, %d zdarzeń, %d s',
        rec.count, math.floor((now() - rec.started) / 1000))
    if modules.game_textmessage and modules.game_textmessage.displayGameMessage then
        pcall(modules.game_textmessage.displayGameMessage,
            string.format('Nagrywanie zapisane: CWELBOT/nagrania/%s (%d zdarzeń).', rec.name, rec.count))
    end
    rec = nil
    showLabel(false)
end

function toggleRecording()
    if rec then stop() else start() end
end

-- ---------- okresowo ----------
local function scan()
    if not rec then return end
    local p = player()
    if not p then return end
    local t = now()
    local alive = {}
    local pos = posOf(p)
    local attacking = g_game.getAttackingCreature()
    local attackingId = attacking and attacking:getId()
    for _, c in ipairs(monstersAround(pos)) do
        local id = c:getId()
        alive[id] = true
        local d = dist(pos, posOf(c))
        local info = seenInfo[id]
        if not firstSeen[id] then
            firstSeen[id] = t
            info = { name = c:getName(), minDist = d, attacked = false, invisible = invisible(c) }
            seenInfo[id] = info
            local e = base('mon_in', 'system')
            e.mid, e.mon, e.mdist = id, info.name, d
            e.invisible = info.invisible
            add(e)
        end
        if d >= 0 and (info.minDist < 0 or d < info.minDist) then info.minDist = d end
        info.lastHp = c:getHealthPercent()
        info.lastDist = d
        local inv = invisible(c)
        if inv ~= info.invisible then
            info.invisible = inv
            local e = base('mon_invis', 'system')
            e.mid, e.mon, e.invisible, e.mdist = id, info.name, inv, d
            add(e)
        end
        if id == attackingId then info.attacked = true end
    end
    for id, since in pairs(firstSeen) do
        if not alive[id] then
            local info = seenInfo[id] or {}
            local e = base('mon_out', 'system')
            e.mid, e.mon = id, info.name
            e.attacked = info.attacked or false
            e.killed = (info.lastHp or 100) <= 10
            e.onScreenMs = t - since
            e.minDist = info.minDist
            e.lastDist = info.lastDist
            e.invisible = info.invisible
            -- Zniknął blisko postaci i nie zginął: najpewniej stał się
            -- niewidzialny (serwer przestał go przysyłać) albo zszedł piętro.
            e.vanishedNear = not e.killed and (info.lastDist or 99) >= 0 and (info.lastDist or 99) <= 6
            add(e)
            firstSeen[id] = nil
            seenInfo[id] = nil
        end
    end
    -- Cel zginął albo zniknął
    local target = g_game.getAttackingCreature()
    if target then
        local ok, hp = pcall(function() return target:getHealthPercent() end)
        lastTarget = { id = target:getId(), name = target:getName(), hp = ok and hp or nil }
    end
end

local function snapshot()
    if not rec then return end
    local p = player()
    if not p then return end
    local pos = posOf(p)
    if not pos then return end
    local mons = monstersAround(pos)
    local nearest, adj, list = -1, 0, {}
    for _, c in ipairs(mons) do
        local cp = posOf(c)
        local d = dist(pos, cp)
        if d >= 0 and (nearest < 0 or d < nearest) then nearest = d end
        if d == 1 then adj = adj + 1 end
        if cp and pos and cp.z == pos.z then
            list[#list + 1] = string.format('%d:%d:%d:%d%s', c:getId(), cp.x - pos.x, cp.y - pos.y,
                c:getHealthPercent(), invisible(c) and ':i' or '')
        end
    end
    local e = base('snap', 'system')
    e.walking = p:isWalking()
    e.dir = p:getDirection()
    e.mons = #mons
    e.near = nearest
    e.adj = adj
    e.list = table.concat(list, ' ')
    local target = g_game.getAttackingCreature()
    if target then e.target = target:getName() e.tid = target:getId() e.thp = target:getHealthPercent() end
    e.cave, e.targeting = botState()
    add(e)
end

-- Small helpers in place of the add-on API: every hook and timer is undone in
-- terminate(), and a hook is given back only if nobody replaced it since.
local undo = {}
local function splitPath(path)
    local parent = _G
    local parts = {}
    for part in path:gmatch('[^%.]+') do parts[#parts + 1] = part end
    for k = 1, #parts - 1 do parent = parent and parent[parts[k]] end
    return parent, parts[#parts]
end
local api = {}
function api.hook(_, path, wrapper)
    local parent, key = splitPath(path)
    if type(parent) ~= 'table' or type(parent[key]) ~= 'function' then return false end
    local original = parent[key]
    local hooked = function(...) return wrapper(original, ...) end
    parent[key] = hooked
    undo[#undo + 1] = function() if parent[key] == hooked then parent[key] = original end end
    return true
end
function api.every(_, ms, fn)
    local event = cycleEvent(function() pcall(fn) end, ms)
    undo[#undo + 1] = function() removeEvent(event) end
end
function api.after(_, ms, fn)
    local event = scheduleEvent(function() pcall(fn) end, ms)
    undo[#undo + 1] = function() removeEvent(event) end
end
function api.on(_, object, handlers)
    connect(object, handlers)
    undo[#undo + 1] = function() disconnect(object, handlers) end
end
function api.cleanup(_, fn) undo[#undo + 1] = fn end

function init()
    api.hook(ID, 'g_game.walk', function(orig, dir, ...)
        command('walk', { dir = dir })
        return orig(dir, ...)
    end)
    api.hook(ID, 'g_game.autoWalk', function(orig, dirs, start, ...)
        command('autowalk', { steps = type(dirs) == 'table' and #dirs or nil })
        return orig(dirs, start, ...)
    end)
    api.hook(ID, 'LocalPlayer.autoWalk', function(orig, self, dest, ...)
        if rec and dest then
            local from = posOf(self)
            command('click_walk', { tx = dest.x, ty = dest.y, tz = dest.z, tdist = dist(from, dest) })
        end
        return orig(self, dest, ...)
    end)
    api.hook(ID, 'g_game.turn', function(orig, dir, ...)
        command('turn', { dir = dir })
        return orig(dir, ...)
    end)
    api.hook(ID, 'g_game.stop', function(orig, ...)
        command('stop_walk')
        return orig(...)
    end)
    api.hook(ID, 'g_game.attack', function(orig, creature, ...)
        if rec then
            local p = player()
            command('attack', creatureInfo(creature, p and posOf(p)))
            local okId, id = pcall(function() return creature:getId() end)
            if okId and seenInfo[id] then seenInfo[id].attacked = true end
        end
        return orig(creature, ...)
    end)
    api.hook(ID, 'g_game.follow', function(orig, creature, ...)
        command('follow', { target = creature and creature:getName() or nil })
        return orig(creature, ...)
    end)
    api.hook(ID, 'g_game.talk', function(orig, text, ...)
        if rec and type(text) == 'string' then
            command('spell', { text = text:sub(1, 30) })
        end
        return orig(text, ...)
    end)
    api.on(ID, LocalPlayer, {
        onPositionChange = function(creature, newPos, oldPos)
            if not rec or creature ~= player() then return end
            local t = now()
            -- Krok bez komendy ruchu w ostatnich 3 s: np. schody, teleport, push.
            local recent = t - lastMove.at < 3000
            local e = base('step', recent and lastMove.src or 'nieznane')
            e.by = recent and lastMove.kind or nil
            e.dt = lastStepAt > 0 and (t - lastStepAt) or nil
            if oldPos then
                e.dx, e.dy, e.dz = newPos.x - oldPos.x, newPos.y - oldPos.y, newPos.z - oldPos.z
            end
            lastStepAt = t
            add(e)
            maybeMap(newPos)
        end,
        onCancelWalk = function(creature, direction)
            if creature == player() then onBlocked(direction) end
        end,
    })
    -- Ruchy potworów (każdy krok), żeby było widać, jak idą za postacią,
    -- jak się zbijają w przejściu i kiedy wychodzą z wąskiego miejsca.
    api.on(ID, Creature, {
        onPositionChange = function(creature, newPos, oldPos)
            if not rec or not newPos then return end
            local okM, isMonster = pcall(function() return creature:isMonster() end)
            if not okM or not isMonster then return end
            local p = player()
            local pp = p and posOf(p)
            add({ t = now(), ev = 'mon_step', src = 'system', mid = creature:getId(),
                  mx = newPos.x, my = newPos.y, mz = newPos.z,
                  x = pp and pp.x, y = pp and pp.y,
                  d = dist(pp, newPos) })
        end,
    })
    api.on(ID, g_game, {
        onAttackingCreatureChange = function(creature)
            if not rec then return end
            if not creature and lastTarget then
                local e = base('target_end', 'system')
                e.target, e.thp = lastTarget.name, lastTarget.hp
                e.killed = (lastTarget.hp or 100) <= 10
                add(e)
                lastTarget = nil
            end
        end,
        onGameEnd = function() if rec then stop() end end,
        -- "You lose 120 hitpoints due to an attack by a stalker."
        onTextMessage = function(mode, text)
            if not rec or type(text) ~= 'string' then return end
            local amount, kind, who = text:match('You lose (%d+) (%a+) due to an attack by (.-)%.$')
            if not amount then return end
            local name = who:gsub('^an? ', ''):lower()
            local p = player()
            local pos = p and posOf(p)
            local seen, nearest = false, -1
            for _, c in ipairs(monstersAround(pos)) do
                if c:getName():lower() == name and not invisible(c) then
                    seen = true
                    local d = dist(pos, posOf(c))
                    if d >= 0 and (nearest < 0 or d < nearest) then nearest = d end
                end
            end
            local e = base('hit', 'system')
            e.mon, e.dmg, e.kind, e.unseen, e.mdist = name, tonumber(amount), kind, not seen, nearest
            add(e)
        end,
    })

    g_keyboard.bindKeyDown(HOTKEY, toggleRecording)
    local okB, b = pcall(modules.client_topmenu.addRightGameToggleButton, 'nexusRecButton',
        'Nagrywanie expienia (' .. HOTKEY .. ')', '/game_playrecorder/rec', toggleRecording)
    button = okB and b or nil
    if not button then
        -- Panel przycisków ładuje się z opóźnieniem: weź przycisk po chwili.
        api.after(ID, 500, function()
            local mp = modules.game_mainpanel
            button = mp and mp.getButton and mp.getButton('nexusRecButton') or nil
        end)
    end
    api.every(ID, SCAN_MS, scan)
    api.every(ID, SNAPSHOT_MS, snapshot)
    api.every(ID, FLUSH_MS, flush)
    api.cleanup(ID, function()
        g_keyboard.unbindKeyDown(HOTKEY, toggleRecording)
        if rec then stop() end
        showLabel(false)
        local mp = modules.game_mainpanel
        local b = button or (mp and mp.getButton and mp.getButton('nexusRecButton'))
        if b and not b:isDestroyed() then b:destroy() end
        button = nil
    end)
end

function terminate()
    for n = #undo, 1, -1 do pcall(undo[n]) end
    undo = {}
end

