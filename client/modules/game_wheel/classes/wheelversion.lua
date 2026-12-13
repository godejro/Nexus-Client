-- Wheel of Destiny per protocol version.
--
-- The wheel data in bonus.lua / icons.lua / wheelclass.lua is the layout of
-- protocol 15.11 up to 15.24. Protocol 15.25 (Vocation Adjustments, June 2026)
-- replaced or changed several conviction perks, revelation perks and the
-- mitigation values; 15.30 keeps that layout. This file applies those changes
-- on top of the base data while the connected server uses 15.25 or newer, and
-- restores the base data for older servers. Slice positions do not change
-- (except the Knight's Groundshaker / Shield Slam swap), so the points the
-- server stores per slice stay where they are.
--
-- Source: CipSoft, "Vocation Adjustments Release State" (tibia.com news 8833)
-- and the 15.25 update notes.

WheelVersion = WheelVersion or {}

local MODERN_PROTOCOL = 1525
local GEMS_PROTOCOL = 1540 -- eight free gem vessels, see wheel1540.lua
local ICON_PATH = "/modules/game_wheel/images/spells/"

-- Conviction slots that differ from the base data (15.25+). aug1/aug2 are
-- the Stage I / Stage II effects; icon replaces the slice icon.
local SPELLS = {
  [KNIGHT] = {
    spell_1 = { name = "Front Sweep", aug1 = "+40% Base Power", aug2 = "Hits 2 more squares to the\nsides (5 in total)" },
    -- Shield Slam replaces Chivalrous Challenge and swapped places with Groundshaker.
    spell_2 = { name = "Shield Slam", aug1 = "+15% Life Leech", aug2 = "+25% Damage Reduction\n(75% in total)", icon = "shield_slam" },
    spell_3 = { name = "Groundshaker", aug1 = "-2s Cooldown", aug2 = "+12.5% Base Damage", iconFrom = "spell_2" },
  },
  [PALADIN] = {
    spell_1 = { name = "Ethereal Barrage", aug1 = "+10% Life Leech", aug2 = "+10% Critical Hit Chance", icon = "ethereal_barrage" },
    spell_3 = { name = "Divine Dazzle", aug1 = "Jumps to +2 additional\ntargets", aug2 = "-8s Cooldown" },
    spell_4 = { name = "Divine Barrage", aug1 = "+10% Base Damage", aug2 = "+15% Base Damage", icon = "divine_barrage" },
  },
  [SORCERER] = {
    spell_2 = { name = "Special Spells", aug1 = "-4s Cooldown", aug2 = "+50% Base Damage" },
    spell_3 = { name = "Death Echo", aug1 = "-2s Cooldown", aug2 = "+8% Base Damage", icon = "death_echo" },
    spell_4 = { name = "Energy Wave", aug1 = "Affected area enlarged", aug2 = "+10% Base Damage" },
  },
  [DRUID] = {
    -- The slots follow the layout table of the official 15.25 - 15.40 clients.
    spell_1 = { name = "Forked Spells", aug1 = "-2s Cooldown", aug2 = "Hits +1 additional target", icon = "forked_glacier",
      note = "Improves Forked Glacier and\nForked Thorns" },
    spell_3 = { name = "Heal Friend", aug1 = "+4% Base Healing", aug2 = "+6% Base Healing", iconFrom = "spell_5" },
    spell_4 = { name = "Terra Wave", aug1 = "+5% Base Damage", aug2 = "Adds 10% life leech to this\nspell" },
    spell_5 = { name = "Strong Ice Wave", aug1 = "+6% Base Damage", aug2 = "Affected area enlarged", iconFrom = "spell_1" },
  },
  [MONK] = {
    spell_2 = { name = "Mass Spirit Mend", aug1 = "+8% Base Healing", aug2 = "-4s Cooldown" },
    spell_3 = { name = "Mystic Repulse", aug1 = "-6s Cooldown", aug2 = "+40% Base Damage" },
    spell_4 = { name = "Flurry of Blows", aug1 = "Affected area enlarged", aug2 = "+15% Base Damage" },
    spell_5 = { name = "Thousand Fist Blows", aug1 = "+40% Critical Extra Damage", aug2 = "-6s Cooldown", icon = "thousand_fist_blows" },
  },
}

-- Full texts of the base augments. The slice panel shortens some of them; the
-- tooltips and the hover panel use these.
local BASE_SPELLS = {
  [KNIGHT] = {
    spell_1 = { name = "Front Sweep", aug1 = "Adds 5% life leech to this spell", aug2 = "+14% Base Damage" },
    spell_2 = { name = "Groundshaker", aug1 = "+12.5% Base Damage", aug2 = "-2s Cooldown" },
    spell_3 = { name = "Chivalrous Challenge", aug1 = "-20 Mana Cost", aug2 = "Jumps to +1 additional target" },
    spell_4 = { name = "Intense Wound Cleansing", aug1 = "+10% Base Healing", aug2 = "-300s Cooldown" },
    spell_5 = { name = "Fierce Berserk", aug1 = "-30 Mana Cost", aug2 = "+10% Base Damage" },
  },
  [PALADIN] = {
    spell_1 = { name = "Sharpshooter", aug1 = "Enables the casting of support spells while active and Focus secondary group cooldown -8s", aug2 = "-6s Cooldown; distance skill bonus increased by +5%" },
    spell_2 = { name = "Strong Ethereal Spear", aug1 = "-2s Cooldown", aug2 = "+380% Base Damage" },
    spell_3 = { name = "Divine Dazzle", aug1 = "Jumps to +1 additional target", aug2 = "Duration increased; -4s Cooldown" },
    spell_4 = { name = "Swift Foot", aug1 = "Focus secondary group cooldown -8s. Attacks and spells are enabled but dealt damage is reduced by 50%.", aug2 = "-6s Cooldown and the damage dealt is no longer reduced." },
    spell_5 = { name = "Divine Caldera", aug1 = "-20 Mana Cost", aug2 = "+8.5% Base Damage" },
  },
  [SORCERER] = {
    spell_1 = { name = "Focus Spells", aug1 = "+8% Base Damage", aug2 = "-4s Cooldown; Focus secondary group cooldown -4s", note = "Improves Hell's Core and\nRage of the Skies" },
    spell_2 = { name = "Magic Shield", aug1 = "Enhanced effect", aug2 = "-6s Cooldown" },
    spell_3 = { name = "Sap Strength", aug1 = "Affected area enlarged", aug2 = "Damage reduction increased" },
    spell_4 = { name = "Energy Wave", aug1 = "+5% Base Damage", aug2 = "Affected area enlarged" },
    spell_5 = { name = "Great Fire Wave", aug1 = "Adds 15% critical extra damage for this spell and grants a 10% chance (non-cumulative) for a critical hit.", aug2 = "+5% Base Damage" },
  },
  [DRUID] = {
    spell_1 = { name = "Strong Ice Wave", aug1 = "Adds 3% mana leech to this spell", aug2 = "+8% Base Damage" },
    spell_2 = { name = "Mass Healing", aug1 = "+5% Base Healing", aug2 = "Affected area enlarged" },
    spell_3 = { name = "Nature's Embrace", aug1 = "+11% Base Healing", aug2 = "-10s Cooldown" },
    spell_4 = { name = "Terra Wave", aug1 = "+5% Base Damage", aug2 = "Adds 5% life leech to this spell" },
    spell_5 = { name = "Heal Friend", aug1 = "-10 Mana Cost", aug2 = "+5% Base Healing" },
  },
  [MONK] = {
    spell_1 = { name = "Chained Penance", aug1 = "Adds 3% mana leech to this spell", aug2 = "Adds 25% critical extra damage for this spell and grants a 10% chance (non-cumulative) for a critical hit." },
    spell_2 = { name = "Mass Spirit Mend", aug1 = "+8% Base Healing", aug2 = "Affected area enlarged" },
    spell_3 = { name = "Mystic Repulse", aug1 = "-4s Cooldown", aug2 = "+40% Base Damage" },
    spell_4 = { name = "Flurry of Blows", aug1 = "Adds 5% life leech to this spell", aug2 = "+15% Base Damage" },
    spell_5 = { name = "Sweeping Takedown", aug1 = "Adds 3% mana leech to this spell", aug2 = "Adds 25% critical extra damage for this spell and grants a 10% chance (non-cumulative) for a critical hit." },
  },
}

-- What the plain slices do (they had no description at all).
local PLAIN_TOOLTIPS = {
  lifeleech = "Increases your life leech: a part of the damage you deal is returned\nto you as hit points.",
  manaleech = "Increases your mana leech: a part of the damage you deal is returned\nto you as mana.",
  skill = {
    [KNIGHT] = "Increases your sword, axe and club fighting skill.",
    [PALADIN] = "Increases your distance fighting skill.",
    [SORCERER] = "Increases your magic level.",
    [DRUID] = "Increases your magic level.",
    [MONK] = "Increases your fist fighting skill.",
  },
}

-- Vocation passive conviction perks (WheelConsts special_1 / special_2).
local SPECIALS = {
  special_1 = {
    [DRUID] = { "Healing Link", "If you heal someone with Nature's Embrace or Heal Friend, you\nalso heal yourself for 25% of the applied healing." },
    [MONK] = { "Guiding Presence", "Gain an aura that shares 100% of your mantra with members of\nyour group." },
  },
  special_2 = {
    [KNIGHT] = { "Battle Healing", "Increases the effect of your healing spells by 10%.\nThe bonus is tripled while you wear a shield." },
    [SORCERER] = { "Focus Mastery", "Increases the damage of your next damage spell by 35% within 12\nseconds after casting a focus spell. Also reduces the cooldown of\nfocus spells by 2 seconds." },
    [MONK] = { "Sanctuary", "Consuming Harmony creates a field lasting 5 seconds, increasing your\ndamage and healing done by 2% for each Harmony consumed. The field\nalso adds 10% damage against adjacent enemies and 10% healing to\nadjacent allies." },
  },
}

-- Revelation perks per domain that differ (title, then description parts:
-- plain strings, or {a, b, c} values for stage 1/2/3).
local REVELATIONS = {
  [KNIGHT] = {
    [3] = { title = "Combat Mastery\nImprove your combat\nprowess based on the\nequipment you use.",
      text = { "Reduces the damage you take based on your missing hit points;\ndoubled while you wear a shield. Increases the damage you deal\nbased on your target's missing hit points; doubled while you wield\na two-handed weapon." } },
  },
  [SORCERER] = {
    [2] = { title = "Beam Mastery\nBoosts all of your beam spells\nand unlocks a beam spell that\ndeals death damage.",
      text = { "Your beam spells also hit the squares next to the beam for ", { "40%", "60%", "80%" },
        "\nof the initial damage. The damage still scales with the number of\ntargets hit." } },
    [3] = { title = "Lord of Destruction\nStrengthens the buffs of\nyour elemental stances.",
      text = { "Master of Flames: +", { "2%", "3%", "4%" }, " fire base power.\nMaster of Thunder: +",
        { "2%", "3%", "4%" }, " energy critical hit chance.\nMaster of Decay: +", { "15%", "22.5%", "30%" },
        " death critical extra damage." } },
  },
  [DRUID] = {
    [2] = { title = "Blessing of the Grove\nYour healing spells can heal\ncritically and heal more on\nwounded targets.",
      text = { "Healing spells can critically heal, using your critical hit chance\nand critical extra damage. They heal ", { "5%", "7.5%", "10%" },
        " more on targets below\n60% of their hit points; doubled below 30%." } },
  },
}

-- Names shown elsewhere (summary, revelation list, gem mods).
local RENAMES = { ["Drain Body"] = "Lord of Destruction" }

local function protocolVersion()
  if g_game.getProtocolVersion then
    local version = g_game.getProtocolVersion()
    if version and version > 0 then
      return version
    end
  end
  return g_game.getClientVersion()
end

function WheelVersion.isModern()
  return protocolVersion() >= MODERN_PROTOCOL
end

function WheelVersion.usesGemVessels()
  return protocolVersion() >= GEMS_PROTOCOL
end

function WheelVersion.rename(name)
  if WheelVersion.active and RENAMES[name] then
    return RENAMES[name]
  end
  return name
end

-- Augment of a slice with its full texts, whatever the version.
local function spellTexts(index)
  local bonus = WheelBonus[index - 1]
  if not bonus then return nil end
  local voc = WheelOfDestiny.vocationId
  local modern = WheelVersion.active and SPELLS[voc] and SPELLS[voc][bonus.conviction]
  return modern or (BASE_SPELLS[voc] and BASE_SPELLS[voc][bonus.conviction]), bonus
end

local function spellOverride(index)
  if not WheelVersion.active then
    return nil
  end
  local bonus = WheelBonus[index - 1]
  local list = bonus and SPELLS[WheelOfDestiny.vocationId]
  return list and list[bonus.conviction] or nil, bonus
end

-- Slice icon for 15.25+: {source, clip} or nil to keep the base icon.
function WheelVersion.sliceIcon(index)
  if WheelVersion.gems then
    return WheelGems.sliceIcon(index)
  end
  local override = spellOverride(index)
  if not override then
    return nil
  end
  if override.icon then
    return ICON_PATH .. override.icon, "0 0 32 32"
  end
  if override.iconFrom then
    local icons = WheelIcons[WheelOfDestiny.vocationId]
    for id, bonus in pairs(WheelBonus) do
      if bonus.conviction == override.iconFrom and icons[id + 1] then
        return "/images/game/wheel/icons-skillwheel-mediumperks", icons[id + 1].iconRect
      end
    end
  end
  return nil
end

------------------------------------------------------------------------------
-- Data that is a plain value: swapped in and out with the version.
------------------------------------------------------------------------------
local saved = nil

local function swapValue(tbl, key, value)
  saved[#saved + 1] = { tbl, key, tbl[key] }
  tbl[key] = value
end

local function renameStrings(tbl)
  for _, entry in pairs(tbl) do
    if type(entry) == "table" then
      for field, value in pairs(entry) do
        if type(value) == "string" then
          for old, new in pairs(RENAMES) do
            if value:find(old, 1, true) then
              swapValue(entry, field, (value:gsub(old, new)))
            end
          end
        elseif type(value) == "table" and field ~= "domain" then
          renameStrings({ value })
        end
      end
    end
  end
end

local function applyModernData()
  saved = {}
  -- Dedication perks: 0.075% mitigation multiplier per promotion point (was 0.03%).
  swapValue(WheelConsts, "mitigation", 0.075)
  -- Mitigation gem mod: 20/22/24/30% (was 5/5.5/6/7.5%), i.e. 4x the base value.
  if RegularGemDescription[30] then swapValue(RegularGemDescription[30], "bonus1", 20) end
  if BasicMods[30] then swapValue(BasicMods[30], "baseI", 20) end
  -- Vocation passives
  for key, byVocation in pairs(SPECIALS) do
    for vocation, data in pairs(byVocation) do
      if WheelConsts[key] and WheelConsts[key][vocation] then
        swapValue(WheelConsts[key], vocation, data)
      end
    end
  end
  renameStrings(SupremeGemDescription)
  for _, mods in pairs(VocationSupremeMods) do
    renameStrings(mods)
  end
end

local function restoreBaseData()
  if not saved then
    return
  end
  for i = #saved, 1, -1 do
    local entry = saved[i]
    entry[1][entry[2]] = entry[3]
  end
  saved = nil
end

-- Called whenever the wheel opens: follows the protocol of the current server.
function WheelVersion.apply()
  local modern, gems = WheelVersion.isModern(), WheelVersion.usesGemVessels()
  if modern == WheelVersion.active and gems == (WheelVersion.gems or false) then
    return
  end
  restoreBaseData()
  if modern then
    applyModernData()
  end
  if gems then
    WheelGems.applyData(swapValue)
  end
  WheelVersion.active = modern
  WheelVersion.gems = gems
  WheelGems.updateWindow(gems)
end

------------------------------------------------------------------------------
-- Text builders in the same style as bonus.lua
------------------------------------------------------------------------------
-- attribute = {sliceA, sliceB}: both slices of the same augment (WheelConsts).
local function stageUnlocked(attribute, stage)
  if type(attribute) ~= "table" then
    return false
  end
  local a, b = WheelOfDestiny.isLitFull(attribute[1]), WheelOfDestiny.isLitFull(attribute[2])
  if stage == 1 then
    return a or b
  end
  return a and b
end

local function buildSlotText(override, points, maxPoints, attribute, full)
  local t = {}
  -- Long names use the short prefix, like the base data ("Aug. Sweeping Takedown").
  local prefix = #override.name > 16 and "Aug. " or "Augmented "
  -- The panel under the wheel has room for two lines per stage.
  local function fit(text)
    local lines = WheelVersion.wrapText(text, 26)
    if not full and #lines > 2 then
      lines = { lines[1], lines[2]:sub(1, 23) .. "..." }
    end
    return table.concat(lines, "\n")
  end
  local aug1, aug2 = fit(override.aug1), fit(override.aug2)
  setStringColor(t, prefix .. override.name .. "\n", (points >= maxPoints and "#C0C0C0" or "#707070"))
  setStringColor(t, "I: " .. aug1 .. "\n", stageUnlocked(attribute, 1) and "#C0C0C0" or "#707070")
  setStringColor(t, "II: " .. aug2, stageUnlocked(attribute, 2) and "#C0C0C0" or "#707070")
  if override.note then
    setStringColor(t, "\n" .. override.note, "#707070")
  end
  return t
end

local function buildPerkTooltip(override)
  local message = {}
  local function wrapped(text) return table.concat(WheelVersion.wrapText(text, 64), "\n") end
  setStringColor(message, "I: " .. wrapped(override.aug1) .. "\n", "#3F3F3F")
  setStringColor(message, "II: " .. wrapped(override.aug2), "#3F3F3F")
  if override.note then
    setStringColor(message, "\n" .. wrapped(override.note), "#3F3F3F")
  end
  return message
end

------------------------------------------------------------------------------
-- Hooks on the base functions (installed once, when the module loads)
------------------------------------------------------------------------------
local function specialOverride(index)
  if not WheelVersion.active then
    return nil
  end
  local bonus = WheelBonus[index - 1]
  if WheelVersion.gems and bonus and bonus.conviction:find("^special_") then
    return WheelConsts[bonus.conviction][WheelOfDestiny.vocationId]
  end
  local byVocation = bonus and SPECIALS[bonus.conviction]
  if not byVocation or not byVocation[WheelOfDestiny.vocationId] then
    return nil
  end
  -- applyModernData / WheelGems.applyData put the right text here.
  return WheelConsts[bonus.conviction][WheelOfDestiny.vocationId]
end

-- Slice text of a passive: name, then the description wrapped to the slice
-- width (about 30 characters per line); shortened unless fullMessage.
function WheelVersion.wrapText(text, width)
  local lines, line = {}, ""
  for word in text:gsub("\n", " "):gmatch("%S+") do
    if #line + #word + 1 > width and #line > 0 then
      lines[#lines + 1] = line
      line = word
    else
      line = #line > 0 and (line .. " " .. word) or word
    end
  end
  if #line > 0 then lines[#lines + 1] = line end
  return lines
end

local function buildSpecialText(special, fullMessage)
  local lines = WheelVersion.wrapText(special[2], 30)
  if not fullMessage and #lines > 4 then
    lines = { lines[1], lines[2], lines[3], lines[4]:sub(1, 26) .. "..." }
  end
  return special[1] .. "\n" .. table.concat(lines, "\n")
end

local baseConvictionBonus = getConvictionBonus
function getConvictionBonus(index, fullMessage)
  if WheelVersion.gems then
    local text = WheelGems.convictionText(index, fullMessage)
    if text then
      return text
    end
  end
  local special = specialOverride(index)
  if special then
    return buildSpecialText(special, fullMessage)
  end
  local texts, slice = spellTexts(index)
  if texts then
    return buildSlotText(texts, WheelOfDestiny.pointInvested[index] or 0, slice.maxPoints, WheelConsts[slice.conviction], fullMessage)
  end
  return baseConvictionBonus(index, fullMessage)
end

local baseConvictionTooltip = getConvictionBonusTooltip
function getConvictionBonusTooltip(index)
  if WheelVersion.gems then
    local text = WheelGems.convictionTooltip(index)
    if text then
      return text
    end
  end
  local special = specialOverride(index)
  if special then
    return special[2]
  end
  local texts, bonus = spellTexts(index)
  if texts then
    return buildPerkTooltip(texts)
  end
  local plain = bonus and PLAIN_TOOLTIPS[bonus.conviction]
  if plain then
    return type(plain) == "table" and plain[WheelOfDestiny.vocationId] or plain
  end
  return baseConvictionTooltip(index)
end

-- Summary rows are keyed like getConvictionPerks' order table.
local PLAIN_ROWS = { skill = 5, lifeleech = 6, manaleech = 7 }
local PERK_ORDER = { special_1 = 1, special_2 = 2, spell_1 = 8, spell_2 = 9, spell_3 = 10, spell_4 = 11, spell_5 = 12 }

local baseConvictionPerks = getConvictionPerks
function getConvictionPerks()
  local convictions = baseConvictionPerks()
  for key, text in pairs(PLAIN_TOOLTIPS) do
    local row = convictions[PLAIN_ROWS[key]]
    if row and not row.tooltip then
      row.tooltip = type(text) == "table" and text[WheelOfDestiny.vocationId] or text
    end
  end
  if WheelVersion.gems then
    WheelGems.addConvictionRows(convictions)
  end
  for key, texts in pairs(BASE_SPELLS[WheelOfDestiny.vocationId] or {}) do
    local row = convictions[PERK_ORDER[key]]
    if row then
      row.tooltip = buildPerkTooltip(texts)
    end
  end
  if not WheelVersion.active then
    return convictions
  end
  local list = SPELLS[WheelOfDestiny.vocationId]
  if list then
    for key, override in pairs(list) do
      local row = convictions[PERK_ORDER[key]]
      if row then
        row.perk = "Aug. " .. override.name
        row.tooltip = buildPerkTooltip(override)
      end
    end
  end
  return convictions
end

local basePassiveInfo = getPassiveInfo
function getPassiveInfo(domain)
  local byVocation = WheelVersion.active and REVELATIONS[WheelOfDestiny.vocationId]
  local revelation = byVocation and byVocation[domain]
  if not revelation then
    return basePassiveInfo(domain)
  end
  local extraPoints = WheelOfDestiny.extraPassivePoints[domain] or 0
  local passive = (WheelOfDestiny.passivePoints[domain] or 0) + extraPoints
  local stage = passive >= 1000 and 3 or passive >= 500 and 2 or passive >= 250 and 1 or 0
  local message = {}
  for _, part in ipairs(revelation.text) do
    if type(part) == "table" then
      for i = 1, 3 do
        setStringColor(message, part[i], stage == i and "#ffffff" or "#3F3F3F")
        if i < 3 then setStringColor(message, "/", "#3F3F3F") end
      end
    else
      setStringColor(message, part, "#3F3F3F")
    end
  end
  return revelation.title, message
end
