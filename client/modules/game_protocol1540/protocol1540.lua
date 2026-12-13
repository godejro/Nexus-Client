-- Server packets whose layout changed in 15.40. The C++ parsers know the older
-- layouts, so from 15.40 on these are read here and passed to the same windows
-- (game_taskboard, game_store). Layouts taken from the 15.40 client.

local MIN_PROTOCOL = 1540

local OP_CALENDAR = 0x5A
local OP_TASKBOARD = 0x5B
local OP_PURCHASE_DATA = 0xE1
local OP_STORE_OFFERS = 0xFC

-- ------------------------------------------------------------ task board
local TALISMANS = 4
local DAY = 24 * 60 * 60

-- Talisman bonus in hundredths of a percent.
local function talismanValue(level, path)
  if level == 0 then return 0 end
  if path == 4 then
    if level <= 20 then return level * 100 end
    return math.min(2000 + (level - 20) * 50, 10000)
  end
  if level <= 26 then return 250 + (level - 1) * 50 end
  return math.min(1500 + (level - 26) * 25, 5000)
end

local raceIds
local function allRaceIds()
  if raceIds then return raceIds end
  local ids, seen = {}, {}
  for _, race in ipairs(g_things.getRacesByName("") or {}) do
    local id = race.raceId or 0
    if not race.boss and id > 0 and id <= 65535 and not seen[id] then
      seen[id] = true
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  if #ids > 0 then raceIds = ids end
  return ids
end

local function readBounty(msg)
  local monsters = {}
  for i = 1, msg:getU8() do
    local m = { taskIndex = msg:getU8(), raceId = msg:getU16(), totalKills = msg:getU16(), rewardXp = msg:getU32() }
    m.boostedXp = msg:getU32()
    m.rewardPoints = msg:getU16()
    m.currentKills = msg:getU16()
    local state = msg:getU8() -- 0 available, 1 active, 2 claimable, 3 claimed
    m.rarity = math.min(msg:getU8(), 2)
    m.elite = msg:getU8()
    m.eliteReward = msg:getU16()
    msg:getU8()
    msg:getU8()
    msg:getU16()
    m.rewardReroll = 1
    m.isActive = (state == 1 or state == 2) and 1 or 0
    m.isCompleted = state == 3 and 1 or 0
    monsters[i] = m
  end
  local header = { rerollPoints = msg:getU8() }
  header.claimDaily = msg:getU8() == 0 and 1 or 0
  header.difficulty = math.max(1, math.min(msg:getU8() + 1, 4))
  header.elite = msg:getU8()
  local talismans = {}
  for path = 1, TALISMANS do
    local level = msg:getU16()
    local active, cost = msg:getU8(), msg:getU16()
    local maxLevel = path == 4 and 180 or 166
    talismans[path] = {
      currentValue = talismanValue(level, path),
      nextValue = (level >= maxLevel or cost == 0) and 0 or talismanValue(level + 1, path),
      upgradeCost = cost, isActiveUpgrade = active
    }
  end
  local slots = {}
  for i = 1, msg:getU8() do
    slots[i] = { slot = i, locked = msg:getU8() == 0 and 1 or 0, preferred = msg:getU16(), unwanted = msg:getU16(), price = 0 }
  end
  header.rerollLimit = msg:getU8()
  return function()
    signalcall(g_game.onBountyTaskData, header, monsters, talismans)
    signalcall(g_game.onBountyPreferredData, slots, 0, allRaceIds())
  end
end

local function readWeekly(msg)
  local monsters, items = {}, {}
  local function kill(raceId, total, current)
    return { raceId = raceId, total = total, current = current, state = total > 0 and current >= total and 1 or 0 }
  end
  local anyTotal, anyCurrent = msg:getU16(), msg:getU16()
  if anyTotal > 0 or anyCurrent > 0 then monsters[1] = kill(0, anyTotal, anyCurrent) end
  local killCount = msg:getU8()
  for _ = 1, killCount do
    local raceId, total, current = msg:getU16(), msg:getU16(), msg:getU16()
    local task = kill(raceId, total, current)
    task.elite = msg:getU8()
    monsters[#monsters + 1] = task
  end
  local itemCount = msg:getU8()
  for i = 1, itemCount do
    local t = { slotIndex = msg:getU8(), itemId = msg:getU32(), total = msg:getU32(), current = msg:getU32(), claimed = msg:getU8() }
    t.state = (t.claimed ~= 0 or (t.total > 0 and t.current >= t.total)) and 1 or 0
    items[i] = t
  end
  local h = {}
  local difficulty = msg:getU8()
  h.maxExperience = msg:getU32()
  h.maxDeliveryExperience = msg:getU32()
  h.completedKillTasks = msg:getU8()
  h.completedDeliveryTasks = msg:getU8()
  h.weeklyProgressFinished = msg:getU8()
  h.unlockedDifficulty = math.max(1, math.min(msg:getU8() + 1, 4))
  local reset = msg:getU32()
  local expansion = msg:getU8() ~= 0
  h.pointsEarned = msg:getU32()
  h.soulsealsEarned = msg:getU32()
  local generated = #monsters > 0 or itemCount > 0 or h.weeklyProgressFinished ~= 0
  h.difficulty = generated and math.max(1, math.min(difficulty + 1, 4)) or 0
  local player = g_game.getLocalPlayer()
  h.currentPlayerLevel = player and player:getLevel() or 0
  h.remainingDays = math.max(0, math.min(math.ceil((reset - os.time()) / DAY), 255))
  h.totalTaskSlots = expansion and 9 or 6
  h.extraSlot = expansion and 1 or 0
  return function() signalcall(g_game.onWeeklyTaskData, h, monsters, items) end
end

-- Offer types 4-7 come without texts, the window has its own.
local OFFER_OUTFIT, OFFER_ITEM_DOUBLE, OFFER_PROMOTION, OFFER_ELITE_PROMOTION, OFFER_LAST = 2, 3, 4, 5, 7
local STATUS_BOUGHT = 4

local function readTaskShop(msg)
  local offers = {}
  for i = 1, msg:getU8() do
    local offer = { id = i - 1, offerType = msg:getU8(), title = "", description = "", lookAddons = 0, lookType = 0, itemId = 0,
      maxPurchases = 0, currentPurchases = 0 }
    if offer.offerType > OFFER_LAST then error("unknown shop offer type " .. offer.offerType) end
    if offer.offerType < OFFER_PROMOTION then
      offer.title = msg:getString()
      offer.description = msg:getString()
      local look = msg:getU32()
      if offer.offerType == 1 or offer.offerType == OFFER_OUTFIT then offer.lookType = look else offer.itemId = look end
    end
    if offer.offerType == OFFER_ITEM_DOUBLE then
      msg:getU32()
    elseif offer.offerType == OFFER_OUTFIT then
      offer.lookAddons = msg:getU8()
    elseif offer.offerType == OFFER_PROMOTION or offer.offerType == OFFER_ELITE_PROMOTION then
      offer.currentPurchases = math.max(0, msg:getU16() - 1)
      offer.maxPurchases = 50
    end
    offer.price = msg:getU32()
    offer.nextCost = offer.price
    local status = msg:getU8()
    offer.bought = (status == STATUS_BOUGHT or (offer.offerType >= OFFER_PROMOTION and offer.price == 0)) and 1 or 0
    offers[i] = offer
  end
  return function() signalcall(g_game.onTaskHuntingShopData, offers) end
end

local function readTaskBoard(msg)
  local part = msg:getU8()
  if part == 0 then return readBounty(msg) end
  if part == 1 then return readWeekly(msg) end
  if part == 2 then return readTaskShop(msg) end
end

-- ------------------------------------------------------------ store
local function readColors(msg) return msg:getU8(), msg:getU8(), msg:getU8(), msg:getU8() end

local function readPreview(msg, offer)
  offer.type = msg:getU8()
  if offer.type == 0 then
    offer.icon = msg:getString()
  elseif offer.type == 1 then
    offer.mountId = msg:getU16()
  elseif offer.type == 2 then
    offer.outfitId = msg:getU16()
    offer.outfitHead, offer.outfitBody, offer.outfitLegs, offer.outfitFeet = readColors(msg)
  elseif offer.type == 3 then
    offer.itemId = msg:getU16()
  elseif offer.type == 4 then
    offer.sex = msg:getU8()
    offer.maleOutfitId = msg:getU16()
    offer.femaleOutfitId = msg:getU16()
    offer.outfitHead, offer.outfitBody, offer.outfitLegs, offer.outfitFeet = readColors(msg)
  else
    error("unknown store preview " .. offer.type)
  end
end

local function readSubOffer(msg)
  local sub = { id = msg:getU32(), count = msg:getU16(), price = msg:getU32(), coinType = msg:getU8() }
  sub.disabled = msg:getU8() ~= 0
  if sub.disabled then
    sub.disabledReason = 0
    for _ = 1, msg:getU8() do sub.reasonIdDisable = msg:getU16() end
  end
  sub.state = msg:getU8()
  if sub.state == 2 then
    sub.validUntil = msg:getU32()
    sub.basePrice = msg:getU32()
  end
  msg:getU8() -- new in 15.40, once for every amount of the offer
  return sub
end

local function readOffer(msg)
  local offer = { name = msg:getString(), subOffers = {} }
  for i = 1, msg:getU8() do offer.subOffers[i] = readSubOffer(msg) end
  readPreview(msg, offer)
  offer.tryOnType = msg:getU8()
  offer.collection = msg:getString()
  offer.popularityScore = msg:getU16()
  offer.stateNewUntil = msg:getU32()
  offer.configurable = msg:getU8() ~= 0
  offer.productsCapacity = msg:getU16()
  for _ = 1, offer.productsCapacity do
    msg:getString()
    readPreview(msg, {})
  end
  return offer
end

-- The start page shows one price per offer.
local function homeOffer(offer)
  local sub = offer.subOffers[1] or {}
  offer.id, offer.price, offer.coinType, offer.state = sub.id or 0, sub.price or 0, sub.coinType or 0, sub.state or 0
  offer.disabledReasonIndex = sub.reasonIdDisable
  if offer.type == 1 then
    offer.mountClientId = offer.mountId
  elseif offer.type == 2 then
    offer.sexId = offer.outfitId
    offer.outfit = { lookHead = offer.outfitHead, lookBody = offer.outfitBody, lookLegs = offer.outfitLegs, lookFeet = offer.outfitFeet }
  elseif offer.type == 3 then
    offer.itemType = offer.itemId
  end
  return offer
end

local function readBanner(msg)
  local banner = { image = msg:getString(), bannerType = msg:getU8(), offerId = 0 }
  local kind = banner.bannerType
  if kind == 1 or kind == 3 then
    msg:getU8()
  elseif kind == 2 then
    msg:getString()
    msg:getString()
  elseif kind == 4 then
    banner.offerId = msg:getU32()
  elseif kind == 5 then
    msg:getString()
  end
  banner.unknownByte1 = msg:getU8()
  banner.unknownByte2 = msg:getU8()
  return banner
end

local function readStoreOffers(msg)
  local data = { categoryName = msg:getString(), redirectId = msg:getU32(), menuFilter = {}, disableReasons = {}, offers = {} }
  msg:getU8() -- sort order
  for i = 1, msg:getU8() do data.menuFilter[i] = msg:getString() end
  msg:getString()
  for i = 1, msg:getU16() do data.disableReasons[i] = msg:getString() end
  for i = 1, msg:getU16() do data.offers[i] = readOffer(msg) end
  if data.categoryName == "Home" then
    for _, offer in ipairs(data.offers) do homeOffer(offer) end
    data.banners = {}
    for i = 1, msg:getU8() do data.banners[i] = readBanner(msg) end
    data.bannerDelay = msg:getU8()
    return function() signalcall(g_game.onParseStoreCreateHome, data) end
  end
  if data.categoryName == "Search" then data.tooManyResults = msg:getU8() ~= 0 end
  return function() signalcall(g_game.onParseStoreCreateProducts, data) end
end

-- ------------------------------------------------------------ read only (no window yet)
local function readPurchaseData(msg)
  msg:getU32()
  msg:getU8()
  local kind = msg:getU8()
  if kind == 2 then
    msg:getU8()
    for _ = 1, msg:getU8() do
      msg:getString()
      msg:getU8()
      msg:getU8()
      msg:getU8()
    end
    for _ = 1, 5 do msg:getU8() end
  elseif kind == 4 then
    for _ = 1, msg:getU8() do
      msg:getString()
      msg:getString()
      msg:getString()
      msg:getU16()
    end
  elseif kind == 6 then
    msg:getString()
  end
end

local function readCalendar(msg)
  for _ = 1, 3 do msg:getU8() end
  for _ = 1, msg:getU8() do
    for _ = 1, msg:getU8() do
      msg:getU32()
      msg:getU8()
      msg:getString()
      msg:getU8()
    end
    for _ = 1, 3 do msg:getU8() end
    if msg:getU8() ~= 0 then msg:getU32() end
  end
end

-- ------------------------------------------------------------ registration
local function handler(name, reader)
  return function(_, msg)
    local ok, show = pcall(reader, msg)
    if not ok then
      -- Only this window loses its data; the game goes on.
      g_logger.warning("[Protocol 15.40] " .. name .. " packet not understood: " .. tostring(show))
      local left = msg:getUnreadSize()
      if left > 0 then msg:skipBytes(left) end
      return
    end
    if show then
      local shown, err = pcall(show)
      if not shown then g_logger.error("[Protocol 15.40] " .. name .. ": " .. tostring(err)) end
    end
  end
end

local HANDLERS = {
  [OP_CALENDAR] = handler("anniversary calendar", readCalendar),
  [OP_TASKBOARD] = handler("task board", readTaskBoard),
  [OP_PURCHASE_DATA] = handler("purchase data", readPurchaseData),
  [OP_STORE_OFFERS] = handler("store offers", readStoreOffers),
}

local registered = false
local function setRegistered(wanted)
  if wanted == registered then return end
  for opcode, callback in pairs(HANDLERS) do
    ProtocolGame.unregisterOpcode(opcode)
    if wanted then ProtocolGame.registerOpcode(opcode, callback) end
  end
  registered = wanted
end

local function update()
  setRegistered((g_game.getProtocolVersion() or 0) >= MIN_PROTOCOL)
end

local function onGameEnd()
  raceIds = nil
end

local EVENTS = { onProtocolVersionChange = update, onLogin = update, onGameStart = update, onGameEnd = onGameEnd }

function init()
  connect(g_game, EVENTS)
  update()
end

function terminate()
  disconnect(g_game, EVENTS)
  setRegistered(false)
end
