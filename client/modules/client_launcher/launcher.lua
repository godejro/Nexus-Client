-- Launcher: the start screen of the client (it replaces the old login
-- window, which stays hidden and still does the actual login).
--
-- Tabs:
--   Play         - the login form, inside the launcher (it drives the
--                  client's own login window, which stays hidden)
--   Servers      - server list read from otservlist.org (50 per page)
--   Server Forge - adds a server (runs the profile tool) and lists profiles
--   Accounts     - "Create account" opens the server's website
local panel
local tab
local servers = { page = 1, sort = 'server_points-desc', rows = {}, loading = nil }
local savedPlace
local SORTS = {
    { 'Most points', 'server_points-desc' },
    { 'Most players', 'server_players_online-desc' },
    { 'Highest exp', 'server_exp_rate-desc' },
    { 'Name', 'server_name-asc' },
}


local function profiles()
    return modules.client_profiles
end

local function enterGameWindow()
    return g_ui.getRootWidget():getChildById('enterGame')
end

local function entergame()
    return modules.client_entergame and modules.client_entergame.EnterGame
end

-- ------------------------------------------------------------ helpers
local function decode(text)
    text = tostring(text or '')
    text = text:gsub('<[^>]->', '')
    text = text:gsub('&amp;', '&'):gsub('&quot;', '"'):gsub('&#039;', "'"):gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&nbsp;', ' ')
    return (text:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function hostOf(url)
    url = tostring(url or ''):lower()
    url = url:gsub('^%a+://', ''):gsub('/.*$', ''):gsub(':%d+$', '')
    return url
end

-- Website of a profile: the login host without a "login..." first part.
local function websiteOf(profile)
    local host = hostOf(profile.loginUrl ~= '' and profile.loginUrl or profile.host)
    local first, rest = host:match('^([^%.]+)%.(.+%..+)$')
    if first and first:find('login', 1, true) then host = rest end
    return 'https://' .. host
end

local function profileForHost(host)
    host = hostOf(host)
    local manager = profiles()
    if not manager or host == '' then return nil end
    for _, profile in ipairs(manager.getSortedProfiles() or {}) do
        local a, b = hostOf(profile.host), hostOf(profile.loginUrl)
        if a == host or b == host or (host:find(a, 1, true) and a ~= '') then return profile end
    end
    return nil
end

local function openUrl(url)
    if g_platform and g_platform.openUrl then g_platform.openUrl(url) end
end

-- ------------------------------------------------------------ layout
local function center()
    if not panel or panel:isDestroyed() then return end
    local root = g_ui.getRootWidget()
    local width = math.min(960, root:getWidth() - 40)
    local height = math.min(600, root:getHeight() - 40)
    panel:setSize({ width = width, height = height })
    panel:setPosition({ x = math.floor((root:getWidth() - width) / 2), y = math.floor((root:getHeight() - height) / 2) })
end

-- The client's own login window stays hidden: the launcher's Play form
-- fills it in and presses its Login.
local function hiddenField(id)
    local window = enterGameWindow()
    return window and window:getChildById(id)
end

local function currentProfile()
    local manager = profiles()
    local box = hiddenField('profileComboBox')
    local option = box and box:getCurrentOption()
    local id = option and tostring(option.data or '') or ''
    return manager and id ~= '' and manager.getProfile(id) or nil
end

-- Copies what the client's window holds (after a server change it loads
-- the remembered email / password of that server) into the Play form.
local function pullForm()
    if not panel then return end
    local card = panel.content.play.card
    local name, pass = hiddenField('accountNameTextEdit'), hiddenField('accountPasswordTextEdit')
    if name then card.email:setText(name:getText()) end
    if pass then card.password:setText(pass:getText()) end
    local remember, auto = hiddenField('rememberEmailBox'), hiddenField('autoLoginBox')
    if remember then card.remember:setChecked(remember:isChecked()) end
    if auto then card.autoLogin:setChecked(auto:isChecked()) end
    local version = hiddenField('clientComboBox')
    panel.sidebar.footer:setText(tr('Client') .. ' ' .. (version and version:getText() or ''))
end

local function pushForm()
    local card = panel.content.play.card
    local name, pass = hiddenField('accountNameTextEdit'), hiddenField('accountPasswordTextEdit')
    if name then name:setText(card.email:getText()) end
    if pass then pass:setText(card.password:getText()) end
    local remember, auto = hiddenField('rememberEmailBox'), hiddenField('autoLoginBox')
    if remember then remember:setChecked(card.remember:isChecked()) end
    if auto then auto:setChecked(card.autoLogin:isChecked()) end
end

local function fillServerBox()
    local card = panel.content.play.card
    local manager = profiles()
    card.filling = true
    card.server:clearOptions()
    for _, profile in ipairs(manager and manager.getSortedProfiles() or {}) do
        card.server:addOption(profile.name or profile.id, profile.id)
    end
    local profile = currentProfile()
    if profile then card.server:setCurrentOptionByData(profile.id, true) end
    card.filling = false
end

local function doLogin()
    local EG = entergame()
    if not EG then return end
    pushForm()
    -- The launcher goes away while connecting; it comes back if the login
    -- fails or the character list is cancelled.
    panel:hide()
    EG.doLogin()
end

-- Called whenever the client wants to show its login window.
local updateWait
local updateWatch
local function placeLogin()
    local window = enterGameWindow()
    if window and window:isVisible() and panel then window:hide() end
    if not panel or g_game.isOnline() then return end
    -- While the client updates, only the update window is shown.
    local updater = modules.client_nexusupdate
    if updater and updater.isBusy and updater.isBusy() then
        panel:hide()
        if not updateWait then
            updateWait = scheduleEvent(function() updateWait = nil placeLogin() end, 300)
        end
        return
    end
    local list = modules.client_entergame and modules.client_entergame.CharacterList
    if list and list.isVisible and list.isVisible() then return end
    panel:show()
    pullForm()
end

-- ------------------------------------------------------------ tabs
local setTab
local function selectProfile(profile)
    local box = hiddenField('profileComboBox')
    if box and profile then box:setCurrentOptionByData(profile.id) end
    if panel and profile then
        local card = panel.content.play.card
        card.filling = true
        card.server:setCurrentOptionByData(profile.id, true)
        card.filling = false
    end
    pullForm()
    setTab('play')
end

local function clearList(list)
    for _, child in ipairs(list:getChildren()) do child:destroy() end
end

local function profileRow(list, profile, actionText, action, website)
    local row = g_ui.createWidget('LauncherRow', list)
    row.name:setText(profile.name or profile.id)
    row.host:setText(hostOf(profile.loginUrl ~= '' and profile.loginUrl or profile.host))
    row.version:setText(tostring(profile.clientVersion or ''))
    row.rate:setText('')
    row.online:setText('')
    row.action:setText(actionText)
    row.action.onClick = action
    if website then
        row.website.onClick = function() openUrl(websiteOf(profile)) end
    else
        row.website:hide()
    end
    return row
end

local function fillForge()
    local list = panel.content.forge.profiles
    clearList(list)
    local manager = profiles()
    for _, profile in ipairs(manager and manager.getSortedProfiles() or {}) do
        profileRow(list, profile, tr('Play'), function() selectProfile(profile) end, true)
    end
end

local function fillAccounts()
    local list = panel.content.accounts.list
    clearList(list)
    local manager = profiles()
    for _, profile in ipairs(manager and manager.getSortedProfiles() or {}) do
        profileRow(list, profile, tr('Create account'), function() openUrl(websiteOf(profile)) end, false).action:setWidth(110)
    end
end

-- ------------------------------------------------------------ otservlist.org
local function parseList(html)
    local result = {}
    for row in html:gmatch('<tr id="[%a]*">(.-)</tr>') do
        local cells = {}
        for cell in row:gmatch('<t[hd][^>]*>(.-)</t[hd]>') do cells[#cells + 1] = cell end
        local id, host = (cells[2] or ''):match('href="/ots/(%d+)">([^<]+)</a>')
        if id then
            local online, record, max = (cells[5] or ''):match('(%d+)%s*%((%d+)%)%s*/%s*(%d+)')
            result[#result + 1] = {
                id = id,
                host = decode(host),
                country = (cells[1] or ''):match('alt="(%a+)') or '',
                name = decode(cells[4]),
                online = tonumber(online) or 0,
                max = tonumber(max) or 0,
                uptime = decode(cells[6]),
                rate = decode(cells[8]),
                type = decode(cells[9]),
                version = (decode(cells[10]):gsub('[%[%]%s]', '')),
            }
        end
    end
    local pages = 1
    for number in html:gmatch('list%-[%w_]+%-%a+%-(%d+)%.html') do pages = math.max(pages, tonumber(number) or 1) end
    return result, pages
end

local function showServers()
    local box = panel.content.servers
    local list = box.list
    clearList(list)
    local query = box.search:getText():lower()
    local shown = 0
    for _, server in ipairs(servers.rows) do
        local text = (server.name .. ' ' .. server.host .. ' ' .. server.country .. ' ' .. server.type .. ' ' .. server.version):lower()
        if query == '' or text:find(query, 1, true) then
            shown = shown + 1
            local row = g_ui.createWidget('LauncherRow', list)
            row.name:setText(server.name ~= '' and server.name or server.host)
            row.host:setText(server.host .. '  ·  ' .. server.country .. '  ·  ' .. server.type)
            row.version:setText(server.version)
            row.rate:setText(server.rate)
            row.online:setText(server.online .. ' / ' .. server.max)
            row.website.onClick = function() openUrl('https://otservlist.org/adv/link/' .. server.id) end
            row.onDoubleClick = function() openUrl('https://otservlist.org/ots/' .. server.id) return true end
            row:setTooltip(tr('Double click: server page on otservlist.org') .. '\nUptime ' .. server.uptime)
            local profile = profileForHost(server.host)
            if profile then
                row.action:setText(tr('Play'))
                row.action.onClick = function() selectProfile(profile) end
            else
                row.action:setText(tr('Add server'))
                row.action.onClick = function() setTab('forge') end
            end
        end
    end
    box.page:setText(servers.page .. ' / ' .. (servers.pages or 1))
    box.status:setText(string.format('%d servers on this page  ·  source: otservlist.org', shown))
end

local function loadServers()
    if not g_http or not g_http.get or not HTTP then
        panel.content.servers.status:setText(tr('This client cannot download pages.'))
        return
    end
    local url = string.format('https://otservlist.org/list-%s-%d.html', servers.sort, servers.page)
    panel.content.servers.status:setText(tr('Loading') .. ' ' .. url .. ' ...')
    local operation = g_http.get(url, 15)
    servers.loading = operation
    HTTP.operations[operation] = { type = 'get', url = url, callback = function(data, err)
        if servers.loading ~= operation or not panel or panel:isDestroyed() then return end
        servers.loading = nil
        if err or type(data) ~= 'string' or data == '' then
            panel.content.servers.status:setText(tr('Could not load otservlist.org') .. ' (' .. tostring(err or 'empty') .. ')')
            return
        end
        local rows, pages = parseList(data)
        servers.rows, servers.pages = rows, pages
        if #rows == 0 then
            panel.content.servers.status:setText(tr('otservlist.org answered, but no servers were found (page changed?).'))
        end
        showServers()
    end }
end

setTab = function(name)
    tab = name
    for key, button in pairs({ play = panel.sidebar.tabPlay, servers = panel.sidebar.tabServers, forge = panel.sidebar.tabForge, accounts = panel.sidebar.tabAccounts }) do
        button:setOn(key == name)
    end
    panel.content.play:setVisible(name == 'play')
    panel.content.servers:setVisible(name == 'servers')
    panel.content.forge:setVisible(name == 'forge')
    panel.content.accounts:setVisible(name == 'accounts')
    local window = enterGameWindow()
    if window then window:hide() end
    if name == 'play' then pullForm() end
    if name == 'servers' and #servers.rows == 0 and not servers.loading then loadServers() end
    if name == 'forge' then fillForge() end
    if name == 'accounts' then fillAccounts() end
end

local function openForge()
    local path = g_resources.getWorkDir() .. 'Nexus Studio/Sync/Nexus Studio Sync.exe'
    if g_platform.fileExists and not g_platform.fileExists(path) then
        displayErrorBox(tr('Server Forge'), tr('The Server Forge program was not found:') .. '\n' .. path)
        return
    end
    if not g_platform.spawnProcess(path, {}) then
        displayErrorBox(tr('Server Forge'), tr('Server Forge could not be started.'))
    end
end

-- ------------------------------------------------------------ module
local function onGameStart() if panel then panel:hide() end end
-- After the game the client shows the character list (launcher stays
-- hidden) or its login window (placeLogin brings the launcher back).
local function onGameEnd() end

function init()
    g_ui.importStyle('launcher')
    local root = g_ui.getRootWidget()
    panel = g_ui.createWidget('LauncherPanel', root)
    panel:setId('launcherPanel')
    -- Above the background picture, below every window.
    panel:lower()
    local background = root:getChildById('background')
    if background then background:lower() end
    center()
    connect(root, { onGeometryChange = function() center() end })

    local card = panel.content.play.card
    fillServerBox()
    card.server.onOptionChange = function(_, _, data)
        if card.filling then return end
        local manager = profiles()
        local profile = manager and manager.getProfile(tostring(data or ''))
        if profile then selectProfile(profile) end
    end
    -- Email and password are hidden until "Show" is pressed.
    local function toggle(edit, button)
        local hidden = not edit:isTextHidden()
        edit:setTextHidden(hidden)
        button:setText(hidden and tr('Show') or tr('Hide'))
    end
    card.showPassword.onClick = function() toggle(card.password, card.showPassword) end
    card.showEmail.onClick = function() toggle(card.email, card.showEmail) end
    card.login.onClick = doLogin
    local function enterLogs(_, keyCode)
        if keyCode == KeyEnter or keyCode == KeyReturn then doLogin() return true end
        return false
    end
    card.email.onKeyPress = enterLogs
    card.password.onKeyPress = enterLogs
    card.createAccount.onClick = function()
        local profile = currentProfile()
        if profile then openUrl(websiteOf(profile)) end
    end

    local side = panel.sidebar
    side.footer:setText('')
    side.tabPlay.onClick = function() setTab('play') end
    side.tabServers.onClick = function() setTab('servers') end
    side.tabForge.onClick = function() setTab('forge') end
    side.tabAccounts.onClick = function() setTab('accounts') end

    local box = panel.content.servers
    for _, sort in ipairs(SORTS) do box.sort:addOption(sort[1], sort[2]) end
    box.sort.onOptionChange = function(_, _, data)
        if data and data ~= servers.sort then servers.sort, servers.page = data, 1 loadServers() end
    end
    box.search.onTextChange = function() showServers() end
    box.prev.onClick = function() if servers.page > 1 then servers.page = servers.page - 1 loadServers() end end
    box.next.onClick = function() if servers.page < (servers.pages or 1) then servers.page = servers.page + 1 loadServers() end end
    box.refresh.onClick = loadServers

    local forge = panel.content.forge
    forge.open.onClick = openForge
    forge.reload.onClick = function()
        local manager = profiles()
        if manager and manager.reload then pcall(manager.reload) end
        fillForge()
    end

    -- The login window is placed by the launcher while it is active.
    local EG = entergame()
    if EG then
        savedPlace = EG.placeUnderLogo
        EG.placeUnderLogo = function()
            if savedPlace then savedPlace() end
            scheduleEvent(placeLogin, 10)
        end
    end
    connect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
    setTab('play')
    if g_game.isOnline() then panel:hide() else placeLogin() end
    -- An update can start a moment after the start: the launcher steps aside.
    updateWatch = cycleEvent(function()
        local updater = modules.client_nexusupdate
        if panel and panel:isVisible() and updater and updater.isBusy and updater.isBusy() then placeLogin() end
    end, 300)
end

function terminate()
    if updateWait then removeEvent(updateWait) updateWait = nil end
    if updateWatch then removeEvent(updateWatch) updateWatch = nil end
    if not panel then return end
    disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
    local EG = entergame()
    if EG and savedPlace then EG.placeUnderLogo = savedPlace end
    panel:destroy()
    panel = nil
end
