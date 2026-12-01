-- Wiki of creatures and items: right-click > "Wiki: <name>" opens the page in
-- the built-in browser (Edge WebView2 in the client exe), in a window that
-- can be moved and resized. Without the built-in browser the page opens in
-- the system browser. Searches TibiaWiki (tibia.fandom.com); an exact name
-- goes straight to its page.
local window, tick
local opened = false
local WIKI = 'https://tibia.fandom.com/wiki/Special:Search?go=Go&search='

local function encode(text)
  return (tostring(text):gsub('[^%w%-%._~ ]', function(c) return string.format('%%%02X', c:byte()) end):gsub(' ', '+'))
end

local function urlFor(name) return WIKI .. encode(name) end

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
end

function close()
  if tick then removeEvent(tick) tick = nil end
  if opened then pcall(g_browser.hide) end
  if window then window:hide() end
end

function open(name)
  if not name or name == '' then return end
  local url = urlFor(name)
  if not browserReady() then
    g_platform.openUrl(url)
    return
  end
  window.search:setText(name)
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

local function search()
  local text = window.search:getText():gsub('^%s+', ''):gsub('%s+$', '')
  if text ~= '' then open(text) end
end

function init()
  window = g_ui.displayUI('wiki')
  window:hide()
  window.closeButton.onClick = close
  window.back.onClick = function() if opened then g_browser.goBack() end end
  window.forward.onClick = function() if opened then g_browser.goForward() end end
  window.go.onClick = search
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
end

function terminate()
  disconnect(g_game, { onGameEnd = close })
  close()
  if window then window:destroy() window = nil end
end
