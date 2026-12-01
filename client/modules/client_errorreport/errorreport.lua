-- One-click error report. Collects versions, settings that matter for bugs,
-- the end of the client log, packet incidents and the last crash report into
-- reports/error-report-<date>.txt, copies it to the clipboard and offers to
-- open the folder. Passwords, account names, tokens, e-mail addresses and chat
-- lines are removed before anything is written.
local LOG_LINES = 400
local PACKET_LINES = 40
local hotkey = 'Ctrl+Alt+R'

local function readWork(path)
  if not g_resources.fileExistsInWorkDir(path) then return nil end
  local ok, text = pcall(g_resources.readFileContentsFromWorkDir, path)
  return ok and text or nil
end

local function tail(text, count)
  if not text or text == '' then return {} end
  local lines = {}
  for line in text:gmatch('[^\r\n]+') do
    lines[#lines + 1] = line
    if #lines > count * 2 then
      local keep = {}
      for i = #lines - count + 1, #lines do keep[#keep + 1] = lines[i] end
      lines = keep
    end
  end
  if #lines > count then
    local keep = {}
    for i = #lines - count + 1, #lines do keep[#keep + 1] = lines[i] end
    lines = keep
  end
  return lines
end

-- Values that must never leave the computer, taken from the running client.
local function secrets()
  local list = {}
  local function add(value)
    value = tostring(value or '')
    if #value >= 3 then list[#list + 1] = value end
  end
  local G = rawget(_G, 'G')
  if type(G) == 'table' then
    add(G.account) add(G.password) add(G.authenticatorToken) add(G.sessionKey)
  end
  local enter = modules.client_entergame and modules.client_entergame.EnterGame
  if enter and enter.getAccountName then pcall(function() add(enter.getAccountName()) end) end
  -- Longest first, so a password containing the account name is fully hidden.
  table.sort(list, function(a, b) return #a > #b end)
  return list
end

local BLOCKED = { 'password', 'passwd', 'pass=', 'token', 'secret', 'sessionkey', 'session key', 'authenticator',
  'account name', 'accountname', 'account=', 'account:', 'e-mail', 'email' }
local CHAT = { ' says:', ' whispers:', ' yells:', ' spells:', '[private]', '-> ', ' <- ', 'talk(', 'onTalk', 'channel message' }

local function clean(lines, hidden)
  local out, removed = {}, 0
  for _, line in ipairs(lines) do
    local lower = line:lower()
    local drop = false
    for _, word in ipairs(BLOCKED) do if lower:find(word, 1, true) then drop = true break end end
    if not drop then for _, word in ipairs(CHAT) do if lower:find(word:lower(), 1, true) then drop = true break end end end
    if drop then
      removed = removed + 1
    else
      for _, value in ipairs(hidden) do
        local start = 1
        while true do
          local a, b = line:find(value, start, true)
          if not a then break end
          line = line:sub(1, a - 1) .. '***' .. line:sub(b + 1)
          start = a + 3
        end
      end
      line = line:gsub('[%w%._%-]+@[%w%-]+%.[%w%.%-]+', '***@***')
      out[#out + 1] = line
    end
  end
  return out, removed
end

local function safeCall(fn, ...)
  local ok, value = pcall(fn, ...)
  if ok and value ~= nil then return tostring(value) end
  return '?'
end

local function section(parts, title)
  parts[#parts + 1] = ''
  parts[#parts + 1] = '== ' .. title .. ' =='
end

local function build()
  local parts = {}
  local hidden = secrets()
  parts[#parts + 1] = '== Error report =='
  parts[#parts + 1] = 'Created: ' .. os.date('%Y-%m-%d %H:%M:%S')
  parts[#parts + 1] = 'Client: ' .. safeCall(g_app.getName) .. ' ' .. safeCall(g_app.getVersion) .. ' rev ' .. safeCall(g_app.getBuildRevision) ..
    ' (' .. safeCall(g_app.getBuildCommit) .. ') built ' .. safeCall(g_app.getBuildDate) .. ' ' .. safeCall(g_app.getBuildArch)
  parts[#parts + 1] = 'Installed version: ' .. ((readWork('updater/installed-version.txt') or '?'):match('[^\r\n]+') or '?')
  parts[#parts + 1] = 'Update channel: ' .. (g_settings.getString('updateChannel') ~= '' and g_settings.getString('updateChannel') or 'default')
  local pin = readWork('updater/pinned-version.txt')
  if pin and pin ~= '' then parts[#parts + 1] = 'Pinned version: ' .. pin end
  local botVersion = readWork('CWELBOT/VERSION')
  parts[#parts + 1] = 'CWELBOT: ' .. ((botVersion or '?'):match('[^\r\n]+') or '?')
  parts[#parts + 1] = 'System: ' .. safeCall(g_platform.getOSName) .. ', client number ' .. tostring(rawget(_G, 'NEXUS_INSTANCE_SLOT') or 1)
  parts[#parts + 1] = 'Graphics: ' .. safeCall(g_graphics.getVendor) .. ' | ' .. safeCall(g_graphics.getRenderer) .. ' | ' .. safeCall(g_graphics.getVersion)
  parts[#parts + 1] = 'Window: ' .. safeCall(function() local s = g_window.getSize() return s.width .. 'x' .. s.height end) ..
    (safeCall(g_window.isFullscreen) == 'true' and ' fullscreen' or '')
  parts[#parts + 1] = 'Online: ' .. tostring(g_game.isOnline()) .. ', client version ' .. safeCall(g_game.getClientVersion) .. ', protocol ' .. safeCall(g_game.getProtocolVersion)
  local G = rawget(_G, 'G')
  if type(G) == 'table' and G.host then parts[#parts + 1] = 'Server: ' .. tostring(G.host) .. ':' .. tostring(G.port or '?') end
  if modules.client_profiles and modules.client_profiles.getSelectedProfileId then
    parts[#parts + 1] = 'Server profile: ' .. safeCall(modules.client_profiles.getSelectedProfileId)
  end
  local updateError = readWork('updater/last-error.txt')
  if updateError and updateError ~= '' then parts[#parts + 1] = 'Last update error: ' .. updateError end

  local safe = rawget(_G, 'SafeStart')
  if safe then
    section(parts, 'Safe start')
    parts[#parts + 1] = 'Unfinished starts before this one: ' .. tostring(safe.failed) .. (safe.active and ' (safe start active)' or '')
    for _, entry in ipairs(safe.disabled or {}) do parts[#parts + 1] = 'off: ' .. entry.name .. ' (' .. entry.reason .. ')' end
  end

  section(parts, 'Modules')
  local loaded, notLoaded = 0, {}
  for _, module in ipairs(g_modules.getModules()) do
    if module:isLoaded() then
      loaded = loaded + 1
    elseif module:isAutoLoad() then
      notLoaded[#notLoaded + 1] = module:getName()
    end
  end
  table.sort(notLoaded)
  parts[#parts + 1] = 'Loaded: ' .. loaded
  if #notLoaded > 0 then parts[#parts + 1] = 'Not loaded: ' .. table.concat(notLoaded, ', ') end

  local logName = g_app.getCompactName() .. ((rawget(_G, 'NEXUS_INSTANCE_SLOT') or 1) > 1 and ('_' .. NEXUS_INSTANCE_SLOT) or '') .. '.log'
  local logLines, removed = clean(tail(readWork(logName), LOG_LINES), hidden)
  section(parts, 'Client log (last ' .. #logLines .. ' lines' .. (removed > 0 and (', ' .. removed .. ' private lines removed') or '') .. ')')
  for _, line in ipairs(logLines) do parts[#parts + 1] = line end

  local packets = {}
  for _, line in ipairs(tail(readWork('packet.log'), 2000)) do
    if line:find('[PARSER_', 1, true) or line:find('ERROR', 1, true) then
      if #line > 900 then line = line:sub(1, 900) .. ' ...' end
      packets[#packets + 1] = line
    end
  end
  if #packets > PACKET_LINES then
    local keep = {}
    for i = #packets - PACKET_LINES + 1, #packets do keep[#keep + 1] = packets[i] end
    packets = keep
  end
  if #packets > 0 then
    section(parts, 'Packet incidents (last ' .. #packets .. ')')
    for _, line in ipairs((clean(packets, hidden))) do parts[#parts + 1] = line end
  end

  local crash = readWork('crashreport.log')
  if crash and crash ~= '' then
    local last = crash:match('.*(== application crashed.*)$') or crash
    local lines = clean(tail(last, 120), hidden)
    section(parts, 'Last crash report')
    for _, line in ipairs(lines) do parts[#parts + 1] = line end
  end

  return table.concat(parts, '\n') .. '\n'
end

function create()
  local ok, text = pcall(build)
  if not ok then
    displayErrorBox(tr('Error report'), tr('Could not create the report: %s', tostring(text)))
    return
  end
  local name = 'reports/error-report-' .. os.date('%Y-%m-%d_%H-%M-%S') .. '.txt'
  local saved = g_resources.writeFileContentsToWorkDir(name, text)
  g_window.setClipboardText(text)
  local message
  if saved then
    message = tr('The report was saved as %s and copied to the clipboard. Paste it (Ctrl+V) in a message to the client author. It contains no passwords, account names or chat.', name)
  else
    message = tr('The report was copied to the clipboard (saving the file failed). Paste it (Ctrl+V) in a message to the client author.')
  end
  local box
  local function close() if box then box:destroy() box = nil end end
  local buttons = {
    { text = tr('Open folder'), callback = function()
      close()
      g_platform.openDir(g_resources.getWorkDir() .. 'reports')
    end },
    { text = tr('OK'), callback = close }
  }
  box = displayGeneralBox(tr('Error report'), message, buttons, close, close)
end

function init()
  g_keyboard.bindKeyDown(hotkey, create)
end

function terminate()
  g_keyboard.unbindKeyDown(hotkey, create)
end
