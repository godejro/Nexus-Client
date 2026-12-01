-- this is the first file executed when the application starts
-- we have to load the first modules form here

-- updater
Services = {
    --updater = "http://localhost/api/updater.php", --./updater
    --status = "http://localhost/login.php", --./client_entergame | ./client_topmenu
    --websites = "http://localhost/?subtopic=accountmanagement", --./client_entergame "Forgot password and/or email"
    --createAccount = "http://localhost/clientcreateaccount.php", --./client_entergame -- createAccount.lua
    --getCoinsUrl = "http://localhost/?subtopic=shop&step=terms", --./game_market
    clientAssets = {
        enabled = true,
        repository = "dudantas/tibia-client",
        installSounds = true,
        strictManifestSha256 = true,
        allowRawFallbackHashMismatch = false,
        allowMissingPackedRawFallback = true,
        preferArchive = true,
        fallbackToArchiveOnManifestFailure = false,
        installArchiveExtras = true,
        archiveExtraPrefixes = { "bin" },
        installPackagedFiles = true
    }, -- ./client_assets
}

Servers_init = {}

g_app.setName("Nexus Client");
g_app.setCompactName("nexus_client");
g_app.setOrganizationName("otcr");

g_app.hasUpdater = function()
    return (Services.updater and Services.updater ~= "" and g_modules.getModule("updater"))
end

-- Several clients can run from this folder at once: each running client gets
-- its own number (1, 2, ...), its own log file and its own bot state, so they
-- do not overwrite each other. Needs an exe with g_platform.getInstanceSlot.
NEXUS_INSTANCE_SLOT = 1
if g_platform.getInstanceSlot then
    local ok, slot = pcall(g_platform.getInstanceSlot)
    if ok and tonumber(slot) and tonumber(slot) > 1 then NEXUS_INSTANCE_SLOT = tonumber(slot) end
end
local instanceSuffix = NEXUS_INSTANCE_SLOT > 1 and ('_' .. NEXUS_INSTANCE_SLOT) or ''

-- setup logger
g_logger.setLogFile(g_resources.getWorkDir() .. g_app.getCompactName() .. instanceSuffix .. '.log')
if NEXUS_INSTANCE_SLOT > 1 then
    g_logger.info('Running client number ' .. NEXUS_INSTANCE_SLOT .. ' of this folder')
    -- Bot state of this running client; the first time a copy of the main one.
    NexusBot = NexusBot or {}
    NexusBot.storagePath = '/nexus_bot/storage' .. instanceSuffix .. '.json'
    pcall(function()
        if not g_resources.fileExists(NexusBot.storagePath) and g_resources.fileExists('/nexus_bot/storage.json') then
            g_resources.writeFileContents(NexusBot.storagePath, g_resources.readFileContents('/nexus_bot/storage.json'))
        end
    end)
end
g_logger.info("Operating system: " .. g_platform.getOSName())

-- print first terminal message
g_logger.info(g_app.getName() .. ' ' .. g_app.getVersion() .. ' rev ' .. g_app.getBuildRevision() .. ' (' ..
    g_app.getBuildCommit() .. ') built on ' .. g_app.getBuildDate() .. ' for arch ' ..
    g_app.getBuildArch())

-- setup lua debugger
if os.getenv("LOCAL_LUA_DEBUGGER_VSCODE") == "1" then
    require("lldebugger").start()
    g_logger.debug("Started LUA debugger.")
else
    g_logger.debug("LUA debugger not started (not launched with VSCode local-lua).")
end

-- add data directory to the search path
if not g_resources.addSearchPath(g_resources.getWorkDir() .. 'data', true) then
    g_logger.fatal('Unable to add data directory to the search path.')
end

-- add modules directory to the search path
if not g_resources.addSearchPath(g_resources.getWorkDir() .. 'modules', true) then
    g_logger.fatal('Unable to add modules directory to the search path.')
end

-- Profiles and version descriptors live beside data/ and modules/. Mount the
-- work directory with low priority so they are visible without overriding the
-- established resource search order.
if not g_resources.addSearchPath(g_resources.getWorkDir(), false) then
    g_logger.warning('Unable to add the work directory for server profiles.')
end

g_html.addGlobalStyle('/data/styles/html.css')
g_html.addGlobalStyle('/data/styles/custom.css')

-- try to add mods path too
g_resources.addSearchPath(g_resources.getWorkDir() .. 'mods', true)

-- setup directory for saving configurations
g_resources.setupUserWriteDir(('%s/'):format(g_app.getCompactName()))

-- search all packages
g_resources.searchAndAddPackages('/', '.otpkg', true)

-- A settings backup chosen in Client Settings > Help > Settings backup is
-- written back here, before settings, hotkeys and the bot are loaded.
do
    local function restoreSettings()
        if not g_resources.fileExistsInWorkDir('backups/pending-restore.txt') then return end
        local name = (g_resources.readFileContentsFromWorkDir('backups/pending-restore.txt') or ''):match('^[%w_%.%-]+%.clientbackup$')
        g_resources.writeFileContentsToWorkDir('backups/pending-restore.txt', '')
        if not name then return end
        local result = { ok = false, files = 0 }
        SettingsRestored = result
        local text = g_resources.readFileContentsFromWorkDir('backups/' .. name)
        if type(text) ~= 'string' or text:sub(1, 25) ~= 'CLIENT-SETTINGS-BACKUP 1\n' then result.error = 'not a settings backup' return end
        if not g_forge or not g_forge.writeFile then result.error = 'this exe cannot restore backups' return end
        result.created = text:match('\ncreated ([^\n]+)')
        local writeRoot = g_resources.getWriteDir():gsub('[/\\]+$', '')
        local workAllowed = { 'CWELBOT/configs/', 'CWELBOT/cavebot/', 'CWELBOT/lua scripts/', 'CWELBOT/imports/' }
        local position = 1
        while true do
            local lineEnd = text:find('\n', position, true)
            if not lineEnd then break end
            local line = text:sub(position, lineEnd - 1)
            position = lineEnd + 1
            local root, size, path = line:match('^FILE (%a+) (%d+) (.+)$')
            if root then
                size = tonumber(size)
                local data = text:sub(position, position + size - 1)
                position = position + size + 1
                local safe = #data == size and not path:find('..', 1, true) and not path:find('[\\:%z]') and path:sub(1, 1) ~= '/'
                if safe and root == 'write' then
                    local folder = path:match('^(.*)/[^/]+$')
                    if folder then g_forge.makeDirs(writeRoot .. '/' .. folder) end
                    if g_forge.writeFile(writeRoot .. '/' .. path, data) then result.files = result.files + 1 end
                elseif safe and root == 'work' then
                    local allowed = false
                    for _, prefix in ipairs(workAllowed) do if path:sub(1, #prefix) == prefix then allowed = true end end
                    if allowed and g_resources.writeFileContentsToWorkDir(path, data) then result.files = result.files + 1 end
                end
            elseif line == 'END' then
                result.ok = true
                break
            end
        end
        if not result.ok then result.error = 'the backup file is incomplete' end
        g_logger.info(('Settings backup %s restored: %d files%s'):format(name, result.files, result.ok and '' or ' (incomplete)'))
    end
    local ok, err = pcall(restoreSettings)
    if not ok then
        SettingsRestored = { ok = false, error = tostring(err) }
        g_logger.error('Settings restore: ' .. tostring(err))
    end
end

-- load settings
g_configs.loadSettings('/config.otml')

g_resources.addSearchPath(g_resources.getWorkDir() .. 'CWELBOT', false)

g_modules.discoverModules()

-- Safe start: every start is counted until the client has run for a few
-- seconds or is closed normally. After two starts in a row that did not get
-- that far (crash or hang while loading), the client starts without the
-- modules that changed since the last good start and keeps them off until a
-- new version of them arrives or the player turns them on again. The module
-- client_safestart shows what was turned off. Core modules are never turned
-- off; for those the window offers the previous client version instead.
SafeStart = { active = false, failed = 0, disabled = {} }
do
    local S = SafeStart
    local ATTEMPTS = 'updater/start-attempts' .. instanceSuffix .. '.txt'
    local GOOD = 'updater/good-modules.txt'
    local OFF = 'updater/safe-disabled.txt'
    local ESSENTIAL = {}
    for name in ([[corelib gamelib modulelib startup updater client client_styles client_locales client_topmenu
        client_background client_options client_entergame client_terminal client_nexusupdate client_launcher
        client_profiles client_safestart client_mods game_interface game_things game_features game_shaders]]):gmatch('%S+') do
        ESSENTIAL[name] = true
    end
    local function readWork(path)
        if g_resources.fileExistsInWorkDir(path) then return g_resources.readFileContentsFromWorkDir(path) end
    end
    local function readList(path)
        local list = {}
        for line in (readWork(path) or ''):gmatch('[^\r\n]+') do
            local key, value = line:match('^([%w_%-%.]+)|(.*)$')
            if key then list[key] = value end
        end
        return list
    end
    local function writeList(path, list)
        local lines = {}
        for key, value in pairs(list) do lines[#lines + 1] = key .. '|' .. value end
        table.sort(lines)
        g_resources.writeFileContentsToWorkDir(path, table.concat(lines, '\n'))
    end
    local function hashString(text)
        local h = 5381
        for i = 1, #text do h = (h * 33 + text:byte(i)) % 2147483647 end
        return string.format('%08x', h)
    end
    local function files(path)
        local ok, list = pcall(g_resources.listDirectoryFiles, path, true, false, false)
        return ok and type(list) == 'table' and list or {}
    end
    -- name -> folder for modules/*, mods/* and CWELBOT/*
    local folders
    local function moduleFolders()
        if folders then return folders end
        folders = {}
        for _, root in ipairs({ '/modules', '/mods', '/CWELBOT' }) do
            for _, folder in ipairs(files(root)) do
                if g_resources.directoryExists(folder) then
                    for _, file in ipairs(files(folder)) do
                        if file:match('%.otmod$') then
                            local ok, text = pcall(g_resources.readFileContents, file)
                            local name = ok and tostring(text):match('name:%s*([%w_%-%.]+)')
                            if name and not folders[name] then folders[name] = folder end
                        end
                    end
                end
            end
        end
        return folders
    end
    -- Changes when any code file of the module is added, removed or replaced.
    local function fingerprint(folder)
        local parts = {}
        local function walk(path)
            for _, entry in ipairs(files(path)) do
                if g_resources.directoryExists(entry) then
                    walk(entry)
                elseif entry:match('%.lua$') or entry:match('%.otui$') or entry:match('%.otmod$') or entry:match('%.html$') or entry:match('%.css$') then
                    local ok, time = pcall(g_resources.getFileTime, entry)
                    parts[#parts + 1] = entry .. '@' .. tostring(ok and time or 0)
                end
            end
        end
        walk(folder)
        return hashString(table.concat(parts, ';'))
    end
    local function turnOff(name)
        local stub = 'updater/safe/' .. name .. '.otmod'
        g_resources.writeFileContentsToWorkDir(stub, 'Module\n  name: ' .. name .. '\n  enabled: false\n  autoload: false\n')
        g_modules.discoverModule('/' .. stub)
    end
    local off = {}
    local ok, err = pcall(function()
        S.failed = tonumber((readWork(ATTEMPTS) or ''):match('%d+')) or 0
        g_resources.writeFileContentsToWorkDir(ATTEMPTS, tostring(S.failed + 1))
        S.active = S.failed >= 2
        off = readList(OFF)
        local good = readList(GOOD)
        local current = {}
        if S.active then
            local hasGood = next(good) ~= nil
            for name, folder in pairs(moduleFolders()) do
                if not ESSENTIAL[name] and not off[name] then
                    local stamp = fingerprint(folder)
                    current[name] = stamp
                    if (hasGood and good[name] ~= stamp) or (not hasGood and folder:sub(1, 6) == '/mods/') then
                        off[name] = stamp
                        S.disabled[#S.disabled + 1] = { name = name, reason = not hasGood and 'mod' or good[name] and 'changed' or 'new' }
                    end
                end
            end
        end
        -- Modules turned off by an earlier safe start stay off while unchanged.
        for name, stamp in pairs(off) do
            local folder = moduleFolders()[name]
            local now = folder and (current[name] or fingerprint(folder))
            if now == stamp and not ESSENTIAL[name] then
                turnOff(name)
                local listed = false
                for _, entry in ipairs(S.disabled) do if entry.name == name then listed = true end end
                if not listed then S.disabled[#S.disabled + 1] = { name = name, reason = 'kept' } end
            else
                off[name] = nil
            end
        end
        writeList(OFF, off)
        table.sort(S.disabled, function(a, b) return a.name < b.name end)
        if S.active then
            g_logger.warning(('Safe start after %d unfinished starts; turned off: %d module(s)'):format(S.failed, #S.disabled))
        end
        for _, entry in ipairs(S.disabled) do g_logger.warning('Safe start: module ' .. entry.name .. ' is off (' .. entry.reason .. ')') end
    end)
    if not ok then g_logger.error('Safe start: ' .. tostring(err)) end

    -- The start finished: reset the counter and remember the modules as good,
    -- a few of them per tick so the menu does not stutter.
    function S.started()
        if S.done then return end
        S.done = true
        g_resources.writeFileContentsToWorkDir(ATTEMPTS, '0')
        local good = readList(GOOD)
        local names = {}
        for name in pairs(moduleFolders()) do names[#names + 1] = name end
        table.sort(names)
        local result, index = {}, 0
        local function step()
            for _ = 1, 4 do
                index = index + 1
                local name = names[index]
                if not name then
                    -- A module that is off keeps its last good state.
                    for offName in pairs(off) do result[offName] = good[offName] end
                    writeList(GOOD, result)
                    return
                end
                if not off[name] then result[name] = fingerprint(folders[name]) end
            end
            scheduleEvent(step, 30)
        end
        scheduleEvent(step, 30)
    end
    function S.finishedNormally()
        if not S.done then g_resources.writeFileContentsToWorkDir(ATTEMPTS, '0') end
    end
    -- Turned on again from the safe start window: loads at the next start.
    function S.turnOn(names)
        for _, name in ipairs(names) do off[name] = nil end
        writeList(OFF, off)
        local kept = {}
        for _, entry in ipairs(S.disabled) do if off[entry.name] then kept[#kept + 1] = entry end end
        S.pendingRestart = #kept ~= #S.disabled
        S.disabled = kept
    end
end

-- libraries modules 0-99
g_modules.autoLoadModules(99)
g_modules.ensureModuleLoaded('corelib')
g_modules.ensureModuleLoaded('gamelib')
g_modules.ensureModuleLoaded('modulelib')
g_modules.ensureModuleLoaded("startup")

g_modules.autoLoadModules(999)
g_modules.ensureModuleLoaded('game_shaders') -- pre load

local function loadModules()
    -- client modules 100-499
    g_modules.autoLoadModules(499)
    g_modules.ensureModuleLoaded('client')

    -- game modules 500-999
    g_modules.autoLoadModules(999)
    g_modules.ensureModuleLoaded('game_interface')

    -- mods 1000-9999
    g_modules.autoLoadModules(9999)
    g_modules.ensureModuleLoaded('client_mods')

    local script = '/' .. g_app.getCompactName() .. 'rc.lua'

    if g_resources.fileExists(script) then
        dofile(script)
    end

    if SafeStart and SafeStart.started then
        connect(g_app, { onTerminate = SafeStart.finishedNormally })
        scheduleEvent(SafeStart.started, 3000)
    end

    -- uncomment the line below so that modules are reloaded when modified. (Note: Use only mod dev)
    -- g_modules.enableAutoReload()
end

-- run updater, must use data.zip
if g_app.hasUpdater() then
    g_modules.ensureModuleLoaded("updater")
    return Updater.init(loadModules)
end

loadModules()
