local version='v2026.11.3.1'
local repository='godejro/Nexus-Client'
local window,button,operation,timer,session,state,automatic,manifest,release,stage,started
local active=false
local startAnimator,stopAnimator
local listing,hideVersions,updateChannelButton
local fallbackToFull
local function request(fn,...)
  local timeout=HTTP.timeout HTTP.timeout=120
  local id=fn(...) HTTP.timeout=timeout return id
end
-- The version check itself must not keep the player waiting for minutes.
local function quick(fn,...)
  local timeout=HTTP.timeout HTTP.timeout=20
  local id=fn(...) HTTP.timeout=timeout return id
end
local function note(text) g_logger.info('[Nexus update] '..tostring(text)) end
local function read(path)
  if not g_resources.fileExistsInWorkDir(path) then return end
  return g_resources.readFileContentsFromWorkDir(path)
end
local function newer(a,b)
  local x,y={},{}
  for n in tostring(a):gmatch('%d+') do x[#x+1]=tonumber(n) end
  for n in tostring(b):gmatch('%d+') do y[#y+1]=tonumber(n) end
  if #x~=4 or #y~=4 then return false end
  for i=1,4 do if x[i]~=y[i] then return x[i]>y[i] end end
  return false
end
local PIN_FILE='updater/pinned-version.txt'
local function setPin(tag) g_resources.writeFileContentsToWorkDir(PIN_FILE,tag or '') end
local lastStatus
function isBusy() return active end
local function enterGame()
  active=false
  if not g_game.isOnline() and modules.client_entergame and modules.client_entergame.EnterGame then modules.client_entergame.EnterGame.show() end
end
function show() if window then window:show() window:raise() window:focus() startAnimator() end end
-- Two bars, one for the client and one for CWELBOT. Each eases toward its
-- percent and a soft light runs across it while that part is being updated;
-- a part with nothing new shows "Up to date".
local partUpdating={}
local bars={}
local targetPercent,animator=0,nil
local function barState(key)
  local bar=bars[key] if not bar then bar={shown=0,sheen=0} bars[key]=bar end
  return bar
end
local function barTarget(key)
  local updating=partUpdating[key]
  if updating==false or (updating==nil and state=='current') then return 100,false end
  if updating==nil then return state=='checking' and 0 or targetPercent,nil end
  return targetPercent,true
end
local function drawProgress()
  if not window then return end
  for _,key in ipairs({'client','bot'}) do
    local widget=window[key..'Bar'] local bar=barState(key)
    local _,updating=barTarget(key)
    local width=math.max(0,widget:getWidth()-4)
    local fillWidth=math.floor(width*bar.shown/100+0.5)
    widget.fill:setWidth(fillWidth)
    widget.fill:setVisible(fillWidth>0)
    widget.fill:setOpacity(updating==false and 0.45 or 1)
    widget.percent:setText(updating==false and 'Up to date' or string.format('%d%%',math.floor(bar.shown+0.5)))
    widget.fill.sheen:setMarginLeft(bar.sheen-48)
    local caption=window[key..'Caption']
    caption:setColor(updating==true and '#ffffff' or '#8a96aa')
  end
end
stopAnimator=function() if animator then removeEvent(animator) animator=nil end end
startAnimator=function()
  if animator then return end
  animator=cycleEvent(function()
    if not window or not window:isVisible() then stopAnimator() return end
    local busy=state=='checking' or state=='downloading' or state=='verifying' or state=='waiting'
    local settled=true
    for _,key in ipairs({'client','bot'}) do
      local bar=barState(key) local target,updating=barTarget(key)
      local diff=target-bar.shown
      if math.abs(diff)<0.2 then bar.shown=target else bar.shown=bar.shown+diff*0.12 settled=false end
      if busy and updating~=false then
        bar.sheen=bar.sheen+6
        if bar.sheen>window[key..'Bar'].fill:getWidth()+96 then bar.sheen=0 end
      else
        bar.sheen=0
      end
    end
    drawProgress()
    if not busy and settled then stopAnimator() end
  end,30)
end
local phaseText={checking='Checking for updates...',downloading='Downloading...',verifying='Verifying files...',
  waiting='Restarting...',ready='Ready to install',current='Nexus Client is up to date',available='A new update is available'}
function applyStatus(data)
  if not window then return end
  local previous=state
  lastStatus=data
  state=data.phase
  local busy=state=='checking' or state=='downloading' or state=='verifying' or state=='waiting'
  local compact=automatic and state=='checking'
  local buttons=not busy and not compact
  window:setSize({width=440,height=compact and 92 or buttons and 234 or 194})
  for _,id in ipairs({'clientCaption','clientBar','botCaption','botBar'}) do window[id]:setVisible(not compact) end
  window.update:setVisible(buttons) window.close:setVisible(buttons)
  window.channel:setVisible(buttons and not automatic) window.older:setVisible(buttons and not automatic)
  if listing then hideVersions() end
  local important=state=='error' or (state=='ready' and tostring(data.message or ''):find('Log out',1,true))
  window.message:setText(important and (data.message or '') or data.note or phaseText[state] or data.message or '')
  window.message:setColor(important and '#ff7a6b' or '#9fb4d6')
  local done,total=tonumber(data.done) or 0,tonumber(data.total) or 0
  local part=total>0 and math.min(1,done/total) or 0
  if state=='downloading' then targetPercent=part*90
  elseif state=='verifying' then targetPercent=90+part*10
  elseif state=='waiting' or state=='ready' or state=='current' then targetPercent=100
  elseif state=='checking' or state=='available' then targetPercent=0 end
  if state=='checking' and previous~='checking' then partUpdating={} bars={} end
  window.update:setText(state=='available' and 'Update' or state=='ready' and 'Restart and install' or 'Check for updates')
  window.update:setEnabled(not busy and (state~='ready' or not g_game.isOnline()))
  window.close:setText(automatic and 'Continue' or 'Close')
  window.close:setEnabled(not busy)
  drawProgress()
  if window:isVisible() then startAnimator() end
end
local function fail(message)
  note('error: '..tostring(message))
  applyStatus({phase='error',message=tostring(message)}) enterGame() show()
end
local function releaseUrl(url)
  return type(url)=='string' and url:sub(1,#('https://github.com/'..repository..'/releases/download/'))=='https://github.com/'..repository..'/releases/download/'
end
local function programPath(path)
  if type(path)~='string' or path=='' or path:find('[\\:%z\1-\31<>|?*]') or path:sub(1,1)=='/' or path:find('//',1,true) then return false end
  for part in path:gmatch('[^/]+') do
    if part=='.' or part=='..' or part:find('[. ]$') then return false end
    local device=part:upper():match('^[^.]+')
    if device=='CON' or device=='PRN' or device=='AUX' or device=='NUL' or device:match('^COM%d$') or device:match('^LPT%d$') then return false end
  end
  local lower=path:lower()
  for part in lower:gmatch('[^/]+') do
    if part=='setups' or part=='lua scripts' or part=='scripts' or part=='settings' or part=='profiles' or part=='server_profiles' then return false end
    local stem,ext=part:match('^([^%.]+)%.([^%.]+)$')
    if ({storage=true,config=true,credentials=true,accounts=true})[stem] and ({json=true,ini=true,otml=true})[ext] then return false end
  end
  local roots={['Nexus Client.exe']=true,['init.lua']=true,['LICENSE']=true,['cacert.pem']=true,['Nexus.ico']=true,['Nexus-256.png']=true,['URUCHOM_NEXUS.cmd']=true,
    ['updater/Start-Nexus.ps1']=true,['updater/Update-Library.ps1']=true}
  if roots[path] then return true end
  local extension=path:match('%.([^./]+)$')
  local code={lua=true,otui=true,otmod=true,html=true,css=true,png=true,otfont=true,glsl=true,vert=true,frag=true,json=true}
  if path:match('^modules/.+') then return code[extension]==true end
  local mod=path:match('^mods/([^/]+)/')
  if mod and ({client_mods=true,client_profiles=true,client_textedit=true,game_buttons=true,game_itemselector=true,game_tasks=true,nexus_dodatki=true,nexus_dodatki_start=true})[mod] then return code[extension]==true end
  local data=path:match('^data/([^/]+)/')
  if data and ({cursors=true,fonts=true,images=true,styles=true,particles=true})[data] then return ({lua=true,otui=true,png=true,otfont=true,otps=true,cur=true,ani=true,css=true})[extension]==true end
  if path:match('^CWELBOT/nexus_bot/[^/]+%.lua$') or path:match('^CWELBOT/nexus_bot/[^/]+%.otmod$') then return true end
  local bot=path:match('^CWELBOT/nexus_bot/([^/]+)/')
  if bot=='core' or bot=='ui' or bot=='assets' then return ({lua=true,otui=true,png=true,ogg=true,wav=true,mp3=true,otfont=true,json=true})[extension]==true end
  return false
end
-- Exported for package compatibility tests; the native installer validates again.
testProgramPath=programPath
local function validateManifest(data)
  if type(data)~='table' or data.schema~=1 or data.version~=release.version or type(data.files)~='table' or #data.files<1 or #data.files>20000 or type(data.sha256)~='string' or #data.sha256~=64 or data.sha256:find('[^a-f0-9]') then return false end
  local seen,total={},0
  for _,file in ipairs(data.files) do
    if not programPath(file.path) or seen[file.path:lower()] or type(file.sha256)~='string' or #file.sha256~=64 or file.sha256:find('[^a-f0-9]') or type(file.size)~='number' or file.size<0 or file.size%1~=0 or file.size>134217728 then return false end
    total=total+file.size seen[file.path:lower()]=true
  end
  return total<=536870912 and seen['nexus client.exe'] and seen['init.lua']
end
local function install()
  if g_game.isOnline() then applyStatus({phase='ready',message='Log out before installing the update.'}) return end
  if not g_platform.hasNexusUpdater or not g_platform.hasNexusUpdater() then fail('This EXE does not support native updates. Install the current complete client once.') return end
  local profile=''
  if modules.client_profiles and modules.client_profiles.getSelectedProfileId then profile=modules.client_profiles.getSelectedProfileId() or '' end
  if not profile:match('^[%w_.%-]*$') then profile='' end
  applyStatus({phase='waiting',message='Restarting to install the verified update...'})
  setPin(release.pin)
  local root=g_resources.getWorkDir()
  local ok=g_platform.spawnProcess(root..stage..'/Nexus Client.exe',{'--nexus-apply-update',root,session,tostring(g_platform.getProcessId()),profile})
  if not ok then fail('Could not start the verified client installer.') return end
  g_app.exit()
end
local function verifyFiles(index)
  if not window then return end
  local last=math.min(index+39,#manifest.files)
  for i=index,last do
    local file=manifest.files[i] local name=stage..'/'..file.path
    if not g_resources.fileExistsInWorkDir(name) or g_resources.fileSha256InWorkDir(name)~=file.sha256 then
      if manifest.delta then fallbackToFull('verify '..file.path) else fail('Downloaded file failed SHA256 verification: '..file.path) end
      return
    end
  end
  applyStatus({phase='verifying',message='Verifying program files...',done=last,total=#manifest.files,file=manifest.files[last].path,version=release.version})
  if last<#manifest.files then timer=scheduleEvent(function() verifyFiles(last+1) end,1) return end
  applyStatus({phase='ready',message='Update verified.',done=last,total=last,version=release.version})
  if automatic then install() end
end
-- Client and CWELBOT are updated separately. Each release names a content
-- hash of its client part and of its bot part (clientHash/botHash in the
-- manifest). A part is installed only when its hash differs from the one this
-- installation last received, so a client release never resets the bot and a
-- bot release never resets the client. A CWELBOT folder that is a git clone
-- (the bot developer's own copy) is never touched by the updater.
local PARTS_FILE='updater/installed-parts.json'
local PENDING_FILE='updater/parts-pending.json'
local function readJson(path)
  local text=read(path) if not text or text=='' then return nil end
  local ok,data=pcall(json.decode,text)
  return ok and type(data)=='table' and data or nil
end
local function isBotPath(path) return path:sub(1,8)=='CWELBOT/' end
local function isCoreFile(path) return path=='Nexus Client.exe' or path=='init.lua' end
-- An earlier version is installed together with this updater module, so the
-- rolled-back client still knows about channels and the pin.
local function isUpdaterFile(path) return path:sub(1,27)=='modules/client_nexusupdate/' end
local function botIsDeveloperCopy() return g_resources.fileExistsInWorkDir('CWELBOT/.git/HEAD') or g_resources.fileExistsInWorkDir('CWELBOT/.git') end
local function localEntry(path)
  local content=read(path)
  if not content then return nil end
  return {path=path,size=#content,sha256=g_resources.fileSha256InWorkDir(path),['local']=true}
end
-- Returns 'install', 'nothing' or nil plus a reason.
local function selectParts(data)
  local installed=readJson(PARTS_FILE) or {}
  local skipClient=type(data.clientHash)=='string' and installed.client==data.clientHash
  local skipBot=botIsDeveloperCopy() or (type(data.botHash)=='string' and installed.bot==data.botHash)
  local files,real,clientReal,botReal={},0,0,0
  for _,entry in ipairs(data.files) do
    local own=release.keepUpdater and isUpdaterFile(entry.path) and localEntry(entry.path)
    if own then
      files[#files+1]=own
    elseif isCoreFile(entry.path) and (skipClient or entry['local']==true) then
      local own=localEntry(entry.path)
      if not own then return nil,'missing '..entry.path end
      files[#files+1]=own
    elseif isBotPath(entry.path) then
      if not skipBot then files[#files+1]=entry real=real+1 botReal=botReal+1 end
    elseif not skipClient then
      files[#files+1]=entry real=real+1 clientReal=clientReal+1
    end
  end
  data.files=files
  partUpdating={client=clientReal>0,bot=botReal>0}
  local pending={version=data.version,client=data.clientHash or installed.client,bot=(botIsDeveloperCopy() and installed.bot) or data.botHash or installed.bot}
  if real==0 then
    g_resources.writeFileContentsToWorkDir('updater/installed-version.txt',data.version)
    g_resources.writeFileContentsToWorkDir(PARTS_FILE,json.encode(pending))
    version=data.version
    return 'nothing'
  end
  g_resources.writeFileContentsToWorkDir(PENDING_FILE,json.encode(pending))
  return 'install'
end
local function nothingToInstall()
  if release and release.pin then setPin(release.pin) end
  applyStatus({phase='current',message='Nexus Client is up to date.'})
  if automatic then window:hide() enterGame() else active=false end
end
local function copyLocalFiles()
  local root=g_resources.getWorkDir()
  for _,entry in ipairs(manifest.files) do
    if entry['local']==true and not g_platform.copyFile(root..entry.path,root..stage..'/'..entry.path) then return false,entry.path end
  end
  return true
end
local function fullDownload()
  active=automatic
  applyStatus({phase='downloading',message='Downloading update manifest...',version=release.version})
  operation=request(HTTP.getJSON,release.manifest,function(data,err)
    if err then fail(err) return end
    if not validateManifest(data) then fail('Invalid update manifest. Nothing was installed.') return end
    local choice,reason=selectParts(data)
    if not choice then fail('Cannot prepare update: '..tostring(reason)) return end
    if choice=='nothing' then nothingToInstall() return end
    manifest=data
    local base='updater/sessions/'..session stage=base..'/stage'
    if not g_resources.writeFileContentsToWorkDir(base..'/update.json',json.encode(manifest)) then fail('Cannot write updater staging directory.') return end
    started=g_clock.millis()
    operation=request(HTTP.download,release.url,'nexus-update-'..session,function(file,_,errorMessage)
      if errorMessage then fail(errorMessage) return end
      if not g_resources.writeDownloadedFileToWorkDir(file,base..'/package.zip',false) or g_resources.fileSha256InWorkDir(base..'/package.zip')~=manifest.sha256 then fail('Package SHA256 mismatch. Nothing was installed.') return end
      applyStatus({phase='verifying',message='Unpacking verified update...',version=release.version})
      if not g_resources.extractDownloadedArchiveToWorkDir(file,stage,'',false) then fail('Cannot unpack update.') return end
      local copied,failed=copyLocalFiles()
      if not copied then fail('Cannot prepare '..tostring(failed)) return end
      verifyFiles(1)
    end,function(percent)
      local done=release.size*math.max(0,math.min(100,tonumber(percent) or 0))/100
      applyStatus({phase='downloading',message='Downloading update...',done=done,total=release.size,speed=done/1048576/math.max(0.1,(g_clock.millis()-started)/1000),file='nexus-update.zip',version=release.version})
    end)
  end)
end
-- Small update: only the files changed since the previous release (delta.json
-- names that release in "from"). Unchanged Nexus Client.exe/init.lua are marked
-- "local" and copied from this installation into the stage, because the native
-- installer runs from the staged EXE. Any problem falls back to the full package.
fallbackToFull=function(reason)
  g_logger.info('[NexusUpdate] small update not used: '..tostring(reason))
  release.delta=nil manifest=nil
  session=session..'f'
  fullDownload()
end
local function deltaDownload()
  active=automatic
  local delta=release.delta
  applyStatus({phase='downloading',message='Downloading update manifest...',version=release.version})
  operation=request(HTTP.getJSON,delta.manifest,function(data,err)
    if err then fallbackToFull(err) return end
    local from=type(data)=='table' and tostring(data.from or ''):gsub('^v','') or ''
    if from~=tostring(version):gsub('^v','') or not validateManifest(data) then fallbackToFull('made for '..from) return end
    local choice,reason=selectParts(data)
    if not choice then fallbackToFull(reason) return end
    if choice=='nothing' then nothingToInstall() return end
    manifest=data manifest.delta=true
    local base='updater/sessions/'..session stage=base..'/stage'
    if not g_resources.writeFileContentsToWorkDir(base..'/update.json',json.encode(manifest)) then fallbackToFull('staging') return end
    started=g_clock.millis()
    operation=request(HTTP.download,delta.url,'nexus-delta-'..session,function(file,_,errorMessage)
      if errorMessage then fallbackToFull(errorMessage) return end
      if not g_resources.writeDownloadedFileToWorkDir(file,base..'/package.zip',false) or g_resources.fileSha256InWorkDir(base..'/package.zip')~=manifest.sha256 then fallbackToFull('package sha') return end
      applyStatus({phase='verifying',message='Unpacking verified update...',version=release.version})
      if not g_resources.extractDownloadedArchiveToWorkDir(file,stage,'',false) then fallbackToFull('unpack') return end
      local copied,failed=copyLocalFiles()
      if not copied then fallbackToFull('copy '..tostring(failed)) return end
      verifyFiles(1)
    end,function(percent)
      local done=delta.size*math.max(0,math.min(100,tonumber(percent) or 0))/100
      applyStatus({phase='downloading',message='Downloading update...',done=done,total=delta.size,speed=done/1048576/math.max(0.1,(g_clock.millis()-started)/1000),file='nexus-delta.zip',version=release.version})
    end)
  end)
end
local function download()
  if release.delta then deltaDownload() else fullDownload() end
end
-- Update channels.
--  beta:   every release as soon as it is published.
--  stable: the newest release that has been public for 24 hours (default).
-- channels.json in the repository can promote a release to stable at once
-- ("stable": "vX") or withdraw bad releases from both channels ("blocked").
-- A version installed from the Versions list is pinned in
-- updater/pinned-version.txt: the automatic check leaves it alone until the
-- player checks for updates manually or changes the channel.
-- Every release goes to players at once (no waiting period). A bad release
-- is stopped by adding its tag to "blocked" in channels.json.
local STABLE_DELAY=0
local function validTag(tag) return type(tag)=='string' and tag:match('^v?%d+%.%d+%.%d+%.%d+$')~=nil end
local function plainTag(tag) return tostring(tag or ''):gsub('^v','') end
local function channel()
  local chosen=g_settings.getString('updateChannel')
  if chosen=='beta' or chosen=='stable' then return chosen end
  -- The bot developer's own installation follows every release.
  return botIsDeveloperCopy() and 'beta' or 'stable'
end
local function pinned()
  local pin=(read(PIN_FILE) or ''):match('v?%d+%.%d+%.%d+%.%d+')
  if pin and plainTag(pin)==plainTag(version) then return pin end
end
local function epoch(iso)
  local y,m,d,H,M,S=tostring(iso or ''):match('^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+):(%d+)')
  if not y then return nil end
  y,m,d=tonumber(y),tonumber(m),tonumber(d)
  if m<=2 then y=y-1 end
  local era=math.floor(y/400) local yoe=y-era*400
  local doy=math.floor((153*((m+9)%12)+2)/5)+d-1
  local days=era*146097+yoe*365+math.floor(yoe/4)-math.floor(yoe/100)+doy-719468
  return days*86400+tonumber(H)*3600+tonumber(M)*60+tonumber(S)
end
-- Exported for tests.
testEpoch=epoch
local function installable(data)
  if type(data)~='table' or data.draft or not validTag(data.tag_name) then return false end
  local zip,meta
  for _,asset in ipairs(type(data.assets)=='table' and data.assets or {}) do
    if asset.name=='nexus-update.zip' then zip=asset elseif asset.name=='update.json' then meta=asset end
  end
  return zip~=nil and meta~=nil
end
local function usableReleases(list,config)
  local blocked={}
  if type(config)=='table' and type(config.blocked)=='table' then for _,tag in ipairs(config.blocked) do blocked[plainTag(tag)]=true end end
  local usable={}
  for _,data in ipairs(type(list)=='table' and list or {}) do
    if installable(data) and not blocked[plainTag(data.tag_name)] then usable[#usable+1]=data end
  end
  table.sort(usable,function(a,b) return newer(a.tag_name,b.tag_name) end)
  return usable
end
local function pickRelease(list,config,which,now)
  local usable=usableReleases(list,config)
  if #usable==0 then return nil end
  if which=='beta' then return usable[1] end
  local promoted=type(config)=='table' and validTag(config.stable) and plainTag(config.stable) or nil
  now=now or os.time()
  for _,data in ipairs(usable) do
    local published=epoch(data.published_at)
    if plainTag(data.tag_name)==promoted or (published and now-published>=STABLE_DELAY) then return data end
  end
  return usable[#usable]
end
testPickRelease=pickRelease
local function handleRelease(data,force)
  note(string.format('installed %s, chosen %s (%s)',tostring(version),tostring(data and data.tag_name),channel()))
  if not force and not newer(data.tag_name,version) then
    applyStatus({phase='current',message='Nexus Client is up to date.',note=string.format('Up to date: %s (%s)',version,channel()=='beta' and 'Beta' or 'Stable')})
    if automatic then window:hide() enterGame() else active=false end
    return
  end
  local assets={} for _,asset in ipairs(data.assets or {}) do assets[asset.name]=asset end
  local zip,meta=assets['nexus-update.zip'],assets['update.json']
  if not zip or not meta or not releaseUrl(zip.browser_download_url) or not releaseUrl(meta.browser_download_url) or type(zip.size)~='number' or zip.size<=0 or zip.size>536870912 then fail('Release package is incomplete.') return end
  release={version=data.tag_name,url=zip.browser_download_url,manifest=meta.browser_download_url,size=zip.size}
  local deltaZip,deltaMeta=assets['nexus-delta.zip'],assets['delta.json']
  if not force and deltaZip and deltaMeta and releaseUrl(deltaZip.browser_download_url) and releaseUrl(deltaMeta.browser_download_url) and type(deltaZip.size)=='number' and deltaZip.size>0 and deltaZip.size<zip.size then
    release.delta={url=deltaZip.browser_download_url,manifest=deltaMeta.browser_download_url,size=deltaZip.size}
  end
  if force then
    release.keepUpdater=true release.pin=data.tag_name
    download()
  elseif automatic then download()
  else applyStatus({phase='available',message='A new update is available.',note='New version: '..data.tag_name,version=release.version}) end
end
local function fetchChannels(callback)
  note('channels.json...')
  operation=quick(HTTP.getJSON,'https://raw.githubusercontent.com/'..repository..'/main/channels.json',function(data,err)
    note('channels.json: '..(err and ('error '..tostring(err)) or (type(data)=='table' and ('stable='..tostring(data.stable)) or 'invalid')))
    callback(not err and type(data)=='table' and data or {})
  end)
end
local function fetchReleases(count,callback)
  note('releases...')
  operation=quick(HTTP.getJSON,'https://api.github.com/repos/'..repository..'/releases?per_page='..count,function(data,err)
    note('releases: '..(err and ('error '..tostring(err)) or (type(data)=='table' and (#data..' found, newest '..tostring(data[1] and data[1].tag_name)) or 'invalid')))
    if err then callback(nil,'Cannot check updates: '..tostring(err)) return end
    if type(data)~='table' then callback(nil,'Invalid release response.') return end
    callback(data)
  end)
end
function check(auto)
  if not window or active then return end
  automatic=auto==true active=automatic
  session=tostring(g_platform.getProcessId())..'-'..tostring(g_clock.millis())
  if automatic and modules.client_entergame and modules.client_entergame.EnterGame then modules.client_entergame.EnterGame.hide() end
  local pin=pinned()
  if automatic and pin then
    -- The player chose this version; do not replace it automatically.
    applyStatus({phase='current',message='Pinned version.',note='Pinned version '..pin..' (check for updates to return)'})
    window:hide() enterGame()
    return
  end
  if not automatic then setPin(nil) end
  applyStatus({phase='checking',message='Checking for updates...'}) show()
  fetchChannels(function(config)
    if not window then return end
    fetchReleases(30,function(list,err)
      if not window then return end
      if err then fail(err) return end
      local data=pickRelease(list,config,channel())
      if not data then fail('Invalid release response.') return end
      handleRelease(data,false)
    end)
  end)
end
updateChannelButton=function()
  if not window then return end
  local beta=channel()=='beta'
  window.channel:setText(beta and 'Beta' or 'Stable')
  window.channel:setColor(beta and '#ffcf6b' or '#dfe8f3')
end
local function toggleChannel()
  if active or listing then return end
  g_settings.set('updateChannel',channel()=='beta' and 'stable' or 'beta')
  g_settings.save()
  updateChannelButton()
  check(false)
end
hideVersions=function()
  listing=false
  if not window then return end
  window.versions:setVisible(false) window.versionsScroll:setVisible(false)
  for _,id in ipairs({'clientCaption','clientBar','botCaption','botBar'}) do window[id]:setVisible(true) end
  window.older:setText('Versions')
  window:setHeight(234)
end
local function showVersions(list)
  if not window then return end
  window.versions:destroyChildren()
  local usable=usableReleases(list,nil)
  for i=1,math.min(#usable,15) do
    local data=usable[i]
    local row=g_ui.createWidget('UpdaterVersionRow',window.versions)
    local current=plainTag(data.tag_name)==plainTag(version)
    row.name:setText(data.tag_name..(current and '  (installed)' or ''))
    row.name:setColor(current and '#7fd18b' or '#ffffff')
    local y,m,d,H,M=tostring(data.published_at or ''):match('^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+)')
    row.info:setText(y and string.format('%s-%s-%s %s:%s UTC',y,m,d,H,M) or '')
    row.install:setEnabled(not current)
    row.install.onClick=function()
      if active then return end
      hideVersions()
      automatic=false
      session=tostring(g_platform.getProcessId())..'-'..tostring(g_clock.millis())
      handleRelease(data,true)
    end
  end
  if #usable==0 then fail('No earlier versions found.') return end
  listing=true
  for _,id in ipairs({'clientCaption','clientBar','botCaption','botBar'}) do window[id]:setVisible(false) end
  window.versions:setVisible(true) window.versionsScroll:setVisible(true)
  window.older:setText('Back')
  window:setHeight(320)
  window.message:setText('Choose a version to install (rollback)')
  window.message:setColor('#9fb4d6')
end
local function toggleVersions()
  if active then return end
  if listing then hideVersions() applyStatus(lastStatus or {phase='current'}) return end
  window.older:setEnabled(false)
  window.message:setText('Loading versions...')
  fetchReleases(20,function(list,err)
    if not window then return end
    window.older:setEnabled(true)
    if err then fail(err) return end
    showVersions(list)
  end)
end
-- Used by the safe start window.
function openVersions()
  if not window or active then return end
  show()
  if not listing then toggleVersions() end
end
function init()
  local saved=read('updater/installed-version.txt') if saved and newer(saved,version) then version=saved:match('v?%d+%.%d+%.%d+%.%d+') end
  -- The native installer finished the update prepared last time: remember its parts.
  local pending=readJson(PENDING_FILE)
  if pending and saved and tostring(pending.version)==saved:match('v?%d+%.%d+%.%d+%.%d+') then
    g_resources.writeFileContentsToWorkDir(PARTS_FILE,json.encode(pending))
    g_resources.writeFileContentsToWorkDir(PENDING_FILE,'')
  end
  window=g_ui.displayUI('nexusupdate') window:hide()
  window.close.onClick=function() if active then return end window:hide() enterGame() end
  window.onEscape=window.close.onClick
  window.update.onClick=function() if listing then hideVersions() end if state=='available' then download() elseif state=='ready' then install() else check(false) end end
  window.channel.onClick=toggleChannel
  window.older.onClick=toggleVersions
  updateChannelButton()
  if modules.client_topmenu then button=modules.client_topmenu.addLeftButton('nexusUpdates','Nexus updates','/images/topbuttons/options',show,false) end
  if not g_app.getCompactName():find('audit',1,true) then
    active=true
    timer=scheduleEvent(function()
      active=false
      local previous=read('updater/last-error.txt')
      if previous and previous~='' then g_resources.writeFileContentsToWorkDir('updater/last-error.txt','') fail('Previous update: '..previous) else check(true) end
    end,100)
  end
end
function terminate()
  active=false if timer then removeEvent(timer) timer=nil end
  if operation then HTTP.cancel(operation) operation=nil end
  if button then button:destroy() button=nil end
  stopAnimator()
  if window then window:destroy() window=nil end
end
