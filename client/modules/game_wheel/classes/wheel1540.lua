-- Wheel of Destiny of protocol 15.40 (Winter Update 2026).
--
-- 15.40 replaced the four domain vessels (Vessel Resonance, three mod slots per
-- domain) with eight free Gem Vessels, removed the domain of gems, added the
-- Revelation Mastery slices, reshaping of mods and twenty new supreme mods.
-- The wheel packets changed with it. Everything here is active only while the
-- connected server uses 15.40 or newer (WheelVersion.gems); older servers keep
-- the base code and the base window.
--
-- Layout, packets and texts were read from the official-format 15.40 client.

WheelGems = WheelGems or {}

local GEMS_PROTOCOL = 1540
local OP_WHEEL, OP_GEM_RESPONSE = 0x5F, 0xC5  -- server
local OP_APPLY, OP_GEM_ACTION = 0x62, 0xE7    -- client
local ACTION_RESHAPE, ACTION_ATTEMPT_RESHAPE = 2, 5
local IMAGES = "/images/game/wheel/1540/"

-- Gem quality (0 lesser, 1 regular, 2 greater) of vessel 1..8, in unlock order.
WheelGems.VESSEL_TYPES = { 0, 1, 2, 0, 2, 1, 2, 2 }
local VESSELS = #WheelGems.VESSEL_TYPES
local PAGE_SIZE = 12
local MASTERY_POINTS = 125

-- Cost per mod position (lesser / regular / supreme).
local RESHAPE_COST = {
  [0] = { gold = 125000, fragments = 1, greater = false },
  [1] = { gold = 1000000, fragments = 2, greater = false },
  [2] = { gold = 5000000, fragments = 3, greater = true },
}

WheelGems.shopPoints = 0
WheelGems.summaryRows = { [17] = "gemvessel", [18] = "mastery" }

------------------------------------------------------------------------------
-- Wheel layout
------------------------------------------------------------------------------
-- [slice index as in WheelBonus] = conviction
local LAYOUT = {
  [0] = "special_1", [35] = "special_2",
  [1] = "manaleech", [11] = "manaleech", [18] = "manaleech", [33] = "manaleech",
  [2] = "lifeleech", [17] = "lifeleech", [24] = "lifeleech", [34] = "lifeleech",
  [4] = "gemvessel", [6] = "gemvessel", [9] = "gemvessel", [14] = "gemvessel",
  [21] = "gemvessel", [26] = "gemvessel", [29] = "gemvessel", [31] = "gemvessel",
  [8] = "mastery", [16] = "mastery", [19] = "mastery", [27] = "mastery",
  [3] = "skill", [13] = "skill", [22] = "skill", [32] = "skill",
  [5] = "spell_1", [20] = "spell_1",
  [7] = "spell_2", [28] = "spell_2",
  [10] = "spell_3", [25] = "spell_3",
  [12] = "spell_4", [23] = "spell_4",
  [15] = "spell_5", [30] = "spell_5",
}
WheelGems.LAYOUT = LAYOUT

local VESSEL_SLICES = {}
for index, conviction in pairs(LAYOUT) do
  if conviction == "gemvessel" then VESSEL_SLICES[#VESSEL_SLICES + 1] = index end
end
table.sort(VESSEL_SLICES)

-- Both slices of an augment (1-based, like WheelConsts).
local SPELL_PAIRS = {
  spell_1 = { 6, 21 }, spell_2 = { 8, 29 }, spell_3 = { 11, 26 }, spell_4 = { 13, 24 }, spell_5 = { 16, 31 },
}

-- Icon of a conviction in icons-skillwheel-mediumperks, per vocation.
local ICONS = {
  special_1 = { 8, 17, 35, 28, 39 }, special_2 = { 9, 16, 23, 35, 38 },
  manaleech = 5, lifeleech = 6, gemvessel = 37,
  skill = { 7, 15, 34, 34, 40 },
  spell_1 = { 12, 22, 27, 29, 44 }, spell_2 = { 14, 21, 26, 32, 42 }, spell_3 = { 13, 20, 36, 33, 43 },
  spell_4 = { 11, 19, 25, 30, 45 }, spell_5 = { 10, 18, 24, 31, 41 },
}
-- Revelation Mastery shows the perk of its domain.
local MASTERY_ICONS = {
  { 46, 46, 46, 46, 46 }, { 47, 50, 53, 57, 59 }, { 48, 51, 54, 56, 60 }, { 49, 52, 55, 58, 61 },
}

local PERK_NAMES = {
  { "Gift of Life", "Executioner's Throw", "Combat Mastery", "Avatar of Steel" },
  { "Gift of Life", "Divine Grenade", "Divine Empowerment", "Avatar of Light" },
  { "Gift of Life", "Beam Mastery", "Lord of Destruction", "Avatar of Storm" },
  { "Gift of Life", "Blessing of the Grove", "Twin Bursts", "Avatar of Nature" },
  { "Gift of Life", "Spiritual Outburst", "Ascetic", "Avatar of Balance" },
}

function WheelGems.sliceIcon(index)
  local bonus = WheelBonus[index - 1]
  local vocation = WheelOfDestiny.vocationId
  local icon
  if bonus and bonus.conviction == "mastery" then
    icon = MASTERY_ICONS[bonus.domain][vocation]
  elseif bonus then
    icon = ICONS[bonus.conviction]
    if type(icon) == "table" then icon = icon[vocation] end
  end
  if not icon then
    return nil
  end
  return IMAGES .. "icons-skillwheel-mediumperks", (icon * 30) .. " 0 30 30"
end

------------------------------------------------------------------------------
-- Data of 15.40: texts of the passives and the new supreme mods
------------------------------------------------------------------------------
local SPECIALS = {
  special_1 = {
    [PALADIN] = { "Positional Tactics", "Gain +3 distance fighting while no monster is within 1 squares.\nOtherwise gain +3 holy magic level and +3 healing magic level." },
    [MONK] = { "Guiding Presence", "Gain an aura that shares your mantra with members of your group\nand increases your passive party bonuses by 33%." },
  },
  special_2 = {
    [KNIGHT] = { "Battle Healing", "Healing spells have increased healing. This bonus is doubled when\nwearing a shield." },
    [PALADIN] = { "Ballistic Mastery", "The critical extra damage for attacks with a crossbow is increased\nby 10%. While wielding a bow your attacks and spells have +2%\nphysical and holy pierce." },
    [MONK] = { "Sanctuary", "Your damage and healing with attacks, spells and runes is increased\nwhen hitting adjacent targets. Additionally consuming Harmony creates\na field lasting 5 seconds, increasing your damage and healing done by\n2% for each Harmony consumed." },
  },
}

local BASE, CRIT, HEAL, CHAIN = "base", "crit", "heal", "chain"
local NEW_MODS = {
  [8] = { -- Knight
    [94] = { "Shield Slam", BASE }, [95] = { "Shield Slam", CRIT },
    [96] = { "Intense Wound Cleansing", HEAL }, [97] = { "Chivalrous Challenge", CHAIN },
  },
  [7] = { -- Paladin
    [25] = { "Divine Dazzle", CHAIN },
    [98] = { "Divine Barrage", BASE }, [99] = { "Divine Barrage", CRIT },
    [100] = { "Ethereal Barrage", BASE }, [101] = { "Ethereal Barrage", CRIT },
  },
  [5] = { -- Sorcerer
    [102] = { "Death Echo", BASE }, [103] = { "Death Echo", CRIT },
    [104] = { "Lightning", BASE }, [105] = { "Lightning", CHAIN },
  },
  [6] = { -- Druid
    [106] = { "Forked Glacier", BASE }, [107] = { "Forked Glacier", CRIT },
    [108] = { "Forked Thorns", BASE }, [109] = { "Forked Thorns", CRIT },
  },
  [9] = { -- Monk
    [110] = { "Chained Penance", BASE }, [111] = { "Chained Penance", CRIT },
    [112] = { "Thousand Fist Blows", BASE }, [113] = { "Thousand Fist Blows", CRIT },
  },
}

local MOD_TEXT = {
  [BASE] = { mod = "+%s%% Base Damage", info = "+%s%% Base Damage", short = "+5% Base Damage", base = 5 },
  [CRIT] = { mod = "+%s%% Critical Extra Damage", short = "+8% Critical Extra Damage", base = 8,
    info = "Adds %s%% critical extra damage for this spell and grant a 10%%\nchance (non-cumulative) for a critical hit." },
  [HEAL] = { mod = "+%s%% Base Healing", info = "+%s%% Base Healing", short = "+5% Base Healing", base = 5 },
  [CHAIN] = { mod = "Jumps to +%s additional target(s)", info = "Jumps to +%s additional target(s)",
    short = "+1 additional target", base = 1, values = { 1, 1, 1, 2 }, unit = "" },
}

-- swap(table, key, value) remembers the old value, WheelVersion restores it.
function WheelGems.applyData(swap)
  for index, conviction in pairs(LAYOUT) do
    local bonus = WheelBonus[index]
    if bonus.conviction ~= conviction then swap(bonus, "conviction", conviction) end
    if bonus.modType then swap(bonus, "modType", nil) end
  end
  for key, pair in pairs(SPELL_PAIRS) do
    swap(WheelConsts, key, pair)
  end
  for domain = 0, 3 do
    swap(VesselIndex, domain, {}) -- no domain vessels any more
  end
  for key, byVocation in pairs(SPECIALS) do
    for vocation, data in pairs(byVocation) do
      swap(WheelConsts[key], vocation, data)
    end
  end
  for vocation, mods in pairs(NEW_MODS) do
    for id, entry in pairs(mods) do
      local text = MOD_TEXT[entry[2]]
      local name = "Aug. " .. entry[1]
      swap(VocationSupremeMods[vocation], id, {
        showDesc = true, desc = name, baseI = text.base, values = text.values, tooltip = text.mod,
        searchText = name .. " " .. text.short,
      })
      swap(SupremeGemDescription, id, {
        text = name .. "\n" .. text.short, tooltip = text.info, unit = text.unit,
      })
    end
  end
end

------------------------------------------------------------------------------
-- State helpers
------------------------------------------------------------------------------
local function emptyVessels()
  local list = {}
  for i = 1, VESSELS do list[i] = -1 end
  return list
end

-- Any gem list -> eight ids, -1 = empty vessel. Sixteen entries are the raw
-- bytes of a preset (see fromBytes); other lengths come from older layouts.
function WheelGems.normalize(gems)
  if type(gems) ~= "table" then return emptyVessels() end
  if #gems == VESSELS * 2 then return WheelGems.fromBytes(gems) end
  local list = emptyVessels()
  if #gems ~= VESSELS then return list end
  for i = 1, VESSELS do
    local id = gems[i]
    if type(id) == "number" and id >= 0 and id < 65535 then list[i] = id end
  end
  return list
end

-- Preset bytes (the reader already turned 255 into -1) -> eight ids.
function WheelGems.fromBytes(bytes)
  local list = emptyVessels()
  if type(bytes) ~= "table" or #bytes ~= VESSELS * 2 then return list end
  for i = 1, VESSELS do
    local low, high = bytes[i * 2 - 1], bytes[i * 2]
    if low < 0 then low = 255 end
    if high < 0 then high = 255 end
    local id = low + high * 256
    list[i] = id == 65535 and -1 or id
  end
  return list
end

-- Filled Gem Vessel slices = number of usable vessels.
function WheelGems.unlockedVessels()
  local count = 0
  for _, index in ipairs(VESSEL_SLICES) do
    if (WheelOfDestiny.pointInvested[index + 1] or 0) >= WheelBonus[index].maxPoints then
      count = count + 1
    end
  end
  return count
end

local function findGem(id)
  if type(id) ~= "number" or id < 0 then return nil end
  for _, data in pairs(WheelOfDestiny.atelierGems) do
    if data.gemID == id then return data end
  end
end

local function vesselOf(gemID)
  for vessel = 1, VESSELS do
    if WheelOfDestiny.equipedGems[vessel] == gemID then return vessel end
  end
end

function WheelGems.dropMissingGems()
  for vessel = 1, VESSELS do
    if not findGem(WheelOfDestiny.equipedGems[vessel]) then WheelOfDestiny.equipedGems[vessel] = -1 end
  end
end

-- Mods of a gem: { {id, supreme}, ... } in slot order.
local function gemMods(data)
  local mods = { { data.lesserBonus, false } }
  if data.gemType > 0 then mods[2] = { data.regularBonus, false } end
  if data.gemType > 1 then mods[3] = { data.supremeBonus, true } end
  return mods
end

local function modGrade(id, supreme)
  return (supreme and WheelOfDestiny.supremeModsUpgrade or WheelOfDestiny.basicModsUpgrade)[id] or 0
end

-- All mods of gems in unlocked vessels are active (no Vessel Resonance).
local function refreshBonuses()
  local list = {}
  if WheelOfDestiny.equipedGems and WheelOfDestiny.atelierGems then
    for vessel = 1, WheelGems.unlockedVessels() do
      local data = findGem(WheelOfDestiny.equipedGems[vessel])
      if data then
        for _, mod in ipairs(gemMods(data)) do
          local known = mod[2] and SupremeGemDescription or RegularGemDescription
          if known[mod[1]] then
            list[#list + 1] = { bonusID = mod[1], supreme = mod[2], gemID = data.gemID }
          end
        end
      end
    end
  end
  WheelOfDestiny.equipedGemBonuses = list
end

function WheelGems.addPassivePoints(points)
  for index, conviction in pairs(LAYOUT) do
    if conviction == "mastery" then
      local bonus = WheelBonus[index]
      if (WheelOfDestiny.pointInvested[index + 1] or 0) >= bonus.maxPoints then
        points[bonus.domain] = points[bonus.domain] + MASTERY_POINTS
      end
    end
  end
  for _, entry in pairs(WheelOfDestiny.equipedGemBonuses) do
    local description = entry.supreme and SupremeGemDescription[entry.bonusID]
    if description and description.domain then
      points[description.domain] = points[description.domain]
        + (tonumber(getBonusValueUpgrade(entry.bonusID, entry.gemID, true, true)) or 0)
    end
  end
end

-- +5 hit points, mana and capacity per unlocked mod grade.
function WheelGems.gradeBonus()
  local grades = 0
  for _, tier in pairs(WheelOfDestiny.basicModsUpgrade or {}) do grades = grades + tier end
  for _, tier in pairs(WheelOfDestiny.supremeModsUpgrade or {}) do grades = grades + tier end
  return grades * 5
end

function WheelGems.modCount()
  return #Workshop.getFragmentList()
end

------------------------------------------------------------------------------
-- Slice texts
------------------------------------------------------------------------------
local function sliceConviction(index)
  local bonus = WheelBonus[index - 1]
  return bonus and bonus.conviction, bonus
end

local function perkName(domain)
  local names = PERK_NAMES[WheelOfDestiny.vocationId]
  return names and names[domain] or ""
end

function WheelGems.convictionText(index)
  local conviction, bonus = sliceConviction(index)
  if conviction == "gemvessel" then
    return "Gem Vessel\n+1 Damage and Healing\nUnlocks a vessel in the\nGem Atelier"
  elseif conviction == "mastery" then
    return string.format("Revelation Mastery\n+%d points for\n%s", MASTERY_POINTS, perkName(bonus.domain))
  end
end

function WheelGems.convictionTooltip(index)
  local conviction, bonus = sliceConviction(index)
  if conviction == "gemvessel" then
    return "Each node grants +1 Damage / Healing and unlocks a vessel in the\nGem Atelier."
  elseif conviction == "mastery" then
    return "Gain additional promotion points towards unlocking the related\nRevelation perk: " .. perkName(bonus.domain) .. "."
  end
end

function WheelGems.addConvictionRows(convictions)
  convictions[17], convictions[18] = nil, nil
  local vessels = WheelGems.unlockedVessels()
  if vessels > 0 then
    convictions[17] = { perk = "Gem Vessels", stringPoint = vessels .. " / " .. VESSELS,
      tooltip = "Each node grants +1 Damage / Healing and unlocks a vessel in the\nGem Atelier." }
  end
  local names = {}
  for _, index in ipairs({ 8, 16, 19, 27 }) do
    if (WheelOfDestiny.pointInvested[index + 1] or 0) >= WheelBonus[index].maxPoints then
      names[#names + 1] = string.format("+%d %s", MASTERY_POINTS, perkName(WheelBonus[index].domain))
    end
  end
  if #names > 0 then
    convictions[18] = { perk = "Revelation Mastery", stringPoint = #names .. " / 4",
      tooltip = "Gain additional promotion points towards unlocking the related\nRevelation perk:\n" .. table.concat(names, "\n") }
  end
end

------------------------------------------------------------------------------
-- Network
------------------------------------------------------------------------------
local function usesGemProtocol()
  local protocol = g_game.getProtocolVersion and g_game.getProtocolVersion() or 0
  if protocol == 0 then protocol = g_game.getClientVersion() end
  return protocol >= GEMS_PROTOCOL
end

local function readGem(msg)
  local gem = { gemID = msg:getU16(), locked = msg:getU8(), gemDomain = 0, gemType = msg:getU8(),
    regularBonus = -1, supremeBonus = -1 }
  if gem.gemType > 2 then error("unknown gem quality " .. gem.gemType) end
  gem.lesserBonus = msg:getU8()
  if gem.gemType > 0 then gem.regularBonus = msg:getU8() end
  if gem.gemType > 1 then gem.supremeBonus = msg:getU8() end
  return gem
end

function WheelGems.parseWheel(msg)
  local playerId = msg:getU32()
  if msg:getU8() == 0 then
    return { playerId, 0, 0, 0, 0, 0, {}, {}, {}, {}, {}, {}, 0 }
  end
  local changeState, vocationId = msg:getU8(), msg:getU8()
  local points, scrollPoints = msg:getU16(), msg:getU16()
  local invested = {}
  for i = 1, 36 do invested[i] = msg:getU16() end
  local scrolls = {}
  for _ = 1, msg:getU16() do
    local itemId = msg:getU16()
    scrolls[itemId] = (scrolls[itemId] or 0) + msg:getU8()
  end
  local questBonus = msg:getU8()
  WheelGems.shopPoints = msg:getU16()
  -- Occupied vessels: bit 7 is vessel 1, bit 0 is vessel 8.
  local mask = msg:getU8()
  local equiped = emptyVessels()
  for vessel = 1, VESSELS do
    if math.floor(mask / 2 ^ (VESSELS - vessel)) % 2 == 1 then equiped[vessel] = msg:getU16() end
  end
  local gems = {}
  for i = 1, msg:getU16() do gems[i] = readGem(msg) end
  local basic, supreme = {}, {}
  for _ = 1, msg:getU8() do
    local id = msg:getU8()
    basic[id] = msg:getU8()
  end
  for _ = 1, msg:getU8() do
    local id = msg:getU8()
    supreme[id] = msg:getU8()
  end
  return { playerId, 1, changeState, vocationId, points, scrollPoints, invested, scrolls, equiped, gems, basic, supreme, questBonus }
end

local function skipRest(msg)
  local left = msg:getUnreadSize()
  if left > 0 then msg:skipBytes(left) end
end

local function onWheelPacket(_, msg)
  local ok, data = pcall(WheelGems.parseWheel, msg)
  if not ok then
    g_logger.warning("[Wheel] 15.40 wheel packet not understood: " .. tostring(data))
    skipRest(msg)
    return
  end
  signalcall(g_game.onDestinyWheel, unpack(data, 1, 13))
end

local function onGemPacket(_, msg)
  local ok, err = pcall(function()
    local kind = msg:getU8()
    if kind == 0 then
      WheelGems.onGemRevealed(msg:getU16())
    elseif kind == 1 then
      local offer = { gemType = msg:getU8(), regularBonus = -1, supremeBonus = -1 }
      offer.lesserBonus = msg:getU8()
      if offer.gemType > 0 then offer.regularBonus = msg:getU8() end
      if offer.gemType > 1 then offer.supremeBonus = msg:getU8() end
      WheelGems.onReshapeOffer(offer)
    else
      error("unknown response " .. kind)
    end
  end)
  if not ok then
    g_logger.warning("[Wheel] 15.40 gem packet not understood: " .. tostring(err))
    skipRest(msg)
  end
end

-- The C++ parser reads the older packets, so the Lua one is used for 15.40+
-- only. Called at login and again before each request, because the protocol
-- version can still be unknown at login on proxied servers.
local registered = false
function WheelGems.ensureProtocol()
  local wanted = g_game.isOnline() and usesGemProtocol()
  if wanted == registered then return end
  ProtocolGame.unregisterOpcode(OP_WHEEL)
  ProtocolGame.unregisterOpcode(OP_GEM_RESPONSE)
  if wanted then
    ProtocolGame.registerOpcode(OP_WHEEL, onWheelPacket)
    ProtocolGame.registerOpcode(OP_GEM_RESPONSE, onGemPacket)
  end
  registered = wanted
end

local function removeProtocol()
  if not registered then return end
  ProtocolGame.unregisterOpcode(OP_WHEEL)
  ProtocolGame.unregisterOpcode(OP_GEM_RESPONSE)
  registered = false
end

local function send(out)
  local protocol = g_game.getProtocolGame()
  if protocol then protocol:send(out) end
end

function WheelGems.sendApply()
  local out = OutputMessage.create()
  out:addU8(OP_APPLY)
  for i = 1, 36 do out:addU16(WheelOfDestiny.pointInvested[i] or 0) end
  local mask, ids = 0, {}
  for vessel = 1, WheelGems.unlockedVessels() do
    local id = WheelOfDestiny.equipedGems[vessel]
    if findGem(id) then
      mask = mask + 2 ^ (VESSELS - vessel)
      ids[#ids + 1] = id
    end
  end
  out:addU8(mask)
  for _, id in ipairs(ids) do out:addU16(id) end
  send(out)
end

local function sendReshape(action, gemID, position)
  local out = OutputMessage.create()
  out:addU8(OP_GEM_ACTION)
  out:addU8(action)
  out:addU16(gemID)
  out:addU8(position)
  send(out)
end

------------------------------------------------------------------------------
-- Gem Atelier window
------------------------------------------------------------------------------
local baseWindow, gemWindow
local view = {}        -- page, quality, lockedOnly, search, vessel, gemID
local visibleGems = {} -- gems that pass the filter, all pages
local pendingReshape   -- { gemID, position } waiting for the offer
local pendingEvent

local function resetView()
  view = { page = 1, quality = -1, lockedOnly = false, search = "", vessel = nil, gemID = nil }
end
resetView()

local function child(id)
  return gemWindow and gemWindow:recursiveGetChildById(id)
end

local function resource(kind)
  local player = g_game.getLocalPlayer()
  return player and kind and player:getResourceBalance(kind) or 0
end

local function totalGold()
  return resource(ResourceTypes.BANK_BALANCE) + resource(ResourceTypes.GOLD_EQUIPPED)
end

local function inTemple()
  return WheelOfDestiny.changeState == 1
end

-- Full text of a mod with its current grade.
local function modText(id, supreme)
  local info = Workshop.getDataByBonus(id, supreme)
  if not info then return tr("Unknown mod %s", id) end
  return Workshop.getBonusDescription(info, modGrade(id, supreme))
end

local function showMod(widget, id, supreme)
  local size = supreme and 35 or 30
  widget:setImageSource("/images/game/wheel/icons-skillwheel-" .. (supreme and "suprememods" or "basicmods"))
  widget:setImageClip(id * size .. " 0 " .. size .. " " .. size)
  widget:setSize(tosize(size .. " " .. size))
  widget:setVisible(true)
end

local function gemClip(gemType)
  return (WheelOfDestiny.vocationId - 1) * 384 + gemType * 32 .. " 0 32 32"
end

local function setButton(button, tooltip)
  button:setEnabled(tooltip == nil or tooltip == "")
  button:setTooltip(tooltip or "")
end

local function buildVessels()
  local content = child("vesselsContent")
  for vessel, gemType in ipairs(WheelGems.VESSEL_TYPES) do
    local panel = g_ui.createWidget("VesselPanel1540", content)
    panel:setId("freeVessel" .. vessel)
    panel:setWidth((gemType + 1) * 50 + 4)
    panel.onClick = function() WheelGems.selectVessel(vessel) end
    for slot = 1, gemType + 1 do
      local widget = g_ui.createWidget("VesselSlot1540", panel.slots)
      widget:setId("slot" .. slot)
      widget.onClick = panel.onClick
    end
  end
end

local function refreshVessels()
  local unlocked = WheelGems.unlockedVessels()
  for vessel, gemType in ipairs(WheelGems.VESSEL_TYPES) do
    local panel = child("freeVessel" .. vessel)
    local open = vessel <= unlocked
    local data = findGem(WheelOfDestiny.equipedGems[vessel])
    panel:setOpacity(open and 1 or 0.45)
    panel:setBorderWidth(view.vessel == vessel and 1 or 0)
    -- White rings for a filled vessel, dark ones for an empty vessel.
    panel.socket:setImageClip(((open and data and 0 or 15) + gemType) * 34 .. " 0 34 39")
    panel.gem:setVisible(data ~= nil)
    if data then panel.gem:setImageClip(gemClip(data.gemType)) end
    local quality = ({ [0] = "Lesser", "Regular", "Greater" })[gemType]
    panel:setTooltip(open and tr("Vessel %s: %s gem", vessel, quality)
      or tr("Vessel %s: %s gem\nFill %s more Gem Vessel slice(s) in the Wheel of Destiny to unlock it.", vessel, quality, vessel - unlocked))
    local mods = data and gemMods(data) or {}
    for slot = 1, gemType + 1 do
      local widget = panel.slots["slot" .. slot] or panel.slots:getChildById("slot" .. slot)
      local mod = mods[slot]
      if mod then
        widget:setImageClip(modGrade(mod[1], mod[2]) * 50 .. " 0 50 50")
        showMod(widget.mod, mod[1], mod[2])
        widget:setTooltip(modText(mod[1], mod[2]))
      else
        widget:setImageClip("400 0 50 50")
        widget.mod:setVisible(false)
        widget:setTooltip(panel:getTooltip())
      end
    end
  end
end

local function matchesSearch(data)
  if view.search == "" then return true end
  for _, mod in ipairs(gemMods(data)) do
    local info = Workshop.getDataByBonus(mod[1], mod[2])
    local text = info and (info.desc or "") .. " " .. (info.searchText or info.tooltip or "")
    if text and text:lower():find(view.search:lower(), 1, true) then
      return true
    end
  end
  return false
end

local function filterGems()
  visibleGems = {}
  for _, data in ipairs(WheelOfDestiny.atelierGems) do
    if (view.quality < 0 or data.gemType == view.quality) and (not view.lockedOnly or data.locked == 1) and matchesSearch(data) then
      visibleGems[#visibleGems + 1] = data
    end
  end
end

-- Vessel for a gem: the selected one when it fits, then the first free one of
-- that quality, then the first used one. Second result: vessel is in use.
local function targetVessel(data)
  local unlocked, used = WheelGems.unlockedVessels(), nil
  local function fits(vessel)
    return vessel and vessel <= unlocked and WheelGems.VESSEL_TYPES[vessel] == data.gemType
  end
  if fits(view.vessel) then
    return view.vessel, WheelOfDestiny.equipedGems[view.vessel] >= 0
  end
  for vessel = 1, VESSELS do
    if fits(vessel) then
      if WheelOfDestiny.equipedGems[vessel] < 0 then return vessel, false end
      used = used or vessel
    end
  end
  return used, used ~= nil
end

local function reshapeProblem(data, position)
  local cost = RESHAPE_COST[position]
  local problems = {}
  if not inTemple() then problems[#problems + 1] = tr("You must be inside a temple to reshape gems.") end
  if data.locked == 1 then problems[#problems + 1] = tr("Before you can reshape this gem, you must unlock it.") end
  local fragments = resource(cost.greater and ResourceTypes.GREATER_FRAGMENT or ResourceTypes.LESSER_FRAGMENT)
  if fragments < cost.fragments then
    problems[#problems + 1] = tr("You need at least %s %s fragments to reshape gems at this position.", cost.fragments, cost.greater and "greater" or "lesser")
  end
  if totalGold() < cost.gold then
    problems[#problems + 1] = tr("You need at least %s gold to reshape gems at this position.", comma_value(cost.gold))
  end
  if pendingReshape then problems[#problems + 1] = tr("Waiting for the server.") end
  return #problems > 0 and table.concat(problems, "\n") or nil
end

local function refreshDetails()
  local panel = child("clickedPanel")
  local data = findGem(view.gemID)
  panel.cleanContent:setVisible(not data)
  panel.clickedContent:setVisible(data ~= nil)
  if not data then return end
  local content = panel.clickedContent
  content.gemName:setText((GemVocations[WheelOfDestiny.vocationId][data.gemType].name:gsub(" %(x 0%)", "")))

  local mods = gemMods(data)
  for position = 0, 2 do
    local row = content.gemMods:getChildById("modRow" .. position)
    local mod = mods[position + 1]
    row:setVisible(mod ~= nil)
    if mod then
      local grade = modGrade(mod[1], mod[2])
      local frame = row:getChildById("fragmentType" .. position)
      frame:setImageClip(grade * 50 .. " 0 50 50")
      frame.modID, frame.isSupreme, frame.currentTier = mod[1], mod[2], grade
      showMod(frame:getChildById("gemModItem" .. position), mod[1], mod[2])
      local text, label = modText(mod[1], mod[2]), row:getChildById("modLabel" .. position)
      label:setText(text)
      label:setTooltip(text)
      local button = row:getChildById("reshape" .. position)
      local problem = reshapeProblem(data, position)
      setButton(button, problem)
      if not problem then
        local cost = RESHAPE_COST[position]
        button:setTooltip(tr("Re-rolls this mod. You can keep the current one.\nCost: %s gold and %s %s fragment(s).", comma_value(cost.gold), cost.fragments, cost.greater and "greater" or "lesser"))
      end
    end
  end

  local place = content.placeVessel
  local problem = not inTemple() and tr("You must be inside a temple to place or remove gems from Vessels.") or nil
  if vesselOf(data.gemID) then
    place:setText(tr("Remove from Vessel"))
  else
    local vessel, used = targetVessel(data)
    place:setText(used and tr("Replace Vessel") or tr("Place in Vessel"))
    if not vessel then
      problem = (problem and problem .. "\n" or "") .. tr("You have no unlocked vessel for gems of this quality.")
    end
  end
  setButton(place, problem)

  local destroy = {}
  if not inTemple() then destroy[#destroy + 1] = tr("You must be inside a temple to dismantle gems.") end
  if data.locked == 1 then destroy[#destroy + 1] = tr("Before you can dismantle the gem, you must unlock it.") end
  if vesselOf(data.gemID) then destroy[#destroy + 1] = tr("The gem must be removed from its vessel before it can be dismantled.") end
  setButton(content.destroy, table.concat(destroy, "\n"))
end

local function selectTile(widget)
  if not widget or not widget.gemID then return end
  for _, tile in ipairs(child("gemContent"):getChildren()) do
    tile:setBorderWidth(tile == widget and 2 or 0)
    tile:setBorderColor(tile == widget and "white" or "alpha")
  end
  if view.gemID ~= widget.gemID then WheelGems.closeDialog() end
  view.gemID = widget.gemID
  refreshDetails()
end

local function refreshPages()
  local pages = child("pagesPanel")
  local last = math.max(1, math.ceil(#visibleGems / PAGE_SIZE))
  pages.pagesLabel:setText(tr("Page %s / %s (%s Gems)", view.page, last, #visibleGems))
  pages.leftArrow:setOn(view.page > 1)
  pages.rightArrow:setOn(view.page < last)
end

-- Draws the window. The page follows the selected gem when followGem is set.
function WheelGems.refreshWindow(followGem)
  if not gemWindow or not WheelOfDestiny.equipedGems then return end
  if #Workshop.getFragmentList() == 0 then Workshop.createFragments() end
  filterGems()
  if followGem and view.gemID then
    for i, data in ipairs(visibleGems) do
      if data.gemID == view.gemID then view.page = math.ceil(i / PAGE_SIZE) end
    end
  end
  view.page = math.max(1, math.min(view.page, math.ceil(#visibleGems / PAGE_SIZE)))

  refreshVessels()
  local list = child("gemContent")
  list.onChildFocusChange = nil
  list:destroyChildren()
  local first, selected
  for i = (view.page - 1) * PAGE_SIZE + 1, math.min(view.page * PAGE_SIZE, #visibleGems) do
    local data = visibleGems[i]
    local tile = g_ui.createWidget("GemPanel", list)
    if GemAtelier.setupGemWidget(tile, data) then
      tile.gemDomainImage:setImageSource(IMAGES .. "icon-gem-socketed")
      tile.gemDomainImage:setImageClip("0 0 32 32")
      first = first or tile
      if data.gemID == view.gemID then selected = tile end
    else
      tile:destroy()
    end
  end
  list.onChildFocusChange = function(_, focused) selectTile(focused) end
  if selected or first then
    local tile = selected or first
    list:focusChild(tile, ActiveFocusReason, true)
    selectTile(tile)
  else
    view.gemID = nil
    refreshDetails()
  end
  GemAtelier.showGemRevelation()
  refreshPages()
end

-- A change of a vessel updates every number in the wheel.
local function vesselsChanged()
  if WheelOfDestiny.currentPreset then
    WheelOfDestiny.currentPreset.equipedGems = WheelGems.normalize(WheelOfDestiny.equipedGems)
  end
  WheelOfDestiny.configureVessels()
  WheelOfDestiny.configurePassives()
  WheelOfDestiny.checkApplyButton()
  WheelGems.refreshWindow(true)
end

function WheelGems.selectVessel(vessel)
  view.vessel = vessel
  view.quality = WheelGems.VESSEL_TYPES[vessel]
  view.page = 1
  child("qualitiesBox"):setCurrentIndex(view.quality + 2, true)
  local id = WheelOfDestiny.equipedGems[vessel]
  if id >= 0 then view.gemID = id end
  WheelGems.refreshWindow(true)
end

function WheelGems.onPlace()
  local data = findGem(view.gemID)
  if not data or not inTemple() then return end
  local current = vesselOf(data.gemID)
  if current then
    WheelOfDestiny.equipedGems[current] = -1
  else
    local vessel = targetVessel(data)
    if not vessel then return end
    WheelOfDestiny.equipedGems[vessel] = data.gemID
    view.vessel = vessel
  end
  vesselsChanged()
end

------------------------------------------------------------------------------
-- Dismantle and reshape
------------------------------------------------------------------------------
local function clearPending()
  if pendingEvent then removeEvent(pendingEvent) pendingEvent = nil end
  pendingReshape = nil
end

function WheelGems.closeDialog()
  local dialog = child("reshapeDialog")
  if dialog then dialog:setVisible(false) end
end

local function openDialog(caption, question, yesText, noText, onYes, mods)
  local dialog = child("reshapeDialog")
  dialog.caption:setText(caption)
  dialog.question:setText(question)
  dialog:setHeight(mods and 240 or 110)
  for name, mod in pairs({ current = mods and mods[1] or false, offer = mods and mods[2] or false }) do
    local panel = dialog[name]
    panel:setVisible(mod and true or false)
    if mod then
      panel.title:setText(name == "current" and tr("Current Mod") or tr("New Mod"))
      panel.frame:setImageClip(modGrade(mod[1], mod[2]) * 50 .. " 0 50 50")
      showMod(panel.frame.mod, mod[1], mod[2])
      panel.text:setText(modText(mod[1], mod[2]))
    end
  end
  dialog.yes:setText(yesText)
  dialog.no:setText(noText)
  dialog.yes.onClick = function() WheelGems.closeDialog() onYes() end
  dialog.no.onClick = WheelGems.closeDialog
  dialog:setVisible(true)
  dialog:raise()
end

function WheelGems.onDismantle()
  local data = findGem(view.gemID)
  if not data or data.locked == 1 or vesselOf(data.gemID) then return end
  openDialog(tr("Dismantle Gem"), tr("Are you sure you want to dismantle this gem?"), tr("Yes"), tr("No"), function()
    g_game.gemAction(0, data.gemID, 0)
  end)
end

-- Asks for an offer; this already costs gold and fragments, the mod itself
-- changes only after "Replace".
function WheelGems.onReshape(position)
  local data = findGem(view.gemID)
  if not data or reshapeProblem(data, position) then return end
  pendingReshape = { gemID = data.gemID, position = position }
  sendReshape(ACTION_ATTEMPT_RESHAPE, data.gemID, position)
  pendingEvent = scheduleEvent(function()
    pendingEvent, pendingReshape = nil, nil
    if gemWindow then refreshDetails() end
  end, 5000)
  refreshDetails()
end

function WheelGems.onReshapeOffer(offer)
  local request = pendingReshape
  clearPending()
  local data = request and findGem(request.gemID)
  if not data or not gemWindow then return end
  view.gemID = data.gemID
  local slot = request.position + 1
  local current, new = gemMods(data)[slot], gemMods(offer)[slot]
  WheelGems.refreshWindow(true)
  if not current or not new then return end
  openDialog(tr("Reshape"), tr("Do you want to replace the current mod? Keeping it does not refund the cost."), tr("Replace"), tr("Keep"), function()
    sendReshape(ACTION_RESHAPE, data.gemID, request.position)
  end, { current, new })
end

-- The new gem arrives with the next wheel packet; remember it for the focus.
function WheelGems.onGemRevealed(gemID)
  view.gemID = gemID
  view.page, view.quality, view.lockedOnly, view.search = 1, -1, false, ""
  if not gemWindow then return end
  child("qualitiesBox"):setCurrentIndex(1, true)
  child("lockedOnly"):setChecked(false, true)
  child("searchText"):setText("", true)
  if gemWindow:isVisible() then WheelGems.refreshWindow(true) end
end

------------------------------------------------------------------------------
-- Corners of the wheel: no domain sockets in 15.40
------------------------------------------------------------------------------
local CORNERS = { "TL", "TR", "BL", "BR" }
local function drawCorners(gems)
  if not wheelPanel then return end
  local path = gems and IMAGES or "/images/game/wheel/"
  for i, corner in ipairs(CORNERS) do
    local background = wheelPanel:recursiveGetChildById("socketBackground" .. (i - 1))
    -- The old backdrop includes the socket and is wider.
    background:setSize(tosize(gems and "85 85" or "118 85"))
    background:setImageSource(gems and path .. "backdrop_skillwheel_largebonus_" .. corner
      or path .. "backdrop_skillwheel_largebonus_socketdisabled_" .. (i - 1))
    wheelPanel:recursiveGetChildById("backdropLight" .. i):setImageSource(path .. "backdrop_skillwheel_largebonus_light_" .. corner)
    wheelPanel:recursiveGetChildById("gemSocket" .. (i - 1)):setVisible(not gems)
    if gems then wheelPanel:recursiveGetChildById("selectVessel" .. (i - 1)):setVisible(false) end
  end
  if gems then WheelOfDestiny.lastSelectedGemVessel = nil end
end

-- Switches the Gem Atelier window with the version of the server.
function WheelGems.updateWindow(gems)
  clearPending()
  resetView()
  if gems and not gemWindow then
    baseWindow = gemAtelierWindow
    gemWindow = g_ui.loadUI("/modules/game_wheel/styles/gemMenu1540", mainPanel)
    gemWindow:hide()
    buildVessels()
    child("qualitiesBox").onOptionChange = function(widget)
      GemAtelier.onSortQuality(widget, widget.currentIndex)
    end
  end
  if gemWindow then
    local visible = gemAtelierWindow:isVisible()
    gemAtelierWindow:hide()
    gemAtelierWindow = gems and gemWindow or baseWindow
    if visible then gemAtelierWindow:show(true) end
  end
  if gems then
    for _, preset in pairs(WheelOfDestiny.internalPreset or {}) do
      preset.equipedGems = WheelGems.normalize(preset.equipedGems)
    end
  end
  drawCorners(gems)
  -- The list of mods depends on the version.
  Workshop.createFragments()
end

------------------------------------------------------------------------------
-- Hooks: the base function runs unless the server uses 15.40+
------------------------------------------------------------------------------
local function replace(tbl, name, fn)
  local base = tbl[name]
  tbl[name] = function(...)
    if WheelVersion.gems then return fn(base, ...) end
    return base(...)
  end
end

for _, name in ipairs({ "configureVessels", "configureSummary", "configurePassives", "configureDedicationPerk" }) do
  replace(WheelOfDestiny, name, function(base, ...)
    refreshBonuses()
    local result = base(...)
    if name == "configurePassives" then
      for i, corner in ipairs(CORNERS) do
        local points = (WheelOfDestiny.passivePoints[i] or 0) + (WheelOfDestiny.extraPassivePoints[i] or 0)
        local stage = points >= 1000 and 3 or points >= 500 and 2 or points >= 250 and 1 or 0
        wheelPanel:recursiveGetChildById("wheelPassive" .. i):setImageSource(
          string.format("%sbackdrop_skillwheel_largebonus_front%d_%s", IMAGES, stage, corner))
      end
    end
    return result
  end)
end
replace(WheelOfDestiny, "configureEquippedGems", function() drawCorners(true) end)
replace(WheelOfDestiny, "onGemVesselClick", function() end)

replace(GemAtelier, "getEquipedGem", function() return nil end)
replace(GemAtelier, "getDamageAndHealing", function() return WheelGems.unlockedVessels() end)
replace(GemAtelier, "setGemUpgradeImage", function(_, fragment, bonus, upgrades)
  fragment:setImageClip((upgrades[bonus] or 0) * 50 .. " 0 50 50")
end)
replace(GemAtelier, "setupVesselPanel", function() refreshVessels() end)
replace(GemAtelier, "showGems", function() WheelGems.refreshWindow(true) end)
replace(GemAtelier, "resetFields", function(base)
  base()
  clearPending()
  WheelGems.closeDialog()
  resetView()
end)
replace(GemAtelier, "redirectToGem", function(_, data)
  GemAtelier.resetFields()
  view.gemID = data and data.gemID
  WheelGems.refreshWindow(true)
end)
replace(GemAtelier, "showGemRevelation", function(base)
  base()
  local gold = totalGold()
  for i = 0, 2 do
    local cost = child("gemRevealCost" .. i)
    cost.gold:setColor(gold < GemRevealPrice[i] and "#d33c3c" or "#c0c0c0")
  end
end)
replace(GemAtelier, "managePage", function(_, button, forward)
  if not button:isOn() then return end
  view.page = view.page + (forward and 1 or -1)
  view.gemID = nil
  WheelGems.refreshWindow()
end)
replace(GemAtelier, "onSearchChange", function(_, edit)
  view.search, view.page = edit:getText(), 1
  WheelGems.refreshWindow()
end)
replace(GemAtelier, "onSortQuality", function(_, widget, index)
  index = type(index) == "number" and index or widget and widget.currentIndex or 1
  view.quality, view.page, view.vessel = index - 2, 1, nil
  WheelGems.refreshWindow()
end)
replace(GemAtelier, "showLockedOnly", function(_, box)
  view.lockedOnly, view.page = box:isChecked(), 1
  WheelGems.refreshWindow()
end)
replace(GemAtelier, "onLockGem", function(_, button)
  local data = findGem(button and button.gemID)
  if not data then return end
  g_game.gemAction(3, data.gemID, 0)
  data.locked = data.locked == 1 and 0 or 1 -- the next wheel packet confirms it
  view.gemID = data.gemID
  WheelGems.refreshWindow(true)
end)

------------------------------------------------------------------------------
-- Module events (wheel.lua)
------------------------------------------------------------------------------
function WheelGems.onGameStart()
  WheelGems.ensureProtocol()
end

function WheelGems.onGameEnd()
  removeProtocol()
  clearPending()
  WheelGems.closeDialog()
  WheelGems.shopPoints = 0
end

function WheelGems.terminate()
  WheelGems.onGameEnd()
  if gemWindow then
    gemAtelierWindow = baseWindow
    gemWindow:destroy()
    gemWindow = nil
  end
end
