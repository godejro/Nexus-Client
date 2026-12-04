-- Wiki of creatures and items: right-click > "Wiki: <name>" opens the page in
-- the built-in browser (Edge WebView2 in the client exe), in a window that
-- can be moved and resized. Without the built-in browser the page opens in
-- the system browser. Searches TibiaWiki (tibia.fandom.com); an exact name
-- goes straight to its page.
--
-- The same window is also the in-game Browser (top menu button, globe):
-- an address bar like a normal browser, Home = otservlist.org, and the
-- browser's saved logins. Closing the window closes the browser itself, so
-- it uses no memory while it is not open (also when the client goes to tray).
local window, tick, button
local opened = false
local mode = 'wiki'
local HOME = 'https://otservlist.org/'
local WIKI = 'https://tibia.fandom.com/wiki/Special:Search?go=Go&search='

local function encode(text)
  return (tostring(text):gsub('[^%w%-%._~ ]', function(c) return string.format('%%%02X', c:byte()) end):gsub(' ', '+'))
end

local function urlFor(name) return WIKI .. encode(name) end

-- Address bar: an address opens, anything else is searched.
local function addressToUrl(text)
  if text:match('^%a[%w+.-]*://') then return text end
  local host = text:match('^([^/%s]+)')
  if not text:find('%s') and host and (host:find('%.%a%a') or host:match('^localhost') or host:match('^%d+%.%d+%.%d+%.%d+')) then
    return text
  end
  return 'https://www.google.com/search?q=' .. encode(text)
end

local function browserReady()
  return g_browser ~= nil and g_browser.isAvailable ~= nil and g_browser.isAvailable() == true
end

-- Name to look up for a creature (not players) or an item; nil if unknown.
function nameOf(thing)
  if not thing then return nil end
  local ok, name = pcall(function()
    if thing:isCreature() then
      if thing:isPlayer() then return nil end
      return thing:getName()
    elseif thing:isItem() then
      local id = thing:getId()
      local value = g_things.getCyclopediaItemName and g_things.getCyclopediaItemName(id) or ''
      if value == '' then
        local thingType = g_things.getThingType(id, ThingCategoryItem)
        value = thingType and thingType:getName() or ''
      end
      return value
    end
  end)
  if not ok or type(name) ~= 'string' or name == '' then return nil end
  return name:gsub('^%l', string.upper)
end

local function viewRect()
  local view = window.view
  local root = g_ui.getRootWidget()
  local size = g_window.getSize()
  local sx = size.width / math.max(1, root:getWidth())
  local sy = size.height / math.max(1, root:getHeight())
  local r = view:getRect()
  return math.floor((r.x + 1) * sx + 0.5), math.floor((r.y + 1) * sy + 0.5),
    math.floor((r.width - 2) * sx + 0.5), math.floor((r.height - 2) * sy + 0.5)
end

local function syncBounds()
  if not opened or not window or not window:isVisible() then return end
  window:updateLayout()
  g_browser.setBounds(viewRect())
end

local function update()
  if not window or not window:isVisible() or not opened then return end
  syncBounds()
  window.back:setEnabled(g_browser.canGoBack())
  window.forward:setEnabled(g_browser.canGoForward())
  local err = g_browser.getError()
  if err ~= '' then
    window.status:setText(tr('Browser error') .. ': ' .. err)
  elseif g_browser.isLoading() then
    window.status:setText(tr('Loading...'))
  else
    window.status:setText(g_browser.getTitle())
  end
  if mode == 'browser' and not window.search:isFocused() then
    local url = g_browser.getUrl()
    if url ~= '' and url ~= window.search:getText() then window.search:setText(url) end
  end
end

function close()
  if tick then removeEvent(tick) tick = nil end
  if opened then pcall(g_browser.close) opened = false end
  if window then window:hide() end
  if button then button:setOn(false) end
end

local function setMode(newMode)
  mode = newMode
  window:setText(mode == 'browser' and tr('Browser') or tr('Wiki'))
  window.go:setText(mode == 'browser' and tr('Go') or tr('Search'))
  window.home:setVisible(mode == 'browser')
  window.reload:setVisible(mode == 'browser')
  window.external:setVisible(mode ~= 'browser')
  if button then button:setOn(mode == 'browser') end
end

local function navigate(url)
  if not browserReady() then
    g_platform.openUrl(url)
    return
  end
  window:show() window:raise() window:focus()
  window.status:setText(tr('Loading...'))
  scheduleEvent(function()
    if not window:isVisible() then return end
    window:updateLayout()
    local x, y, w, h = viewRect()
    if opened and g_browser.isOpen() then
      g_browser.setBounds(x, y, w, h)
      g_browser.navigate(url)
    else
      g_browser.open(url, x, y, w, h)
    end
    opened = true
  end, 40)
  if not tick then tick = cycleEvent(update, 200) end
end

function open(name)
  if not name or name == '' then return end
  setMode('wiki')
  window.search:setText(name)
  navigate(urlFor(name))
end

function openBrowser(url)
  setMode('browser')
  url = url or HOME
  window.search:setText(url)
  navigate(url)
end

function toggleBrowser()
  if window:isVisible() and mode == 'browser' then close() else openBrowser() end
end

local function search()
  local text = window.search:getText():gsub('^%s+', ''):gsub('%s+$', '')
  if text == '' then return end
  if mode == 'browser' then navigate(addressToUrl(text)) else open(text) end
end

function init()
  window = g_ui.displayUI('wiki')
  window:hide()
  window.closeButton.onClick = close
  window.back.onClick = function() if opened then g_browser.goBack() end end
  window.forward.onClick = function() if opened then g_browser.goForward() end end
  window.go.onClick = search
  window.home.onClick = function() openBrowser(HOME) end
  window.reload.onClick = function() if opened then g_browser.reload() end end
  window.search.onKeyPress = function(_, keyCode)
    if keyCode == KeyEnter then search() return true end
    return false
  end
  window.external.onClick = function()
    local url = opened and g_browser.getUrl() or ''
    if url == '' then url = urlFor(window.search:getText()) end
    g_platform.openUrl(url)
  end
  -- The page follows the window at once while it is moved or resized.
  window.onGeometryChange = function() syncBounds() end
  connect(g_game, { onGameEnd = close })
  if browserReady() and modules.client_topmenu and modules.client_topmenu.addRightGameToggleButton then
    button = modules.client_topmenu.addRightGameToggleButton('browserButton', tr('Browser'), '/game_wiki/browser', toggleBrowser)
  end
  setMode('wiki')
end

function terminate()
  disconnect(g_game, { onGameEnd = close })
  close()
  if button then button:destroy() button = nil end
  if window then window:destroy() window = nil end
end
