param([Parameter(Mandatory=$true)][string]$Package)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Package).Path)
function Get-UIEntry([string]$Path) {
    $entry = $archive.GetEntry($Path)
    if (!$entry -or !$entry.Length) { throw "Missing or empty UI asset: $Path" }
    return $entry
}
function Read-UIText([string]$Path) {
    $reader = [IO.StreamReader]::new((Get-UIEntry $Path).Open())
    try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
}
function Test-UIImage([string]$Path) {
    $stream = (Get-UIEntry $Path).Open()
    try {
        $reader = [IO.BinaryReader]::new($stream)
        if ([BitConverter]::ToString($reader.ReadBytes(8)) -ne '89-50-4E-47-0D-0A-1A-0A') {
            throw "Invalid PNG header: $Path"
        }
    } finally { $stream.Dispose() }
}
function Get-UIDefault([string]$Path) {
    $pattern = "seedDefault\('" + [regex]::Escape($Path) + "',\s*\[=\[([\s\S]+?)\]=\]\)"
    $match = [regex]::Match($styles,$pattern)
    if (!$match.Success) { throw "Missing default: $Path" }
    return $match.Groups[1].Value
}
try {
    $styles = Read-UIText 'modules/client_styles/styles.lua'
    $setup = Get-UIDefault 'data/setup.otml'
    $cursors = Get-UIDefault 'data/cursors/cursors.otml'
    if ($setup -notmatch '(?m)^game\s*$' -or $cursors -notmatch '(?m)^Cursors\s*$') { throw 'Missing OTML root' }
    $icons = @{}
    foreach ($m in [regex]::Matches($cursors,'(?m)^  ([\w-]+):\s+image: ([\w-]+)\s+hot-spot: \d+ \d+\s*$')) {
        Test-UIImage ('data/cursors/' + $m.Groups[2].Value + '.png')
        $icons[$m.Groups[1].Value] = $true
    }
    foreach ($id in 'default','window','walk','talk','attack','quicklootcursor','containercursor','lookcursor','target','horizontal','vertical','text','pointerbutton','pointinghand') {
        if (!$icons[$id]) { throw "Missing cursor mapping: $id" }
    }
    $fonts = @{}
    foreach ($entry in $archive.Entries) {
        if ($entry.FullName -notmatch '^data/fonts/otfont/[^/]+\.otfont$') { continue }
        $font = Read-UIText $entry.FullName
        if ($font -notmatch '(?m)^\s*name:\s*([^\r\n]+)') { throw "Unnamed font: $entry" }
        $fonts[$Matches[1].Trim()] = $true
        if ($font -notmatch '(?m)^\s*texture:\s*([^\r\n]+)') { throw "Missing texture: $entry" }
        Test-UIImage ('data/fonts/otfont/' + $Matches[1].Trim() + '.png')
    }
    foreach ($key in 'widget','static-text','animated-text','creature-text','item-count') {
        if ($setup -notmatch "(?m)^  ${key}: ([^\r\n]+)" -or !$fonts[$Matches[1].Trim()]) { throw "Unresolved font: $key" }
    }
    Write-Output "Verified UI defaults, $($icons.Count) cursor mappings and $($fonts.Count) bitmap fonts in the release ZIP."
} finally { $archive.Dispose() }
