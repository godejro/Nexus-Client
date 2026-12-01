-- Server dialogs (ModalDialog): the window takes the size its content needs
-- (message, every choice in full, all buttons), within the screen.
controllerModal = Controller:new()

local MIN_WIDTH = 300
local MAX_WIDTH = 760
local VISIBLE_CHOICES_MIN = 4
local VISIBLE_CHOICES_MAX = 14
local CHOICE_HEIGHT = 16

local window

local function destroyWindow()
    if window then
        window:destroy()
        window = nil
    end
end

function controllerModal:onInit()
    g_ui.importStyle('modaldialog')
    controllerModal:registerEvents(g_game, { onModalDialog = onModalDialog })
end

function controllerModal:onTerminate()
    destroyWindow()
end

function controllerModal:onGameEnd()
    destroyWindow()
end

local function resolveModalButtons(buttons, enterButton, escapeButton)
    if not buttons or #buttons == 0 then return enterButton, escapeButton end
    local exists = {}
    for i = 1, #buttons do exists[buttons[i][1]] = true end
    local first, last = buttons[1][1], buttons[#buttons][1]
    if not exists[enterButton] then enterButton = first end
    if not exists[escapeButton] then escapeButton = #buttons > 1 and last or enterButton end
    if enterButton == escapeButton and #buttons > 1 then
        for i = #buttons, 1, -1 do
            if buttons[i][1] ~= enterButton then escapeButton = buttons[i][1] break end
        end
    end
    return enterButton, escapeButton
end

-- Servers colour texts with <font color="#rrggbb">...</font> (and other
-- simple tags). Returns the plain text and the first colour, if any.
local function plainText(text)
    text = tostring(text or '')
    local color = text:match('<[Ff][Oo][Nn][Tt][^>]-[Cc][Oo][Ll][Oo][Rr]%s*=%s*["\']?(#%x%x%x%x%x%x)')
    local plain = text:gsub('<[Bb][Rr]%s*/?>', '\n'):gsub('<[^>]->', '')
    plain = plain:gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&quot;', '"'):gsub('&#39;', "'"):gsub('&nbsp;', ' '):gsub('&amp;', '&')
    return plain, color
end

local function textWidth(widget, text)
    widget:setText(text)
    local size = widget:getTextSize()
    return size and size.width or (#text * 7)
end

function onModalDialog(id, title, message, buttons, enterButton, escapeButton, choices, priority)
    destroyWindow()
    -- C++ parse uses clientVersion for the enter/escape byte order.
    if (g_game.getProtocolVersion() > 970) ~= (g_game.getClientVersion() > 970) then
        enterButton, escapeButton = escapeButton, enterButton
    end
    enterButton, escapeButton = resolveModalButtons(buttons, enterButton, escapeButton)

    window = g_ui.createWidget('ModalDialogWindow', rootWidget)
    window:setText((plainText(title)))
    local messageLabel = window:getChildById('message')
    local choiceList = window:getChildById('choiceList')
    local choiceScroll = window:getChildById('choiceScroll')
    local buttonsPanel = window:getChildById('buttons')
    local root = rootWidget
    local paddingX = window:getPaddingLeft() + window:getPaddingRight()

    -- Width: the longest choice, the buttons and the message's longest line.
    local probe = g_ui.createWidget('ModalChoice', window)
    probe:hide()
    local widest = 0
    for _, choice in ipairs(choices) do widest = math.max(widest, textWidth(probe, (plainText(choice[2]))) + 14) end
    local buttonWidths, buttonsTotal = {}, 0
    for i, button in ipairs(buttons) do
        local w = math.max(56, textWidth(probe, (plainText(button[2]))) + 20)
        buttonWidths[i] = w
        buttonsTotal = buttonsTotal + w + 6
    end
    local messageWidest = 0
    local plainMessage, messageColor = plainText(message)
    for line in (plainMessage .. '\n'):gmatch('([^\n]*)\n') do
        messageWidest = math.max(messageWidest, textWidth(probe, line))
    end
    probe:destroy()
    local contentWidth = math.max(MIN_WIDTH - paddingX, widest + 14, buttonsTotal, math.min(messageWidest, 520))
    local width = math.min(math.min(MAX_WIDTH, root:getWidth() - 40), contentWidth + paddingX)
    window:setWidth(width)

    messageLabel:setText(plainMessage)
    if messageColor then messageLabel:setColor(messageColor) end
    messageLabel:setVisible(plainMessage ~= '')

    local function answer(buttonId)
        local focused = choiceList:getFocusedChild()
        local choice = focused and focused.choiceId or 0xFF
        g_game.answerModalDialog(id, buttonId, choice)
        destroyWindow()
    end

    local firstChoice
    if #choices > 0 then
        for i, choice in ipairs(choices) do
            local label = g_ui.createWidget('ModalChoice', choiceList)
            label.choiceId = choice[1]
            local text, color = plainText(choice[2])
            label:setText(text)
            if color then
                -- Keep the server's colour when the row is focused / hovered.
                label:setColor(color)
                label.onStyleApply = function(self) self:setColor(color) end
            end
            label:setBackgroundColor(i % 2 == 0 and '#484848' or '#414141')
            label.onDoubleClick = function() answer(enterButton) return true end
            firstChoice = firstChoice or label
        end
        local visible = math.min(VISIBLE_CHOICES_MAX, math.max(VISIBLE_CHOICES_MIN, #choices))
        choiceList:setHeight(visible * CHOICE_HEIGHT + 2)
        choiceScroll:setHeight(visible * CHOICE_HEIGHT + 2)
        choiceScroll:setVisible(#choices > visible)
        if #choices <= visible then
            choiceList:removeAnchor(AnchorRight)
            choiceList:addAnchor(AnchorRight, 'parent', AnchorRight)
        end
    else
        choiceList:hide()
        choiceScroll:hide()
        choiceList:setHeight(0)
    end

    -- Buttons right-aligned in the server's order.
    local previous
    for i = #buttons, 1, -1 do
        local button = g_ui.createWidget('ModalButton', buttonsPanel)
        button:setText((plainText(buttons[i][2])))
        button:setWidth(buttonWidths[i])
        button:addAnchor(AnchorTop, 'parent', AnchorTop)
        if previous then
            button:addAnchor(AnchorRight, previous:getId(), AnchorLeft)
        else
            button:addAnchor(AnchorRight, 'parent', AnchorRight)
        end
        button:setId('modalButton' .. i)
        local buttonId = buttons[i][1]
        button.onClick = function() answer(buttonId) end
        previous = button
    end

    local confirmAt = g_clock.millis() + 180
    window.onEnter = function() if g_clock.millis() >= confirmAt then answer(enterButton) end end
    window.onEscape = function() if g_clock.millis() >= confirmAt then answer(escapeButton) end end

    -- Height once the message has its wrapped size.
    local function fit()
        if not window then return end
        local messageHeight = messageLabel:isVisible() and messageLabel:getHeight() or 0
        local listHeight = #choices > 0 and (choiceList:getHeight() + 8) or 0
        local height = window:getPaddingTop() + window:getPaddingBottom() + messageHeight + listHeight + 8 + 2 + 8 + 22 + 6
        window:setHeight(math.min(root:getHeight() - 40, height))
        window:show()
        window:raise()
        window:focus()
        if firstChoice then
            choiceList:focusChild(firstChoice, KeyboardFocusReason)
        end
    end
    window:hide()
    addEvent(function() addEvent(fit) end)
end
