-- Server Forge: what is new in a server's client. Reads the interface texts
-- (bin/client.<lang>.qm) and the plain tables of the client exe (packet names,
-- Wheel of Destiny layout), compares them with the official clients and tells
-- what is extra. Nothing here blocks adding a server: the findings go to the
-- report and to profiles/<slug>/client-findings.json. Packed or encrypted files
-- are left alone; they simply give no findings.

local F = Forge
local P = F.P
local K = F.known

local MAX_EXE = 160 * 1024 * 1024
local MIN_EXE = 8 * 1024 * 1024
local MAX_QM = 8 * 1024 * 1024
local MAX_SAVED = 1500

-- ------------------------------------------------------------ texts (.qm, Qt translation)
local function u32be(s, p)
    local a, b, c, d = s:byte(p, p + 3)
    if not d then return nil end
    return ((a * 256 + b) * 256 + c) * 256 + d
end

local function utf8(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64) end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64, 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local function utf16(s)
    local out, i = {}, 1
    while i < #s do
        local c = s:byte(i) * 256 + s:byte(i + 1)
        i = i + 2
        if c >= 0xD800 and c < 0xDC00 and i < #s then
            c = 0x10000 + (c - 0xD800) * 1024 + (s:byte(i) * 256 + s:byte(i + 1) - 0xDC00)
            i = i + 2
        end
        out[#out + 1] = utf8(c)
    end
    return table.concat(out)
end

-- Text ids with their (still UTF-16) texts, or nil when it is not a .qm file.
function F.readQm(data)
    if data:sub(1, 4) ~= '\60\184\100\24' then return nil end
    local hashes, messages
    local pos = 17
    while pos + 4 <= #data do
        local tag, len = data:byte(pos), u32be(data, pos + 1)
        if tag == 0x42 then hashes = { pos + 5, len } elseif tag == 0x69 then messages = { pos + 5, len } end
        if tag == 0 then break end
        pos = pos + 5 + len
    end
    if not hashes or not messages then return nil end
    local texts, seen, count = {}, {}, 0
    for i = 0, math.floor(hashes[2] / 8) - 1 do
        local offset = u32be(data, hashes[1] + i * 8 + 4)
        if not offset then break end
        if not seen[offset] and offset < messages[2] then
            seen[offset] = true
            local p, id, text = messages[1] + offset, nil, nil
            while true do
                local tag = data:byte(p)
                p = p + 1
                if tag == 3 or tag == 6 or tag == 7 or tag == 8 then
                    local n = u32be(data, p)
                    if not n then break end
                    p = p + 4
                    if n == 4294967295 then n = 0 end
                    if tag == 3 then text = text or data:sub(p, p + n - 1) elseif tag == 6 then id = data:sub(p, p + n - 1) end
                    p = p + n
                elseif tag == 5 then
                    p = p + 4
                else
                    break
                end
            end
            if id and id ~= '' then texts[id] = text or '' count = count + 1 end
        end
        if i % 500 == 0 then F.yield() end
    end
    return texts, count
end

-- Official ids are kept as 4 characters each (24 bits) instead of 160 KB of text.
local ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'
function F.textKey(id)
    local h = 5381
    for i = 1, #id do h = (h * 33 + id:byte(i)) % 16777216 end
    local out = ''
    for _ = 1, 4 do
        local d = h % 64
        out = out .. ALPHABET:sub(d + 1, d + 1)
        h = (h - d) / 64
    end
    return out
end

local function supportedText(id)
    for _, prefix in ipairs(K.supportedTexts) do if id:sub(1, #prefix) == prefix then return true end end
    return false
end

-- ------------------------------------------------------------ exe (PE, plain tables only)
local function u16(s, p) local a, b = s:byte(p, p + 1) return b and a + b * 256 or 0 end
local function u32(s, p) local a, b, c, d = s:byte(p, p + 3) return d and a + b * 256 + c * 65536 + d * 16777216 or 0 end
local function i32(s, p) local v = u32(s, p) return v >= 2147483648 and v - 4294967296 or v end
local function le32(v)
    return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256)
end

-- The read-only data section: file range (1-based) and its address.
local function constants(exe)
    if exe:sub(1, 2) ~= 'MZ' then return nil end
    local pe = u32(exe, 0x3D) + 1
    if exe:sub(pe, pe + 3) ~= 'PE\0\0' or u16(exe, pe + 24) ~= 0x20B then return nil end
    local sections, first = u16(exe, pe + 6), pe + 24 + u16(exe, pe + 20)
    local base = u32(exe, pe + 48) + u32(exe, pe + 52) * 4294967296
    for i = 0, math.min(sections, 96) - 1 do
        local o = first + i * 40
        if exe:sub(o, o + 6) == '.rdata\0' then
            local raw, length = u32(exe, o + 20), u32(exe, o + 16)
            return { first = raw + 1, last = math.min(raw + length, #exe), address = base + u32(exe, o + 12) }
        end
    end
end

-- { [name] = opcode or false } for names the official clients do not have.
-- A name is known by its table entry { address, length, value }.
-- The third result has every name that was found, the known ones too.
local function newPackets(exe, data, prefix, known)
    local out, total, from, seen = {}, 0, data.first, {}
    while true do
        local p = exe:find(prefix, from, true)
        if not p or p > data.last then break end
        from = p + #prefix
        local name = exe:match('^[%u%d_]+', from) or ''
        local nextName = name:find(prefix, 1, true)
        if nextName then name = name:sub(1, nextName - 1) end
        if name ~= '' then
            total = total + 1
            seen[name] = true
            if not known[name] then
                local address = data.address + (p - data.first)
                local pointer = le32(address % 4294967296) .. le32(math.floor(address / 4294967296))
                local entry = exe:find(pointer, data.first, true)
                while entry and (entry - data.first) % 8 ~= 0 do entry = exe:find(pointer, entry + 1, true) end
                if entry then
                    local length = u32(exe, entry + 8)
                    if length > #prefix and length < 120 then
                        name = exe:sub(from, p + length - 1)
                        if name:match('^[%u%d_]+$') and not known[name] then
                            local value = u32(exe, entry + 16)
                            out[name] = value < 256 and value or false
                        end
                    end
                end
                F.yield()
            end
        end
        if total % 40 == 0 then F.yield() end
    end
    return out, total, seen
end
F.newPackets = newPackets

-- Wheel of Destiny: 36 slices of 11 numbers: points, dedication perk of the
-- five vocations, conviction perk of the five vocations.
local WHEEL_POINTS = { 200, 150, 100, 100, 150, 200, 150 }
function F.wheelTable(exe, data)
    local from, tries = data.first, 0
    while true do
        local p = exe:find('\200\0\0\0', from, true)
        if not p or p + 36 * 44 > data.last then return nil end
        from = p + 1
        local found = true
        for i = 2, #WHEEL_POINTS do
            if u32(exe, p + (i - 1) * 44) ~= WHEEL_POINTS[i] then found = false break end
        end
        if found then
            local rows = {}
            for i = 0, 35 do
                local row = {}
                for k = 0, 10 do row[k + 1] = i32(exe, p + i * 44 + k * 4) end
                rows[i + 1] = table.concat(row, ',')
            end
            return rows
        end
        tries = tries + 1
        if tries % 300 == 0 then F.yield() end
    end
end

-- ------------------------------------------------------------ files
local function clientExe(root)
    for _, dir in ipairs({ P.join(root, 'bin'), root }) do
        local best
        for _, e in ipairs(F.list(dir)) do
            if e.file and P.suffix(e.name) == '.exe' and not F.skippedExe(e.name) and e.size >= MIN_EXE and e.size <= MAX_EXE
                and (not best or e.size > best.size) then best = e end
        end
        if best then return P.join(dir, best.name), best.size end
    end
end

local function clientTexts(root)
    local best
    for _, dir in ipairs({ P.join(root, 'bin'), root }) do
        for _, e in ipairs(F.list(dir)) do
            if e.file and P.suffix(e.name) == '.qm' and e.size <= MAX_QM then
                local english = e.name:lower():match('%.en%.qm$') ~= nil
                if not best or (english and not best.english) then best = { path = P.join(dir, e.name), english = english } end
            end
        end
        if best then return best.path end
    end
end

-- ------------------------------------------------------------ features this client lacks
-- texts: { [id] = ... } or nil, packets: { [name] = true } or nil. What cannot
-- be read (packed exe, no text file) is told from the client version.
function F.missingFeatures(texts, packets, clientVersion)
    local out, found = {}, {}
    if packets then
        for _, feature in ipairs(K.missing) do
            for name in feature.packets:gmatch('%S+') do if packets[name] then found[feature.name] = 'packets' end end
        end
    end
    local n = 0
    for id in pairs(texts or {}) do
        n = n + 1
        if n % 500 == 0 then F.yield() end
        for _, feature in ipairs(K.missing) do
            if id:sub(1, #feature.texts) == feature.texts then found[feature.name] = found[feature.name] or 'texts' end
        end
    end
    local readable = texts ~= nil or packets ~= nil
    local byVersion = not readable and (tonumber(clientVersion) or 0) >= K.missingFrom
    for _, feature in ipairs(K.missing) do
        local source = found[feature.name] or (byVersion and 'version') or nil
        if source then out[#out + 1] = { name = feature.name, title = feature.title, source = source } end
    end
    return out, readable
end

local function addMissing(result, texts, packets, clientVersion)
    local list, readable = F.missingFeatures(texts, packets, clientVersion)
    result.missing, result.missingLines = list, {}
    if #list > 0 and not readable then
        result.missingLines[1] = 'Plikow klienta nie da sie odczytac, lista wedlug wersji ' .. tostring(clientVersion) .. ':'
    end
    for _, feature in ipairs(list) do result.missingLines[#result.missingLines + 1] = feature.title end
end

-- ------------------------------------------------------------ findings
function F.clientFindings(root, clientVersion)
    local result = { exe = nil, texts = {}, serverPackets = {}, clientPackets = {}, lines = {}, unsupported = 0, missing = {}, missingLines = {} }
    local function line(text) result.lines[#result.lines + 1] = text end

    F.progress('Porownanie z oficjalnym klientem...', 0, 0)
    F.yield()
    local qm = clientTexts(root)
    local texts = qm and F.readQm(g_forge.readFile(qm, MAX_QM)) or nil
    local path, bytes = clientExe(root)
    local exe = path and g_forge.readFile(path, bytes) or nil
    F.yield()
    local data = exe and constants(exe) or nil
    local found, packetNames = {}, nil
    if data then
        for _, side in ipairs({ { 'serverPackets', 'GAMESERVER_MESSAGE_TYPE_' }, { 'clientPackets', 'GAMECLIENT_MESSAGE_TYPE_' } }) do
            local new, _, seen = newPackets(exe, data, side[2], K[side[1]])
            found[side[1]] = new
            for name in pairs(seen) do packetNames = packetNames or {} packetNames[name] = true end
        end
    end
    addMissing(result, texts, packetNames, clientVersion)

    -- The official baseline starts at 15.25: an older client has features removed
    -- since then, which are not news.
    if (tonumber(clientVersion) or 1525) < 1525 then return result end

    if texts then
        local official = {}
        for key in K.officialTexts:gmatch('....') do official[key] = true end
        local groups, order = {}, {}
        local n = 0
        for id, raw in pairs(texts) do
            n = n + 1
            if n % 500 == 0 then F.yield() end
            if not official[F.textKey(id)] then
                local supported = supportedText(id)
                result.texts[#result.texts + 1] = { id = id, text = utf16(raw), supported = supported }
                if not supported then
                    local name = id:match('^([^_]+)') or id
                    if not groups[name] then groups[name] = {} order[#order + 1] = name end
                    table.insert(groups[name], id)
                end
            end
        end
        table.sort(result.texts, function(a, b) return a.id < b.id end)
        table.sort(order, function(a, b) return #groups[a] > #groups[b] or (#groups[a] == #groups[b] and a < b) end)
        local handled = 0
        for _, row in ipairs(result.texts) do if row.supported then handled = handled + 1 else result.unsupported = result.unsupported + 1 end end
        if handled > 0 then line('Kolo przeznaczenia i Gem Atelier: ' .. handled .. ' nowych tekstow (obslugiwane).') end
        for i, name in ipairs(order) do
            if i > 25 then line('... i jeszcze ' .. (#order - 25) .. ' grup (pelna lista w client-findings.json).') break end
            table.sort(groups[name])
            local examples = {}
            for k = 1, math.min(3, #groups[name]) do examples[k] = groups[name][k] end
            line('Nowa funkcja "' .. name .. '": ' .. 'tekstow ' .. #groups[name] .. ' (' .. table.concat(examples, ', ') .. ').')
        end
    else
        line('Brak czytelnego pliku tekstow (bin/client.en.qm).')
    end

    if path then
        result.exe = P.name(path)
        if data then
            for _, side in ipairs({ { 'serverPackets', nil, 'Nowy pakiet serwera' }, { 'clientPackets', nil, 'Nowy pakiet klienta' } }) do
                for name, opcode in pairs(found[side[1]]) do
                    table.insert(result[side[1]], { name = name, opcode = opcode, supported = K.supportedPackets[name] == true })
                end
                table.sort(result[side[1]], function(a, b) return a.name < b.name end)
                for _, row in ipairs(result[side[1]]) do
                    if not row.supported then result.unsupported = result.unsupported + 1 end
                    line(side[3] .. ': ' .. (row.opcode and string.format('0x%02X ', row.opcode) or '') .. row.name
                        .. (row.supported and ' (obslugiwany).' or ' (nieobslugiwany).'))
                end
            end
            local rows = F.wheelTable(exe, data)
            if rows then
                local closest, changes
                for _, layout in ipairs(K.wheelLayouts) do
                    local different = {}
                    for i, row in ipairs(layout.rows) do if rows[i] ~= row then different[#different + 1] = i end end
                    if not changes or #different < #changes then closest, changes = layout, different end
                end
                result.wheel = { layout = #changes == 0 and closest.name or nil, closest = closest.name, rows = rows, changed = changes }
                if #changes > 0 then
                    result.unsupported = result.unsupported + 1
                    line('Kolo przeznaczenia: nieznany uklad, najblizszy ' .. closest.name .. ', inne pola: ' .. table.concat(changes, ', ') .. '.')
                else
                    local version = tonumber(clientVersion)
                    local expected = version and version >= 1540
                    if version and expected ~= (closest.from >= 1540) then
                        result.unsupported = result.unsupported + 1
                        line('Kolo przeznaczenia: uklad ' .. closest.name .. ', inny niz w wersji ' .. version .. '.')
                    elseif not closest.official then
                        line('Kolo przeznaczenia: uklad ' .. closest.name .. ' (obslugiwany).')
                    end
                end
            end
        else
            line('Plik ' .. result.exe .. ' jest spakowany albo chroniony - nie czytam go.')
        end
    end
    return result
end

-- Never stops an analysis or an import.
function F.addFindings(detection)
    local version = detection.values and detection.values.clientVersion
    local ok, result = pcall(F.clientFindings, detection.source, version)
    if not ok then
        detection.warnings[#detection.warnings + 1] = 'Nie udalo sie porownac klienta z oficjalnym: ' .. tostring(type(result) == 'table' and result.message or result)
        return
    end
    detection.findings = result
    if #result.texts + #result.serverPackets + #result.clientPackets == 0 and not (result.wheel and #result.wheel.changed > 0) then
        if result.exe and #result.lines == 0 then result.lines[1] = 'Nic ponad oficjalnego klienta.' end
    end
    if result.unsupported > 0 then
        detection.warnings[#detection.warnings + 1] = 'Klient serwera ma funkcje, ktorych Nexus jeszcze nie obsluguje (lista: Nowosci w kliencie serwera). Serwer mozna dodac.'
    end
end

function F.saveFindings(root, slug, detection)
    local r = detection.findings
    if not r then return end
    local function packets(rows)
        local out = F.array()
        for _, row in ipairs(rows) do
            out[#out + 1] = F.odict({ { 'name', row.name }, { 'opcode', row.opcode or nil }, { 'supported', row.supported } })
        end
        return out
    end
    local missing = F.array()
    for _, row in ipairs(r.missing or {}) do
        missing[#missing + 1] = F.odict({ { 'name', row.name }, { 'title', row.title }, { 'source', row.source } })
    end
    local texts = F.array()
    for i, row in ipairs(r.texts) do
        if i > MAX_SAVED then break end
        texts[i] = F.odict({ { 'id', row.id }, { 'text', row.text }, { 'supported', row.supported } })
    end
    local wheel
    if r.wheel then
        wheel = F.odict({ { 'layout', r.wheel.layout or 'unknown' }, { 'closest', r.wheel.closest }, { 'changed', F.array(r.wheel.changed) } })
        if #r.wheel.changed > 0 then wheel = F.odict({ { 'layout', 'unknown' }, { 'closest', r.wheel.closest }, { 'changed', F.array(r.wheel.changed) }, { 'rows', F.array(r.wheel.rows) } }) end
    end
    F.writeJson(P.join(root, 'profiles', slug, 'client-findings.json'), F.odict({
        { 'exe', r.exe or '' }, { 'textCount', #r.texts }, { 'serverPackets', packets(r.serverPackets) },
        { 'clientPackets', packets(r.clientPackets) }, { 'wheel', wheel }, { 'missing', missing }, { 'texts', texts },
    }))
end
