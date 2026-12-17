-- Start screen of the client:
--   Login (middle of the screen) - Account Name / Email, Password, Server.
--     It drives the client's own login window, which stays hidden.
--   Buttons at the bottom (one group): Servers (list from otservlist.org),
--     Server Forge (adds a server / profiles), Account Maker (create an
--     account on the server's website), Client Settings (client options).
--   Character list and the "connecting / loading" boxes in the same style.
local card, bar, win, chars
local hideWeb, showWeb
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
-- The Servers / Server Forge window: its size and place (or full screen)
-- are remembered between sessions; it always stays on the screen above the
-- button bar.
local WIN_MIN = { width = 620, height = 380 }
local function windowRect()
    local node = g_settings.getNode('launcherWindow') or {}
    return node
end
local function saveWindowRect()
    if not win then return end
    local node = windowRect()
    if not node.full then
        node.x, node.y = win:getX(), win:getY()
        node.width, node.height = win:getWidth(), win:getHeight()
    end
    g_settings.setNode('launcherWindow', node)
end
function placeWindow()
    if not win or not bar then return end
    local root = g_ui.getRootWidget()
    local areaHeight = root:getHeight() - bar:getHeight() - 34
    local node = windowRect()
    local width, height, x, y
    if node.full then
        width, height, x, y = root:getWidth() - 20, areaHeight - 10, 10, 10
    else
        width = math.max(WIN_MIN.width, tonumber(node.width) or 820)
        height = math.max(WIN_MIN.height, tonumber(node.height) or 540)
        width = math.min(width, root:getWidth() - 20)
        height = math.min(height, areaHeight - 10)
        x = tonumber(node.x) or math.floor((root:getWidth() - width) / 2)
        y = tonumber(node.y) or math.floor((areaHeight - height) / 2)
        x = math.max(0, math.min(x, root:getWidth() - width))
        y = math.max(0, math.min(y, areaHeight - height))
    end
    win:setSize({ width = width, height = height })
    win:setPosition({ x = x, y = y })
    if win.maximize then
        win.maximize.back:setVisible(node.full == true)
        win.maximize:setTooltip(node.full and tr('Restore size') or tr('Full screen'))
        win.grip:setVisible(not node.full)
    end
end

local function setupWindowFrame()
    win.maximize.onClick = function()
        local node = windowRect()
        if not node.full then saveWindowRect() node = windowRect() end
        node.full = not node.full
        g_settings.setNode('launcherWindow', node)
        placeWindow()
        if syncBrowserBounds then addEvent(syncBrowserBounds) end
    end
    -- Resize with the corner grip.
    local grip = win.grip
    grip.onMousePress = function(self, mousePos, button)
        if button ~= MouseLeftButton then return false end
        self.dragFrom = { x = mousePos.x, y = mousePos.y, width = win:getWidth(), height = win:getHeight() }
        self:grabMouse()
        return true
    end
    grip.onMouseMove = function(self, mousePos)
        local from = self.dragFrom
        if not from then return false end
        local root = g_ui.getRootWidget()
        local maxW = root:getWidth() - win:getX() - 4
        local maxH = root:getHeight() - bar:getHeight() - 34 - win:getY()
        win:setSize({
            width = math.max(WIN_MIN.width, math.min(maxW, from.width + mousePos.x - from.x)),
            height = math.max(WIN_MIN.height, math.min(maxH, from.height + mousePos.y - from.y)),
        })
        if syncBrowserBounds then syncBrowserBounds() end
        return true
    end
    grip.onMouseRelease = function(self)
        if not self.dragFrom then return false end
        self.dragFrom = nil
        self:ungrabMouse()
        saveWindowRect()
        return true
    end
    -- Move by dragging the title strip.
    win.onMousePress = function(self, mousePos, button)
        if button ~= MouseLeftButton or windowRect().full then return false end
        if mousePos.y - self:getY() > 34 or self:getChildByPos(mousePos) ~= nil and self:getChildByPos(mousePos) ~= self.title then return false end
        self.moveFrom = { x = mousePos.x - self:getX(), y = mousePos.y - self:getY() }
        self:grabMouse()
        return true
    end
    win.onMouseMove = function(self, mousePos)
        if not self.moveFrom then return false end
        local root = g_ui.getRootWidget()
        local x = math.max(0, math.min(mousePos.x - self.moveFrom.x, root:getWidth() - self:getWidth()))
        local y = math.max(0, math.min(mousePos.y - self.moveFrom.y, root:getHeight() - bar:getHeight() - 34 - self:getHeight()))
        self:setPosition({ x = x, y = y })
        if syncBrowserBounds then syncBrowserBounds() end
        return true
    end
    win.onMouseRelease = function(self)
        if not self.moveFrom then return false end
        self.moveFrom = nil
        self:ungrabMouse()
        saveWindowRect()
        return true
    end
end

-- The login window ends right below its Login button.
-- Only measured while shown (hidden widgets keep old positions) and only
-- trusted when the result is a sane height.
local function fitCard()
    if not card or card:isDestroyed() or not card:isVisible() then return end
    local need = card.login:getY() + card.login:getHeight() - card:getY() + card:getPaddingBottom()
    if need >= 260 and need <= 420 and math.abs(need - card:getHeight()) > 1 then card:setHeight(need) end
end

local function center()
    if not card or card:isDestroyed() then return end
    local root = g_ui.getRootWidget()
    card:setPosition({ x = math.floor((root:getWidth() - card:getWidth()) / 2), y = math.floor((root:getHeight() - card:getHeight()) / 2) })
    bar:setPosition({ x = math.floor((root:getWidth() - bar:getWidth()) / 2), y = root:getHeight() - bar:getHeight() - 24 })
    placeWindow()
    if chars then
        local h = math.min(420, root:getHeight() - 40)
        chars:setHeight(h)
        chars:setPosition({ x = math.floor((root:getWidth() - chars:getWidth()) / 2), y = math.floor((root:getHeight() - h) / 2) })
    end
end

-- The login window is drawn only once it is filled in and has its final
-- height; its first frames used to flash with empty fields and a wrong size.
local revealEvent
local fillServerBox, pullForm
local REVEAL_STEP_MS = 40
local REVEAL_TRIES = 10
local function reveal(tries)
    revealEvent = nil
    if not card or card:isDestroyed() or not card:isVisible() then return end
    if card.server:getText() == '' and tries > 0 then
        fillServerBox()
        pullForm()
        revealEvent = scheduleEvent(function() reveal(tries - 1) end, REVEAL_STEP_MS)
        return
    end
    card:updateLayout()
    fitCard()
    center()
    card:setOpacity(1)
    bar:setOpacity(1)
    -- Safety check only: does nothing when the size is already right.
    scheduleEvent(function() fitCard() center() end, 120)
end

-- Login + button bar (+ an open window) together.
local function showStart(visible)
    if not card then return end
    if revealEvent then removeEvent(revealEvent) revealEvent = nil end
    if visible then
        card:setOpacity(0)
        bar:setOpacity(0)
    end
    card:setVisible(visible)
    bar:setVisible(visible)
    if not visible then
        hideWeb(false)
        win:hide()
    end
    if visible then
        center()
        revealEvent = scheduleEvent(function() reveal(REVEAL_TRIES) end, REVEAL_STEP_MS)
    end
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
pullForm = function()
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

fillServerBox = function()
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
    local option = card.server:getCurrentOption()
    local id = option and option.data
    if not id or id == '' or not profiles() or not profiles().getProfile(id) then
        displayErrorBox(tr('Profile Error'), tr('Add or select a server in Server Forge first.'))
        return
    end
    local selected = currentProfile()
    if not selected or selected.id ~= id then
        -- Never submit credentials from one form to another server.
        refreshServers(id)
        displayErrorBox(tr('Profile Error'), tr('Server selection refreshed. Check the server and account before logging in.'))
        return
    end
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
        profileRow(list, profile, tr('Create account'), function() showWeb(websiteOf(profile), 'servers', 'https://otservlist.org/') end, false).action:setWidth(110)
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
            row.host:setText(server.host .. '  |  ' .. server.country .. '  |  ' .. server.type)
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
    box.status:setText(string.format('%d servers on this page  |  source: otservlist.org', shown))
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
            local text = tostring(err or 'empty')
            if text:find('403', 1, true) then
                win.content.servers.status:setText(tr('otservlist.org does not allow programs to read its list (403). Use "Open in browser".'))
            else
                win.content.servers.status:setText(tr('Could not load otservlist.org') .. ' (' .. text .. ')')
            end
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

-- ------------------------------------------------------------ built-in browser
-- A real web page (Edge WebView2, new client exe) inside the Servers and
-- Account Maker windows. Without it the client's own list / the system
-- browser are used.
local web = { from = nil, home = nil, event = nil }
-- Asked every time (the exe caches the answer); only when Servers opens.
local function browserReady()
    return g_browser ~= nil and g_browser.isAvailable ~= nil and g_browser.isAvailable() == true
end

local function viewRect()
    local view = win.content.web.view
    local root = g_ui.getRootWidget()
    local size = g_window.getSize()
    local sx = size.width / math.max(1, root:getWidth())
    local sy = size.height / math.max(1, root:getHeight())
    local r = view:getRect()
    return math.floor((r.x + 1) * sx + 0.5), math.floor((r.y + 1) * sy + 0.5),
        math.floor((r.width - 2) * sx + 0.5), math.floor((r.height - 2) * sy + 0.5)
end

-- The page follows the window at once while it is moved or resized.
function syncBrowserBounds()
    if not web.opened or not win or not win:isVisible() or not win.content.web:isVisible() then return end
    -- Children are placed lazily; place them now so the page gets this frame's rectangle.
    win:updateLayout() win.content:updateLayout() win.content.web:updateLayout()
    local x, y, w, h = viewRect()
    g_browser.setBounds(x, y, w, h)
end

local function webTick()
    if not win or not win:isVisible() or not win.content.web:isVisible() then return end
    local box = win.content.web
    local x, y, w, h = viewRect()
    g_browser.setBounds(x, y, w, h)
    if not box.address:isFocused() then
        local url = g_browser.getUrl()
        if url ~= '' then web.lastUrl = url end
        if url ~= '' and url ~= box.address:getText() then box.address:setText(url) end
    end
    box.back:setEnabled(g_browser.canGoBack())
    box.forward:setEnabled(g_browser.canGoForward())
    local err = g_browser.getError()
    if err ~= '' then
        box.status:setText(tr('Browser error') .. ': ' .. err)
    elseif g_browser.isLoading() then
        box.status:setText(tr('Loading...'))
    else
        box.status:setText(g_browser.getTitle())
    end
end

hideWeb = function(close)
    if web.event then removeEvent(web.event) web.event = nil end
    -- The browser is touched only after it was opened in this session.
    if web.opened then
        if close then g_browser.close() web.opened = nil else g_browser.hide() end
    end
    if win and not win:isDestroyed() then win.content.web:hide() end
end

showWeb = function(url, from, home)
    if not browserReady() then openUrl(url) return end
    web.from, web.home = from, home or url
    local box = win.content.web
    win.content.servers:hide()
    win.content.accounts:hide()
    win.content.forge:hide()
    box:show()
    box.address:setText(url)
    box.status:setText(tr('Loading...'))
    -- The view gets its place in the next frames.
    scheduleEvent(function()
        if not box:isVisible() then return end
        local x, y, w, h = viewRect()
        web.opened = true
        g_browser.open(url, x, y, w, h)
    end, 40)
    if web.event then removeEvent(web.event) end
    web.event = cycleEvent(webTick, 200)
end

local TITLES = { servers = 'BROWSER', forge = 'SERVER FORGE' }
setTab = function(name)
    tab = name
    for key, button in pairs({ servers = bar.servers, forge = bar.forge }) do
        button:setOn(key == name)
    end
    if name == 'play' then win:hide() else
        win.title:setText(tr(TITLES[name] or ''))
        win:show() win:raise() win:focus()
    end
    hideWeb(false)
    -- Servers: the built-in browser (otservlist.org + your servers'
    -- websites); without it the list of your servers.
    win.content.servers:hide()
    win.content.forge:setVisible(name == 'forge')
    win.content.accounts:setVisible(name == 'servers' and not browserReady())
    local window = enterGameWindow()
    if window then window:hide() end
    if name == 'play' then pullForm() end
    if name == 'servers' and browserReady() then
        showWeb(web.lastUrl or 'https://otservlist.org/', 'servers', 'https://otservlist.org/')
    elseif name == 'servers' then
        fillAccounts()
    end
    if name == 'forge' then fillForge() end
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

-- ------------------------------------------------------------ character list
-- The client's character window stays hidden; this one shows its rows and
-- drives it (select, Play, Back, auto reconnect).
local function characterList()
    return modules.client_entergame and CharacterList
end

local charRows = {}
local function selectRow(row)
    for _, other in ipairs(charRows) do other:setOn(other == row) end
    if row then
        chars.selected = row
        chars.list:ensureChildVisible(row)
        local CL = characterList()
        if CL and CL.selectCharacter then CL.selectCharacter(row.source) end
    end
end

local function playSelected()
    local CL = characterList()
    if not CL or not chars.selected then return end
    CL.selectCharacter(chars.selected.source)
    CL.doLogin()
end

local function reconnectText(on)
    chars.reconnect:setText(tr('Auto reconnect') .. ': ' .. (on and tr('On') or tr('Off')))
    chars.reconnect:setOn(on)
end

local PVP_TYPES = { [0] = 'Open PvP', [1] = 'Optional PvP', [2] = 'Hardcore PvP', [3] = 'Retro Open PvP', [4] = 'Retro Hardcore PvP' }
local function pvpText(value)
    if value == nil then return '' end
    local label = PVP_TYPES[tonumber(value) or -1]
    if label then return tr(label) end
    return type(value) == 'string' and value or ''
end

local function outfitsShown()
    local options = modules.client_options
    local value = options and options.getOption and options.getOption('showOutfitsOnList')
    return value ~= false and value ~= 0 and value ~= 'false'
end

-- Main character: chosen here (one per account), remembered in the client.
local function accountKey()
    local field = hiddenField('accountNameTextEdit')
    local text = field and field:getText() or ''
    return 'a' .. text:lower():gsub('[^%w]', '_')
end
local function mainCharacter()
    local node = g_settings.getNode('launcherMainCharacter') or {}
    local value = node[accountKey()]
    return value ~= '' and value or nil
end
local function setMainCharacter(value)
    local node = g_settings.getNode('launcherMainCharacter') or {}
    node[accountKey()] = value
    g_settings.setNode('launcherMainCharacter', node)
    g_settings.save()
end
local function charKey(source)
    return tostring(source.characterName or '') .. '|' .. tostring(source.worldName or '')
end

local function fillChars()
    local CL = characterList()
    if not CL or not CL.getCharacterWidgets then return end
    chars.list:destroyChildren()
    charRows = {}
    chars.selected = nil
    local window = CL.getWindow and CL.getWindow()
    local hiddenList = window and window:getChildById('characters')
    local focused = hiddenList and hiddenList:getFocusedChild()
    for _, source in ipairs(CL.getCharacterWidgets()) do
        local info = source.characterInfo or {}
        local row = g_ui.createWidget('LauncherCharRow', chars.list)
        row.source = source
        row.name:setText(tostring(source.characterName or info.name or ''))
        row.main:setVisible(false)
        local details = {}
        if info.level then details[#details + 1] = tr('Level') .. ' ' .. tostring(info.level) end
        if info.vocation and tostring(info.vocation) ~= '' then details[#details + 1] = tostring(info.vocation) end
        row.info:setText(table.concat(details, '   '))
        row.world:setText(tostring(source.worldName or info.worldName or ''))
        row.pvp:setText(pvpText(info.pvptype))
        if info.dailyreward ~= nil then
            local collected = tonumber(info.dailyreward) == 0
            row.daily:setImageSource(collected and '/images/game/entergame/dailyreward_collected' or '/images/game/entergame/dailyreward_notcollected')
            row.daily:setTooltip(collected and tr('Daily reward collected') or tr('Daily reward available'))
        else
            row.daily:hide() row.daily:setWidth(0)
        end
        if info.hidden then row.hidden:setTooltip(tr('Hidden character')) else row.hidden:hide() row.hidden:setWidth(0) end
        if outfitsShown() and info.outfitid and tonumber(info.outfitid) and tonumber(info.outfitid) > 0 then
            row.outfit:setOutfit({
                type = info.outfitid, head = info.headcolor or 0, body = info.torsocolor or 0,
                legs = info.legscolor or 0, feet = info.detailcolor or 0, addons = info.addonsflags or 0,
            })
        else
            row.outfit:setWidth(0)
            row.name:setMarginLeft(10)
        end
        row.onClick = function() selectRow(row) return true end
        row.onDoubleClick = function() selectRow(row) playSelected() return true end
        charRows[#charRows + 1] = row
        if source == focused then chars.selected = row end
    end
    -- One main character: the chosen one, or the server's when it marks
    -- exactly one. It is listed first and selected when the list opens.
    local chosen = mainCharacter()
    local mainRow
    for _, row in ipairs(charRows) do if chosen and charKey(row.source) == chosen then mainRow = row end end
    if not mainRow and not chosen then
        local marked = {}
        for _, row in ipairs(charRows) do
            local info = row.source.characterInfo or {}
            if info.main == true or info.main == 1 then marked[#marked + 1] = row end
        end
        if #marked == 1 then mainRow = marked[1] end
    end
    if mainRow then
        mainRow.main:setVisible(true)
        chars.list:moveChildToIndex(mainRow, 1)
        for i, r in ipairs(charRows) do if r == mainRow then table.remove(charRows, i) break end end
        table.insert(charRows, 1, mainRow)
        if not chars.opened then chars.selected = mainRow end
    end
    chars.opened = true
    selectRow(chars.selected or charRows[1])
    chars.account:setText(CL.getAccountText and CL.getAccountText() or '')
    reconnectText(g_settings.getBoolean('autoReconnect', false))
    chars.showOutfits:setText(outfitsShown() and tr('Hide outfits') or tr('Show outfits'))
end

local function showChars()
    local CL = characterList()
    if not chars or not CL then return end
    local window = CL.getWindow and CL.getWindow()
    if window then window:hide() end
    if g_game.isOnline() then return end
    showStart(false)
    chars.opened = false
    fillChars()
    center()
    chars:show() chars:raise() chars:focus()
end

local function hideChars()
    if chars and chars:isVisible() then chars:hide() end
end

local function moveSelection(step)
    if #charRows == 0 then return end
    local index = 1
    for i, row in ipairs(charRows) do if row == chars.selected then index = i end end
    index = math.max(1, math.min(#charRows, index + step))
    selectRow(charRows[index])
end

-- Escape closes the list also when it lost the keyboard focus (e.g. to a
-- "connecting" box that is already gone). A focused window gets the key first.
local function escapeChars()
    if not chars or not chars:isVisible() or g_game.isOnline() then return end
    chars.back.onClick()
    return true
end

-- ------------------------------------------------------------ message boxes
-- Boxes before the game (connecting, character list loading, errors) get
-- the launcher look; a box with only "Cancel" shows a moving bar.
local savedDisplay
local function skinButton(button)
    button:setImageSource('')
    button:setFont('verdana-11px-rounded')
    button:setColor('#dfe8f3')
    button:setBorderWidth(1)
    button:setWidth(math.max(button:getWidth(), 90))
    button:setHeight(26)
    local function paint()
        if button:isDestroyed() then return end
        local hover = button:isHovered()
        button:setBackgroundColor(hover and '#21395a' or '#182638')
        button:setBorderColor(hover and '#4a86c0' or '#2f4a6a')
    end
    paint()
    connect(button, { onHoverChange = paint, onStyleApply = function() addEvent(paint) end })
end

local function skinBox(box, buttons)
    if not box or box:isDestroyed() then return end
    box:setImageSource('')
    box:setBackgroundColor('#121925f8')
    box:setBorderWidth(1)
    box:setBorderColor('#2b3a4d')
    local title = box:getChildById('title')
    if title then
        title:setOpacity(1) title:setColor('#ffffff') title:setFont('verdana-11px-rounded')
        title:setTextAlign(AlignTopLeft) title:setMarginLeft(15) title:setMarginTop(10)
        title:setText(tostring(title:getText() or ''):upper())
    end
    local content = box:getChildById('content')
    if content then content:setColor('#b9c4d2') end
    local separator = box:getChildById('messageBoxSeparator')
    if separator then separator:setImageSource('') separator:setBackgroundColor('#2b3a4d') separator:setHeight(1) end
    local holder = box:getChildById('holder')
    if holder then for _, button in ipairs(holder:getChildren()) do skinButton(button) end end
    box:setHeight(box:getHeight() + 6)
    local onlyCancel = #buttons == 1 and tostring(buttons[1].text or ''):lower() == 'cancel'
    if onlyCancel and content then
        local track = g_ui.createWidget('UIWidget', box)
        track:setId('loadingTrack')
        track:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        track:addAnchor(AnchorRight, 'parent', AnchorRight)
        track:addAnchor(AnchorTop, 'content', AnchorBottom)
        track:setMarginLeft(15) track:setMarginRight(15) track:setMarginTop(4)
        track:setHeight(3)
        track:setBackgroundColor('#1a2330')
        track:setPhantom(true)
        local fill = g_ui.createWidget('UIWidget', track)
        fill:addAnchor(AnchorTop, 'parent', AnchorTop)
        fill:addAnchor(AnchorBottom, 'parent', AnchorBottom)
        fill:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        fill:setWidth(70)
        fill:setBackgroundColor('#4a9ee8')
        fill:setPhantom(true)
        local step = 0
        local event
        -- Moves left and right inside the track (never outside the box).
        event = cycleEvent(function()
            if fill:isDestroyed() then removeEvent(event) return end
            step = step + 1
            local room = math.max(0, track:getWidth() - fill:getWidth())
            if room == 0 then return end
            local cycle = room * 2
            local p = (step * 5) % cycle
            fill:setMarginLeft(p <= room and p or cycle - p)
        end, 30)
        connect(box, { onDestroy = function() removeEvent(event) end })
    end
end

-- Called by Server Forge after a server was added / restored.
function refreshServers(selectId)
    -- Both lists must see the same catalog, including the first server installed.
    local EG = entergame()
    if EG and EG.refreshProfiles then EG.refreshProfiles(selectId) end
    if not card then return end
    fillServerBox()
    pullForm()
    local manager = profiles()
    local profile = selectId and manager and manager.getProfile(selectId)
    if profile then selectProfile(profile) end
end

-- ------------------------------------------------------------ module
local function onGameStart() showStart(false) hideChars() hideWeb(true) end
-- After the game the client shows the character list (launcher stays
-- hidden) or its login window (placeLogin brings the launcher back).
local function onGameEnd() end

function init()
    g_ui.importStyle('launcher')
    local root = g_ui.getRootWidget()
    card = g_ui.createWidget('LauncherLogin', root) card:setId('launcherLogin')
    bar = g_ui.createWidget('LauncherBar', root) bar:setId('launcherBar')
    card:hide() bar:hide() -- placeLogin() shows them when they are ready
    win = g_ui.createWidget('LauncherWindow', root) win:setId('launcherWindow') win:hide()
    setupWindowFrame()
    chars = g_ui.createWidget('LauncherChars', root) chars:setId('launcherCharacters') chars:hide()
    -- Above the background picture, below every other window.
    chars:lower() win:lower() bar:lower() card:lower()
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

    bar.servers.onClick = function()
        local forgeModule = modules.client_serverforge
        if forgeModule and forgeModule.hide then forgeModule.hide() bar.forge:setOn(false) end
        setTab(tab == 'servers' and win:isVisible() and 'play' or 'servers')
    end
    -- Server Forge: its own window (adds servers from their clients); the
    -- old profile list is used only if that module is missing.
    bar.forge.onClick = function()
        if g_forge then
            -- Loaded on first use only (never during the client start); the
            -- module table appears a moment after loading.
            if win:isVisible() then setTab('play') end
            local function open(tries)
                local forgeModule = modules.client_serverforge
                if forgeModule and forgeModule.toggle then
                    forgeModule.toggle()
                    bar.forge:setOn(forgeModule.isVisible and forgeModule.isVisible() or false)
                elseif tries > 0 then
                    pcall(g_modules.ensureModuleLoaded, 'client_serverforge')
                    scheduleEvent(function() open(tries - 1) end, 50)
                end
            end
            open(10)
        else
            setTab(tab == 'forge' and win:isVisible() and 'play' or 'forge')
        end
    end
    bar.settings.onClick = function()
        local options = modules.client_options
        if not options then return end
        if win:isVisible() then setTab('play') end
        if options.isVisible and options.isVisible() then options.hide()
        elseif options.toggle then options.toggle()
        elseif options.show then options.show() end
    end
    -- Updates: the update window with "Check for updates" / versions (the
    -- client's top menu with its own button is hidden on this screen).
    bar.updates.onClick = function()
        local updater = modules.client_nexusupdate
        if not updater or not updater.show then return end
        if win:isVisible() then setTab('play') end
        -- Only the update window is shown; closing it brings the login back
        -- (the updater's close button calls EnterGame.show()).
        local enter = modules.client_entergame and modules.client_entergame.EnterGame
        if enter and enter.hide then enter.hide() end
        updater.show()
        if updater.check and not (updater.isBusy and updater.isBusy()) then updater.check(false) end
    end
    win.close.onClick = function() setTab('play') end

    -- Character list.
    chars.play.onClick = playSelected
    chars.back.onClick = function()
        local CL = characterList()
        hideChars()
        if CL then CL.hide(true) end
    end
    chars.showOutfits.onClick = function()
        local options = modules.client_options
        if options and options.setOption then options.setOption('showOutfitsOnList', not outfitsShown()) end
        fillChars()
    end
    chars.setMain.onClick = function()
        if not chars.selected then return end
        local key = charKey(chars.selected.source)
        setMainCharacter(mainCharacter() == key and '' or key)
        fillChars()
    end
    chars.reconnect.onClick = function()
        local CL = characterList()
        if CL and CL.toggleAutoReconnect then reconnectText(CL.toggleAutoReconnect()) end
    end
    chars.onKeyPress = function(_, keyCode)
        if keyCode == KeyEnter or keyCode == KeyReturn then playSelected() return true end
        if keyCode == KeyEscape then chars.back.onClick() return true end
        if keyCode == KeyUp then moveSelection(-1) return true end
        if keyCode == KeyDown then moveSelection(1) return true end
        return false
    end
    g_keyboard.bindKeyPress('Escape', escapeChars)
    if CharacterList then
        CharacterList.onShown = showChars
        CharacterList.onHidden = hideChars
        CharacterList.customVisible = function() return chars ~= nil and chars:isVisible() end
        if CharacterList.getWindow and CharacterList.getWindow() and CharacterList.getWindow():isVisible() then showChars() end
    end

    -- Message boxes before the game.
    if UIMessageBox and UIMessageBox.display then
        savedDisplay = UIMessageBox.display
        UIMessageBox.display = function(title, message, buttons, ...)
            local box = savedDisplay(title, message, buttons, ...)
            if not g_game.isOnline() and chars then pcall(skinBox, box, buttons or {}) end
            return box
        end
    end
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
    box.browser.onClick = function()
        showWeb(string.format('https://otservlist.org/list-%s-%d.html', servers.sort, servers.page), 'servers', 'https://otservlist.org/')
    end
    local webBox = win.content.web
    webBox.back.onClick = function() g_browser.goBack() end
    webBox.forward.onClick = function() g_browser.goForward() end
    webBox.reload.onClick = function() g_browser.reload() end
    webBox.home.onClick = function() if web.home then g_browser.navigate(web.home) end end
    -- Like a normal browser's address bar: an address opens, anything else
    -- ("tiktok", "otservlist igla") is searched.
    local function addressToUrl(text)
        if text:match('^%a[%w+.-]*://') then return text end
        local host = text:match('^([^/%s]+)')
        if not text:find('%s') and host and (host:find('%.%a%a') or host:match('^localhost') or host:match('^%d+%.%d+%.%d+%.%d+')) then
            return text
        end
        local query = text:gsub('[^%w%-_%.~ ]', function(c) return string.format('%%%02X', c:byte()) end):gsub(' ', '+')
        return 'https://www.google.com/search?q=' .. query
    end
    local function go()
        local text = webBox.address:getText():gsub('^%s+', ''):gsub('%s+$', '')
        if text ~= '' then g_browser.navigate(addressToUrl(text)) end
    end
    webBox.go.onClick = go
    webBox.address.onKeyPress = function(_, keyCode)
        if keyCode == KeyEnter or keyCode == KeyReturn then go() return true end
        return false
    end
    win.content.accounts.browse.onClick = function() openUrl('https://otservlist.org/') end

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
            -- Hidden at once, so the client's own window is never drawn.
            local window = enterGameWindow()
            if card and window and window:isVisible() then window:hide() end
            if savedPlace then savedPlace() end
            scheduleEvent(placeLogin, 10)
        end
    end
    connect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
    setTab('play')
    if g_game.isOnline() then showStart(false) else placeLogin() end
    -- An update can start a moment after the start: the launcher steps aside.
    updateWatch = cycleEvent(function()
        local updater = modules.client_nexusupdate
        if card and card:isVisible() and updater and updater.isBusy and updater.isBusy() then placeLogin() end
    end, 300)
end

function terminate()
    if revealEvent then removeEvent(revealEvent) revealEvent = nil end
    if updateWait then removeEvent(updateWait) updateWait = nil end
    if updateWatch then removeEvent(updateWatch) updateWatch = nil end
    if not card then return end
    disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
    local EG = entergame()
    if EG and savedPlace then EG.placeUnderLogo = savedPlace end
    hideWeb(true)
    g_keyboard.unbindKeyPress('Escape', escapeChars)
    if savedDisplay then UIMessageBox.display = savedDisplay savedDisplay = nil end
    if CharacterList then CharacterList.onShown = nil CharacterList.onHidden = nil CharacterList.customVisible = nil end
    card:destroy() bar:destroy() win:destroy() chars:destroy()
    card, bar, win, chars = nil, nil, nil, nil
end
