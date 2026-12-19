-- Server Forge window: add a server from the folder of its own client
-- (analysis, verified copy, profile), list / check profiles, report,
-- undo an import. Logic in forge_core.lua (Forge).

local win
local tab = 'analysis'
local lastDetection
local pickEvent

local function available()
    return g_forge ~= nil and g_forge.listDir ~= nil
end

-- One bar for the whole job: every stage of an analysis or import has its
-- own band, so the bar only moves forward instead of refilling per stage.
local STAGES = {
    { 'Szukanie', 0.00, 0.05 }, { 'Odczyt', 0.05, 0.10 }, { 'Kontrola', 0.10, 0.45 },
    { 'Porownanie', 0.45, 0.55 }, { 'Kopia lokalna', 0.55, 0.75 }, { 'Kopiowanie', 0.75, 1.00 },
}
local overall = 0

local function setBar(ratio, info)
    if not win then return end
    local track = win.progressTrack
    track.fill:setWidth(math.floor(track:getWidth() * math.max(0, math.min(1, ratio))))
    win.progressInfo:setText(info or '')
end

local function setStatus(text, done, total)
    if not win then return end
    win.status:setText(text or '')
    if done == nil then return end
    local ratio = (total and total > 0) and math.min(1, done / total) or nil
    local staged = false
    for _, stage in ipairs(STAGES) do
        if tostring(text or ''):find(stage[1], 1, true) == 1 then
            overall = math.max(overall, stage[2] + (stage[3] - stage[2]) * (ratio or 0))
            staged = true
            break
        end
    end
    if not staged and ratio == 1 then
        overall = 1   -- the job's final message: "Serwer dodany", "Import zablokowany"...
        setBar(1, '100%')
        return
    end
    local files = total and total > 1 and string.format('%d / %d   ', done, total) or (done and done > 1 and (done .. '   ') or '')
    setBar(overall, files .. math.floor(overall * 100) .. '%')
end

local function resetProgress()
    overall = 0
    setBar(0, '')
end

local function busy(on)
    if not win then return end
    for _, id in ipairs({ 'analyze', 'add', 'pick' }) do win.pages.analysis.sourceBox[id]:setEnabled(not on) end
end

local function setTab(name)
    tab = name
    for key, button in pairs({ analysis = win.tabAnalysis, profiles = win.tabProfiles, report = win.tabReport, backups = win.tabBackups }) do
        button:setOn(key == name)
        win.pages[key]:setVisible(key == name)
    end
    if name == 'profiles' then fillProfiles() end
    if name == 'backups' then fillBackups() end
end

local function reportText(detection, extra)
    local lines = {}
    local function add(text) lines[#lines + 1] = text end
    if extra then add(extra) add('') end
    if detection then
        add('Status: ' .. tostring(detection.status))
        add('Folder: ' .. tostring(detection.source))
        if detection.values then
            add('')
            add('Serwer: ' .. tostring(detection.values.host) .. '   login: ' .. tostring(detection.values.loginUrl))
            add('Wersja klienta: ' .. tostring(detection.values.clientVersion) .. '   protokol: ' .. tostring(detection.values.protocolVersion)
                .. (detection.values.clientVersionString and ('   (' .. detection.values.clientVersionString .. ')') or ''))
            add('RSA: ' .. tostring(detection.values.rsaMode) .. (detection.values.transport and '   proxy: tak' or ''))
        end
        local function section(title, list)
            if list and #list > 0 then
                add('')
                add(title .. ':')
                for _, item in ipairs(list) do add('  - ' .. tostring(item)) end
            end
        end
        section('Blokady', detection.blockers)
        if detection.audit then
            section('Bledy danych', detection.audit.data and detection.audit.data.errors)
            section('Konflikty z obecnymi danymi', detection.audit.conflicts)
            section('Ostrzezenia danych', detection.audit.data and detection.audit.data.warnings)
            if detection.audit.data then
                add('')
                add(string.format('Pliki: %s (%s MB), dzwieki: %s (%s MB), potwierdzone manifestem: %s',
                    tostring(detection.audit.data.filesCount), string.format('%.1f', (detection.audit.data.filesBytes or 0) / 1048576),
                    tostring(detection.audit.data.soundsCount), string.format('%.1f', (detection.audit.data.soundsBytes or 0) / 1048576),
                    tostring(detection.audit.data.manifestVerifiedFiles)))
            end
        end
        section('Ostrzezenia', detection.warnings)
        section('Nowosci w kliencie serwera (ponad oficjalny klient)', detection.findings and detection.findings.lines)
        section('Serwer moze to miec, Nexus jeszcze nie obsluguje (nie blokuje dodania)', detection.findings and detection.findings.missingLines)
        if detection.installation then
            add('')
            add('Zainstalowano profil: ' .. tostring(detection.installation.profile))
            add('Kopia zapasowa: ' .. tostring(detection.installation.backup))
            section('Uwagi walidacji', detection.installation.validation and detection.installation.validation.warnings)
        end
    end
    -- Long lines are cut into pieces (no automatic wrapping: it can loop
    -- the layout of a scrolling panel).
    local out = {}
    for _, line in ipairs(lines) do
        line = tostring(line)
        while #line > 130 do
            out[#out + 1] = line:sub(1, 130)
            line = '    ' .. line:sub(131)
        end
        out[#out + 1] = line
    end
    -- Every report is also kept in profile-reports/, so new servers can be
    -- studied later (what the client looked like, why it was blocked).
    pcall(function()
        local name = detection and detection.values and detection.values.host
            or (detection and Forge.P.name(tostring(detection.source or ''))) or 'forge'
        name = tostring(name):gsub('[^%w%._%-]', '_')
        local path = Forge.P.join(Forge.root(), 'profile-reports', 'forge_' .. name .. '_' .. os.date('%Y%m%d_%H%M%S') .. '.txt')
        g_forge.makeDirs(Forge.P.parent(path))
        g_forge.writeFile(path, table.concat(lines, '\n') .. '\n')
    end)
    local label = win.pages.report.textPanel.text
    label:setText(table.concat(out, '\n'))
    label:setHeight(#out * 14 + 6)
end

local function showDetection(detection)
    lastDetection = detection
    local page = win.pages.analysis
    local list = page.dataBox.list
    list:destroyChildren()
    local rows = {}
    for _, e in ipairs(detection.evidence or {}) do rows[#rows + 1] = e end
    table.sort(rows, function(a, b) if a.kind ~= b.kind then return a.kind < b.kind end return (a.priority or 0) > (b.priority or 0) end)
    for _, e in ipairs(rows) do
        local row = g_ui.createWidget('ForgeDataRow', list)
        local value = tostring(e.value)
        if #value > 60 then value = value:sub(1, 28) .. '...' .. value:sub(-24) end
        row.kind:setText(e.kind)
        row.value:setText(value)
        row.value:setTooltip(tostring(e.value))
        row.priority:setText(tostring(e.priority))
        row.source:setText(tostring(e.source))
        row.source:setTooltip(tostring(e.source))
    end
    local layout = detection.layout == 'cipsoft-qt' and 'Klient CipSoft (Qt)' or detection.layout == 'otclient-resources' and 'Klient OTClient' or 'Nieznany uklad'
    local format = detection.candidates and detection.candidates[1] and detection.candidates[1].format or '-'
    page.classBox.value:setText(layout .. '  |  ' .. format .. (detection.values and ('  |  ' .. tostring(detection.values.clientVersion)) or ''))
    local match = page.matchBox.value
    if #(detection.blockers or {}) > 0 then
        match:setText('Brakuje danych: ' .. tostring(detection.blockers[1]))
        match:setColor('#ff6b6b')
    elseif detection.values then
        local manager = modules.client_profiles
        local exists = manager and manager.getProfile and manager.getProfile(detection.values.id)
        match:setText((exists and 'Aktualizacja profilu ' or 'Nowy profil ') .. tostring(detection.values.id))
        match:setColor('#2fb5a0')
    end
    reportText(detection)
end

local function errorText(err)
    if type(err) == 'table' then return err.message or tostring(err) end
    return tostring(err)
end

local function runtimeWanted() return win.pages.analysis.sourceBox.runtime:isChecked() end
local function sourceFolder() return win.pages.analysis.sourceBox.source:getText():gsub('^%s+', ''):gsub('%s+$', '') end

local function analyze()
    local source = sourceFolder()
    if source == '' then setStatus('Wybierz folder klienta serwera.') return end
    g_settings.set('serverForgeSource', source)
    busy(true)
    resetProgress()
    setStatus('Analiza...', 0, 1)
    Forge.run(function() return Forge.useExistingProfile(Forge.root(), Forge.detectClient(source, runtimeWanted()), source) end, function(ok, result)
        busy(false)
        if not ok then
            setStatus('Blad: ' .. errorText(result), 0, 1)
            reportText(nil, 'Blad analizy: ' .. errorText(result))
            return
        end
        showDetection(result)
        setStatus(#result.blockers == 0 and 'Analiza gotowa. Mozesz dodac serwer.' or 'Analiza: brakuje danych (zobacz Raport).', 1, 1)
    end)
end

local addServer
local function askLocalCopy(missing)
    local box
    local function close() if box then box:destroy() box = nil end end
    box = displayGeneralBox(tr('Server Forge'),
        'Manifest serwera (assets.json) wymienia ' .. tostring(missing) .. ' plikow, ktorych nie ma w folderze klienta.\n' ..
        'Najczesciej klient serwera nie dokonczyl aktualizacji: uruchom jego launcher,\n' ..
        'poczekaj na koniec pobierania i dodaj serwer ponownie.\n\n' ..
        'Uzyc mimo to obecnej kopii? Moze brakowac nowych przedmiotow (ERROR 134).',
        { { text = tr('Tak, uzyj lokalnej kopii'), callback = function() close() addServer(true) end },
          { text = tr('Nie'), callback = close },
          anchor = AnchorHorizontalCenter }, function() close() addServer(true) end, close)
end

addServer = function(acceptLocal)
    local source = sourceFolder()
    if source == '' then setStatus('Wybierz folder klienta serwera.') return end
    if g_game.isOnline() then setStatus('Wyloguj sie z gry przed dodaniem serwera.') return end
    g_settings.set('serverForgeSource', source)
    local root = Forge.root()
    -- The exe of this client (the engine the profile is checked against).
    local exe = ''
    for _, row in ipairs(g_forge.listProcesses() or {}) do
        local pid, image = row:match('^(%d+)|(.*)$')
        if tonumber(pid) == g_forge.currentPid() then exe = image end
    end
    if exe == '' then setStatus('Nie mozna ustalic pliku EXE klienta.') return end
    busy(true)
    resetProgress()
    setStatus('Import...', 0, 1)
    local accept = acceptLocal == true or win.pages.analysis.sourceBox.localMods:isChecked()
    Forge.run(function() return Forge.importClient(root, source, exe, runtimeWanted(), true, accept) end, function(ok, result)
        busy(false)
        if not ok then
            setStatus('Import przerwany: ' .. errorText(result), 0, 1)
            reportText(lastDetection, 'Import przerwany (zmiany cofniete): ' .. errorText(result))
            setTab('report')
            return
        end
        showDetection(result)
        if result.installation then
            pcall(Forge.saveFindings, root, result.installation.profile, result)
            local manager = modules.client_profiles
            if manager and manager.reload then pcall(manager.reload) end
            if modules.client_launcher and modules.client_launcher.refreshServers then pcall(modules.client_launcher.refreshServers, result.installation.profile) end
            setStatus('Serwer dodany: ' .. tostring(result.installation.profile) .. '. Wybierz go na liscie serwerow i zaloguj sie.', 1, 1)
        elseif result.status == 'blocked' and not accept and Forge.autoLocalCopy(result) then
            -- Graphics changed by the server, catalog consistent: no question.
            setStatus('Pliki roznia sie od manifestu serwera, katalog klienta jest spojny - uzywam lokalnej kopii...', 0, 1)
            scheduleEvent(function() addServer(true) end, 50)
        elseif result.status == 'blocked' and not accept and Forge.localOnlyBlock(result) then
            setStatus('Klient serwera nie jest w pelni zaktualizowany.', 1, 1)
            askLocalCopy(Forge.manifestMissing(result))
        elseif result.status == 'blocked' then
            setStatus('Import zablokowany - zobacz Raport.', 1, 1)
            setTab('report')
        else
            setStatus('Brakuje danych - zobacz Raport.', 1, 1)
            setTab('report')
        end
    end)
end

function confirmDelete(slug, title)
    if g_game.isOnline() then setStatus('Wyloguj sie z gry przed usunieciem profilu.') return end
    local box
    local function close() if box then box:destroy() box = nil end end
    local function remove()
        close()
        local ok, result = pcall(Forge.deleteProfile, Forge.root(), slug)
        if ok then
            checkResults[slug] = nil
            local manager = modules.client_profiles
            if manager and manager.reload then pcall(manager.reload) end
            if modules.client_launcher and modules.client_launcher.refreshServers then pcall(modules.client_launcher.refreshServers) end
            setStatus('Usunieto profil ' .. title .. '. Kopia: ' .. result.destination, 1, 1)
        else
            setStatus('Nie udalo sie usunac profilu: ' .. errorText(result), 0, 1)
        end
        fillProfiles()
    end
    box = displayGeneralBox(tr('Usun profil'),
        'Usunac serwer ' .. title .. ' z listy?\n\nProfil i jego grafiki trafia do folderu profiles-deleted,\n' ..
        'skad mozna je przywrocic albo usunac na stale.',
        { { text = tr('Usun'), callback = remove }, { text = tr('Anuluj'), callback = close }, anchor = AnchorHorizontalCenter },
        remove, close)
end

checkResults = checkResults or {}   -- slug -> last "Sprawdz" result, kept across refreshes

function fillProfiles()
    local list = win.pages.profiles.list
    list:destroyChildren()
    local manager = modules.client_profiles
    local root = Forge.root()
    for _, e in ipairs(Forge.list(Forge.P.join(root, 'profiles'))) do
        if e.dir and g_forge.isFile(Forge.P.join(root, 'profiles', e.name, 'profile.json')) then
            local row = g_ui.createWidget('ForgeProfileRow', list)
            local ok, profile = pcall(Forge.loadJson, Forge.P.join(root, 'profiles', e.name, 'profile.json'))
            profile = ok and profile or {}
            row.name:setText(tostring(profile.name or e.name))
            row.info:setText(string.format('%s  |  %s  |  %s%s', tostring(profile.host or '-'), tostring(profile.clientVersionString or profile.clientVersion or '-'),
                tostring(profile.loginUrl or profile.loginType or ''), profile.transport and '  |  proxy' or ''))
            local cached = checkResults[e.name]
            if cached then
                row.info:setText(cached.text)
                row.info:setColor(cached.color)
            end
            -- The check hashes the profile's files, so it runs as a Forge job
            -- (a slice per frame) instead of freezing the client.
            row.check.onClick = function()
                if Forge.job then setStatus('Poczekaj, az skonczy sie biezaca operacja.') return end
                resetProgress()
                setStatus('Sprawdzanie ' .. e.name .. '...', 0, 0)
                Forge.run(function() return Forge.validateProfile(root, e.name) end, function(ok, result)
                    local entry
                    if not ok then
                        entry = { text = tostring(result), color = '#ff6b6b' }
                    elseif result.valid then
                        entry = { text = 'OK' .. (#result.warnings > 0 and (': ' .. table.concat(result.warnings, '; ')) or ' - profil poprawny'), color = '#56df8a' }
                    else
                        entry = { text = table.concat(result.errors, '; '), color = '#ff6b6b' }
                    end
                    checkResults[e.name] = entry
                    setStatus('Sprawdzono ' .. e.name .. '.', 1, 1)
                    if win and tab == 'profiles' then fillProfiles() end
                end)
            end
            row.action:setText(tr('Graj'))
            row.action.onClick = function()
                if modules.client_launcher and modules.client_launcher.refreshServers then pcall(modules.client_launcher.refreshServers, e.name) end
                hide()
            end
            if not (manager and manager.getProfile and manager.getProfile(e.name)) then row.action:setEnabled(false) end
            row.remove:show()
            row.remove.onClick = function() confirmDelete(e.name, tostring(profile.name or e.name)) end
        end
    end
end

function fillBackups()
    local list = win.pages.backups.list
    list:destroyChildren()
    local root = Forge.root()
    local backupRoot = Forge.P.join(root, 'sync-backups')
    local entries = {}
    for _, e in ipairs(Forge.list(backupRoot)) do
        local journalPath = Forge.P.join(backupRoot, e.name, 'transaction.json')
        if e.dir and g_forge.isFile(journalPath) then
            local ok, journal = pcall(Forge.loadJson, journalPath)
            if ok then entries[#entries + 1] = { id = e.name, journal = journal } end
        end
    end
    table.sort(entries, function(a, b) return tostring(a.journal.createdUtc) > tostring(b.journal.createdUtc) end)
    for _, entry in ipairs(entries) do
        local row = g_ui.createWidget('ForgeProfileRow', list)
        local targets = {}
        for _, t in ipairs(entry.journal.entries or {}) do
            local profile = tostring(t.relative):match('^profiles/([^/]+)/profile%.json$')
            if profile then targets[#targets + 1] = profile end
        end
        row.name:setText((#targets > 0 and table.concat(targets, ', ') or entry.id) .. '  (' .. tostring(entry.journal.createdUtc) .. ')')
        row.info:setText('Stan: ' .. tostring(entry.journal.state) .. '   ' .. entry.id)
        row.check:hide()
        row.remove:hide()
        row.action:setText(tr('Przywroc'))
        row.action:setEnabled(entry.journal.state ~= 'rolled-back')
        row.action.onClick = function()
            if g_game.isOnline() then setStatus('Wyloguj sie z gry przed przywracaniem.') return end
            local ok, err = pcall(Forge.recoverTransaction, root, Forge.P.join(backupRoot, entry.id))
            if ok then
                local manager = modules.client_profiles
                if manager and manager.reload then pcall(manager.reload) end
                if modules.client_launcher and modules.client_launcher.refreshServers then pcall(modules.client_launcher.refreshServers) end
                setStatus('Przywrocono stan sprzed importu.', 1, 1)
            else
                setStatus('Nie udalo sie przywrocic: ' .. errorText(err), 0, 1)
            end
            fillBackups()
        end
    end
end

local function pickFolder()
    if not g_forge.requestFolder then return end
    g_forge.requestFolder('Wybierz folder klienta serwera')
    if pickEvent then removeEvent(pickEvent) end
    pickEvent = cycleEvent(function()
        local picked = g_forge.pickedFolder()
        if picked == '?' then return end
        removeEvent(pickEvent)
        pickEvent = nil
        if picked ~= '' and win then win.pages.analysis.sourceBox.source:setText(picked) end
    end, 100)
end

local function center()
    if not win then return end
    local root = g_ui.getRootWidget()
    local width = math.min(900, root:getWidth() - 40)
    local height = math.min(600, root:getHeight() - 110)
    win:setSize({ width = width, height = height })
    win:setPosition({ x = math.floor((root:getWidth() - width) / 2), y = math.floor((root:getHeight() - 90 - height) / 2) })
end

function show()
    if not win then return end
    if not available() then
        displayErrorBox(tr('Server Forge'), tr('Server Forge needs the new client exe (update the client).'))
        return
    end
    center()
    win:show()
    win:raise()
    win:focus()
    win.root:setText(Forge.root())
    setTab(tab)
end

function hide()
    if win then win:hide() end
end

function toggle()
    if win and win:isVisible() then hide() else show() end
end

function isVisible()
    return win ~= nil and win:isVisible()
end

function init()
    g_ui.importStyle('serverforge')
    win = g_ui.createWidget('ForgeWindow', g_ui.getRootWidget())
    win:setId('serverForgeWindow')
    win:hide()
    win.close.onClick = hide
    win.onEscape = hide
    win.tabAnalysis.onClick = function() setTab('analysis') end
    win.tabProfiles.onClick = function() setTab('profiles') end
    win.tabReport.onClick = function() setTab('report') end
    win.tabBackups.onClick = function() setTab('backups') end
    local box = win.pages.analysis.sourceBox
    box.pick.onClick = pickFolder
    box.analyze.onClick = analyze
    box.add.onClick = addServer
    box.runtime:setChecked(g_settings.getBoolean('serverForgeRuntime', true))
    box.runtime.onCheckChange = function(_, checked) g_settings.set('serverForgeRuntime', checked) end
    box.localMods:setChecked(false)
    box.source:setText(g_settings.getString('serverForgeSource', ''))
    resetProgress()
    Forge.onProgress = function(text, done, total) setStatus(text, done, total) end
    connect(g_ui.getRootWidget(), { onGeometryChange = center })
    connect(g_game, { onGameStart = hide })
end

function terminate()
    if pickEvent then removeEvent(pickEvent) pickEvent = nil end
    disconnect(g_ui.getRootWidget(), { onGeometryChange = center })
    disconnect(g_game, { onGameStart = hide })
    if win then win:destroy() win = nil end
    Forge.onProgress = nil
end
