-- Alerts outside the game and automatic screenshots.
--
-- Phone / Discord: the alerts of client_tray (private message, player or GM
-- on screen, low health, death, disconnect, reconnect, bot standing still)
-- plus low mana, low capacity, level up and valuable drops are also sent to a
-- Discord channel (webhook URL) or to the ntfy app on the phone
-- (https://ntfy.sh/<topic>). Optional filtering limits these to when the client is minimized or
-- in the background.
--
-- Screenshots: level up, death, boss kill, valuable drop, skill up and player
-- kill are saved to auto_screenshots on every server. Servers from 11.80 that
-- ask for screenshots themselves keep doing it through game_notifications;
-- the same moment is not saved twice.
local KEY = 'clientAlerts.'
local DEFAULTS = {
  remote = false, url = '', away = false,
  r_pm = false, r_death = false, r_player = false, r_gm = false, r_lowhp = false, r_lowmana = false,
  r_lowcap = false, r_stuck = false, r_disconnect = false, r_reconnect = false, r_levelup = false, r_drop = false,
  lowhp = 30, lowmana = 20, lowcap = 50,
  shots = false, s_levelup = false, s_death = false, s_boss = false, s_drop = false, s_skill = false, s_pk = false,
  dropValue = 50000,
}
local REMOTE_COOLDOWN = 30000
local REMOTE_PER_MINUTE = 20
local SHOT_DIR = 'auto_screenshots'
-- ScreenshotType ids the server uses (game_notifications).
local SERVER_TYPES = { levelup = { 7 }, skill = { 12 }, death = { 5, 6 }, boss = { 4 }, drop = { 17 }, pk = { 9 } }

local settings = {}
local optionPanel, combined, trayPanel
local scanEvent
local lastRemote, sentTimes = {}, {}
local lowHpActive, lowManaActive, lowCapActive = false, false
local serverShots = {}
local attackedId

local function load()
  for key, default in pairs(DEFAULTS) do
    local name = KEY .. key
    if not g_settings.exists(name) then
      settings[key] = default
    elseif type(default) == 'boolean' then
      settings[key] = g_settings.getBoolean(name)
    elseif type(default) == 'number' then
      settings[key] = tonumber(g_settings.getNumber(name)) or default
    else
      settings[key] = g_settings.getString(name)
    end
  end
end

local function save(key, value)
  settings[key] = value
  g_settings.set(KEY .. key, value)
end

local function away()
  return (g_window.isInTray and g_window.isInTray()) or not g_window.hasFocus()
end

local function characterTitle()
  local player = g_game.isOnline() and g_game.getLocalPlayer()
  if not player then return 'Tibia' end
  local world = g_game.getWorldName and g_game.getWorldName() or ''
  return player:getName() .. (world ~= '' and (' (' .. world .. ')') or '')
end

local function setStatus(text, color)
  if not optionPanel then return end
  local status = optionPanel:recursiveGetChildById('status')
  if status then
    status:setText(text or '')
    status:setColor(color or '#a0a0a0')
  end
end

-- ------------------------------------------------------------------ sending
local function target(url)
  url = tostring(url or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if url:match('^https://discord%.com/api/webhooks/%d+/[%w_%-]+$') or url:match('^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$')
      or url:match('^https://ptb%.discord%.com/api/webhooks/%d+/[%w_%-]+$') or url:match('^https://canary%.discord%.com/api/webhooks/%d+/[%w_%-]+$') then
    return 'discord', url
  end
  local base, topic = url:match('^(https://[%w%.%-]+)/([%w_%-]+)$')
  if base and base:find('ntfy', 1, true) then return 'ntfy', base, topic end
  return nil
end

local function post(title, text, callback)
  local kind, url, topic = target(settings.url)
  if not kind then
    if callback then callback(false, tr('Paste a Discord webhook URL or https://ntfy.sh/<topic>.')) end
    return false
  end
  local data
  if kind == 'discord' then
    local content = '**' .. title .. '**\n' .. text
    if #content > 1900 then content = content:sub(1, 1900) .. '...' end
    data = { content = content, username = 'Game alerts', allowed_mentions = { parse = {} } }
  else
    data = { topic = topic, title = title, message = text }
  end
  local ok, err = pcall(HTTP.post, url, data, function(_, error)
    if callback then callback(not error or error == '', error) end
  end, false)
  if not ok and callback then callback(false, tostring(err)) end
  return ok
end

-- A single opt-in decision precedes either delivery channel.
function eventEnabled(kind)
  if type(kind) ~= 'string' or settings['r_' .. kind] ~= true then return false end
  if kind == 'lowhp' or kind == 'lowmana' or kind == 'lowcap' then
    return (settings[kind] or 0) > 0
  end
  return true
end

local function migrateEvents()
  if g_settings.getBoolean(KEY .. 'sharedEventsV1') then return end
  for key in pairs(DEFAULTS) do
    local kind = key:match('^r_(.+)$')
    if kind then
      local old = 'nexusTray.n_' .. kind
      if g_settings.exists(old) and not g_settings.getBoolean(old) then save(key,false) end
    end
  end
  if not g_settings.exists(KEY .. 'lowhp') and g_settings.exists('nexusTray.lowhp') then
    save('lowhp',math.max(0, math.min(90,tonumber(g_settings.getNumber('nexusTray.lowhp')) or 30)))
  end
  save('sharedEventsV1',true)
end

function remote(kind, title, text)
  if not settings.remote or settings.url == '' then return false end
  if not eventEnabled(kind) then return false end
  if settings.away and not away() then return false end
  local now = g_clock.millis()
  local key = tostring(kind) .. ':' .. tostring(text)
  if now - (lastRemote[key] or -REMOTE_COOLDOWN) < REMOTE_COOLDOWN then return false end
  local recent = {}
  for _, time in ipairs(sentTimes) do if now - time < 60000 then recent[#recent + 1] = time end end
  sentTimes = recent
  if #sentTimes >= REMOTE_PER_MINUTE then return false end
  lastRemote[key] = now
  sentTimes[#sentTimes + 1] = now
  return post(title or characterTitle(), tostring(text or ''))
end

-- Windows notification (client_tray) and phone/Discord together.
local function alert(kind, text)
  local tray = modules.client_tray
  if tray and tray.notify then
    tray.notify(kind, text)
  else
    remote(kind, characterTitle(), text)
  end
end

function sendTest()
  setStatus(tr('Sending...'))
  local sent = post(characterTitle(), tr('Test alert from the game client.'), function(ok, err)
    if ok then setStatus(tr('Sent. Check Discord or the ntfy app.'), '#7fd18b')
    else setStatus(tr('Not sent: %s', tostring(err)), '#ff7a6b') end
  end)
  if not sent and not target(settings.url) then setStatus(tr('Paste a Discord webhook URL or https://ntfy.sh/<topic>.'), '#ff7a6b') end
end

-- -------------------------------------------------------------- screenshots
local function serverTookShot(category)
  if not g_settings.getBoolean('enableScreenshots') then return false end
  local now = g_clock.millis()
  for _, id in ipairs(SERVER_TYPES[category] or {}) do
    if now - (serverShots[id] or -10000) < 3000 then return true end
  end
  return false
end

local function screenshot(category, label)
  if not settings.shots or settings['s_' .. category] ~= true then return end
  if not g_game.isOnline() then return end
  -- Wait a moment: the server may ask for the same screenshot, and the
  -- screen should show the moment (level up text, death window).
  scheduleEvent(function()
    if not g_game.isOnline() or serverTookShot(category) then return end
    if g_window.isInTray and g_window.isInTray() then return end
    local player = g_game.getLocalPlayer()
    local name = player and player:getName():gsub('[^%w_%- ]', ''):gsub(' ', '_') or 'player'
    local level = player and player:getLevel() or 0
    pcall(g_resources.makeDir, SHOT_DIR)
    local file = string.format('/%s/%s_%d_%s_%s.png', SHOT_DIR, name, level, label, os.date('%Y%m%d_%H%M%S'))
    g_app.doScreenshot(file)
  end, 600)
end

function openFolder()
  pcall(g_resources.makeDir, SHOT_DIR)
  g_platform.openDir(g_resources.getWriteDir():gsub('[/\\]+$', '') .. '/' .. SHOT_DIR)
end

-- ------------------------------------------------------------------ events
local function onLevelChange(player, level, percent, oldLevel)
  level, oldLevel = tonumber(level) or 0, tonumber(oldLevel) or 0
  if oldLevel <= 0 or level <= oldLevel then return end
  alert('levelup', string.format('Awans na poziom %d.', level))
  screenshot('levelup', 'Level' .. level)
end

local function onSkillChange(player, skill, level, percent, oldLevel)
  level, oldLevel = tonumber(level) or 0, tonumber(oldLevel) or 0
  if oldLevel <= 0 or level <= oldLevel then return end
  screenshot('skill', 'Skill' .. tostring(skill) .. '_' .. level)
end

local function onMagicLevelChange(player, level, percent, oldLevel)
  level, oldLevel = tonumber(level) or 0, tonumber(oldLevel) or 0
  if oldLevel <= 0 or level <= oldLevel then return end
  screenshot('skill', 'MagicLevel' .. level)
end

local function onDeath()
  screenshot('death', 'Death')
end

local function onTakeScreenshot(player, kind)
  serverShots[tonumber(kind) or 0] = g_clock.millis()
end

local function onAttackingCreatureChange(creature)
  attackedId = creature and creature:getId() or attackedId
end

local function onCreatureDeath(creature)
  if not creature or not creature:isPlayer() or creature:isLocalPlayer() then return end
  if attackedId and creature:getId() == attackedId then
    screenshot('pk', 'Kill_' .. creature:getName():gsub('[^%w]', ''))
  end
end

local function lootValue(list)
  local analyser = modules.game_analyser
  local fallback = analyser and analyser.HuntFallback
  local prices = analyser and analyser.ItemPrices
  if not fallback or not fallback.parseList or not prices then return 0, {} end
  local total, best = 0, {}
  for _, entry in ipairs(fallback.parseList(list)) do
    local price = tonumber((prices.get(entry.id))) or 0
    local value = price * entry.count
    total = total + value
    if value >= (tonumber(settings.dropValue) or 50000) then best[#best + 1] = entry.count .. 'x ' .. entry.name end
  end
  return total, best
end

local function onLootMessage(mode, text)
  if type(text) ~= 'string' then return end
  local monster, list = text:match('^Loot of (.-): (.*)$')
  if not monster then return end
  -- "Loot of a dragon" is an ordinary creature; "Loot of Ferumbras" (no
  -- article) is a named creature, usually a boss.
  local lower = monster:lower()
  local named = not (lower:find('^an? ') or lower:find('^the '))
  if named and list:lower() ~= 'nothing' then screenshot('boss', 'Boss_' .. monster:gsub('[^%w]', '')) end
  local ok, total, best = pcall(lootValue, list)
  if ok and #best > 0 then
    local items = table.concat(best, ', ')
    alert('drop', string.format('Cenny drop z %s: %s', monster, items))
    screenshot('drop', 'Drop')
  end
end

local function onValuableLoot(mode, text)
  screenshot('drop', 'Drop')
end

local function resetThresholds()
  lowHpActive, lowManaActive, lowCapActive = false, false, false
end

local function scan()
  if not g_game.isOnline() then resetThresholds() return end
  local player = g_game.getLocalPlayer()
  if not player then return end
  local hp, maxHp = player:getHealth(), player:getMaxHealth()
  if not eventEnabled('lowhp') or maxHp <= 0 or hp <= 0 then
    lowHpActive = false
  else
    local percent = hp * 100 / maxHp
    if percent <= settings.lowhp and not lowHpActive then
      lowHpActive = true
      alert('lowhp', string.format('Niskie HP: %d%%', math.floor(percent)))
    elseif percent >= math.min(100,settings.lowhp + 10) then lowHpActive = false end
  end
  local maxMana = player:getMaxMana()
  if not eventEnabled('lowmana') or maxMana <= 0 then
    lowManaActive = false
  else
    local percent = player:getMana() * 100 / maxMana
    if percent <= settings.lowmana and not lowManaActive and away() then
      lowManaActive = true
      alert('lowmana', string.format('Niska mana: %d%%', math.floor(percent)))
    elseif percent >= math.min(100,settings.lowmana + 10) then lowManaActive = false end
  end
  local cap = tonumber(player:getFreeCapacity())
  if not eventEnabled('lowcap') or not cap or cap > settings.lowcap + 20 then
    lowCapActive = false
  elseif cap <= settings.lowcap and not lowCapActive and away() then
    lowCapActive = true
    alert('lowcap', string.format('Mało wolnego capa: %d oz', math.floor(cap)))
  end
end

-- --------------------------------------------------------------- options UI
local function refreshPanel()
  if not optionPanel then return end
  for key, default in pairs(DEFAULTS) do
    local widget = optionPanel:recursiveGetChildById(key)
    if widget then
      if type(default) == 'boolean' then widget:setChecked(settings[key] == true)
      elseif type(default) == 'number' then widget:setValue(settings[key])
      elseif widget:getText() ~= settings[key] then widget:setText(settings[key]) end
    end
  end
  local labels = {
    lowhpLabel = tr('Low health below') .. ': ' .. (settings.lowhp > 0 and settings.lowhp .. '%' or tr('off')),
    lowmanaLabel = tr('Low mana below') .. ': ' .. (settings.lowmana > 0 and settings.lowmana .. '%' or tr('off')),
    lowcapLabel = tr('Low capacity below') .. ': ' .. (settings.lowcap > 0 and (settings.lowcap .. ' oz') or tr('off')),
    dropValueLabel = tr('Valuable drop from') .. ': ' .. settings.dropValue .. ' gp',
  }
  for id, text in pairs(labels) do
    local label = optionPanel:recursiveGetChildById(id)
    if label then label:setText(text) end
  end
end

function setFlag(key, value)
  if type(DEFAULTS[key]) ~= 'boolean' then return end
  save(key, value == true)
end

function setNumber(key, value)
  if type(DEFAULTS[key]) ~= 'number' then return end
  save(key, tonumber(value) or DEFAULTS[key])
  refreshPanel()
end

function setUrl(text)
  text = tostring(text or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if text == settings.url then return end
  save('url', text)
  if text ~= '' and not target(text) then
    setStatus(tr('This is not a Discord webhook or ntfy address.'), '#ff7a6b')
  else
    setStatus('')
  end
end

local LOOT_MODES = { MessageModes.Loot, MessageModes.Look, MessageModes.Game, MessageModes.Status }

function init()
  load()
  migrateEvents()
  connect(g_game, { onGameEnd = resetThresholds, onDeath = onDeath, onAttackingCreatureChange = onAttackingCreatureChange })
  connect(LocalPlayer, { onLevelChange = onLevelChange, onSkillChange = onSkillChange,
    onMagicLevelChange = onMagicLevelChange, onTakeScreenshot = onTakeScreenshot })
  connect(Creature, { onDeath = onCreatureDeath })
  for _, mode in ipairs(LOOT_MODES) do registerMessageMode(mode, onLootMessage) end
  registerMessageMode(MessageModes.ValuableLoot, onValuableLoot)
  scanEvent = cycleEvent(scan, 1000)
  if modules.client_options and modules.client_options.addButton then
    combined = g_ui.loadUI('combined', modules.client_options:getPanel())
    optionPanel = g_ui.loadUI('alerts_options', combined.pages)
    trayPanel = modules.client_tray.getTrayOptions()
    if trayPanel then
      trayPanel:setParent(combined.pages)
      trayPanel:fill('parent')
    end
    local function page(tray)
      optionPanel:setVisible(not tray)
      if trayPanel then trayPanel:setVisible(tray) end
      combined.alertPage:setEnabled(tray)
      combined.trayPage:setEnabled(not tray and trayPanel ~= nil)
      refreshPanel()
      modules.client_tray.refreshOptions()
    end
    combined.alertPage.onClick = function() page(false) end
    combined.trayPage.onClick = function() page(true) end
    page(false)
    modules.client_options.addButton('Misc.', 'Alerts & Tray', combined)
  end
end

function terminate()
  disconnect(g_game, { onGameEnd = resetThresholds, onDeath = onDeath, onAttackingCreatureChange = onAttackingCreatureChange })
  disconnect(LocalPlayer, { onLevelChange = onLevelChange, onSkillChange = onSkillChange,
    onMagicLevelChange = onMagicLevelChange, onTakeScreenshot = onTakeScreenshot })
  disconnect(Creature, { onDeath = onCreatureDeath })
  for _, mode in ipairs(LOOT_MODES) do unregisterMessageMode(mode, onLootMessage) end
  unregisterMessageMode(MessageModes.ValuableLoot, onValuableLoot)
  if scanEvent then removeEvent(scanEvent) scanEvent = nil end
  if optionPanel then
    if modules.client_options and modules.client_options.removeButton then modules.client_options.removeButton('Misc.', 'Alerts & Tray') end
    if trayPanel and not trayPanel:isDestroyed() then
      trayPanel:hide()
      trayPanel:setParent(modules.client_options:getPanel())
    end
    combined:destroy()
    combined, optionPanel, trayPanel = nil, nil, nil
  end
end
