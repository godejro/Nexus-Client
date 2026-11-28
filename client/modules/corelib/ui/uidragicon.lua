UIDragIcon = {}
local uiIcon = nil

-- Scrolling while an item is dragged: hold it near the top or bottom edge of
-- a backpack (or any scrolled list) and the list scrolls, like in Tibia. The
-- mouse wheel scrolls the list under the cursor too. The check runs only
-- while something is being dragged.
local DRAG_SCROLL_EDGE = 18
local DRAG_SCROLL_INTERVAL = 110
local dragScrollEvent = nil

local function scrollAreaAt(pos)
    local widgets = rootWidget:recursiveGetChildrenByPos(pos)
    for i = #widgets, 1, -1 do
        local widget = widgets[i]
        while widget do
            local bar = widget.verticalScrollBar
            if bar and bar:isOn() and widget:isVisible() then
                return widget, bar
            end
            widget = widget:getParent()
        end
    end
end

local function dragScrollTick()
    dragScrollEvent = nil
    if not g_ui.getDraggingWidget() then
        return
    end
    local pos = g_window.getMousePosition()
    local area, bar = scrollAreaAt(pos)
    if area then
        local rect = area:getRect()
        if pos.y < rect.y + DRAG_SCROLL_EDGE then
            if bar:getValue() > bar:getMinimum() then bar:decrement() end
        elseif pos.y > rect.y + rect.height - DRAG_SCROLL_EDGE then
            if bar:getValue() < bar:getMaximum() then bar:increment() end
        end
    end
    dragScrollEvent = scheduleEvent(dragScrollTick, DRAG_SCROLL_INTERVAL)
end

local function onDragWheel(self, mousePos, direction)
    if not g_ui.getDraggingWidget() then
        return false
    end
    local area = scrollAreaAt(mousePos)
    if area then
        area:onMouseWheel(mousePos, direction)
        return true
    end
    return false
end

local function startDragScroll()
    if not dragScrollEvent then
        dragScrollEvent = scheduleEvent(dragScrollTick, DRAG_SCROLL_INTERVAL)
    end
    connect(rootWidget, { onMouseWheel = onDragWheel })
end

local function stopDragScroll()
    if dragScrollEvent then
        removeEvent(dragScrollEvent)
        dragScrollEvent = nil
    end
    disconnect(rootWidget, { onMouseWheel = onDragWheel })
end

function UIDragIcon:display(item)
    startDragScroll()
    if modules.client_options.getOption('showDragIcon') then
        if uiIcon == nil then
            uiIcon = g_ui.createWidget('UIDragIcon', rootWidget)
            uiIcon:setVirtual(true)
            uiIcon:setShowCount(false)
            -- The icon follows the cursor; it must not catch the mouse wheel,
            -- so a backpack under it still scrolls while an item is dragged.
            uiIcon:setDraggable(false)
            uiIcon:setPhantom(true)
        end
        
        uiIcon:setItem(item)
        uiIcon:show()
        
        connect(rootWidget, { onMouseMove = onMouseMove })
    end
end

function UIDragIcon:hide()
    stopDragScroll()
    if uiIcon ~= nil then
        uiIcon:hide()
        disconnect(rootWidget, { onMouseMove = onMouseMove })
    end
end

function UIDragIcon:destroy()
    stopDragScroll()
    if uiIcon ~= nil then
        disconnect(rootWidget, { onMouseMove = onMouseMove })
        uiIcon:destroy()
        uiIcon = nil
    end
end

function onMouseMove(self, mousePos, mouseMoved)
    if uiIcon ~= nil then
        uiIcon:setPosition(mousePos)
    end
end