-- Item prices straight from the analyzers, and a loot/supply fallback for
-- servers that do not send the loot and supply tracker packets.
--
-- Prices: right-click an item in the Loot Analyser to set your own price or
-- go back to the market / NPC value. The price is stored where the Cyclopedia
-- keeps it (characterdata/<id>/itemprices.json), so the Cyclopedia, the Loot,
-- Hunting and Party analysers all use the same number.
--
-- Fallback: older servers only send "Loot of a dragon: 2 gold coins, a dragon
-- ham" and "Using one of 37 mana potions...". Until the server sends a real
-- loot/supply tracker packet, those texts are read instead (item names are
-- matched against the client's item names), so the Hunting, Loot and Supply
-- analysers also work there. As soon as a tracker packet arrives in a session
-- the text is ignored, so nothing is counted twice.
ItemPrices = {}
HuntFallback = { nativeLoot = false, nativeSupply = false, index = nil, pending = {} }

local function cyclopedia()
  local cyc = modules.game_cyclopedia
  if not cyc or not cyc.Cyclopedia or not cyc.Cyclopedia.Items then return nil end
  if type(cyc.itemsData) ~= 'table' or not cyc.itemsData.customSalePrices then
    pcall(cyc.Cyclopedia.Items.loadJson)
  end
  if type(cyc.itemsData) ~= 'table' then return nil end
  cyc.itemsData.customSalePrices = cyc.itemsData.customSalePrices or {}
  cyc.itemsData.primaryLootValueSources = cyc.itemsData.primaryLootValueSources or {}
  return cyc
end

-- The value the analyzers use when no own price is set.
local function defaultValue(cyc, itemId)
  local ok, value = pcall(cyc.Cyclopedia.Items.getCurrentItemValue, Item.create(itemId))
  return ok and tonumber(value) or 0
end

local function applyValue(itemId, value)
  local player = g_game.getLocalPlayer()
  if player and player.updateCyclopediaCustomPrice then pcall(player.updateCyclopediaCustomPrice, player, itemId, value) end
  if HuntingAnalyser and HuntingAnalyser.updateLootedItemValue then HuntingAnalyser:updateLootedItemValue(itemId, value) end
  if LootAnalyser and LootAnalyser.updateBasePriceFromLootedItems then LootAnalyser:updateBasePriceFromLootedItems(itemId, value) end
  if HuntingAnalyser and HuntingAnalyser.checkBalance then HuntingAnalyser:checkBalance() end
  if LootAnalyser then LootAnalyser.rowsDirty = true end
end

-- price: number = own price, nil = back to market/NPC value.
function ItemPrices.set(itemId, price)
  local cyc = cyclopedia()
  if not cyc then return false end
  local key = tostring(itemId)
  if price then
    cyc.itemsData.customSalePrices[key] = math.max(0, math.min(999999999, math.floor(price)))
  else
    cyc.itemsData.customSalePrices[key] = nil
  end
  pcall(cyc.Cyclopedia.Items.saveJson)
  applyValue(itemId, price or defaultValue(cyc, itemId))
  return true
end

function ItemPrices.useSource(itemId, market)
  local cyc = cyclopedia()
  if not cyc then return false end
  local key = tostring(itemId)
  cyc.itemsData.customSalePrices[key] = nil
  cyc.itemsData.primaryLootValueSources[key] = market and true or nil
  pcall(cyc.Cyclopedia.Items.saveJson)
  local player = g_game.getLocalPlayer()
  if player and player.setCyclopediaMarketList then
    local list = {}
    for id in pairs(cyc.itemsData.primaryLootValueSources) do list[#list + 1] = id end
    pcall(player.setCyclopediaMarketList, player, list)
  end
  applyValue(itemId, defaultValue(cyc, itemId))
  return true
end

function ItemPrices.get(itemId)
  local cyc = cyclopedia()
  if not cyc then return 0, 'none' end
  local own = cyc.itemsData.customSalePrices[tostring(itemId)]
  if own then return tonumber(own) or 0, 'own' end
  return defaultValue(cyc, itemId), cyc.itemsData.primaryLootValueSources[tostring(itemId)] and 'market' or 'npc'
end

function ItemPrices.menu(itemId, name)
  local price, source = ItemPrices.get(itemId)
  local label = name and name ~= '' and string.capitalize(name) or ('#' .. itemId)
  local menu = g_ui.createWidget('PopupMenu')
  menu:setGameMenu(true)
  menu:addOption(tr('Set price for %s (now %s gp)...', label, formatLargeNumber and formatLargeNumber(price) or price), function()
    displayInputBox(tr('Item price'), tr('Price of %s in gold (empty = market/NPC value):', label), function(text)
      text = tostring(text or ''):gsub('[^%d]', '')
      ItemPrices.set(itemId, text ~= '' and tonumber(text) or nil)
    end, nil, source == 'own' and tostring(price) or '', 10)
  end)
  menu:addSeparator()
  menu:addOption(tr('Use market price') .. (source == 'market' and ' *' or ''), function() ItemPrices.useSource(itemId, true) end)
  menu:addOption(tr('Use NPC price') .. (source == 'npc' and ' *' or ''), function() ItemPrices.useSource(itemId, false) end)
  menu:display(g_window.getMousePosition())
end

-- Text fallback ---------------------------------------------------------------
local function buildIndex()
  local index = {}
  local ok, types = pcall(g_things.getThingTypes, ThingCategoryItem)
  if not ok or type(types) ~= 'table' then return index end
  for _, thing in pairs(types) do
    local id = thing:getId()
    local name = g_things.getCyclopediaItemName and g_things.getCyclopediaItemName(id) or thing:getName()
    if name and name ~= '' then
      name = name:lower()
      -- Prefer the item that can be picked up (the loot), then the lowest id.
      local known = index[name]
      if not known or (not known.pickup and thing:isPickupable()) then index[name] = { id = id, pickup = thing:isPickupable() } end
    end
  end
  local result = {}
  for name, entry in pairs(index) do result[name] = entry.id end
  return result
end

local function lookup(name)
  if not HuntFallback.index then HuntFallback.index = buildIndex() end
  local index = HuntFallback.index
  name = name:lower():gsub('^%s+', ''):gsub('%s+$', '')
  if index[name] then return index[name], name end
  -- Plural forms used by the servers: coins, potions, pieces of ..., berries.
  local candidates = {
    (name:gsub('ies$', 'y')), (name:gsub('ves$', 'f')), (name:gsub('es$', '')), (name:gsub('s$', '')),
    (name:gsub('^(%a+)s of ', '%1 of ')), (name:gsub('^(%a+)es of ', '%1 of '))
  }
  for _, candidate in ipairs(candidates) do
    if index[candidate] then return index[candidate], candidate end
  end
  return nil
end

local function parseEntry(entry)
  entry = entry:gsub('^%s+', ''):gsub('%s+$', ''):gsub('%.$', '')
  -- Servers that name the item id: {3031|5 gold coins}
  local id, inner = entry:match('^{(%d+)|(.-)}$')
  if id then
    local count = tonumber(inner:match('^(%d+) ')) or 1
    local name = inner:gsub('^%d+ ', ''):gsub('^an? ', '')
    return tonumber(id), count, name
  end
  entry = entry:gsub('[{}]', '')
  local count, rest = entry:match('^(%d+) (.+)$')
  if count then
    local found, name = lookup(rest)
    return found, tonumber(count), name or rest
  end
  local name = entry:gsub('^an? ', ''):gsub('^the ', '')
  local found, resolved = lookup(name)
  return found, 1, resolved or name
end

-- Items of a loot text ("57 gold coins, a hand axe"): { {id, count, name}, ... }.
-- Used by client_alerts for valuable drops.
function HuntFallback.parseList(list)
  local result = {}
  if type(list) ~= 'string' or list == '' or list:lower() == 'nothing' then return result end
  for entry in (list .. ','):gmatch('(.-),') do
    local id, count, name = parseEntry(entry)
    if id and count and count > 0 then result[#result + 1] = { id = id, count = count, name = name } end
  end
  return result
end

local function feedLoot(monster, list)
  if HuntFallback.nativeLoot then return end
  if not HuntFallback.nativeKill and HuntingAnalyser and HuntingAnalyser.addMonsterKilled and monster ~= '' then
    pcall(HuntingAnalyser.addMonsterKilled, HuntingAnalyser, monster)
  end
  if list == '' or list:lower() == 'nothing' then return end
  for entry in (list .. ','):gmatch('(.-),') do
    local id, count, name = parseEntry(entry)
    if id and count and count > 0 then
      local item = Item.create(id)
      if item then
        if item:isStackable() then item:setCount(count) end
        local times = item:isStackable() and 1 or math.min(count, 100)
        for _ = 1, times do
          pcall(onLootStats, item, name)
        end
      end
    end
  end
end

-- Protocols before 12.00 have no tracker packets: the text is used at once.
-- Newer servers usually send the packets; their text is held back until three
-- kills (or supply uses) went by without a packet, then used from then on.
local HOLD = 3
local function trusted(queue)
  if g_game.getClientVersion() < 1200 then return true end
  return #queue >= HOLD
end

local lootQueue, supplyQueue = {}, {}

local function onLootText(mode, text)
  if HuntFallback.nativeLoot or type(text) ~= 'string' then return end
  local monster, list = text:match('^Loot of (.-): (.*)$')
  if not monster then return end
  monster = monster:gsub('^an? ', ''):gsub('^the ', '')
  lootQueue[#lootQueue + 1] = { monster = monster, list = list }
  if not trusted(lootQueue) then return end
  local queued = lootQueue
  lootQueue = { true, true, true } -- stays trusted
  for _, entry in ipairs(queued) do
    if type(entry) == 'table' then feedLoot(entry.monster, entry.list) end
  end
end

local function feedSupply(name)
  if HuntFallback.nativeSupply then return end
  local id = lookup(name)
  if id then pcall(onSupplyTracker, id) end
end

local function onSupplyText(mode, text)
  if HuntFallback.nativeSupply or type(text) ~= 'string' then return end
  local name = text:match('^Using one of %d+ (.-)%.%.%.') or text:match('^Using the last (.-)%.%.%.')
  if not name then return end
  supplyQueue[#supplyQueue + 1] = name
  if not trusted(supplyQueue) then return end
  local queued = supplyQueue
  supplyQueue = { true, true, true }
  for _, entry in ipairs(queued) do
    if type(entry) == 'string' then feedSupply(entry) end
  end
end

local LOOT_MODES = { MessageModes.Loot, MessageModes.Look, MessageModes.Game, MessageModes.Status, MessageModes.Warning }
local SUPPLY_MODES = { MessageModes.HotkeyUse, MessageModes.Look, MessageModes.Status, MessageModes.Game }

function HuntFallback.markNativeLoot() HuntFallback.nativeLoot = true lootQueue = {} end
function HuntFallback.markNativeSupply() HuntFallback.nativeSupply = true supplyQueue = {} end
-- New game session: the server may be a different one.
function HuntFallback.reset()
  HuntFallback.nativeLoot = false
  HuntFallback.nativeSupply = false
  HuntFallback.nativeKill = false
  HuntFallback.index = nil
  lootQueue, supplyQueue = {}, {}
end

function HuntFallback.init()
  for _, mode in ipairs(LOOT_MODES) do registerMessageMode(mode, onLootText) end
  for _, mode in ipairs(SUPPLY_MODES) do registerMessageMode(mode, onSupplyText) end
end

function HuntFallback.terminate()
  for _, mode in ipairs(LOOT_MODES) do unregisterMessageMode(mode, onLootText) end
  for _, mode in ipairs(SUPPLY_MODES) do unregisterMessageMode(mode, onSupplyText) end
end
