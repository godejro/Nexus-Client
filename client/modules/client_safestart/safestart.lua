-- Safe start window. init.lua decides which modules stay off (SafeStart);
-- this window only shows them, turns chosen ones on again for the next
-- start and leads to the previous client version.
local window, button

local reasons = {
  changed = 'changed since the last good start',
  new = 'new since the last good start',
  mod = 'add-on (mods folder)',
  kept = 'still off after a failed start'
}

local function state() return rawget(_G, 'SafeStart') end

local function updateButton()
  local s = state()
  local count = s and #s.disabled or 0
  if count > 0 and modules.client_topmenu and not button then
    button = modules.client_topmenu.addLeftButton('safeStart', tr('Safe start') .. ' (' .. count .. ')', '/images/topbuttons/debug', show, false)
  elseif count == 0 and button then
    button:destroy() button = nil
  end
  if button then button:setTooltip(tr('Safe start') .. ': ' .. count .. ' ' .. tr('module(s) off')) end
end

local function fill()
  local s = state()
  window.list:destroyChildren()
  for _, entry in ipairs(s and s.disabled or {}) do
    local row = g_ui.createWidget('SafeStartRow', window.list)
    row.entry = entry
    row.name:setText(entry.name)
    row.reason:setText(tr(reasons[entry.reason] or entry.reason))
    row.onClick = function() row.pick:setChecked(not row.pick:isChecked()) end
  end
  if s and s.active then
    window.message:setText(tr('The client did not start correctly %d times in a row. To let it start, these modules were turned off:', s.failed))
  elseif s and #s.disabled > 0 then
    window.message:setText(tr('These modules were turned off by a safe start. They come back on by themselves when a new version of them arrives.'))
  else
    window.message:setText(tr('All modules are on.'))
  end
  if s and s.pendingRestart then
    window.hint:setText(tr('Turned on modules load at the next start of the client.'))
  else
    window.hint:setText(tr('Tick a module and press "Turn on selected" to load it again at the next start. If the client still does not start, install the previous version.'))
  end
  window.turnOn:setEnabled(s ~= nil and #s.disabled > 0)
end

function show()
  if not window then return end
  fill()
  window:show() window:raise() window:focus()
end

function hide()
  if window then window:hide() end
end

local function turnOnSelected()
  local s = state()
  if not s or not s.turnOn then return end
  local names = {}
  for _, row in ipairs(window.list:getChildren()) do
    if row.pick:isChecked() then names[#names + 1] = row.entry.name end
  end
  if #names == 0 then return end
  s.turnOn(names)
  fill()
  updateButton()
end

local function previousVersion()
  local updater = modules.client_nexusupdate
  if updater and updater.openVersions then
    hide()
    updater.openVersions()
  end
end

function init()
  window = g_ui.displayUI('safestart')
  window:hide()
  window.close.onClick = hide
  window.turnOn.onClick = turnOnSelected
  window.previous.onClick = previousVersion
  window.report.onClick = function() if modules.client_errorreport then modules.client_errorreport.create() end end
  updateButton()
  local s = state()
  if s and s.active and #s.disabled > 0 then
    -- Over the launcher, after it has drawn itself.
    scheduleEvent(show, 500)
  end
end

function terminate()
  if button then button:destroy() button = nil end
  if window then window:destroy() window = nil end
end
