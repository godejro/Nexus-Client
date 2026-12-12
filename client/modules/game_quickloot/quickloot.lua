QuickLoot = {}

local function getFilter(id)
    local filter = {
        [1] = 0,
        [2] = 1
    }
    return filter[id]
end

quickLootController = Controller:new()
quickLootController:setUI('quickloot')
function quickLootController:onInit()

    QuickLoot.Define()

    QuickLoot.data = {
        filter = 1,
        loots = {
            {},
            {}
        }
    }

    quickLootController.ui:hide()

    quickLootController:registerEvents(g_game, {
        onQuickLootContainers = QuickLoot.start
    })
    Keybind.new("Loot", "Quick Loot Nearby Corpses", "Alt+Q", "")
    Keybind.bind("Loot", "Quick Loot Nearby Corpses", {
      {
        type = KEY_DOWN,
        callback = function() g_game.sendQuickLoot(2) end,
      }
    })

end

function quickLootController:onTerminate()
    Keybind.delete("Loot", "Quick Loot Nearby Corpses")
    if QuickLoot.mouseGrabberWidget then
        QuickLoot.mouseGrabberWidget:destroy()
        QuickLoot.mouseGrabberWidget = nil
    end

    QuickLoot = {}
end

function quickLootController:onGameStart()
    if not g_game.getFeature(GameThingQuickLoot) then
        return
    end
    if not QuickLoot.mouseGrabberWidget then
        QuickLoot.mouseGrabberWidget = g_ui.createWidget("UIWidget")
    end
    QuickLoot.mouseGrabberWidget:setVisible(false)
    QuickLoot.mouseGrabberWidget:setFocusable(false)

    QuickLoot.mouseGrabberWidget.onMouseRelease = QuickLoot.onChooseItem
    QuickLoot.lastSelectBag = nil
    QuickLoot.ErrorWindow = nil

    local player = g_game.getLocalPlayer()
    quickLootController.ui.information.vipPanel.premium:setOn(not (player and player:isPremium()))
    if not QuickLoot.load() then return end

    g_game.requestQuickLootBlackWhiteList(getFilter(QuickLoot.data.filter),
        #QuickLoot.data.loots[QuickLoot.data.filter], QuickLoot.data.loots[QuickLoot.data.filter])
end

function quickLootController:onGameEnd()
    if not g_game.getFeature(GameThingQuickLoot) then
        return
    end
    QuickLoot.save()
    QuickLoot.path = nil
    if quickLootController.ui:isVisible() then
        quickLootController.ui:hide()
    end
end

function QuickLoot.Define()
    function QuickLoot.filter(widget, isChecked)
        if not QuickLoot.path then return end
        local previous = QuickLoot.data.filter
        widget:setChecked(true)

        isChecked = true

        local accepted = quickLootController.ui.filters.accepted
        local skipped = quickLootController.ui.filters.skipped
        local add_text = string.format("Add to %s Loot List", widget:getId():gsub("^%l", string.upper))
        local clear_text = string.format("Clear %s Loot List", widget:getId():gsub("^%l", string.upper))

        if widget == skipped and isChecked then
            quickLootController.ui.filters.accepted:setChecked(false)
            quickLootController.ui.filters.add:setText(add_text)
            quickLootController.ui.filters.clear:setText(clear_text)

            QuickLoot.data.filter = 1
        end

        if widget == accepted and isChecked then
            quickLootController.ui.filters.skipped:setChecked(false)
            quickLootController.ui.filters.add:setText(add_text)
            quickLootController.ui.filters.clear:setText(clear_text)

            QuickLoot.data.filter = 2
        end

        if previous ~= QuickLoot.data.filter then QuickLoot.save(true) end
        g_game.requestQuickLootBlackWhiteList(getFilter(QuickLoot.data.filter),
            #QuickLoot.data.loots[QuickLoot.data.filter], QuickLoot.data.loots[QuickLoot.data.filter])
        QuickLoot.loadFilterItems()
    end

    function QuickLoot.lootExists(itemId, filter)
        if not filter then
            filter = QuickLoot.data.filter
        end
        return table.contains(QuickLoot.data.loots[filter], itemId)
    end

    function QuickLoot.addLootList(itemId,filter)
        if not filter then
            filter = QuickLoot.data.filter
        end
        if table.contains(QuickLoot.data.loots[filter], itemId) then
            return
        end

        if not QuickLoot.path then return end
        table.insert(QuickLoot.data.loots[filter], itemId)
        QuickLoot.save(true)

        g_game.requestQuickLootBlackWhiteList(getFilter(filter),
            #QuickLoot.data.loots[filter], QuickLoot.data.loots[filter])
        if quickLootController.ui:isVisible() then
            QuickLoot.loadFilterItems()
        end
    end
    function QuickLoot.clearFilterItems()
        if not QuickLoot.path then return end
        QuickLoot.data.loots[QuickLoot.data.filter] = {}
        QuickLoot.save(true)

        g_game.requestQuickLootBlackWhiteList(getFilter(QuickLoot.data.filter),
            #QuickLoot.data.loots[QuickLoot.data.filter], QuickLoot.data.loots[QuickLoot.data.filter])
        QuickLoot.loadFilterItems()
    end

    function QuickLoot.removeLootList(itemId, filter)
        if not filter then
            filter = QuickLoot.data.filter
        end
        if not table.contains(QuickLoot.data.loots[filter], itemId) then
            return
        end

        if not QuickLoot.path then return end
        table.removevalue(QuickLoot.data.loots[filter], itemId)
        QuickLoot.save(true)

        g_game.requestQuickLootBlackWhiteList(getFilter(filter),
            #QuickLoot.data.loots[filter], QuickLoot.data.loots[filter])
        if quickLootController.ui:isVisible() then
            QuickLoot.loadFilterItems()
        end
    end

    local function normalized(data)
        if type(data) ~= 'table' or type(data.loots) ~= 'table' then return end
        local result = {filter = tonumber(data.filter) == 2 and 2 or 1, loots = {{}, {}}}
        for i = 1, 2 do
            local list = data.loots[i] or data.loots[tostring(i)]
            if type(list) ~= 'table' then return end
            local seen = {}
            for _, value in pairs(list) do
                local id = tonumber(value)
                if not id or id < 1 or id > 65535 or id % 1 ~= 0 then return end
                if not seen[id] then table.insert(result.loots[i], id) seen[id] = true end
            end
        end
        return result
    end

    local function readList(path)
        if not g_resources.fileExists(path) then return end
        local ok, data = pcall(function() return normalized(json.decode(g_resources.readFileContents(path))) end)
        if ok then return data end
    end

    local function writeList(path, data)
        local ok, done = pcall(function()
            local raw = json.encode(data)
            if g_resources.writeFileContents(path, raw) == false then return false end
            return g_resources.readFileContents(path) == raw
        end)
        return ok and done
    end

    local function key(text)
        return (text:lower():gsub('[^%w%-%.]', function(c) return string.format('_%02x', c:byte()) end))
    end

    function QuickLoot.load()
        QuickLoot.path, QuickLoot.dirty = nil, false
        QuickLoot.data = {filter=1, loots={{},{}}}
        local player = g_game.getLocalPlayer()
        if not player or player:getName() == '' then return false end
        local name = player:getName():lower()
        local profile = g_game.getActiveProfileId and g_game.getActiveProfileId() or ''
        local world = g_game.getWorldName() or ''
        local path = '/settings/loot_'..key(profile)..'__'..key(world)..'__'..key(name)..'_containers.json'
        local legacy = '/settings/'..name:gsub('%s+', '_')..'_containers.json'
        local primary = g_resources.fileExists(path) and path or legacy
        local data = readList(primary) or readList(path..'.bak') or readList(legacy..'.bak')
        if not data and g_resources.fileExists(primary) then
            g_logger.warning('[QuickLoot] Invalid lists. Original preserved, no empty filter sent.')
            return false
        end
        QuickLoot.path = path
        if data then
            QuickLoot.data = data
            if primary == legacy and #data.loots[1] + #data.loots[2] > 0 then QuickLoot.save(true) end
        end
        return true
    end

    function QuickLoot.save(changed)
        local path = QuickLoot.path
        if changed then QuickLoot.dirty = true end
        if not path or not QuickLoot.dirty then return end
        local data = normalized(QuickLoot.data)
        if not data then return end
        local old = readList(path)
        if old and (#old.loots[1] + #old.loots[2] > 0) then
            if not writeList(path..'.bak',old) then
                g_logger.warning('[QuickLoot] Backup failed. Keeping previous file.')
                return
            end
        end
        if writeList(path,data) then QuickLoot.dirty = false
        else g_logger.warning('[QuickLoot] Save failed, will retry on logout.') end
    end

    function QuickLoot.restore()
        local data = QuickLoot.path and readList(QuickLoot.path..'.bak')
        if not data then return displayInfoBox(tr('Quick Loot'),tr('No saved backup for this character.')) end
        QuickLoot.data = data
        QuickLoot.save(true)
        QuickLoot.filter(data.filter == 2 and quickLootController.ui.filters.accepted or quickLootController.ui.filters.skipped,true)
    end

    function QuickLoot.start(quickLootFallbackToMainContainer, lootContainers)
        local player = g_game.getLocalPlayer()
        local vipPanel = quickLootController.ui.information.vipPanel
        local loots = lootContainers
        local fallback = quickLootFallbackToMainContainer

        -- Store lootContainers globally so other modules can access it
        -- Store a copy to avoid interfering with the local variable
        QuickLoot.lootContainers = {}
        if lootContainers then
            for i, container in ipairs(lootContainers) do
                QuickLoot.lootContainers[i] = {container[1], container[2], container[3]}
            end
        end

        QuickLoot.loadFilterItems()

        local filter = {
            [1] = "skipped",
            [2] = "accepted"
        }

        QuickLoot.filter(quickLootController.ui.filters[filter[QuickLoot.data.filter]], true)
        quickLootController.ui.list:getLayout():disableUpdates()
        quickLootController.ui.list:destroyChildren()

        quickLootController.ui.fallbackPanel.checkbox:setChecked(fallback)
        -- LuaFormatter off
		local slotBags = {
			{ color = "#484848", name = "Unassigned", type = 31 },
			{ color = "#414141", name = "Gold", type = 30 },
			{ color = "#484848", name = "Armors", type = 1 },
			{ color = "#414141", name = "Amulets", type = 2  },
			{ color = "#484848", name = "Boots", type = 3 },
			{ color = "#414141", name = "Containers", type = 4 },
			{ color = "#484848", name = "Creature\nProducts", type = 24 },
			{ color = "#414141", name = "Decoration", type = 5 },
			{ color = "#484848", name = "Food", type = 6 },
			{ color = "#414141", name = "Helmets\nand Hats", type =7 },
			{ color = "#484848", name = "Legs", type = 8 },
			{ color = "#414141", name = "Others", type = 9 },

			{ color = "#414141", name = "Potions", type = 10 },
			{ color = "#484848", name = "Rings", type = 11 },
			{ color = "#414141", name = "Runes", type = 12 },
			{ color = "#484848", name = "Shields", type = 13 },
			{ color = "#414141", name = "Tools", type = 14 },
			{ color = "#484848", name = "Valuables", type = 15 },
			{ color = "#414141", name = "Weapons:\nAmmo", type = 16 },
			{ color = "#484848", name = "Weapons:\nAxes", type = 17 },
			{ color = "#414141", name = "Weapons:\nClubs", type = 18 },
			{ color = "#484848", name = "Weapons:\nDistance", type = 19 },
			{ color = "#414141", name = "Weapons:\nSwords", type = 20 },
			{ color = "#484848", name = "Weapons:\nWands", type = 21 },
			--{ color = "#414141", name = "Quivers" , type = 25 },

		}
		-- LuaFormatter on

        for _, slot in ipairs(slotBags) do
            local widget = g_ui.createWidget("QuicklootBagLabel", quickLootController.ui.list)
            local id = slot.type and slot.type or 0

            widget:setId(id)
            widget:setBackgroundColor(slot.color)
            widget.label:setText(slot.name)

            for _, container in pairs(lootContainers) do
                if container[1] == id then
                    local lootContainerId = container[3]
                    local obtainerContainerId = container[2]

                    widget.item:setItemId(lootContainerId)
                    widget.item2:setItemId(obtainerContainerId)
                    break
                end
            end
        end
        quickLootController.ui.list:getLayout():enableUpdates()
        quickLootController.ui.list:getLayout():update()
    end

    function QuickLoot.loadFilterItems()
        quickLootController.ui.ignoreList:destroyChildren()

        local color = "#484848"

        for _, itemId in ipairs(QuickLoot.data.loots[QuickLoot.data.filter]) do
            local name = g_things.getThingType(itemId, ThingCategoryItem):getName()
            local widget = g_ui.createWidget("QuicLootIgnoreItem", quickLootController.ui.ignoreList)

            widget:setId(itemId)
            widget:setBackgroundColor(color)
            widget.label:setText(name ~= "" and name or "Unknown")
            widget.item:setItemId(itemId)

            color = color == "#484848" and "#414141" or "#484848"
        end
    end

    function QuickLoot.search(text)
        return
    end

    function QuickLoot.clearSearch()
        local search = quickLootController.ui.search
        search:clearText()
    end

    function QuickLoot.fallback(widget, isChecked)
        g_game.openContainerQuickLoot(3, nil, {}, nil, nil, isChecked)
    end

    function QuickLoot:chooseItem()
        if g_ui.isMouseGrabbed() then
            return
        end

        QuickLoot.mouseGrabberWidget:grabMouse()
        g_mouse.pushCursor("target")

        QuickLoot.lastSelectBag = self:getParent()
        QuickLoot.actionsId = self.Select

        quickLootController.ui:hide()
    end

    function QuickLoot.confirmError()
        QuickLoot.ErrorWindow:destroy()
        quickLootController.ui:show()
    end

    function QuickLoot:onChooseItem(mousePosition, mouseButton)
        local item

        if mouseButton == MouseLeftButton then
            local clickedWidget = modules.game_interface.getRootPanel():recursiveGetChildByPos(mousePosition, false)

            if clickedWidget then
                if clickedWidget:getClassName() == "UIGameMap" then
                    -- Loot containers must be carried: the server ignores a
                    -- container on the ground, so it is never shown as set.
                    QuickLoot.ErrorWindow = displayGeneralBox(tr("Invalid Loot Container"), tr(
                        "You can only select containers you carry in your inventory."), {
                        {
                            text = tr("Ok"),
                            callback = QuickLoot.confirmError
                        },
                        anchor = AnchorHorizontalCenter
                    })
                elseif clickedWidget:getClassName() == "UIItem" and not clickedWidget:isVirtual() then
                    if clickedWidget:getItem() and clickedWidget:getItem():isContainer() then
                        item = clickedWidget:getItem()
                        g_game.openContainerQuickLoot(QuickLoot.actionsId, QuickLoot.lastSelectBag:getId(),
                            item:getPosition(), item:getId(), item:getStackPos())
                    else
                        QuickLoot.ErrorWindow = displayGeneralBox(tr("Invalid Loot Container"), tr(
                            "You can only select containers you carry in your inventory."), {
                            {
                                text = tr("Ok"),
                                callback = QuickLoot.confirmError
                            },
                            anchor = AnchorHorizontalCenter
                        })
                    end
                end
            end
        end

        if item then
            -- "item2" is the Loot column (action 0), "item" the Obtain column
            -- (action 4). The picked bag always showed up under Obtain.
            local slot = QuickLoot.actionsId == 0 and QuickLoot.lastSelectBag.item2 or QuickLoot.lastSelectBag.item
            slot:setItem(item)
            quickLootController.ui:show()
        elseif not (QuickLoot.ErrorWindow and not QuickLoot.ErrorWindow:isDestroyed()) then
            -- Clicked somewhere else: bring the window back instead of leaving it hidden.
            quickLootController.ui:show()
        end

        g_mouse.popCursor("target")
        self:ungrabMouse()

        return true
    end

    function QuickLoot:openContainer()
        for _, container in pairs(g_game.getContainers()) do
            if container:getContainerItem():getId() == self:getItemId() then
                return false
            end
        end
        g_game.openContainerQuickLoot(self.click, self:getParent():getId(), {}, nil, nil, nil)
        return true
    end

    function QuickLoot:clearItem()
        if self.borrar == 1 then
            self:getParent().item2:setItem(nil)
        else
            self:getParent().item:setItem(nil)
        end
        g_game.openContainerQuickLoot(self.borrar, self:getParent():getId(), {}, nil, nil, nil)
    end

    function QuickLoot:clearFilterItem()
        QuickLoot.removeLootList(self:getParent().item:getItemId())

        QuickLoot.loadFilterItems()
    end

    function QuickLoot.toggle()
        if not quickLootController.ui then
            return
        end

        if quickLootController.ui:isVisible() then
            return QuickLoot.hide()
        end
        QuickLoot.show()
        QuickLoot.loadFilterItems()
        local filters = quickLootController.ui.filters
        local selected = QuickLoot.data.filter == 2 and filters.accepted or filters.skipped
        if not selected:isChecked() then QuickLoot.filter(selected,true) end
    end

    function QuickLoot.show()
        if not quickLootController.ui then
            return
        end

        quickLootController.ui:show()
        quickLootController.ui:raise()
        quickLootController.ui:focus()

    end

    function QuickLoot.hide()
        if not quickLootController.ui then
            return
        end
        quickLootController.ui:hide()
    end

end
