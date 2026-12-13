local resourceLoaders = {
    ["otui"] = g_ui.importStyle,
    ["otfont"] = g_fonts.importFont,
    ["ttf"] = g_fonts.importFont,
    ["otf"] = g_fonts.importFont,
    ["otps"] = g_particles.importParticle,
}

-- The native updater on older installations does not accept standalone OTML.
-- Seed only public engine defaults missing from this installation. The engine
-- reads setup before Lua starts, so it takes effect on the following launch.
local function seedDefault(path, contents)
    if g_resources.fileExistsInWorkDir(path) then return end
    local ok, verified = pcall(function()
        return g_resources.writeFileContentsToWorkDir(path, contents)
            and g_resources.readFileContentsFromWorkDir(path) == contents
    end)
    if not ok or not verified then
        g_logger.error('Could not restore UI resource: ' .. path)
        return
    end
    g_logger.info('Restored UI resource: ' .. path)
end

function init()
    seedDefault('data/setup.otml', [=[
game
  sprite-size: 32
  draw-typing: false
  typing-icon: /images/game/console/typing

  map
    viewport: 8 6
    extended-view-ui: false
    max-z: 15
    sea-floor: 7
    underground-floor: 8
    aware-underground-floor-range: 2

  tile
    max-elevation: 24
    max-things: 10
    transparent-floor-view-range: 2

  creature
    draw-information-by-widget-beta: false
    force-new-walking-formula: false
    shield-blink-ticks: 500
    volatile-square-duration: 1000
    adjust-creature-information-based-crop-size: false
    use-crop-size-for-ui-draw: true
    diagonal-walk-speed: 3

  player
    diagonal-walk-speed: 3

  render
    invisible-ticks-per-frame: 75
    item-ticks-per-frame: 75
    effect-ticks-per-frame: 75
    missile-ticks-per-frame: 75
    animated-text-duration: 1000
    static-duration-per-character: 60
    min-static-text-duration: 3000

font
  widget: verdana-11px-antialised
  static-text: verdana-11px-rounded
  animated-text: verdana-11px-rounded
  creature-text: verdana-11px-rounded
  item-count: verdana-10px-rounded
]=])
    seedDefault('data/cursors/cursors.otml', [=[
Cursors
  default:
    image: default_tibia
    hot-spot: 0 0
  window:
    image: default_window
    hot-spot: 0 0
  walk:
    image: walkcursor
    hot-spot: 0 0
  talk:
    image: talkcursor
    hot-spot: 0 0
  attack:
    image: attackcursor
    hot-spot: 0 0
  quicklootcursor:
    image: quicklootcursor
    hot-spot: 0 0
  containercursor:
    image: containercursor
    hot-spot: 0 0
  lookcursor:
    image: lookcursor
    hot-spot: 0 0
  target:
    image: targetcursor
    hot-spot: 9 9
  horizontal:
    image: horizontalcursor
    hot-spot: 9 4
  vertical:
    image: verticalcursor
    hot-spot: 4 9
  text:
    image: textcursor
    hot-spot: 4 9
  pointerbutton:
    image: pointerbutton
    hot-spot: 5 0
  pointinghand:
    image: pointinghand
    hot-spot: 5 0
]=])
    local device = g_platform.getDevice()
    importResources("styles", "otui", device)
    importResources("fonts/otfont", "otfont", device)
    importResources("fonts/ttf", "ttf", device)
    importResources("fonts/ttf", "otf", device)
    importResources("particles", "otps", device)

    g_mouse.loadCursors('/cursors/cursors')
    g_gameConfig.loadFonts()
end

function terminate()
end

function importResources(dir, type, device)
    local path = '/' .. dir .. '/'
    local files = g_resources.listDirectoryFiles(path, true, false, true)
    for _, file in pairs(files) do
        if g_resources.isFileType(file, type) then
            resourceLoaders[type](file)
        end
    end

    -- try load device specific resources
    if device then
        local devicePath = g_platform.getDeviceShortName(device.type)
        if devicePath ~= "" then
            table.insertall(files, importResources(dir .. '/' .. devicePath, type))
        end
        local osPath = g_platform.getOsShortName(device.os)
        if osPath ~= "" then
            table.insertall(files, importResources(dir .. '/' .. osPath, type))
        end
        return
    end
    return files
end

function reloadParticles()
    g_particles.terminate()
    local device = g_platform.getDevice()
    importResources("particles", "otps", device)
end
