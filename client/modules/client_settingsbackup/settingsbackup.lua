-- Settings backup: one file in backups/ with the client settings
-- (config.otml: options, window layout, minimap...), hotkeys and keybind
-- presets, character data, bot settings (nexus_bot/storage*.json) and the bot
-- folders configs, cavebot, lua scripts and imports.
--
-- A backup is restored at the next start, before anything is loaded
-- (init.lua reads backups/pending-restore.txt), because a running client
-- writes its settings back when it closes. The current settings are saved
-- as a backup first, so a restore can always be undone.
--
-- File format (binary safe, readable by init.lua without libraries):
--   CLIENT-SETTINGS-BACKUP 1
--   created <date>
--   client <version>
--   FILE <write|work> <size> <path>
--   <size bytes>
--   ...
--   END
local window
local FOLDER = 'backups'
local EXTENSION = '.clientbackup'
local MAX_FILE = 4 * 1024 * 1024
local MAX_TOTAL = 64 * 1024 * 1024
local TEXT = { otml = true, json = true, lua = true, txt = true, cfg = true, ini = true, xml = true, otui = true }
local SKIP_DIRS = { screenshots = true, cache = true, logs = true, reports = true, backups = true, updater = true,
  things = true, sounds = true, assets = true, crash = true, temp = true, tmp = true, webview2 = true }
local WORK_DIRS = { 'CWELBOT/configs', 'CWELBOT/cavebot', 'CWELBOT/lua scripts', 'CWELBOT/imports' }

local function trim(path) return (tostring(path or ''):gsub('[/\\]+$', '')) end
local function forge() return rawget(_G, 'g_forge') end

local function collect(root, base, rel, out, state)
  local fs = forge()
  local dir = base .. (rel ~= '' and ('/' .. rel) or '')
  local ok, list = pcall(fs.listDir, dir)
  if not ok or type(list) ~= 'table' then return end
  for _, entry in ipairs(list) do
    local kind, size, name = tostring(entry):match('^(%a)|(%d+)|(.+)$')
    if kind == 'd' and not SKIP_DIRS[name:lower()] then
      collect(root, base, rel ~= '' and (rel .. '/' .. name) or name, out, state)
    elseif kind == 'f' then
      local ext = (name:match('%.([^%.]+)$') or ''):lower()
      size = tonumber(size) or 0
      if TEXT[ext] and size <= MAX_FILE and state.total + size <= MAX_TOTAL then
        local path = rel ~= '' and (rel .. '/' .. name) or name
        out[#out + 1] = { root = root, path = path, abs = dir .. '/' .. name, size = size }
        state.total = state.total + size
      end
    end
  end
end

local function gatherFiles()
  local files, state = {}, { total = 0 }
  collect('write', trim(g_resources.getWriteDir()), '', files, state)
  local work = trim(g_resources.getWorkDir())
  for _, dir in ipairs(WORK_DIRS) do collect('work', work, dir, files, state) end
  return files
end

local function installedVersion()
  if g_resources.fileExistsInWorkDir('updater/installed-version.txt') then
    return (g_resources.readFileContentsFromWorkDir('updater/installed-version.txt') or ''):match('[^\r\n]+') or '?'
  end
  return '?'
end

-- Writes a backup and returns its file name (inside backups/) and file count.
function exportBackup(label)
  local fs = forge()
  if not fs or not fs.listDir then return nil, tr('This needs the current client exe. Update the client first.') end
  pcall(g_settings.save)
  local files = gatherFiles()
  local parts = { 'CLIENT-SETTINGS-BACKUP 1', 'created ' .. os.date('%Y-%m-%d %H:%M:%S'), 'client ' .. installedVersion() }
  local count = 0
  for _, file in ipairs(files) do
    local ok, data = pcall(fs.readFile, file.abs, MAX_FILE)
    if ok and type(data) == 'string' then
      parts[#parts + 1] = 'FILE ' .. file.root .. ' ' .. #data .. ' ' .. file.path
      parts[#parts + 1] = data
      count = count + 1
    end
  end
  parts[#parts + 1] = 'END'
  local name = (label or 'settings') .. '-' .. os.date('%Y-%m-%d_%H-%M-%S') .. EXTENSION
  if not g_resources.writeFileContentsToWorkDir(FOLDER .. '/' .. name, table.concat(parts, '\n') .. '\n') then
    return nil, tr('Could not write %s.', FOLDER .. '/' .. name)
  end
  return name, count
end

local function readHeader(name)
  local ok, text = pcall(g_resources.readFileContentsFromWorkDir, FOLDER .. '/' .. name)
  if not ok or type(text) ~= 'string' or text:sub(1, 25) ~= 'CLIENT-SETTINGS-BACKUP 1\n' then return nil end
  local created = text:match('\ncreated ([^\n]+)') or '?'
  local client = text:match('\nclient ([^\n]+)') or '?'
  local _, files = text:gsub('\nFILE ', '')
  return { name = name, created = created, client = client, files = files, size = #text }
end

local function listBackups()
  local fs = forge()
  local result = {}
  if not fs then return result end
  local ok, list = pcall(fs.listDir, trim(g_resources.getWorkDir()) .. '/' .. FOLDER)
  if not ok or type(list) ~= 'table' then return result end
  for _, entry in ipairs(list) do
    local kind, _, name = tostring(entry):match('^(%a)|(%d+)|(.+)$')
    if kind == 'f' and name:sub(-#EXTENSION) == EXTENSION then
      local header = readHeader(name)
      if header then result[#result + 1] = header end
    end
  end
  table.sort(result, function(a, b) return a.created > b.created end)
  return result
end

local function restore(entry)
  local box
  local function close() if box then box:destroy() box = nil end end
  local function confirm()
    close()
    local safety, err = exportBackup('before-restore')
    if not safety then displayErrorBox(tr('Settings backup'), err) return end
    g_resources.writeFileContentsToWorkDir(FOLDER .. '/pending-restore.txt', entry.name)
    g_app.restart()
  end
  box = displayGeneralBox(tr('Restore settings'),
    tr('Restore the settings from %s?\n\nThe client restarts and loads them before anything else. Your current settings are saved first as a backup, so you can go back.', entry.created),
    { { text = tr('Restore and restart'), callback = confirm }, { text = tr('Cancel'), callback = close } }, confirm, close)
end

local function fill()
  window.list:destroyChildren()
  local backups = listBackups()
  for _, entry in ipairs(backups) do
    local row = g_ui.createWidget('BackupRow', window.list)
    local kind = entry.name:find('^before%-restore') and tr('(before restore)') or entry.name:find('^auto%-') and tr('(automatic)') or ''
    row.name:setText(entry.created .. (kind ~= '' and ('  ' .. kind) or ''))
    row.info:setText(string.format('%s, %d %s, %d KB', entry.client, entry.files, tr('files'), math.ceil(entry.size / 1024)))
    row.restore.onClick = function() restore(entry) end
  end
  if #backups == 0 then
    window.message:setText(tr('No backups yet. "Export now" saves settings, hotkeys, window layout and bot configuration into one file in the backups folder. Copy that file to another computer to move your settings.'))
  else
    window.message:setText(tr('Backups in the backups folder, newest first. The client also makes one automatically every day (the last 5 are kept). A backup contains your saved logins, so do not send it to anyone.'))
  end
end

function show()
  if not window then return end
  fill()
  window:show() window:raise() window:focus()
end

function hide()
  if window then window:hide() end
end

local function exportNow()
  local name, result = exportBackup('settings')
  if not name then displayErrorBox(tr('Settings backup'), result) return end
  fill()
  displayInfoBox(tr('Settings backup'), tr('Saved %d files to %s.', result, FOLDER .. '/' .. name))
end

-- One automatic backup a day (the last 5 are kept), so a broken setting or
-- a lost bot configuration can always be brought back.
local AUTO_KEEP = 5
local autoEvent
local function autoBackup()
  autoEvent = nil
  local fs = forge()
  if not fs or not fs.listDir or not fs.removeFile then return end
  local folder = trim(g_resources.getWorkDir()) .. '/' .. FOLDER
  local ok, list = pcall(fs.listDir, folder)
  local autos = {}
  if ok and type(list) == 'table' then
    for _, entry in ipairs(list) do
      local name = tostring(entry):match('^f|%d+|(auto%-.+' .. EXTENSION:gsub('%.', '%%.') .. ')$')
      if name then autos[#autos + 1] = name end
    end
  end
  table.sort(autos)
  if autos[#autos] and autos[#autos]:sub(6, 15) == os.date('%Y-%m-%d') then return end
  if exportBackup('auto') then
    table.sort(autos)
    for i = 1, #autos - (AUTO_KEEP - 1) do pcall(fs.removeFile, folder .. '/' .. autos[i]) end
  end
end

function init()
  autoEvent = scheduleEvent(autoBackup, 20000)
  window = g_ui.displayUI('settingsbackup')
  window:hide()
  window.close.onClick = hide
  window.export.onClick = exportNow
  window.folder.onClick = function()
    g_resources.writeFileContentsToWorkDir(FOLDER .. '/README.txt', 'Settings backups of the client. Restore them from Client Settings > Help > Settings backup.\n')
    g_platform.openDir(g_resources.getWorkDir() .. FOLDER)
  end
  local restored = rawget(_G, 'SettingsRestored')
  if restored then
    scheduleEvent(function()
      if restored.ok then
        displayInfoBox(tr('Settings backup'), tr('Settings from %s were restored (%d files).', restored.created or '?', restored.files or 0))
      else
        displayErrorBox(tr('Settings backup'), tr('The backup could not be restored: %s', tostring(restored.error)))
      end
    end, 800)
  end
end

function terminate()
  if autoEvent then removeEvent(autoEvent) autoEvent = nil end
  if window then window:destroy() window = nil end
end
