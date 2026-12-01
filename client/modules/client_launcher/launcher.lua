-- Start screen of the client:
--   Login (middle of the screen) - Account Name / Email, Password, Server.
--     It drives the client's own login window, which stays hidden.
--   Buttons at the bottom (one group): Servers (list from otservlist.org),
--     Server Forge (adds a server / profiles), Account Maker (create an
--     account on the server's website). Each opens its own window.
local card, bar, win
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
-- The login window ends right below its Login button.
local function fitCard()
    if not card or card:isDestroyed() then return end
    local need = card.login:getY() + card.login:getHeight() - card:getY() + card:getPaddingBottom()
    if need > 120 and math.abs(need - card:getHeight()) > 1 then card:setHeight(need) end
end

local function center()
    if not card or card:isDestroyed() then return end
    local root = g_ui.getRootWidget()
    card:setPosition({ x = math.floor((root:getWidth() - card:getWidth()) / 2), y = math.floor((root:getHeight() - card:getHeight()) / 2) })
    bar:setPosition({ x = math.floor((root:getWidth() - bar:getWidth()) / 2), y = root:getHeight() - bar:getHeight() - 24 })
    local width = math.min(820, root:getWidth() - 40)
    local height = math.min(540, root:getHeight() - bar:getHeight() - 60)
    win:setSize({ width = width, height = height })
    win:setPosition({ x = math.floor((root:getWidth() - width) / 2), y = math.floor((root:getHeight() - bar:getHeight() - 24 - height) / 2) })
end

-- Login + button bar (+ an open window) together.
local function showStart(visible)
    if not card then return end
    card:setVisible(visible)
    bar:setVisible(visible)
    if not visible then win:hide() end
    if visible then center() fitCard() center() end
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
    if not card then return end
    local name, pass = hiddenField('accountNameTextEdit'), hiddenField('accountPasswordTextEdit')
    if name then card.email:setText(name:getText()) end
    if pass then card.password:setText(pass:getText()) end
    local remember, auto = hiddenField('rememberEmailBox'), hiddenField('autoLoginBox')
    if remember then card.remember:setChecked(remember:isChecked()) end
    if auto then card.autoLogin:setChecked(auto:isChecked()) end
end

local function pushForm()
    local name, pass = hiddenField('accountNameTextEdit'), hiddenField('accountPasswordTextEdit')
    if name then name:setText(card.email:getText()) end
    if pass then pass:setText(card.password:getText()) end
    local remember, auto = hiddenField('rememberEmailBox'), hiddenField('autoLoginBox')
    if remember then remember:setChecked(card.remember:isChecked()) end
    if auto then auto:setChecked(card.autoLogin:isChecked()) end
end

local function fillServerBox()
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
    showStart(false)
    EG.doLogin()
end

-- Called whenever the client wants to show its login window.
local updateWait
local updateWatch
local function placeLogin()
    local window = enterGameWindow()
    if window and window:isVisible() and card then window:hide() end
    if not card or g_game.isOnline() then return end
    -- While the client updates, only the update window is shown.
    local updater = modules.client_nexusupdate
    if updater and updater.isBusy and updater.isBusy() then
        showStart(false)
        if not updateWait then
            updateWait = scheduleEvent(function() updateWait = nil placeLogin() end, 300)
        end
        return
    end
    local list = modules.client_entergame and modules.client_entergame.CharacterList
    if list and list.isVisible and list.isVisible() then return end
    if not card:isVisible() then showStart(true) end
    pullForm()
end

-- ------------------------------------------------------------ tabs
local setTab
local function selectProfile(profile)
    local box = hiddenField('profileComboBox')
    if box and profile then box:setCurrentOptionByData(profile.id) end
    if card and profile then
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
    local list = win.content.forge.profiles
    clearList(list)
    local manager = profiles()
    for _, profile in ipairs(manager and manager.getSortedProfiles() or {}) do
        profileRow(list, profile, tr('Play'), function() selectProfile(profile) end, true)
    end
end

local function fillAccounts()
    local list = win.content.accounts.list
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
    local box = win.content.servers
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
        win.content.servers.status:setText(tr('This client cannot download pages.'))
        return
    end
    local url = string.format('https://otservlist.org/list-%s-%d.html', servers.sort, servers.page)
    win.content.servers.status:setText(tr('Loading') .. ' ' .. url .. ' ...')
    local operation = g_http.get(url, 15)
    servers.loading = operation
    HTTP.operations[operation] = { type = 'get', url = url, callback = function(data, err)
        if servers.loading ~= operation or not win or win:isDestroyed() then return end
        servers.loading = nil
        if err or type(data) ~= 'string' or data == '' then
            win.content.servers.status:setText(tr('Could not load otservlist.org') .. ' (' .. tostring(err or 'empty') .. ')')
            return
        end
        local rows, pages = parseList(data)
        servers.rows, servers.pages = rows, pages
        if #rows == 0 then
            win.content.servers.status:setText(tr('otservlist.org answered, but no servers were found (page changed?).'))
        end
        showServers()
    end }
end

local TITLES = { servers = 'SERVERS', forge = 'SERVER FORGE', accounts = 'ACCOUNT MAKER' }
setTab = function(name)
    tab = name
    for key, button in pairs({ servers = bar.servers, forge = bar.forge, accounts = bar.accounts }) do
        button:setOn(key == name)
    end
    if name == 'play' then win:hide() else
        win.title:setText(tr(TITLES[name] or ''))
        win:show() win:raise() win:focus()
    end
    win.content.servers:setVisible(name == 'servers')
    win.content.forge:setVisible(name == 'forge')
    win.content.accounts:setVisible(name == 'accounts')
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
local function onGameStart() showStart(false) end
-- After the game the client shows the character list (launcher stays
-- hidden) or its login window (placeLogin brings the launcher back).
local function onGameEnd() end

function init()
    g_ui.importStyle('launcher')
    local root = g_ui.getRootWidget()
    card = g_ui.createWidget('LauncherLogin', root) card:setId('launcherLogin')
    bar = g_ui.createWidget('LauncherBar', root) bar:setId('launcherBar')
    win = g_ui.createWidget('LauncherWindow', root) win:setId('launcherWindow') win:hide()
    -- Above the background picture, below every other window.
    win:lower() bar:lower() card:lower()
    local background = root:getChildById('background')
    if background then background:lower() end
    center()
    connect(root, { onGeometryChange = function() center() end })

    fillServerBox()
    card.server.onOptionChange = function(_, _, data)
        if card.filling then return end
        local manager = profiles()
        local profile = manager and manager.getProfile(tostring(data or ''))
        if profile then selectProfile(profile) end
    end
    -- Account / email and password are hidden until "Show" is pressed.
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

    bar.servers.onClick = function() setTab(tab == 'servers' and win:isVisible() and 'play' or 'servers') end
    bar.forge.onClick = function() setTab(tab == 'forge' and win:isVisible() and 'play' or 'forge') end
    bar.accounts.onClick = function() setTab(tab == 'accounts' and win:isVisible() and 'play' or 'accounts') end
    win.close.onClick = function() setTab('play') end
    win.onEscape = function() setTab('play') end

    local box = win.content.servers
    for _, sort in ipairs(SORTS) do box.sort:addOption(sort[1], sort[2]) end
    box.sort.onOptionChange = function(_, _, data)
        if data and data ~= servers.sort then servers.sort, servers.page = data, 1 loadServers() end
    end
    box.search.onTextChange = function() showServers() end
    box.prev.onClick = function() if servers.page > 1 then servers.page = servers.page - 1 loadServers() end end
    box.next.onClick = function() if servers.page < (servers.pages or 1) then servers.page = servers.page + 1 loadServers() end end
    box.refresh.onClick = loadServers

    local forge = win.content.forge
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
    if g_game.isOnline() then showStart(false) else placeLogin() end
    scheduleEvent(function() fitCard() center() end, 50)
    -- An update can start a moment after the start: the launcher steps aside.
    updateWatch = cycleEvent(function()
        local updater = modules.client_nexusupdate
        if card and card:isVisible() and updater and updater.isBusy and updater.isBusy() then placeLogin() end
    end, 300)
end

function terminate()
    if updateWait then removeEvent(updateWait) updateWait = nil end
    if updateWatch then removeEvent(updateWatch) updateWatch = nil end
    if not card then return end
    disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
    local EG = entergame()
    if EG and savedPlace then EG.placeUnderLogo = savedPlace end
    card:destroy() bar:destroy() win:destroy()
    card, bar, win = nil, nil, nil
end
