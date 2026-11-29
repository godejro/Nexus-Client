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

-- load settings
g_configs.loadSettings('/config.otml')

g_resources.addSearchPath(g_resources.getWorkDir() .. 'CWELBOT', false)

g_modules.discoverModules()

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

    -- uncomment the line below so that modules are reloaded when modified. (Note: Use only mod dev)
    -- g_modules.enableAutoReload()
end

-- run updater, must use data.zip
if g_app.hasUpdater() then
    g_modules.ensureModuleLoaded("updater")
    return Updater.init(loadModules)
end

loadModules()
