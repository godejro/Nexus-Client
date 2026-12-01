local UI
local vocations={'All vocations','Sorcerer','Druid','Paladin','Knight','Monk'}
local vocIds={{},{1,5},{2,6},{3,7},{4,8},{9,10}}
local groups={'All groups','Attack','Healing','Support','Special','Conjure'}
-- Reference visuals only; the active server remains authoritative for combat.
local previewInfo=dofile('/game_cyclopedia/tab/magicalArchives/reference.lua')
local selected,additional=false,false
local function contains(list,value)
    for _,v in ipairs(list or {}) do if v==value then return true end end
    return false
end
-- Area of a spell around the caster (facing north), like the Tibia 15
-- preview: cells {dx, dy} that show the effect.
local AREAS = {
    ['exori'] = 'square1', ['exori gran'] = 'square1', ['exori mas'] = 'circle2', ['exori min'] = 'front3',
    ['exori amp kor'] = 'square1', ['exori gran mas nia'] = 'circle2', ['exori mas res'] = 'circle2',
    ['exevo gran mas flam'] = 'circle4', ['exevo gran mas vis'] = 'circle4', ['exevo gran mas tera'] = 'circle4',
    ['exevo gran mas frigo'] = 'circle4', ['exevo mas san'] = 'circle3', ['exevo tempo mas san'] = 'circle3',
    ['exevo flam hur'] = 'wave4', ['exevo frigo hur'] = 'wave4', ['exevo tera hur'] = 'wave4', ['exevo vis hur'] = 'wave4',
    ['exevo gran frigo hur'] = 'wave4', ['exevo gran flam hur'] = 'wave4', ['exevo ulus frigo'] = 'wave4', ['exevo ulus tera'] = 'wave4',
    ['exevo infir flam hur'] = 'wave3', ['exevo infir frigo hur'] = 'wave3', ['exevo dis flam hur'] = 'wave3',
    ['exevo vis lux'] = 'beam4', ['exevo gran vis lux'] = 'beam4', ['exevo max mort'] = 'beam4',
    ['exevo mort ora'] = 'circle2', ['exevo fur frigo'] = 'circle2', ['exevo fur tera'] = 'circle2',
    ['exura gran mas res'] = 'circle3', ['exura mas res'] = 'circle2', ['exura gran sio'] = 'target', ['exura sio'] = 'target',
}
local function areaCells(info)
    local shape = AREAS[info.words or '']
    if not shape then
        shape = ((info.range or 0) > 0 or info.needTarget) and 'target' or 'self'
    end
    local cells, extent = {}, 1
    local kind, size = shape:match('^(%a+)(%d*)$')
    size = tonumber(size) or 1
    if kind == 'self' then
        cells[#cells + 1] = { 0, 0 }
    elseif kind == 'square' then
        for dy = -size, size do for dx = -size, size do if dx ~= 0 or dy ~= 0 then cells[#cells + 1] = { dx, dy } end end end
        extent = size
    elseif kind == 'circle' then
        for dy = -size, size do for dx = -size, size do
            if (dx ~= 0 or dy ~= 0) and dx * dx + dy * dy <= size * size + size then cells[#cells + 1] = { dx, dy } end
        end end
        extent = size
    elseif kind == 'wave' then
        for k = 1, size do
            local half = math.floor(k / 2)
            for dx = -half, half do cells[#cells + 1] = { dx, -k } end
        end
        extent = size
    elseif kind == 'beam' then
        for k = 1, size do cells[#cells + 1] = { 0, -k } end
        extent = size
    elseif kind == 'front' then
        for dx = -1, 1 do cells[#cells + 1] = { dx, -1 } end
    else -- target: a creature two squares away
        cells[#cells + 1] = { 0, -2 }
        extent = 2
    end
    return cells, math.max(2, math.min(4, extent + 1)), shape
end

local previewEvent
local function stopPreview()
    if previewEvent then removeEvent(previewEvent) previewEvent = nil end
end

local function effectValid(effectId)
    if not effectId then return false end
    local ok, valid = pcall(function()
        local thing = g_things.getThingType(effectId, ThingCategoryEffect)
        return thing and thing:getId() == effectId and thing:getWidth() > 0 and thing:getAnimationPhases() > 0
    end)
    return ok and valid
end

local function drawPreview(info)
    stopPreview()
    local panel = UI.details.preview
    for _, child in ipairs(panel:getChildren()) do if child:getId() ~= 'caption' then child:destroy() end end
    local metadata = previewInfo[info.words] or {}
    local effectId = tonumber(info.effectId) or metadata.effect
    local validEffect = effectValid(effectId)
    panel.caption:setText(validEffect and '' or 'No animation provided by the server assets')
    local cells, radius, shape = areaCells(info)
    local count = radius * 2 + 1
    local cell = math.min(32, math.floor(math.min(panel:getWidth() - 12, panel:getHeight() - 24) / count))
    if cell < 12 then cell = 12 end
    local grid = g_ui.createWidget('UIWidget', panel)
    grid:setSize({ width = cell * count, height = cell * count })
    grid:addAnchor(AnchorHorizontalCenter, 'parent', AnchorHorizontalCenter)
    grid:addAnchor(AnchorVerticalCenter, 'parent', AnchorVerticalCenter)
    grid:setMarginTop(-8)
    local area = {}
    for _, c in ipairs(cells) do area[c[1] .. ':' .. c[2]] = true end
    local effects = {}
    for y = -radius, radius do for x = -radius, radius do
        local tile = g_ui.createWidget('UIWidget', grid)
        tile:setSize({ width = cell, height = cell })
        tile:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        tile:addAnchor(AnchorTop, 'parent', AnchorTop)
        tile:setMarginLeft((x + radius) * cell)
        tile:setMarginTop((y + radius) * cell)
        -- Metal floor plate like the Tibia 15 preview: flat grey face, light
        -- top/left edge, dark bottom/right edge and four small rivets.
        tile:setBackgroundColor('#8f9c9e')
        tile:setPhantom(true)
        local function strip(anchorA, anchorB, w, h, color)
            local part = g_ui.createWidget('UIWidget', tile)
            part:addAnchor(anchorA[1], 'parent', anchorA[2])
            part:addAnchor(anchorB[1], 'parent', anchorB[2])
            part:setSize({ width = w, height = h })
            part:setBackgroundColor(color)
            part:setPhantom(true)
            return part
        end
        strip({ AnchorTop, AnchorTop }, { AnchorLeft, AnchorLeft }, cell, 1, '#c3cdcf')
        strip({ AnchorTop, AnchorTop }, { AnchorLeft, AnchorLeft }, 1, cell, '#c3cdcf')
        strip({ AnchorBottom, AnchorBottom }, { AnchorLeft, AnchorLeft }, cell, 1, '#5d686a')
        strip({ AnchorTop, AnchorTop }, { AnchorRight, AnchorRight }, 1, cell, '#5d686a')
        if cell >= 20 then
            for _, corner in ipairs({ { AnchorTop, AnchorLeft }, { AnchorTop, AnchorRight }, { AnchorBottom, AnchorLeft }, { AnchorBottom, AnchorRight } }) do
                local rivet = strip({ corner[1], corner[1] }, { corner[2], corner[2] }, 2, 2, '#6e7a7c')
                if corner[1] == AnchorTop then rivet:setMarginTop(3) else rivet:setMarginBottom(3) end
                if corner[2] == AnchorLeft then rivet:setMarginLeft(3) else rivet:setMarginRight(3) end
            end
        end
        local isCaster = x == 0 and y == 0
        local isTarget = shape == 'target' and x == 0 and y == -2
        if (isCaster or isTarget) and g_game.getLocalPlayer() then
            local creature = g_ui.createWidget('Creature', tile)
            creature:fill('parent')
            creature:setOutfit(isCaster and g_game.getLocalPlayer():getOutfit() or { type = 130, head = 78, body = 68, legs = 58, feet = 76 })
            creature:setDirection(isCaster and North or South)
            creature:setPhantom(true)
            creature:setImageSource('')
            creature:setBackgroundColor('#00000000')
            creature:setBorderWidth(0)
        end
        if validEffect and area[x .. ':' .. y] then
            local effect = g_ui.createWidget('Effect', tile)
            effect:fill('parent')
            effect:setVirtual(true)
            effect:setPhantom(true)
            effect:setEffectId(effectId)
            effects[#effects + 1] = effect
        end
    end end
    -- The animation plays again and again, like in the Tibia client.
    if #effects > 0 then
        previewEvent = cycleEvent(function()
            if not UI or UI:isDestroyed() or grid:isDestroyed() then stopPreview() return end
            for _, effect in ipairs(effects) do if not effect:isDestroyed() then effect:setEffectId(effectId) end end
        end, 1200)
    end
end

-- Statistics as a bordered 4 x 4 table (label, value, label, value).
local function fillTable(rows)
    local box = UI.details.statistics
    box:destroyChildren()
    local width = box:getWidth() - 2
    local widths = { math.floor(width * 0.22), math.floor(width * 0.28), math.floor(width * 0.22) }
    widths[4] = width - widths[1] - widths[2] - widths[3]
    for r, row in ipairs(rows) do
        local x = 1
        for c = 1, 4 do
            local cellWidget = g_ui.createWidget('Label', box)
            cellWidget:addAnchor(AnchorLeft, 'parent', AnchorLeft)
            cellWidget:addAnchor(AnchorTop, 'parent', AnchorTop)
            cellWidget:setMarginLeft(x - 1)
            cellWidget:setMarginTop((r - 1) * 20)
            cellWidget:setSize({ width = widths[c], height = 20 })
            cellWidget:setTextAlign(AlignLeftCenter)
            cellWidget:setTextOffset({ x = 6, y = 0 })
            cellWidget:setBorderWidth(1)
            cellWidget:setBorderColor('#555555')
            cellWidget:setBackgroundColor(c % 2 == 1 and '#363636' or '#2b2b2b')
            cellWidget:setColor(c % 2 == 1 and '#dfdfdf' or '#ffffff')
            cellWidget:setText(tostring(row[c] or ''))
            x = x + widths[c]
        end
    end
end

local function updateDetails()
    if not UI or UI:isDestroyed() then return end
    if not selected then
        stopPreview()
        UI.details.header.name:setText('No matching spells')
        UI.details.header.words:setText('') UI.details.header.level:setText('') UI.details.header.icon:setImageSource('')
        UI.details.statistics:destroyChildren()
        for _, child in ipairs(UI.details.preview:getChildren()) do if child:getId() ~= 'caption' then child:destroy() end end
        UI.details.preview.caption:setText('')
        return
    end
    local info = SpellInfo.Default[selected]
    local stats = previewInfo[info.words] or {}
    UI.details.header.name:setText(selected)
    UI.details.header.words:setText(info.words or '')
    UI.details.header.level:setText('Level ' .. tostring(info.level or 0))
    Spells.applyIcon(UI.details.header.icon, info)
    UI.details.combat:setOn(not additional) UI.details.additional:setOn(additional)
    if additional then
        local names = {}
        for i = 2, #vocations do
            if contains(info.vocations, vocIds[i][1]) or contains(info.vocations, vocIds[i][2]) then names[#names + 1] = vocations[i] end
        end
        fillTable({
            { 'Vocation', table.concat(names, ', '), 'Type', tostring(info.type or 'Instant') },
            { 'Premium', info.premium and 'Yes' or 'No', 'Target', info.needTarget and 'Required' or 'Not required' },
            { 'Soul', tostring(info.soul or 0), 'Spell ID', tostring(info.id or '-') },
            { 'Level', tostring(info.level or 0), 'Magic Level', tostring(info.maglevel or 0) },
        })
    else
        local groupNames = {} local groupCooldown = 0
        for id, duration in pairs(info.group or {}) do groupNames[#groupNames + 1] = groups[id + 1] or tostring(id) groupCooldown = math.max(groupCooldown, tonumber(duration) or 0) end
        table.sort(groupNames)
        local _, _, shape = areaCells(info)
        local range = (info.range or 0) > 0 and (info.range .. ' sqm') or (shape == 'self' and 'Self' or '1 sqm')
        fillTable({
            { 'Mana', tostring(info.mana or 0), 'Cooldown', tostring((info.exhaustion or 0) / 1000) .. 's' },
            { 'Spell group', table.concat(groupNames, ', '), 'Group Cooldown', tostring(groupCooldown / 1000) .. 's' },
            { 'Base Power', tostring(info.basePower or stats.power or '-'), 'Magic Type', tostring(info.magicType or stats.element or '-') },
            { 'Scales with', tostring(info.scalesWith or stats.scale or '-'), 'Range', range },
        })
    end
    drawPreview(info)
end
local function refresh()
    if not UI or UI:isDestroyed() then return end
    local filter=UI.selection
    local vocation=filter.vocation:getCurrentOption().data or 1
    local group=filter.group:getCurrentOption().data or 1
    local query=filter.search:getText():lower()
    local player=g_game.getLocalPlayer()
    filter.list:destroyChildren()
    local names={}
    for name,info in pairs(SpellInfo.Default) do
        local voc=vocation==1 or contains(info.vocations,0)
        for _,id in ipairs(vocIds[vocation] or {}) do voc=voc or contains(info.vocations,id) end
        if voc and (group==1 or (info.group or {})[group-1])
          and (not filter.level:isChecked() or not player or (info.level or 0)<=player:getLevel())
          and (name:lower():find(query,1,true) or tostring(info.words):lower():find(query,1,true)) then names[#names+1]=name end
    end
    table.sort(names)
    if not contains(names,selected) then selected=names[1] end
    for _,name in ipairs(names) do
        local row=g_ui.createWidget('ArchiveSpellRow',filter.list)
        row:setText(name) row:setTooltip(name..'\n'..SpellInfo.Default[name].words)
        row.spellName=name Spells.applyIcon(row.icon,SpellInfo.Default[name])
        row:setOn(name==selected)
        row.onClick=function()
            selected=name
            for _,other in ipairs(filter.list:getChildren()) do other:setOn(other==row) end
            updateDetails()
        end
        if name==selected then row:focus() end
    end
    updateDetails()
end
function showMagicalArchives(parent)
    UI=g_ui.loadUI('magicalArchives',parent or contentContainer)
    for i,name in ipairs(vocations) do UI.selection.vocation:addOption(name,i) end
    for i,name in ipairs(groups) do UI.selection.group:addOption(name,i) end
    UI.selection.vocation.onOptionChange=refresh UI.selection.group.onOptionChange=refresh
    UI.selection.search.onTextChange=refresh UI.selection.level.onCheckChange=refresh
    UI.selection.clearSearch.onClick=function() UI.selection.search:setText('') end
    UI.onDestroy=function() stopPreview() end
    UI.details.combat.onClick=function() additional=false updateDetails() end
    UI.details.additional.onClick=function() additional=true updateDetails() end
    if controllerCyclopedia.ui then
        for _,id in ipairs({'CharmsBase','GoldBase','BestiaryTrackerButton','CharmsBase1410'}) do
            local child=controllerCyclopedia.ui:getChildById(id) if child then child:hide() end
        end
    end
    refresh() UI:show()
    -- Sizes are known one frame later (table columns, preview grid).
    addEvent(function() if UI and not UI:isDestroyed() then updateDetails() end end)
    return UI
end
