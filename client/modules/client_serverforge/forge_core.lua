-- Server Forge: adds a server to the client from the folder of the server's
-- own client. Port of the Profile Studio Sync logic (detection, audit,
-- verified copy with SHA256, transactional install with backups,
-- validation). Native work (files, hashes, processes) goes through g_forge.
--
-- Everything long runs in a coroutine (Forge.run) so the client stays
-- responsive; Forge.progress(text, done, total) reports where it is.

Forge = Forge or {}
local F = Forge

local SCHEMA = 1
local DATA_EXT = { ['.jpg'] = true, ['.webp'] = true, ['.spr'] = true, ['.mp3'] = true, ['.ogg'] = true, ['.dat'] = true,
    ['.json'] = true, ['.bmp'] = true, ['.png'] = true, ['.jpeg'] = true, ['.wav'] = true }
local KNOWN_ENGINES = {
    ['457b7c0d718d6a1fe7937ae26bc742b282f2a9bb5f441a072da05c882a15740d'] = 'UI 07.10 / smooth-source',
    ['1abae880d8100d9d93fdcfd5213ebab390e58a5de61270c8b833d1d26f39b3db'] = 'Sync 02.10 / smooth-source',
}
local MISSING_MANIFEST = 'Deskryptor silnika wymaga brakujacego zasobu: assets.json'
local MISMATCH_PREFIXES = { 'Manifest SHA256 niezgodny:', 'Rozmiar niezgodny z manifestem:', 'Manifest SHA256 niezgodny/brakujacy:' }
-- Launchers that rewrite assets.json in place (Vantoria) leave its .sha256
-- sidecar stale. A local copy never trusts the server manifest anyway (every
-- file is hashed again into our own manifest), so with the player's consent
-- this is accepted like the other differences.
local STALE_SIDECAR = 'assets.json.sha256 nie pasuje do manifestu.'
local SKIP_EXE = { 'crash', 'unins', 'qtwebengine' }

-- ------------------------------------------------------------ small helpers
local function fail(message) error({ forge = true, message = message }, 0) end
F.fail = fail

-- The job runs on the client's Lua thread, so it gives the client a frame
-- after SLICE_MS of work instead of after a fixed number of files: hashing
-- and copying a few thousand asset files no longer freezes the window.
local SLICE_MS = 8
local sliceStart = 0
local function yield()
    local co, main = coroutine.running()
    if not co or main then return end
    if g_clock.millis() - sliceStart >= SLICE_MS then
        coroutine.yield()
        sliceStart = g_clock.millis()
    end
end

local function progress(text, done, total)
    if F.onProgress then pcall(F.onProgress, text, done, total) end
end

F.yield, F.progress = yield, progress

local function startsWith(s, p) return s:sub(1, #p) == p end
local function lower(s) return tostring(s or ''):lower() end
local function trim(s) return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', '')) end

-- Paths use '/' (Windows accepts it); no trailing slash.
local P = {}
F.P = P
function P.norm(path)
    path = tostring(path or ''):gsub('\\', '/')
    if #path > 3 then path = path:gsub('/+$', '') end
    return path
end
function P.join(a, ...)
    local out = P.norm(a)
    for _, part in ipairs({ ... }) do
        part = tostring(part):gsub('\\', '/'):gsub('^/+', '')
        if part ~= '' then out = (out:sub(-1) == '/' and out or out .. '/') .. part end
    end
    return out
end
function P.parent(path)
    path = P.norm(path)
    local parent = path:match('^(.*)/[^/]+$')
    if not parent or parent == '' then return path end
    if parent:match('^%a:$') then return parent .. '/' end
    return parent
end
function P.name(path) return (P.norm(path):match('([^/]+)$')) or '' end
function P.suffix(path) local n = P.name(path) return (n:match('(%.[^%.]+)$') or ''):lower() end
function P.stem(path) local n = P.name(path) return n:match('^(.*)%.[^%.]+$') or n end
function P.same(a, b) return lower(P.norm(g_forge.absolute(a))) == lower(P.norm(g_forge.absolute(b))) end
function P.inside(root, path)
    local r, p = lower(P.norm(g_forge.absolute(root))), lower(P.norm(g_forge.absolute(path)))
    return p == r or startsWith(p, r .. '/')
end

local function isFile(p) return g_forge.isFile(p) end
local function isDir(p) return g_forge.isDir(p) end
local function linked(p) return g_forge.isLink(p) end
local function size(p) return g_forge.fileSize(p) end
-- During one job every file of the server's client is hashed once: the
-- analysis, the manifest check and the copy used to hash the same thousands
-- of files three times. Only files outside this client's folder (the source
-- client, never written by Forge) are remembered; copies are always hashed.
local shaCache = nil
local function sha(p)
    local key
    if shaCache then
        local norm = lower(P.norm(p))
        local root = lower(P.norm(g_resources.getWorkDir()))
        if norm:sub(1, #root) ~= root then
            key = norm .. '|' .. tostring(g_forge.fileSize(p))
            local hit = shaCache[key]
            if hit then return hit end
        end
    end
    local digest = g_forge.sha256File(p)
    if digest == '' then fail('Nie mozna odczytac pliku: ' .. p) end
    if key then shaCache[key] = digest end
    yield()
    return digest
end
F.sha = sha

-- Entries of a folder: { name, dir, file, link, size }.
local function list(path)
    local out = {}
    for _, row in ipairs(g_forge.listDir(path) or {}) do
        local kind, bytes, name = row:match('^(%a)|(%d+)|(.*)$')
        if kind then
            out[#out + 1] = { name = name, dir = kind == 'd', file = kind == 'f', link = kind == 'l', size = tonumber(bytes) or 0 }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end
F.list = list

local function readText(path, maxBytes)
    local text = g_forge.readFile(path, maxBytes or 8000000)
    if text:sub(1, 3) == '\239\187\191' then text = text:sub(4) end
    return text
end
F.readText = readText

local function loadJson(path)
    local ok, value = pcall(json.decode, readText(path, 64000000))
    if not ok or type(value) ~= 'table' then fail('Niepoprawny JSON: ' .. path) end
    return value
end
F.loadJson = loadJson

-- Ordered tables for JSON written by the forge (keys keep their order).
local ORDER = setmetatable({}, { __mode = 'k' })
function F.odict(pairsList)
    local t, order = {}, {}
    ORDER[t] = order
    for _, kv in ipairs(pairsList or {}) do
        t[kv[1]] = kv[2]
        order[#order + 1] = kv[1]
    end
    return t
end
local function oset(t, key, value)
    if ORDER[t] and t[key] == nil and value ~= nil then table.insert(ORDER[t], key) end
    t[key] = value
end
F.oset = oset
local ARRAY = setmetatable({}, { __mode = 'k' })
function F.array(t) t = t or {} ARRAY[t] = true return t end
local OBJECT = setmetatable({}, { __mode = 'k' })
function F.object(t) t = t or {} OBJECT[t] = true return t end

local function isArray(t)
    if ARRAY[t] then return true end
    if OBJECT[t] or ORDER[t] then return false end
    local n = 0
    for k in pairs(t) do
        if type(k) ~= 'number' then return false end
        n = n + 1
    end
    for i = 1, n do if t[i] == nil then return false end end
    return true
end

local function encodeString(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        local map = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t', ['\b'] = '\\b', ['\f'] = '\\f' }
        return map[c] or string.format('\\u%04x', c:byte())
    end) .. '"'
end

function F.encode(value, indent)
    indent = indent or ''
    local kind = type(value)
    if kind == 'nil' then return 'null' end
    if kind == 'boolean' then return value and 'true' or 'false' end
    if kind == 'number' then
        if value == math.floor(value) and math.abs(value) < 2 ^ 53 then return string.format('%d', value) end
        return string.format('%.17g', value)
    end
    if kind == 'string' then return encodeString(value) end
    if kind ~= 'table' then return 'null' end
    local inner = indent .. '  '
    if isArray(value) then
        if #value == 0 then return '[]' end
        local parts = {}
        for i = 1, #value do parts[i] = inner .. F.encode(value[i], inner) end
        return '[\n' .. table.concat(parts, ',\n') .. '\n' .. indent .. ']'
    end
    local keys = {}
    if ORDER[value] then
        for _, k in ipairs(ORDER[value]) do if value[k] ~= nil then keys[#keys + 1] = k end end
    else
        for k in pairs(value) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
    end
    if #keys == 0 then return '{}' end
    local parts = {}
    for i, k in ipairs(keys) do parts[i] = inner .. encodeString(k) .. ': ' .. F.encode(value[k], inner) end
    return '{\n' .. table.concat(parts, ',\n') .. '\n' .. indent .. '}'
end

local function writeJson(path, data)
    local temp = path .. '.tmp' .. tostring(math.random(100000, 999999))
    if not g_forge.writeFile(temp, F.encode(data) .. '\n') then fail('Nie mozna zapisac: ' .. path .. ' (' .. g_forge.lastError() .. ')') end
    if not g_forge.moveFile(temp, path) then
        g_forge.removeFile(temp)
        fail('Nie mozna zapisac: ' .. path .. ' (' .. g_forge.lastError() .. ')')
    end
end
F.writeJson = writeJson

local function utcNow() return os.date('!%Y-%m-%dT%H:%M:%S+00:00') end
local function uuid()
    local t = {}
    for i = 1, 32 do t[i] = string.format('%x', math.random(0, 15)) end
    return table.concat(t)
end

-- ------------------------------------------------------------ values
function F.versionNumber(value)
    value = trim(value)
    local major, minor = value:match('^(%d%d?%d?)%.(%d%d)$')
    if not major then major, minor = value:match('^(%d%d?%d?)%.(%d%d)[%.%-][%w%.%-]+$') end
    local number
    if major then number = tonumber(major) * 100 + tonumber(minor)
    elseif value:match('^%d+$') then number = tonumber(value) end
    if not number or number < 740 or number > 65535 then
        fail('Nieprawidlowa wersja: ' .. value .. '. Przyklad: 15.30 lub 1530.')
    end
    return number
end

function F.safeSlug(value)
    value = trim(value):lower()
    if value:find('..', 1, true) or value:find('/', 1, true) or value:find('\\', 1, true) then
        fail("Id profilu nie moze zawierac sciezki ani '..'.")
    end
    value = value:gsub('[^a-z0-9._-]+', '-'):gsub('^[-.]+', ''):gsub('[-.]+$', ''):gsub('%-+', '-')
    if value == '' or value:find('..', 1, true) or not value:match('^[a-z0-9][a-z0-9._-]*$') then
        fail('Nieprawidlowy identyfikator profilu.')
    end
    return value
end

local RSA_ALIASES = { ots = 'otserv', otserver = 'otserv', cip = 'cipsoft', official = 'cipsoft', default = 'modern' }
local RSA_MODES = { auto = true, otserv = true, cipsoft = true, modern = true }
function F.normalizeRsa(value)
    local descriptor = trim(value):lower()
    descriptor = RSA_ALIASES[descriptor] or descriptor
    if RSA_MODES[descriptor] then return descriptor, '' end
    if descriptor:match('^%d+$') and #descriptor >= 180 and #descriptor <= 400 then return 'custom', descriptor end
    fail('RSA musi miec wartosc Auto, OTServ, CipSoft, Modern albo publiczny klucz dziesietny.')
end

-- http(s) URL without user, password, query or fragment.
function F.endpoint(value)
    if type(value) ~= 'string' then return nil end
    value = trim(value)
    local scheme, rest = value:match('^(https?)://(.+)$')
    if not scheme then return nil end
    if rest:find('[?#]') then return nil end
    local netloc, path = rest:match('^([^/]*)(.*)$')
    if netloc == '' or netloc:find('@', 1, true) then return nil end
    local host = netloc:match('^([^:]+)')
    if not host or host == '' then return nil end
    return scheme .. '://' .. netloc .. path
end

local function urlParts(url)
    local scheme, netloc, path = tostring(url or ''):match('^(%a+)://([^/?#]*)([^?#]*)')
    if not scheme then return nil end
    local host, port = netloc:match('^([^:]+):(%d+)$')
    host = (host or netloc):lower()
    return { scheme = scheme:lower(), host = host, port = tonumber(port), path = path, netloc = netloc }
end
F.urlParts = urlParts

local function skippedExe(name)
    name = lower(P.stem(name))
    for _, prefix in ipairs(SKIP_EXE) do if startsWith(name, prefix) then return true end end
    return false
end

-- ------------------------------------------------------------ discovery
function F.detectVersions(assets)
    local evidence = {}
    for _, directory in ipairs({ assets, P.parent(assets) }) do
        for _, name in ipairs({ 'client-version.txt', 'package.json.version', 'package.json' }) do
            local path = P.join(directory, name)
            if isFile(path) and not linked(path) and size(path) <= 8000000 then
                local ok, raw = pcall(function()
                    if name == 'package.json' then
                        local obj = json.decode(readText(path))
                        return obj and obj.version
                    end
                    return trim(readText(path))
                end)
                if ok and raw then
                    local okv, number = pcall(F.versionNumber, raw)
                    if okv then evidence[#evidence + 1] = { version = number, source = path, value = tostring(raw) } end
                end
            end
        end
    end
    local folder = P.name(assets)
    if folder:match('^%d%d%d%d?%d?$') then
        local ok, number = pcall(F.versionNumber, folder)
        if ok then evidence[#evidence + 1] = { version = number, source = 'folder', value = folder } end
    end
    return evidence
end

function F.discover(folder, maxDepth, maxDirs)
    maxDepth, maxDirs = maxDepth or 8, maxDirs or 25000
    local source = P.norm(g_forge.absolute(folder))
    if not isDir(source) or linked(source) then fail('Wybierz zwykly folder klienta lub folder z klientami.') end
    local warnings, candidates, count, depthLimited = {}, {}, 0, false
    local queue = { { source, 0 } }
    local i = 1
    while i <= #queue do
        local here, depth = queue[i][1], queue[i][2]
        i = i + 1
        count = count + 1
        if count > maxDirs then warnings[#warnings + 1] = 'Limit skanowania; wybierz wezszy katalog.' break end
        if count % 200 == 0 then progress('Szukanie klientow...', count) yield() end
        local entries = list(here)
        local names = {}
        for _, e in ipairs(entries) do if e.file then names[e.name:lower()] = true end end
        local dirs = {}
        for _, e in ipairs(entries) do if e.dir then dirs[#dirs + 1] = e.name end end
        if depth >= maxDepth and #dirs > 0 then depthLimited = true end
        if depth < maxDepth then for _, d in ipairs(dirs) do queue[#queue + 1] = { P.join(here, d), depth + 1 } end end
        if names['catalog-content.json'] or (names['tibia.dat'] and names['tibia.spr']) then
            local evidence = F.detectVersions(here)
            local versions = {}
            for _, e in ipairs(evidence) do versions[#versions + 1] = e.version end
            table.sort(versions)
            candidates[#candidates + 1] = { path = here, format = names['catalog-content.json'] and 'protobuf-catalog' or 'legacy-dat-spr', versionEvidence = evidence, versions = versions }
        end
    end
    if depthLimited then warnings[#warnings + 1] = 'Osiagnieto limit glebokosci. Wybierz wezszy folder, aby sprawdzic pominiete podkatalogi.' end
    return { source = source, candidates = candidates, warnings = warnings, complete = #warnings == 0, searchedDirectories = count }
end

local SKIP_DIRS = { cache = true, minimap = true, logs = true, log = true, ['.git'] = true, screenshots = true }
function F.clientRoot(source)
    source = P.norm(g_forge.absolute(source))
    if not isDir(source) then fail('Source client directory does not exist.') end
    if P.name(source):lower() == 'bin' and isDir(P.join(P.parent(source), 'assets')) then return P.parent(source) end
    if isDir(P.join(source, 'assets')) or isDir(P.join(source, 'data')) then return source end
    local roots, order = {}, {}
    local queue = { { source, 0 } }
    local i = 1
    while i <= #queue do
        local here, depth = queue[i][1], queue[i][2]
        i = i + 1
        if (isFile(P.join(here, 'assets/catalog-content.json')) and isDir(P.join(here, 'bin'))) or isFile(P.join(here, 'data/things/catalog-content.json')) then
            if not roots[here] then roots[here] = true order[#order + 1] = here end
        end
        if depth < 8 then
            for _, e in ipairs(list(here)) do
                if e.dir and not SKIP_DIRS[e.name:lower()] then queue[#queue + 1] = { P.join(here, e.name), depth + 1 } end
            end
        end
        if i % 200 == 0 then yield() end
    end
    if #order == 1 then return order[1] end
    if #order > 1 then
        table.sort(order)
        fail('Znaleziono kilka klientow. Wybierz folder konkretnego klienta: ' .. table.concat(order, '; '))
    end
    return source
end

-- ------------------------------------------------------------ transport
function F.detectLauncherConfig(root)
    local results = {}
    for _, folder in ipairs({ root, P.parent(root), P.parent(P.parent(root)) }) do
        local path = P.join(folder, 'proxy.config')
        if isFile(path) and not linked(path) and size(path) <= 16384 then
            local ok, entry = pcall(function()
                local lines = {}
                for line in (readText(path) .. '\n'):gmatch('([^\r\n]*)\r?\n') do
                    if trim(line) ~= '' then lines[#lines + 1] = trim(line) end
                end
                if #lines < 4 then return nil end
                local target = P.norm(g_forge.absolute(P.join(folder, (lines[2]:gsub('^"', ''):gsub('"$', ''):gsub('\\', '/')))))
                if not isFile(target) or P.suffix(target) ~= '.exe' or not P.inside(root, target) then return nil end
                local ports = {}
                for p in lines[3]:gmatch('%S+') do ports[#ports + 1] = tonumber(p) end
                if #ports ~= 2 or not ports[1] or not ports[2] then return nil end
                for _, p in ipairs(ports) do if p < 1 or p > 65535 then return nil end end
                local endpoints = {}
                for li = 4, #lines do
                    local fields = {}
                    for f in lines[li]:gmatch('%S+') do fields[#fields + 1] = f end
                    if #fields ~= 3 then return nil end
                    if fields[2] ~= 'localhost' and not fields[2]:match('^%d+%.%d+%.%d+%.%d+$') and not fields[2]:find(':', 1, true) then return nil end
                    local u = urlParts(fields[1])
                    if not u or (u.scheme ~= 'ws' and u.scheme ~= 'wss') or u.host == '' or u.netloc:find('@', 1, true) or fields[1]:find('#', 1, true) then return nil end
                    local query = fields[1]:match('%?(.*)$') or ''
                    if query ~= '' and query ~= 'token=game' then return nil end
                    local port = tonumber(fields[3])
                    if not port or port < 1 or port > 65535 then return nil end
                    if u.port and u.port ~= port then return nil end
                    endpoints[#endpoints + 1] = F.odict({ { 'host', fields[1] }, { 'port', port }, { 'priority', #endpoints } })
                end
                return F.odict({
                    { 'source', path }, { 'sourceSha256', sha(path) }, { 'adapter', 'launcher-blocks-v1' },
                    { 'gamePort', ports[2] }, { 'targetExeSha256', sha(target) },
                    { 'transport', F.odict({ { 'profile', 'launcher-blocks-v1' }, { 'maxActiveProxies', 1 }, { 'proxies', F.array(endpoints) } }) },
                })
            end)
            if ok and entry then results[#results + 1] = entry end
        end
    end
    return results
end

function F.detectTransport(root)
    local candidates = {}
    for _, e in ipairs(list(root)) do
        if e.file and P.suffix(e.name) == '.log' and e.size <= 20000000 then
            local path = P.join(root, e.name)
            local text = readText(path, 20000000)
            local last
            for name in text:gmatch('transport profile set to [\'"]([^\'"]+)[\'"]') do last = name end
            if last and last ~= 'classic' then
                if last ~= 'igla-launcher-v1' and last ~= 'launcher-blocks-v1' then
                    candidates[#candidates + 1] = { source = path, unsupported = last }
                else
                    local endpoints, seen = {}, {}
                    for raw in text:gmatch('%[Proxy%] connecting websocket url=(%S+)') do
                        local u = urlParts(raw)
                        local query = raw:match('%?(.*)$') or ''
                        if u and (u.scheme == 'ws' or u.scheme == 'wss') and u.host ~= '' and not u.netloc:find('@', 1, true)
                            and (query == '' or query == 'token=game') and not raw:find('#', 1, true) then
                            local port = u.port or (u.scheme == 'wss' and 443 or 80)
                            local key = raw .. '|' .. port
                            if not seen[key] then
                                seen[key] = true
                                endpoints[#endpoints + 1] = F.odict({ { 'host', raw }, { 'port', port }, { 'priority', 0 } })
                            end
                        end
                    end
                    local headers, seenHeader = {}, {}
                    for hex in text:gmatch('bootstrap [bt][ur][ia][ln][ts][^\r\n]-preview=([0-9a-fA-F%s]+)') do
                        local bytes = {}
                        for b in hex:gmatch('(%x%x)') do bytes[#bytes + 1] = tonumber(b, 16) end
                        if #bytes >= 20 and #bytes <= 64 then
                            local head = { 32, 0, 0, 0, 0, 0, 3, 10 }
                            local good = true
                            for k = 1, 8 do if bytes[k] ~= head[k] then good = false end end
                            if good then
                                local function u16(o) return bytes[o + 1] + bytes[o + 2] * 256 end
                                local function u32(o) return u16(o) + u16(o + 2) * 65536 end
                                local osId, protocol, client, length = u16(8), u16(10), u32(12), u16(16)
                                local prefix = {}
                                for k = 19, #bytes do prefix[#prefix + 1] = string.char(bytes[k]) end
                                prefix = trim((table.concat(prefix):gsub('[^%w%p ]', '')))
                                if osId >= 1 and protocol >= 1000 and protocol <= 2000 and client >= 1000 and client <= 2000
                                    and length >= 6 and length <= 128 and prefix:match('^%d+%.%d%d%.[%w%.%-]+$') then
                                    local key = table.concat({ osId, protocol, client, length, prefix }, '|')
                                    if not seenHeader[key] then
                                        seenHeader[key] = true
                                        headers[#headers + 1] = F.odict({ { 'clientOs', osId }, { 'protocolVersion', protocol }, { 'clientVersion', client }, { 'versionStringLength', length }, { 'versionPrefix', prefix } })
                                    end
                                end
                            end
                        end
                    end
                    candidates[#candidates + 1] = {
                        source = path, sourceSha256 = sha(path), adapter = 'launcher-blocks-v1',
                        transport = F.odict({ { 'profile', 'launcher-blocks-v1' }, { 'maxActiveProxies', 1 }, { 'proxies', F.array(endpoints) } }),
                        headers = headers,
                    }
                end
            end
        end
    end
    return candidates
end

function F.validObservedVersion(values, full)
    local h = values.handshakeEvidence or {}
    return h.clientVersion == tonumber(values.clientVersion or 0) and h.protocolVersion == tonumber(values.protocolVersion or 0)
        and h.versionStringLength == #full and type(h.versionPrefix) == 'string' and #h.versionPrefix >= 10
        and startsWith(full, h.versionPrefix) and tostring(h.sourceSha256 or ''):match('^[0-9a-f]+$') ~= nil and #tostring(h.sourceSha256) == 64
end

-- ------------------------------------------------------------ runtime (source client running)
local function sourceProcesses(root)
    local out = {}
    for _, row in ipairs(g_forge.listProcesses() or {}) do
        local pid, image = row:match('^(%d+)|(.*)$')
        pid = tonumber(pid)
        if pid and pid ~= g_forge.currentPid() then
            local folder = P.parent(image)
            if (P.same(folder, root) or P.same(folder, P.join(root, 'bin'))) and not skippedExe(image) then
                out[#out + 1] = { pid = pid, image = image }
            end
        end
    end
    return out
end

-- The added server this client belongs to, or nil. The asset build number
-- (assets.json.sha256) must be the server's own ("42201"): official clients
-- keep a SHA256 there, the same for many servers, which proves nothing.
function F.sameServerProfile(here, root, assets)
    local function ident(...)
        for _, dir in ipairs({ ... }) do
            local path = P.join(dir, 'assets.json.sha256')
            if isFile(path) and not linked(path) and size(path) <= 256 then return trim(readText(path, 256)) end
        end
    end
    local id, data = ident(root, assets), nil
    for _, e in ipairs(list(assets)) do
        if e.file and e.name:match('^appearances%-%x+%.dat$') then data = e.name break end
    end
    if not id or not data or not id:match('^[%w%-_.]+$') or #id >= 40 then return nil end
    local found
    for _, e in ipairs(list(P.join(here, 'profiles'))) do
        local path = P.join(here, 'profiles', e.name, 'profile.json')
        local ok, profile = pcall(loadJson, path)
        if e.dir and ok and type(profile.assetPath) == 'string' and F.endpoint(profile.loginUrl) and not profile.transport then
            local dir = P.join(here, (profile.assetPath:gsub('^/+', '')))
            local rsa = profile.rsaMode == 'custom' and profile.rsaValue or profile.rsaMode
            if type(rsa) == 'string' and rsa ~= '' and isFile(P.join(dir, data)) and ident(dir) == id then
                if found and found.profile.loginUrl ~= profile.loginUrl then return nil end
                found = found or { slug = e.name, path = path, profile = profile, rsa = rsa }
            end
        end
    end
    return found
end

-- ------------------------------------------------------------ detection
function F.detectClient(source, runtime)
    local root = F.clientRoot(source)
    progress('Szukanie zasobow...', 0, 0)
    local found = F.discover(root)
    local result = {
        source = root, schemaVersion = 1, candidates = found.candidates, evidence = {}, blockers = {},
        warnings = found.warnings, status = 'needs-evidence', liveVerified = false,
    }
    local versions, protocols, urls, keys, fullVersions = {}, {}, {}, {}, {}
    local function add(group, value, origin, kind, priority)
        if value == nil or value == '' then return end
        group[value] = group[value] or {}
        table.insert(group[value], priority)
        result.evidence[#result.evidence + 1] = { kind = kind, value = value, source = tostring(origin), priority = priority }
    end
    local SECRET = { password = true, email = true, account = true, token = true, secret = true, sessionkey = true }
    local function publicConfig(obj, origin)
        if type(obj) ~= 'table' then return end
        for key, value in pairs(obj) do
            if type(key) == 'number' then
                publicConfig(value, origin)
            else
                local low = lower(key):gsub('[_%-]', '')
                local secret = false
                for word in pairs(SECRET) do if low:find(word, 1, true) then secret = true end end
                if not secret then
                    if (low == 'clientversion' or low == 'protocolversion') and (type(value) == 'number' or type(value) == 'string') then
                        local ok, number = pcall(F.versionNumber, value)
                        if ok then add(low == 'clientversion' and versions or protocols, number, origin, low, 90) end
                    elseif (low == 'loginwebservice' or low == 'loginurl' or low == 'selectedserverhost' or low == 'host') and F.endpoint(value) then
                        add(urls, F.endpoint(value), origin, 'loginUrl', low ~= 'host' and 100 or 90)
                    elseif (low == 'rsavalue' or low == 'rsakey') and type(value) == 'string' and value:match('^%d+$') and #value >= 180 and #value <= 400 then
                        add(keys, value, origin, 'rsaPublicKey', 100)
                    elseif type(value) == 'table' then
                        publicConfig(value, origin)
                    end
                end
            end
        end
    end

    local configPaths = { P.join(root, 'config.ini'), P.join(root, 'conf/config.ini'), P.join(root, 'config.json'), P.join(root, 'profile.json') }
    for _, e in ipairs(list(root)) do
        if e.file and e.name:match('^session_slot_.*%.json$') then configPaths[#configPaths + 1] = P.join(root, e.name) end
    end
    for _, path in ipairs(configPaths) do
        if isFile(path) and not linked(path) and size(path) <= 2000000 then
            local ok, err = pcall(function()
                local text = readText(path)
                if P.suffix(path) == '.json' then
                    publicConfig(json.decode(text), path)
                else
                    local section = {}
                    for line in (text .. '\n'):gmatch('([^\r\n]*)\r?\n') do
                        local k, v = line:match('^%s*([^=;#%[]-)%s*=%s*(.-)%s*$')
                        if k and k ~= '' then section[k] = v end
                    end
                    publicConfig(section, path)
                end
            end)
            if not ok then result.warnings[#result.warnings + 1] = 'Configuration format unsupported: ' .. P.name(path) end
        end
    end
    for _, candidate in ipairs(found.candidates) do
        for _, entry in ipairs(candidate.versionEvidence) do
            add(versions, entry.version, entry.source, 'clientVersion', 100)
            fullVersions[entry.value] = entry.version
        end
    end
    local rsaPaths, rsaSeen = {}, {}
    local function rsaPath(p) if not rsaSeen[lower(p)] then rsaSeen[lower(p)] = true rsaPaths[#rsaPaths + 1] = p end end
    rsaPath(P.join(root, 'rsa.txt'))
    for _, candidate in ipairs(found.candidates) do
        rsaPath(P.join(candidate.path, 'rsa.txt'))
        rsaPath(P.join(P.parent(candidate.path), 'rsa.txt'))
    end
    table.sort(rsaPaths)
    for _, path in ipairs(rsaPaths) do
        if isFile(path) and not linked(path) and size(path) <= 4096 then
            local ok, mode, key = pcall(F.normalizeRsa, readText(path, 4096))
            if not ok then
                result.warnings[#result.warnings + 1] = 'Invalid public RSA descriptor: ' .. path
            elseif mode ~= 'auto' then
                add(keys, mode == 'custom' and key or mode, path, 'rsaPublicKey', 100)
            end
        end
    end

    local images = {}
    for _, folder in ipairs({ root, P.join(root, 'bin') }) do
        if isDir(folder) then
            for _, e in ipairs(list(folder)) do
                if e.file and P.suffix(e.name) == '.exe' and not skippedExe(e.name) then images[#images + 1] = P.join(folder, e.name) end
            end
        end
    end
    if isFile(P.join(root, 'conf/config.ini')) and isDir(P.join(root, 'bin')) then result.layout = 'cipsoft-qt'
    elseif isDir(P.join(root, 'data')) or isFile(P.join(root, 'client.pak')) then result.layout = 'otclient-resources'
    elseif isFile(P.join(root, 'assets/catalog-content.json')) and (isFile(P.join(root, 'Qt6Core.dll')) or isFile(P.join(root, 'Qt5Core.dll'))) then
        -- A server's own Qt client with everything in one folder (GTC).
        result.layout = 'cipsoft-qt'
    else result.layout = 'unknown' end

    for _, image in ipairs(images) do
        if size(image) <= 150000000 then
            progress('Odczyt ' .. P.name(image) .. '...', 0, 0)
            yield()
            local ok, literals = pcall(json.decode, g_forge.scanFile(image, 150000000))
            if ok and type(literals) == 'table' then
                for _, value in ipairs(literals.loginUrls or {}) do add(urls, value, image, 'loginUrl', 40) end
                for _, value in ipairs(literals.rsaKeys or {}) do add(keys, value, image, 'rsaPublicKey', 40) end
            end
        end
    end

    -- A client that names neither its login address nor its key (GTC) but
    -- carries the data of a server already added here: it is a second client
    -- of that server and gets its own entry with the same connection. Its
    -- running process is then not read.
    local twin
    if not next(urls) and not next(keys) and #found.candidates == 1 then
        twin = F.sameServerProfile(F.root(), root, found.candidates[1].path)
        if twin then
            runtime = false
            add(urls, F.endpoint(twin.profile.loginUrl), twin.path, 'sameServerLoginUrl', 30)
            add(keys, twin.rsa, twin.path, 'sameServerRsa', 30)
            add(versions, F.versionNumber(twin.profile.clientVersion), twin.path, 'sameServerClientVersion', 30)
            add(protocols, F.versionNumber(twin.profile.protocolVersion), twin.path, 'sameServerProtocolVersion', 30)
            result.warnings[#result.warnings + 1] = 'Ten klient nie podaje adresu logowania. Ma dane gry serwera '
                .. tostring(twin.profile.name or twin.slug) .. ', wiec uzywam polaczenia z tamtego profilu.'
        end
    end

    if runtime then
        for _, process in ipairs(sourceProcesses(root)) do
            progress('Odczyt uruchomionego klienta (' .. P.name(process.image) .. ')...', 0, 0)
            yield()
            local origin = 'process:' .. process.pid .. ':' .. P.name(process.image)
            local ok, metadata = pcall(json.decode, g_forge.scanProcess(process.pid, process.image, 536870912))
            if ok and type(metadata) == 'table' then
                if metadata.error then
                    result.warnings[#result.warnings + 1] = tostring(metadata.error) .. ' (' .. origin .. ')'
                else
                    if not metadata.complete then result.warnings[#result.warnings + 1] = 'Bounded runtime scan was incomplete: ' .. origin end
                    for _, value in ipairs(metadata.loginUrls or {}) do add(urls, value, origin, 'loginUrl', 60) end
                    for _, value in ipairs(metadata.rsaKeys or {}) do add(keys, value, origin, 'rsaPublicKey', 60) end
                    for _, value in ipairs(metadata.luaConfiguredRsaKeys or {}) do add(keys, value, origin, 'luaCurrentRsa', 120) end
                    for _, value in ipairs(metadata.clientVersions or {}) do
                        local okv, n = pcall(F.versionNumber, value)
                        if okv then add(versions, n, origin, 'clientVersion', 80) end
                    end
                    for _, value in ipairs(metadata.protocolVersions or {}) do
                        local okv, n = pcall(F.versionNumber, value)
                        if okv then add(protocols, n, origin, 'protocolVersion', 80) end
                    end
                    for _, value in ipairs(metadata.versionStrings or {}) do
                        local okv, n = pcall(F.versionNumber, value)
                        if okv then
                            add(versions, n, origin, 'clientVersion', 50)
                            fullVersions[value] = n
                        end
                    end
                end
            end
        end
    end

    local roaming = g_forge.getEnv('APPDATA')
    if roaming ~= '' and next(urls) then
        for _, image in ipairs(images) do
            local statePath = P.join(roaming, P.stem(image), 'config.json')
            if isFile(statePath) and not linked(statePath) and not linked(P.parent(statePath)) and size(statePath) <= 2000000 then
                local ok, state = pcall(json.decode, readText(statePath))
                if ok and type(state) == 'table' then
                    local selected = F.endpoint(state.selectedServerHost) or F.endpoint(state.selectedLoginUrl)
                    if selected and urls[selected] then add(urls, selected, statePath, 'selectedLoginUrl', 110) end
                end
            end
        end
    end
    if roaming ~= '' then
        for _, image in ipairs(images) do
            local metadataPath = P.join(roaming, P.stem(image), 'nexus-studio-metadata.json')
            if isFile(metadataPath) and not linked(metadataPath) and size(metadataPath) <= 100000 then
                local ok, err = pcall(function()
                    local metadata = json.decode(readText(metadataPath))
                    if metadata.observedOnline ~= true or metadata.sourceExeSha256 ~= sha(image) then return end
                    local login = F.endpoint(metadata.loginUrl)
                    if not login then return end
                    add(urls, login, metadataPath, 'observedOnlineLoginUrl', 130)
                    add(versions, F.versionNumber(metadata.clientVersion), metadataPath, 'clientVersion', 130)
                    add(protocols, F.versionNumber(metadata.protocolVersion), metadataPath, 'protocolVersion', 130)
                    local mode, key = F.normalizeRsa(metadata.rsaValue or '')
                    if mode == 'custom' then add(keys, key, metadataPath, 'observedOnlineRsaPublicKey', 130) end
                    local full = metadata.clientVersionString
                    if type(full) == 'string' and full:match('^%d+%.%d%d%.[%w%.%-]+$') then fullVersions[full] = F.versionNumber(full) end
                    result.runtimeProbe = { source = metadataPath, observedAt = metadata.observedAt, sourceExeSha256 = metadata.sourceExeSha256 }
                end)
                if not ok then result.warnings[#result.warnings + 1] = 'Incomplete runtime metadata export: ' .. metadataPath end
            end
        end
    end

    local launcherCandidates = result.layout == 'cipsoft-qt' and F.detectLauncherConfig(root) or {}
    local launcher
    if #launcherCandidates > 0 then
        if #launcherCandidates ~= 1 or #launcherCandidates[1].transport.proxies == 0 then
            result.blockers[#result.blockers + 1] = 'Launcher config has no supported unambiguous WebSocket relay.'
        else
            launcher = launcherCandidates[1]
            result.transportEvidence = launcher
        end
    end
    local observed
    if #launcherCandidates == 0 then
        local transportCandidates = F.detectTransport(root)
        if #transportCandidates > 0 then
            local unsupported = false
            for _, c in ipairs(transportCandidates) do if c.unsupported then unsupported = true end end
            if unsupported then
                result.blockers[#result.blockers + 1] = 'Unsupported relay adapter declared by source client.'
            elseif #transportCandidates ~= 1 or #transportCandidates[1].headers ~= 1 or #transportCandidates[1].transport.proxies == 0 then
                result.blockers[#result.blockers + 1] = 'Relay transport detected, but its endpoint or handshake layout is ambiguous/incomplete.'
            else
                observed = transportCandidates[1]
                local h = observed.headers[1]
                add(versions, h.clientVersion, observed.source, 'observedHandshakeClientVersion', 140)
                add(protocols, h.protocolVersion, observed.source, 'observedHandshakeProtocolVersion', 140)
                result.transportEvidence = observed
            end
        end
    end

    -- Clients without a version file (Gunzodus: no client-version.txt,
    -- package.json or assets.json) still name their version somewhere: in the
    -- login address (.../game/login/1530) or in the folder ("Gunzodus 15.30").
    -- These count below real version files, so a file always wins.
    local function versionIn(text)
        for major, minor in tostring(text):gmatch('(%d%d?)%.(%d%d)') do
            local ok, n = pcall(F.versionNumber, major .. '.' .. minor)
            if ok and n >= 1000 then return n end
        end
    end
    for url in pairs(urls) do
        local parts = urlParts(url)
        for segment in tostring(parts and parts.path or ''):gmatch('[^/]+') do
            local n = segment:match('^%d%d%d%d$') and tonumber(segment) or versionIn(segment)
            if n and n >= 1000 and n <= 9999 then add(versions, n, url, 'loginUrlVersion', 60) end
        end
    end
    for _, folder in ipairs({ P.name(root), P.name(P.parent(root)) }) do
        local n = versionIn(folder)
        if n then add(versions, n, 'folder:' .. folder, 'folderVersion', 50) break end
    end
    if isFile(P.join(root, 'conf/clientoptions.json')) and isDir(P.join(root, 'bin')) and result.layout == 'unknown' then
        result.layout = 'cipsoft-qt'
    end

    local function choose(group, label)
        if not next(group) then
            result.blockers[#result.blockers + 1] = 'Missing reliable ' .. label
            return nil
        end
        local score = -1
        for _, items in pairs(group) do for _, p in ipairs(items) do score = math.max(score, p) end end
        local best = {}
        for value, items in pairs(group) do
            local top = -1
            for _, p in ipairs(items) do top = math.max(top, p) end
            if top == score then best[#best + 1] = value end
        end
        if #best ~= 1 then
            result.blockers[#result.blockers + 1] = 'Ambiguous ' .. label .. ': ' .. #best .. ' candidates'
            return nil
        end
        return best[1]
    end
    local client = choose(versions, 'client version')
    local login = choose(urls, 'login endpoint')
    local rsa = choose(keys, 'public RSA key')
    local protocol = next(protocols) and choose(protocols, 'protocol version') or client
    if protocol and not next(protocols) then
        result.warnings[#result.warnings + 1] = 'Standard protocol version follows the declared client version; live negotiation remains unverified.'
    end
    if #found.candidates ~= 1 then
        result.blockers[#result.blockers + 1] = 'Select exactly one asset set; found ' .. #found.candidates
    else
        local assetRoot = found.candidates[1].path
        local catalog = P.join(assetRoot, 'catalog-content.json')
        if isFile(catalog) then
            local head = g_forge.readFile(catalog, 64):gsub('^\239\187\191', ''):gsub('^[%s]+', '')
            if head:sub(1, 1) ~= '[' then
                result.blockers[#result.blockers + 1] = 'Encrypted or unsupported catalog container: requires a resource-decoder adapter or a verified export from the source client.'
                result.assetContainer = 'unsupported-encrypted'
            end
        end
        result.assets = assetRoot
    end

    if login and client and protocol and rsa then
        local u = urlParts(login)
        local slug = F.safeSlug(u.host)
        local values = F.odict({
            { 'id', slug }, { 'name', u.host }, { 'host', u.host }, { 'loginUrl', login }, { 'loginType', 'http-native' },
            { 'loginPort', u.port or (u.scheme == 'https' and 443 or 80) }, { 'gamePort', 7172 },
            { 'clientVersion', client }, { 'protocolVersion', protocol }, { 'assetMode', 'isolated' },
            { 'rsaMode', rsa:match('^%d+$') and 'custom' or rsa },
        })
        if rsa:match('^%d+$') then oset(values, 'rsaValue', rsa) end
        if twin then
            local title = images[1] and P.stem(images[1]) or P.name(root)
            values.id = F.safeSlug(title)
            values.name = #title <= 4 and title:upper() or title
            result.separateProfile = values.id ~= twin.slug
        end
        if result.layout == 'cipsoft-qt' then
            oset(values, 'clientOs', 2)
            if client >= 1530 and protocol >= 1530 then
                oset(values, 'features', F.odict({ { 'enable', F.array({ 'GameAttackCancelAdditionalData' }) }, { 'disable', F.array() } }))
                result.warnings[#result.warnings + 1] = 'Native 15.30+ UpdateTarget layout selected; live protocol verification required.'
            end
        end
        local full = {}
        for value, number in pairs(fullVersions) do if number == client and value:match('^%d+%.%d%d%.') then full[#full + 1] = value end end
        table.sort(full)
        if #full == 1 then oset(values, 'clientVersionString', full[1]) end
        if values.clientVersionString == nil and result.layout == 'cipsoft-qt' and found.candidates[1] then
            -- No build string in the client (Gunzodus): the same CipSoft build
            -- (identical appearances file) already installed for another
            -- server names it, e.g. 15.30.a30dad.
            local appearances
            for _, e in ipairs(list(found.candidates[1].path)) do
                if e.file and e.name:match('^appearances%-%x+%.dat$') then appearances = e.name break end
            end
            local here, seen, matches = F.root(), {}, {}
            for _, e in ipairs(appearances and list(P.join(here, 'profiles')) or {}) do
                local okP, other = pcall(loadJson, P.join(here, 'profiles', e.name, 'profile.json'))
                if e.dir and okP and type(other) == 'table' and tonumber(other.clientVersion) == client
                    and type(other.clientVersionString) == 'string' and type(other.assetPath) == 'string'
                    and isFile(P.join(here, (other.assetPath:gsub('^/+', '')), appearances)) and not seen[other.clientVersionString] then
                    seen[other.clientVersionString] = true
                    matches[#matches + 1] = other.clientVersionString
                end
            end
            if #matches == 1 then
                oset(values, 'clientVersionString', matches[1])
                result.warnings[#result.warnings + 1] = 'Build ' .. matches[1] .. ' taken from an installed server with the same assets.'
            end
        end
        -- The client sends the content of assets.json.sha256 in the game login
        -- packet, and some servers check it (Gunzodus keeps its own build
        -- number there, "42196", and answers "outdated client" otherwise).
        -- The server's own value is kept and installed with the assets.
        for _, dir in ipairs({ root, found.candidates[1] and P.parent(found.candidates[1].path) or root, found.candidates[1] and found.candidates[1].path }) do
            local sidecar = P.join(dir, 'assets.json.sha256')
            if isFile(sidecar) and not linked(sidecar) and size(sidecar) <= 256 then
                local ident = trim(readText(sidecar, 256))
                if ident:match('^[%w%-_.]+$') then oset(values, 'assetIdentifier', ident) break end
            end
        end
        if result.layout == 'cipsoft-qt' then
            -- CipSoft-style login: account name in "email", plus the build
            -- the server checks ("outdated client" otherwise).
            oset(values, 'loginType', 'http-json')
            oset(values, 'loginAccountField', 'email')
        end
        if launcher then
            oset(values, 'transport', launcher.transport)
            oset(values, 'gamePort', launcher.gamePort)
            oset(values, 'gameHost', 'proxy')
            oset(values, 'gameHostPolicy', 'profile-override')
        end
        if observed then
            local h = F.odict({})
            for _, k in ipairs({ 'clientOs', 'protocolVersion', 'clientVersion', 'versionStringLength', 'versionPrefix' }) do oset(h, k, observed.headers[1][k]) end
            oset(h, 'sourceSha256', observed.sourceSha256)
            local matches = {}
            for v in pairs(fullVersions) do
                if startsWith(v, h.versionPrefix) and #v == h.versionStringLength then matches[#matches + 1] = v end
            end
            table.sort(matches)
            if #matches ~= 1 then
                result.blockers[#result.blockers + 1] = 'Relay handshake needs the exact observed build string; run source client and enable runtime metadata detection.'
            else
                oset(values, 'clientVersionString', matches[1])
                oset(values, 'clientOs', h.clientOs)
                oset(values, 'handshakeEvidence', h)
                oset(values, 'transport', observed.transport)
                oset(values, 'gameHost', 'proxy')
                oset(values, 'gameHostPolicy', 'profile-override')
            end
        end
        result.values = values
    end
    if #result.blockers == 0 then result.status = 'detected-live-test-required' end
    if F.addFindings then F.addFindings(result) end
    return result
end

F.skippedExe = skippedExe

-- ------------------------------------------------------------ audit
local function checked(root, relative)
    relative = tostring(relative):gsub('\\', '/')
    if relative == '' or startsWith(relative, '/') or relative:match('^%a:') then fail('Niedozwolona sciezka zasobu: ' .. relative) end
    for part in relative:gmatch('[^/]+') do
        if part == '..' or part == '.' then fail('Niedozwolona sciezka zasobu: ' .. relative) end
    end
    local item = root
    for part in relative:gmatch('[^/]+') do
        item = P.join(item, part)
        if linked(item) then fail('Dowiazanie/junction nie jest zasobem: ' .. item) end
    end
    return item
end
F.checked = checked

local function hasPrefix(text, prefixes)
    for _, p in ipairs(prefixes) do if startsWith(text, p) then return true end end
    return false
end

local function catalog(root, name, files, errors, types)
    local path = checked(root, name)
    local rows = loadJson(path)
    if type(rows) ~= 'table' or #rows == 0 then fail(name .. ': oczekiwana niepusta lista wpisow.') end
    files[name] = { path = path, sha256 = sha(path), size = size(path) }
    local seen = {}
    for index, row in ipairs(rows) do
        if index % 50 == 0 then progress('Kontrola ' .. name, index, #rows) end
        yield()
        if type(row) ~= 'table' or type(row.file) ~= 'string' then
            errors[#errors + 1] = name .. ': wpis bez nazwy pliku.'
        else
            local ref = row.file:gsub('\\', '/')
            if seen[ref:lower()] then errors[#errors + 1] = name .. ': powtorzony plik ' .. ref end
            seen[ref:lower()] = true
            types[lower(row.type)] = true
            local target = checked(root, ref)
            local ext = P.suffix(target)
            local allowed = DATA_EXT[ext] or (ext == '.lzma' and DATA_EXT[P.suffix(P.stem(target))])
            if not allowed then
                errors[#errors + 1] = name .. ': niedozwolony typ zasobu ' .. ref
            elseif not isFile(target) or size(target) == 0 then
                errors[#errors + 1] = name .. ': brak/pusty plik ' .. ref
            else
                local digest = sha(target)
                if row.sha256 and lower(row.sha256) ~= digest then errors[#errors + 1] = name .. ': SHA256 niezgodny dla ' .. ref end
                files[ref] = { path = target, sha256 = digest, size = size(target) }
            end
        end
    end
end

function F.inspectAssets(folder, version)
    local root = P.norm(g_forge.absolute(folder))
    if not isDir(root) or linked(root) then fail('Brak zwyklego katalogu danych.') end
    local files, sounds, errors, warnings = {}, {}, {}, {}
    local evidence = F.detectVersions(root)
    local versionsSeen = {}
    for _, e in ipairs(evidence) do versionsSeen[e.version] = true end
    local others = {}
    for v in pairs(versionsSeen) do if v ~= version then others[#others + 1] = v end end
    if #others > 0 then
        local all = {}
        for v in pairs(versionsSeen) do all[#all + 1] = v end
        table.sort(all)
        errors[#errors + 1] = string.format("Konflikt wersji: wybrano %d, dowody w plikach: [%s].", version, table.concat(all, ', '))
    end
    if not next(versionsSeen) then warnings[#warnings + 1] = 'Brak niezaleznego dowodu wersji; numer podany przez uzytkownika wymaga testu.' end
    local fmt = isFile(P.join(root, 'catalog-content.json')) and 'protobuf-catalog' or 'legacy-dat-spr'
    if (version >= 1281) ~= (fmt == 'protobuf-catalog') then errors[#errors + 1] = 'Format danych nie odpowiada rodzinie wybranej wersji klienta.' end
    local verified = 0
    local manifestMissing = 0
    local ok, err = pcall(function()
        if fmt == 'protobuf-catalog' then
            local types = {}
            catalog(root, 'catalog-content.json', files, errors, types)
            if version >= 1500 then
                for _, required in ipairs({ 'appearances', 'sprite' }) do
                    if not types[required] then errors[#errors + 1] = "Katalog nie zawiera typu '" .. required .. "'." end
                end
            end
        else
            for _, name in ipairs({ 'Tibia.dat', 'Tibia.spr' }) do
                local matches = {}
                for _, e in ipairs(list(root)) do if e.name:lower() == name:lower() then matches[#matches + 1] = e end end
                if #matches ~= 1 or matches[1].link or not matches[1].file or matches[1].size == 0 then
                    errors[#errors + 1] = 'Brak/pusty ' .. name .. '.'
                else
                    local p = P.join(root, matches[1].name)
                    files[name] = { path = p, sha256 = sha(p), size = size(p) }
                end
            end
        end
        local manifest
        for _, m in ipairs({ P.join(root, 'assets.json'), P.join(P.parent(root), 'assets.json') }) do
            if isFile(m) then manifest = m break end
        end
        local rows
        if manifest then
            if linked(manifest) then fail('Manifest jest dowiazaniem.') end
            rows = loadJson(manifest).files
            if type(rows) ~= 'table' then fail('assets.json: brak listy files.') end
            local manifestNames = {}
            for _, row in ipairs(rows) do
                local raw = tostring(row.localfile or ''):gsub('\\', '/')
                if raw == '' then fail('assets.json: wpis bez localfile.') end
                checked(P.parent(manifest), raw)
                if startsWith(raw, 'assets/') then
                    local relative = raw:sub(8)
                    if manifestNames[relative:lower()] then fail('Powtorzony wpis manifestu: ' .. relative) end
                    manifestNames[relative:lower()] = true
                    -- In the manifest but neither in the local catalog nor on
                    -- disk: the server is newer than this client folder.
                    if not files[relative] and not relative:lower():match('^catalog%-') and not isFile(P.join(P.parent(manifest), raw)) then
                        manifestMissing = manifestMissing + 1
                    end
                    if files[relative] then
                        -- Same rule as OTC Studio: a file kept packed on disk
                        -- (unpack = false, or still .lzma) has the packed hash.
                        local packed = row.unpack == false or relative:lower():match('%.lzma$') ~= nil
                        local expected = lower((packed and row.packedhash or row.unpackedhash) or row.sha256 or '')
                        if not expected:match('^' .. string.rep('[0-9a-f]', 64) .. '$') then
                            errors[#errors + 1] = 'Brak poprawnego SHA256 w manifeście: ' .. relative
                        elseif expected ~= files[relative].sha256 then
                            errors[#errors + 1] = 'Manifest SHA256 niezgodny: ' .. relative
                        else
                            verified = verified + 1
                        end
                        local expectedSize = (packed and row.packedsize) or (not packed and row.unpackedsize) or nil
                        if expectedSize ~= nil and tonumber(expectedSize) ~= files[relative].size then
                            errors[#errors + 1] = 'Rozmiar niezgodny z manifestem: ' .. relative
                        end
                    end
                end
            end
            local uncovered = 0
            for name in pairs(files) do
                if name ~= 'catalog-content.json' and not manifestNames[name:lower()] then uncovered = uncovered + 1 end
            end
            if uncovered > 0 then
                warnings[#warnings + 1] = 'Manifest nie potwierdza ' .. uncovered .. ' plikow katalogu (np. customowe zasoby OTS). Sprawdzono ich kompletność i SHA256 kopii, nie autentycznosc.'
            end
            files['assets.json'] = { path = manifest, sha256 = sha(manifest), size = size(manifest) }
            local sidecar = P.join(P.parent(manifest), 'assets.json.sha256')
            if isFile(sidecar) then
                if linked(sidecar) then fail('SHA256 manifestu jest dowiazaniem.') end
                local expected = lower((trim(readText(sidecar, 4096)):match('^(%S+)')) or '')
                if expected ~= files['assets.json'].sha256 then errors[#errors + 1] = 'assets.json.sha256 nie pasuje do manifestu.' end
                files['assets.json.sha256'] = { path = sidecar, sha256 = sha(sidecar), size = size(sidecar) }
            end
        else
            warnings[#warnings + 1] = 'Brak manifestu SHA256 producenta; sprawdzona kompletnosc i wierna kopia, nie autentycznosc zrodla.'
        end
        local soundRoot = P.join(P.parent(root), 'sounds')
        if P.name(P.parent(root)) == 'things' then soundRoot = P.join(P.parent(P.parent(root)), 'sounds', P.name(root)) end
        if isFile(P.join(soundRoot, 'catalog-sound.json')) then
            if linked(soundRoot) then fail('Katalog dzwiekow jest dowiazaniem.') end
            catalog(soundRoot, 'catalog-sound.json', sounds, errors, {})
            for _, e in ipairs(list(soundRoot)) do
                local ext = P.suffix(e.name)
                if e.file and (ext == '.ogg' or ext == '.wav' or ext == '.mp3') and not sounds[e.name] then
                    local p = checked(soundRoot, e.name)
                    sounds[e.name] = { path = p, sha256 = sha(p), size = size(p) }
                end
            end
            if rows then
                for _, row in ipairs(rows) do
                    local ref = tostring(row.localfile or ''):gsub('\\', '/')
                    if startsWith(ref, 'sounds/') and sounds[ref:sub(8)] then
                        local info = sounds[ref:sub(8)]
                        local packed = row.unpack == false or ref:lower():match('%.lzma$') ~= nil
                        local expected = lower((packed and row.packedhash or row.unpackedhash) or row.sha256 or '')
                        if expected ~= info.sha256 then errors[#errors + 1] = 'Manifest SHA256 niezgodny/brakujacy: ' .. ref end
                        local s = (packed and row.packedsize) or (not packed and row.unpackedsize) or nil
                        if s ~= nil and tonumber(s) ~= info.size then errors[#errors + 1] = 'Rozmiar niezgodny z manifestem: ' .. ref end
                    end
                end
            end
        else
            warnings[#warnings + 1] = 'Brak katalogu dzwiekow; dzwieki serwera nie zostana zaimportowane.'
        end
    end)
    if not ok then errors[#errors + 1] = type(err) == 'table' and err.message or tostring(err) end
    progress('Kontrola danych zakonczona', 1, 1)
    return { format = fmt, versionEvidence = evidence, files = files, sounds = sounds, errors = errors, warnings = warnings, manifestVerifiedFiles = verified, manifestMissing = manifestMissing }
end

function F.protocolHints(assets)
    local base = P.parent(assets)
    local declarations, features, opcodes = {}, {}, {}
    for _, path in ipairs({ P.join(base, 'init.lua'), P.join(base, 'modules/game_features/features.lua'), P.join(base, 'profile.json') }) do
        if isFile(path) and not linked(path) and size(path) <= 2000000 then
            pcall(function()
                if P.suffix(path) == '.json' then
                    local obj = loadJson(path)
                    for _, key in ipairs({ 'clientVersion', 'protocolVersion' }) do
                        if obj[key] ~= nil then declarations[#declarations + 1] = { kind = key, version = F.versionNumber(obj[key]), source = path } end
                    end
                else
                    local text = readText(path):gsub('%-%-%[%[.-%]%]', ''):gsub('%-%-[^\n]*', '')
                    for _, pair in ipairs({ { 'clientVersion', 'ClientVersion' }, { 'protocolVersion', 'ProtocolVersion' } }) do
                        for number in text:gmatch('g_game%s*%.%s*set' .. pair[2] .. '%s*%(%s*(%d+)%s*%)') do
                            declarations[#declarations + 1] = { kind = pair[1], version = F.versionNumber(number), source = path }
                        end
                    end
                    for name in text:gmatch('g_game%s*%.%s*enableFeature%s*%(%s*(Game%w+)%s*%)') do features[name] = true end
                    for code in text:gmatch('registerExtendedOpcode%s*%(%s*(%d+)%s*,') do opcodes[tonumber(code)] = true end
                end
            end)
        end
    end
    local f, o = {}, {}
    for k in pairs(features) do f[#f + 1] = k end
    for k in pairs(opcodes) do o[#o + 1] = k end
    table.sort(f) table.sort(o)
    return { versionDeclarations = declarations, featureNamesForReview = F.array(f), extendedOpcodesForReview = F.array(o), executedForeignCode = false }
end

local function assetDirectory(kind, client, slug, values)
    local base = 'data/' .. kind .. '/' .. client
    if values.assetMode == 'shared-reference' then return base end
    return base .. '/' .. slug
end
F.assetDirectory = assetDirectory

-- RSA for the profile: from rsa.txt of the source data, the detected value,
-- the existing profile, or the host default.
local function sourceRsa(assets, values, old)
    if tostring(values.rsaMode or 'auto') == 'auto' then
        for _, path in ipairs({ P.join(assets, 'rsa.txt'), P.join(P.parent(assets), 'rsa.txt') }) do
            if isFile(path) then
                if linked(path) or size(path) > 4096 then fail('Niepoprawny plik klucza publicznego RSA.') end
                local mode, key = F.normalizeRsa(readText(path, 4096))
                if mode ~= 'auto' then return mode, key, path end
            end
        end
    end
    local requested = lower(values.rsaMode or 'auto')
    local mode, key, source = 'auto', '', 'form'
    local requestedKey = trim(values.rsaValue or '')
    if requested == 'custom' and requestedKey ~= '' then mode, key = F.normalizeRsa(requestedKey)
    else mode, key = F.normalizeRsa(requested) end
    old = old or {}
    if mode == 'auto' and old.rsaMode then
        local oldMode, oldKey = lower(old.rsaMode), trim(old.rsaValue or '')
        if oldMode == 'custom' and oldKey ~= '' then mode, key = F.normalizeRsa(oldKey) else mode, key = F.normalizeRsa(oldMode) end
        source = 'existing-profile'
    end
    if mode == 'auto' then
        local host = lower(values.host):gsub('%.$', '')
        mode = (host == 'tibia.com' or host:match('%.tibia%.com$')) and 'cipsoft' or 'otserv'
        source = 'host-default'
    end
    return mode, key, source
end

local function engineStatus(root, exe, host, client, protocol)
    local result = F.odict({ { 'status', 'unverified' }, { 'adapter', nil }, { 'liveVerified', false }, { 'note', 'Dane plikowe nie dowodza zgodnosci protokolu. Potrzebny test gry i logow.' } })
    if exe and exe ~= '' then
        local path = (exe:match('^%a:[/\\]') or exe:sub(1, 1) == '/') and exe or P.join(root, exe)
        if not isFile(path) or P.suffix(path) ~= '.exe' or linked(path) then fail('Wybierz plik EXE klienta wewnatrz katalogu OTC.') end
        local digest = sha(path)
        oset(result, 'exe', P.norm(path):gsub('/', '\\'))
        oset(result, 'sha256', digest)
        oset(result, 'knownBuild', KNOWN_ENGINES[digest])
        if KNOWN_ENGINES[digest] then result.status = 'known-build-unverified-server' end
    end
    return result
end

local function fingerprint(report, values)
    local stable = {}
    for k, v in pairs(report) do if k ~= 'createdUtc' and k ~= 'fingerprint' then stable[k] = v end end
    local plain = {}
    for k, v in pairs(values) do plain[k] = v end
    return g_forge.sha256(F.encode({ stable, plain }))
end

function F.publicReport(report)
    local result = {}
    for k, v in pairs(report) do result[k] = v end
    local data = {}
    for k, v in pairs(report.data) do data[k] = v end
    for _, group in ipairs({ 'files', 'sounds' }) do
        local entries = data[group] or {}
        data[group] = nil
        local count, bytes = 0, 0
        for _, info in pairs(entries) do count = count + 1 bytes = bytes + (info.size or 0) end
        data[group .. 'Count'] = count
        data[group .. 'Bytes'] = bytes
    end
    result.data = data
    return result
end

function F.root()
    return P.norm(g_resources.getWorkDir())
end

function F.audit(root, assets, values, exe)
    local protocol = F.versionNumber(values.protocolVersion or '')
    local client = F.versionNumber(values.clientVersion or '')
    local host = lower(values.host):gsub('%.$', '')
    local slug = F.safeSlug(tostring(values.id or values.name or ''))
    local existingPath = checked(root, 'profiles/' .. slug .. '/profile.json')
    local existing = isFile(existingPath) and loadJson(existingPath) or {}
    local matchingOld = lower(existing.host):gsub('%.$', '') == host and existing or {}
    local data = F.inspectAssets(assets, client)
    local hints = F.protocolHints(assets)
    local errors = data.errors
    for _, e in ipairs(hints.versionDeclarations) do
        local expected = e.kind == 'clientVersion' and client or protocol
        if e.version ~= expected then
            errors[#errors + 1] = string.format('Konflikt %s: %d w %s, wybrano %d.', e.kind, e.version, e.source, expected)
        end
    end
    if host == '' or host:find('[/@:%s]') then errors[#errors + 1] = 'Podaj sama nazwe hosta serwera, bez URL i danych logowania.' end
    if (values.loginType or 'http-json') ~= 'classic' then
        local u = urlParts(values.loginUrl)
        if not u or (u.scheme ~= 'http' and u.scheme ~= 'https') or u.host == '' or u.netloc:find('@', 1, true) or tostring(values.loginUrl):find('[?#]') then
            errors[#errors + 1] = 'Niepoprawny login URL; nie podawaj hasel ani tokenow w adresie.'
        end
    end
    for _, kv in ipairs({ { 'loginPort', 443 }, { 'gamePort', 7172 } }) do
        local v = tonumber(values[kv[1]] or kv[2])
        if not v or v < 1 or v > 65535 then errors[#errors + 1] = 'Niepoprawny ' .. kv[1] .. '.' end
    end
    local versionId = string.format('%d.%02d', math.floor(client / 100), client % 100)
    if protocol ~= client then versionId = versionId .. '-p' .. protocol end
    local descriptor = P.join(root, 'versions', versionId .. '.json')
    if isFile(descriptor) then
        local ok, version = pcall(loadJson, descriptor)
        if ok then
            if tonumber(version.clientVersion or 0) ~= client or tonumber(version.protocolVersion or 0) ~= protocol then
                errors[#errors + 1] = 'Istniejacy deskryptor wersji ma inna wersje klienta/protokolu. Wymaga osobnego audytu.'
            end
            for _, pattern in ipairs(version.requiredAssets or {}) do
                local lp = '^' .. pattern:gsub('[%^%$%(%)%%%.%[%]%+%-]', '%%%0'):gsub('%*', '.*'):gsub('%?', '.') .. '$'
                local present = false
                for name in pairs(data.files) do if name:match(lp) then present = true end end
                if not present then errors[#errors + 1] = 'Deskryptor silnika wymaga brakujacego zasobu: ' .. pattern end
            end
        end
    end
    local engine = engineStatus(root, exe, host, client, protocol)
    oset(engine, 'testedProtocolVersions', F.array())
    oset(engine, 'requestedProtocolTested', false)
    local warnings = data.warnings
    if client ~= protocol then warnings[#warnings + 1] = 'Wersja klienta rozni sie od protokolu. Upewnij sie, ze to potwierdzona konfiguracja serwera.' end
    if not engine.adapter then warnings[#warnings + 1] = 'Brak potwierdzonego adaptera dla tego hosta/protokolu. Nie kopiuje wyjatkow Vantorii.' end

    local conflicts = {}
    for _, pair in ipairs({ { 'things', data.files }, { 'sounds', data.sounds } }) do
        local kind, group = pair[1], pair[2]
        local relativeRoot = assetDirectory(kind, client, slug, values)
        local dest = P.join(root, relativeRoot)
        if isDir(dest) then
            checked(root, relativeRoot)
            local index = 0
            for name, info in pairs(group) do
                index = index + 1
                if index % 50 == 0 then progress('Porownanie ' .. kind, index) end
                yield()
                local p = checked(dest, name)
                if isFile(p) and sha(p) ~= info.sha256 then conflicts[#conflicts + 1] = relativeRoot .. '/' .. name end
            end
            local queue = { '' }
            local qi = 1
            while qi <= #queue do
                local rel = queue[qi]
                qi = qi + 1
                for _, e in ipairs(list(rel == '' and dest or P.join(dest, rel))) do
                    local r = rel == '' and e.name or (rel .. '/' .. e.name)
                    if e.link then fail('Docelowe dane zawieraja junction/dowiazanie.') end
                    if e.dir then queue[#queue + 1] = r
                    elseif not group[r] and r ~= 'rsa.txt' and r ~= 'client-version.txt' and r ~= 'assets.json.sha256' then
                        conflicts[#conflicts + 1] = relativeRoot .. '/' .. r .. ' (nie ma w nowym zestawie)'
                    end
                end
            end
        end
    end
    local mode, rsa, rsaSource = sourceRsa(assets, values, matchingOld)
    if rsaSource == 'host-default' then warnings[#warnings + 1] = 'RSA wybrano z domyslnej reguly hosta, nie z dowodu w kliencie zrodlowym. Potwierdz RSA przed testem logowania.' end
    local assetRoot = assetDirectory('things', client, slug, values)
    local rsaDest = P.join(root, assetRoot, 'rsa.txt')
    local rsaValue = (mode == 'custom' and rsa or mode) .. '\n'
    if isFile(rsaDest) and trim(readText(rsaDest, 4096)) ~= trim(rsaValue) then conflicts[#conflicts + 1] = assetRoot .. '/rsa.txt' end
    local affected = {}
    for _, e in ipairs(list(P.join(root, 'profiles'))) do
        local p = P.join(root, 'profiles', e.name, 'profile.json')
        if e.dir and isFile(p) then
            local ok, obj = pcall(loadJson, p)
            if ok and tostring(obj.assetPath or ''):gsub('^/+', ''):gsub('/+$', '') == assetRoot and e.name ~= slug then affected[#affected + 1] = e.name end
        end
    end
    local report = {
        schemaVersion = SCHEMA, createdUtc = utcNow(), root = root, source = P.norm(g_forge.absolute(assets)), profile = slug,
        assetDirectory = assetRoot, clientVersion = client, protocolVersion = protocol, versionProfile = versionId,
        status = #errors > 0 and 'blocked' or 'files-ready-live-test-required', engine = engine, conflicts = conflicts,
        affectedProfiles = affected, data = data, sourceProtocolHints = hints,
        rsa = { mode = mode, sha256 = g_forge.sha256(rsaValue), source = rsaSource },
        existingProfileSha256 = isFile(existingPath) and sha(existingPath) or nil,
        strictManifestSha256 = true, allowRawFallbackHashMismatch = false, liveVerified = false,
        sourceIntegrity = values.sourceIntegrity,
    }
    report.rsaMode, report.rsaKey = mode, rsa
    report.fingerprint = fingerprint(report, values)
    return report
end

-- ------------------------------------------------------------ snapshot (accepted local modifications)
function F.snapshotNeeded(report, accept)
    local data = report.data
    local hasManifest = data.files['assets.json'] ~= nil
    if hasManifest and not accept then return false end
    if #data.errors == 0 then return false end
    for _, e in ipairs(data.errors) do
        if e ~= MISSING_MANIFEST and not (accept and e == STALE_SIDECAR) and not hasPrefix(e, MISMATCH_PREFIXES) then return false end
    end
    return true
end

function F.createSnapshot(report, destination)
    local data = report.data
    local rows = {}
    for _, pair in ipairs({ { 'files', 'assets' }, { 'sounds', 'sounds' } }) do
        local targetRoot = P.join(destination, pair[2])
        g_forge.makeDirs(targetRoot)
        local count, total = 0, 0
        for _ in pairs(data[pair[1]]) do total = total + 1 end
        for relative, info in pairs(data[pair[1]]) do
            if relative ~= 'assets.json' and relative ~= 'assets.json.sha256' then
                count = count + 1
                if count % 10 == 0 then progress('Kopia lokalna ' .. pair[2], count, total) end
                yield()
                if linked(info.path) or not isFile(info.path) then fail('Snapshot input is no longer a regular file: ' .. relative) end
                local target = checked(targetRoot, relative)
                if not g_forge.copyFile(info.path, target) then fail('Kopiowanie nie powiodlo sie: ' .. relative .. ' (' .. g_forge.lastError() .. ')') end
                if size(target) ~= info.size or sha(target) ~= info.sha256 then fail('Source changed since the audit: ' .. relative) end
                rows[#rows + 1] = F.odict({ { 'localfile', pair[2] .. '/' .. relative }, { 'unpack', false }, { 'packedhash', info.sha256 },
                    { 'unpackedhash', info.sha256 }, { 'packedsize', info.size }, { 'unpackedsize', info.size } })
            end
        end
    end
    table.sort(rows, function(a, b) return a.localfile < b.localfile end)
    local accepted = {}
    for _, e in ipairs(data.errors) do if hasPrefix(e, MISMATCH_PREFIXES) then accepted[#accepted + 1] = e end end
    local provenance = F.odict({
        { 'mode', 'modified-local-snapshot' }, { 'source', report.source }, { 'upstreamAuthenticityVerified', false },
        { 'originalManifestSha256', data.files['assets.json'] and data.files['assets.json'].sha256 or nil },
        { 'acceptedLocalDifferences', F.array(accepted) }, { 'snapshotFiles', #rows },
    })
    local manifest = P.join(destination, 'assets.json')
    writeJson(manifest, F.odict({ { 'files', F.array(rows) }, { 'sourceIntegrity', provenance } }))
    local digest = sha(manifest)
    g_forge.writeFile(P.join(destination, 'assets.json.sha256'), digest .. '\n')
    oset(provenance, 'snapshotManifestSha256', digest)
    g_forge.writeFile(P.join(destination, 'client-version.txt'), tostring(report.clientVersion))
    return P.join(destination, 'assets'), provenance
end

-- ------------------------------------------------------------ validation (as the client loads a profile)
function F.validateProfile(root, slug)
    local errors, warnings = {}, {}
    local ok, err = pcall(function()
        slug = F.safeSlug(slug)
        local profile = loadJson(P.join(root, 'profiles', slug, 'profile.json'))
        if tonumber(profile.schemaVersion or 0) ~= SCHEMA then errors[#errors + 1] = 'Nieobslugiwana schemaVersion.' end
        if profile.id ~= slug then errors[#errors + 1] = 'Pole id nie zgadza sie z nazwa katalogu.' end
        for _, field in ipairs({ 'host', 'loginType', 'versionProfile', 'assetPath' }) do
            if not profile[field] or profile[field] == '' then errors[#errors + 1] = 'Brak wymaganego pola: ' .. field .. '.' end
        end
        local lt = profile.loginType
        if lt ~= 'http-native' and lt ~= 'classic' and lt ~= 'http-json' then errors[#errors + 1] = 'Nieprawidlowy loginType.' end
        for _, field in ipairs({ 'loginPort', 'gamePort' }) do
            local v = tonumber(profile[field] or 0)
            if not v or v < 1 or v > 65535 then errors[#errors + 1] = field .. ' musi byc portem 1-65535.' end
        end
        for _, field in ipairs({ 'clientVersion', 'protocolVersion' }) do
            local v = tonumber(profile[field] or 0)
            if not v or v < 740 then errors[#errors + 1] = 'Nieprawidlowe ' .. field .. '.' end
        end
        local versionPath = P.join(root, 'versions', tostring(profile.versionProfile or '') .. '.json')
        local version = {}
        if isFile(versionPath) then version = loadJson(versionPath) else errors[#errors + 1] = 'Profil wersji: brak ' .. versionPath end
        if lt ~= 'classic' and profile.loginUrl and profile.loginUrl ~= '' then
            local u = urlParts(profile.loginUrl)
            if not u or (u.scheme ~= 'http' and u.scheme ~= 'https') or u.host == '' then errors[#errors + 1] = 'loginUrl nie jest poprawnym URL HTTP/HTTPS.' end
        end
        local assetPath = P.join(root, (tostring(profile.assetPath or ''):gsub('^/+', '')))
        if not isDir(assetPath) then
            errors[#errors + 1] = 'Brak katalogu assetow: ' .. assetPath
        else
            local names = {}
            for _, e in ipairs(list(assetPath)) do if e.file then names[#names + 1] = e.name end end
            for _, pattern in ipairs(version.requiredAssets or {}) do
                local lp = '^' .. pattern:gsub('[%^%$%(%)%%%.%[%]%+%-]', '%%%0'):gsub('%*', '.*'):gsub('%?', '.') .. '$'
                local present = false
                for _, n in ipairs(names) do if n:match(lp) then present = true end end
                if not present then errors[#errors + 1] = 'Brak wymaganego assetu: ' .. pattern end
            end
        end
        if profile.modules and #profile.modules > 0 then warnings[#warnings + 1] = 'Profil laduje dodatkowe moduly; sprawdz ich pochodzenie i kod.' end
        local rsaMode = lower(profile.rsaMode)
        if rsaMode ~= '' then
            if rsaMode ~= 'custom' and not RSA_MODES[rsaMode] or rsaMode == 'auto' then errors[#errors + 1] = 'Nieprawidlowy rsaMode.' end
            local rsaPath = P.join(assetPath, 'rsa.txt')
            if not isFile(rsaPath) then
                errors[#errors + 1] = 'Brak pliku RSA: ' .. rsaPath
            else
                local okr, fileMode, fileKey = pcall(F.normalizeRsa, readText(rsaPath, 4096))
                if rsaMode == 'custom' then
                    if not okr or fileMode ~= 'custom' or fileKey == '' then errors[#errors + 1] = 'Profil custom RSA nie zawiera prawidlowego klucza publicznego.' end
                elseif not okr or fileMode ~= rsaMode then
                    errors[#errors + 1] = 'rsaMode nie zgadza sie z zawartoscia rsa.txt.'
                end
            end
        else
            warnings[#warnings + 1] = 'Profil nie deklaruje rsaMode; OTC uzyje zgodnosci wstecznej.'
        end
    end)
    if not ok then errors[#errors + 1] = type(err) == 'table' and err.message or tostring(err) end
    return { valid = #errors == 0, errors = errors, warnings = warnings, profile = slug }
end

-- ------------------------------------------------------------ install (transaction with backups)
local TARGET_RE = {
    '^data/things/%d+$', '^data/things/%d+/[a-z0-9][a-z0-9._-]*$', '^data/sounds/%d+$', '^data/sounds/%d+/[a-z0-9][a-z0-9._-]*$',
    '^versions/%d+%.%d%d%.json$', '^versions/%d+%.%d%d%-p%d+%.json$', '^profiles/[a-z0-9._-]+/profile%.json$', '^profiles/[a-z0-9._-]+/sync%-plan%.json$',
}
local function allowedTarget(relative)
    for _, p in ipairs(TARGET_RE) do if relative:match(p) then return true end end
    return false
end

-- Other client windows of this folder (this one is allowed: it is on the start screen).
function F.otherClients(root)
    local found = {}
    for _, row in ipairs(g_forge.listProcesses() or {}) do
        local pid, image = row:match('^(%d+)|(.*)$')
        pid = tonumber(pid)
        if pid and pid ~= g_forge.currentPid() and P.same(P.parent(image), root) and not lower(P.name(image)):find('studio', 1, true) then
            found[#found + 1] = P.name(image)
        end
    end
    return found
end

function F.recoverTransaction(root, transaction)
    local journalPath = checked(transaction, 'transaction.json')
    local journal = loadJson(journalPath)
    if not P.same(journal.root, root) then fail('Kopia pochodzi z innego klienta.') end
    if journal.state == 'rolled-back' then return journal end
    for i = #journal.entries, 1, -1 do
        local entry = journal.entries[i]
        local relative = entry.relative
        if not allowedTarget(relative) then fail('Niedozwolony cel w dzienniku transakcji.') end
        local target = checked(root, relative)
        local backup = checked(P.join(transaction, 'original'), relative)
        local staged = checked(P.join(transaction, 'staging'), relative)
        local exists = isFile(target) or isDir(target)
        local hasBackup = isFile(backup) or isDir(backup)
        local changed = hasBackup or not entry.hadOriginal or not (isFile(staged) or isDir(staged))
        if changed and exists and (hasBackup or not entry.hadOriginal) then
            local displaced = checked(P.join(transaction, 'replaced-on-rollback'), relative)
            if isFile(displaced) or isDir(displaced) then displaced = displaced .. '-' .. uuid():sub(1, 8) end
            if not g_forge.moveFile(target, displaced) then fail('Nie mozna cofnac: ' .. relative .. ' (' .. g_forge.lastError() .. ')') end
        end
        if hasBackup then
            if not g_forge.moveFile(backup, target) then fail('Nie mozna przywrocic: ' .. relative .. ' (' .. g_forge.lastError() .. ')') end
        end
    end
    journal.state = 'rolled-back'
    writeJson(journalPath, journal)
    return journal
end

-- A fresh client has no profiles/ and versions/ yet (the package does not
-- ship them): the first added server creates them. Only in a real client
-- folder, never in some other directory.
function F.ensureFolders(root)
    for _, name in ipairs({ 'profiles', 'versions' }) do
        local path = P.join(root, name)
        if not isDir(path) then
            if not isFile(P.join(root, 'init.lua')) or not isDir(P.join(root, 'modules')) or not isDir(P.join(root, 'data')) then
                fail('To nie jest katalog klienta (brak init.lua, modules lub data): ' .. root)
            end
            g_forge.makeDirs(checked(root, name))
            if not isDir(path) then fail('Nie mozna utworzyc folderu: ' .. path .. ' (' .. g_forge.lastError() .. ')') end
        end
    end
end

function F.install(root, assets, values, exe, expectedFingerprint, update, replaceShared)
    F.ensureFolders(root)
    local others = F.otherClients(root)
    if #others > 0 then fail('Najpierw zamknij inne okna klienta: ' .. table.concat(others, ', ')) end
    local backupRoot = checked(root, 'sync-backups')
    g_forge.makeDirs(backupRoot)
    for _, e in ipairs(list(backupRoot)) do
        local journal = P.join(backupRoot, e.name, 'transaction.json')
        if e.dir and isFile(journal) then
            local ok, j = pcall(loadJson, journal)
            if ok and j.state ~= 'committed' and j.state ~= 'rolled-back' then
                fail('Niedokonczona transakcja: ' .. journal .. '. Najpierw przywroc kopie.')
            end
        end
    end
    local report = F.audit(root, assets, values, exe)
    if report.fingerprint ~= expectedFingerprint then fail('Dane zmienily sie po audycie. Wykonaj audyt ponownie.') end
    if #report.data.errors > 0 then
        local first = {}
        for i = 1, math.min(8, #report.data.errors) do first[i] = report.data.errors[i] end
        fail('Import zablokowany: ' .. table.concat(first, '; '))
    end
    if #report.conflicts > 0 and not replaceShared and (not update or values.assetMode == 'shared-reference') then
        fail('Wspoldzielone dane roznia sie. Wymagana zgoda na wymiane z kopia zapasowa.')
    end
    local client, slug = report.clientVersion, report.profile
    local profilePath = checked(root, 'profiles/' .. slug .. '/profile.json')
    if isFile(profilePath) and not update then fail("Profil '" .. slug .. "' juz istnieje; wybierz aktualizacje.") end
    if not exe or exe == '' then fail('Wybierz EXE do testu zgodnosci. Nie wybieram starego EXE automatycznie.') end

    local transaction = P.join(backupRoot, uuid())
    local stage = P.join(transaction, 'staging')
    g_forge.makeDirs(stage)
    local journal = F.odict({ { 'state', 'staging' }, { 'createdUtc', utcNow() }, { 'root', root }, { 'entries', F.array() } })
    local journalPath = P.join(transaction, 'transaction.json')
    writeJson(journalPath, journal)
    local targets = {}
    local ok, err = pcall(function()
        for _, pair in ipairs({ { 'things', report.data.files }, { 'sounds', report.data.sounds } }) do
            local relative = assetDirectory(pair[1], client, slug, values)
            local stagingDir = checked(stage, relative)
            g_forge.makeDirs(stagingDir)
            local i, total = 0, 0
            for _ in pairs(pair[2]) do total = total + 1 end
            for name, info in pairs(pair[2]) do
                i = i + 1
                local dest = checked(stagingDir, name)
                if linked(info.path) then fail('Zrodlo stalo sie dowiazaniem po audycie.') end
                if not g_forge.copyFile(info.path, dest) then fail('Kopiowanie nie powiodlo sie: ' .. name .. ' (' .. g_forge.lastError() .. ')') end
                if sha(dest) ~= info.sha256 then fail('Plik zmienil sie podczas kopiowania: ' .. name) end
                if i % 10 == 0 or i == total then progress('Kopiowanie ' .. pair[1], i, total) end
                yield()
            end
            targets[#targets + 1] = relative
        end
        local prior = isFile(profilePath) and loadJson(profilePath) or {}
        local matchingPrior = lower(prior.host):gsub('%.$', '') == lower(values.host):gsub('%.$', '') and prior or {}
        local mode, rsa = sourceRsa(assets, values, matchingPrior)
        local rsaText = (mode == 'custom' and rsa or mode) .. '\n'
        if g_forge.sha256(rsaText) ~= report.rsa.sha256 then fail('RSA zmienilo sie podczas przygotowywania importu. Ponow audyt.') end
        local things = P.join(stage, assetDirectory('things', client, slug, values))
        g_forge.writeFile(P.join(things, 'rsa.txt'), rsaText)
        local fullVersions = {}
        for _, e in ipairs(report.data.versionEvidence) do
            if e.source ~= 'folder' and tostring(e.value):match('^%d+%.%d%d%.[%w%.%-]+$') then fullVersions[#fullVersions + 1] = e.value end
        end
        local explicit = tostring(values.clientVersionString or '')
        if explicit ~= '' then
            if not explicit:match('^%d+%.%d%d%.[%w%.%-]+$') or (F.versionNumber(explicit) ~= client and not F.validObservedVersion(values, explicit)) then
                fail('Full client version does not match the selected client version.')
            end
            table.insert(fullVersions, 1, explicit)
        end
        local clientVersionString = fullVersions[1] or ''
        if clientVersionString == '' then g_forge.writeFile(P.join(things, 'client-version.txt'), tostring(client) .. '\n') end
        if type(values.assetIdentifier) == 'string' and values.assetIdentifier ~= '' then
            g_forge.writeFile(P.join(things, 'assets.json.sha256'), values.assetIdentifier .. '\n')
        end
        local descriptorRel = 'versions/' .. report.versionProfile .. '.json'
        if not isFile(P.join(root, descriptorRel)) then
            writeJson(P.join(stage, descriptorRel), F.odict({
                { 'schemaVersion', SCHEMA }, { 'id', report.versionProfile }, { 'displayName', report.versionProfile },
                { 'clientVersion', client }, { 'protocolVersion', report.protocolVersion }, { 'assetFormat', report.data.format },
                { 'generated', true }, { 'features', F.odict({ { 'enable', F.array() }, { 'disable', F.array() } }) },
                { 'requiredAssets', F.array(client >= 1281 and { 'catalog-content.json' } or { 'Tibia.dat', 'Tibia.spr' }) },
            }))
            targets[#targets + 1] = descriptorRel
        end
        -- Profile: the existing one (update) or a new one, with the detected fields.
        local profile = F.odict({})
        local old = isFile(profilePath) and loadJson(profilePath) or {}
        local oldKeys = {}
        for k in pairs(old) do oldKeys[#oldKeys + 1] = k end
        table.sort(oldKeys)
        for _, k in ipairs(oldKeys) do oset(profile, k, old[k]) end
        for _, k in ipairs({ 'name', 'host', 'loginType', 'loginAccountField', 'loginUrl', 'loginPort', 'gamePort', 'gameHost', 'gameHostPolicy', 'clientOs', 'transport', 'handshakeEvidence' }) do
            if values[k] ~= nil then oset(profile, k, values[k]) end
        end
        if not profile.name then oset(profile, 'name', slug) end
        local base = {
            { 'schemaVersion', SCHEMA }, { 'id', slug }, { 'enabled', true }, { 'clientVersion', client },
            { 'protocolVersion', report.protocolVersion }, { 'versionProfile', report.versionProfile },
            { 'assetPath', '/' .. assetDirectory('things', client, slug, values) .. '/' },
            { 'soundPath', '/' .. assetDirectory('sounds', client, slug, values) .. '/' },
            { 'assetMode', values.assetMode == 'shared-reference' and 'shared-reference' or 'isolated' }, { 'rsaMode', mode },
        }
        for _, kv in ipairs(base) do oset(profile, kv[1], kv[2]) end
        if profile.loginType == nil then oset(profile, 'loginType', 'http-json') end
        if profile.loginPort == nil then oset(profile, 'loginPort', 443) end
        if profile.gamePort == nil then oset(profile, 'gamePort', 7172) end
        if profile.gameHostPolicy == nil then oset(profile, 'gameHostPolicy', 'login-response') end
        local features = profile.features or {}
        local merged = F.odict({ { 'enable', F.array() }, { 'disable', F.array() } })
        for _, k in ipairs({ 'enable', 'disable' }) do for _, f in ipairs(features[k] or {}) do table.insert(merged[k], f) end end
        if values.features then
            local enable, disable = values.features.enable or {}, values.features.disable or {}
            for _, rule in ipairs({ { 'enable', 'disable', enable }, { 'disable', 'enable', disable } }) do
                for _, flag in ipairs(rule[3]) do
                    if not tostring(flag):match('^Game%w+$') then fail('Invalid protocol feature identifier.') end
                    local keep = F.array()
                    for _, v in ipairs(merged[rule[2]]) do if v ~= flag then keep[#keep + 1] = v end end
                    merged[rule[2]] = keep
                    local present = false
                    for _, v in ipairs(merged[rule[1]]) do if v == flag then present = true end end
                    if not present then table.insert(merged[rule[1]], flag) end
                end
            end
        end
        oset(profile, 'features', merged)
        if profile.modules == nil then oset(profile, 'modules', F.array()) end
        if profile.opcodes == nil then oset(profile, 'opcodes', F.array()) end
        if values.sourceIntegrity then oset(profile, 'sourceIntegrity', values.sourceIntegrity) end
        if clientVersionString ~= '' then oset(profile, 'clientVersionString', clientVersionString) else profile.clientVersionString = nil end
        if profile.handshakeEvidence and not (F.validObservedVersion(profile, clientVersionString) and profile.handshakeEvidence.clientOs == profile.clientOs) then
            profile.handshakeEvidence = nil
        end
        if mode == 'custom' then oset(profile, 'rsaValue', rsa) else profile.rsaValue = nil end
        local profileRel = 'profiles/' .. slug .. '/profile.json'
        writeJson(P.join(stage, profileRel), profile)
        targets[#targets + 1] = profileRel
        local planRel = 'profiles/' .. slug .. '/sync-plan.json'
        local plan = F.publicReport(report)
        plan.rsaKey, plan.rsaMode = nil, nil
        writeJson(P.join(stage, planRel), plan)
        targets[#targets + 1] = planRel
        if isFile(profilePath) and sha(profilePath) ~= report.existingProfileSha256 then fail('Profil zmienil sie podczas kopiowania. Nie nadpisuje tych zmian.') end
        if #F.otherClients(root) > 0 then fail('Klient zostal uruchomiony podczas kopiowania. Zamknij gre i ponow import.') end

        journal.state = 'committing'
        for _, relative in ipairs(targets) do
            local target = checked(root, relative)
            local staged = checked(stage, relative)
            local backup = checked(P.join(transaction, 'original'), relative)
            local entry = F.odict({ { 'relative', relative }, { 'hadOriginal', isFile(target) or isDir(target) }, { 'phase', 'prepared' } })
            table.insert(journal.entries, entry)
            writeJson(journalPath, journal)
            if entry.hadOriginal then
                g_forge.makeDirs(P.parent(backup))
                if not g_forge.moveFile(target, backup) then fail('Nie mozna zrobic kopii: ' .. relative .. ' (' .. g_forge.lastError() .. ')') end
                entry.phase = 'backed-up'
                writeJson(journalPath, journal)
            end
            g_forge.makeDirs(P.parent(target))
            if not g_forge.moveFile(staged, target) then fail('Nie mozna zainstalowac: ' .. relative .. ' (' .. g_forge.lastError() .. ')') end
            entry.phase = 'installed'
            writeJson(journalPath, journal)
        end
        local validation = F.validateProfile(root, slug)
        if not validation.valid then fail('Walidacja po imporcie: ' .. table.concat(validation.errors, '; ')) end
        journal.state = 'committed'
        writeJson(journalPath, journal)
        report.validation = validation
    end)
    if not ok then
        pcall(F.recoverTransaction, root, transaction)
        error(err, 0)
    end
    return { profile = slug, validation = report.validation, backup = transaction, status = 'installed-live-test-required', engine = report.engine, liveVerified = false }
end

-- ------------------------------------------------------------ whole import
-- The same server added again (same login host, or the same client folder)
-- updates its existing profile instead of creating a second copy of it.
function F.existingProfileFor(root, values, source)
    if type(values) ~= 'table' then return nil end
    local host = lower(values.host):gsub('%.$', '')
    local folder = source and lower(P.norm(g_forge.absolute(source))) or ''
    local own = F.safeSlug(tostring(values.id or values.name or ''))
    if isFile(P.join(root, 'profiles', own, 'profile.json')) then return own end
    for _, e in ipairs(list(P.join(root, 'profiles'))) do
        local path = P.join(root, 'profiles', e.name, 'profile.json')
        if e.dir and isFile(path) then
            local ok, profile = pcall(loadJson, path)
            if ok and type(profile) == 'table' then
                local sameHost = host ~= '' and lower(profile.host):gsub('%.$', '') == host
                local src = type(profile.sourceIntegrity) == 'table' and tostring(profile.sourceIntegrity.source or '') or ''
                src = src ~= '' and lower(P.norm(src)):gsub('/assets$', '') or ''
                local sameFolder = folder ~= '' and src ~= '' and (src == folder or src == folder:gsub('/assets$', ''))
                if (sameHost or sameFolder) and tonumber(profile.clientVersion) == tonumber(values.clientVersion) then
                    return e.name
                end
            end
        end
    end
    return nil
end

function F.useExistingProfile(root, detection, source)
    if detection and detection.separateProfile then return detection end
    local slug = detection and detection.values and F.existingProfileFor(root, detection.values, source)
    if slug and slug ~= detection.values.id then
        oset(detection.values, 'id', slug)
        detection.warnings = detection.warnings or {}
        detection.warnings[#detection.warnings + 1] = "Ten serwer jest juz dodany: aktualizuje profil '" .. slug .. "' zamiast tworzyc kopie."
    end
    return detection
end

function F.importClient(root, source, exe, runtime, update, acceptLocal)
    local detection = F.useExistingProfile(root, F.detectClient(source, runtime), source)
    if #detection.blockers > 0 then return detection end
    local report = F.audit(root, detection.assets, detection.values, exe)
    if F.snapshotNeeded(report, acceptLocal) then
        detection.sourceAudit = F.publicReport(report)
        local staging = P.join(g_forge.tempDir(), 'forge-assets-snapshot-' .. uuid():sub(1, 8))
        local ok, err = pcall(function()
            local assets, integrity = F.createSnapshot(report, staging)
            detection.sourceIntegrity = integrity
            oset(detection.values, 'sourceIntegrity', integrity)
            detection.warnings[#detection.warnings + 1] = 'Local asset snapshot verified by SHA256; upstream authenticity is not claimed.'
            report = F.audit(root, assets, detection.values, exe)
            detection.audit = F.publicReport(report)
            if report.status == 'blocked' then
                detection.status = 'blocked'
                return
            end
            detection.installation = F.install(root, assets, detection.values, exe, report.fingerprint, update)
            detection.status = detection.installation.status
        end)
        g_forge.removeTree(staging)
        if not ok then error(err, 0) end
        return detection
    end
    detection.audit = F.publicReport(report)
    if report.status == 'blocked' then
        detection.status = 'blocked'
        return detection
    end
    detection.installation = F.install(root, detection.assets, detection.values, exe, report.fingerprint, update)
    detection.status = detection.installation.status
    return detection
end

-- Import blocked only because the client's files differ from the server's
-- manifest (server changed assets without updating assets.json): OTC Studio
-- then offers to use the local client copy, verified file by file by SHA256.
function F.localOnlyBlock(detection)
    local audit = detection and detection.audit
    local errors = audit and audit.data and audit.data.errors
    if detection.status ~= 'blocked' or type(errors) ~= 'table' or #errors == 0 then return false end
    for _, e in ipairs(errors) do
        if e ~= MISSING_MANIFEST and e ~= STALE_SIDECAR and not hasPrefix(e, MISMATCH_PREFIXES) then return false end
    end
    return true
end

-- Safe to use the local copy without asking: the only problems are
-- differences from assets.json (the local catalog itself passed every check:
-- all files present, non-empty, hashes as the catalog says) and the manifest
-- names no file this folder lacks (so the client is not mid-update).
function F.autoLocalCopy(detection)
    if not F.localOnlyBlock(detection) then return false end
    local data = detection.audit and detection.audit.data
    return type(data) == 'table' and (tonumber(data.manifestMissing) or 0) == 0
end

function F.manifestMissing(detection)
    local data = detection and detection.audit and detection.audit.data
    return type(data) == 'table' and tonumber(data.manifestMissing) or 0
end

-- Removes a server profile from the client. Nothing is deleted for good: the
-- profile folder and its own data/sound folders (assetMode isolated, not used
-- by another profile) move to profiles-deleted/<slug>_<date>/.
function F.deleteProfile(root, slug)
    slug = tostring(slug or '')
    if slug == '' or slug:find('[/\\]') or slug == '.' or slug == '..' then fail('Niedozwolona nazwa profilu: ' .. slug) end
    local profileDir = checked(root, 'profiles/' .. slug)
    if not isDir(profileDir) then fail('Nie ma profilu: ' .. slug) end
    local ok, profile = pcall(loadJson, P.join(profileDir, 'profile.json'))
    profile = ok and type(profile) == 'table' and profile or {}
    -- Paths still used by other profiles stay.
    local used = {}
    for _, e in ipairs(list(P.join(root, 'profiles'))) do
        if e.dir and e.name ~= slug then
            local okOther, other = pcall(loadJson, P.join(root, 'profiles', e.name, 'profile.json'))
            if okOther and type(other) == 'table' then
                for _, key in ipairs({ 'assetPath', 'soundPath' }) do
                    if type(other[key]) == 'string' then used[lower(other[key]):gsub('/+$', '')] = true end
                end
            end
        end
    end
    local dest = P.join(root, 'profiles-deleted', slug .. '_' .. os.date('%Y%m%d_%H%M%S'))
    local moved = {}
    local function move(from, name)
        if not g_forge.moveFile(from, P.join(dest, name)) then fail('Nie udalo sie przeniesc ' .. from .. ' (' .. g_forge.lastError() .. ')') end
        moved[#moved + 1] = from
    end
    move(profileDir, 'profile')
    for _, pair in ipairs({ { 'assetPath', 'things' }, { 'soundPath', 'sounds' } }) do
        local path = profile[pair[1]]
        if type(path) == 'string' then
            local rel = path:gsub('^/+', ''):gsub('/+$', '')
            local own = rel:match('^data/' .. pair[2] .. '/%d+/(.+)$')
            if own and lower(own) == lower(slug) and not used[lower('/' .. rel)] and not used[lower(path):gsub('/+$', '')] then
                local dir = checked(root, rel)
                if isDir(dir) then move(dir, pair[2]) end
            end
        end
    end
    return { moved = moved, destination = dest }
end

-- Runs fn in a coroutine, a slice every frame; done(ok, result) at the end.
function F.run(fn, done)
    if F.job then return false end
    local co = coroutine.create(fn)
    local event
    F.job = true
    shaCache = {}
    local function step()
        sliceStart = g_clock.millis()
        local ok, result = coroutine.resume(co)
        if not ok then
            removeEvent(event)
            F.job = nil
            shaCache = nil
            done(false, type(result) == 'table' and result.message or tostring(result))
        elseif coroutine.status(co) == 'dead' then
            shaCache = nil
            removeEvent(event)
            F.job = nil
            done(true, result)
        end
    end
    event = cycleEvent(step, 10)
    return true
end
